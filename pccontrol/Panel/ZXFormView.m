#import "ZXFormView.h"
#import "ZXPanelWindow.h"

static UIColor *formRed(void) { return [UIColor colorWithRed:0.75 green:0 blue:0.07 alpha:1]; }

static NSString *textOf(id value) { return [value isKindOfClass:[NSString class]] ? value : [value isKindOfClass:[NSNumber class]] ? [value stringValue] : @""; }

@interface ZXFormViewController () <UITextFieldDelegate>
@end

@implementation ZXFormViewController
{
    NSDictionary *_form;
    NSMutableDictionary *_values;
    void (^_done)(NSDictionary *);
    NSMutableDictionary<NSString *, UITextField *> *_fields;
    UIView *_stage, *_card;    // the stage is the screen, turned like the app in front
    UIScrollView *_scroll;
    NSLayoutConstraint *_top, *_bottom;
}

- (instancetype)initWithForm:(NSDictionary *)form answers:(NSDictionary *)answers done:(void (^)(NSDictionary *))done
{
    self = [super init];
    _form = form;
    _done = [done copy];
    _values = [NSMutableDictionary dictionary];
    _fields = [NSMutableDictionary dictionary];
    for (NSDictionary *field in [self questions]) {
        NSString *name = field[@"name"];
        id value = field[@"value"], last = answers[name];
        // An old answer only counts if it still fits the question.
        if ([field[@"type"] isEqual:@"choice"]) {
            if ([field[@"options"] containsObject:last]) value = last;
        } else if (last && [last isKindOfClass:[value isKindOfClass:[NSString class]] ? [NSString class] : [NSNumber class]]) {
            value = last;
        }
        _values[name] = value ?: @"";
    }
    return self;
}

- (NSArray<NSDictionary *> *)questions
{
    NSMutableArray *questions = [NSMutableArray array];
    for (id field in _form[@"fields"]) {
        if (![field isKindOfClass:[NSDictionary class]] || ![field[@"name"] isKindOfClass:[NSString class]]) continue;
        if ([field[@"type"] isEqual:@"choice"] && ![field[@"options"] isKindOfClass:[NSArray class]]) continue;
        [questions addObject:field];
    }
    return questions;
}

- (UILabel *)labelWithText:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight color:(UIColor *)color
{
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    _card = [[UIView alloc] init];
    _card.backgroundColor = [UIColor systemGroupedBackgroundColor];
    _card.layer.cornerRadius = 26;
    _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.clipsToBounds = YES;

    UIStackView *rows = [[UIStackView alloc] init];
    rows.axis = UILayoutConstraintAxisVertical;
    rows.spacing = 10;
    UILabel *title = [self labelWithText:textOf(_form[@"title"]) size:20 weight:UIFontWeightBold color:[UIColor labelColor]];
    title.accessibilityTraits = UIAccessibilityTraitHeader;
    [rows addArrangedSubview:title];
    [rows setCustomSpacing:4 afterView:title];
    NSString *message = textOf(_form[@"message"]);
    if (message.length) [rows addArrangedSubview:[self labelWithText:message size:14 weight:UIFontWeightRegular color:[UIColor secondaryLabelColor]]];
    [rows setCustomSpacing:16 afterView:rows.arrangedSubviews.lastObject];
    for (NSDictionary *field in [self questions]) [rows addArrangedSubview:[self rowForField:field]];

    _scroll = [[UIScrollView alloc] init];
    _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    _scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [_scroll addSubview:rows];
    UIButton *cancel = [self buttonWithTitle:@"Cancel" color:[UIColor tertiarySystemFillColor] text:[UIColor labelColor] action:@selector(cancel)];
    UIButton *ok = [self buttonWithTitle:textOf(_form[@"button"]).length ? textOf(_form[@"button"]) : @"OK" color:formRed() text:[UIColor whiteColor] action:@selector(finish)];
    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[cancel, ok]];
    buttons.spacing = 10;
    buttons.distribution = UIStackViewDistributionFillEqually;

    for (UIView *view in @[_card, rows, _scroll, buttons]) view.translatesAutoresizingMaskIntoConstraints = NO;
    _stage = [[UIView alloc] initWithFrame:self.view.bounds];
    [self.view addSubview:_stage];
    [_stage addSubview:_card];
    [_card addSubview:_scroll];
    [_card addSubview:buttons];
    UILayoutGuide *content = _scroll.contentLayoutGuide;
    NSLayoutConstraint *fits = [_scroll.heightAnchor constraintEqualToAnchor:content.heightAnchor];
    fits.priority = UILayoutPriorityDefaultHigh - 10;    // scrolls before it squeezes the text
    NSLayoutConstraint *wide = [_card.widthAnchor constraintEqualToAnchor:_stage.widthAnchor constant:-32];
    wide.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *middle = [_card.centerYAnchor constraintEqualToAnchor:_stage.centerYAnchor];
    middle.priority = UILayoutPriorityDefaultLow;
    _top = [_card.topAnchor constraintGreaterThanOrEqualToAnchor:_stage.topAnchor constant:12];
    _bottom = [_card.bottomAnchor constraintLessThanOrEqualToAnchor:_stage.bottomAnchor constant:-20];
    [NSLayoutConstraint activateConstraints:@[
        fits, wide, middle, _top, _bottom,
        [_card.widthAnchor constraintLessThanOrEqualToConstant:420],
        [_card.centerXAnchor constraintEqualToAnchor:_stage.centerXAnchor],
        [_scroll.topAnchor constraintEqualToAnchor:_card.topAnchor],
        [_scroll.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor],
        [_scroll.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor],
        [rows.topAnchor constraintEqualToAnchor:content.topAnchor constant:22],
        [rows.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:18],
        [rows.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-18],
        [rows.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-6],
        [rows.widthAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.widthAnchor constant:-36],
        [buttons.topAnchor constraintEqualToAnchor:_scroll.bottomAnchor constant:10],
        [buttons.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:18],
        [buttons.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-18],
        [buttons.bottomAnchor constraintEqualToAnchor:_card.bottomAnchor constant:-18],
        [buttons.heightAnchor constraintEqualToConstant:48],
    ]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardMoved:) name:UIKeyboardWillChangeFrameNotification object:nil];
}

