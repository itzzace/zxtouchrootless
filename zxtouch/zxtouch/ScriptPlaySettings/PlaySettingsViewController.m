//
//  PlaySettingsViewController.m
//  zxtouch
//
//  How a script runs when it is started from the app or a button trigger.
//

#import "PlaySettingsViewController.h"
#import "PlaySettingsNavigationController.h"
#import "Config.h"
#import "Util.h"

typedef NS_ENUM(NSInteger, ZXPlayField) { ZXPlayFieldRepeat, ZXPlayFieldSpeed, ZXPlayFieldWait };

// A title and hint with - value + on the right. The value can also be typed.
@interface ZXStepperCell : UITableViewCell <UITextFieldDelegate>
@property (nonatomic, copy) void (^changed)(double value);
@property (nonatomic, assign) double value, minimum, maximum;
@property (nonatomic, assign) BOOL whole;
- (void)setTitle:(NSString *)title hint:(NSString *)hint;
@end

@implementation ZXStepperCell
{
    UILabel *_title, *_hint;
    UITextField *_field;
    UIButton *_less, *_more;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier
{
    self = [super initWithStyle:style reuseIdentifier:identifier];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    _title = [[UILabel alloc] init];
    _title.font = [UIFont systemFontOfSize:16];
    _hint = [[UILabel alloc] init];
    _hint.font = [UIFont systemFontOfSize:13];
    _hint.textColor = [UIColor secondaryLabelColor];
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[_title, _hint]];
    text.axis = UILayoutConstraintAxisVertical;
    text.spacing = 2;

    _less = [self buttonWithSymbol:@"minus" action:@selector(tapLess)];
    _more = [self buttonWithSymbol:@"plus" action:@selector(tapMore)];
    _field = [[UITextField alloc] init];
    _field.font = [UIFont monospacedDigitSystemFontOfSize:16 weight:UIFontWeightSemibold];
    _field.textAlignment = NSTextAlignmentCenter;
    _field.adjustsFontSizeToFitWidth = YES;
    _field.delegate = self;
    [_field addTarget:self action:@selector(typed) forControlEvents:UIControlEventEditingChanged];
    UIStackView *stepper = [[UIStackView alloc] initWithArrangedSubviews:@[_less, _field, _more]];
    stepper.backgroundColor = [UIColor tertiarySystemFillColor];
    stepper.layer.cornerRadius = 19;

    for (UIView *view in @[text, stepper]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [text.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16],
        [text.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:13],
        [text.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-13],
        [text.trailingAnchor constraintLessThanOrEqualToAnchor:stepper.leadingAnchor constant:-10],
        [stepper.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-14],
        [stepper.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        [stepper.heightAnchor constraintEqualToConstant:38],
        [_less.widthAnchor constraintEqualToConstant:42],
        [_more.widthAnchor constraintEqualToConstant:42],
        [_field.widthAnchor constraintEqualToConstant:58],
    ]];
    return self;
}

- (UIButton *)buttonWithSymbol:(NSString *)symbol action:(SEL)action
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:symbol withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    button.tintColor = [UIColor colorNamed:@"AccentColor"];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)setTitle:(NSString *)title hint:(NSString *)hint
{
    _title.text = title;
    _hint.text = hint;
    _field.accessibilityLabel = title;
    _less.accessibilityLabel = [@"Less " stringByAppendingString:title.lowercaseString];
    _more.accessibilityLabel = [@"More " stringByAppendingString:title.lowercaseString];
}

- (void)setWhole:(BOOL)whole
{
    _whole = whole;
    _field.keyboardType = whole ? UIKeyboardTypeNumberPad : UIKeyboardTypeDecimalPad;
}

- (void)setValue:(double)value
{
    _value = MIN(MAX(value, _minimum), _maximum);
    if (!_field.isEditing) _field.text = [NSString stringWithFormat:@"%g", round(_value * 100) / 100];
    _less.enabled = _value > _minimum;
    _more.enabled = _value < _maximum;
}

- (void)stepBy:(int)direction
{
    [_field resignFirstResponder];
    double size = _whole || _minimum == 0 ? 1 : (_value < 1 || (_value == 1 && direction < 0) ? 0.25 : 0.5);
    self.value = _value + direction * size;
    if (self.changed) self.changed(_value);
}

