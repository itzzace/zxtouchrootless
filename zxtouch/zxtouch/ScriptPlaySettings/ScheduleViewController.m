#import "ScheduleViewController.h"
#import "../ScriptSchedule.h"
#import "../Util.h"

typedef NS_ENUM(NSInteger, ZXScheduleKind) { ZXScheduleOff, ZXScheduleDaily, ZXScheduleEvery, ZXScheduleOnce };
typedef NS_ENUM(NSInteger, ZXScheduleSection) { ZXScheduleSectionKind, ZXScheduleSectionDetail, ZXScheduleSectionStart };

// Seven round buttons, starting with the first day of the week here.
@interface ZXDaysCell : UITableViewCell
@property (nonatomic, strong) NSMutableSet<NSNumber *> *days;
@end

@implementation ZXDaysCell
{
    NSMutableArray<UIButton *> *_buttons;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier
{
    self = [super initWithStyle:style reuseIdentifier:identifier];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    _buttons = [NSMutableArray array];
    NSCalendar *calendar = [NSCalendar currentCalendar];
    for (NSInteger i = 0; i < 7; i++) {
        NSInteger day = (calendar.firstWeekday - 1 + i) % 7 + 1;
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = day;
        [button setTitle:calendar.veryShortStandaloneWeekdaySymbols[day - 1] forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        button.accessibilityLabel = calendar.standaloneWeekdaySymbols[day - 1];
        button.layer.cornerRadius = 19;
        [button addTarget:self action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
        [button.widthAnchor constraintEqualToConstant:38].active = YES;
        [button.heightAnchor constraintEqualToConstant:38].active = YES;
        [_buttons addObject:button];
    }
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:_buttons];
    row.distribution = UIStackViewDistributionEqualSpacing;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:row];
    NSLayoutConstraint *right = [row.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16];
    right.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16], right,
        [row.widthAnchor constraintLessThanOrEqualToConstant:420],
        [row.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:10],
        [row.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-10],
    ]];
    return self;
}

- (void)setDays:(NSMutableSet<NSNumber *> *)days
{
    _days = days;
    for (UIButton *button in _buttons) {
        BOOL on = [days containsObject:@(button.tag)];
        button.backgroundColor = on ? [UIColor colorNamed:@"AccentColor"] : [UIColor tertiarySystemFillColor];
        [button setTitleColor:on ? [UIColor whiteColor] : [UIColor labelColor] forState:UIControlStateNormal];
        button.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
    }
}

- (void)tap:(UIButton *)button
{
    NSNumber *day = @(button.tag);
    if (![_days containsObject:day]) [_days addObject:day];
    else if (_days.count > 1) [_days removeObject:day];     // at least one has to stay
    self.days = _days;
}
@end

@implementation ScheduleViewController
{
    NSString *_path;
    void (^_saved)(void);
    NSDictionary *_old;
    ZXScheduleKind _kind;
    NSMutableArray<UIDatePicker *> *_times;
    UIDatePicker *_date;
    NSMutableSet<NSNumber *> *_days;
    NSInteger _seconds;
    UISwitch *_atStart;
}

- (instancetype)initWithScript:(NSString *)path saved:(void (^)(void))saved
{
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    _path = path.stringByStandardizingPath;
    _saved = [saved copy];
    return self;
}

