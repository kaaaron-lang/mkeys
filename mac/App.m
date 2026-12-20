// Launch and the menu-bar menu.
#import "App.h"
#import "Account.h"
#import "Firmware.h"
#import "Format.h"
#import "Keyboards.h"
#import "Log.h"
#import "Stats.h"
#import "Store.h"
#import "Tests.h"
#import "Typo.h"
#import "Update.h"
#import "Usage.h"
#import <IOKit/hidsystem/IOHIDLib.h>
#import <ServiceManagement/ServiceManagement.h>

static NSString *const SITE = @"https://mholic.com/kb/index.html";
static BOOL gDemo;

@implementation App

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    logLine(@"launching");
    @try {
        storeLoad();
        hotLoad();
    } @catch (NSException *e) { onException(e); }
    gFxOn = ![gSettings[@"fx"] isEqualToString:@"0"];
#ifdef TESTKEYS
    if (testsRun()) return;
#endif
    wordReset();
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--demo"]) {
        // fake keyboards for screenshots
        gDemo = gNoSave = YES;
        [gDevices removeAllObjects];
        NSArray *a = @[@[@"4D48:0065", @"책상 F87", @"Geon F1-8X v2", @1, @604800, @210717],
            @[@"FEED:6060", @"출장용", @"Tofu60 Redux", @0, @194400, @40340],
            @[@"4B50:1337", @"", @"Orca60", @1, @180000, @56978]];
        for (NSArray *t in a) {
            Device *d = [Device new];
            d.key = t[0];
            d.vid = [t[0] substringToIndex:4];
            d.pid = [t[0] substringFromIndex:5];
            d.name = t[1];
            d.product = t[2];
            d.online = [t[3] boolValue];
            d.secs[@(dayNum(NSDate.date))] = t[4];
            d.days[@(dayNum(NSDate.date))] = @([t[5] intValue] / 20);
            d.days[@(dayNum([NSDate.date dateByAddingTimeInterval:-5 * 86400]))] = t[5];
            gDevices[d.key] = d;
        }
    }
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    {
        // drawn icon; the keyboard glyph renders badly on some versions
        NSImage *im = [NSImage imageWithSize:NSMakeSize(22, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
            [NSColor.blackColor set];
            NSBezierPath *o = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(1.5, 2.5, 19, 11) xRadius:2.5
                yRadius:2.5];
            o.lineWidth = 1.3;
            [o stroke];
            for (int row = 0; row < 2; row++)
                for (int c = 0; c < 5; c++)
                    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(4 + c * 3.1, 9 - row * 2.6, 1.7, 1.5)
                        xRadius:.4 yRadius:.4] fill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(6.5, 4.2, 9, 1.4) xRadius:.5 yRadius:.5] fill];
            return YES;
        }];
        im.template = YES;
        self.item.button.image = im; self.item.button.toolTip = @"Mkeys";
    }
    NSMenu *m = [NSMenu new];
    m.delegate = self; m.autoenablesItems = NO;
    self.item.menu = m;
    logLine(@"menu bar item is up");
    // start HID after launch
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gDemo) { [self openStats:nil]; return; }
        accountStart(dataPath().stringByDeletingLastPathComponent);
        firmwareStart(dataPath().stringByDeletingLastPathComponent);
        @try {
            if (!gSettings[@"count"].length) {
                BOOL any = NO;
                for (Device *d in gDevices.allValues)
                    if (d.days.count) any = YES;
                gSettings[@"count"] = any ? @"1" : @"0";
                gDirty = YES;
            }      // keep counting on upgrade
            gCount = [gSettings[@"count"] isEqualToString:@"1"];
            if (gCount) {
                if (@available(macOS 10.15, *)) IOHIDRequestAccess(kIOHIDRequestTypeListenEvent);
            }
            hidStart();
            logLine([NSString stringWithFormat:@"keyboards: %lu seen, counting %@", (unsigned long)gByDev.count,
                !gCount ? @"off" : gHidOpen ? @"on" : @"on, input monitoring not allowed yet"]);
            if ([gSettings[@"typo"] isEqualToString:@"1"]) typoStart();
            if (TENV("MKEYS_UPDATE_AUTO")) updateCheck();      // test build
            if (TENV("MKEYS_TEST_HOT"))
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                    [self askHot:nil];
                    logLine([NSString stringWithFormat:@"test: shortcut is now %@ (%d:%d), stored %@",
                        hotName(gHotMods, gHotKey), gHotMods, gHotKey, gSettings[@"hotkey"]]);
                });      // test build
        } @catch (NSException *e) { onException(e); }
    });
    // seconds connected per day; gaps (sleep) not counted
    __block NSDate *at = NSDate.date;
    __block double rest = 0;
    [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *t) {
        NSDate *n = NSDate.date;
        double el = [n timeIntervalSinceDate:at];
        at = n;
        if (el <= 0 || el > 30) return;
        rest += el;
        int add = (int)rest;
        if (add < 1) return;
        rest -= add;
        NSNumber *day = @(dayNum(n));
        if (!gDemo)
            for (Device *d in gDevices.allValues)
                if (d.online || d.viaOnline) {
                    d.secs[day] = @(d.secs[day].intValue + add);
                    gDirty = YES;
                }
        statsRefresh();
    }];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:60 repeats:YES block:^(NSTimer *t) {
        storeSave();
        if (gCount && !gHidOpen && gHid) gHidOpen = IOHIDManagerOpen(gHid, kIOHIDOptionsTypeNone) == kIOReturnSuccess;
    }];
    self.timer.tolerance = 20;
}

