#ifndef NetworkFolderSettings_h
#define NetworkFolderSettings_h

// Opens the scripts folder on a computer, as a WebDAV network folder. Shared by
// the app, which edits these settings, and the tweak, which runs the server. A
// missing or unreadable file means it is off.

#import <Foundation/Foundation.h>
#import <notify.h>

#ifndef ZX_NETWORK_FOLDER_PATH
#define ZX_NETWORK_FOLDER_PATH @"/var/mobile/Library/ZXTouch/config/tweak/network_folder.plist"
#endif
#define ZX_NETWORK_FOLDER_CHANGED "com.zjx.zxtouch.network-folder-changed"
#define ZX_NETWORK_FOLDER_PORT 8082
#define ZX_NETWORK_FOLDER_USER @"zxtouch"

static inline id ZXNetworkFolderValue(NSString *key, Class type)
{
    id value = [NSDictionary dictionaryWithContentsOfFile:ZX_NETWORK_FOLDER_PATH][key];
    return [value isKindOfClass:type] ? value : nil;
}

static inline BOOL ZXNetworkFolderIsEnabled(void) { return [ZXNetworkFolderValue(@"enabled", [NSNumber class]) boolValue]; }

// nil means no password was ever chosen. An empty string means the user chose
// to have none.
static inline NSString *ZXNetworkFolderPassword(void) { return ZXNetworkFolderValue(@"password", [NSString class]); }

static inline BOOL ZXNetworkFolderSave(BOOL enabled, NSString *password)
{
    NSFileManager *files = [NSFileManager defaultManager];
    [files createDirectoryAtPath:[ZX_NETWORK_FOLDER_PATH stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
    if (![@{ @"enabled": @(enabled), @"password": password ?: @"" } writeToFile:ZX_NETWORK_FOLDER_PATH atomically:YES]) return NO;
    [files setAttributes:@{ NSFilePosixPermissions: @(0600) } ofItemAtPath:ZX_NETWORK_FOLDER_PATH error:nil];
    notify_post(ZX_NETWORK_FOLDER_CHANGED);
    return YES;
}

#endif
