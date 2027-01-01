//
//  Util.h
//  zxtouch
//
//  Created by Jason on 2021/1/16.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface Util : NSObject
+ (void)showAlertBoxWithOneOption:(UIViewController*)vc title:(NSString*)aTitle message:(NSString*)aMessage buttonString:(NSString*)aBts;
@end

// What the tweak is doing right now.
@interface ZXScriptStatus : NSObject
@property (nonatomic, readonly) BOOL reachable; // NO when the tweak did not answer
@property (nonatomic, readonly) BOOL running;
@property (nonatomic, copy, readonly) NSString *path;
@property (nonatomic, readonly) NSInteger run, total;
// "Running", or "Run 2 of 5" when it repeats.
@property (nonatomic, readonly) NSString *text;

// Answers on the main thread, without blocking it.
+ (void)fetch:(void (^)(ZXScriptStatus *status))completion;
// Sends one command and hands back an error message, or nil if it worked.
+ (void)send:(NSString *)command completion:(void (^)(NSString * _Nullable error))completion;
+ (void)play:(NSString *)bundlePath completion:(void (^)(NSString * _Nullable error))completion;
+ (void)stop:(void (^)(NSString * _Nullable error))completion;
@end

// Opens the zips that Share makes, and any other ordinary zip.
@interface ZXUnzip : NSObject
// folder is created. On failure nothing useful is left in it and NO is returned.
+ (BOOL)unzip:(NSURL *)zip into:(NSString *)folder error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
