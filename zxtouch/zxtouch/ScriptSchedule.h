#ifndef ScriptSchedule_h
#define ScriptSchedule_h

// When scripts start by themselves. Shared by the app, which edits this, and the
// tweak, which runs the scripts. The file maps a script's path to:
//   kind      "daily", "every" or "once". Missing when it only runs at start.
//   minutes   daily: a list of minutes after midnight
//   days      daily: weekdays from 1 (Sunday) to 7. Missing or empty is every day.
//   seconds   every: how long between runs
//   from      every: when it was set. Runs are counted from here.
//   date      once: when to run
//   at_start  also run when the home screen starts

#import <Foundation/Foundation.h>
#import <notify.h>

#ifndef ZX_SCHEDULE_PATH
#define ZX_SCHEDULE_PATH @"/var/mobile/Library/ZXTouch/config/tweak/schedule.plist"
#endif
#define ZX_SCHEDULE_CHANGED "com.zjx.zxtouch.schedule-changed"
#define ZX_SCHEDULE_SHORTEST 60

static inline NSMutableDictionary<NSString *, NSDictionary *> *ZXScheduleRead(void)
{
    NSMutableDictionary *schedule = [NSMutableDictionary dictionary];
    [[NSDictionary dictionaryWithContentsOfFile:ZX_SCHEDULE_PATH] enumerateKeysAndObjectsUsingBlock:^(id path, id entry, BOOL *stop) {
        if ([path isKindOfClass:[NSString class]] && [entry isKindOfClass:[NSDictionary class]]) schedule[path] = entry;
    }];
    return schedule;
}

static inline BOOL ZXScheduleWrite(NSDictionary *schedule)
{
    [[NSFileManager defaultManager] createDirectoryAtPath:[ZX_SCHEDULE_PATH stringByDeletingLastPathComponent]
                              withIntermediateDirectories:YES attributes:nil error:nil];
    if (![schedule writeToFile:ZX_SCHEDULE_PATH atomically:YES]) return NO;
    notify_post(ZX_SCHEDULE_CHANGED);
    return YES;
}

// nil removes it.
static inline BOOL ZXScheduleSet(NSString *path, NSDictionary *entry)
{
    NSMutableDictionary *schedule = ZXScheduleRead();
    schedule[path.stringByStandardizingPath] = entry;
    return ZXScheduleWrite(schedule);
}

// Keeps up with a renamed script or folder. A nil target means it was deleted.
static inline void ZXScheduleMove(NSString *source, NSString *target)
{
    NSMutableDictionary *schedule = ZXScheduleRead();
    NSString *from = source.stringByStandardizingPath, *to = target.stringByStandardizingPath;
    BOOL changed = NO;
    for (NSString *path in schedule.allKeys) {
        if (![path isEqualToString:from] && ![path hasPrefix:[from stringByAppendingString:@"/"]]) continue;
        NSDictionary *entry = schedule[path];
        [schedule removeObjectForKey:path];
        if (to) schedule[[to stringByAppendingString:[path substringFromIndex:from.length]]] = entry;
        changed = YES;
    }
    if (changed) ZXScheduleWrite(schedule);
}

static inline id ZXScheduleValue(NSDictionary *entry, NSString *key, Class type)
{
    return [entry[key] isKindOfClass:type] ? entry[key] : nil;
}

static inline NSArray<NSNumber *> *ZXScheduleDays(NSDictionary *entry)
{
    NSMutableOrderedSet *days = [NSMutableOrderedSet orderedSet];
    for (id day in ZXScheduleValue(entry, @"days", [NSArray class])) {
        if ([day isKindOfClass:[NSNumber class]] && [day integerValue] >= 1 && [day integerValue] <= 7) [days addObject:@([day integerValue])];
    }
    return days.count == 7 ? @[] : [days.array sortedArrayUsingSelector:@selector(compare:)];
}

static inline NSArray<NSNumber *> *ZXScheduleTimes(NSDictionary *entry)
{
    NSMutableOrderedSet *times = [NSMutableOrderedSet orderedSet];
    for (id time in ZXScheduleValue(entry, @"minutes", [NSArray class])) {
        if ([time isKindOfClass:[NSNumber class]] && [time integerValue] >= 0 && [time integerValue] < 24 * 60) [times addObject:@([time integerValue])];
    }
    return [times.array sortedArrayUsingSelector:@selector(compare:)];
}

