// Usage over a chosen period. Same layout as the Windows app.
#import "Usage.h"
#import "Format.h"
#import "Device.h"

NSColor *hexColor(int v) {
    return [NSColor colorWithSRGBRed:((v >> 16) & 255) / 255.0 green:((v >> 8) & 255) / 255.0 blue:(v & 255) / 255.0
        alpha:1];
}

static NSColor *mixColor(int a, int b, CGFloat t) {
    CGFloat r = ((a >> 16) & 255) + ((((b >> 16) & 255) - ((a >> 16) & 255)) * t),
        g = ((a >> 8) & 255) + ((((b >> 8) & 255) - ((a >> 8) & 255)) * t),
        bl = (a & 255) + (((b & 255) - (a & 255)) * t);
    return [NSColor colorWithSRGBRed:r / 255 green:g / 255 blue:bl / 255 alpha:1];
}

enum { BG = 0x111111, FG = 0xF2F2F2, MID = 0xB0B0B0, DIM = 0x747474, ACC = 0xFF6A00 };
static NSFont *textFont(CGFloat s, NSFontWeight w) { return [NSFont systemFontOfSize:s weight:w]; }
static NSFont *digitFont(CGFloat s, NSFontWeight w) { return [NSFont monospacedDigitSystemFontOfSize:s weight:w]; }

static CGFloat textWidth(NSString *s, NSFont *f) {
    return ceil([s sizeWithAttributes:@{ NSFontAttributeName: f }].width);
}

static void drawText(NSString *s, NSRect r, NSFont *f, NSColor *c, NSTextAlignment al) {
    NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
    p.alignment = al; p.lineBreakMode = NSLineBreakByTruncatingTail;
    [s drawInRect:r withAttributes:@{ NSFontAttributeName: f, NSForegroundColorAttributeName: c,
        NSParagraphStyleAttributeName: p }];
}

static CGFloat drawCaps(NSString *s, CGFloat x, CGFloat y, NSColor *c, BOOL right) {
    // small capitals with air between the letters
    NSDictionary *a = @{ NSFontAttributeName: textFont(9.5, NSFontWeightSemibold), NSForegroundColorAttributeName: c,
        NSKernAttributeName: @2.1 };
    CGFloat w = ceil([s sizeWithAttributes:a].width) - 2;
    [s drawAtPoint:NSMakePoint(right ? x - w : x, y) withAttributes:a];
    return w;
}

static void fillRound(NSRect r, CGFloat rad, NSColor *c) {
    [c set];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:rad yRadius:rad] fill];
}

static void strokeRound(NSRect r, CGFloat rad, NSColor *c, CGFloat w) {
    [c set];
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, w / 2, w / 2) xRadius:rad yRadius:rad];
    p.lineWidth = w;
    [p stroke];
}

// day keys are Gregorian on both systems
static NSCalendar *calendar(void) {
    static NSCalendar *g;
    if (!g) g = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    return g;
}

static NSDate *dayStart(NSDate *d) { return [calendar() startOfDayForDate:d]; }

static NSDate *addDays(NSDate *d, NSInteger n) {
    return [calendar() dateByAddingUnit:NSCalendarUnitDay value:n toDate:d options:0];
}

static NSDate *addMonths(NSDate *d, NSInteger n) {
    return [calendar() dateByAddingUnit:NSCalendarUnitMonth value:n toDate:d options:0];
}

static NSDate *monthStart(NSDate *d) {
    NSDateComponents *c = [calendar() components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:d];
    c.day = 1;
    return [calendar() dateFromComponents:c];
}

static NSDate *dateFromKey(int k) {
    NSDateComponents *c = [NSDateComponents new];
    c.year = k / 10000; c.month = k / 100 % 100; c.day = k % 100;
    return [calendar() dateFromComponents:c];
}

static NSInteger dayOfMonth(NSDate *d) { return [calendar() component:NSCalendarUnitDay fromDate:d]; }
static NSInteger weekdayIndex(NSDate *d) { return ([calendar() component:NSCalendarUnitWeekday fromDate:d] + 5) % 7; }      // Monday = 0

static NSString *formatDate(NSDate *d, NSString *f) {
    NSDateFormatter *x = [NSDateFormatter new];
    x.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    x.dateFormat = f;
    return [x stringFromDate:d];
}

static NSString *dateLabel(NSDate *d) {
    BOOL same = [calendar() component:NSCalendarUnitYear fromDate:d] == [calendar() component:NSCalendarUnitYear
        fromDate:NSDate.date];
    return formatDate(d, same ? @"MMM d" : @"MMM d, yyyy");
}

static NSString *shortCount(long long n) {
    return n >= 1000000 ? [NSString stringWithFormat:@"%.1fM", n / 1e6]
        : n >= 10000 ? [NSString stringWithFormat:@"%.0fk", round(n / 1e3)]
        : n >= 1000 ? [NSString stringWithFormat:@"%.1fk", n / 1e3] : [NSString stringWithFormat:@"%lld", n];
}

static NSString *shortTime(long long s) {
    long long h = s / 3600, m = (s % 3600 + 30) / 60;
    if (m == 60) { h++; m = 0; }
    return h > 0 ? (m > 0 ? [NSString stringWithFormat:@"%lldh %lldm", h, m]
        : [NSString stringWithFormat:@"%lldh", h]) : s > 0 && m == 0 ? @"<1m"
        : [NSString stringWithFormat:@"%lldm", m];
}

static NSString *fullCount(long long n) {
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.numberStyle = NSNumberFormatterDecimalStyle;
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.usesGroupingSeparator = YES; f.groupingSeparator = @",";
    return [f stringFromNumber:@(n)];
}

/* kept for the session, so the window opens as it was left */
static BOOL gKeys = YES, gKeysSet;
static NSString *gPreset = @"30d";
static NSDate *gFrom, *gTo, *gMonth, *gAnchor;
static NSMutableSet<NSString *> *gSel;

static long long amountOn(Device *d, int k) { return gKeys ? [d keysOn:k] : [d secsOn:k]; }
static BOOL isPicked(Device *d) { return gSel.count == 0 || [gSel containsObject:d.key]; }
static NSString *valueText(long long v) { return gKeys ? shortCount(v) : shortTime(v); }

static NSDate *firstDay(void) {
    int m = INT_MAX;
    for (Device *d in shownDevices()) {
        for (NSNumber *k in d.days) m = MIN(m, k.intValue);
        for (NSNumber *k in d.secs) m = MIN(m, k.intValue);
        if (gAll) {
            for (NSNumber *k in d.odays) m = MIN(m, k.intValue);
            for (NSNumber *k in d.osecs) m = MIN(m, k.intValue);
        }
    }
    NSDate *f = m == INT_MAX ? nil : dateFromKey(m);
    return f ?: dayStart(NSDate.date);
}

@interface USums : NSObject
@property long long tot, keys, secs, best, allTot;
@property int days, act;
@property NSDate *bestDay;
@property NSMutableDictionary<NSString *, NSNumber *> *per;
@property NSMutableArray<Device *> *used, *idle;
@end

@implementation USums
@end

