#import "ZXPanelView.h"

static const CGFloat kRowHeight = 46, kRowGap = 6, kSideInset = 10, kWideColumn = 250;

static UIColor *panelColor(UIColor *light, UIColor *dark)
{
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
    }];
}

static UIColor *panelRGB(int hex)
{
    return [UIColor colorWithRed:((hex >> 16) & 255) / 255.0 green:((hex >> 8) & 255) / 255.0 blue:(hex & 255) / 255.0 alpha:1];
}

static UIColor *panelRed(void) { return panelRGB(0xBF0013); }
// The dark red is hard to see on black, so small icons and text get a brighter one.
static UIColor *panelAccent(void) { return panelColor(panelRed(), panelRGB(0xFF3B47)); }
static UIColor *panelBack(void) { return panelColor(UIColor.whiteColor, panelRGB(0x161618)); }
static UIColor *panelFill(void) { return panelColor(panelRGB(0xF1F1F4), panelRGB(0x232327)); }
static UIColor *panelPressed(void) { return panelColor(panelRGB(0xE2E2E7), panelRGB(0x343439)); }
static UIColor *panelText(void) { return panelColor(panelRGB(0x111111), panelRGB(0xF2F2F3)); }
static UIColor *panelMuted(void) { return panelColor(panelRGB(0x6A6A72), panelRGB(0xA4A4AC)); }
static UIColor *panelLine(void) { return panelColor([UIColor colorWithWhite:0 alpha:0.1], [UIColor colorWithWhite:1 alpha:0.1]); }
static UIColor *panelGreen(void) { return panelColor(panelRGB(0x1C8443), panelRGB(0x48C773)); }

static UIImage *panelSymbol(NSString *name, CGFloat size)
{
    return [UIImage systemImageNamed:name withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightSemibold]];
}

static UILabel *panelLabel(CGFloat size, UIFontWeight weight, UIColor *color)
{
    UILabel *label = [[UILabel alloc] init];
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    return label;
}

static NSString *panelNumber(double value)
{
    NSNumberFormatter *format = [[NSNumberFormatter alloc] init];
    format.maximumFractionDigits = 2;
    format.minimumIntegerDigits = 1;
    return [format stringFromNumber:@(value)];
}

@implementation ZXPanelItem
@end

@implementation ZXPanelOptions
@end

// A rounded button with an optional icon, used for every button in the panel.
@interface ZXPanelButton : UIButton
@property (nonatomic, strong) UIColor *fill;
@property (nonatomic, strong) UIColor *pressedFill;
@property (nonatomic, assign) CGFloat radius;
@end