// The first run after a moment, or nil if there is none.
static inline NSDate *ZXScheduleNext(NSDictionary *entry, NSDate *after, NSCalendar *calendar)
{
    NSString *kind = ZXScheduleValue(entry, @"kind", [NSString class]);
    if ([kind isEqualToString:@"once"]) {
        NSDate *date = ZXScheduleValue(entry, @"date", [NSDate class]);
        return [date compare:after] == NSOrderedDescending ? date : nil;
    }
    if ([kind isEqualToString:@"every"]) {
        NSDate *from = ZXScheduleValue(entry, @"from", [NSDate class]);
        double seconds = MAX(ZX_SCHEDULE_SHORTEST, [ZXScheduleValue(entry, @"seconds", [NSNumber class]) doubleValue]);
        if (!from) return nil;
        double passed = floor([after timeIntervalSinceDate:from] / seconds);
        return [from dateByAddingTimeInterval:(MAX(passed, 0) + 1) * seconds];
    }
    if ([kind isEqualToString:@"daily"]) {
        NSArray<NSNumber *> *days = ZXScheduleDays(entry);
        NSDate *first = nil;
        for (NSNumber *time in ZXScheduleTimes(entry)) {
            for (NSNumber *day in days.count ? days : @[@0]) {
                NSDateComponents *wanted = [[NSDateComponents alloc] init];
                wanted.hour = time.integerValue / 60;
                wanted.minute = time.integerValue % 60;
                wanted.second = 0;
                if (day.integerValue) wanted.weekday = day.integerValue;
                NSDate *date = [calendar nextDateAfterDate:after matchingComponents:wanted options:NSCalendarMatchNextTime];
                if (date && (!first || [date compare:first] == NSOrderedAscending)) first = date;
            }
        }
        return first;
    }
    return nil;
}

static inline NSString *ZXScheduleLength(NSInteger seconds)
{
    BOOL hours = seconds % 3600 == 0;
    NSInteger count = hours ? seconds / 3600 : MAX(1, seconds / 60);
    if (count == 1) return hours ? @"hour" : @"minute";
    return [NSString stringWithFormat:@"%ld %@", (long)count, hours ? @"hours" : @"minutes"];
}

// "Every day at 8:00 AM". nil when there is nothing to say.
static inline NSString *ZXScheduleText(NSDictionary *entry)
{
    NSString *kind = ZXScheduleValue(entry, @"kind", [NSString class]);
    BOOL atStart = [ZXScheduleValue(entry, @"at_start", [NSNumber class]) boolValue];
    NSString *text = nil;
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    if ([kind isEqualToString:@"every"]) {
        text = [@"Every " stringByAppendingString:ZXScheduleLength([ZXScheduleValue(entry, @"seconds", [NSNumber class]) integerValue])];
    } else if ([kind isEqualToString:@"once"]) {
        formatter.dateStyle = NSDateFormatterMediumStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        NSDate *date = ZXScheduleValue(entry, @"date", [NSDate class]);
        if (date) text = [@"Once, " stringByAppendingString:[formatter stringFromDate:date]];
    } else if ([kind isEqualToString:@"daily"]) {
        formatter.dateStyle = NSDateFormatterNoStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        NSMutableArray<NSString *> *times = [NSMutableArray array];
        for (NSNumber *minutes in ZXScheduleTimes(entry)) {
            NSDateComponents *time = [[NSDateComponents alloc] init];
            time.year = 2026; time.month = 1; time.day = 15;
            time.hour = minutes.integerValue / 60; time.minute = minutes.integerValue % 60;
            [times addObject:[formatter stringFromDate:[[NSCalendar currentCalendar] dateFromComponents:time]]];
        }
        if (times.count == 0) return atStart ? @"When the device starts" : nil;
        NSString *at = times.count > 3 ? [NSString stringWithFormat:@"%lu times", (unsigned long)times.count]
                                       : [@"at " stringByAppendingString:[times componentsJoinedByString:@", "]];
        NSArray<NSNumber *> *days = ZXScheduleDays(entry);
        NSString *when = @"Every day";
        if ([days isEqualToArray:@[@2, @3, @4, @5, @6]]) when = @"Weekdays";
        else if ([days isEqualToArray:@[@1, @7]]) when = @"Weekends";
        else if (days.count) {
            NSMutableArray *names = [NSMutableArray array];
            for (NSNumber *day in days) [names addObject:formatter.shortWeekdaySymbols[day.integerValue - 1]];
            when = [names componentsJoinedByString:@", "];
        }
        text = [NSString stringWithFormat:times.count > 3 ? @"%@, %@" : @"%@ %@", when, at];
    }
    if (!atStart) return text;
    return text ? [text stringByAppendingString:@", and at start"] : @"When the device starts";
}

#endif