static USums *sumUsage(void) {
    USums *s = [USums new];
    s.per = [NSMutableDictionary dictionary];
    s.used = [NSMutableArray array];
    s.idle = [NSMutableArray array];
    s.best = -1;
    NSArray<Device *> *ds = shownDevices();
    long long *per = calloc(ds.count + 1, sizeof(long long));
    int last = dayNum(gTo);
    for (NSDate *day = gFrom; dayNum(day) <= last; day = addDays(day, 1)) {
        s.days++;
        int k = dayNum(day);
        long long dv = 0;
        for (NSUInteger i = 0; i < ds.count; i++) {
            Device *d = ds[i];
            long long a = [d keysOn:k], b = [d secsOn:k], v = gKeys ? a : b;
            per[i] += v; s.allTot += v;
            if (isPicked(d)) { s.keys += a; s.secs += b; dv += v; }
        }
        if (dv > 0) s.act++;
        if (dv > s.best) { s.best = dv; s.bestDay = day; }
    }
    s.tot = gKeys ? s.keys : s.secs;
    for (NSUInteger i = 0; i < ds.count; i++) {
        s.per[ds[i].key] = @(per[i]);
        [(per[i] > 0 ? s.used : s.idle) addObject:ds[i]];
    }
    free(per);
    NSComparator c = ^NSComparisonResult(Device *a, Device *b) {
        long long x = s.per[a.key].longLongValue, y = s.per[b.key].longLongValue;
        if (x != y) return x > y ? NSOrderedAscending : NSOrderedDescending;
        return [a.title localizedCaseInsensitiveCompare:b.title];
    };
    [s.used sortUsingComparator:c];
    [s.idle sortUsingComparator:c];
    return s;
}

static NSString *rangeText(void) {
    NSInteger n = [calendar() components:NSCalendarUnitDay fromDate:gFrom toDate:gTo options:0].day + 1;
    return dayNum(gFrom) == dayNum(gTo) ? dateLabel(gFrom)
        : [NSString stringWithFormat:@"%@ – %@ · %ld days", dateLabel(gFrom), dateLabel(gTo), (long)n];
}

static NSString *keyboardLabel(void) {
    if (gSel.count == 0) return @"All keyboards";
    if (gSel.count == 1) {
        Device *d = findDevice(gSel.anyObject);
        if (d) return d.title;
    }
    return [NSString stringWithFormat:@"%lu keyboards", (unsigned long)gSel.count];
}

static void applyPreset(NSString *p) {
    NSDate *t = dayStart(NSDate.date);
    gPreset = p; gTo = t;
    if ([p isEqual:@"7d"]) gFrom = addDays(t, -6);
    else if ([p isEqual:@"30d"]) gFrom = addDays(t, -29);
    else if ([p isEqual:@"tm"]) gFrom = monthStart(t);
    else if ([p isEqual:@"lm"]) {
        gFrom = addMonths(monthStart(t), -1);
        gTo = addDays(monthStart(t), -1);
    } else if ([p isEqual:@"ty"]) {
        NSDateComponents *c = [calendar() components:NSCalendarUnitYear fromDate:t];
        c.month = 1; c.day = 1;
        gFrom = [calendar() dateFromComponents:c];
    } else if ([p isEqual:@"all"]) {
        gFrom = firstDay();
        if (dayNum(gFrom) > dayNum(t)) gFrom = t;
    }
    gAnchor = gFrom;
    gMonth = monthStart(gTo);
}

@class UPicker;
@interface UView : NSView <NSTextFieldDelegate>
@property NSMutableArray *hits;      // [NSValue rect, NSString id]
@property NSMutableArray *cells;      // [NSValue rect, NSDate day]
@property NSString *hover;
@property NSDate *hoverDay;
@property NSPoint mouse;
@property BOOL dragging, all;
@property NSString *q;
@property CGFloat listScroll, pageScroll, listMax, pageMax;
@property NSRect listArea;
@property NSTextField *search;
@property NSPopover *pop;
@property NSTimer *tick;
@end

/* the list of keyboards to show, with a search field; several can be ticked */
@interface UPicker : NSView <NSTextFieldDelegate>
@property (weak) UView *owner;
@property NSTextField *q;
@property NSMutableArray *hits;
@property NSString *hover;
@property CGFloat scroll, maxScroll;
@end

static NSTextField *makeField(NSString *ph) {
    NSTextField *t = [NSTextField new];
    t.bezeled = NO; t.bordered = NO; t.drawsBackground = NO; t.focusRingType = NSFocusRingTypeNone;
    t.font = textFont(13, NSFontWeightRegular);
    t.textColor = hexColor(FG);
    t.placeholderAttributedString = [[NSAttributedString alloc] initWithString:ph
        attributes:@{ NSFontAttributeName: textFont(13, NSFontWeightRegular),
        NSForegroundColorAttributeName: hexColor(DIM) }];
    t.cell.scrollable = YES; t.cell.wraps = NO;
    return t;
}

@implementation UView
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }

- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        _hits = [NSMutableArray array];
        _cells = [NSMutableArray array];
        _q = @"";
        _search = makeField(@"Search");
        _search.delegate = self; _search.hidden = YES;
        [self addSubview:_search];
        __weak UView *me = self;
        _tick = [NSTimer scheduledTimerWithTimeInterval:3 repeats:YES block:^(NSTimer *t) {
            UView *v = me;
            if (!v) { [t invalidate]; return; }
            if (v.window.visible && !v.window.miniaturized) v.needsDisplay = YES;
        }];
    }
    return self;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *a in self.trackingAreas) [self removeTrackingArea:a];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow
        | NSTrackingInVisibleRect owner:self userInfo:nil]];
}

- (void)textChanged {
    self.q = [self.search.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    self.listScroll = 0; self.needsDisplay = YES;
}

- (void)controlTextDidChange:(NSNotification *)n { [self textChanged]; }

- (BOOL)control:(NSControl *)c textView:(NSTextView *)tv doCommandBySelector:(SEL)sel {
    if (sel == @selector(cancelOperation:)) { [self escape]; return YES; }
    return NO;
}

- (void)escape {
    if (self.search.stringValue.length) {
        self.search.stringValue = @"";
        [self textChanged];
        return;
    }
    if (self.all) { [self less]; return; }
    [self.window performClose:nil];
}

- (void)cancelOperation:(id)s { [self escape]; }

- (void)less {
    self.all = NO; self.q = @""; self.search.stringValue = @""; self.search.hidden = YES;
    self.listScroll = 0;
    [self.window makeFirstResponder:self];
    self.needsDisplay = YES;
}

- (NSDate *)clampMonth:(NSDate *)m {
    NSDate *hi = monthStart(NSDate.date), *lo = monthStart(firstDay());
    if (dayNum(lo) > dayNum(addMonths(hi, -12))) lo = addMonths(hi, -12);
    return dayNum(m) > dayNum(hi) ? hi : dayNum(m) < dayNum(lo) ? lo : m;
}

- (void)month:(int)n { gMonth = [self clampMonth:addMonths(gMonth, n)]; self.needsDisplay = YES; }

- (void)keyDown:(NSEvent *)e {
    unichar c = e.charactersIgnoringModifiers.length ? [e.charactersIgnoringModifiers characterAtIndex:0] : 0;
    if (c == NSLeftArrowFunctionKey || c == NSPageUpFunctionKey) [self month:-1];
    else if (c == NSRightArrowFunctionKey || c == NSPageDownFunctionKey) [self month:1];
    else [super keyDown:e];
}

- (NSString *)hitAt:(NSPoint)p {
    for (NSArray *h in self.hits.reverseObjectEnumerator)
        if (NSPointInRect(p, [h[0] rectValue])) return h[1];
    return nil;
}

- (NSDate *)dayAt:(NSPoint)p {
    for (NSArray *c in self.cells)
        if (NSPointInRect(p, [c[0] rectValue])) return c[1];
    return nil;
}

- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    if (self.window.firstResponder != self.search.currentEditor) [self.window makeFirstResponder:self];
    NSDate *d = [self dayAt:p];
    if (d) {
        if (e.modifierFlags & NSEventModifierFlagShift) {
            if (dayNum(d) < dayNum(gAnchor)) { gFrom = d; gTo = gAnchor; }
            else { gFrom = gAnchor; gTo = d; }
        }      // from the day last clicked
        else { self.dragging = YES; gAnchor = gFrom = gTo = d; }
        gPreset = @"";
        self.needsDisplay = YES;
        return;
    }
    NSString *h = [self hitAt:p];
    if (!h) return;
    if ([h isEqual:@"m:k"] || [h isEqual:@"m:s"]) gKeys = [h isEqual:@"m:k"];
    else if ([h isEqual:@"kb"]) { [self openPicker]; return; }
    else if ([h hasPrefix:@"p:"]) applyPreset([h substringFromIndex:2]);
    else if ([h isEqual:@"prev"]) [self month:-1];
    else if ([h isEqual:@"next"]) [self month:1];
    else if ([h isEqual:@"more"]) {
        self.all = YES; self.listScroll = 0; self.search.hidden = NO;
        [self display];
        [self.window makeFirstResponder:self.search];
    } else if ([h isEqual:@"less"]) [self less];
    else if ([h hasPrefix:@"dev:"]) {
        NSString *k = [h substringFromIndex:4];
        BOOL only = gSel.count == 1 && [gSel containsObject:k];
        [gSel removeAllObjects];
        if (!only) [gSel addObject:k];
    } else if ([h isEqual:@"clear"]) [gSel removeAllObjects];
    self.needsDisplay = YES;
}

