#include "Scheduler.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <notify.h>
#include "Common.h"
#include "DeviceControl.h"
#include "Play.h"
#include "Record.h"
#import "../zxtouch/zxtouch/ScriptSchedule.h"

// A run that is missed by more than this, because the device was off, is skipped.
static const double kLatestRun = 600;
// How long a run waits for another script to finish.
static const double kLongestWait = 1800;

// "At start" scripts are left out if the home screen was started again this soon
// after the last time, in case one of them is what makes it crash.
#ifndef ZX_AUTO_START_STAMP
#define ZX_AUTO_START_STAMP @"/var/mobile/Library/ZXTouch/config/tweak/last_auto_start"
#endif
static const double kAutoStartPause = 120;

@interface ZXScheduler : NSObject
@end

@implementation ZXScheduler
{
    dispatch_queue_t _queue;        // everything below
    NSDate *_checked;               // runs up to here were dealt with
    id _timer;
    NSMutableArray<NSDictionary *> *_waiting;   // path, since
    BOOL _busy;
    uint32_t _awake;
}

- (instancetype)init {
    self = [super init];
    _queue = dispatch_queue_create("com.zjx.zxtouch.scheduler", DISPATCH_QUEUE_SERIAL);
    _waiting = [NSMutableArray array];
    _checked = [NSDate date];
    return self;
}

- (void)start {
    static int token;
    notify_register_dispatch(ZX_SCHEDULE_CHANGED, &token, _queue, ^(int token) {
        // A time that was already over when it was chosen waits for the next one.
        NSDate *recent = [NSDate dateWithTimeIntervalSinceNow:-2];
        if ([self->_checked compare:recent] == NSOrderedAscending) self->_checked = recent;
        [self setTimer];
    });
    for (NSNotificationName name in @[NSSystemClockDidChangeNotification, NSSystemTimeZoneDidChangeNotification]) {
        [[NSNotificationCenter defaultCenter] addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) { [self check]; }];
    }
    dispatch_async(_queue, ^{
        [self setTimer];
        [self runAtStart];
    });
}

