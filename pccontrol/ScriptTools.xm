#include "ScriptTools.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#include <mach/mach.h>
#include <sys/resource.h>
#include "DeviceControl.h"
#include "Play.h"
#include "Screen.h"
#import "Panel/ZXFormView.h"

#ifndef ZX_FORM_ANSWERS
#define ZX_FORM_ANSWERS @"/var/mobile/Library/ZXTouch/config/tweak/form_answers.plist"
#endif

// From libproc.h, which the iOS SDK leaves out.
extern "C" int proc_pid_rusage(int pid, int flavor, rusage_info_t *buffer);

static NSError *toolError(NSString *message) {
    return [NSError errorWithDomain:@"com.zjx.zxtouchsp" code:999
                           userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"-1;;%@\r\n", message]}];
}

static void toolOnMain(void (^block)(void)) {
    dispatch_sync(dispatch_get_main_queue(), ^{
        @try { block(); }
        @catch (NSException *exception) { NSLog(@"com.zjx.springboard: script tools: %@", exception); }
    });
}

static id toolCall(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    return [object respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(object, selector) : nil;
}

#pragma mark - Keeping the screen on

static id awakeAssertion;
static NSTimer *awakeTimer;

static void endAwake(void) {
    SEL end = NSSelectorFromString(@"invalidate");
    if ([awakeAssertion respondsToSelector:end]) ((void (*)(id, SEL))objc_msgSend)(awakeAssertion, end);
    awakeAssertion = nil;
    [awakeTimer invalidate];
    awakeTimer = nil;
    [UIApplication sharedApplication].idleTimerDisabled = NO;
}

static void keepAwake(BOOL on) {
    toolOnMain(^{
        endAwake();
        if (!on) return;
        id coordinator = toolCall(NSClassFromString(@"SBIdleTimerGlobalCoordinator"), @"sharedInstance");
        SEL acquire = NSSelectorFromString(@"acquireIdleTimerDisableAssertionForReason:");
        if ([coordinator respondsToSelector:acquire]) awakeAssertion = ((id (*)(id, SEL, id))objc_msgSend)(coordinator, acquire, @"ZXTouch script");
        else [UIApplication sharedApplication].idleTimerDisabled = YES;
        // Ends with the script, so a forgotten one can't drain the battery. Asked
        // for from a computer there is no script, so it ends after an hour.
        BOOL fromScript = isScriptPlaying();
        NSDate *latest = [NSDate dateWithTimeIntervalSinceNow:3600];
        awakeTimer = [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *timer) {
            if (fromScript ? !isScriptPlaying() : latest.timeIntervalSinceNow < 0) endAwake();
        }];
    });
}

#pragma mark - Sound

static AVAudioPlayer *soundPlayer;
static NSTimer *soundTimer;

static NSString *sound(NSArray<NSString *> *parts, NSError **error) {
    NSString *action = parts[0];
    __block NSString *problem = nil;
    toolOnMain(^{
        if ([action isEqualToString:@"play"] && parts.count >= 4) {
            NSString *path = [[parts subarrayWithRange:NSMakeRange(3, parts.count - 3)] componentsJoinedByString:@";;"];
            NSError *openError = nil;
            [soundPlayer stop];
            soundPlayer = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path] error:&openError];
            soundPlayer.volume = MAX(0, MIN(parts[1].floatValue, 1));
            soundPlayer.numberOfLoops = MAX(1, parts[2].intValue) - 1;
            if (!soundPlayer || ![soundPlayer play]) {
                BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:path];
                problem = [NSString stringWithFormat:exists ? @"Not a sound ZXTouch can play: %@" : @"Sound not found: %@", path];
                soundPlayer = nil;
            } else if (isScriptPlaying() && soundPlayer.numberOfLoops > 0) {
                // A repeating sound should not go on after its script.
                [soundTimer invalidate];
                soundTimer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
                    if (isScriptPlaying()) return;
                    [soundPlayer stop];
                    [timer invalidate];
                }];
            }
        } else if ([action isEqualToString:@"stop"]) {
            [soundPlayer stop];
            soundPlayer = nil;
        } else if ([action isEqualToString:@"pause"]) {
            [soundPlayer pause];
        } else if ([action isEqualToString:@"resume"]) {
            [soundPlayer play];
        } else {
            problem = @"Unknown sound command.";
        }
    });
    if (problem) *error = toolError(problem);
    return problem ? nil : @"";
}

#pragma mark - Links and apps

static NSString *openLink(NSString *address, NSError **error) {
    NSURL *url = [NSURL URLWithString:address];
    if (!url.scheme.length) {
        *error = toolError(@"A link should look like https://example.com");
        return nil;
    }
    __block BOOL opened = NO;
    id workspace = toolCall(NSClassFromString(@"LSApplicationWorkspace"), @"defaultWorkspace");
    SEL open = NSSelectorFromString(@"openURL:withOptions:");
    if ([workspace respondsToSelector:open]) opened = ((BOOL (*)(id, SEL, id, id))objc_msgSend)(workspace, open, url, nil);
    if (!opened) {
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_main_queue(), ^{
            [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:^(BOOL success) {
                opened = success;
                dispatch_semaphore_signal(done);
            }];
        });
        dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    }
    if (opened) return @"";
    *error = toolError([NSString stringWithFormat:@"No app can open %@", address]);
    return nil;
}