@implementation ZXPanelButton
+ (instancetype)buttonWithAction:(void (^)(void))action
{
    ZXPanelButton *button = [self buttonWithType:UIButtonTypeCustom];
    button.adjustsImageWhenHighlighted = NO;
    button.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [button addAction:[UIAction actionWithHandler:^(__kindof UIAction *sender) { action(); }]
     forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)setTitle:(NSString *)title symbol:(NSString *)symbol size:(CGFloat)size color:(UIColor *)color iconColor:(UIColor *)iconColor
{
    [self setTitle:title forState:UIControlStateNormal];
    [self setTitleColor:color forState:UIControlStateNormal];
    [self setImage:symbol ? panelSymbol(symbol, size) : nil forState:UIControlStateNormal];
    self.tintColor = iconColor ?: color;
    CGFloat gap = title.length && symbol ? 3 : 0;
    self.imageEdgeInsets = UIEdgeInsetsMake(0, -gap, 0, gap);
    self.titleEdgeInsets = UIEdgeInsetsMake(0, gap, 0, -gap);
}

- (void)setFill:(UIColor *)fill { _fill = fill; self.backgroundColor = fill; }
- (void)setRadius:(CGFloat)radius { _radius = radius; self.layer.cornerRadius = radius; }

- (void)setHighlighted:(BOOL)highlighted
{
    [super setHighlighted:highlighted];
    if (self.pressedFill) self.backgroundColor = highlighted ? self.pressedFill : self.fill;
    else self.alpha = highlighted ? 0.55 : 1;
}
@end

@interface ZXPanelRow : UIControl
@property (nonatomic, strong) ZXPanelItem *item;
@property (nonatomic, strong) ZXPanelButton *more;
@property (nonatomic, assign) BOOL running;
@property (nonatomic, assign) BOOL blocked; // something else is running
@end

@implementation ZXPanelRow
{
    UILabel *_name;
    UIImageView *_folder, *_icon;
    UIView *_stop;
}

- (instancetype)initWithItem:(ZXPanelItem *)item more:(void (^)(void))more
{
    self = [super initWithFrame:CGRectZero];
    _item = item;
    self.backgroundColor = panelFill();
    self.layer.cornerRadius = 13;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.isAccessibilityElement = NO;

    _name = panelLabel(15, UIFontWeightRegular, panelText());
    _name.text = item.name;
    _name.accessibilityTraits = UIAccessibilityTraitButton;
    [self addSubview:_name];
    if (item.isFolder) {
        _folder = [[UIImageView alloc] initWithImage:panelSymbol(@"folder.fill", 15)];
        _folder.tintColor = panelAccent();
        [self addSubview:_folder];
    } else {
        _more = [ZXPanelButton buttonWithAction:more];
        [_more setTitle:nil symbol:@"ellipsis" size:14 color:panelMuted() iconColor:nil];
        _more.accessibilityLabel = [NSString stringWithFormat:@"Options for %@", item.name];
        [self addSubview:_more];
    }
    _stop = [[UIView alloc] init];
    _stop.backgroundColor = panelRed();
    _stop.layer.cornerRadius = 16;
    _stop.userInteractionEnabled = NO;
    [self addSubview:_stop];
    _icon = [[UIImageView alloc] init];
    _icon.contentMode = UIViewContentModeCenter;
    [self addSubview:_icon];
    [self update];
    return self;
}

- (void)setRunning:(BOOL)running { if (_running != running) { _running = running; [self update]; } }
- (void)setBlocked:(BOOL)blocked { if (_blocked != blocked) { _blocked = blocked; [self update]; } }

- (void)update
{
    _stop.hidden = !_running;
    _icon.image = _item.isFolder ? panelSymbol(@"chevron.right", 13) : panelSymbol(_running ? @"stop.fill" : @"play.fill", _running ? 11 : 13);
    _icon.tintColor = _running ? UIColor.whiteColor : (_item.isFolder ? panelMuted() : panelAccent());
    _icon.alpha = _blocked && !_item.isFolder ? 0.3 : 1;
    self.layer.borderWidth = _running ? 1.5 : 0;
    self.layer.borderColor = [panelGreen() resolvedColorWithTraitCollection:self.traitCollection].CGColor;
    _name.accessibilityLabel = _item.isFolder ? [_item.name stringByAppendingString:@", folder"]
        : [NSString stringWithFormat:_running ? @"Stop %@" : @"Run %@", _item.name];
    _more.hidden = _running;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous { [super traitCollectionDidChange:previous]; [self update]; }

- (void)setHighlighted:(BOOL)highlighted
{
    [super setHighlighted:highlighted];
    self.backgroundColor = highlighted ? panelPressed() : panelFill();
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height, left = 12;
    if (_folder) { _folder.frame = CGRectMake(10, (h - 20) / 2, 24, 20); _folder.contentMode = UIViewContentModeCenter; left = 42; }
    _icon.frame = CGRectMake(w - 40, (h - 32) / 2, 32, 32);
    _stop.frame = _icon.frame;
    _more.frame = CGRectMake(w - 84, 0, 44, h);
    CGFloat right = _item.isFolder || _running ? w - 46 : w - 84;
    _name.frame = CGRectMake(left, 0, right - left, h);
}
@end

typedef NS_ENUM(NSInteger, ZXPanelScreen) { ZXPanelScreenList, ZXPanelScreenOptions, ZXPanelScreenKeypad };
typedef NS_ENUM(NSInteger, ZXPanelField) { ZXPanelFieldRuns, ZXPanelFieldSpeed, ZXPanelFieldWait };

@implementation ZXPanelView
{
    UIView *_grabber, *_divider;
    UIImageView *_logoView;
    UILabel *_title, *_status, *_section;
    ZXPanelButton *_action, *_close, *_back, *_pick;
    NSInteger _run, _total;
    UIScrollView *_scroll;
    ZXPanelScreen _screen;
    ZXPanelState _state;
    NSString *_runningPath;
    NSMutableArray<ZXPanelItem *> *_folders;
    NSArray<ZXPanelRow *> *_rows;
    UILabel *_empty;
    ZXPanelItem *_optionItem;
    ZXPanelOptions *_options;
    ZXPanelField _field;
    NSMutableString *_typed;
    CGPoint _listOffset;
    CGSize _builtSize;
}

+ (CGSize)sizeForScreen:(CGSize)screen
{
    CGFloat shortSide = MIN(screen.width, screen.height);
    if (shortSide >= 600) return CGSizeMake(340, MIN(540, screen.height - 60));
    if (screen.width > screen.height) return CGSizeMake(MIN(600, screen.width - 60), MIN(330, screen.height - 40));
    return CGSizeMake(MIN(290, screen.width - 30), MIN(430, screen.height - 100));
}

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    _folders = [NSMutableArray array];
    self.backgroundColor = panelBack();
    self.layer.cornerRadius = 26;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.borderWidth = 1;
    self.clipsToBounds = YES;

    _dragArea = [[UIView alloc] init];
    [self addSubview:_dragArea];
    _grabber = [[UIView alloc] init];
    _grabber.backgroundColor = panelMuted();
    _grabber.alpha = 0.5;
    _grabber.layer.cornerRadius = 2.5;
    _grabber.userInteractionEnabled = NO;
    [self addSubview:_grabber];
    _divider = [[UIView alloc] init];
    _divider.backgroundColor = panelLine();
    [self addSubview:_divider];
    _logoView = [[UIImageView alloc] init];
    _logoView.backgroundColor = panelRed();
    _logoView.layer.cornerRadius = 8;
    _logoView.clipsToBounds = YES;
    [self addSubview:_logoView];
    _title = panelLabel(15, UIFontWeightSemibold, panelText());
    [self addSubview:_title];
    _status = panelLabel(12, UIFontWeightRegular, panelMuted());
    [self addSubview:_status];

    __weak typeof(self) weakSelf = self;
    _action = [ZXPanelButton buttonWithAction:^{ [weakSelf tapAction]; }];
    [self addSubview:_action];
    _close = [ZXPanelButton buttonWithAction:^{ [weakSelf.delegate panelClose]; }];
    [_close setTitle:nil symbol:@"xmark" size:13 color:panelMuted() iconColor:nil];
    _close.accessibilityLabel = @"Close panel";
    [self addSubview:_close];
    _section = panelLabel(13, UIFontWeightSemibold, panelMuted());
    _section.text = @"Scripts";
    _section.accessibilityTraits = UIAccessibilityTraitHeader;
    [self addSubview:_section];
    _back = [ZXPanelButton buttonWithAction:^{ [weakSelf goBack]; }];
    _back.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    _back.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:_back];
    _pick = [ZXPanelButton buttonWithAction:^{ [weakSelf.delegate panelPickFromScreen]; }];
    [_pick setTitle:@"Pick" symbol:@"viewfinder" size:13 color:panelAccent() iconColor:nil];
    _pick.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    _pick.accessibilityLabel = @"Pick a point, color or image from the screen";
    [self addSubview:_pick];
    _scroll = [[UIScrollView alloc] init];
    _scroll.alwaysBounceVertical = NO;
    _scroll.delaysContentTouches = NO;
    // The panel floats, so the notch and home bar must not push its rows around.
    _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    // iOS 26 and later blur rows near the edges. Set by name because the SDK
    // this is built with is older than that.
    for (NSString *edge in @[@"topEdgeEffect", @"leftEdgeEffect", @"bottomEdgeEffect", @"rightEdgeEffect"]) {
        if (![_scroll respondsToSelector:NSSelectorFromString(edge)]) continue;
        id effect = [_scroll valueForKey:edge];
        if ([effect respondsToSelector:NSSelectorFromString(@"setHidden:")]) [effect setValue:@YES forKey:@"hidden"];
    }
    [self addSubview:_scroll];
    [self updateHeader:0];
    return self;
}

