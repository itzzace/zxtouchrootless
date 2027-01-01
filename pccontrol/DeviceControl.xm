#include "DeviceControl.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#include <errno.h>
#include <mach/mach_time.h>
#include <notify.h>
#include <signal.h>
#include <unistd.h>

// These classes are private and change between iOS versions, so everything is
// looked up when it is needed, newest name first.

static NSError *controlError(NSString *message) {
    return [NSError errorWithDomain:@"com.zjx.zxtouchsp" code:999
                           userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"-1;;%@\r\n", message]}];
}

static void onMain(void (^block)(void)) {
    void (^safely)(void) = ^{
        @try { block(); }
        @catch (NSException *exception) { NSLog(@"com.zjx.springboard: device control: %@", exception); }
    };
    if ([NSThread isMainThread]) safely();
    else dispatch_sync(dispatch_get_main_queue(), safely);
}

static BOOL waitUntil(double seconds, BOOL (^done)(void)) {
    NSDate *ends = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!done()) {
        if (ends.timeIntervalSinceNow <= 0) return NO;
        usleep(50000);
    }
    return YES;
}

static id sharedObject(NSString *className, NSArray<NSString *> *getters) {
    Class type = NSClassFromString(className);
    for (NSString *name in getters) {
        SEL getter = NSSelectorFromString(name);
        if ([type respondsToSelector:getter]) return ((id (*)(id, SEL))objc_msgSend)(type, getter);
    }
    return nil;
}

static BOOL yes(id object, NSString *name) {
    SEL getter = NSSelectorFromString(name);
    return [object respondsToSelector:getter] && ((BOOL (*)(id, SEL))objc_msgSend)(object, getter);
}

#pragma mark - Apps

static id applicationWithIdentifier(NSString *identifier) {
    id controller = sharedObject(@"SBApplicationController", @[@"sharedInstance"]);
    SEL find = NSSelectorFromString(@"applicationWithBundleIdentifier:");
    return [controller respondsToSelector:find] ? ((id (*)(id, SEL, id))objc_msgSend)(controller, find, identifier) : nil;
}

static BOOL processIsGone(pid_t pid) { return kill(pid, 0) != 0 && errno == ESRCH; }

pid_t zxPidOfApplication(NSString *identifier) {
    __block pid_t pid = -1;
    onMain(^{
        id application = applicationWithIdentifier(identifier);
        if (!application) return;
        pid = 0;
        SEL stateGetter = NSSelectorFromString(@"processState"), pidGetter = NSSelectorFromString(@"pid");
        id state = [application respondsToSelector:stateGetter] ? ((id (*)(id, SEL))objc_msgSend)(application, stateGetter) : nil;
        if (yes(state, @"isRunning") && [state respondsToSelector:pidGetter]) pid = ((int (*)(id, SEL))objc_msgSend)(state, pidGetter);
    });
    // SpringBoard can take a moment to notice that an app is gone.
    return pid > 0 && processIsGone(pid) ? 0 : pid;
}

static NSString *closeApplication(NSString *identifier, NSError **error) {
    pid_t pid = zxPidOfApplication(identifier);
    if (pid < 0) {
        *error = controlError([NSString stringWithFormat:@"There is no app with the identifier %@", identifier]);
        return nil;
    }
    if (pid == 0) return @"0";

    NSArray<void (^)(void)> *ways = @[
        ^{
            onMain(^{
                id manager = sharedObject(@"FBProcessManager", @[@"sharedInstance"]);
                SEL find = NSSelectorFromString(@"processForPID:"), end = NSSelectorFromString(@"killForReason:andReport:withDescription:");
                id process = [manager respondsToSelector:find] ? ((id (*)(id, SEL, int))objc_msgSend)(manager, find, pid) : nil;
                if ([process respondsToSelector:end]) {
                    ((void (*)(id, SEL, long long, BOOL, id))objc_msgSend)(process, end, 1, NO, @"Closed by a ZXTouch script");
                }
            });
        },
        ^{
            id service = sharedObject(@"FBSSystemService", @[@"sharedService"]);
            SEL end = NSSelectorFromString(@"terminateApplication:forReason:andReport:withDescription:");
            if ([service respondsToSelector:end]) {
                ((void (*)(id, SEL, id, long long, BOOL, id))objc_msgSend)(service, end, identifier, 1, NO, @"Closed by a ZXTouch script");
            }
        },
        ^{ kill(pid, SIGKILL); },
    ];
    for (void (^close)(void) in ways) {
        close();
        if (waitUntil(2, ^{ return processIsGone(pid); })) return @"1";
    }
    *error = controlError([NSString stringWithFormat:@"iOS did not let ZXTouch close %@", identifier]);
    return nil;
}

