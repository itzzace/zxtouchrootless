#ifndef ZX_FORM_VIEW_H
#define ZX_FORM_VIEW_H

#import <UIKit/UIKit.h>

// One popup with several questions. A form has a title, an optional message and
// button, and fields. Each field has a name and a type:
//   text     value is a string
//   number   value is a number. whole is YES when it has to be a whole one
//   switch   value is a boolean
//   choice   options are strings, value is the one that is picked
// Values that were given before, by name, replace the ones in the form.
@interface ZXFormViewController : UIViewController
// The way the app in front is turned. Unknown means upright.
@property (nonatomic, assign) UIInterfaceOrientation orientation;
// done gets the answers by name, or nil when it was cancelled. Called once.
- (instancetype)initWithForm:(NSDictionary *)form answers:(NSDictionary *)answers done:(void (^)(NSDictionary *answers))done;
@end

#endif
