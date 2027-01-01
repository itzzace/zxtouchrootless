#ifndef AppearanceSetting_h
#define AppearanceSetting_h

// Light, dark, or whatever the device is using. Shared by the app and the panel
// through the tweak's config file.

#import <UIKit/UIKit.h>

#define ZX_APPEARANCE_KEY @"appearance"

static inline UIUserInterfaceStyle ZXAppearanceStyle(NSDictionary *config)
{
    NSString *choice = config[ZX_APPEARANCE_KEY];
    if ([choice isEqual:@"dark"]) return UIUserInterfaceStyleDark;
    if ([choice isEqual:@"light"]) return UIUserInterfaceStyleLight;
    // Older versions only had a Dark Mode switch. Off was also the default, so
    // only a switch that was turned on counts as a choice.
    if (!choice && [config[@"dark_mode"] boolValue]) return UIUserInterfaceStyleDark;
    return UIUserInterfaceStyleUnspecified;
}

#endif