- (void)mouseDragged:(NSEvent *)e {
    if (!self.dragging) return;
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    self.mouse = p;
    NSDate *d = [self dayAt:p];
    if (!d) return;
    if (dayNum(d) < dayNum(gAnchor)) { gFrom = d; gTo = gAnchor; }
    else { gFrom = gAnchor; gTo = d; }
    self.needsDisplay = YES;
}

- (void)mouseUp:(NSEvent *)e {
    if (self.dragging) { self.dragging = NO; self.needsDisplay = YES; }
}

- (void)mouseMoved:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    self.mouse = p;
    NSDate *d = [self dayAt:p];
    NSString *h = d ? nil : [self hitAt:p];
    if (d || h) [NSCursor.pointingHandCursor set];
    else [NSCursor.arrowCursor set];
    if (d || self.hoverDay || ![h ?: @"" isEqual:self.hover ?: @""]) {
        self.hover = h; self.hoverDay = d; self.needsDisplay = YES;
    }
}

- (void)mouseExited:(NSEvent *)e {
    self.hover = nil; self.hoverDay = nil;
    [NSCursor.arrowCursor set];
    self.needsDisplay = YES;
}

- (void)scrollWheel:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    CGFloat dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 24;
    if (self.all && self.pageMax == 0 && NSPointInRect(p, self.listArea))
        self.listScroll = MAX(0, MIN(self.listMax, self.listScroll - dy));
    else if (self.pageMax > 0) self.pageScroll = MAX(0, MIN(self.pageMax, self.pageScroll - dy));
    else return;
    self.needsDisplay = YES;
}

- (void)openPicker {
    if (self.pop.shown) { [self.pop close]; return; }
    NSRect kb = NSZeroRect;
    for (NSArray *h in self.hits)
        if ([h[1] isEqual:@"kb"]) kb = [h[0] rectValue];
    NSPopover *p = [NSPopover new];
    p.behavior = NSPopoverBehaviorTransient;
    p.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    UPicker *v = [[UPicker alloc] initWithFrame:NSMakeRect(0, 0, 300,
        MIN(440, 56 + 30 + 30.0 * shownDevices().count + 48))];
    v.owner = self;
    NSViewController *vc = [NSViewController new];
    vc.view = v;
    p.contentViewController = vc; p.contentSize = v.frame.size;
    self.pop = p;
    [p showRelativeToRect:kb ofView:self preferredEdge:NSRectEdgeMaxY];
    [v.window makeFirstResponder:v.q];
}

/* ---- drawing ---- */
- (CGFloat)pill:(NSString *)hid text:(NSString *)s x:(CGFloat)x y:(CGFloat)y on:(BOOL)on {
    NSFont *f = textFont(12, on ? NSFontWeightSemibold : NSFontWeightRegular);
    CGFloat w = textWidth(s, f) + 24, h = 28;
    NSRect r = NSMakeRect(x, y, w, h);
    BOOL hot = [self.hover isEqual:hid];
    if (on) {
        fillRound(r, h / 2, hexColor(ACC));
        drawText(s, NSMakeRect(x, y + 6, w, 18), f, hexColor(0x140C04), NSTextAlignmentCenter);
    } else {
        if (hot) fillRound(r, h / 2, hexColor(0x1E1E1E));
        strokeRound(r, h / 2, hexColor(hot ? 0x555555 : 0x2C2C2C), 1);
        drawText(s, NSMakeRect(x, y + 6, w, 18), f, hexColor(MID), NSTextAlignmentCenter);
    }
    [self.hits addObject:@[[NSValue valueWithRect:r], hid]];
    return w;
}

- (CGFloat)segW {
    NSFont *f = textFont(12, NSFontWeightRegular);
    return textWidth(@"Key presses", f) + textWidth(@"Time connected", f) + 48;
}

- (void)segAt:(CGFloat)x y:(CGFloat)y {
    NSFont *f = textFont(12, NSFontWeightRegular);
    CGFloat h = 30, w1 = textWidth(@"Key presses", f) + 22, w2 = textWidth(@"Time connected", f) + 22;
    fillRound(NSMakeRect(x, y, w1 + w2 + 4, h), h / 2, hexColor(0x1B1B1B));
    NSRect a = NSMakeRect(x + 2, y + 2, w1, h - 4), b = NSMakeRect(NSMaxX(a), y + 2, w2, h - 4);
    fillRound(gKeys ? a : b, (h - 4) / 2, hexColor(0x2E2E2E));
    drawText(@"Key presses", NSMakeRect(a.origin.x, y + 7, w1, 18), f,
        hexColor(gKeys ? FG : [self.hover isEqual:@"m:k"] ? MID : DIM), NSTextAlignmentCenter);
    drawText(@"Time connected", NSMakeRect(b.origin.x, y + 7, w2, 18), f,
        hexColor(!gKeys ? FG : [self.hover isEqual:@"m:s"] ? MID : DIM), NSTextAlignmentCenter);
    [self.hits addObject:@[[NSValue valueWithRect:a], @"m:k"]];
    [self.hits addObject:@[[NSValue valueWithRect:b], @"m:s"]];
}

- (CGFloat)kbW { return MIN(240, textWidth(keyboardLabel(), textFont(12, NSFontWeightRegular)) + 44); }

