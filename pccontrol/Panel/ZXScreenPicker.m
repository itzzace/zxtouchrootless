#import "ZXScreenPicker.h"
#import "ZXPanelWindow.h"

static const CGFloat kLoupe = 116, kLoupePixels = 15;

static UIColor *pickerRed(void) { return [UIColor colorWithRed:0xBF / 255.0 green:0 blue:0x13 / 255.0 alpha:1]; }

@interface ZXScreenPicker ()
@property (nonatomic, strong) UIWindow *window;
@end

@interface ZXPickerController : UIViewController
@end
@implementation ZXPickerController
- (BOOL)shouldAutorotate { return NO; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }
- (BOOL)prefersStatusBarHidden { return YES; }
@end

@implementation ZXScreenPicker
{
    CGImageRef _image;
    CGSize _pixels;
    UIView *_canvas, *_swatch, *_crossX, *_crossY, *_box;
    UIImageView *_picture;
    CALayer *_loupe;
    UIView *_loupeView, *_loupeMark;
    UIVisualEffectView *_card;
    UISegmentedControl *_mode;
    UILabel *_title, *_detail;
    UIButton *_first, *_second;
    CGPoint _start;
    int _x, _y;        // picked point, in pixels
    CGRect _area;      // picked area, in pixels
    BOOL _hasPoint, _cardOnTop;
}

- (void)dealloc { CGImageRelease(_image); }

- (void)showImage:(CGImageRef)image inScene:(UIWindowScene *)scene orientation:(UIInterfaceOrientation)orientation
{
    CGImageRelease(_image);
    _image = CGImageRetain(image);
    _pixels = CGSizeMake(CGImageGetWidth(image), CGImageGetHeight(image));

    self.window = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.windowLevel = UIWindowLevelAlert + 2;
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.window.rootViewController = [[ZXPickerController alloc] init];
    UIView *root = self.window.rootViewController.view;
    root.backgroundColor = UIColor.blackColor;
    self.window.hidden = NO;
    [self.window layoutIfNeeded];

    // Same approach as the panel: turn the content to match the app in front,
    // whichever way iOS has turned this window.
    id<UICoordinateSpace> fixed = self.window.screen.fixedCoordinateSpace;
    CGSize size = fixed.bounds.size;
    if (_pixels.width > _pixels.height) size = CGSizeMake(MAX(size.width, size.height), MIN(size.width, size.height));
    _canvas = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size.width, size.height)];
    _canvas.center = CGPointMake(CGRectGetMidX(root.bounds), CGRectGetMidY(root.bounds));
    _canvas.transform = CGAffineTransformMakeRotation(ZXPanelAngleForOrientation(orientation) - ZXPanelAngleBetween(root, fixed));
    [root addSubview:_canvas];
    [self build];
}

- (void)close
{
    self.window.hidden = YES;
    self.window.rootViewController = nil;
    self.window = nil;
    if (self.closed) self.closed();
}

#pragma mark Building

- (UILabel *)label:(CGFloat)size weight:(UIFontWeight)weight color:(UIColor *)color
{
    UILabel *label = [[UILabel alloc] init];
    label.font = [UIFont monospacedDigitSystemFontOfSize:size weight:weight];
    label.textColor = color;
    label.adjustsFontSizeToFitWidth = YES;
    return label;
}

- (UIButton *)button:(BOOL)main action:(SEL)action
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    button.tintColor = UIColor.whiteColor;
    button.backgroundColor = main ? pickerRed() : [UIColor colorWithWhite:1 alpha:0.14];
    button.layer.cornerRadius = 21;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UIView *)line
{
    UIView *line = [[UIView alloc] init];
    line.backgroundColor = UIColor.whiteColor;
    line.layer.shadowOpacity = 0.9;
    line.layer.shadowRadius = 1;
    line.layer.shadowOffset = CGSizeZero;
    line.userInteractionEnabled = NO;
    line.hidden = YES;
    [_canvas addSubview:line];
    return line;
}

