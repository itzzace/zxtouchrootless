//
//  AdderPopOverViewController.h
//  zxtouch
//
//  Created by Jason on 2021/1/16.
//

#import <UIKit/UIKit.h>
#import "../ScriptListViewController.h"

NS_ASSUME_NONNULL_BEGIN

@interface AdderPopOverViewController : NSObject<UIDocumentPickerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
- (void)createFolderButtonClick:(id)sender;
- (void)createScriptButtonClick:(id)sender;
- (void)importFileButtonClick:(id)sender;
- (void)importImageButtonClick:(id)sender;

- (void)setFolder:(NSString*)path;
- (void)setUpperLevelViewController:(ScriptListViewController*)vc;

@end

NS_ASSUME_NONNULL_END
