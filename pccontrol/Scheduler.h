#ifndef ZX_SCHEDULER_H
#define ZX_SCHEDULER_H

#import <Foundation/Foundation.h>

// Starts scripts by themselves. See ScriptSchedule.h for what is stored.
void zxStartScheduler(void);

// 1;;JSON as base64    set the schedule of a script
// 2;;script path       remove it
// 3                    list them, as JSON in base64
NSString *zxScheduleFromRawData(UInt8 *eventData, NSError **error);

#endif
