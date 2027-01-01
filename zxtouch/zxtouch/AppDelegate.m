//
//  AppDelegate.m
//  zxtouch
//
//  Created by Jason on 2020/12/10.
//

#import "AppDelegate.h"


@interface AppDelegate ()
{

}

@end

@implementation AppDelegate


- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    // Alert buttons take the app tint by default. With a red tint, Cancel and OK
    // would look the same as destructive actions, so keep them neutral.
    [UIView appearanceWhenContainedInInstancesOfClasses:@[[UIAlertController class]]].tintColor = [UIColor labelColor];

    // SpringBoard owns the dashboard process; this migrates older settings and notifies it.
    ZXRemoteDashboardSetEnabled(ZXRemoteDashboardIsEnabled());
    
    return YES;
}


#pragma mark - UISceneSession lifecycle


- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession options:(UISceneConnectionOptions *)options {
    // Called when a new scene session is being created.
    // Use this method to select a configuration to create the new scene with.
    return [[UISceneConfiguration alloc] initWithName:@"Default Configuration" sessionRole:connectingSceneSession.role];
}


- (void)application:(UIApplication *)application didDiscardSceneSessions:(NSSet<UISceneSession *> *)sceneSessions {
    // Called when the user discards a scene session.
    // If any sessions were discarded while the application was not running, this will be called shortly after application:didFinishLaunchingWithOptions.
    // Use this method to release any resources that were specific to the discarded scenes, as they will not return.
}


@end