- (void)kbAtRight:(CGFloat)right y:(CGFloat)y {
    CGFloat h = 30, w = [self kbW];
    NSRect r = NSMakeRect(right - w, y, w, h);
    BOOL on = gSel.count > 0, hot = [self.hover isEqual:@"kb"];
    fillRound(r, h / 2, hexColor(on ? 0x2A1A10 : hot ? 0x222222 : 0x1B1B1B));
    drawText(keyboardLabel(), NSMakeRect(r.origin.x + 14, y + 7, w - 38, 18), textFont(12, NSFontWeightRegular),
        hexColor(on ? ACC : FG), NSTextAlignmentLeft);
    {
        NSBezierPath *v = [NSBezierPath bezierPath];
        CGFloat cx = NSMaxX(r) - 18, cy = y + h / 2;
        [v moveToPoint:NSMakePoint(cx - 4, cy - 2)];
        [v lineToPoint:NSMakePoint(cx + 4, cy - 2)];
        [v lineToPoint:NSMakePoint(cx, cy + 3)];
        [v closePath];
        [hexColor(DIM) set];
        [v fill];
    }
    [self.hits addObject:@[[NSValue valueWithRect:r], @"kb"]];
}

static NSColor *heatColor(long long v, long long mx) {
    if (v <= 0) return hexColor(0x1C1C1C);
    CGFloat t = pow(v / (double)MAX(1, mx), .6);
    return mixColor(BG, ACC, .18 + .82 * t);
}

- (void)track:(CGFloat)x y:(CGFloat)y w:(CGFloat)w t:(double)t color:(NSColor *)c {
    fillRound(NSMakeRect(x, y, w, 4), 2, hexColor(0x2A2A2A));
    if (t > 0) fillRound(NSMakeRect(x, y, MAX(4, w * MIN(1, t)), 4), 2, c);
}

- (void)line:(Device *)d v:(long long)v all:(long long)allT x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w {
    NSString *hid = [@"dev:" stringByAppendingString:d.key];
    BOOL on = [gSel containsObject:d.key], hot = [self.hover isEqual:hid];
    NSFont *fv = digitFont(12.5, NSFontWeightRegular);
    CGFloat vw = textWidth(valueText(v), fv) + 8;
    drawText(d.title, NSMakeRect(x, y, w - vw, 20), textFont(13, NSFontWeightRegular), hexColor(on || hot ? ACC : FG),
        NSTextAlignmentLeft);
    drawText(valueText(v), NSMakeRect(x + w - vw, y + 1, vw, 20), fv, hexColor(MID), NSTextAlignmentRight);
    [self track:x y:y + 24 w:w t:v / (double)allT color:hexColor(ACC)];
    [self.hits addObject:@[[NSValue valueWithRect:NSMakeRect(x, y - 4, w, 34)], hid]];
}