static NSString *appDetails(NSString *identifier, NSError **error) {
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    SEL find = NSSelectorFromString(@"applicationProxyForIdentifier:");
    id proxy = [proxyClass respondsToSelector:find] ? ((id (*)(id, SEL, id))objc_msgSend)(proxyClass, find, identifier) : nil;
    NSURL *bundle = toolCall(proxy, @"bundleURL");
    if (![bundle isKindOfClass:[NSURL class]]) {
        *error = toolError([NSString stringWithFormat:@"There is no app with the identifier %@", identifier]);
        return nil;
    }
    NSURL *data = toolCall(proxy, @"dataContainerURL");
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:[bundle URLByAppendingPathComponent:@"Info.plist"]];
    NSDictionary *details = @{
        @"name": [toolCall(proxy, @"localizedName") description] ?: info[@"CFBundleDisplayName"] ?: identifier,
        @"version": [info[@"CFBundleShortVersionString"] description] ?: @"",
        @"app_folder": bundle.path ?: @"",
        @"data_folder": [data isKindOfClass:[NSURL class]] ? data.path : @"",
    };
    return [[NSJSONSerialization dataWithJSONObject:details options:0 error:nil] base64EncodedStringWithOptions:0];
}

static NSString *memory(NSString *identifier, NSError **error) {
    if (identifier.length == 0) {
        vm_statistics64_data_t stats;
        mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
        uint64_t total = [NSProcessInfo processInfo].physicalMemory;
        if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&stats, &count) != KERN_SUCCESS) {
            *error = toolError(@"Unable to read the memory use.");
            return nil;
        }
        uint64_t available = (uint64_t)(stats.free_count + stats.inactive_count + stats.purgeable_count) * vm_kernel_page_size;
        return [NSString stringWithFormat:@"%.1f;;%.1f", (total - MIN(available, total)) / 1048576.0, total / 1048576.0];
    }
    pid_t pid = zxPidOfApplication(identifier);
    if (pid < 0) {
        *error = toolError([NSString stringWithFormat:@"There is no app with the identifier %@", identifier]);
        return nil;
    }
    if (pid == 0) return @"0";
    struct rusage_info_v2 usage;
    if (proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&usage) != 0) {
        *error = toolError(@"iOS did not say how much memory this app uses.");
        return nil;
    }
    return [NSString stringWithFormat:@"%.1f", usage.ri_phys_footprint / 1048576.0];
}

static void respring(void) {
    // Leaves time for the answer to reach the script.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_global_queue(0, 0), ^{
        Class action = NSClassFromString(@"SBSRelaunchAction");
        SEL create = NSSelectorFromString(@"actionWithReason:options:targetURL:");
        id service = toolCall(NSClassFromString(@"FBSSystemService"), @"sharedService");
        SEL send = NSSelectorFromString(@"sendActions:withResult:");
        if ([action respondsToSelector:create] && [service respondsToSelector:send]) {
            id relaunch = ((id (*)(id, SEL, id, NSUInteger, id))objc_msgSend)(action, create, @"ZXTouch", 1 << 2, nil);
            if (relaunch) ((void (*)(id, SEL, id, id))objc_msgSend)(service, send, [NSSet setWithObject:relaunch], nil);
            [NSThread sleepForTimeInterval:5];
        }
        exit(0);    // Still here, so the friendly way did not work.
    });
}

#pragma mark - Pictures

static NSString *saveScreen(NSArray<NSString *> *parts, NSError **error) {
    NSString *path = [[parts subarrayWithRange:NSMakeRange(4, parts.count - 4)] componentsJoinedByString:@";;"];
    CGImageRef screen = [Screen createScreenShotCGImageRef];
    if (!screen) {
        *error = toolError(@"Unable to take a picture of the screen.");
        return nil;
    }
    CGRect whole = CGRectMake(0, 0, CGImageGetWidth(screen), CGImageGetHeight(screen));
    CGRect area = CGRectMake(parts[0].intValue, parts[1].intValue, parts[2].intValue, parts[3].intValue);
    if (area.size.width <= 0) area.size.width = whole.size.width - area.origin.x;
    if (area.size.height <= 0) area.size.height = whole.size.height - area.origin.y;
    area = CGRectIntersection(area, whole);
    CGImageRef cut = CGRectIsEmpty(area) ? NULL : CGImageCreateWithImageInRect(screen, area);
    CGImageRelease(screen);
    if (!cut) {
        *error = toolError(@"That region is not on the screen.");
        return nil;
    }
    NSData *data = UIImagePNGRepresentation([UIImage imageWithCGImage:cut]);
    CGImageRelease(cut);
    NSError *writeError = nil;
    if ([data writeToFile:path options:NSDataWritingAtomic error:&writeError]) return @"";
    *error = toolError([NSString stringWithFormat:@"Unable to save the picture to %@", path]);
    return nil;
}