- (void)build
{
    _picture = [[UIImageView alloc] initWithFrame:_canvas.bounds];
    _picture.image = [UIImage imageWithCGImage:_image];
    _picture.userInteractionEnabled = YES;
    UILongPressGestureRecognizer *touch = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(touched:)];
    touch.minimumPressDuration = 0;
    [_picture addGestureRecognizer:touch];
    [_canvas addSubview:_picture];

    _crossX = [self line];
    _crossY = [self line];
    _box = [[UIView alloc] init];
    _box.layer.borderWidth = 2;
    _box.layer.borderColor = UIColor.whiteColor.CGColor;
    _box.backgroundColor = [UIColor colorWithRed:1 green:0.23 blue:0.28 alpha:0.22];
    _box.userInteractionEnabled = NO;
    _box.hidden = YES;
    [_canvas addSubview:_box];

    _loupeView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kLoupe, kLoupe)];
    _loupeView.layer.cornerRadius = kLoupe / 2;
    _loupeView.layer.borderWidth = 3;
    _loupeView.layer.borderColor = UIColor.whiteColor.CGColor;
    _loupeView.backgroundColor = UIColor.blackColor;
    _loupeView.clipsToBounds = YES;
    _loupeView.userInteractionEnabled = NO;
    _loupeView.hidden = YES;
    _loupe = [CALayer layer];
    _loupe.frame = _loupeView.bounds;
    _loupe.contents = (__bridge id)_image;
    _loupe.magnificationFilter = kCAFilterNearest;
    [_loupeView.layer insertSublayer:_loupe atIndex:0];
    CGFloat cell = kLoupe / kLoupePixels;
    _loupeMark = [[UIView alloc] initWithFrame:CGRectMake((kLoupe - cell) / 2 - 1, (kLoupe - cell) / 2 - 1, cell + 2, cell + 2)];
    _loupeMark.layer.borderWidth = 1.5;
    // White with a dark edge, so it shows on any color.
    _loupeMark.layer.borderColor = UIColor.whiteColor.CGColor;
    _loupeMark.layer.shadowOpacity = 1;
    _loupeMark.layer.shadowRadius = 1;
    _loupeMark.layer.shadowOffset = CGSizeZero;
    [_loupeView addSubview:_loupeMark];
    [_canvas addSubview:_loupeView];

    _card = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterialDark]];
    _card.layer.cornerRadius = 26;
    _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.clipsToBounds = YES;
    [_canvas addSubview:_card];
    _mode = [[UISegmentedControl alloc] initWithItems:@[@"Point", @"Area"]];
    _mode.selectedSegmentIndex = 0;
    [_mode addTarget:self action:@selector(modeChanged) forControlEvents:UIControlEventValueChanged];
    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    close.tintColor = UIColor.lightGrayColor;
    close.accessibilityLabel = @"Close picker";
    [close addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    _swatch = [[UIView alloc] init];
    _swatch.layer.cornerRadius = 10;
    _swatch.layer.borderWidth = 1;
    _swatch.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
    _title = [self label:17 weight:UIFontWeightSemibold color:UIColor.whiteColor];
    _detail = [self label:13 weight:UIFontWeightRegular color:UIColor.lightGrayColor];
    _first = [self button:YES action:@selector(tapFirst)];
    _second = [self button:NO action:@selector(tapSecond)];
    for (UIView *view in @[_mode, close, _swatch, _title, _detail, _first, _second]) [_card.contentView addSubview:view];

    CGFloat width = MIN(_canvas.bounds.size.width - 24, 366);
    _card.bounds = CGRectMake(0, 0, width, 166);
    _mode.frame = CGRectMake(14, 12, width - 14 - 56, 34);
    close.frame = CGRectMake(width - 50, 7, 44, 44);
    _swatch.frame = CGRectMake(16, 58, 40, 40);
    _first.frame = CGRectMake(14, 110, (width - 38) / 2, 42);
    _second.frame = CGRectMake(CGRectGetMaxX(_first.frame) + 10, 110, (width - 38) / 2, 42);
    [self placeCard:NO animated:NO];
    [self modeChanged];
}

