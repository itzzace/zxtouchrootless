#ifndef ZX_PANEL_VIEW_H
#define ZX_PANEL_VIEW_H

// The floating panel's interface. It knows nothing about SpringBoard or how
// scripts run: Popup.xm supplies the data and carries out the actions.

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, ZXPanelState) {
    ZXPanelStateIdle,
    ZXPanelStateRunning,
    ZXPanelStateRecording,
};

@interface ZXPanelItem : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *path;
@property (nonatomic, assign) BOOL isFolder;
@property (nonatomic, assign) BOOL isRecording; // speed only applies to recordings
@end

@interface ZXPanelOptions : NSObject
@property (nonatomic, assign) NSInteger runs; // total, so 1 means once
@property (nonatomic, assign) double speed;
@property (nonatomic, assign) double wait;
@end

@protocol ZXPanelDelegate <NSObject>
// nil asks for the top folder.
- (NSArray<ZXPanelItem *> *)panelItemsInFolder:(NSString *)path;
- (ZXPanelOptions *)panelOptionsForItem:(ZXPanelItem *)item;
// options is nil for a plain tap, which runs the script once.
- (void)panelRunItem:(ZXPanelItem *)item options:(ZXPanelOptions *)options;
- (void)panelStop;
- (void)panelRecord;
- (void)panelClose;
@end

@interface ZXPanelView : UIView
@property (nonatomic, weak) id<ZXPanelDelegate> delegate;
@property (nonatomic, strong) UIImage *logo;
// Area that drags the panel.
@property (nonatomic, readonly) UIView *dragArea;

+ (CGSize)sizeForScreen:(CGSize)screen;
- (void)showTopFolder;
// Reads the folder on screen again. Does nothing while options are open.
- (void)reloadList;
- (void)setState:(ZXPanelState)state runningPath:(NSString *)path elapsed:(NSTimeInterval)elapsed;
@end

#endif
