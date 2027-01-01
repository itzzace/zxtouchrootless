#import "Popup.h"
#include <roothide.h>
#import "Panel/ZXPanelWindow.h"
#import "Panel/ZXScreenPicker.h"
#import "ColorPicker.h"
#import "../zxtouch/zxtouch/AppearanceSetting.h"
#import "Screen.h"
#import "Record.h"
#include "Play.h"
#include "AlertBox.h"
#include "Common.h"
#include "Config.h"
#import <UIKit/UIKit.h>

// Last used repeat, speed and wait for each script, by path.
static NSString *const kPanelOptionsKey = @"panel_options";

@interface PopupWindow () <ZXPanelDelegate>
@end

@implementation PopupWindow
{
    ZXPanelWindow *_window;
    ZXScreenPicker *_picker;
    NSTimer       *_refreshTimer;
    BOOL           isShown;
}

- (instancetype) init {
    self = [super init];
    if (self) {
        dispatch_async(dispatch_get_main_queue(), ^{
            _window = [[ZXPanelWindow alloc] init];
            _window.appOrientation = ^UIInterfaceOrientation {
                return (UIInterfaceOrientation)[Screen getScreenOrientation];
            };
            _window.panel.delegate = self;
            _window.panel.logo = [UIImage imageWithContentsOfFile:jbroot(@"/Applications/zxtouch.app/AppIcon60x60@3x.png")];
        });
    }
    return self;
}

#pragma mark Showing and hiding

- (void) show {
    isShown = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!isShown) return;
        [self readTheme];
        [_window.panel showTopFolder];
        [self refresh];
        [_window showInScene:[self scene]];
        if (!_refreshTimer) {
            _refreshTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
                [self refresh];
                [_window updatePlacement];
            }];
        }
    });
}

- (void) hide {
    isShown = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (isShown) return;
        [_refreshTimer invalidate];
        _refreshTimer = nil;
        [_window hide];
    });
}

- (BOOL) isShown { return isShown; }

- (void) readTheme {
    _window.style = ZXAppearanceStyle([NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/ZXTouch/config/tweak/config.plist"]);
}

- (void) updateTheme {
    dispatch_async(dispatch_get_main_queue(), ^{ [self readTheme]; });
}

- (UIWindowScene *) scene {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] && ((UIWindowScene *)scene).screen == [UIScreen mainScreen]) return (UIWindowScene *)scene;
    }
    return nil;
}

- (void) refresh {
    ZXPanelState state = isRecordingStart() ? ZXPanelStateRecording : (isScriptPlaying() ? ZXPanelStateRunning : ZXPanelStateIdle);
    [_window.panel setState:state
                runningPath:state == ZXPanelStateRunning ? currentScriptPath() : nil
                        run:currentScriptRun()
                      total:currentScriptTotalRuns()
                    elapsed:state == ZXPanelStateRecording ? CFAbsoluteTimeGetCurrent() - recordingStartTime() : 0];
}

#pragma mark ZXPanelDelegate

- (NSArray<ZXPanelItem *> *) panelItemsInFolder:(NSString *)folder {
    NSString *base = folder ?: getScriptsFolder();
    NSFileManager *files = [NSFileManager defaultManager];
    NSMutableArray<ZXPanelItem *> *items = [NSMutableArray array];
    NSArray *names = [[files contentsOfDirectoryAtPath:base error:nil] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [a.stringByDeletingPathExtension localizedStandardCompare:b.stringByDeletingPathExtension];
    }];
    for (NSString *name in names) {
        BOOL isFolder = NO;
        NSString *path = [base stringByAppendingPathComponent:name];
        if ([name hasPrefix:@"."] || ![files fileExistsAtPath:path isDirectory:&isFolder] || !isFolder) continue;
        ZXPanelItem *item = [[ZXPanelItem alloc] init];
        item.path = path;
        if ([name.pathExtension isEqualToString:@"bdl"]) {
            NSString *entry = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"info.plist"]][@"Entry"];
            item.name = name.stringByDeletingPathExtension;
            item.isRecording = [entry isKindOfClass:[NSString class]] && [entry.pathExtension.lowercaseString isEqualToString:@"raw"];
        } else {
            item.name = name;
            item.isFolder = YES;
        }
        [items addObject:item];
    }
    return items;
}