- (void)setLogo:(UIImage *)logo { _logo = logo; _logoView.image = logo; }

- (void)traitCollectionDidChange:(UITraitCollection *)previous
{
    [super traitCollectionDidChange:previous];
    self.layer.borderColor = [panelLine() resolvedColorWithTraitCollection:self.traitCollection].CGColor;
}

#pragma mark State

- (void)setState:(ZXPanelState)state runningPath:(NSString *)path run:(NSInteger)run total:(NSInteger)total elapsed:(NSTimeInterval)elapsed
{
    _run = run;
    _total = total;
    BOOL changed = _state != state;
    _state = state;
    _runningPath = [path copy];
    [self updateHeader:elapsed];
    [self updateRows];
    // The Run button there is only available while nothing else is running.
    if (changed && _screen == ZXPanelScreenOptions) [self showOptions];
}

- (void)updateHeader:(NSTimeInterval)elapsed
{
    if (_state == ZXPanelStateRunning) {
        _title.text = [_runningPath.lastPathComponent stringByDeletingPathExtension] ?: @"Script";
        _status.text = _total > 1 ? [NSString stringWithFormat:@"Run %ld of %ld", (long)_run, (long)_total] : @"Running";
        _status.textColor = panelGreen();
        [_action setTitle:@"Stop" symbol:@"stop.fill" size:12 color:UIColor.whiteColor iconColor:nil];
    } else if (_state == ZXPanelStateRecording) {
        NSInteger seconds = MAX(0, (NSInteger)elapsed);
        _title.text = @"ZXTouch";
        _status.text = [NSString stringWithFormat:@"Recording, %ld:%02ld", (long)(seconds / 60), (long)(seconds % 60)];
        _status.textColor = panelAccent();
        [_action setTitle:@"Save" symbol:@"stop.fill" size:12 color:UIColor.whiteColor iconColor:nil];
    } else {
        _title.text = @"ZXTouch";
        _status.text = @"Ready";
        _status.textColor = panelMuted();
        [_action setTitle:@"Record" symbol:@"circle.fill" size:12 color:panelText() iconColor:panelAccent()];
    }
    BOOL busy = _state != ZXPanelStateIdle;
    _action.fill = busy ? panelRed() : panelFill();
    _action.pressedFill = busy ? panelRGB(0x93000F) : panelPressed();
    [self setNeedsLayout];
}

