//
//  ScriptListTableCell.h
//  zxtouch
//
//  Created by Jason on 2020/12/14.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface ScriptListTableCell : UITableViewCell
@property (weak, nonatomic) IBOutlet UILabel *scriptTitle;
@property (weak, nonatomic) IBOutlet UIButton *playButton;
@property (strong, nonatomic) IBOutlet UIImageView *iconImage;
@property (weak, nonatomic) UIViewController* parentViewController;
@property (weak, nonatomic) UIButton *moreButton;
// Called after a play or stop tap, so the list can update right away.
@property (copy, nonatomic) void (^changed)(void);

- (void) setTitle:(NSString*)title;
- (void) setPropertyWithPath:(NSString*)path;
// detail is a second line under the name, green when active and gray otherwise.
- (void) setRunning:(BOOL)running detail:(nullable NSString *)detail active:(BOOL)active;

@end

NS_ASSUME_NONNULL_END