- (void)tapLess { [self stepBy:-1]; }
- (void)tapMore { [self stepBy:1]; }

- (void)typed
{
    // Some regions type decimals with a comma.
    NSString *text = [_field.text stringByReplacingOccurrencesOfString:@"," withString:@"."];
    if (text.length == 0) return;
    self.value = text.doubleValue;
    if (self.changed) self.changed(_value);
}

- (void)textFieldDidEndEditing:(UITextField *)field { self.value = _value; }
@end

@interface PlaySettingsViewController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation PlaySettingsViewController
{
    NSArray<NSNumber *> *_fields;
    double _values[3];
}

- (NSString *)scriptPath { return ((PlaySettingsNavigationController *)self.navigationController).path; }

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = NSLocalizedString(@"playSettings", nil);
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    _tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    _tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    _tableView.rowHeight = UITableViewAutomaticDimension;
    [_tableView registerClass:[ZXStepperCell class] forCellReuseIdentifier:@"Stepper"];

    // Only recordings have a speed. Python scripts set their own pace.
    NSString *entry = [NSDictionary dictionaryWithContentsOfFile:[[self scriptPath] stringByAppendingPathComponent:@"info.plist"]][@"Entry"];
    BOOL recording = [entry isKindOfClass:[NSString class]] && [entry.pathExtension.lowercaseString isEqualToString:@"raw"];
    _fields = recording ? @[@(ZXPlayFieldRepeat), @(ZXPlayFieldSpeed), @(ZXPlayFieldWait)] : @[@(ZXPlayFieldRepeat), @(ZXPlayFieldWait)];

    NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:SCRIPT_PLAY_CONFIG_PATH][@"individual_configs"][[self scriptPath]];
    // The file stores how many times to run again after the first time.
    _values[ZXPlayFieldRepeat] = [saved[@"repeat_times"] integerValue] + 1;
    _values[ZXPlayFieldSpeed] = [saved[@"speed"] doubleValue] > 0 ? [saved[@"speed"] doubleValue] : 1;
    _values[ZXPlayFieldWait] = [saved[@"interval"] doubleValue];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _fields.count; }

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    return @"Used when you run this script from the app or a button trigger. The panel keeps its own settings.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    ZXPlayField field = _fields[indexPath.row].integerValue;
    ZXStepperCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Stepper" forIndexPath:indexPath];
    [cell setTitle:@[@"Repeat", @"Speed", @"Wait"][field] hint:@[@"Total runs", @"1 is normal", @"Seconds between runs"][field]];
    cell.whole = field == ZXPlayFieldRepeat;
    cell.minimum = field == ZXPlayFieldRepeat ? 1 : (field == ZXPlayFieldSpeed ? 0.1 : 0);
    cell.maximum = field == ZXPlayFieldRepeat ? 99999 : (field == ZXPlayFieldSpeed ? 100 : 86400);
    cell.value = _values[field];
    __weak typeof(self) weakSelf = self;
    cell.changed = ^(double value) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) strongSelf->_values[field] = value;
    };
    return cell;
}

- (IBAction)cancelButtonClicked:(id)sender { [self dismissViewControllerAnimated:YES completion:nil]; }

- (IBAction)doneButtonClicked:(id)sender
{
    [self.view endEditing:YES];
    NSMutableDictionary *config = [NSMutableDictionary dictionaryWithContentsOfFile:SCRIPT_PLAY_CONFIG_PATH] ?: [NSMutableDictionary dictionary];
    id saved = config[@"individual_configs"];
    NSMutableDictionary *scripts = [saved isKindOfClass:[NSDictionary class]] ? [saved mutableCopy] : [NSMutableDictionary dictionary];
    scripts[[self scriptPath]] = @{
        @"repeat_times": [NSString stringWithFormat:@"%ld", (long)_values[ZXPlayFieldRepeat] - 1],
        @"speed": [NSString stringWithFormat:@"%g", _values[ZXPlayFieldSpeed]],
        @"interval": [NSString stringWithFormat:@"%g", _values[ZXPlayFieldWait]],
    };
    config[@"individual_configs"] = scripts;
    if (![config writeToFile:SCRIPT_PLAY_CONFIG_PATH atomically:YES]) {
        [Util showAlertBoxWithOneOption:self title:@"Error" message:@"Unable to save the play settings." buttonString:@"OK"];
        return;
    }
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end