- (void)updateRows
{
    for (ZXPanelRow *row in _rows) {
        row.running = _state == ZXPanelStateRunning && [row.item.path.stringByStandardizingPath isEqualToString:_runningPath.stringByStandardizingPath];
        row.blocked = _state != ZXPanelStateIdle && !row.running;
    }
}

- (void)tapAction
{
    if (_state == ZXPanelStateIdle) [self.delegate panelRecord];
    else [self.delegate panelStop];
}

#pragma mark Screens

- (void)showTopFolder
{
    [_folders removeAllObjects];
    _listOffset = CGPointZero;
    [self showList];
}

- (void)goBack
{
    if (_screen == ZXPanelScreenKeypad) { [self showOptions]; return; }
    if (_screen == ZXPanelScreenOptions) { [self showList]; _scroll.contentOffset = _listOffset; return; }
    [_folders removeLastObject];
    [self showList];
}

- (void)startScreen:(ZXPanelScreen)screen title:(NSString *)title
{
    _screen = screen;
    for (UIView *view in _scroll.subviews.copy) if (view.tag == 1) [view removeFromSuperview];
    _rows = @[];
    _empty = nil;
    _scroll.contentOffset = CGPointZero;
    _section.hidden = title != nil;
    _back.hidden = title == nil;
    _pick.hidden = screen != ZXPanelScreenList;
    [_back setTitle:title symbol:@"chevron.left" size:13 color:panelAccent() iconColor:nil];
    _back.accessibilityLabel = title ? [NSString stringWithFormat:@"Back from %@", title] : nil;
}

- (void)addContent:(UIView *)view { view.tag = 1; [_scroll addSubview:view]; }

