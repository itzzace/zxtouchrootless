#ifndef ZX_SCRIPT_TOOLS_H
#define ZX_SCRIPT_TOOLS_H

#import <Foundation/Foundation.h>

// Smaller things scripts can ask for. Never called on the main thread.
//
// 1;;0 or 1                               let the screen turn off, or keep it on
// 2                                       vibrate
// 3;;play;;volume;;times;;path            play a sound. Also stop, pause and resume
// 4;;address                              open a link
// 5;;x;;y;;width;;height;;path            save the screen as a PNG
// 6;;path                                 add a picture to Photos
// 7;;bundle id                            app details, as JSON in base64
// 8                                       respring
// 9;;bundle id                            memory in MB. Without an app: used;;total
// 10;;JSON as base64                      show a form, see ZXFormView.h
NSString *zxScriptToolFromRawData(UInt8 *eventData, NSError **error);

#endif
