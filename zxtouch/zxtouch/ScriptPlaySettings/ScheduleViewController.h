#import <UIKit/UIKit.h>

// When a script starts by itself.
@interface ScheduleViewController : UITableViewController
- (instancetype)initWithScript:(NSString *)path saved:(void (^)(void))saved;
@end
