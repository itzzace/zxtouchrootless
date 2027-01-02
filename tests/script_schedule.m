// Checks the schedule rules in zxtouch/zxtouch/ScriptSchedule.h.
#undef NDEBUG
#include <assert.h>
#import <Foundation/Foundation.h>
static NSString *gPath;
#define ZX_SCHEDULE_PATH gPath
#import "../zxtouch/zxtouch/ScriptSchedule.h"
#define ZX_PLAY_SETTINGS_PATH [gPath stringByAppendingString:@".play"]
#import "../zxtouch/zxtouch/PlaySettingsStore.h"

static NSCalendar *calendar;

static NSDate *at(NSString *text) {
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = calendar.timeZone;
    formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [formatter dateFromString:text];
}

static void next(NSDictionary *entry, NSString *after, NSString *expected) {
    NSDate *found = ZXScheduleNext(entry, at(after), calendar);
    if (expected ? ![found isEqual:at(expected)] : found != nil) {
        NSLog(@"%@ after %@ gave %@, not %@", entry, after, found, expected);
        abort();
    }
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        calendar.timeZone = [NSTimeZone timeZoneWithName:@"America/New_York"];

        NSDictionary *daily = @{ @"kind": @"daily", @"minutes": @[@510] };
        next(daily, @"2026-06-10 08:29:59", @"2026-06-10 08:30:00");
        next(daily, @"2026-06-10 08:30:00", @"2026-06-11 08:30:00");
        next(@{ @"kind": @"daily", @"minutes": @[@0] }, @"2026-12-31 12:00:00", @"2027-01-01 00:00:00");
        NSDictionary *twice = @{ @"kind": @"daily", @"minutes": @[@1200, @510, @510, @-5, @"x"] };
        next(twice, @"2026-06-10 09:00:00", @"2026-06-10 20:00:00");
        next(twice, @"2026-06-10 20:00:00", @"2026-06-11 08:30:00");
        // 2026-06-10 is a Wednesday.
        next(@{ @"kind": @"daily", @"minutes": @[@510], @"days": @[@2, @4] }, @"2026-06-10 09:00:00", @"2026-06-15 08:30:00");
        next(@{ @"kind": @"daily", @"minutes": @[@510], @"days": @[@2, @4] }, @"2026-06-10 07:00:00", @"2026-06-10 08:30:00");
        next(@{ @"kind": @"daily", @"minutes": @[@510], @"days": @[@9, @"x"] }, @"2026-06-10 09:00:00", @"2026-06-11 08:30:00");
        // 2:30 does not exist on the night the clocks go forward.
        next(@{ @"kind": @"daily", @"minutes": @[@150] }, @"2026-03-08 00:00:00", @"2026-03-08 03:00:00");
        next(daily, @"2026-03-07 09:00:00", @"2026-03-08 08:30:00");

        NSDictionary *every = @{ @"kind": @"every", @"seconds": @7200, @"from": at(@"2026-06-10 10:00:00") };
        next(every, @"2026-06-10 10:00:00", @"2026-06-10 12:00:00");
        next(every, @"2026-06-10 12:00:00", @"2026-06-10 14:00:00");
        next(every, @"2026-06-10 13:59:59", @"2026-06-10 14:00:00");
        next(every, @"2026-06-09 00:00:00", @"2026-06-10 12:00:00");
        next(@{ @"kind": @"every", @"seconds": @1, @"from": at(@"2026-06-10 10:00:00") }, @"2026-06-10 10:00:30", @"2026-06-10 10:01:00");

        NSDictionary *once = @{ @"kind": @"once", @"date": at(@"2026-06-10 10:00:00") };
        next(once, @"2026-06-10 09:00:00", @"2026-06-10 10:00:00");
        next(once, @"2026-06-10 10:00:00", nil);

        // Files can be edited by hand.
        for (NSDictionary *bad in @[@{}, @{ @"kind": @5 }, @{ @"kind": @"daily", @"minutes": @[@2000] }, @{ @"kind": @"every" },
                                    @{ @"kind": @"once", @"date": @"soon" }, @{ @"at_start": @YES }]) next(bad, @"2026-06-10 10:00:00", nil);

        assert([ZXScheduleText(every) isEqual:@"Every 2 hours"]);
        assert([ZXScheduleText(@{ @"kind": @"every", @"seconds": @3600 }) isEqual:@"Every hour"]);
        assert([ZXScheduleText(@{ @"kind": @"every", @"seconds": @5400 }) isEqual:@"Every 90 minutes"]);
        assert([ZXScheduleText(@{ @"kind": @"daily", @"minutes": @[@510], @"days": @[@2, @3, @4, @5, @6] }) hasPrefix:@"Weekdays at "]);
        assert([ZXScheduleText(@{ @"at_start": @YES }) isEqual:@"When the device starts"]);
        assert(ZXScheduleText(@{}) == nil);

        gPath = @(argv[1]);
        assert(ZXScheduleSet(@"/s/Games/A.bdl", daily) && ZXScheduleSet(@"/s//Games2.bdl/", every));
        assert([ZXScheduleRead()[@"/s/Games2.bdl"] isEqual:every]);
        ZXScheduleMove(@"/s/Games", @"/s/Old games");
        assert([ZXScheduleRead()[@"/s/Old games/A.bdl"] isEqual:daily] && ZXScheduleRead().count == 2);
        ZXScheduleMove(@"/s/Old games/", nil);
        assert(ZXScheduleRead().count == 1);
        assert(ZXScheduleSet(@"/s/Games2.bdl", nil) && ZXScheduleRead().count == 0);

        NSDictionary *twice50 = @{ @"repeat_times": @"49" };
        [@{ @"individual_configs": @{ @"/s/Games/A.bdl": twice50, @"/s/Games2.bdl": @{} }, @"panel_options": @{ @"/s//Games/A.bdl/": twice50 }, @"other": @1 } writeToFile:ZX_PLAY_SETTINGS_PATH atomically:YES];
        ZXPlaySettingsMove(@"/s/Games/", @"/s/Old");
        NSDictionary *settings = [NSDictionary dictionaryWithContentsOfFile:ZX_PLAY_SETTINGS_PATH];
        assert([settings[@"individual_configs"] isEqual:(@{ @"/s/Old/A.bdl": twice50, @"/s/Games2.bdl": @{} })]);
        assert([settings[@"panel_options"] isEqual:(@{ @"/s/Old/A.bdl": twice50 })] && [settings[@"other"] isEqual:@1]);
        puts("ok");
    }
    return 0;
}
