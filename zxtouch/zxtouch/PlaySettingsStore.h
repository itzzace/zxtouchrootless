#ifndef PlaySettingsStore_h
#define PlaySettingsStore_h

// Repeat, speed and wait are stored by path, once for the app and once for the
// panel. Shared by everything that can rename a script.

#import <Foundation/Foundation.h>

#ifndef ZX_PLAY_SETTINGS_PATH
#define ZX_PLAY_SETTINGS_PATH @"/var/mobile/Library/ZXTouch/config/tweak/script_play_settings.plist"
#endif

static inline void ZXPlaySettingsMove(NSString *source, NSString *target)
{
    NSMutableDictionary *config = [NSMutableDictionary dictionaryWithContentsOfFile:ZX_PLAY_SETTINGS_PATH];
    NSString *from = source.stringByStandardizingPath, *to = target.stringByStandardizingPath;
    if (!config || !from || !to) return;
    BOOL changed = NO;
    for (NSString *key in @[@"individual_configs", @"panel_options"]) {
        if (![config[key] isKindOfClass:[NSDictionary class]]) continue;
        NSMutableDictionary *all = [config[key] mutableCopy];
        for (NSString *path in [config[key] allKeys]) {
            NSString *plain = path.stringByStandardizingPath;
            if (![plain isEqualToString:from] && ![plain hasPrefix:[from stringByAppendingString:@"/"]]) continue;
            id settings = all[path];
            [all removeObjectForKey:path];
            all[[to stringByAppendingString:[plain substringFromIndex:from.length]]] = settings;
            changed = YES;
        }
        config[key] = all;
    }
    if (changed) [config writeToFile:ZX_PLAY_SETTINGS_PATH atomically:YES];
}

#endif
