#import "InputSource.h"
#import "Log.h"
#import "Tests.h"
#import <Carbon/Carbon.h>
#import <IOKit/hid/IOHIDLib.h>
#import <IOKit/hidsystem/IOHIDLib.h>
#import <unistd.h>

void capsOff(void) {
    // MACH_PORT_NULL = default port; kIOMainPortDefault needs macOS 12
    io_service_t sv = IOServiceGetMatchingService(MACH_PORT_NULL, IOServiceMatching(kIOHIDSystemClass));
    if (!sv) return;
    io_connect_t c = 0;
    if (IOServiceOpen(sv, mach_task_self(), kIOHIDParamConnectType, &c) == KERN_SUCCESS) {
        IOHIDSetModifierLockState(c, kIOHIDCapsLockState, false);
        IOServiceClose(c);
    }
    IOObjectRelease(sv);
}

// copy: source may be released
static NSString *sourceID(TISInputSourceRef s) {
    return s ? [(__bridge NSString *)TISGetInputSourceProperty(s, kTISPropertyInputSourceID) copy] : nil;
}

static BOOL isKorean2(NSString *sid) { return [sid containsString:@"Korean.2Set"] || [sid hasSuffix:@"Gureum.han2"]; }

/* 1 Korean (2-set), 0 Latin, -1 other */
int imeMode(void) {
    TISInputSourceRef cur = TISCopyCurrentKeyboardInputSource();
    NSString *sid = sourceID(cur);
    if (cur) CFRelease(cur);
    if (!sid) return -1;
    if (isKorean2(sid)) return 1;
    if ([sid hasPrefix:@"com.apple.keylayout."] || [sid hasSuffix:@"Gureum.qwerty"]
            || [sid hasSuffix:@"Gureum.system"])
        return 0;
    return -1;
}

/* Input source switching. TISSelectInputSource from a background app only updates the menu bar; the focused window
   keeps the old source (macOS 26). Key codes 102/104 posted by an app do nothing. The source is applied when focus
   moves, so we select it, give focus to an invisible panel briefly, then hand it back. Keys typed meanwhile are held
   (Typo.m) and replayed. MKEYS_SWITCH=tis (test build): select only. A non-activating panel was tried and is not
   enough. */
static void selectDirect(int korean) {
    if (!korean) {
        TISInputSourceRef a = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
        if (a) { TISSelectInputSource(a); CFRelease(a); }
        return;
    }
    CFArrayRef list = TISCreateInputSourceList(NULL, false);
    if (!list) return;
    for (CFIndex i = 0; i < CFArrayGetCount(list); i++) {
        TISInputSourceRef s = (TISInputSourceRef)CFArrayGetValueAtIndex(list, i);
        if (isKorean2(sourceID(s))) { TISSelectInputSource(s); break; }
    }
    CFRelease(list);
}

@interface KeyPanel : NSPanel
@end

@implementation KeyPanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

/* Poll step every 10 ms until ok() or timeout, then call then(). */
static void waitFor(BOOL (^ok)(void), int ms, void (^then)(BOOL)) {
    if (ok()) { then(YES); return; }
    if (ms <= 0) { then(NO); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC), dispatch_get_main_queue(),
        ^{ waitFor(ok, ms - 10, then); });
}

void switchTo(int korean, void (^done)(void)) {
    static int kind = -1;
    if (kind < 0) { const char *e = TENV("MKEYS_SWITCH"); kind = e && !strcmp(e, "tis") ? 1 : 2; }
    selectDirect(korean);
    if (kind == 1) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 70 * NSEC_PER_MSEC), dispatch_get_main_queue(), done);
        return;
    }
    static KeyPanel *w;
    if (!w) {
        w = [[KeyPanel alloc] initWithContentRect:NSMakeRect(0, 0, 3, 3) styleMask:NSWindowStyleMaskBorderless
            backing:NSBackingStoreBuffered defer:NO];
        w.alphaValue = 0; w.ignoresMouseEvents = YES; w.level = NSFloatingWindowLevel;
        w.hidesOnDeactivate = NO;
        w.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces
            | NSWindowCollectionBehaviorFullScreenAuxiliary;
    }
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    pid_t fp = front.processIdentifier;
    NSDate *t0 = NSDate.date;
    if (!front || fp == getpid()) { done(); return; }      // our own window is focused
    [NSApp activateIgnoringOtherApps:YES];
    [w makeKeyAndOrderFront:nil];
    waitFor(^BOOL { return NSApp.isActive && w.isKeyWindow; }, 400, ^(BOOL got) {
        double t1 = -t0.timeIntervalSinceNow;
        [w orderOut:nil];
        [front activateWithOptions:NSApplicationActivateIgnoringOtherApps];
        waitFor(^BOOL { return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == fp
            && !NSApp.isActive; }, 500, ^(BOOL back) {
            if (TENV("MKEYS_TEST") || !got || !back)
                logLine([NSString
                    stringWithFormat:@"typo repair: switch to %@, focus taken %d (%.0f ms), given back %d (%.0f ms)",
                    korean ? @"Korean" : @"English", (int)got, t1 * 1000, (int)back,
                    -t0.timeIntervalSinceNow * 1000]);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_MSEC), dispatch_get_main_queue(), done);
        });
    });
}
