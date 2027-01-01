#ifndef ZX_DEVICE_CONTROL_H
#define ZX_DEVICE_CONTROL_H

#import <Foundation/Foundation.h>

// Apps, buttons and the lock screen. None of this may be called on the main
// thread, because it waits for SpringBoard to finish what was asked.

// 1;;bundle id             close an app           -> 1 if it was open, 0 if not
// 2;;bundle id             is an app open         -> 1 or 0
// 3                        what is on the screen  -> bundle id;;locked;;screen on
// 4;;buttons;;milliseconds press a button, or several at once with commas between
// 5                        lock
// 6;;passcode              unlock. The passcode can be empty.
NSString *zxDeviceControlFromRawData(UInt8 *eventData, NSError **error);

BOOL zxDeviceIsLocked(void);

// 0 when it is not running, -1 when there is no such app.
pid_t zxPidOfApplication(NSString *identifier);

// The app on the screen, or nil on the home screen. Can be called anywhere.
id zxFrontApplication(void);

// Turns on the screen, and opens the lock screen. Returns nil when it worked,
// otherwise what went wrong.
NSString *zxUnlockDevice(NSString *passcode);

// Presses sent by a script also reach the tweak's own button listener, where
// they would open the panel or stop the script.
BOOL zxButtonPressIsOurs(long usage);

#endif