- (void)runAtStart {
    NSMutableArray *paths = [NSMutableArray array];
    [ZXScheduleRead() enumerateKeysAndObjectsUsingBlock:^(NSString *path, NSDictionary *entry, BOOL *stop) {
        if ([ZXScheduleValue(entry, @"at_start", [NSNumber class]) boolValue]) [paths addObject:path];
    }];
    if (paths.count == 0) return;
    NSDate *last = [[NSFileManager defaultManager] attributesOfItemAtPath:ZX_AUTO_START_STAMP error:nil][NSFileModificationDate];
    [[NSData data] writeToFile:ZX_AUTO_START_STAMP atomically:YES];
    if (last && fabs(last.timeIntervalSinceNow) < kAutoStartPause) {
        zxAppendRuntimeLog(@"ZXTouch: the home screen restarted twice in a short time, so scripts set to run at start were left out.");
        return;
    }
    for (NSString *path in [paths sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) [self enqueue:path];
}

#pragma mark - Waiting for the next run

- (void)setTimer {
    NSDate *next = nil;
    for (NSDictionary *entry in ZXScheduleRead().allValues) {
        NSDate *date = ZXScheduleNext(entry, _checked, [NSCalendar currentCalendar]);
        if (date && (!next || [date compare:next] == NSOrderedAscending)) next = date;
    }
    if ([_timer respondsToSelector:@selector(invalidate)]) [_timer invalidate];
    _timer = nil;
    if (!next) {
        _checked = [NSDate date];
        return;
    }

    // An ordinary timer stands still while the device sleeps. This one wakes it.
    dlopen("/System/Library/PrivateFrameworks/PersistentConnection.framework/PersistentConnection", RTLD_LAZY);
    Class persistent = NSClassFromString(@"PCPersistentTimer");
    SEL create = NSSelectorFromString(@"initWithFireDate:serviceIdentifier:target:selector:userInfo:");
    SEL exact = NSSelectorFromString(@"setMinimumEarlyFireProportion:"), schedule = NSSelectorFromString(@"scheduleInRunLoop:");
    if ([persistent instancesRespondToSelector:create] && [persistent instancesRespondToSelector:schedule]) {
        id timer = ((id (*)(id, SEL, id, id, id, SEL, id))objc_msgSend)([persistent alloc], create, next, @"com.zjx.zxtouch.schedule", self, @selector(check), nil);
        if ([timer respondsToSelector:exact]) ((void (*)(id, SEL, double))objc_msgSend)(timer, exact, 1.0);
        ((void (*)(id, SEL, id))objc_msgSend)(timer, schedule, [NSRunLoop mainRunLoop]);
        _timer = timer;
    } else {
        NSTimer *timer = [[NSTimer alloc] initWithFireDate:next interval:0 target:self selector:@selector(check) userInfo:nil repeats:NO];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
        _timer = timer;
    }
}

- (void)check {
    [self stayAwake:YES];       // until the queue below is done
    dispatch_async(_queue, ^{
        NSDate *now = [NSDate date];
        NSMutableDictionary *schedule = ZXScheduleRead();
        NSMutableArray *finished = [NSMutableArray array], *ready = [NSMutableArray array];
        // A small step back is only the clock being corrected. Following it would
        // run a script that has just run again.
        if ([self->_checked timeIntervalSinceDate:now] > kLatestRun) self->_checked = now;
        [schedule enumerateKeysAndObjectsUsingBlock:^(NSString *path, NSDictionary *entry, BOOL *stop) {
            NSDate *due = ZXScheduleNext(entry, self->_checked, [NSCalendar currentCalendar]);
            if (!due || [due compare:now] == NSOrderedDescending) return;
            // Several runs can be missed. Only the last one matters.
            for (NSDate *later = due; later && [later compare:now] != NSOrderedDescending && [now timeIntervalSinceDate:due] > kLatestRun;
                 later = ZXScheduleNext(entry, later, [NSCalendar currentCalendar])) due = later;
            if ([entry[@"kind"] isEqual:@"once"]) [finished addObject:path];
            if ([now timeIntervalSinceDate:due] <= kLatestRun) {
                [ready addObject:path];
            } else {
                zxAppendRuntimeLog([NSString stringWithFormat:@"ZXTouch: skipped the scheduled run of %@, because the device was off at that time.", path.lastPathComponent]);
            }
        }];
        self->_checked = [self->_checked laterDate:now];
        if (finished.count) {
            for (NSString *path in finished) {
                if ([schedule[path][@"at_start"] boolValue]) schedule[path] = @{ @"at_start": @YES };
                else [schedule removeObjectForKey:path];
            }
            ZXScheduleWrite(schedule);
        }
        // Only now, because starting one can change the schedule too.
        for (NSString *path in ready) [self enqueue:path];
        [self setTimer];
        [self runNext];
    });
}

#pragma mark - Running

- (void)enqueue:(NSString *)path {
    for (NSDictionary *other in _waiting) if ([other[@"path"] isEqual:path]) return;
    [_waiting addObject:@{ @"path": path, @"since": [NSDate date] }];
    [self runNext];
}

- (void)runNext {
    if (_busy) return;
    NSDictionary *next = _waiting.firstObject;
    [self stayAwake:next != nil];
    if (!next) return;
    _busy = YES;
    void (^again)(double) = ^(double seconds) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), self->_queue, ^{
            self->_busy = NO;
            [self runNext];
        });
    };
    NSString *path = next[@"path"];
    if (isScriptPlaying() || isRecordingStart()) {
        if (-[next[@"since"] timeIntervalSinceNow] > kLongestWait) {
            [_waiting removeObjectAtIndex:0];
            zxAppendRuntimeLog([NSString stringWithFormat:@"ZXTouch: skipped the scheduled run of %@, because another script was still running.", path.lastPathComponent]);
        }
        again(2);
        return;
    }
    [_waiting removeObjectAtIndex:0];

    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        zxAppendRuntimeLog([NSString stringWithFormat:@"ZXTouch: %@ was scheduled, but it is not there anymore. Removed its schedule.", path.lastPathComponent]);
        ZXScheduleSet(path, nil);
        again(0);
        return;
    }

    NSString *problem = zxUnlockDevice(nil);
    NSString *entry = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"info.plist"]][@"Entry"];
    if (problem && [entry.pathExtension isEqualToString:@"raw"]) {
        // A recording would only tap around on the lock screen. A Python script
        // gets to run, because it can unlock the device itself.
        zxAppendRuntimeLog([NSString stringWithFormat:@"ZXTouch: skipped the scheduled run of %@, because the device was locked.", path.lastPathComponent]);
        again(0);
        return;
    }
    NSError *error = nil;
    playScript((UInt8 *)path.fileSystemRepresentation, &error);
    if (error) {
        NSString *reason = [[error.localizedDescription stringByReplacingOccurrencesOfString:@"-1;;" withString:@""] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        zxAppendRuntimeLog([NSString stringWithFormat:@"ZXTouch: the scheduled run of %@ did not start. %@", path.lastPathComponent, reason]);
    }
    // Stays busy, and the device awake, until the script is done.
    [self waitForScript:again];
}

- (void)waitForScript:(void (^)(double))done {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), _queue, ^{
        if (isScriptPlaying()) [self waitForScript:done];
        else done(0);
    });
}

