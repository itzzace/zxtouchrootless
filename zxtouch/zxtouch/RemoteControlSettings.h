#ifndef RemoteControlSettings_h
#define RemoteControlSettings_h

// Shared by the app, which edits these settings, and the tweak, which enforces
// them. A missing or unreadable file means remote control is off.

#import <Foundation/Foundation.h>
#import <notify.h>

#ifndef ZX_REMOTE_CONTROL_PATH
#define ZX_REMOTE_CONTROL_PATH @"/var/mobile/Library/ZXTouch/config/tweak/remote_control.plist"
#endif
#define ZX_REMOTE_CONTROL_CHANGED "com.zjx.zxtouch.remote-control-changed"

static inline NSDictionary *ZXRemoteControlRead(void)
{
    NSDictionary *stored = [NSDictionary dictionaryWithContentsOfFile:ZX_REMOTE_CONTROL_PATH];
    return [stored isKindOfClass:[NSDictionary class]] ? stored : @{};
}

static inline BOOL ZXRemoteControlIsEnabled(void)
{
    id value = ZXRemoteControlRead()[@"enabled"];
    return [value isKindOfClass:[NSNumber class]] && [value boolValue];
}

// nil means no password was ever chosen. An empty string means the user chose
// to have none.
static inline NSString *ZXRemoteControlPassword(void)
{
    id value = ZXRemoteControlRead()[@"password"];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static inline NSString *ZXRemoteControlRandomPassword(void)
{
    // Leaves out characters that are easy to mix up when typed by hand.
    static const char alphabet[] = "abcdefghjkmnpqrstuvwxyz23456789";
    NSMutableString *password = [NSMutableString string];
    for (int i = 0; i < 12; i++) {
        if (i > 0 && i % 4 == 0) [password appendString:@"-"];
        [password appendFormat:@"%c", alphabet[arc4random_uniform(sizeof(alphabet) - 1)]];
    }
    return password;
}

static inline BOOL ZXRemoteControlSave(BOOL enabled, NSString *password)
{
    NSFileManager *files = [NSFileManager defaultManager];
    [files createDirectoryAtPath:[ZX_REMOTE_CONTROL_PATH stringByDeletingLastPathComponent]
     withIntermediateDirectories:YES attributes:nil error:nil];
    NSDictionary *settings = @{ @"enabled": @(enabled), @"password": password ?: @"" };
    if (![settings writeToFile:ZX_REMOTE_CONTROL_PATH atomically:YES]) return NO;
    [files setAttributes:@{ NSFilePosixPermissions: @(0600) } ofItemAtPath:ZX_REMOTE_CONTROL_PATH error:nil];
    notify_post(ZX_REMOTE_CONTROL_CHANGED);
    return YES;
}

#endif