id zxFrontApplication(void) {
    __block id front = nil;
    onMain(^{
        SEL getter = NSSelectorFromString(@"_accessibilityFrontMostApplication");
        id springBoard = [UIApplication sharedApplication];
        if ([springBoard respondsToSelector:getter]) {
            front = ((id (*)(id, SEL))objc_msgSend)(springBoard, getter);
            return;
        }
        // iOS 27 no longer has it. Look for the app that is in the foreground,
        // leaving out the ones without an icon, like the keyboard.
        id controller = sharedObject(@"SBApplicationController", @[@"sharedInstance"]);
        SEL running = NSSelectorFromString(@"runningApplications"), state = NSSelectorFromString(@"processState"), info = NSSelectorFromString(@"info");
        if (![controller respondsToSelector:running]) return;
        for (id application in ((id (*)(id, SEL))objc_msgSend)(controller, running)) {
            if (![application respondsToSelector:state] || ![application respondsToSelector:info]) continue;
            if (!yes(((id (*)(id, SEL))objc_msgSend)(application, state), @"isForeground")) continue;
            if (yes(((id (*)(id, SEL))objc_msgSend)(application, info), @"hasHiddenTag")) continue;
            front = application;
            return;
        }
    });
    return front;
}

static NSString *frontApplication(void) {
    id front = zxFrontApplication();
    SEL name = NSSelectorFromString(@"bundleIdentifier");
    NSString *identifier = [front respondsToSelector:name] ? ((id (*)(id, SEL))objc_msgSend)(front, name) : nil;
    return identifier.length ? identifier : @"com.apple.springboard";
}

#pragma mark - Screen and lock screen

static id backlight(void) {
    return sharedObject(@"SBBacklightController", @[@"sharedInstanceForMainDisplay", @"sharedInstance"]);
}

static id lockScreenManager(void) {
    return sharedObject(@"SBLockScreenManager", @[@"sharedInstanceForMainDisplay", @"sharedInstance"]);
}

static BOOL screenIsOn(void) {
    __block BOOL on = NO;
    onMain(^{ on = yes(backlight(), @"screenIsOn"); });
    return on;
}

BOOL zxDeviceIsLocked(void) {
    __block BOOL locked = NO;
    onMain(^{ locked = yes(lockScreenManager(), @"isUILocked"); });
    return locked;
}

static id userAgent(void) {
    id agent = sharedObject(@"SBUserAgent", @[@"sharedUserAgent"]);
    id application = [UIApplication sharedApplication];
    SEL getter = NSSelectorFromString(@"pluginUserAgent");
    return agent || ![application respondsToSelector:getter] ? agent : ((id (*)(id, SEL))objc_msgSend)(application, getter);
}

// Says yes unless iOS clearly says no, since opening the lock screen relies on it.
static BOOL passcodeIsNeeded(void) {
    __block BOOL needed = YES;
    onMain(^{
        id agent = userAgent();
        SEL getter = NSSelectorFromString(@"deviceIsPasscodeLocked");
        if ([agent respondsToSelector:getter]) needed = ((BOOL (*)(id, SEL))objc_msgSend)(agent, getter);
    });
    return needed;
}

static void turnOnScreen(void) {
    if (screenIsOn()) return;
    onMain(^{
        SEL wake = NSSelectorFromString(@"turnOnScreenFullyWithBacklightSource:");
        id controller = backlight();
        if ([controller respondsToSelector:wake]) ((void (*)(id, SEL, long long))objc_msgSend)(controller, wake, 1);
    });
    waitUntil(2, ^{ return screenIsOn(); });
    usleep(300000);
}

