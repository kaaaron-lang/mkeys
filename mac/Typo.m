// 한/영 typo repair: watches the last word, converts it by shortcut or at Space.
#import "Typo.h"
#import "Hangul.h"
#import "InputSource.h"
#import "Log.h"
#import "Store.h"
#import "Tests.h"
#import "Words.h"
#import <Carbon/Carbon.h>
#import <ctype.h>

static const int64_t MAGIC = 0x4D484B59;      // tag on events we post ourselves

CFMachPortRef gTap;
static CFRunLoopSourceRef gTapSrc;

/* caps: typed with Caps Lock on (capitals in Latin, no effect in Korean, macOS 26).
   keys: as pressed; the Latin text is the same letters with case swapped. */
static struct { char keys[48]; int len; BOOL trail, bad, caps; int rep; pid_t pid; } gW;

void wordReset(void) {
    gW.len = 0; gW.keys[0] = 0; gW.trail = NO; gW.bad = NO; gW.caps = NO; gW.rep = -1; gW.pid = 0;
}

static NSString *swapCase(NSString *t) {
    NSMutableString *o = [NSMutableString string];
    for (NSUInteger i = 0; i < t.length; i++) {
        unichar c = [t characterAtIndex:i];
        [o appendFormat:@"%C", (unichar)(isupper(c) ? tolower(c) : toupper(c))];
    }
    return o;
}

static char letterFor(int kc) {
    // US/Korean key legend
    static const struct { int kc; char c; } T[] = {
        {0, 'a'}, {1, 's'}, {2, 'd'}, {3, 'f'}, {4, 'h'}, {5, 'g'}, {6, 'z'}, {7, 'x'}, {8, 'c'},
        {9, 'v'}, {11, 'b'}, {12, 'q'}, {13, 'w'}, {14, 'e'}, {15, 'r'}, {16, 'y'}, {17, 't'}, {31, 'o'},
        {32, 'u'}, {34, 'i'}, {35, 'p'}, {37, 'l'}, {38, 'j'}, {40, 'k'}, {45, 'n'}, {46, 'm'}
    };
    for (size_t i = 0; i < sizeof T / sizeof T[0]; i++)
        if (T[i].kc == kc) return T[i].c;
    return 0;
}

static void post(CGEventRef e) {
    CGEventSetIntegerValueField(e, kCGEventSourceUserData, MAGIC);
    CGEventSetFlags(e, 0);
    CGEventPost(kCGSessionEventTap, e);
    CFRelease(e);
}

static void tapKey(CGKeyCode kc) {
    CGEventRef d = CGEventCreateKeyboardEvent(NULL, kc, true), u = CGEventCreateKeyboardEvent(NULL, kc, false);
    if (d) post(d);
    if (u) post(u);
}

static BOOL gHold;
static NSMutableArray *gHeld;
static int gHoldSeq;

static void holdEnd(void) {
    gHold = NO;
    gHoldSeq++;
    NSArray *q = gHeld.copy;
    [gHeld removeAllObjects];
    for (id e in q) CGEventPost(kCGSessionEventTap, (__bridge CGEventRef)e);
}

static void holdStart(void) {
    if (!gHeld) gHeld = [NSMutableArray array];
    gHold = YES;
    int seq = ++gHoldSeq;
    // safety release
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (gHold && seq == gHoldSeq) {
            logLine(@"typo repair: held keys let go by the safety timer");
            holdEnd();
        }
    });
}

static void sendText(NSString *t) {
    for (NSUInteger i = 0; i < t.length; i += 16) {
        NSString *part = [t substringWithRange:NSMakeRange(i, MIN((NSUInteger)16, t.length - i))];
        unichar buf[16];
        [part getCharacters:buf range:NSMakeRange(0, part.length)];
        CGEventRef d = CGEventCreateKeyboardEvent(NULL, 0, true), u = CGEventCreateKeyboardEvent(NULL, 0, false);
        if (d) { CGEventKeyboardSetUnicodeString(d, part.length, buf); post(d); }
        if (u) { CGEventKeyboardSetUnicodeString(u, part.length, buf); post(u); }
    }
}

/* Replace the word with its other-layout form and switch the input source. Running it twice restores the original.
   Text is posted as finished characters, bypassing the input method. Keys typed meanwhile are held and replayed. */