- (void)showList
{
    ZXPanelItem *folder = _folders.lastObject;
    [self startScreen:ZXPanelScreenList title:folder.name];
    NSMutableArray *rows = [NSMutableArray array];
    for (ZXPanelItem *item in [self.delegate panelItemsInFolder:folder.path]) {
        __weak typeof(self) weakSelf = self;
        ZXPanelRow *row = [[ZXPanelRow alloc] initWithItem:item more:^{ [weakSelf openOptions:item]; }];
        __weak ZXPanelRow *weakRow = row;
        [row addAction:[UIAction actionWithHandler:^(__kindof UIAction *sender) { [weakSelf tapRow:weakRow]; }]
      forControlEvents:UIControlEventTouchUpInside];
        [self addContent:row];
        [rows addObject:row];
    }
    _rows = rows;
    if (rows.count == 0) {
        _empty = panelLabel(13.5, UIFontWeightRegular, panelMuted());
        _empty.numberOfLines = 0;
        _empty.textAlignment = NSTextAlignmentCenter;
        _empty.text = folder ? @"This folder is empty" : @"No scripts yet.\nTap Record to make one, or add one in the ZXTouch app.";
        [self addContent:_empty];
    }
    [self updateRows];
    [self setNeedsLayout];
}

- (void)tapRow:(ZXPanelRow *)row
{
    if (row.item.isFolder) {
        [_folders addObject:row.item];
        [self showList];
    } else if (row.running) {
        [self.delegate panelStop];
    } else if (!row.blocked) {
        [self.delegate panelRunItem:row.item options:nil];
    }
}

- (void)openOptions:(ZXPanelItem *)item
{
    _listOffset = _scroll.contentOffset;
    _optionItem = item;
    _options = [self.delegate panelOptionsForItem:item];
    [self showOptions];
}

- (void)showOptions
{
    [self startScreen:ZXPanelScreenOptions title:_optionItem.name];
    _builtSize = CGSizeZero;
    [self setNeedsLayout];
}

- (void)buildOptions
{
    CGFloat w = _scroll.bounds.size.width, y = 0, height = 60;
    NSArray *fields = _optionItem.isRecording ? @[@(ZXPanelFieldRuns), @(ZXPanelFieldSpeed), @(ZXPanelFieldWait)]
                                              : @[@(ZXPanelFieldRuns), @(ZXPanelFieldWait)];
    for (NSNumber *number in fields) {
        ZXPanelField field = number.integerValue;
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(kSideInset, y, w - 2 * kSideInset, height)];
        UILabel *name = panelLabel(15, UIFontWeightMedium, panelText());
        name.text = @[@"Repeat", @"Speed", @"Wait"][field];
        name.frame = CGRectMake(6, 11, 110, 20);
        UILabel *hint = panelLabel(12, UIFontWeightRegular, panelMuted());
        hint.text = @[@"Total runs", @"1x is normal", @"Between runs"][field];
        hint.frame = CGRectMake(6, 31, 110, 16);
        [line addSubview:name];
        [line addSubview:hint];

        UIView *pill = [[UIView alloc] initWithFrame:CGRectMake(line.bounds.size.width - 142, 11, 140, 38)];
        pill.backgroundColor = panelFill();
        pill.layer.cornerRadius = 19;
        __weak typeof(self) weakSelf = self;
        ZXPanelButton *less = [ZXPanelButton buttonWithAction:^{ [weakSelf step:field by:-1]; }];
        ZXPanelButton *plus = [ZXPanelButton buttonWithAction:^{ [weakSelf step:field by:1]; }];
        ZXPanelButton *value = [ZXPanelButton buttonWithAction:^{ [weakSelf openKeypad:field]; }];
        [less setTitle:nil symbol:@"minus" size:12 color:panelAccent() iconColor:nil];
        [plus setTitle:nil symbol:@"plus" size:12 color:panelAccent() iconColor:nil];
        [value setTitle:[self textForField:field] symbol:nil size:0 color:panelText() iconColor:nil];
        value.titleLabel.adjustsFontSizeToFitWidth = YES;
        less.accessibilityLabel = [@"Less " stringByAppendingString:name.text.lowercaseString];
        plus.accessibilityLabel = [@"More " stringByAppendingString:name.text.lowercaseString];
        value.accessibilityLabel = [NSString stringWithFormat:@"%@, %@, type a number", name.text, [self textForField:field]];
        less.frame = CGRectMake(0, 0, 38, 38);
        value.frame = CGRectMake(38, 0, 64, 38);
        plus.frame = CGRectMake(102, 0, 38, 38);
        [pill addSubview:less];
        [pill addSubview:value];
        [pill addSubview:plus];
        [line addSubview:pill];
        UIView *rule = [[UIView alloc] initWithFrame:CGRectMake(0, height - 1, line.bounds.size.width, 1)];
        rule.backgroundColor = panelLine();
        [line addSubview:rule];
        [self addContent:line];
        y += height;
    }
    y += 16;
    __weak typeof(self) weakSelf = self;
    ZXPanelButton *run = [ZXPanelButton buttonWithAction:^{ [weakSelf runWithOptions]; }];
    NSString *title = _options.runs == 1 ? @"Run once" : [NSString stringWithFormat:@"Run %@ times", panelNumber(_options.runs)];
    [run setTitle:title symbol:@"play.fill" size:13 color:UIColor.whiteColor iconColor:nil];
    run.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    run.fill = panelRed();
    run.pressedFill = panelRGB(0x93000F);
    run.radius = 23;
    run.frame = CGRectMake(kSideInset, y, w - 2 * kSideInset, 46);
    run.enabled = _state == ZXPanelStateIdle;
    run.alpha = run.enabled ? 1 : 0.4;
    [self addContent:run];
    _scroll.contentSize = CGSizeMake(w, y + 46 + 12);
}

