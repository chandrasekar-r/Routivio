#import "SceneDelegate.h"
#import "BloodViewController.h"
#import "SelfTest.h"

@implementation SceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    (void)session;
    (void)connectionOptions;
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    NSURL *snapshot = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"blood-ui-ios-snapshot.bin"]];
    // --blood-fresh resets the saved snapshot; otherwise a relaunch restores the model.
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--blood-fresh"]) {
        [[NSFileManager defaultManager] removeItemAtURL:snapshot error:nil];
    }
    BloodViewController *vc = [[BloodViewController alloc] initWithSnapshotURL:snapshot];
    self.window.rootViewController = vc;
    [self.window makeKeyAndVisible];
    blood_spike_install_selftest(self.window);
}
@end