static NSString *lockDevice(NSError **error) {
    onMain(^{
        id agent = userAgent();
        SEL lock = NSSelectorFromString(@"lockAndDimDevice"), button = NSSelectorFromString(@"_simulateLockButtonPress");
        id application = [UIApplication sharedApplication];
        if ([agent respondsToSelector:lock]) ((void (*)(id, SEL))objc_msgSend)(agent, lock);
        else if (yes(backlight(), @"screenIsOn") && [application respondsToSelector:button]) ((void (*)(id, SEL))objc_msgSend)(application, button);
    });
    if (waitUntil(3, ^{ return zxDeviceIsLocked(); })) return @"";
    *error = controlError(@"The device did not lock.");
    return nil;
}

// A script that loops with a wrong passcode could get the device disabled. So
// after one wrong try, no more are made until someone unlocks it by hand.
static volatile BOOL passcodeWasWrong = NO;

static void watchForUnlock(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        static int token;
        notify_register_dispatch("com.apple.springboard.lockstate", &token, dispatch_get_global_queue(0, 0), ^(int token) {
            if (!passcodeIsNeeded()) passcodeWasWrong = NO;
        });
    });
}

NSString *zxUnlockDevice(NSString *passcode) {
    watchForUnlock();
    turnOnScreen();
    if (!zxDeviceIsLocked()) return nil;

    if (passcodeIsNeeded()) {
        if (passcode.length == 0) return @"This device has a passcode, so unlock needs it.";
        if (passcodeWasWrong) return @"The last passcode was wrong. Unlock the device by hand before trying again.";
        onMain(^{
            id manager = lockScreenManager();
            SEL attempt = NSSelectorFromString(@"_attemptUnlockWithPasscode:mesa:finishUIUnlock:");
            SEL older = NSSelectorFromString(@"_attemptUnlockWithPasscode:finishUIUnlock:");
            SEL oldest = NSSelectorFromString(@"attemptUnlockWithPasscode:");
            if ([manager respondsToSelector:attempt]) ((BOOL (*)(id, SEL, id, BOOL, BOOL))objc_msgSend)(manager, attempt, passcode, NO, YES);
            else if ([manager respondsToSelector:older]) ((BOOL (*)(id, SEL, id, BOOL))objc_msgSend)(manager, older, passcode, YES);
            else if ([manager respondsToSelector:oldest]) ((void (*)(id, SEL, id))objc_msgSend)(manager, oldest, passcode);
        });
        if (!waitUntil(3, ^{ return (BOOL)!passcodeIsNeeded(); })) {
            passcodeWasWrong = YES;
            return @"The passcode was not accepted.";
        }
    }
    if (!waitUntil(0.5, ^{ return (BOOL)!zxDeviceIsLocked(); })) {
        onMain(^{
            // The first of these opens the lock screen even if a passcode is
            // needed, so check again right before.
            if (passcodeIsNeeded()) return;
            id manager = lockScreenManager();
            NSDictionary *options = @{ @"SBUIUnlockOptionsTurnOnScreenFirstKey": @YES, @"SBUIUnlockOptionsStartFadeInAnimation": @YES };
            for (NSString *name in @[@"_finishUIUnlockFromSource:withOptions:", @"unlockUIFromSource:withOptions:"]) {
                SEL unlock = NSSelectorFromString(name);
                if (![manager respondsToSelector:unlock]) continue;
                ((BOOL (*)(id, SEL, int, id))objc_msgSend)(manager, unlock, 17, options);
                if (!yes(manager, @"isUILocked")) return;
            }
        });
    }
    return waitUntil(3, ^{ return (BOOL)!zxDeviceIsLocked(); }) ? nil : @"The lock screen did not open.";
}

#pragma mark - Buttons

typedef struct __IOHIDEvent *ZXHIDEventRef;
typedef struct __IOHIDEventSystemClient *ZXHIDClientRef;
extern "C" {
ZXHIDEventRef IOHIDEventCreateKeyboardEvent(CFAllocatorRef, uint64_t, uint32_t page, uint32_t usage, boolean_t down, uint32_t options);
void IOHIDEventSetSenderID(ZXHIDEventRef, uint64_t);
ZXHIDClientRef IOHIDEventSystemClientCreate(CFAllocatorRef);
void IOHIDEventSystemClientDispatchEvent(ZXHIDClientRef, ZXHIDEventRef);
}

enum { ZXUsageHome = 0x40, ZXUsagePower = 0x30, ZXUsageVolumeUp = 0xE9, ZXUsageVolumeDown = 0xEA };