- (BOOL)pickingArea { return _mode.selectedSegmentIndex == 1; }

// The card moves out of the way of the finger.
- (void)placeCard:(BOOL)top animated:(BOOL)animated
{
    _cardOnTop = top;
    BOOL upright = _canvas.bounds.size.height > _canvas.bounds.size.width;
    CGFloat edge = upright ? 54 : 16, half = _card.bounds.size.height / 2;
    CGPoint center = CGPointMake(CGRectGetMidX(_canvas.bounds), top ? edge + half : _canvas.bounds.size.height - (upright ? 34 : 16) - half);
    [UIView animateWithDuration:animated ? 0.25 : 0 animations:^{ self->_card.center = center; }];
}

#pragma mark Picking

- (void)modeChanged
{
    _hasPoint = NO;
    _area = CGRectZero;
    _crossX.hidden = _crossY.hidden = _box.hidden = _loupeView.hidden = YES;
    [self updateCard:nil];
}

- (CGFloat)scale { return _pixels.width / _canvas.bounds.size.width; }

- (void)touched:(UILongPressGestureRecognizer *)touch
{
    CGPoint point = [touch locationInView:_picture];
    point.x = MIN(MAX(point.x, 0), _canvas.bounds.size.width - 0.01);
    point.y = MIN(MAX(point.y, 0), _canvas.bounds.size.height - 0.01);
    if (touch.state == UIGestureRecognizerStateBegan) _start = point;
    BOOL ended = touch.state == UIGestureRecognizerStateEnded || touch.state == UIGestureRecognizerStateCancelled;

    CGFloat scale = [self scale];
    _x = (int)(point.x * scale);
    _y = (int)(point.y * scale);
    _hasPoint = YES;

    CGFloat reach = _card.bounds.size.height + 90;
    if (!_cardOnTop && point.y > _canvas.bounds.size.height - reach) [self placeCard:YES animated:YES];
    else if (_cardOnTop && point.y < reach) [self placeCard:NO animated:YES];

    if ([self pickingArea]) {
        int left = (int)(MIN(_start.x, point.x) * scale), top = (int)(MIN(_start.y, point.y) * scale);
        int right = (int)ceil(MAX(_start.x, point.x) * scale), bottom = (int)ceil(MAX(_start.y, point.y) * scale);
        _area = CGRectMake(left, top, MIN(right, _pixels.width) - left, MIN(bottom, _pixels.height) - top);
        _box.frame = CGRectMake(left / scale, top / scale, _area.size.width / scale, _area.size.height / scale);
        _box.hidden = NO;
    } else {
        CGFloat x = (_x + 0.5) / scale, y = (_y + 0.5) / scale;
        _crossX.frame = CGRectMake(0, y - 0.5, _canvas.bounds.size.width, 1);
        _crossY.frame = CGRectMake(x - 0.5, 0, 1, _canvas.bounds.size.height);
        _crossX.hidden = _crossY.hidden = NO;
    }
    [self moveLoupeTo:point hidden:ended && [self pickingArea]];
    [self updateCard:nil];
}

- (void)moveLoupeTo:(CGPoint)point hidden:(BOOL)hidden
{
    _loupeView.hidden = hidden;
    CGFloat half = kLoupe / 2, above = point.y - half - 46;
    CGFloat y = above > half + 6 ? above : point.y + half + 46;
    _loupeView.center = CGPointMake(MIN(MAX(point.x, half + 6), _canvas.bounds.size.width - half - 6), y);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _loupe.contentsRect = CGRectMake((_x - (kLoupePixels - 1) / 2) / _pixels.width, (_y - (kLoupePixels - 1) / 2) / _pixels.height,
                                     kLoupePixels / _pixels.width, kLoupePixels / _pixels.height);
    [CATransaction commit];
}

