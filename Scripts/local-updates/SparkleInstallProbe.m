#import <AppKit/AppKit.h>
#import <Sparkle/Sparkle.h>
#import "SPUCommandLineUserDriver.h"

@interface ResultObserver : NSObject <SPUUpdaterDelegate>
@end
@implementation ResultObserver
- (void)updater:(SPUUpdater *)updater didFinishUpdateCycleForUpdateCheck:(SPUUpdateCheck)check error:(NSError *)error {
    if (error) { fprintf(stderr, "Sparkle error %ld: %s\n", (long)error.code, error.localizedDescription.UTF8String); }
    exit(error == nil ? 0 : 1);
}
@end
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 64;
        [NSApplication sharedApplication];
        NSBundle *bundle = [NSBundle bundleWithPath:[NSString stringWithUTF8String:argv[1]]];
        if (!bundle) return 65;
        ResultObserver *observer = [ResultObserver new];
        SPUCommandLineUserDriver *driver = [[SPUCommandLineUserDriver alloc] initWithUpdatePermissionResponse:nil deferInstallation:NO verbose:YES];
        SPUUpdater *updater = [[SPUUpdater alloc] initWithHostBundle:bundle applicationBundle:bundle userDriver:driver delegate:observer];
        NSError *error = nil;
        if (![updater startUpdater:&error]) { fprintf(stderr, "%s\n", error.localizedDescription.UTF8String); return 66; }
        [updater checkForUpdates];
        [[NSRunLoop currentRunLoop] run];
    }
    return 0;
}
