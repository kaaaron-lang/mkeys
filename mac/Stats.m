#import "Stats.h"
#import "App.h"
#import "Format.h"
#import "Usage.h"
#import <QuartzCore/QuartzCore.h>

static void txt(NSString *s, CGFloat x, CGFloat y, CGFloat w, NSFont *f, NSColor *c, NSTextAlignment al) {
    NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
    p.alignment = al; p.lineBreakMode = NSLineBreakByTruncatingTail;
    [s drawInRect:NSMakeRect(x, y, w, ceil(f.pointSize * 1.45))
        withAttributes:@{ NSFontAttributeName: f, NSForegroundColorAttributeName: c,
        NSParagraphStyleAttributeName: p }];
}

BOOL gFxOn = YES;      // level effects on names (setting "fx")
double gFxClock = -1;      // fixed time for frame captures
NSMutableDictionary<NSString *, NSNumber *> *gLab;      // test build: a movement per keyboard

/* Ranking view, custom-drawn to match the Windows app. */
@implementation StatsView
- (BOOL)isFlipped { return YES; }

- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        _fx = [NSMutableDictionary dictionary];
        __weak StatsView *me = self;
        _anim = [NSTimer timerWithTimeInterval:1 / 30.0 repeats:YES block:^(NSTimer *t) {
            StatsView *v = me;
            if (!v) { [t invalidate]; return; }
            if (v.moving && v.window.visible && !v.window.miniaturized && gFxClock < 0) v.needsDisplay = YES;
        }];
        [NSRunLoop.mainRunLoop addTimer:_anim forMode:NSRunLoopCommonModes];
    }
    return self;
}

- (long long)val:(Device *)d {
    NSDate *now = NSDate.date;
    return self.mode == 0 ? d.up : [d sumFrom:self.mode == 1 ? dayNum([now dateByAddingTimeInterval:-29 * 86400])
        : 0];
}

- (NSArray<Device *> *)ranked {
    return [shownDevices() sortedArrayUsingComparator:^NSComparisonResult(Device *a, Device *b) {
        long long x = [self val:a], y = [self val:b];
        if (x != y) return x > y ? NSOrderedAscending : NSOrderedDescending;
        NSComparisonResult r = [a.title localizedCaseInsensitiveCompare:b.title];
        return r != NSOrderedSame ? r : [a.key compare:b.key];
    }];
}

- (void)fit {
    NSRect f = self.frame;
    f.size.height = MAX(self.enclosingScrollView.contentSize.height, 12 + 72.0 * MAX(1, shownDevices().count));
    f.size.width = self.enclosingScrollView.contentSize.width;
    self.frame = f; self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirty {
    [hexColor(0x111111) set];
    NSRectFill(self.bounds);
    for (NSString *k in self.fx.allKeys)
        if (!findDevice(k)) [self.fx removeObjectForKey:k];      // forgotten keyboards
    NSArray<Device *> *ds = [self ranked];
    CGFloat W = self.bounds.size.width, R = W - 24;
    NSColor *fg = hexColor(0xF2F2F2), *mid = hexColor(0xA8A8A8), *dim = hexColor(0x777777), *acc = hexColor(0xFF6A00);
    if (!ds.count) {
        self.moving = NO;
        txt(@"No keyboards yet. Type on one.", 24, 30, W - 48, [NSFont systemFontOfSize:13], mid,
            NSTextAlignmentLeft);
        return;
    }
    NSDate *now = NSDate.date;
    int today = dayNum(now), d30 = dayNum([now dateByAddingTimeInterval:-29 * 86400]);
    long long top = MAX(1, [self val:ds[0]]);
    int i = 0;
    static double t0;
    if (!t0) t0 = CACurrentMediaTime();
    double ft = gFxClock >= 0 ? gFxClock : CACurrentMediaTime() - t0, dt = MIN(.05, MAX(0, ft - self.lastT));
    self.lastT = ft;
    BOOL mv = NO;
    NSFont *nameF = [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold],
        *badgeF = [NSFont systemFontOfSize:10 weight:NSFontWeightSemibold];
    for (Device *d in ds) {
        CGFloat y = 8 + 72.0 * i;
        i++;
        BOOL on = d.online || d.viaOnline;
        long long v = [self val:d];
        txt([NSString stringWithFormat:@"%d", i], 20, y + 8, 34,
            [NSFont monospacedDigitSystemFontOfSize:24 weight:NSFontWeightLight], i == 1 ? acc : (v > 0 ? fg : dim),
            NSTextAlignmentLeft);
        NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(60, y + 16, 8, 8)];
        if (on) { [acc set]; [dot fill]; }
        else {
            [hexColor(0x555555) set];
            dot.lineWidth = 1.5;
            [dot stroke];
        }
        {
            // name, by level (Fx.m)
            // experience = seconds connected + one second per key press
            int lv = gFxOn ? levelOf(d.up + [d sumFrom:0]) : 0;
            NSString *bd = gFxOn ? levelBadge(lv) : @"";
            CGFloat bw = gFxOn ? [bd sizeWithAttributes:@{ NSFontAttributeName: badgeF }].width + 8 : 0;
            NameFx *nf = self.fx[d.key];
            if (!nf) {
                nf = [[NameFx alloc] initWithSeed:(uint32_t)d.key.hash];
                self.fx[d.key] = nf;
            }
            NSNumber *lm = gLab[d.key];
            nf.motion = lm ? lm.intValue : [NameFx motionFor:lv];
            CGFloat used = [nf draw:d.title font:nameF x:78 y:y + 9 maxW:MAX(40, R - 78 - 130 - bw) level:lv online:on
                time:ft dt:dt];
            if (gFxOn) txt(bd, 78 + ceil(used) + 7, y + 12.5, bw + 10, badgeF, levelColor(lv), NSTextAlignmentLeft);
            if (on && [NameFx moves:lv]) mv = YES;
        }
        txt(self.mode == 0 ? span(v) : num(v), R - 130, y + 7, 130,
            [NSFont monospacedDigitSystemFontOfSize:16 weight:NSFontWeightRegular], v > 0 ? fg : dim,
            NSTextAlignmentRight);
        NSString *sub = [NSString stringWithFormat:@"connected %@   ·   today %@   ·   30 days %@   ·   total %@%@",
            span(d.up), num([d sumFrom:today]), num([d sumFrom:d30]), num([d sumFrom:0]), on ? @""
            : d.elsewhere ? @"   ·   on another computer" : @"   ·   not connected"];
        txt(sub, 78, y + 31, R - 78, [NSFont systemFontOfSize:11], dim, NSTextAlignmentLeft);
        [hexColor(0x2A2A2A) set];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(78, y + 54, R - 78, 4) xRadius:2 yRadius:2] fill];
        CGFloat bw = (R - 78) * v / (double)top;
        if (v > 0) {
            [(i == 1 ? acc : hexColor(0x8A8A8A)) set];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(78, y + 54, MAX(4, bw), 4) xRadius:2 yRadius:2] fill];
        }
    }
    self.moving = mv;
}
@end