- (void)runWithOptions { [self.delegate panelRunItem:_optionItem options:_options]; }

- (double)valueForField:(ZXPanelField)field
{
    return field == ZXPanelFieldRuns ? _options.runs : (field == ZXPanelFieldSpeed ? _options.speed : _options.wait);
}

- (NSString *)textForField:(ZXPanelField)field
{
    NSString *number = panelNumber([self valueForField:field]);
    if (field == ZXPanelFieldRuns) return [number stringByAppendingString:_options.runs == 1 ? @" time" : @" times"];
    return [number stringByAppendingString:field == ZXPanelFieldSpeed ? @"x" : @" sec"];
}

- (void)setValue:(double)value forField:(ZXPanelField)field
{
    if (field == ZXPanelFieldRuns) _options.runs = (NSInteger)MIN(MAX(value, 1), 99999);
    else if (field == ZXPanelFieldSpeed) _options.speed = MIN(MAX(value, 0.1), 100);
    else _options.wait = MIN(MAX(value, 0), 86400);
}

- (void)step:(ZXPanelField)field by:(int)direction
{
    double value = [self valueForField:field];
    double size = field == ZXPanelFieldSpeed ? (value < 1 || (value == 1 && direction < 0) ? 0.25 : 0.5) : 1;
    [self setValue:value + direction * size forField:field];
    CGPoint offset = _scroll.contentOffset;
    [self showOptions];
    [self layoutIfNeeded];
    _scroll.contentOffset = offset;
}

- (void)openKeypad:(ZXPanelField)field
{
    _field = field;
    _typed = [NSMutableString string];
    [self showKeypad];
}

- (void)showKeypad
{
    [self startScreen:ZXPanelScreenKeypad title:@[@"Repeat", @"Speed", @"Wait"][_field]];
    _builtSize = CGSizeZero;
    [self setNeedsLayout];
}

// The panel brings its own keypad so it never depends on the system keyboard,
// which would open over the app being automated.
- (void)buildKeypad
{
    CGFloat w = _scroll.bounds.size.width, h = _scroll.bounds.size.height, inner = w - 2 * kSideInset;
    UILabel *display = panelLabel(28, UIFontWeightSemibold, _typed.length ? panelText() : panelMuted());
    display.textAlignment = NSTextAlignmentCenter;
    display.adjustsFontSizeToFitWidth = YES;
    display.text = _typed.length ? _typed : panelNumber([self valueForField:_field]);
    display.frame = CGRectMake(kSideInset, 0, inner, 40);
    [self addContent:display];

    CGFloat key = MIN(MAX((h - 40 - 8 - 4 * kRowGap - 46 - 12) / 4, 34), 52), keyWidth = (inner - 2 * kRowGap) / 3, y = 48;
    NSArray *keys = @[@"1", @"2", @"3", @"4", @"5", @"6", @"7", @"8", @"9", @".", @"0", @"delete"];
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < keys.count; i++) {
        NSString *name = keys[i];
        if ([name isEqualToString:@"."] && _field == ZXPanelFieldRuns) continue;
        ZXPanelButton *button = [ZXPanelButton buttonWithAction:^{ [weakSelf typeKey:name]; }];
        BOOL erase = [name isEqualToString:@"delete"];
        [button setTitle:erase ? nil : name symbol:erase ? @"delete.left" : nil size:16 color:panelText() iconColor:nil];
        button.titleLabel.font = [UIFont systemFontOfSize:20 weight:UIFontWeightMedium];
        if (erase) button.accessibilityLabel = @"Delete";
        button.fill = panelFill();
        button.pressedFill = panelPressed();
        button.radius = 12;
        button.frame = CGRectMake(kSideInset + (i % 3) * (keyWidth + kRowGap), y + (i / 3) * (key + kRowGap), keyWidth, key);
        [self addContent:button];
    }
    y += 4 * (key + kRowGap);
    ZXPanelButton *done = [ZXPanelButton buttonWithAction:^{ [weakSelf finishTyping]; }];
    [done setTitle:@"Done" symbol:nil size:0 color:UIColor.whiteColor iconColor:nil];
    done.fill = panelRed();
    done.pressedFill = panelRGB(0x93000F);
    done.radius = 23;
    done.frame = CGRectMake(kSideInset, y, inner, 46);
    [self addContent:done];
    _scroll.contentSize = CGSizeMake(w, y + 46 + 12);
}