- (void)drawRect:(NSRect)dirty {
    [hexColor(BG) set];
    NSRectFill(self.bounds);
    [self.hits removeAllObjects];
    [self.cells removeAllObjects];
    NSDate *today = dayStart(NSDate.date);
    if (dayNum(gTo) > dayNum(today)) gTo = today;
    if (dayNum(gFrom) > dayNum(gTo)) gFrom = gTo;
    USums *s = sumUsage();
    CGFloat W = self.bounds.size.width, H = self.bounds.size.height;
    BOOL nar = W < 700;
    CGFloat P = nar ? 20 : 28, R = W - P;
    self.pageScroll = MAX(0, MIN(self.pageMax, self.pageScroll));
    CGFloat y0 = nar ? -self.pageScroll : 0;

    fillRound(NSMakeRect(P, y0 + 25, 7, 7), 1.5, hexColor(ACC));
    drawCaps(@"USAGE", P + 15, y0 + 21, hexColor(MID), NO);
    NSFont *big = [NSFont systemFontOfSize:nar ? 34 : 40 weight:NSFontWeightLight];
    NSString *bs = gKeys ? fullCount(s.tot) : shortTime(s.tot);
    drawText(bs, NSMakeRect(P - 2, y0 + 40, R - P, 52), big, hexColor(FG), NSTextAlignmentLeft);
    CGFloat sy = y0 + 40 + (nar ? 44 : 52);
    NSString *sub = [NSString stringWithFormat:@"%@%@ · %@", gKeys ? @"key presses" : @"connected",
        gSel.count ? [@" · " stringByAppendingString:keyboardLabel()] : @"", rangeText()];
    drawText(sub, NSMakeRect(P, sy, R - P - (nar ? 0 : [self segW] + 20), 18), textFont(13, NSFontWeightRegular),
        hexColor(MID), NSTextAlignmentLeft);
    CGFloat y;
    if (!nar) {
        [self segAt:R - [self segW] y:y0 + 36];
        [self kbAtRight:R y:y0 + 76];
        y = y0 + 126;
    } else {
        y = sy + 30;
        [self segAt:P y:y];
        if (P + [self segW] + 10 + [self kbW] <= R) [self kbAtRight:R y:y];
        else { y += 38; [self kbAtRight:P + [self kbW] y:y]; }
        y += 44;
    }
    {
        NSArray *pre = @[@[@"7d", @"7 days"], @[@"30d", @"30 days"], @[@"tm", @"This month"], @[@"lm", @"Last month"],
            @[@"ty", @"This year"], @[@"all", @"All"]];
        CGFloat x = P;
        for (NSArray *p in pre) {
            BOOL on = [gPreset isEqual:p[0]];
            CGFloat w = textWidth(p[1], textFont(12, on ? NSFontWeightSemibold : NSFontWeightRegular)) + 24;
            if (x + w > R && x > P) { x = P; y += 34; }
            x += [self pill:[@"p:" stringByAppendingString:p[0]] text:p[1] x:x y:y on:on] + 5;
        }
        y += 28 + 22;
    }

    // calendar
    CGFloat top = y, calW = nar ? MIN(R - P, 480) : MIN(440, (R - P - 32) * .55), cx = P, cw = floor(calW / 7);
    {
        NSRect pv = NSMakeRect(cx, top, 28, 28), nx = NSMakeRect(cx + 7 * cw - 28, top, 28, 28);
        for (int i = 0; i < 2; i++) {
            NSRect r = i ? nx : pv;
            NSString *hid = i ? @"next" : @"prev";
            BOOL hot = [self.hover isEqual:hid];
            if (hot) fillRound(r, 14, hexColor(0x1E1E1E));
            drawText(i ? @"›" : @"‹", NSMakeRect(r.origin.x, top + 2, 28, 24), textFont(18, NSFontWeightRegular),
                hexColor(hot ? FG : MID), NSTextAlignmentCenter);
            [self.hits addObject:@[[NSValue valueWithRect:r], hid]];
        }
        drawText(formatDate(gMonth, @"MMMM yyyy"), NSMakeRect(cx, top + 5, 7 * cw, 20),
            textFont(14, NSFontWeightSemibold), hexColor(FG), NSTextAlignmentCenter);
        NSArray *wd = @[@"MON", @"TUE", @"WED", @"THU", @"FRI", @"SAT", @"SUN"];
        NSDictionary *wa = @{ NSFontAttributeName: textFont(10, NSFontWeightRegular),
            NSForegroundColorAttributeName: hexColor(DIM), NSKernAttributeName: @1.2 };
        for (int i = 0; i < 7; i++) {
            CGFloat w = [wd[i] sizeWithAttributes:wa].width;
            [wd[i] drawAtPoint:NSMakePoint(cx + i * cw + (cw - w) / 2, top + 38) withAttributes:wa];
        }
    }
    NSDate *first = gMonth, *start = addDays(first, -weekdayIndex(first)), *last = addDays(addMonths(first, 1), -1);
    NSInteger span = [calendar() components:NSCalendarUnitDay fromDate:start toDate:last options:0].day + 1;
    int rows = (int)ceil(span / 7.0);
    CGFloat gy = top + 60, hintH = 24, ch = nar ? MIN(56, MAX(40, cw))
        : MAX(40, MIN(56, floor((H - 20 - gy - hintH) / rows)));
    NSArray<Device *> *shown = shownDevices();
    long long mx = 1;
    for (NSDate *d = first; dayNum(d) <= dayNum(last) && dayNum(d) <= dayNum(today); d = addDays(d, 1)) {
        long long v = 0;
        for (Device *dv in shown)
            if (isPicked(dv)) v += amountOn(dv, dayNum(d));
        mx = MAX(mx, v);
    }
    NSColor *band = mixColor(BG, ACC, .13);
    int kf = dayNum(gFrom), kt = dayNum(gTo), kd = dayNum(today);
    NSInteger mon = [calendar() component:NSCalendarUnitMonth fromDate:gMonth];
    for (int i = 0; i < rows * 7; i++) {
        NSDate *d = addDays(start, i);
        int k = dayNum(d), col = i % 7, row = i / 7;
        BOOL out = [calendar() component:NSCalendarUnitMonth fromDate:d] != mon, fut = k > kd, inr = !out && k >= kf
            && k <= kt;
        NSRect c = NSMakeRect(cx + col * cw, gy + row * ch, cw, ch);
        if (inr) {
            BOOL l = k == kf || col == 0, r = k == kt || col == 6;
            NSRect b = NSMakeRect(c.origin.x + (l ? 3 : 0), c.origin.y + 3, cw - (l ? 3 : 0) - (r ? 3 : 0), ch - 6);
            [band set];
            if (l && r) [[NSBezierPath bezierPathWithRoundedRect:b xRadius:12 yRadius:12] fill];
            else if (!l && !r) NSRectFill(b);
            else {
                [[NSBezierPath bezierPathWithRoundedRect:b xRadius:12 yRadius:12] fill];
                NSRectFill(l ? NSMakeRect(NSMidX(b), b.origin.y, b.size.width / 2, b.size.height)
                    : NSMakeRect(b.origin.x, b.origin.y, b.size.width / 2, b.size.height));
            }
        }
        if (out) {
            drawText([NSString stringWithFormat:@"%ld", (long)dayOfMonth(d)],
                NSMakeRect(c.origin.x + 12, c.origin.y + 10, cw, 16), textFont(11, NSFontWeightRegular),
                hexColor(0x343434), NSTextAlignmentLeft);
            continue;
        }
        NSRect sq = NSInsetRect(c, 5, 6);
        long long v = 0;
        if (!fut)
            for (Device *dv in shown)
                if (isPicked(dv)) v += amountOn(dv, k);
        if (!fut) fillRound(sq, 9, heatColor(v, mx));
        if (k == kf || k == kt) strokeRound(sq, 9, hexColor(ACC), 2);
        else if (k == kd) strokeRound(sq, 9, hexColor(FG), 1.5);
        else if (self.hoverDay && dayNum(self.hoverDay) == k && !fut) strokeRound(sq, 9, hexColor(0x777777), 1);
        BOOL hot = v > 0 && pow(v / (double)mx, .6) > .55;
        drawText([NSString stringWithFormat:@"%ld", (long)dayOfMonth(d)],
            NSMakeRect(sq.origin.x + 7, sq.origin.y + 4, sq.size.width, 16), digitFont(11, NSFontWeightRegular),
            hot ? hexColor(0xFFECDE) : hexColor(MID), NSTextAlignmentLeft);
        if (v > 0 && sq.size.height >= 34)
            drawText(valueText(v), NSMakeRect(sq.origin.x, NSMaxY(sq) - 17, sq.size.width - 7, 14),
                digitFont(10, NSFontWeightRegular), hexColor(0xE8E8E8), NSTextAlignmentRight);
        if (!fut) [self.cells addObject:@[[NSValue valueWithRect:c], d]];
    }
    CGFloat calB = gy + rows * ch;
    drawText(@"Drag across days to choose a period.  Shift-click stretches it.",
        NSMakeRect(cx + 4, calB + 6, 7 * cw, 16), textFont(11, NSFontWeightRegular), hexColor(0x545454),
        NSTextAlignmentLeft);
    calB += hintH;

    // side
    CGFloat sx = nar ? P : P + calW + 32, sw = R - sx, yy = nar ? calB + 16 : top + 2;
    {
        CGFloat half = sw / 2;
        NSArray *lab = @[@"ACTIVE DAYS", @"PER ACTIVE DAY", gKeys ? @"CONNECTED" : @"KEY PRESSES", @"BUSIEST"];
        NSFont *fv = [NSFont systemFontOfSize:21 weight:NSFontWeightLight];
        for (int i = 0; i < 4; i++) {
            CGFloat x = sx + (i % 2) * half, ty = yy + (i / 2) * 62;
            drawCaps(lab[i], x, ty, hexColor(DIM), NO);
            if (i == 0) {
                NSString *a = [NSString stringWithFormat:@"%d", s.act];
                drawText(a, NSMakeRect(x, ty + 14, half, 28), fv, hexColor(FG), NSTextAlignmentLeft);
                drawText([NSString stringWithFormat:@"/ %d", s.days],
                    NSMakeRect(x + textWidth(a, fv) + 6, ty + 23, half, 16), textFont(11, NSFontWeightRegular),
                    hexColor(DIM), NSTextAlignmentLeft);
            } else if (i == 1)
                drawText(s.act > 0 ? valueText(s.tot / s.act) : @"—", NSMakeRect(x, ty + 14, half, 28), fv,
                    hexColor(FG), NSTextAlignmentLeft);
            else if (i == 2)
                drawText(gKeys ? shortTime(s.secs) : shortCount(s.keys), NSMakeRect(x, ty + 14, half, 28), fv,
                    hexColor(FG), NSTextAlignmentLeft);
            else
                drawText(s.best > 0 ? [NSString stringWithFormat:@"%@ · %@", dateLabel(s.bestDay), valueText(s.best)]
                    : @"—", NSMakeRect(x, ty + 19, half - 4, 22),
                    [NSFont systemFontOfSize:15 weight:NSFontWeightLight], hexColor(FG), NSTextAlignmentLeft);
        }
        yy += 130;
    }
    drawCaps(@"KEYBOARDS", sx, yy, hexColor(DIM), NO);
    if (gSel.count) {
        CGFloat w = textWidth(@"show all", textFont(12, NSFontWeightRegular)) + 4;
        NSRect r = NSMakeRect(R - w, yy - 3, w, 18);
        drawText(@"show all", r, textFont(12, NSFontWeightRegular),
            hexColor([self.hover isEqual:@"clear"] ? FG : ACC), NSTextAlignmentRight);
        [self.hits addObject:@[[NSValue valueWithRect:r], @"clear"]];
    }
    yy += 22;
    long long allT = MAX(1, s.allTot);
    CGFloat rowH = 36;
    NSArray<Device *> *used = s.used;
    if (!self.all) {
        BOOL cut = used.count > 6;
        NSUInteger n = cut ? 5 : used.count;
        for (NSUInteger i = 0; i < n; i++) {
            [self line:used[i] v:s.per[used[i].key].longLongValue all:allT x:sx y:yy w:sw];
            yy += rowH;
        }
        if (cut) {
            long long rest = 0;
            for (NSUInteger i = 5; i < used.count; i++) rest += s.per[used[i].key].longLongValue;
            drawText([NSString stringWithFormat:@"%lu more keyboards", (unsigned long)(used.count - 5)],
                NSMakeRect(sx, yy, sw - 80, 20), textFont(13, NSFontWeightRegular), hexColor(DIM),
                NSTextAlignmentLeft);
            drawText(valueText(rest), NSMakeRect(R - 80, yy + 1, 80, 20), digitFont(12.5, NSFontWeightRegular),
                hexColor(DIM), NSTextAlignmentRight);
            [self track:sx y:yy + 24 w:sw t:rest / (double)allT color:hexColor(0x5A5A5A)];
            yy += rowH + 4;
            NSString *m = [NSString stringWithFormat:@"Show all %lu  ›", (unsigned long)used.count];
            NSRect r = NSMakeRect(sx, yy, textWidth(m, textFont(12, NSFontWeightRegular)) + 2, 18);
            drawText(m, r, textFont(12, NSFontWeightRegular), hexColor([self.hover isEqual:@"more"] ? FG : MID),
                NSTextAlignmentLeft);
            [self.hits addObject:@[[NSValue valueWithRect:r], @"more"]];
            yy += 28;
        }
        if (!used.count) {
            drawText(@"Nothing in this period.", NSMakeRect(sx, yy, sw, 20), textFont(13, NSFontWeightRegular),
                hexColor(DIM), NSTextAlignmentLeft);
            yy += 28;
        }
        if (s.idle.count) {
            drawText([NSString stringWithFormat:@"%lu keyboard%@ not used in this period",
                (unsigned long)s.idle.count, s.idle.count == 1 ? @"" : @"s"], NSMakeRect(sx, yy, sw, 18),
                textFont(11.5, NSFontWeightRegular), hexColor(DIM), NSTextAlignmentLeft);
            yy += 24;
        }
        self.search.hidden = YES; self.listArea = NSZeroRect; self.listMax = 0;
    } else {
        CGFloat bh = 30, lw = textWidth(@"‹ Top 5", textFont(12, NSFontWeightRegular)) + 8;
        NSRect box = NSMakeRect(sx, yy - 4, sw - lw - 10, bh);
        strokeRound(box, 8, hexColor(self.window.firstResponder == self.search.currentEditor ? 0x555555 : 0x2C2C2C),
            1);
        NSRect tf = NSMakeRect(box.origin.x + 10, box.origin.y + 6, box.size.width - 18, 18);
        if (!NSEqualRects(self.search.frame, tf)) self.search.frame = tf;
        self.search.hidden = NO;
        NSRect lr = NSMakeRect(R - lw, yy - 4, lw, bh);
        drawText(@"‹ Top 5", NSMakeRect(lr.origin.x, yy + 2, lw, 18), textFont(12, NSFontWeightRegular),
            hexColor([self.hover isEqual:@"less"] ? FG : MID), NSTextAlignmentRight);
        [self.hits addObject:@[[NSValue valueWithRect:lr], @"less"]];
        yy += bh + 8;
        NSMutableArray<Device *> *shown = [NSMutableArray array];
        for (Device *d in used)
            if (!self.q.length || [d.title rangeOfString:self.q
                    options:NSCaseInsensitiveSearch].location != NSNotFound)
                [shown addObject:d];
        CGFloat listTop = yy, need = shown.count * rowH + (shown.count ? 0 : 28);
        if (!nar) {
            CGFloat room = MAX(rowH, H - 16 - listTop);
            self.listMax = MAX(0, need - room);
            self.listScroll = MAX(0, MIN(self.listMax, self.listScroll));
            self.listArea = NSMakeRect(sx, listTop, sw + 12, room);
            [NSGraphicsContext saveGraphicsState];
            NSRectClip(NSMakeRect(sx - 2, listTop, sw + 4, room));
            yy = listTop - self.listScroll;
        } else {
            self.listArea = NSZeroRect; self.listMax = 0;
            [NSGraphicsContext saveGraphicsState];
        }
        NSUInteger firstHit = self.hits.count;
        for (Device *d in shown) {
            if (yy + rowH >= listTop - rowH && yy <= H + rowH)
                [self line:d v:s.per[d.key].longLongValue all:allT x:sx y:yy w:sw];
            yy += rowH;
        }
        if (!shown.count) {
            drawText(@"No match.", NSMakeRect(sx, yy, sw, 20), textFont(13, NSFontWeightRegular), hexColor(DIM),
                NSTextAlignmentLeft);
            yy += 28;
        }
        [NSGraphicsContext restoreGraphicsState];
        if (!nar) {
            for (NSUInteger i = self.hits.count; i-- > firstHit;) {
                NSRect r = NSIntersectionRect([self.hits[i][0] rectValue], self.listArea);
                if (NSIsEmptyRect(r)) [self.hits removeObjectAtIndex:i];
                else self.hits[i] = @[[NSValue valueWithRect:r], self.hits[i][1]];
            }
            if (self.listMax > 0) {
                CGFloat vh = self.listArea.size.height, th = MAX(24, vh * vh / (vh + self.listMax)),
                    ty = self.listArea.origin.y + (vh - th) * self.listScroll / self.listMax;
                fillRound(NSMakeRect(R + 6, ty, 3, th), 1.5, hexColor(0x464646));
            }
            yy = listTop + MIN(need, self.listArea.size.height);
        }
    }
    CGFloat pm = nar ? MAX(0, yy + self.pageScroll + 24 - H) : 0;
    if (pm != self.pageMax) {
        self.pageMax = pm;
        if (self.pageScroll > pm) { self.pageScroll = pm; self.needsDisplay = YES; }
    }
    if (nar && self.pageMax > 0) {
        CGFloat th = MAX(24, H * H / (H + self.pageMax)), ty = (H - th) * self.pageScroll / self.pageMax;
        fillRound(NSMakeRect(W - 6, ty, 3, th), 1.5, hexColor(0x464646));
    }
    if (self.hoverDay && !self.dragging) [self tip:self.hoverDay];
}