- (UIDatePicker *)pickerWithMode:(UIDatePickerMode)mode label:(NSString *)label
{
    UIDatePicker *picker = [[UIDatePicker alloc] init];
    picker.datePickerMode = mode;
    picker.preferredDatePickerStyle = UIDatePickerStyleCompact;
    picker.accessibilityLabel = label;
    [picker sizeToFit];
    return picker;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"Schedule";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(save)];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 50;
    [self.tableView registerClass:[ZXDaysCell class] forCellReuseIdentifier:@"Days"];

    _old = ZXScheduleRead()[_path] ?: @{};
    NSString *kind = ZXScheduleValue(_old, @"kind", [NSString class]);
    NSDictionary *kinds = @{ @"daily": @(ZXScheduleDaily), @"every": @(ZXScheduleEvery), @"once": @(ZXScheduleOnce) };
    _kind = kind ? [kinds[kind] integerValue] : ZXScheduleOff;

    _times = [NSMutableArray array];
    NSArray<NSNumber *> *times = ZXScheduleTimes(_old);
    for (NSNumber *minutes in times.count ? times : @[@(8 * 60)]) [self addTime:minutes.integerValue];
    _date = [self pickerWithMode:UIDatePickerModeDateAndTime label:@"Date and time"];
    _date.minimumDate = [NSDate date];
    _date.date = ZXScheduleValue(_old, @"date", [NSDate class]) ?: [NSDate dateWithTimeIntervalSinceNow:3600];
    NSArray *days = ZXScheduleDays(_old);
    _days = [NSMutableSet setWithArray:days.count ? days : @[@1, @2, @3, @4, @5, @6, @7]];
    _seconds = [ZXScheduleValue(_old, @"seconds", [NSNumber class]) integerValue] ?: 3600;
    _atStart = [[UISwitch alloc] init];
    _atStart.onTintColor = [UIColor colorNamed:@"AccentColor"];
    _atStart.on = [ZXScheduleValue(_old, @"at_start", [NSNumber class]) boolValue];
    _atStart.accessibilityLabel = @"Run when the device starts";
}

- (void)addTime:(NSInteger)minutes
{
    UIDatePicker *picker = [self pickerWithMode:UIDatePickerModeTime label:@"Time"];
    picker.date = [[NSCalendar currentCalendar] dateBySettingHour:minutes / 60 minute:minutes % 60 second:0 ofDate:[NSDate date] options:0] ?: [NSDate date];
    [_times addObject:picker];
}

- (NSInteger)minutesOf:(UIDatePicker *)picker
{
    NSDateComponents *time = [[NSCalendar currentCalendar] components:NSCalendarUnitHour | NSCalendarUnitMinute fromDate:picker.date];
    return time.hour * 60 + time.minute;
}

// The daily section is the times, then a button for one more, then the days.
- (BOOL)isTime:(NSIndexPath *)indexPath { return indexPath.section == ZXScheduleSectionDetail && _kind == ZXScheduleDaily && indexPath.row < _times.count; }
- (BOOL)isAddTime:(NSIndexPath *)indexPath { return indexPath.section == ZXScheduleSectionDetail && _kind == ZXScheduleDaily && indexPath.row == _times.count; }

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    if (section == ZXScheduleSectionKind) return 4;
    if (section == ZXScheduleSectionStart) return 1;
    return _kind == ZXScheduleOff ? 0 : (_kind == ZXScheduleDaily ? _times.count + 2 : 1);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (section == ZXScheduleSectionStart) return @"Runs after a restart once you jailbreak again, and after a respring.";
    if (section == ZXScheduleSectionDetail && _kind != ZXScheduleOff) {
        return @"The screen turns on by itself. If the device has a passcode, a Python script has to unlock it with device.unlock(), and recordings are skipped while it is locked.";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == ZXScheduleSectionDetail && _kind == ZXScheduleDaily && indexPath.row == _times.count + 1) {
        ZXDaysCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Days" forIndexPath:indexPath];
        cell.days = _days;
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (indexPath.section == ZXScheduleSectionKind) {
        cell.textLabel.text = @[@"Off", @"Daily", @"Every so often", @"Once"][indexPath.row];
        cell.accessoryType = indexPath.row == _kind ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        cell.tintColor = [UIColor colorNamed:@"AccentColor"];
        return cell;
    }
    if ([self isAddTime:indexPath]) {
        cell.textLabel.text = @"Add a time";
        cell.textLabel.textColor = [UIColor colorNamed:@"AccentColor"];
        cell.accessibilityTraits = UIAccessibilityTraitButton;
        return cell;
    }
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (indexPath.section == ZXScheduleSectionStart) {
        cell.textLabel.text = @"Run when the device starts";
        cell.textLabel.numberOfLines = 0;
        cell.accessoryView = _atStart;
    } else if (_kind == ZXScheduleDaily) {
        cell.textLabel.text = @"Time";
        cell.accessoryView = _times[indexPath.row];
    } else if (_kind == ZXScheduleOnce) {
        cell.textLabel.text = @"When";
        cell.accessoryView = _date;
    } else {
        cell.textLabel.text = @"Run every";
        cell.accessoryView = [self lengthButton];
    }
    return cell;
}

