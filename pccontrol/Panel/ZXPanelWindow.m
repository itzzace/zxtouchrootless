#import "ZXPanelWindow.h"

@interface ZXPanelRootController : UIViewController
@end
@implementation ZXPanelRootController
// The panel turns itself (see updatePlacement), so UIKit must not do it as well.
- (BOOL)shouldAutorotate { return NO; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAll; }
@end

static CGFloat angleForOrientation(UIInterfaceOrientation orientation)
{
    switch (orientation) {
        case UIInterfaceOrientationPortraitUpsideDown: return M_PI;
        case UIInterfaceOrientationLandscapeRight: return M_PI_2;
        case UIInterfaceOrientationLandscapeLeft: return -M_PI_2;
        default: return 0;
    }
}

@implementation ZXPanelWindow
{
    UIWindow *_window;
    UIInterfaceOrientation _placedOrientation;
    // Centre of the panel as the app in front sees the screen, 0 to 1 each way.
    CGPoint _position;
    CGPoint _dragStart, _dragCenter;
}

- (instancetype)init
{
    self = [super init];
    _panel = [[ZXPanelView alloc] initWithFrame:CGRectMake(0, 0, 290, 430)];
    _position = CGPointMake(0.5, 0.5);
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)];
    [_panel.dragArea addGestureRecognizer:pan];
    return self;
}

- (void)showInScene:(UIWindowScene *)scene
{
    if (!_window || _window.windowScene != scene) {
        _window.hidden = YES;
        _window = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
        _window.windowLevel = UIWindowLevelAlert + 1;
        _window.autoresizingMask = UIViewAutoresizingNone;
        _window.backgroundColor = UIColor.clearColor;
        _window.rootViewController = [[ZXPanelRootController alloc] init];
        _window.rootViewController.view.backgroundColor = UIColor.clearColor;
        [_window.rootViewController.view addSubview:_panel];
    }
    _window.overrideUserInterfaceStyle = self.dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    _window.hidden = NO;
    [self updatePlacement];
}

- (void)setDark:(BOOL)dark
{
    _dark = dark;
    _window.overrideUserInterfaceStyle = dark ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
}

- (void)hide { _window.hidden = YES; }

// fixedCoordinateSpace never rotates, so it is the common ground between the
// app in front and however iOS has turned our own window.
- (id<UICoordinateSpace>)fixedSpace { return _window.screen.fixedCoordinateSpace; }

- (CGAffineTransform)appToFixed:(UIInterfaceOrientation)orientation size:(CGSize *)size
{
    CGSize fixed = self.fixedSpace.bounds.size;
    BOOL sideways = UIInterfaceOrientationIsLandscape(orientation);
    CGSize app = sideways ? CGSizeMake(fixed.height, fixed.width) : fixed;
    if (size) *size = app;
    CGAffineTransform move = CGAffineTransformMakeTranslation(fixed.width / 2, fixed.height / 2);
    move = CGAffineTransformRotate(move, angleForOrientation(orientation));
    return CGAffineTransformTranslate(move, -app.width / 2, -app.height / 2);
}

static CGFloat angleBetween(id<UICoordinateSpace> from, id<UICoordinateSpace> to)
{
    CGPoint origin = [from convertPoint:CGPointZero toCoordinateSpace:to];
    CGPoint along = [from convertPoint:CGPointMake(100, 0) toCoordinateSpace:to];
    return atan2(along.y - origin.y, along.x - origin.x);
}

- (void)updatePlacement
{
    if (!_window) return;
    UIInterfaceOrientation orientation = self.appOrientation ? self.appOrientation() : UIInterfaceOrientationPortrait;
    if (orientation < UIInterfaceOrientationPortrait || orientation > UIInterfaceOrientationLandscapeLeft) orientation = UIInterfaceOrientationPortrait;
    _placedOrientation = orientation;

    CGSize screen;
    CGAffineTransform toFixed = [self appToFixed:orientation size:&screen];
    CGSize size = [ZXPanelView sizeForScreen:screen];
    CGPoint center = CGPointMake(_position.x * screen.width, _position.y * screen.height);
    CGFloat edge = 8;
    center.x = MIN(MAX(center.x, size.width / 2 + edge), screen.width - size.width / 2 - edge);
    center.y = MIN(MAX(center.y, size.height / 2 + edge), screen.height - size.height / 2 - edge);
    _position = CGPointMake(center.x / screen.width, center.y / screen.height);

    id<UICoordinateSpace> parent = _window.windowScene.coordinateSpace ?: _window.screen.coordinateSpace;
    CGPoint inParent = [self.fixedSpace convertPoint:CGPointApplyAffineTransform(center, toFixed) toCoordinateSpace:parent];
    CGFloat wanted = angleForOrientation(orientation);
    BOOL swapped = fabs(sin(wanted - angleBetween(parent, self.fixedSpace))) > 0.5;
    CGSize outer = swapped ? CGSizeMake(size.height, size.width) : size;
    CGRect frame = CGRectMake(round(inParent.x - outer.width / 2), round(inParent.y - outer.height / 2), outer.width, outer.height);

    [UIView performWithoutAnimation:^{
        if (!CGRectEqualToRect(_window.frame, frame)) _window.frame = frame;
        UIView *root = _window.rootViewController.view;
        [_window layoutIfNeeded];
        CGFloat turn = wanted - angleBetween(root, self.fixedSpace);
        _panel.transform = CGAffineTransformIdentity;
        _panel.bounds = CGRectMake(0, 0, size.width, size.height);
        _panel.center = CGPointMake(CGRectGetMidX(root.bounds), CGRectGetMidY(root.bounds));
        if (fabs(sin(turn)) > 0.01 || cos(turn) < 0) _panel.transform = CGAffineTransformMakeRotation(turn);
        [_panel layoutIfNeeded];
    }];
}

- (void)drag:(UIPanGestureRecognizer *)pan
{
    // Measured against the screen, not the window, because the window moves.
    CGSize screen;
    CGAffineTransform toApp = CGAffineTransformInvert([self appToFixed:_placedOrientation size:&screen]);
    CGPoint inFixed = [_window convertPoint:[pan locationInView:_window] toCoordinateSpace:self.fixedSpace];
    CGPoint point = CGPointApplyAffineTransform(inFixed, toApp);
    if (pan.state == UIGestureRecognizerStateBegan) {
        _dragStart = point;
        _dragCenter = CGPointMake(_position.x * screen.width, _position.y * screen.height);
    }
    _position = CGPointMake((_dragCenter.x + point.x - _dragStart.x) / screen.width,
                            (_dragCenter.y + point.y - _dragStart.y) / screen.height);
    [self updatePlacement];
}

@end
