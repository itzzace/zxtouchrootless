//
//  TouchIndicatorConfigurationViewController.m
//  zxtouch
//
//  Created by Jason on 2021/1/19.
//

#import "TouchIndicatorConfigurationViewController.h"
#import "Config.h"
#import "Util.h"
#import "Socket.h"

@interface TouchIndicatorConfigurationViewController ()

@end

@implementation TouchIndicatorConfigurationViewController
{
    BOOL isShowing;
    NSMutableDictionary *config;
    Socket *springBoardSocket;
    UIView *previewDot;
    UILabel *previewLabel, *opacityLabel;
    NSArray<UIButton *> *colorButtons;
}

- (NSMutableDictionary *)defaultTouchIndicatorConfig {
    return [@{
        @"show": @(NO),
        @"show_coordinates": @(YES),
        @"color": [@{
            @"alpha": @(TOUCH_INDICATOR_DEFAULT_ALPHA),
            @"r": @(255),
            @"g": @(0),
            @"b": @(0)
        } mutableCopy]
    } mutableCopy];
}

- (void)loadConfig {
    config = [NSMutableDictionary dictionaryWithContentsOfFile:SPRINGBOARD_CONFIG_PATH];
    if (!config) config = [NSMutableDictionary dictionary];

    NSDictionary *existingTouchConfig = config[@"touch_indicator"];
    NSMutableDictionary *touchConfig = [existingTouchConfig isKindOfClass:[NSDictionary class]] ? [existingTouchConfig mutableCopy] : [self defaultTouchIndicatorConfig];

    NSDictionary *existingColorConfig = touchConfig[@"color"];
    NSMutableDictionary *colorConfig = [existingColorConfig isKindOfClass:[NSDictionary class]] ? [existingColorConfig mutableCopy] : [NSMutableDictionary dictionary];
    if (!colorConfig[@"alpha"]) colorConfig[@"alpha"] = @(TOUCH_INDICATOR_DEFAULT_ALPHA);
    if (!colorConfig[@"r"]) colorConfig[@"r"] = @(255);
    if (!colorConfig[@"g"]) colorConfig[@"g"] = @(0);
    if (!colorConfig[@"b"]) colorConfig[@"b"] = @(0);

    if (!touchConfig[@"show"]) touchConfig[@"show"] = @(NO);
    if (!touchConfig[@"show_coordinates"]) touchConfig[@"show_coordinates"] = @(YES);
    touchConfig[@"color"] = colorConfig;
    config[@"touch_indicator"] = touchConfig;
    isShowing = [touchConfig[@"show"] boolValue];

    [config writeToFile:SPRINGBOARD_CONFIG_PATH atomically:YES];
}

- (NSMutableDictionary *)touchIndicatorConfig {
    NSMutableDictionary *touchConfig = config[@"touch_indicator"];
    if (![touchConfig isKindOfClass:[NSMutableDictionary class]]) {
        [self loadConfig];
        touchConfig = config[@"touch_indicator"];
    }
    return touchConfig;
}

- (void)saveConfigAndReloadIndicator:(BOOL)reload {
    if (![config writeToFile:SPRINGBOARD_CONFIG_PATH atomically:YES]) {
        [Util showAlertBoxWithOneOption:self title:@"Error" message:@"Unable to write touch indicator settings." buttonString:@"OK"];
        return;
    }
    if (reload && isShowing) {
        [springBoardSocket send:@"262\r\n"];
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NSLocalizedString(@"touchIndicator", nil);
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    _tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    [self loadConfig];

    springBoardSocket = [[Socket alloc] init];
    [springBoardSocket connect:@"127.0.0.1" byPort:6000];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self loadConfig];
    [_tableView reloadData];
}

#pragma mark - Changes

- (void)switchCoordinatesStatus:(id)sender {
    [self touchIndicatorConfig][@"show_coordinates"] = @([(UISwitch *)sender isOn]);
    [self saveConfigAndReloadIndicator:YES];
    [self updatePreview];
}

- (void)switchTouchIndicatorStatus:(id)sender {
    isShowing = [(UISwitch *)sender isOn];
    [self touchIndicatorConfig][@"show"] = @(isShowing);
    [self saveConfigAndReloadIndicator:NO];
    [springBoardSocket send:isShowing ? @"261\r\n" : @"260\r\n"];
}

- (void)opacityChanged:(UISlider *)slider {
    float opacity = roundf(slider.value * 10) / 10;
    NSMutableDictionary *color = [self touchIndicatorConfig][@"color"];
    if (fabsf([color[@"alpha"] floatValue] - opacity) < 0.01f) return;
    color[@"alpha"] = @(opacity);
    [self saveConfigAndReloadIndicator:YES];
    [self updatePreview];
}