/* the numbers of one day, by keyboard */
- (void)tip:(NSDate *)day {
    int k = dayNum(day);
    NSMutableArray<NSArray *> *on = [NSMutableArray array];
    for (Device *d in shownDevices()) {
        long long v = amountOn(d, k);
        if (v > 0 && isPicked(d)) [on addObject:@[@(v), d.title]];
    }
    [on sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [b[0] compare:a[0]]; }];
    NSMutableArray<NSArray *> *lines = [NSMutableArray array];
    for (NSUInteger i = 0; i < on.count && i < 6; i++)
        [lines addObject:@[on[i][1], valueText([on[i][0] longLongValue])]];
    if (on.count > 6)
        [lines addObject:@[[NSString stringWithFormat:@"%lu more", (unsigned long)(on.count - 6)], @""]];
    if (!on.count) [lines addObject:@[@"not used", @""]];
    NSFont *f = textFont(12, NSFontWeightRegular), *fb = textFont(12, NSFontWeightSemibold);
    NSString *head = [NSString stringWithFormat:@"%@, %@", formatDate(day, @"EEE"), dateLabel(day)];
    CGFloat nw = 0, vw = 0;
    for (NSArray *l in lines) {
        nw = MAX(nw, MIN(180, textWidth(l[0], f)));
        vw = MAX(vw, textWidth(l[1], f));
    }
    CGFloat w = MAX(textWidth(head, fb), nw + 16 + vw) + 22, lh = 18, h = 14 + lh * (lines.count + 1),
        W = self.bounds.size.width, H = self.bounds.size.height;
    CGFloat x = self.mouse.x + 16, y = self.mouse.y + 16;
    if (x + w > W - 4) x = self.mouse.x - w - 8;
    if (y + h > H - 4) y = self.mouse.y - h - 8;
    NSShadow *sh = [NSShadow new];
    sh.shadowColor = [NSColor colorWithWhite:0 alpha:.5];
    sh.shadowBlurRadius = 14;
    sh.shadowOffset = NSMakeSize(0, -6);
    [NSGraphicsContext saveGraphicsState];
    [sh set];
    fillRound(NSMakeRect(x, y, w, h), 8, hexColor(0x262626));
    [NSGraphicsContext restoreGraphicsState];
    drawText(head, NSMakeRect(x + 11, y + 7, w - 22, 18), fb, hexColor(FG), NSTextAlignmentLeft);
    for (NSUInteger i = 0; i < lines.count; i++) {
        CGFloat ly = y + 7 + lh * (i + 1);
        drawText(lines[i][0], NSMakeRect(x + 11, ly, nw + 4, lh), f, hexColor(DIM), NSTextAlignmentLeft);
        drawText(lines[i][1], NSMakeRect(x + w - 11 - vw, ly, vw, lh), digitFont(12, NSFontWeightRegular),
            hexColor(FG), NSTextAlignmentRight);
    }
}
@end