@interface ZXPhotoSaver : NSObject
@property (nonatomic, strong) dispatch_semaphore_t done;
@property (nonatomic, copy) NSString *problem;
@end

@implementation ZXPhotoSaver
- (void)image:(UIImage *)image didFinishSavingWithError:(NSError *)error contextInfo:(void *)info {
    self.problem = error.localizedDescription;
    dispatch_semaphore_signal(self.done);
}
@end

static NSString *addToPhotos(NSString *path, NSError **error) {
    UIImage *image = [UIImage imageWithContentsOfFile:path];
    if (!image) {
        *error = toolError([NSString stringWithFormat:@"Picture not found: %@", path]);
        return nil;
    }
    ZXPhotoSaver *saver = [[ZXPhotoSaver alloc] init];
    saver.done = dispatch_semaphore_create(0);
    toolOnMain(^{ UIImageWriteToSavedPhotosAlbum(image, saver, @selector(image:didFinishSavingWithError:contextInfo:), NULL); });
    if (dispatch_semaphore_wait(saver.done, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) != 0) saver.problem = @"Photos did not answer.";
    if (!saver.problem) return @"";
    *error = toolError([@"Unable to add it to Photos. " stringByAppendingString:saver.problem]);
    return nil;
}

#pragma mark - Forms

static UIWindowScene *formScene(void) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] && ((UIWindowScene *)scene).screen == [UIScreen mainScreen]) return (UIWindowScene *)scene;
    }
    return nil;
}

static NSString *showForm(NSString *encoded, NSError **error) {
    NSData *data = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
    NSDictionary *form = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![form isKindOfClass:[NSDictionary class]] || ![form[@"fields"] isKindOfClass:[NSArray class]]) {
        *error = toolError(@"The form could not be read.");
        return nil;
    }
    NSString *remember = [form[@"remember"] isKindOfClass:[NSString class]] ? form[@"remember"] : nil;
    id saved = [NSDictionary dictionaryWithContentsOfFile:ZX_FORM_ANSWERS];
    NSDictionary *last = remember && [saved[remember] isKindOfClass:[NSDictionary class]] ? saved[remember] : nil;

    __block NSDictionary *answers = nil;
    __block UIWindow *window = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    BOOL fromScript = isScriptPlaying();
    toolOnMain(^{
        UIWindowScene *scene = formScene();
        window = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        window.windowLevel = UIWindowLevelAlert + 4;
        ZXFormViewController *controller = [[ZXFormViewController alloc] initWithForm:form answers:last done:^(NSDictionary *given) {
            answers = given;
            dispatch_semaphore_signal(done);
        }];
        controller.orientation = (UIInterfaceOrientation)[Screen getScreenOrientation];
        window.rootViewController = controller;
        [window makeKeyAndVisible];
    });
    if (!window) {
        *error = toolError(@"Unable to show the form.");
        return nil;
    }
    // Goes away by itself when its script is stopped.
    while (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) != 0) {
        if (fromScript && !isScriptPlaying()) break;
    }
    toolOnMain(^{
        [window endEditing:YES];
        window.hidden = YES;
        window.rootViewController = nil;
    });
    if (!answers) return @"";
    if (remember) {
        NSMutableDictionary *all = [saved isKindOfClass:[NSDictionary class]] ? [saved mutableCopy] : [NSMutableDictionary dictionary];
        all[remember] = answers;
        [all writeToFile:ZX_FORM_ANSWERS atomically:YES];
    }
    return [[NSJSONSerialization dataWithJSONObject:answers options:0 error:nil] base64EncodedStringWithOptions:0];
}

#pragma mark - Commands

NSString *zxScriptToolFromRawData(UInt8 *eventData, NSError **error) {
    NSString *request = [NSString stringWithUTF8String:(const char *)eventData] ?: @"";
    NSRange split = [request rangeOfString:@";;"];
    NSString *value = split.location == NSNotFound ? @"" : [request substringFromIndex:NSMaxRange(split)];
    NSArray<NSString *> *parts = [value componentsSeparatedByString:@";;"];
    switch (request.intValue) {
        case 1: keepAwake(value.boolValue); return @"";
        case 2: AudioServicesPlaySystemSound(kSystemSoundID_Vibrate); return @"";
        case 3: return sound(parts, error);
        case 4: return openLink(value, error);
        case 5:
            if (parts.count >= 5) return saveScreen(parts, error);
            break;
        case 6: return addToPhotos(value, error);
        case 7: return appDetails(value, error);
        case 8: respring(); return @"";
        case 9: return memory(value, error);
        case 10: return showForm(value, error);
    }
    *error = toolError(@"Unknown script tool command.");
    return nil;
}