- (UIButton *)lengthButton
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    NSMutableArray *choices = [NSMutableArray array];
    NSMutableOrderedSet *lengths = [NSMutableOrderedSet orderedSetWithArray:@[@300, @600, @900, @1800, @3600, @7200, @10800, @14400, @21600, @28800, @43200, @86400]];
    [lengths addObject:@(_seconds)];    // one that was set from Python
    [lengths sortUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) { return [a compare:b]; }];
    __weak typeof(self) weakSelf = self;
    for (NSNumber *length in lengths) {
        UIAction *choice = [UIAction actionWithTitle:ZXScheduleLength(length.integerValue) image:nil identifier:nil handler:^(UIAction *action) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf->_seconds = length.integerValue;
            [strongSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:ZXScheduleSectionDetail] withRowAnimation:UITableViewRowAnimationNone];
        }];
        choice.state = length.integerValue == _seconds ? UIMenuElementStateOn : UIMenuElementStateOff;
        [choices addObject:choice];
    }
    button.menu = [UIMenu menuWithTitle:@"" children:choices];
    button.showsMenuAsPrimaryAction = YES;
    [button setTitle:[ZXScheduleLength(_seconds) stringByAppendingString:@" "] forState:UIControlStateNormal];
    [button setImage:[UIImage systemImageNamed:@"chevron.up.chevron.down" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    button.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    button.titleLabel.font = [UIFont systemFontOfSize:17];
    button.tintColor = [UIColor colorNamed:@"AccentColor"];
    [button sizeToFit];
    return button;
}

- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    return indexPath.section == ZXScheduleSectionKind || [self isAddTime:indexPath] ? indexPath : nil;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    if ([self isAddTime:indexPath]) [self addTime:([self minutesOf:_times.lastObject] + 60) % (24 * 60)];
    else _kind = indexPath.row;
    [tableView reloadData];
}

// A time can be swiped away, except for the last one.
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (![self isTime:indexPath] || _times.count < 2) return [UISwipeActionsConfiguration configurationWithActions:@[]];
    UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Remove" handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        [self->_times removeObjectAtIndex:indexPath.row];
        [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
        done(YES);
    }];
    return [UISwipeActionsConfiguration configurationWithActions:@[remove]];
}

#pragma mark - Done

- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)save
{
    NSMutableDictionary *entry = [NSMutableDictionary dictionary];
    if (_atStart.on) entry[@"at_start"] = @YES;
    if (_kind == ZXScheduleDaily) {
        NSMutableOrderedSet *times = [NSMutableOrderedSet orderedSet];
        for (UIDatePicker *picker in _times) [times addObject:@([self minutesOf:picker])];
        entry[@"kind"] = @"daily";
        entry[@"minutes"] = [times.array sortedArrayUsingSelector:@selector(compare:)];
        if (_days.count < 7) entry[@"days"] = [_days.allObjects sortedArrayUsingSelector:@selector(compare:)];
    } else if (_kind == ZXScheduleEvery) {
        BOOL same = [_old[@"kind"] isEqual:@"every"] && [_old[@"seconds"] isEqual:@(_seconds)] && _old[@"from"];
        entry[@"kind"] = @"every";
        entry[@"seconds"] = @(_seconds);
        entry[@"from"] = same ? _old[@"from"] : [NSDate date];
    } else if (_kind == ZXScheduleOnce) {
        // The picker has no seconds, but keeps the ones it was given.
        NSDate *date = [NSDate dateWithTimeIntervalSinceReferenceDate:floor(_date.date.timeIntervalSinceReferenceDate / 60) * 60];
        if (date.timeIntervalSinceNow <= 0) {
            [Util showAlertBoxWithOneOption:self title:@"Pick a later time" message:@"That time has already passed." buttonString:@"OK"];
            return;
        }
        entry[@"kind"] = @"once";
        entry[@"date"] = date;
    }
    if (!ZXScheduleSet(_path, entry.count ? entry : nil)) {
        [Util showAlertBoxWithOneOption:self title:@"Error" message:@"Unable to save the schedule." buttonString:@"OK"];
        return;
    }
    if (_saved) _saved();
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end