@implementation UPicker
- (BOOL)isFlipped { return YES; }

- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        _hits = [NSMutableArray array];
        _q = makeField([NSString stringWithFormat:@"Search %lu keyboards", (unsigned long)shownDevices().count]);
        _q.frame = NSMakeRect(22, 17, r.size.width - 44, 18);
        _q.delegate = self;
        [self addSubview:_q];
    }
    return self;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *a in self.trackingAreas) [self removeTrackingArea:a];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways
        | NSTrackingInVisibleRect owner:self userInfo:nil]];
}

- (void)controlTextDidChange:(NSNotification *)n { self.scroll = 0; self.needsDisplay = YES; }

- (BOOL)control:(NSControl *)c textView:(NSTextView *)tv doCommandBySelector:(SEL)sel {
    if (sel == @selector(insertNewline:)) { [self.owner.pop close]; return YES; }
    return NO;
}

- (NSString *)hitAt:(NSPoint)p {
    for (NSArray *h in self.hits)
        if (NSPointInRect(p, [h[0] rectValue])) return h[1];
    return nil;
}

- (void)mouseMoved:(NSEvent *)e {
    NSString *h = [self hitAt:[self convertPoint:e.locationInWindow fromView:nil]];
    if (![h ?: @"" isEqual:self.hover ?: @""]) { self.hover = h; self.needsDisplay = YES; }
}

- (void)mouseExited:(NSEvent *)e { self.hover = nil; self.needsDisplay = YES; }

- (void)scrollWheel:(NSEvent *)e {
    CGFloat dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 24;
    self.scroll = MAX(0, MIN(self.maxScroll, self.scroll - dy));
    self.needsDisplay = YES;
}

- (void)mouseDown:(NSEvent *)e {
    NSString *h = [self hitAt:[self convertPoint:e.locationInWindow fromView:nil]];
    if (!h) return;
    if ([h isEqual:@"done"]) { [self.owner.pop close]; return; }
    if ([h isEqual:@"clear"]) [gSel removeAllObjects];
    else if ([gSel containsObject:h]) [gSel removeObject:h];
    else [gSel addObject:h];
    if (gSel.count == shownDevices().count) [gSel removeAllObjects];      // every keyboard ticked is the same as all
    self.owner.needsDisplay = YES; self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirty {
    [hexColor(0x1A1A1A) set];
    NSRectFill(self.bounds);
    [self.hits removeAllObjects];
    CGFloat W = self.bounds.size.width, H = self.bounds.size.height;
    fillRound(NSMakeRect(10, 10, W - 20, 32), 8, hexColor(BG));
    strokeRound(NSMakeRect(10, 10, W - 20, 32), 8, hexColor(0x2C2C2C), 1);
    NSString *f = [self.q.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    USums *s = sumUsage();
    NSMutableArray<Device *> *used = [NSMutableArray array], *idle = [NSMutableArray array];
    for (Device *d in s.used)
        if (!f.length || [d.title rangeOfString:f options:NSCaseInsensitiveSearch].location != NSNotFound)
            [used addObject:d];
    for (Device *d in s.idle)
        if (!f.length || [d.title rangeOfString:f options:NSCaseInsensitiveSearch].location != NSNotFound)
            [idle addObject:d];
    CGFloat foot = 44, rh = 30;
    NSRect lr = NSMakeRect(0, 52, W, H - 52 - foot);
    CGFloat need = (used.count ? 26 + used.count * rh : 0) + (idle.count ? 26 + idle.count * rh : 0)
        + (used.count + idle.count ? 0 : 26);
    self.maxScroll = MAX(0, need - lr.size.height);
    self.scroll = MIN(self.scroll, self.maxScroll);
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(lr);
    __block CGFloat y = lr.origin.y - self.scroll;
    void (^group)(NSString *, NSArray<Device *> *) = ^(NSString *title, NSArray<Device *> *ds) {
        if (!ds.count) return;
        drawCaps([NSString stringWithFormat:@"%@ · %lu", title, (unsigned long)ds.count], 18, y + 8, hexColor(DIM),
            NO);
        y += 26;
        for (Device *d in ds) {
            NSRect r = NSMakeRect(6, y, W - 12, rh);
            BOOL on = [gSel containsObject:d.key];
            if ([self.hover isEqual:d.key]) fillRound(r, 7, hexColor(0x232323));
            NSRect bx = NSMakeRect(r.origin.x + 10, y + (rh - 14) / 2, 14, 14);
            if (on) fillRound(bx, 4, hexColor(ACC));
            else strokeRound(bx, 4, hexColor(0x464646), 1.5);
            long long v = s.per[d.key].longLongValue;
            NSString *vs = v > 0 ? valueText(v) : @"";
            CGFloat vw = textWidth(vs, digitFont(11.5, NSFontWeightRegular)) + 10;
            drawText(d.title, NSMakeRect(r.origin.x + 34, y + 6, r.size.width - 44 - vw, 18),
                textFont(13, NSFontWeightRegular), hexColor(on ? FG : MID), NSTextAlignmentLeft);
            drawText(vs, NSMakeRect(NSMaxX(r) - vw - 8, y + 7, vw, 18), digitFont(11.5, NSFontWeightRegular),
                hexColor(DIM), NSTextAlignmentRight);
            NSRect vis = NSIntersectionRect(r, lr);
            if (!NSIsEmptyRect(vis)) [self.hits addObject:@[[NSValue valueWithRect:vis], d.key]];
            y += rh;
        }
    };
    group(@"USED IN THIS PERIOD", used); group(@"NOT USED", idle);
    if (used.count + idle.count == 0) drawCaps(@"NO MATCH", 18, y + 8, hexColor(DIM), NO);
    [NSGraphicsContext restoreGraphicsState];
    if (self.maxScroll > 0) {
        CGFloat vh = lr.size.height, th = MAX(20, vh * vh / (vh + self.maxScroll)),
            ty = lr.origin.y + (vh - th) * self.scroll / self.maxScroll;
        fillRound(NSMakeRect(W - 6, ty, 3, th), 1.5, hexColor(0x464646));
    }
    [hexColor(0x262626) set];
    NSRectFill(NSMakeRect(1, H - foot, W - 2, 1));
    NSFont *fb = textFont(12, NSFontWeightRegular);
    NSRect a = NSMakeRect(14, H - foot, textWidth(@"Show all keyboards", fb) + 12, foot),
        b = NSMakeRect(W - 14 - textWidth(@"Done", fb) - 12, H - foot, textWidth(@"Done", fb) + 12, foot);
    drawText(@"Show all keyboards", NSMakeRect(a.origin.x, H - foot + 13, a.size.width, 18), fb,
        hexColor([self.hover isEqual:@"clear"] ? FG : MID), NSTextAlignmentCenter);
    drawText(@"Done", NSMakeRect(b.origin.x, H - foot + 13, b.size.width, 18), fb,
        hexColor([self.hover isEqual:@"done"] ? FG : MID), NSTextAlignmentCenter);
    [self.hits addObject:@[[NSValue valueWithRect:a], @"clear"]];
    [self.hits addObject:@[[NSValue valueWithRect:b], @"done"]];
}
@end

static void usageInit(void) {
    if (!gSel) gSel = [NSMutableSet set];
    if (!gFrom) {
        NSDate *t = dayStart(NSDate.date);
        gFrom = addDays(t, -29);
        gTo = t; gAnchor = t;
        gMonth = monthStart(t);
    }
    if (!gKeysSet) {
        gKeysSet = YES;
        BOOL any = NO;
        for (Device *d in shownDevices())
            if ([d sumFrom:0] > 0) { any = YES; break; }
        gKeys = any;
    }      // nothing counted yet: start on time connected
    // forgotten keyboards
    [gSel filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *k, id b) { return findDevice(k) != nil;
        }]];
}