- (void)pickColor:(UIButton *)button {
    CGFloat red = 0, green = 0, blue = 0, alpha = 0;
    [[self colors][button.tag] getRed:&red green:&green blue:&blue alpha:&alpha];
    NSMutableDictionary *color = [self touchIndicatorConfig][@"color"];
    color[@"r"] = @(red * 255);
    color[@"g"] = @(green * 255);
    color[@"b"] = @(blue * 255);
    [self saveConfigAndReloadIndicator:YES];
    [self updatePreview];
}

#pragma mark - Color

- (NSArray<UIColor *> *)colors {
    return @[[UIColor redColor], [UIColor orangeColor], [UIColor yellowColor], [UIColor greenColor], [UIColor blueColor], [UIColor whiteColor], [UIColor blackColor]];
}

- (NSArray<NSString *> *)colorNames { return @[@"Red", @"Orange", @"Yellow", @"Green", @"Blue", @"White", @"Black"]; }

- (UIColor *)currentColorWithAlpha:(CGFloat)alpha {
    NSDictionary *color = [self touchIndicatorConfig][@"color"];
    return [UIColor colorWithRed:[color[@"r"] floatValue] / 255 green:[color[@"g"] floatValue] / 255 blue:[color[@"b"] floatValue] / 255 alpha:alpha];
}

- (void)updatePreview {
    CGFloat alpha = [[self touchIndicatorConfig][@"color"][@"alpha"] floatValue];
    previewDot.backgroundColor = [self currentColorWithAlpha:alpha];
    previewLabel.backgroundColor = previewDot.backgroundColor;
    previewLabel.hidden = ![[self touchIndicatorConfig][@"show_coordinates"] boolValue];
    opacityLabel.text = [NSString stringWithFormat:@"%d%%", (int)roundf(alpha * 100)];

    CGFloat red, green, blue, unused, r, g, b;
    [[self currentColorWithAlpha:1] getRed:&red green:&green blue:&blue alpha:&unused];
    for (UIButton *button in colorButtons) {
        [[self colors][button.tag] getRed:&r green:&g blue:&b alpha:&unused];
        BOOL selected = fabs(r - red) + fabs(g - green) + fabs(b - blue) < 0.02;
        button.superview.layer.borderColor = [(selected ? [UIColor labelColor] : [UIColor clearColor]) resolvedColorWithTraitCollection:self.traitCollection].CGColor;
        button.accessibilityTraits = UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : 0);
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self updatePreview];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? 2 : 3; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return section == 0 ? nil : @"Look"; }

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 1 && indexPath.row == 0 ? 110 : 56;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    // Five fixed rows, so there is nothing to gain from reusing cells.
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (indexPath.section == 0) {
        UISwitch *toggle = [[UISwitch alloc] init];
        BOOL first = indexPath.row == 0;
        cell.textLabel.text = first ? @"Show Touches" : @"Show Coordinates";
        cell.textLabel.font = [UIFont systemFontOfSize:16];
        toggle.accessibilityLabel = cell.textLabel.text;
        toggle.on = [[self touchIndicatorConfig][first ? @"show" : @"show_coordinates"] boolValue];
        [toggle addTarget:self action:first ? @selector(switchTouchIndicatorStatus:) : @selector(switchCoordinatesStatus:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
    } else if (indexPath.row == 0) {
        [self buildPreviewIn:cell.contentView];
    } else if (indexPath.row == 1) {
        [self buildColorsIn:cell.contentView];
    } else {
        [self buildOpacityIn:cell.contentView];
    }
    [self updatePreview];
    return cell;
}

- (void)add:(UIView *)view to:(UIView *)parent {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [parent addSubview:view];
}

// Drawn the way the indicator looks over an app.
- (void)buildPreviewIn:(UIView *)parent {
    UIView *back = [[UIView alloc] init];
    back.backgroundColor = [UIColor systemGray3Color];
    previewDot = [[UIView alloc] init];
    previewDot.layer.cornerRadius = 23;
    previewLabel = [[UILabel alloc] init];
    previewLabel.text = @" (585, 1200) ";
    previewLabel.textColor = [UIColor whiteColor];
    previewLabel.font = [UIFont systemFontOfSize:13];
    [self add:back to:parent];
    [self add:previewDot to:parent];
    [self add:previewLabel to:parent];
    [NSLayoutConstraint activateConstraints:@[
        [back.leadingAnchor constraintEqualToAnchor:parent.leadingAnchor],
        [back.trailingAnchor constraintEqualToAnchor:parent.trailingAnchor],
        [back.topAnchor constraintEqualToAnchor:parent.topAnchor],
        [back.bottomAnchor constraintEqualToAnchor:parent.bottomAnchor],
        [previewDot.centerXAnchor constraintEqualToAnchor:parent.centerXAnchor],
        [previewDot.centerYAnchor constraintEqualToAnchor:parent.centerYAnchor],
        [previewDot.widthAnchor constraintEqualToConstant:46],
        [previewDot.heightAnchor constraintEqualToConstant:46],
        [previewLabel.leadingAnchor constraintEqualToAnchor:previewDot.trailingAnchor constant:5],
        [previewLabel.topAnchor constraintEqualToAnchor:previewDot.centerYAnchor],
        [previewLabel.heightAnchor constraintEqualToConstant:20],
    ]];
}

- (void)buildColorsIn:(UIView *)parent {
    NSMutableArray *buttons = [NSMutableArray array];
    UIStackView *row = [[UIStackView alloc] init];
    row.distribution = UIStackViewDistributionEqualSpacing;
    row.alignment = UIStackViewAlignmentCenter;
    for (NSUInteger i = 0; i < [self colors].count; i++) {
        UIView *ring = [[UIView alloc] init];
        ring.layer.cornerRadius = 19;
        ring.layer.borderWidth = 2;
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = i;
        button.backgroundColor = [self colors][i];
        button.layer.cornerRadius = 14;
        button.layer.borderWidth = 1;
        button.layer.borderColor = [UIColor colorWithWhite:0.5 alpha:0.5].CGColor;
        button.accessibilityLabel = [self colorNames][i];
        [button addTarget:self action:@selector(pickColor:) forControlEvents:UIControlEventTouchUpInside];
        [self add:button to:ring];
        [NSLayoutConstraint activateConstraints:@[
            [ring.widthAnchor constraintEqualToConstant:38], [ring.heightAnchor constraintEqualToConstant:38],
            [button.widthAnchor constraintEqualToConstant:28], [button.heightAnchor constraintEqualToConstant:28],
            [button.centerXAnchor constraintEqualToAnchor:ring.centerXAnchor], [button.centerYAnchor constraintEqualToAnchor:ring.centerYAnchor],
        ]];
        [row addArrangedSubview:ring];
        [buttons addObject:button];
    }
    colorButtons = buttons;
    [self add:row to:parent];
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:parent.leadingAnchor constant:12],
        [row.centerYAnchor constraintEqualToAnchor:parent.centerYAnchor],
        [row.trailingAnchor constraintLessThanOrEqualToAnchor:parent.trailingAnchor constant:-12],
        [row.widthAnchor constraintLessThanOrEqualToConstant:400],
    ]];
    NSLayoutConstraint *fill = [row.trailingAnchor constraintEqualToAnchor:parent.trailingAnchor constant:-12];
    fill.priority = UILayoutPriorityDefaultHigh;
    fill.active = YES;
}