static NSWindow *gStatsWin;
StatsView *gStatsView;
static NSTextField *gStatsSum;

void statsRefresh(void) {
    if (!gStatsWin.visible) return;
    int on = 0;
    NSArray<Device *> *all = shownDevices();
    for (Device *d in all)
        if (d.online || d.viaOnline) on++;
    gStatsSum.stringValue = [NSString stringWithFormat:@"%lu keyboard%@  ·  %d connected", (unsigned long)all.count,
        all.count == 1 ? @"" : @"s", on];
    [gStatsView fit];
}

void usageChanged(void) { statsRefresh(); usageRedraw(); }

@implementation App (Stats)

- (void)statsMode:(NSSegmentedControl *)c {
    gStatsView.mode = (int)c.selectedSegment;
    statsRefresh();
}

- (void)windowDidResize:(NSNotification *)n { statsRefresh(); }

- (void)openStats:(id)s {
    if (!gStatsWin) {
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 560, 470)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
            | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        w.title = @"Mkeys Statistics"; w.releasedWhenClosed = NO;
        w.minSize = NSMakeSize(420, 300);
        w.backgroundColor = hexColor(0x111111);
        w.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        w.titlebarAppearsTransparent = YES; w.delegate = (id)self;
        NSView *c = w.contentView;
        CGFloat W = 560, H = 470, top = 104;
        NSTextField *(^label)(NSString *, NSRect, NSFont *, NSColor *) =
            ^(NSString *t, NSRect r, NSFont *f, NSColor *col) {
            NSTextField *l = [NSTextField labelWithString:t];
            l.frame = r; l.font = f; l.textColor = col; l.autoresizingMask = NSViewMinYMargin;
            [c addSubview:l];
            return l;
        };
        label(@"MKEYS", NSMakeRect(24, H - 30, 200, 16), [NSFont systemFontOfSize:10 weight:NSFontWeightSemibold],
            hexColor(0xFF6A00));
        label(@"Ranking", NSMakeRect(24, H - 62, 200, 30), [NSFont systemFontOfSize:24 weight:NSFontWeightLight],
            hexColor(0xF2F2F2));
        gStatsSum = label(@"", NSMakeRect(W - 284, H - 54, 260, 16), [NSFont systemFontOfSize:11], hexColor(0xA8A8A8));
        gStatsSum.alignment = NSTextAlignmentRight;
        gStatsSum.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
        NSSegmentedControl *seg = [NSSegmentedControl
            segmentedControlWithLabels:@[@"Time connected", @"Keys · 30 days", @"Keys · all time"]
            trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(statsMode:)];
        seg.selectedSegment = 0;
        [seg sizeToFit];
        NSRect sf = seg.frame;
        sf.origin = NSMakePoint(22, H - top + 6);
        seg.frame = sf; seg.autoresizingMask = NSViewMinYMargin;
        [c addSubview:seg];
        NSScrollView *sc = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, W, H - top)];
        sc.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        sc.hasVerticalScroller = YES; sc.drawsBackground = NO; sc.borderType = NSNoBorder;
        gStatsView = [[StatsView alloc] initWithFrame:NSMakeRect(0, 0, W, H - top)];
        sc.documentView = gStatsView;
        [c addSubview:sc];
        [w center];
        gStatsWin = w;
    }
    [NSApp activateIgnoringOtherApps:YES];
    [gStatsWin makeKeyAndOrderFront:nil];
    statsRefresh();
}
@end