static NSWindow *gUsageWin;

void usageRedraw(void) {
    if (gUsageWin.visible) { usageInit(); gUsageWin.contentView.needsDisplay = YES; }
}

void usageOpen(void) {
    usageInit();
    if (!gUsageWin) {
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 880, 640)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
            | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        w.title = @"Mkeys Usage"; w.releasedWhenClosed = NO;
        w.minSize = NSMakeSize(360, 480);
        w.backgroundColor = hexColor(BG);
        w.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        w.titlebarAppearsTransparent = YES;
        UView *v = [[UView alloc] initWithFrame:NSMakeRect(0, 0, 880, 640)];
        v.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        w.contentView = v;
        [w center];
        gUsageWin = w;
    }
    gUsageWin.contentView.needsDisplay = YES;
    [NSApp activateIgnoringOtherApps:YES];
    [gUsageWin makeKeyAndOrderFront:nil];
    [gUsageWin makeFirstResponder:gUsageWin.contentView];
}

#ifdef TESTKEYS
static void shot(NSView *v, NSString *file) {
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:NO];
}

void usageShots(NSString *dir) {
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    [gDevices removeAllObjects];
    srandom(3);
    NSDate *now = dayStart(NSDate.date);
    NSArray *three = @[@[@"4D48:0065", @"책상 F87", @9000, @2500], @[@"4B50:1337", @"Orca60", @3000, @200],
        @[@"FEED:6060", @"출장용", @3000, @200]];
    for (NSArray *t in three) {
        Device *d = [Device new];
        d.key = t[0];
        d.name = t[1];
        for (int k = 0; k < 40; k++) {
            int key = dayNum(addDays(now, -k));
            d.days[@(key)] = @(random() % [t[2] intValue] + [t[3] intValue]);
            d.secs[@(key)] = @(random() % 20000 + 600);
        }
        gDevices[d.key] = d;
    }
    NSArray *more = @[@"Bauer Lite", @"Mode Sonnet", @"Zoom75", @"QK65", @"Keychron Q1", @"Jris65", @"Matrix 8XV",
        @"Satisfaction75", @"Bakeneko60", @"Frog TKL", @"Iron165", @"TGR Jane v2", @"Kyuu", @"Mr. Suit", @"Polaris",
        @"Think6.5", @"Klippe", @"Lin", @"Brutal60", @"Rama U-80", @"NK65", @"Tofu84", @"Discipline", @"Nyx",
        @"Mercury", @"Exclusive E7", @"Paragon", @"Corne", @"Planck", @"Kara", @"Lotus"];
    for (NSUInteger i = 0; i < more.count; i++) {
        Device *d = [Device new];
        d.key = [NSString stringWithFormat:@"AA%02lu:0001", (unsigned long)i];
        d.name = more[i];
        long at = random() % 120, sp = 5 + random() % 40;
        for (long k = at; k < at + sp; k++)
            if (random() % 4 == 0) {
                int key = dayNum(addDays(now, -k));
                d.days[@(key)] = @(random() % 4000 + 100);
                d.secs[@(key)] = @(random() % 9000 + 300);
            }
        gDevices[d.key] = d;
    }
    gKeysSet = NO; gFrom = nil;
    usageInit();
    NSArray *sizes = @[@[@880, @640, @"usage-880"], @[@420, @720, @"usage-420"]];
    for (NSArray *z in sizes) {
        UView *v = [[UView alloc] initWithFrame:NSMakeRect(0, 0, [z[0] doubleValue], [z[1] doubleValue])];
        NSWindow *w = [[NSWindow alloc] initWithContentRect:v.frame styleMask:NSWindowStyleMaskBorderless
            backing:NSBackingStoreBuffered defer:NO];
        w.contentView = v;
        shot(v, [dir stringByAppendingPathComponent:[z[2] stringByAppendingString:@".png"]]);
    }
    UView *v = [[UView alloc] initWithFrame:NSMakeRect(0, 0, 880, 640)];
    NSWindow *w = [[NSWindow alloc] initWithContentRect:v.frame styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    w.contentView = v;
    shot(v, [dir stringByAppendingPathComponent:@"usage-x.png"]);
    v.all = YES; v.search.hidden = NO;
    shot(v, [dir stringByAppendingPathComponent:@"usage-all.png"]);
    v.all = NO;
    gKeys = NO;
    applyPreset(@"ty");
    int n = 0;
    for (Device *d in gDevices.allValues)
        if (n++ % 3 == 0 && n < 8) [gSel addObject:d.key];
    v.hoverDay = addDays(now, -2);
    v.mouse = NSMakePoint(200, 330);
    shot(v, [dir stringByAppendingPathComponent:@"usage-time.png"]);
    UPicker *p = [[UPicker alloc] initWithFrame:NSMakeRect(0, 0, 300, 440)];
    p.owner = v;
    NSWindow *pw = [[NSWindow alloc] initWithContentRect:p.frame styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    pw.contentView = p;
    pw.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    shot(p, [dir stringByAppendingPathComponent:@"usage-picker.png"]);
    [@"done\n" writeToFile:[dir stringByAppendingPathComponent:@"result.txt"] atomically:YES
        encoding:NSUTF8StringEncoding error:nil];
}
#endif