- (ZXPanelOptions *) panelOptionsForItem:(ZXPanelItem *)item {
    id all = [NSDictionary dictionaryWithContentsOfFile:SCRIPT_PLAY_CONFIG_PATH][kPanelOptionsKey];
    id saved = [all isKindOfClass:[NSDictionary class]] ? all[item.path] : nil;
    if (![saved isKindOfClass:[NSDictionary class]]) saved = nil;
    ZXPanelOptions *options = [[ZXPanelOptions alloc] init];
    options.runs = MAX([saved[@"runs"] integerValue], 1);
    options.speed = [saved[@"speed"] doubleValue] > 0 ? [saved[@"speed"] doubleValue] : 1;
    options.wait = MAX([saved[@"wait"] doubleValue], 0);
    return options;
}

- (void) panelRunItem:(ZXPanelItem *)item options:(ZXPanelOptions *)options {
    zxAppendRuntimeLog([NSString stringWithFormat:@"ZXTouch: panel run tapped. runs=%ld path=%@",
                        (long)(options ? options.runs : 1), item.path]);
    if (options) {
        NSMutableDictionary *config = [NSMutableDictionary dictionaryWithContentsOfFile:SCRIPT_PLAY_CONFIG_PATH] ?: [NSMutableDictionary dictionary];
        id all = config[kPanelOptionsKey];
        NSMutableDictionary *saved = [all isKindOfClass:[NSDictionary class]] ? [all mutableCopy] : [NSMutableDictionary dictionary];
        saved[item.path] = @{ @"runs": @(options.runs), @"speed": @(options.speed), @"wait": @(options.wait) };
        config[kPanelOptionsKey] = saved;
        [config writeToFile:SCRIPT_PLAY_CONFIG_PATH atomically:YES];
    }
    // The player counts repeats after the first run, the panel counts runs.
    int repeats = options ? (int)options.runs - 1 : 0;
    float speed = options && item.isRecording ? options.speed : 1.0f;
    float wait = options ? options.wait : 0.0f;
    NSString *path = item.path;
    [self hide];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *err = nil;
        playScriptWithSettings((UInt8 *)[path UTF8String], repeats, speed, wait, &err);
        if (err) {
            zxAppendRuntimeLog([@"ZXTouch: panel run failed: " stringByAppendingString:[err localizedDescription]]);
            showAlertBox(@"Error", [err localizedDescription], 999);
        }
    });
}

- (void) panelStop {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        if (isRecordingStart()) {
            // Out of the way while the name is typed, then back to show it.
            [self hide];
            stopRecordingAndAskForName(^{ [self show]; });
            return;
        }
        if (isScriptPlaying()) {
            NSError *err = nil;
            stopScriptPlaying(&err);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self refresh];
        });
    });
}

- (void) panelRecord {
    [self hide];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *err = nil;
        startRecording(0, &err);
        if (err) showAlertBox(@"Error", [NSString stringWithFormat:@"Unable to start recording: %@", [err localizedDescription]], 999);
    });
}

- (void) panelPickFromScreen {
    [self hide];
    // Long enough for the panel to be gone from the picture.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CGImageRef screen = [Screen createScreenShotCGImageRef];
        if (!screen) {
            showAlertBox(@"Error", @"Unable to take a picture of the screen.", 999);
            return;
        }
        _picker = [[ZXScreenPicker alloc] init];
        _picker.imageFolder = [getScriptsFolder() stringByAppendingPathComponent:@"images"];
        _picker.colorAt = ^NSDictionary *(CGImageRef image, int x, int y) {
            return [ColorPicker colorAtPositionFromCGImage:image x:x andY:y];
        };
        __weak PopupWindow *weakSelf = self;
        _picker.closed = ^{
            PopupWindow *strongSelf = weakSelf;
            if (strongSelf) strongSelf->_picker = nil;
        };
        [_picker showImage:screen inScene:[self scene] orientation:(UIInterfaceOrientation)[Screen getScreenOrientation]];
        CGImageRelease(screen);
    });
}

- (void) panelClose { [self hide]; }

@end

void updatePanelTheme() {
    extern PopupWindow *popupWindow;
    [popupWindow updateTheme];
}