- (BOOL)hasArea { return _area.size.width >= 4 && _area.size.height >= 4; }

- (NSString *)pointText { return [NSString stringWithFormat:@"%d, %d", _x, _y]; }
- (NSString *)areaText { return [NSString stringWithFormat:@"%d, %d, %d, %d", (int)_area.origin.x, (int)_area.origin.y, (int)_area.size.width, (int)_area.size.height]; }

- (void)updateCard:(NSString *)message
{
    BOOL area = [self pickingArea], ready = area ? [self hasArea] : _hasPoint;
    [_first setTitle:area ? @"Save Image" : @"Copy Point" forState:UIControlStateNormal];
    [_second setTitle:area ? @"Copy Area" : @"Copy Color" forState:UIControlStateNormal];
    _first.enabled = _second.enabled = ready;
    _first.alpha = _second.alpha = ready ? 1 : 0.4;
    _swatch.hidden = area || !ready;
    CGFloat left = _swatch.hidden ? 18 : 68, width = _card.bounds.size.width - left - 16;
    _title.frame = CGRectMake(left, 57, width, 22);
    _detail.frame = CGRectMake(left, 79, width, 18);

    if (!ready) {
        _title.text = area ? @"Drag a box" : @"Tap a spot";
        _detail.text = area ? @"Save it for image_match, or copy it for ocr" : @"Slide your finger to fine-tune";
    } else if (area) {
        _title.text = [NSString stringWithFormat:@"%d × %d", (int)_area.size.width, (int)_area.size.height];
        _detail.text = [NSString stringWithFormat:@"at %d, %d", (int)_area.origin.x, (int)_area.origin.y];
    } else {
        NSDictionary *color = self.colorAt ? self.colorAt(_image, _x, _y) : nil;
        int r = [color[@"red"] intValue], g = [color[@"green"] intValue], b = [color[@"blue"] intValue];
        _swatch.backgroundColor = [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1];
        _title.text = [self pointText];
        _detail.text = [NSString stringWithFormat:@"Color %d, %d, %d", r, g, b];
    }
    if (message) _detail.text = message;
}

- (void)copy:(NSString *)text message:(NSString *)message
{
    UIPasteboard.generalPasteboard.string = text;
    [self updateCard:message];
}

- (void)tapFirst
{
    if (![self pickingArea]) { [self copy:[self pointText] message:@"Point copied"]; return; }

    NSFileManager *files = NSFileManager.defaultManager;
    [files createDirectoryAtPath:self.imageFolder withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path;
    int number = 1;
    do { path = [self.imageFolder stringByAppendingPathComponent:[NSString stringWithFormat:@"image%d.png", number++]]; } while ([files fileExistsAtPath:path]);
    CGImageRef cut = CGImageCreateWithImageInRect(_image, _area);
    NSData *data = cut ? UIImagePNGRepresentation([UIImage imageWithCGImage:cut]) : nil;
    CGImageRelease(cut);
    if (![data writeToFile:path atomically:YES]) { [self updateCard:@"Could not save the image"]; return; }
    [self copy:[NSString stringWithFormat:@"device.image_match(\"%@\")", path]
       message:[NSString stringWithFormat:@"Saved as %@. Code copied", path.lastPathComponent]];
}

- (void)tapSecond
{
    if ([self pickingArea]) { [self copy:[self areaText] message:@"Area copied as x, y, width, height"]; return; }
    NSDictionary *color = self.colorAt ? self.colorAt(_image, _x, _y) : nil;
    [self copy:[NSString stringWithFormat:@"%@, %@, %@", color[@"red"], color[@"green"], color[@"blue"]] message:@"Color copied as red, green, blue"];
}

@end