- (void)stayAwake:(BOOL)awake {
    typedef int (*Create)(CFStringRef, uint32_t, CFStringRef, uint32_t *);
    typedef int (*Release)(uint32_t);
    static Create create;
    static Release release;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        create = (Create)dlsym(kit ?: RTLD_DEFAULT, "IOPMAssertionCreateWithName");
        release = (Release)dlsym(kit ?: RTLD_DEFAULT, "IOPMAssertionRelease");
    });
    @synchronized (self) {
        if (awake && !_awake && create) {
            uint32_t assertion = 0;
            if (create(CFSTR("PreventUserIdleSystemSleep"), 255, CFSTR("ZXTouch scheduled script"), &assertion) == 0) _awake = assertion;
        } else if (!awake && _awake && release) {
            release(_awake);
            _awake = 0;
        }
    }
}

@end

void zxStartScheduler(void) {
    static ZXScheduler *scheduler;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        scheduler = [[ZXScheduler alloc] init];
        [scheduler start];
    });
}

#pragma mark - Commands

static NSError *scheduleError(NSString *message) {
    return [NSError errorWithDomain:@"com.zjx.zxtouchsp" code:999
                           userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"-1;;%@\r\n", message]}];
}

static NSString *setSchedule(NSDictionary *request, NSError **error) {
    NSString *path = ZXScheduleValue(request, @"script", [NSString class]), *kind = ZXScheduleValue(request, @"kind", [NSString class]);
    BOOL isFolder = NO;
    if (![path hasPrefix:@"/"] || ![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isFolder] || !isFolder) {
        *error = scheduleError([NSString stringWithFormat:@"There is no script at %@", path ?: @"that path"]);
        return nil;
    }
    NSMutableDictionary *entry = [NSMutableDictionary dictionary];
    if ([ZXScheduleValue(request, @"at_start", [NSNumber class]) boolValue]) entry[@"at_start"] = @YES;
    if (kind) entry[@"kind"] = kind;
    if ([kind isEqualToString:@"daily"]) {
        entry[@"minutes"] = ZXScheduleTimes(request);
        if (ZXScheduleDays(request).count) entry[@"days"] = ZXScheduleDays(request);
    } else if ([kind isEqualToString:@"every"]) {
        double seconds = [ZXScheduleValue(request, @"seconds", [NSNumber class]) doubleValue];
        if (seconds < ZX_SCHEDULE_SHORTEST) {
            *error = scheduleError(@"The shortest time between runs is 60 seconds.");
            return nil;
        }
        entry[@"seconds"] = @((long)seconds);
        entry[@"from"] = [NSDate date];
    } else if ([kind isEqualToString:@"once"]) {
        entry[@"date"] = [NSDate dateWithTimeIntervalSince1970:[ZXScheduleValue(request, @"date", [NSNumber class]) doubleValue]];
    }
    if (kind && !ZXScheduleNext(entry, [NSDate date], [NSCalendar currentCalendar])) {
        *error = scheduleError(@"That time is not valid, or has already passed.");
        return nil;
    }
    if (entry.count == 0) {
        *error = scheduleError(@"Say when the script should run.");
        return nil;
    }
    if (ZXScheduleSet(path, entry)) return @"";
    *error = scheduleError(@"Unable to save the schedule.");
    return nil;
}

NSString *zxScheduleFromRawData(UInt8 *eventData, NSError **error) {
    NSString *request = [NSString stringWithUTF8String:(const char *)eventData] ?: @"";
    NSRange split = [request rangeOfString:@";;"];
    NSString *value = split.location == NSNotFound ? @"" : [request substringFromIndex:NSMaxRange(split)];
    switch (request.intValue) {
        case 1: {
            NSData *data = [[NSData alloc] initWithBase64EncodedString:value options:0];
            id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            return setSchedule([json isKindOfClass:[NSDictionary class]] ? json : @{}, error);
        }
        case 2:
            if (ZXScheduleSet(value, nil)) return @"";
            *error = scheduleError(@"Unable to save the schedule.");
            return nil;
        case 3: {
            NSMutableArray *list = [NSMutableArray array];
            NSDictionary *schedule = ZXScheduleRead();
            for (NSString *path in [schedule.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
                NSDictionary *entry = schedule[path];
                NSDate *next = ZXScheduleNext(entry, [NSDate date], [NSCalendar currentCalendar]);
                [list addObject:@{ @"script": path, @"when": ZXScheduleText(entry) ?: @"",
                                   @"at_start": @([ZXScheduleValue(entry, @"at_start", [NSNumber class]) boolValue]),
                                   @"next": next ? @(next.timeIntervalSince1970) : [NSNull null] }];
            }
            return [[NSJSONSerialization dataWithJSONObject:list options:0 error:nil] base64EncodedStringWithOptions:0];
        }
        default:
            *error = scheduleError(@"Unknown schedule command.");
            return nil;
    }
}
