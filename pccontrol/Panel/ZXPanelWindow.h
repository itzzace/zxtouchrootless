#ifndef ZX_PANEL_WINDOW_H
#define ZX_PANEL_WINDOW_H

#import "ZXPanelView.h"

// Turning helpers shared with the screen picker.
CGFloat ZXPanelAngleForOrientation(UIInterfaceOrientation orientation);
CGFloat ZXPanelAngleBetween(id<UICoordinateSpace> from, id<UICoordinateSpace> to);

// Puts the panel on screen, keeps it turned the same way as the app in front,
// and lets it be dragged. The window is only as big as the panel, so the app
// around it still gets its touches. Main thread only.
@interface ZXPanelWindow : NSObject
@property (nonatomic, readonly) ZXPanelView *panel;
// Unspecified follows the device.
@property (nonatomic, assign) UIUserInterfaceStyle style;
// Orientation of the app in front. Unknown means upright.
@property (nonatomic, copy) UIInterfaceOrientation (^appOrientation)(void);

- (void)showInScene:(UIWindowScene *)scene;
- (void)hide;
// Call now and then while shown, to follow rotation.
- (void)updatePlacement;
@end

#endif