- (void)typeKey:(NSString *)key
{
    if ([key isEqualToString:@"delete"]) {
        if (_typed.length) [_typed deleteCharactersInRange:NSMakeRange(_typed.length - 1, 1)];
    } else if (_typed.length < 7 && !([key isEqualToString:@"."] && [_typed containsString:@"."])) {
        [_typed appendString:_typed.length == 0 && [key isEqualToString:@"."] ? @"0." : key];
    }
    [self showKeypad];
}

- (void)finishTyping
{
    if (_typed.length) [self setValue:_typed.doubleValue forField:_field];
    [self showOptions];
}

#pragma mark Layout

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    BOOL wide = w > h;
    CGFloat column = wide ? kWideColumn : w, left = wide ? column + 1 : 0, top = wide ? 18 : 69;

    _grabber.frame = CGRectMake((w - 36) / 2, 8, 36, 5);
    _dragArea.frame = CGRectMake(0, 0, column, wide ? h : 68);
    _logoView.frame = CGRectMake(wide ? 16 : 14, 24, 34, 34);
    _close.frame = CGRectMake(column - 46, 19, 42, 44);
    CGFloat textLeft = CGRectGetMaxX(_logoView.frame) + 10, textRight = CGRectGetMinX(_close.frame);
    if (wide) {
        _action.frame = CGRectMake(16, 74, column - 32, 42);
    } else {
        CGFloat width = ceil([_action sizeThatFits:CGSizeZero].width) + 30;
        _action.frame = CGRectMake(textRight - width, 24, width, 34);
        textRight = CGRectGetMinX(_action.frame) - 8;
    }
    _action.radius = _action.bounds.size.height / 2;
    _title.frame = CGRectMake(textLeft, 22, textRight - textLeft, 20);
    _status.frame = CGRectMake(textLeft, 42, textRight - textLeft, 16);
    _divider.frame = wide ? CGRectMake(column, 18, 1, h - 18) : CGRectMake(0, 68, w, 1);

    _section.frame = CGRectMake(left + 16, top, w - left - 32, 36);
    _pick.frame = CGRectMake(w - 82, top - 2, 76, 40);
    _back.frame = CGRectMake(left + 14, top, w - left - 28 - (_pick.hidden ? 0 : 74), 36);
    _scroll.frame = CGRectMake(left, top + 36, w - left, h - top - 36);

    if (_screen == ZXPanelScreenList) {
        CGFloat y = 0, rowWidth = _scroll.bounds.size.width - 2 * kSideInset;
        for (ZXPanelRow *row in _rows) {
            row.frame = CGRectMake(kSideInset, y, rowWidth, kRowHeight);
            y += kRowHeight + kRowGap;
        }
        _empty.frame = CGRectInset(_scroll.bounds, 24, 10);
        _scroll.contentSize = CGSizeMake(_scroll.bounds.size.width, _rows.count ? y + 6 : 0);
    } else if (!CGSizeEqualToSize(_builtSize, _scroll.bounds.size)) {
        _builtSize = _scroll.bounds.size;
        for (UIView *view in _scroll.subviews.copy) if (view.tag == 1) [view removeFromSuperview];
        if (_screen == ZXPanelScreenOptions) [self buildOptions]; else [self buildKeypad];
    }
}

@end
