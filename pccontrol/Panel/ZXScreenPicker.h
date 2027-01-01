#ifndef ZX_SCREEN_PICKER_H
#define ZX_SCREEN_PICKER_H

// Shows a frozen picture of the screen to read a point, a color or an area
// from. Everything it reports is in screenshot pixels, the same numbers that
// touch(), pick_color(), ocr() and image_match() use. Main thread only.

#import <UIKit/UIKit.h>

@interface ZXScreenPicker : NSObject
// Returns red, green and blue from 0 to 255, read the same way pick_color() does.
@property (nonatomic, copy) NSDictionary *(^colorAt)(CGImageRef image, int x, int y);
// Folder that saved images go into.
@property (nonatomic, copy) NSString *imageFolder;
@property (nonatomic, copy) void (^closed)(void);

- (void)showImage:(CGImageRef)image inScene:(UIWindowScene *)scene orientation:(UIInterfaceOrientation)orientation;
@end

#endif