static NSMutableDictionary<NSNumber *, NSDate *> *ownPresses;

static void noteOwnPress(long usage) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ ownPresses = [NSMutableDictionary dictionary]; });
    @synchronized (ownPresses) { ownPresses[@(usage)] = [NSDate date]; }
}

BOOL zxButtonPressIsOurs(long usage) {
    if (!ownPresses) return NO;
    @synchronized (ownPresses) { return ownPresses[@(usage)] && -ownPresses[@(usage)].timeIntervalSinceNow < 0.3; }
}

static void sendButton(uint32_t usage, BOOL down) {
    static ZXHIDClientRef client;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ client = IOHIDEventSystemClientCreate(kCFAllocatorDefault); });
    ZXHIDEventRef event = IOHIDEventCreateKeyboardEvent(kCFAllocatorDefault, mach_absolute_time(), 0x0C, usage, down, 0);
    if (!event || !client) return;
    IOHIDEventSetSenderID(event, 0x8000000817319372);
    IOHIDEventSystemClientDispatchEvent(client, event);
    CFRelease(event);
}

static NSString *pressButtons(NSString *list, int milliseconds, NSError **error) {
    NSDictionary *known = @{ @"home": @(ZXUsageHome), @"power": @(ZXUsagePower), @"volume_up": @(ZXUsageVolumeUp), @"volume_down": @(ZXUsageVolumeDown) };
    NSMutableOrderedSet<NSNumber *> *usages = [NSMutableOrderedSet orderedSet];
    for (NSString *name in [list componentsSeparatedByString:@","]) {
        if (!known[name]) {
            *error = controlError(@"The button has to be home, power, volume_up or volume_down.");
            return nil;
        }
        [usages addObject:known[name]];
    }
    if ([usages containsObject:@(ZXUsagePower)]) {
        // Pressing it five times in a row can call emergency services.
        static NSMutableArray<NSDate *> *recent;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ recent = [NSMutableArray array]; });
        @synchronized (recent) {
            while (recent.count && -recent.firstObject.timeIntervalSinceNow > 5) [recent removeObjectAtIndex:0];
            if (recent.count >= 3) {
                *error = controlError(@"Too many power presses in a row. That can call emergency services, so wait a few seconds.");
                return nil;
            }
            [recent addObject:[NSDate date]];
        }
        // So can holding it together with a volume button.
        milliseconds = MIN(milliseconds, usages.count > 1 ? 1000 : 3000);
    }
    milliseconds = MAX(10, MIN(milliseconds, 10000));
    for (NSNumber *usage in usages) {
        noteOwnPress(usage.longValue);
        sendButton(usage.unsignedIntValue, YES);
    }
    usleep(milliseconds * 1000);
    for (NSNumber *usage in usages.reverseObjectEnumerator) {
        noteOwnPress(usage.longValue);
        sendButton(usage.unsignedIntValue, NO);
    }
    return @"";
}

#pragma mark - Commands

NSString *zxDeviceControlFromRawData(UInt8 *eventData, NSError **error) {
    NSString *request = [NSString stringWithUTF8String:(const char *)eventData] ?: @"";
    NSRange split = [request rangeOfString:@";;"];
    int task = request.intValue;
    // The rest is kept whole, because a passcode can contain anything.
    NSString *value = split.location == NSNotFound ? @"" : [request substringFromIndex:NSMaxRange(split)];
    switch (task) {
        case 1: return closeApplication(value, error);
        case 2: {
            pid_t pid = zxPidOfApplication(value);
            if (pid >= 0) return pid > 0 ? @"1" : @"0";
            *error = controlError([NSString stringWithFormat:@"There is no app with the identifier %@", value]);
            return nil;
        }
        case 3: return [NSString stringWithFormat:@"%@;;%d;;%d", frontApplication(), zxDeviceIsLocked(), screenIsOn()];
        case 4: {
            NSArray<NSString *> *parts = [value componentsSeparatedByString:@";;"];
            return pressButtons(parts[0], parts.count > 1 ? parts[1].intValue : 50, error);
        }
        case 5: return lockDevice(error);
        case 6: {
            NSString *problem = zxUnlockDevice(value);
            if (problem) *error = controlError(problem);
            return problem ? nil : @"";
        }
        default:
            *error = controlError(@"Unknown device control command.");
            return nil;
    }
}