- (void)applicationWillTerminate:(NSNotification *)n { typoStop(); storeSave(); }

- (NSMenuItem *)line:(NSString *)t in:(NSMenu *)m {
    NSMenuItem *i = [m addItemWithTitle:t action:nil keyEquivalent:@""];
    i.enabled = NO;
    return i;
}

- (NSMenuItem *)act:(NSString *)t sel:(SEL)s obj:(id)o in:(NSMenu *)m {
    NSMenuItem *i = [m addItemWithTitle:t action:s keyEquivalent:@""];
    i.target = self; i.representedObject = o;
    return i;
}

- (void)menuNeedsUpdate:(NSMenu *)m {
    [m removeAllItems];
    if (!gDemo) accountSyncIfOld();
    NSDate *now = NSDate.date;
    int today = dayNum(now), d30 = dayNum([now dateByAddingTimeInterval:-29 * 86400]);
    NSArray<Device *> *ds = [shownDevices() sortedArrayUsingComparator:^NSComparisonResult(Device *a, Device *b) {
        long long ua = a.up, ub = b.up;
        if (ua != ub) return ua > ub ? NSOrderedAscending : NSOrderedDescending;      // by time connected
        BOOL ao = a.online || a.viaOnline, bo = b.online || b.viaOnline;
        if (ao != bo) return ao ? NSOrderedAscending : NSOrderedDescending;
        long long x = [a sumFrom:d30], y = [b sumFrom:d30];
        return x == y ? [a.key compare:b.key] : (x > y ? NSOrderedAscending : NSOrderedDescending);
    }];
    [self act:@"Statistics…" sel:@selector(openStats:) obj:nil in:m];
    [self act:@"Usage by Period…" sel:@selector(openUsage:) obj:nil in:m];
    if (!gDemo) accountMenu(m);
    [m addItem:NSMenuItem.separatorItem];
    if (gCount && !gHidOpen)
        [self act:@"⚠ Allow “Input Monitoring” for Mkeys…" sel:@selector(openPrivacy:) obj:@"Privacy_ListenEvent"
            in:m];
    if (!ds.count) [self line:@"No keyboards yet. Type on one." in:m];
    int rank = 0;
    for (Device *d in ds) {
        BOOL on = d.online || d.viaOnline;
        rank++;
        NSMenuItem *top = [m addItemWithTitle:[NSString
            stringWithFormat:@"%@ #%d  %@   %@   %@ today", on ? @"●" : @"○", rank, d.title, span(d.up),
            num([d sumFrom:today])] action:nil keyEquivalent:@""];
        NSMenu *s = [NSMenu new];
        s.autoenablesItems = NO;
        top.submenu = s;
        NSMenuItem *ok = [self act:@"Open keymap" sel:@selector(openKeymap:) obj:d in:s];
        ok.enabled = d.vid.length > 0;
        NSMenuItem *vf = [self act:@"Vial Firmware…" sel:@selector(firmware:) obj:d in:s];
        vf.enabled = d.vid.length > 0;
        if (d.elsewhere) { [self line:@"On another computer" in:s]; continue; }
        [self act:@"Rename…" sel:@selector(rename:) obj:d in:s];
        [self act:@"Details…" sel:@selector(openStats:) obj:nil in:s];      // figures live in the window, not the menu
        if (d.vid.length) {
            [s addItem:NSMenuItem.separatorItem];
            NSString *b = baseOf(d.key), *mode = gSettings[[@"split:" stringByAppendingString:b]];
            if ([mode isEqualToString:@"manual"]) {
                NSString *cur = gSettings[[@"cur:" stringByAppendingString:b]];
                for (Device *u in [gDevices.allValues
                        sortedArrayUsingComparator:^NSComparisonResult(Device *x,
                        Device *y) { return [x.key compare:y.key]; }])
                    if ([u.key hasPrefix:[b stringByAppendingString:@"#"]]) {
                        NSMenuItem *it = [self act:[@"Plugged in now:  " stringByAppendingString:u.title]
                            sel:@selector(housingUse:) obj:u in:s];
                        it.state = [u.key isEqualToString:cur] ? NSControlStateValueOn : NSControlStateValueOff;
                    }
                [self act:@"New housing…" sel:@selector(housingNew:) obj:d in:s];
                [self act:@"Stop telling them apart" sel:@selector(splitOff:) obj:d in:s];
            } else if ([mode isEqualToString:@"tag"]) {
                if ([d.key isEqualToString:b])
                    [self act:@"Record name on keyboard…" sel:@selector(splitAsk:) obj:d in:s];
                [self act:@"Stop telling them apart" sel:@selector(splitOff:) obj:d in:s];
            } else [self act:@"Record name on keyboard…" sel:@selector(splitAsk:) obj:d in:s];
        }
        [s addItem:NSMenuItem.separatorItem];
        [self act:@"Forget this keyboard" sel:@selector(forget:) obj:d in:s];
    }
    [m addItem:NSMenuItem.separatorItem];
    NSMenuItem *ct = [self act:@"Count key presses" sel:@selector(toggleCount:) obj:nil in:m];
    ct.state = gCount ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *ty = [self act:@"Fix words typed in the wrong 한/영 mode (experimental)" sel:@selector(toggleTypo:)
        obj:nil in:m];
    ty.state = gTap ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *au = [self act:@"    Also convert by itself at Space" sel:@selector(toggleAuto:) obj:nil in:m];
    au.state = autoFix() ? NSControlStateValueOn : NSControlStateValueOff;
    [self act:[NSString stringWithFormat:@"    Shortcut:  %@   (change…)", hotName(gHotMods, gHotKey)]
        sel:@selector(askHot:) obj:nil in:m];
    NSMenuItem *fe = [self act:@"Level effects on names" sel:@selector(toggleFx:) obj:nil in:m];
    fe.state = gFxOn ? NSControlStateValueOn : NSControlStateValueOff;
    if (@available(macOS 13.0, *)) {
        NSMenuItem *lg = [self act:@"Start at login" sel:@selector(toggleLogin:) obj:nil in:m];
        lg.state = SMAppService.mainAppService.status == SMAppServiceStatusEnabled ? NSControlStateValueOn
            : NSControlStateValueOff;
    }
    [self line:@"Only the number of key presses is kept, never which keys." in:m];
    [m addItem:NSMenuItem.separatorItem];
    [self line:[NSString stringWithFormat:@"Version %@",
        [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]] in:m];
    [self act:@"Check for Updates…" sel:@selector(checkUpdates:) obj:nil in:m];
    [self act:@"Quit Mkeys" sel:@selector(quit:) obj:nil in:m];
}

- (void)quit:(id)s { [NSApp terminate:nil]; }
- (void)checkUpdates:(id)s { updateCheck(); }

- (void)openUsage:(id)s { usageOpen(); }

- (void)openPrivacy:(NSMenuItem *)s {
    [NSWorkspace.sharedWorkspace openURL:[NSURL
        URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?"
        stringByAppendingString:s.representedObject]]];
}

/* Open the keymap page for this board. WebHID needs Chrome or Edge. */
- (void)openKeymap:(NSMenuItem *)s {
    Device *d = s.representedObject;
    if (!d.vid.length) return;
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@?kb=%@:%@", SITE, d.vid, d.pid]];
    NSURL *app = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.google.Chrome"]
        ?: [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.microsoft.edgemac"];
    if (app)
        [NSWorkspace.sharedWorkspace openURLs:@[url] withApplicationAtURL:app
            configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
    else [NSWorkspace.sharedWorkspace openURL:url];
}

- (void)firmware:(NSMenuItem *)s { firmwareOpen(s.representedObject, ^{ [self openKeymap:s]; }); }
@end