// SpringBoard's own windows don't turn with the app, so the contents do.
- (BOOL)shouldAutorotate { return NO; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    UIScreen *screen = self.view.window.screen ?: UIScreen.mainScreen;
    CGSize size = screen.fixedCoordinateSpace.bounds.size;
    BOOL sideways = UIInterfaceOrientationIsLandscape(self.orientation);
    _stage.transform = CGAffineTransformIdentity;
    _stage.bounds = CGRectMake(0, 0, sideways ? size.height : size.width, sideways ? size.width : size.height);
    _stage.center = CGPointMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds));
    _stage.transform = CGAffineTransformMakeRotation(ZXPanelAngleForOrientation(self.orientation) - ZXPanelAngleBetween(self.view, screen.fixedCoordinateSpace));
    _top.constant = sideways ? 12 : MAX(self.view.safeAreaInsets.top, 20) + 8;
}

- (UIButton *)buttonWithTitle:(NSString *)title color:(UIColor *)color text:(UIColor *)text action:(SEL)action
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:text forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    button.backgroundColor = color;
    button.layer.cornerRadius = 24;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UIView *)rowForField:(NSDictionary *)field
{
    NSString *name = field[@"name"], *type = textOf(field[@"type"]);
    UIView *row = [[UIView alloc] init];
    row.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    row.layer.cornerRadius = 14;
    row.layer.cornerCurve = kCACornerCurveContinuous;
    UILabel *label = [self labelWithText:name size:16 weight:UIFontWeightRegular color:[UIColor labelColor]];
    UIView *control;
    BOOL below = NO;
    __weak typeof(self) weakSelf = self;
    if ([type isEqualToString:@"switch"]) {
        UISwitch *toggle = [[UISwitch alloc] init];
        toggle.onTintColor = formRed();
        toggle.on = [_values[name] boolValue];
        toggle.accessibilityLabel = name;
        [toggle addAction:[UIAction actionWithHandler:^(UIAction *action) {
            __strong typeof(weakSelf) form = weakSelf;
            if (form) form->_values[name] = @(((UISwitch *)action.sender).on);
        }] forControlEvents:UIControlEventValueChanged];
        control = toggle;
    } else if ([type isEqualToString:@"choice"]) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.showsMenuAsPrimaryAction = YES;
        button.tintColor = formRed();
        button.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
        button.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        button.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
        [button setImage:[UIImage systemImageNamed:@"chevron.up.chevron.down" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
        [self fillChoice:button field:field];
        control = button;
    } else {
        UITextField *input = [[UITextField alloc] init];
        BOOL number = [type isEqualToString:@"number"];
        input.text = textOf(_values[name]);
        input.font = [UIFont systemFontOfSize:16];
        input.accessibilityLabel = name;
        input.delegate = self;
        input.returnKeyType = UIReturnKeyDone;
        input.clearButtonMode = UITextFieldViewModeWhileEditing;
        input.autocorrectionType = UITextAutocorrectionTypeNo;
        if (number) {
            // The plain number pad has no minus.
            input.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
            input.textAlignment = NSTextAlignmentRight;
            [input.widthAnchor constraintEqualToConstant:120].active = YES;
        } else {
            below = YES;
            label.font = [UIFont systemFontOfSize:13];
            label.textColor = [UIColor secondaryLabelColor];
        }
        _fields[name] = input;
        control = input;
    }
    for (UIView *view in @[label, control]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [row addSubview:view];
    }
    if (!below) [control setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [label setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    NSMutableArray *constraints = [NSMutableArray arrayWithArray:@[
        [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [control.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-14],
    ]];
    if (below) {
        [constraints addObjectsFromArray:@[
            [label.topAnchor constraintEqualToAnchor:row.topAnchor constant:9],
            [label.trailingAnchor constraintLessThanOrEqualToAnchor:row.trailingAnchor constant:-16],
            [control.leadingAnchor constraintEqualToAnchor:label.leadingAnchor],
            [control.topAnchor constraintEqualToAnchor:label.bottomAnchor],
            [control.heightAnchor constraintEqualToConstant:34],
            [control.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-3],
        ]];
    } else {
        [constraints addObjectsFromArray:@[
            [row.heightAnchor constraintGreaterThanOrEqualToConstant:52],
            [label.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor constant:10],
            [label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [label.trailingAnchor constraintLessThanOrEqualToAnchor:control.leadingAnchor constant:-12],
            [control.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [control.widthAnchor constraintLessThanOrEqualToAnchor:row.widthAnchor multiplier:0.6],
        ]];
    }
    [NSLayoutConstraint activateConstraints:constraints];
    return row;
}

- (void)fillChoice:(UIButton *)button field:(NSDictionary *)field
{
    NSString *name = field[@"name"];
    NSMutableArray *choices = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    __weak UIButton *weakButton = button;
    for (id option in field[@"options"]) {
        UIAction *choice = [UIAction actionWithTitle:textOf(option) image:nil identifier:nil handler:^(UIAction *action) {
            __strong typeof(weakSelf) form = weakSelf;
            if (!form) return;
            form->_values[name] = option;
            [form fillChoice:weakButton field:field];
        }];
        choice.state = [option isEqual:_values[name]] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [choices addObject:choice];
    }
    button.menu = [UIMenu menuWithTitle:@"" children:choices];
    [button setTitle:[textOf(_values[name]) stringByAppendingString:@" "] forState:UIControlStateNormal];
    button.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", name, textOf(_values[name])];
}

#pragma mark - Keyboard

- (void)keyboardMoved:(NSNotification *)note
{
    CGRect keyboard = [_stage convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    // A keyboard along another side of the stage does not cover its bottom.
    BOOL below = CGRectGetWidth(keyboard) >= CGRectGetWidth(_stage.bounds) * 0.9 && CGRectGetMinY(keyboard) > 0;
    CGFloat covered = below ? MAX(0, CGRectGetMaxY(_stage.bounds) - CGRectGetMinY(keyboard)) : 0;
    _bottom.constant = -(covered > 0 ? covered + 12 : 20);
    [UIView animateWithDuration:[note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] animations:^{ [self.view layoutIfNeeded]; }];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field
{
    [field resignFirstResponder];
    return YES;
}

#pragma mark - Done

- (void)answer:(NSDictionary *)answers
{
    void (^done)(NSDictionary *) = _done;
    _done = nil;
    [self.view endEditing:YES];
    if (done) done(answers);
}

- (void)cancel { [self answer:nil]; }

- (void)finish
{
    for (NSDictionary *field in [self questions]) {
        UITextField *input = _fields[field[@"name"]];
        if (!input) continue;
        NSString *text = input.text ?: @"";
        if (![field[@"type"] isEqual:@"number"]) {
            _values[field[@"name"]] = text;
            continue;
        }
        // Some regions type decimals with a comma.
        NSScanner *scanner = [NSScanner scannerWithString:[text stringByReplacingOccurrencesOfString:@"," withString:@"."]];
        double number = 0;
        BOOL whole = [field[@"whole"] boolValue];
        if (![scanner scanDouble:&number] || !scanner.atEnd || !isfinite(number) || (whole && (number != floor(number) || fabs(number) > 1e15))) {
            UIView *row = input.superview;
            row.layer.borderWidth = 1.5;
            row.layer.borderColor = formRed().CGColor;
            [input becomeFirstResponder];
            UINotificationFeedbackGenerator *buzz = [[UINotificationFeedbackGenerator alloc] init];
            [buzz notificationOccurred:UINotificationFeedbackTypeError];
            return;
        }
        input.superview.layer.borderWidth = 0;
        _values[field[@"name"]] = whole ? @((long long)number) : @(number);
    }
    [self answer:_values];
}

@end
