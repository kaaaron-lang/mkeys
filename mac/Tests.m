#import "Tests.h"
#ifdef TESTKEYS
#import "Account.h"
#import "Firmware.h"
#import "Format.h"
#import "Stats.h"
#import "Store.h"
#import "Usage.h"

/* --levels-frames <dir> <count>: draws the list with keyboards at every level (MKEYS_LAB=motions: one per
   movement) into PNGs at 30 fps, then quits */
static BOOL levelFrames(void) {
    NSArray<NSString *> *a = NSProcessInfo.processInfo.arguments;
    NSUInteger at = [a indexOfObject:@"--levels-frames"];
    if (at == NSNotFound || at + 2 >= a.count) return NO;
    NSString *dir = a[at + 1];
    int count = a[at + 2].intValue;
    gNoSave = YES;
    [gDevices removeAllObjects];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    int today = dayNum(NSDate.date);
    const char *lab = getenv("MKEYS_LAB");
    if (lab && !strcmp(lab, "motions")) {
        static const int LV[] = { 15, 25, 35, 45, 55, 65, 75, 85, 100, 95, 38, 58 };
        NSArray<NSString *> *mn = NameFx.motionNames;
        gLab = [NSMutableDictionary dictionary];
        for (int i = 0; i < (int)mn.count; i++) {
            Device *d = [Device new];
            d.key = [NSString stringWithFormat:@"MO%d", 100 + i];
            d.name = [mn[i] stringByAppendingString:@" 책상 F87"];
            d.product = @"Geon F1-8X"; d.online = YES;
            d.secs[@(today)] = @(levelNeed(LV[i]) * 3600 + 60 * (20 - i));
            gDevices[d.key] = d;
            gLab[d.key] = @(i);
        }
    } else {
        int steps[] = { 0, 1, 4, 7, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100 };
        for (int i = 0; i < 23; i++) {
            Device *d = [Device new];
            d.key = [NSString stringWithFormat:@"LV%d", 100 + i];
            d.name = @"책상 F87"; d.product = @"Geon F1-8X"; d.online = YES;
            d.secs[@(today)] = @(levelNeed(steps[i]) * 3600 + i);
            gDevices[d.key] = d;
        }
    }
    CGFloat W = 560, H = 12 + 72.0 * gDevices.count;
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, W, H) styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    StatsView *v = [[StatsView alloc] initWithFrame:NSMakeRect(0, 0, W, H)];
    w.contentView = v;
    NSDate *t0 = NSDate.date;
    for (int f = 0; f < count; f++) {
        gFxClock = 1 + f / 30.0;
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)(W * 2)
            pixelsHigh:(NSInteger)(H * 2) bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
            colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        rep.size = NSMakeSize(W, H);
        @autoreleasepool {
            [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                writeToFile:[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"f%03d.png", f]]
                atomically:NO];
        }
    }
    NSString *res = [NSString stringWithFormat:@"done %d  %.1f s\n", count, -[t0 timeIntervalSinceNow]];
    [res writeToFile:[dir stringByAppendingPathComponent:@"result.txt"] atomically:YES encoding:NSUTF8StringEncoding
        error:nil];
    exit(0);
}

BOOL testsRun(void) {
    if (levelFrames()) return YES;
    NSArray<NSString *> *a = NSProcessInfo.processInfo.arguments;
    NSUInteger at = [a indexOfObject:@"--usage-shots"];
    if (at != NSNotFound && at + 1 < a.count) {
        gNoSave = YES;
        usageShots(a[at + 1]);
        exit(0);
    }
    at = [a indexOfObject:@"--firm-test"];
    if (at != NSNotFound && at + 4 < a.count) {
        gNoSave = YES;
        firmwareTest(a[at + 1], a[at + 2], a[at + 3], a[at + 4]);
        exit(0);
    }
    at = [a indexOfObject:@"--account-test"];
    if (at != NSNotFound && at + 1 < a.count) {
        gNoSave = YES;
        accountTest(a[at + 1]);
        exit(0);
    }
    return NO;
}
#endif
