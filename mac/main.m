// Mkeys for macOS. Menu-bar app: keyboard list, time connected, optional key-press count, 한/영 typo repair.
// Data file format is shared with the Windows version.
// Build: ./build.sh (Xcode command line tools)
#import "App.h"
#import "Log.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        logStart();
        NSApplication *app = NSApplication.sharedApplication;
        App *d = [App new];
        app.delegate = d;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app run];
    }
    return 0;
}