static void flip(void) {
    if (gW.len == 0 || gW.rep < 0) { holdEnd(); return; }
    NSString *keys = [NSString stringWithUTF8String:gW.keys];
    ComposeInfo ci;
    NSString *ko = compose(keys, &ci);
    if (ci.unsure) { holdEnd(); return; }
    int rep = gW.rep;
    BOOL trail = gW.trail;
    NSUInteger back = (rep == 1 ? ko.length : keys.length) + (trail ? 1 : 0);
    NSString *latin = gW.caps ? swapCase(keys) : keys;      // Latin text on screen
    NSString *text = [(rep == 1 ? latin : ko) stringByAppendingString:trail ? @" " : @""];
    gW.rep = 1 - rep;
    holdStart();
    if (rep == 0 && gW.caps) capsOff();      // Caps Lock would affect the next word
    void (^put)(void) = ^{
        for (NSUInteger i = 0; i < back; i++) tapKey(51);
        sendText(text);
    };
    if (rep == 1)
        switchTo(0, ^{
            put();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), dispatch_get_main_queue(),
                ^{ holdEnd(); });
        });      // switch first: commits the pending syllable
    else {
        put();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), dispatch_get_main_queue(),
            ^{ switchTo(1, ^{ holdEnd(); }); });
    }      // text must land before focus moves
}

/* Convert/undo shortcut. mods: 1 ctrl, 2 opt, 4 shift, 8 cmd */
int gHotMods = 4, gHotKey = 51;
BOOL gCapturing;

static int modsOf(CGEventFlags fl) {
    return ((fl & kCGEventFlagMaskControl) ? 1 : 0) | ((fl & kCGEventFlagMaskAlternate) ? 2 : 0)
        | ((fl & kCGEventFlagMaskShift) ? 4 : 0) | ((fl & kCGEventFlagMaskCommand) ? 8 : 0);
}

NSString *hotBad(int mods, int kc) {
    if (kc < 0 || kc > 126 || kc == 53) return @"That key cannot be used.";
    if (!mods) return @"Hold ⌃, ⌥, ⇧ or ⌘.";
    BOOL typing = (kc <= 50 && kc != 36 && kc != 48) || (kc >= 65 && kc <= 92);
    if ((mods & ~6) == 0 && typing && !(mods == 4 && kc == 49))
        return @"With ⇧ or ⌥ alone that is ordinary typing. Add ⌃ or ⌘.";      // shift+space allowed
    return nil;
}

NSString *hotName(int mods, int kc) {
    static NSDictionary<NSNumber *, NSString *> *N;
    if (!N)
        N = @{ @51: @"Backspace", @117: @"Forward Delete", @36: @"Return", @48: @"Tab", @49: @"Space", @76: @"Enter",
            @122: @"F1", @120: @"F2", @99: @"F3", @118: @"F4", @96: @"F5", @97: @"F6", @98: @"F7", @100: @"F8",
            @101: @"F9", @109: @"F10", @103: @"F11", @111: @"F12", @123: @"←", @124: @"→", @125: @"↓", @126: @"↑",
            @115: @"Home", @119: @"End", @116: @"Page Up", @121: @"Page Down" };
    char c = letterFor(kc);
    NSString *k = N[@(kc)] ?: (c ? [NSString stringWithFormat:@"%c", toupper(c)]
        : [NSString stringWithFormat:@"Key %d", kc]);
    return [NSString stringWithFormat:@"%@%@%@%@%@", (mods & 1) ? @"⌃" : @"", (mods & 2) ? @"⌥" : @"",
        (mods & 4) ? @"⇧" : @"", (mods & 8) ? @"⌘" : @"", k];
}

/* Auto-convert at Space: off by default (it guesses). MKEYS_AUTO: test build. */
BOOL autoFix(void) {
    const char *t = TENV("MKEYS_AUTO");
    if (t) return t[0] == '1';
    return [gSettings[@"auto"] isEqualToString:@"1"];
}

void hotLoad(void) {
    NSArray<NSString *> *p = [gSettings[@"hotkey"] componentsSeparatedByString:@":"];
    if (p.count == 2 && !hotBad(p[0].intValue, p[1].intValue)) {
        gHotMods = p[0].intValue;
        gHotKey = p[1].intValue;
    }
}

/* Remote desktop and VM windows: the other machine does its own repair. */
static BOOL remoteFront(void) {
    static NSSet *ids;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ids = [NSSet setWithArray:@[@"com.microsoft.rdc.macos", @"com.microsoft.windowsapp",
            @"com.microsoft.rdc.osx.beta", @"com.microsoft.rdc.mac", @"com.apple.ScreenSharing",
            @"com.parallels.desktop.console", @"com.vmware.fusion", @"com.utmapp.UTM",
            @"org.virtualbox.app.VirtualBoxVM", @"com.realvnc.vncviewer", @"com.teamviewer.TeamViewer",
            @"com.p5sys.jump.mac.viewer", @"com.anydesk.anydeskmacos", @"com.parsec.www",
            @"com.citrix.receiver.icaviewer.mac"]];
    });
    NSString *b = NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier;
    return b && [ids containsObject:b];
}