- (void)buildOpacityIn:(UIView *)parent {
    UILabel *title = [[UILabel alloc] init];
    title.text = @"Opacity";
    title.font = [UIFont systemFontOfSize:16];
    UISlider *slider = [[UISlider alloc] init];
    slider.minimumValue = 0.1f;
    slider.maximumValue = 1;
    slider.value = [[self touchIndicatorConfig][@"color"][@"alpha"] floatValue];
    slider.tintColor = [UIColor colorNamed:@"AccentColor"];
    slider.accessibilityLabel = title.text;
    [slider addTarget:self action:@selector(opacityChanged:) forControlEvents:UIControlEventValueChanged];
    opacityLabel = [[UILabel alloc] init];
    opacityLabel.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightRegular];
    opacityLabel.textColor = [UIColor secondaryLabelColor];
    opacityLabel.textAlignment = NSTextAlignmentRight;
    for (UIView *view in @[title, slider, opacityLabel]) [self add:view to:parent];
    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:parent.leadingAnchor constant:16],
        [title.widthAnchor constraintEqualToConstant:62],
        [slider.leadingAnchor constraintEqualToAnchor:title.trailingAnchor constant:14],
        [slider.trailingAnchor constraintEqualToAnchor:opacityLabel.leadingAnchor constant:-8],
        [opacityLabel.trailingAnchor constraintEqualToAnchor:parent.trailingAnchor constant:-16],
        [opacityLabel.widthAnchor constraintEqualToConstant:44],
        [title.centerYAnchor constraintEqualToAnchor:parent.centerYAnchor],
        [slider.centerYAnchor constraintEqualToAnchor:parent.centerYAnchor],
        [opacityLabel.centerYAnchor constraintEqualToAnchor:parent.centerYAnchor],
    ]];
}

@end