static CGEventRef onTap(CGEventTapProxy proxy, CGEventType type, CGEventRef ev, void *ctx) {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (gTap) CGEventTapEnable(gTap, true);
        return ev;
    }
    if (type == kCGEventKeyDown || type == kCGEventKeyUp) {
        if (CGEventGetIntegerValueField(ev, kCGEventSourceUserData) == MAGIC) return ev;
        if (gHold) {
            CGEventRef c = CGEventCreateCopy(ev);
            if (c) { [gHeld addObject:(__bridge_transfer id)c]; return NULL; }
        }      // focus is on our panel: queue the key
        if (type == kCGEventKeyUp) return ev;
    } else { wordReset(); return ev; }      // mouse click: caret may have moved
    if (IsSecureEventInputEnabled()) { wordReset(); return ev; }      // secure input: ignore
    if (remoteFront()) { wordReset(); return ev; }
    CGEventFlags fl = CGEventGetFlags(ev);
    int kc = (int)CGEventGetIntegerValueField(ev, kCGKeyboardEventKeycode);
    if (gCapturing || CGEventGetIntegerValueField(ev, kCGKeyboardEventAutorepeat)) {
        wordReset();
        return ev;
    }
    if (kc == gHotKey && modsOf(fl) == gHotMods) {
        // shortcut: consumed
        if (gW.len == 0 || gW.bad || gW.pid != NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier) {
            wordReset();
            return ev;
        }
        if (gW.rep < 0) gW.rep = imeMode();
        if (gW.rep < 0) { wordReset(); return ev; }
        holdStart();
        dispatch_async(dispatch_get_main_queue(), ^{ flip(); });
        return NULL;
    }
    if (fl & (kCGEventFlagMaskCommand | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate)) {
        wordReset();
        return ev;
    }
    BOOL shift = (fl & kCGEventFlagMaskShift) != 0;
    pid_t front = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    char c = letterFor(kc);
    if (c) {
        if (gW.trail || gW.pid != front) { wordReset(); gW.pid = front; }
        BOOL caps = (fl & kCGEventFlagMaskAlphaShift) != 0;
        if (gW.len >= 40 || (gW.len > 0 && caps != gW.caps)) gW.bad = YES;
        else {
            gW.caps = caps;
            gW.keys[gW.len++] = shift ? (char)toupper(c) : c;
            gW.keys[gW.len] = 0;
        }
        return ev;
    }
    if (gW.len == 0 || gW.pid != front) { wordReset(); return ev; }
    if (kc == 49 && !shift && !gW.trail) {
        gW.trail = YES;
        if (gW.bad || !autoFix()) return ev;      // auto mode off: shortcut only
        gW.rep = imeMode();
        if (gW.rep < 0) { gW.bad = YES; return ev; }
        NSString *k = [NSString stringWithUTF8String:gW.keys];
        if (gW.rep == 0 ? toKorean(k) : toEnglish(k)) {      // let Space through first, it commits the syllable
            holdStart();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(),
                ^{ flip(); });
        }
        return ev;
    }
    wordReset();
    return ev;
}

void typoStop(void) {
    if (gTap) {
        CGEventTapEnable(gTap, false);
        if (gTapSrc) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), gTapSrc, kCFRunLoopCommonModes);
            CFRelease(gTapSrc);
            gTapSrc = NULL;
        }
        CFRelease(gTap);
        gTap = NULL;
    }
    if (gHold) holdEnd();
    typoUnload();
    wordReset();
}

/* NO if not available. gTypoWhy: 1 word lists missing, 2 no Accessibility, 3 tap refused */
int gTypoWhy;

BOOL typoStart(void) {
    if (gTap) return YES;
    gTypoWhy = 1;
    if (!typoLoad()) { logLine(@"typo repair: word lists missing from the app"); return NO; }
    gTypoWhy = 2;
    if (!AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{ (__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES })) {
        logLine(@"typo repair: macOS says Accessibility is not allowed for this copy");
        return NO;
    }
    gTypoWhy = 3;
    CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp)
        | CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventRightMouseDown)
        | CGEventMaskBit(kCGEventOtherMouseDown);
    gTap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, mask, onTap, NULL);
    if (!gTap) { logLine(@"typo repair: macOS refused the event tap"); return NO; }
    gTypoWhy = 0;
    logLine(@"typo repair: on");
    gTapSrc = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, gTap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), gTapSrc, kCFRunLoopCommonModes);
    CGEventTapEnable(gTap, true);
    wordReset();
    return YES;
}
