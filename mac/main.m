// Mkeys for macOS. Menu-bar app: keyboard list, time connected, optional key-press count, 한/영 typo repair.
// Data file format is shared with the Windows version.
// Build: ./build.sh (Xcode command line tools)
#import <Cocoa/Cocoa.h>
#import <IOKit/hid/IOHIDLib.h>
/* MKEYS_SWITCH, MKEYS_TEST, MKEYS_TEST_HOT, MKEYS_BOUNCE_MS: test build only (-DTESTKEYS) */
#ifdef TESTKEYS
#define TENV(x) getenv(x)
#else
#define TENV(x) ((const char *)NULL)
#endif
#import <IOKit/hidsystem/IOHIDLib.h>
#import <Carbon/Carbon.h>
#import <ServiceManagement/ServiceManagement.h>
#import <zlib.h>
#import <ctype.h>
#import <string.h>
#import <stdint.h>
#import <dispatch/dispatch.h>
#import <execinfo.h>
#import <signal.h>
#import <fcntl.h>
#import <unistd.h>
#import <QuartzCore/QuartzCore.h>
#import "Fx.h"
#import "Update.h"
#import "Device.h"
#import "Usage.h"
#import "Account.h"
#import "Firmware.h"

void logLine(NSString *t); static void onException(NSException *e);

static NSString *const SITE = @"https://mholic.com/kb/index.html";
static const int64_t MAGIC = 0x4D484B59;       // tag on events we post ourselves

#pragma mark - Hangul (2-set), same as win/Core.cs

static NSString *const LOW  = @"ㅁㅠㅊㅇㄷㄹㅎㅗㅑㅓㅏㅣㅡㅜㅐㅔㅂㄱㄴㅅㅕㅍㅈㅌㅛㅋ";
static NSString *const CHO  = @"ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ";
static NSString *const JUNG = @"ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ";
static NSString *const JONG = @" ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ";
static NSString *const VV   = @"ㅗㅏㅘㅗㅐㅙㅗㅣㅚㅜㅓㅝㅜㅔㅞㅜㅣㅟㅡㅣㅢ";
static NSString *const CC   = @"ㄱㅅㄳㄴㅈㄵㄴㅎㄶㄹㄱㄺㄹㅁㄻㄹㅂㄼㄹㅅㄽㄹㅌㄾㄹㅍㄿㄹㅎㅀㅂㅅㅄ";

static NSInteger idx(NSString *s, unichar c) { NSRange r = [s rangeOfString:[NSString stringWithCharacters:&c length:1]]; return r.location == NSNotFound ? -1 : (NSInteger)r.location; }
static unichar pairOf(NSString *t, unichar a, unichar b) { for (NSUInteger i = 0; i + 2 < t.length; i += 3) if ([t characterAtIndex:i] == a && [t characterAtIndex:i + 1] == b) return [t characterAtIndex:i + 2]; return 0; }
static unichar jamoOf(char key) {
    switch (key) { case 'Q': return 0x3143; case 'W': return 0x3149; case 'E': return 0x3138; case 'R': return 0x3132; case 'T': return 0x3146; case 'O': return 0x3152; case 'P': return 0x3156; }
    char c = (char)tolower(key);
    return (c >= 'a' && c <= 'z') ? [LOW characterAtIndex:(NSUInteger)(c - 'a')] : 0;
}
typedef struct { int loose; BOOL unsure; } ComposeInfo;

/* What a two-set input method shows for these letter keys. */
static NSString *compose(NSString *keys, ComposeInfo *info) {
    NSMutableString *out = [NSMutableString string];
    __block unichar cho = 0, jung = 0, j1 = 0, j2 = 0; __block int loose = 0; BOOL unsure = NO;
    void (^flush)(void) = ^{
        if (cho && jung) {
            unichar jong = j2 ? pairOf(CC, j1, j2) : j1;
            NSInteger ji = jong ? idx(JONG, jong) : 0; if (ji < 0) ji = 0;
            unichar s = (unichar)(0xAC00 + (idx(CHO, cho) * 21 + idx(JUNG, jung)) * 28 + ji);
            [out appendString:[NSString stringWithCharacters:&s length:1]];
        } else if (cho) { [out appendString:[NSString stringWithCharacters:&cho length:1]]; loose++; }
        else if (jung) { [out appendString:[NSString stringWithCharacters:&jung length:1]]; loose++; }
        cho = jung = j1 = j2 = 0;
    };
    for (NSUInteger i = 0; i < keys.length; i++) {
        unichar k = [keys characterAtIndex:i]; unichar j = k < 128 ? jamoOf((char)k) : 0;
        if (!j) { flush(); [out appendString:[NSString stringWithCharacters:&k length:1]]; continue; }
        BOOL vowel = idx(JUNG, j) >= 0;
        if (!vowel) {
            if (!cho && !jung) cho = j;
            else if (!jung) { if (pairOf(CC, cho, j)) unsure = YES; flush(); cho = j; }
            else if (!cho) { flush(); cho = j; }
            else if (!j1) { if (idx(JONG, j) > 0) j1 = j; else { flush(); cho = j; } }
            else if (!j2 && pairOf(CC, j1, j)) j2 = j;
            else { flush(); cho = j; }
        } else {
            if (!cho && !jung) jung = j;
            else if (!cho) { if (pairOf(VV, jung, j)) unsure = YES; flush(); jung = j; }
            else if (!jung) jung = j;
            else if (!j1) { unichar v = pairOf(VV, jung, j); if (v) jung = v; else { flush(); jung = j; } }
            else { unichar next; if (j2) { next = j2; j2 = 0; } else { next = j1; j1 = 0; } flush(); cho = next; jung = j; }
        }
    }
    flush();
    if (info) { info->loose = loose; info->unsure = unsure; }
    return out;
}

#pragma mark - typo decision

static NSSet<NSString *> *gWords; static NSCharacterSet *gSyl;

static BOOL typoLoad(void) {
    if (gWords) return YES;
    NSString *wp = [NSBundle.mainBundle pathForResource:@"words" ofType:@"gz"], *sp = [NSBundle.mainBundle pathForResource:@"syl" ofType:@"txt"];
    if (!wp || !sp) return NO;
    gzFile f = gzopen(wp.fileSystemRepresentation, "rb"); if (!f) return NO;
    NSMutableSet *w = [NSMutableSet setWithCapacity:45000]; char line[64];
    while (gzgets(f, line, sizeof line)) { size_t n = strlen(line); while (n && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = 0; if (n) [w addObject:[NSString stringWithUTF8String:line]]; }
    gzclose(f);
    NSString *s = [NSString stringWithContentsOfFile:sp encoding:NSUTF8StringEncoding error:nil]; if (!s) return NO;
    gWords = w; gSyl = [NSCharacterSet characterSetWithCharactersInString:s];
    return YES;
}
static void typoUnload(void) { gWords = nil; gSyl = nil; }
static BOOL lettersOnly(NSString *k) {
    if (k.length < 2 || k.length > 40) return NO;
    for (NSUInteger i = 0; i < k.length; i++) { unichar c = [k characterAtIndex:i]; if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))) return NO; }
    return YES;
}
static BOOL allCommon(NSString *t) { for (NSUInteger i = 0; i < t.length; i++) if (![gSyl characterIsMember:[t characterAtIndex:i]]) return NO; return YES; }
/* typed in English, meant as Korean */
static BOOL toKorean(NSString *keys) {
    if (!gWords || !lettersOnly(keys)) return NO;
    for (NSUInteger i = 0; i < keys.length; i++) { unichar c = [keys characterAtIndex:i]; if (c >= 'A' && c <= 'Z' && !strchr("QWERTOP", (int)c)) return NO; }
    if ([gWords containsObject:keys.lowercaseString]) return NO;
    ComposeInfo ci; NSString *t = compose(keys, &ci);
    if (ci.loose > 0 || ci.unsure) return NO;
    return allCommon(t);
}
/* typed in Korean, meant as English */
static BOOL toEnglish(NSString *keys) {
    if (!gWords || !lettersOnly(keys)) return NO;
    if (![gWords containsObject:keys.lowercaseString]) return NO;
    ComposeInfo ci; NSString *t = compose(keys, &ci);
    if (ci.unsure) return NO;
    if (ci.loose > 0) return YES;
    return !allCommon(t);
}

#pragma mark - data (same file layout as Windows: D / C / S lines, tab separated)

static void storeSave(void);
@implementation Device
- (instancetype)init { if ((self = [super init])) { _key = _vid = _pid = _serial = _product = _maker = _fw = _via = _name = _first = _last = @""; _days = [NSMutableDictionary dictionary]; _secs = [NSMutableDictionary dictionary]; } return self; }
- (NSString *)title {
    if (self.name.length) return self.name; NSRange h = [self.key rangeOfString:@"#"];
    NSString *b = self.product.length ? self.product : (h.location == NSNotFound ? self.key : [self.key substringToIndex:h.location]);
    return h.location == NSNotFound ? b : [NSString stringWithFormat:@"%@  #%@", b, [self.key substringFromIndex:h.location + 1]];
}
static long long total(NSDictionary<NSNumber *, NSNumber *> *a, int day) { __block long long n = 0; [a enumerateKeysAndObjectsUsingBlock:^(NSNumber *k, NSNumber *v, BOOL *stop) { if (k.intValue >= day) n += v.longLongValue; }]; return n; }
- (long long)up { return total(self.secs, 0) + (gAll ? total(self.osecs, 0) : 0); }
- (long long)keysOn:(int)day { return self.days[@(day)].longLongValue + (gAll ? self.odays[@(day)].longLongValue : 0); }
- (long long)secsOn:(int)day { return self.secs[@(day)].longLongValue + (gAll ? self.osecs[@(day)].longLongValue : 0); }
- (long long)sumFrom:(int)day { return total(self.days, day) + (gAll ? total(self.odays, day) : 0); }
@end

NSMutableDictionary<NSString *, Device *> *gDevices; static NSMutableDictionary<NSString *, Device *> *gPending;
static NSMutableDictionary<NSString *, NSString *> *gSettings;
static BOOL gDirty;
NSArray<Device *> *shownDevices(void) { accountLink(); return gAll && gFar.count ? [gDevices.allValues arrayByAddingObjectsFromArray:gFar.allValues] : gDevices.allValues; }
Device *findDevice(NSString *key) { return gDevices[key] ?: (gAll ? gFar[key] : nil); }
NSString *settingGet(NSString *k) { return gSettings[k] ?: @""; }
void settingPut(NSString *k, NSString *v) { gSettings[k] = v; gDirty = YES; storeSave(); }

static NSString *clean(NSString *s) {
    if (!s) return @"";
    NSMutableString *b = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) { unichar c = [s characterAtIndex:i]; if (c < ' ') c = ' '; [b appendString:[NSString stringWithCharacters:&c length:1]]; }
    NSString *t = [b stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    return t.length > 80 ? [t substringToIndex:80] : t;
}
static NSString *dataPath(void) {
    NSString *dir = [[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Mkeys"] copy];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *now = [dir stringByAppendingPathComponent:@"data.tsv"];
    static BOOL moved; if (!moved) { moved = YES;      // pre-1.6 name was "Mholic Keys": migrate its data
        NSString *was = [[[dir stringByDeletingLastPathComponent] stringByAppendingPathComponent:[@"Mholic" stringByAppendingString:@"Keys"]] stringByAppendingPathComponent:@"data.tsv"];
        if (![NSFileManager.defaultManager fileExistsAtPath:now] && [NSFileManager.defaultManager fileExistsAtPath:was]) [NSFileManager.defaultManager copyItemAtPath:was toPath:now error:nil]; }
    return now;
}
static NSString *span(long long s) {
    if (s < 60) return s > 0 ? @"<1m" : @"0m";
    long long m = s / 60, h = m / 60, d = h / 24;
    return d > 0 ? [NSString stringWithFormat:@"%lldd %lldh", d, h % 24] : h > 0 ? [NSString stringWithFormat:@"%lldh %lldm", h, m % 60] : [NSString stringWithFormat:@"%lldm", m];
}
static void storeLoad(void) {
    gDevices = [NSMutableDictionary dictionary]; gPending = [NSMutableDictionary dictionary]; gSettings = [NSMutableDictionary dictionary];
    NSString *all = [NSString stringWithContentsOfFile:dataPath() encoding:NSUTF8StringEncoding error:nil]; if (!all) return;
    for (NSString *line in [all componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *f = [line componentsSeparatedByString:@"\t"];
        if ([f[0] isEqualToString:@"D"] && f.count >= 12) {
            Device *d = [Device new]; d.key = f[1]; d.vid = f[2]; d.pid = f[3]; d.serial = f[4]; d.product = f[5]; d.maker = f[6]; d.fw = f[7]; d.via = f[8]; d.name = f[9]; d.first = f[10]; d.last = f[11];
            gDevices[d.key] = d;
        } else if ([f[0] isEqualToString:@"C"] && f.count >= 4) {
            Device *d = gDevices[f[1]]; int day = f[2].intValue, n = f[3].intValue; if (d && day > 0 && n > 0) d.days[@(day)] = @(n);
        } else if ([f[0] isEqualToString:@"T"] && f.count >= 4) {
            Device *d = gDevices[f[1]]; int day = f[2].intValue, n = f[3].intValue; if (d && day > 0 && n > 0) d.secs[@(day)] = @(n);
        } else if ([f[0] isEqualToString:@"S"] && f.count >= 3) gSettings[f[1]] = f[2];
    }
}
static BOOL gNoSave;
static void storeSave(void) {
    if (!gDirty || gNoSave) return;
    NSMutableString *b = [NSMutableString string];
    [gSettings enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *stop) { [b appendFormat:@"S\t%@\t%@\n", k, clean(v)]; }];
    for (Device *d in gDevices.allValues) {
        [b appendFormat:@"D\t%@\t%@\t%@\t%@\t%@\t%@\t%@\t%@\t%@\t%@\t%@\n", d.key, d.vid, d.pid, clean(d.serial), clean(d.product), clean(d.maker), clean(d.fw), clean(d.via), clean(d.name), d.first, d.last];
        for (NSNumber *day in [d.days.allKeys sortedArrayUsingSelector:@selector(compare:)]) [b appendFormat:@"C\t%@\t%@\t%@\n", d.key, day, d.days[day]];
        for (NSNumber *day in [d.secs.allKeys sortedArrayUsingSelector:@selector(compare:)]) [b appendFormat:@"T\t%@\t%@\t%@\n", d.key, day, d.secs[day]];
    }
    if ([b writeToFile:dataPath() atomically:YES encoding:NSUTF8StringEncoding error:nil]) gDirty = NO;   // atomic write
}
static int dayNum(NSDate *t) { static NSCalendar *g; if (!g) g = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian]; NSDateComponents *c = [g components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:t]; return (int)(c.year * 10000 + c.month * 100 + c.day); }
static NSString *stamp(void) { NSDateFormatter *f = [NSDateFormatter new]; f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; f.dateFormat = @"yyyy-MM-dd HH:mm"; return [f stringFromDate:NSDate.date]; }

#pragma mark - keyboards (IOKit HID)

static IOHIDManagerRef gHid; static BOOL gHidOpen;
static BOOL gCount;      // off: keyboards are not opened for input, no Input Monitoring prompt
static NSMutableDictionary<NSValue *, NSString *> *gByDev;            // device -> key ("" = not counted)
static NSMutableDictionary<NSValue *, NSMutableData *> *gViaBuf;      // VIA channel -> reply buffer
static NSMutableDictionary<NSValue *, NSNumber *> *gViaProto;

static NSString *propStr(IOHIDDeviceRef dev, CFStringRef k) { CFTypeRef v = IOHIDDeviceGetProperty(dev, k); return (v && CFGetTypeID(v) == CFStringGetTypeID()) ? clean((__bridge NSString *)v) : @""; }
static int propInt(IOHIDDeviceRef dev, CFStringRef k) { CFTypeRef v = IOHIDDeviceGetProperty(dev, k); int n = 0; if (v && CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &n); return n; }
static void keep(Device *d) { if (!gDevices[d.key]) { gDevices[d.key] = d; gDirty = YES; } [gPending removeObjectForKey:d.key]; }

static void viaSendN(IOHIDDeviceRef dev, const uint8_t *p, int n) { uint8_t o[32] = {0}; memcpy(o, p, MIN(n, 32)); IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0, o, sizeof o); }
static void viaSend(IOHIDDeviceRef dev, uint8_t cmd) { viaSendN(dev, &cmd, 1); }

/* One board model in several housings.
   macOS sees the same thing for every board of one model, so the user chooses per model how they are told apart:
   "manual" - several records, the user says which one is plugged in now;  "tag" - an ID ("MHK:" + six characters) written once into the keyboard's LAST macro slot. */
static NSMutableDictionary<NSNumber *, NSString *> *gTags;            // USB location -> ID on the keyboard ("" = none)
static NSMutableDictionary<NSValue *, NSNumber *> *gViaStage;         // VIA channel -> 0 protocol asked, 1 Vial asked, 2 idle
static NSMutableDictionary<NSValue *, NSDate *> *gViaAt; static NSMutableDictionary<NSValue *, NSNumber *> *gViaTry; static NSMutableDictionary<NSValue *, NSString *> *gViaText;   // last request time, retries, protocol string
@interface TagJob : NSObject
@property int phase, count, size, off, start; @property NSMutableData *buf; @property NSString *write; @property (copy) void (^done)(NSString *tag, NSString *err);
@end
@implementation TagJob
@end
static NSMutableDictionary<NSValue *, TagJob *> *gTagJob;
static NSString *baseOf(NSString *key) { NSRange h = [key rangeOfString:@"#"]; return h.location == NSNotFound ? key : [key substringToIndex:h.location]; }
static NSString *unitKey(NSString *base, int loc) {
    NSString *mode = gSettings[[@"split:" stringByAppendingString:base]];
    if ([mode isEqualToString:@"manual"]) { NSString *c = gSettings[[@"cur:" stringByAppendingString:base]]; return (c.length && gDevices[c]) ? c : base; }
    if ([mode isEqualToString:@"tag"]) { NSString *t = gTags[@(loc)]; if (!t) return nil;      // ID not read yet: count nothing
        return t.length ? [NSString stringWithFormat:@"%@#%@", base, t] : base; }
    return base;
}
static NSString *tagAt(const uint8_t *b, int len, int at) {
    if (at + 11 > len || memcmp(b + at, "MHK:", 4) != 0 || b[at + 10] != 0) return @"";
    for (int i = 4; i < 10; i++) { uint8_t c = b[at + i]; if (!((c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'))) return @""; }
    return [[NSString alloc] initWithBytes:b + at + 4 length:6 encoding:NSASCIIStringEncoding];
}
static NSString *newTag(void) { static const char A[] = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; char t[7] = {0}; for (int i = 0; i < 6; i++) t[i] = A[arc4random_uniform(32)]; return [NSString stringWithUTF8String:t]; }
static void reassign(void); static NSString *baseKeyFor(IOHIDDeviceRef dev);
static void tagFinish(IOHIDDeviceRef dev, NSString *tag, NSString *err) {
    NSValue *k = [NSValue valueWithPointer:dev]; TagJob *j = gTagJob[k]; [gTagJob removeObjectForKey:k]; if (!j) return;
    if (tag.length && !j.write) { NSString *sk = [@"split:" stringByAppendingString:baseKeyFor(dev)]; if (![gSettings[sk] length]) { gSettings[sk] = @"tag"; gDirty = YES; } }
    if (tag) { gTags[@(propInt(dev, CFSTR(kIOHIDLocationIDKey)))] = tag; logLine([NSString stringWithFormat:@"keyboard ID: %@", tag.length ? tag : @"none"]); } else logLine([NSString stringWithFormat:@"keyboard ID failed: %@", err ?: @"?"]);
    if (j.done) j.done(tag, err);
    reassign();
}
static void tagRead(IOHIDDeviceRef dev, TagJob *j) { int n = MIN(28, j.size - j.off); uint8_t c[4] = { 0x0E, (uint8_t)(j.off >> 8), (uint8_t)j.off, (uint8_t)n }; viaSendN(dev, c, 4); }
/* Read, and optionally write, the ID. One request at a time, each reply triggers the next. */
static void tagStart(IOHIDDeviceRef dev, NSString *write, void (^done)(NSString *, NSString *)) {
    NSValue *k = [NSValue valueWithPointer:dev]; if (gTagJob[k] || gViaStage[k].intValue != 2) { if (done) done(nil, @"The keyboard is busy. Try again."); return; }
    TagJob *j = [TagJob new]; j.write = write; j.done = done; gTagJob[k] = j; gViaAt[k] = NSDate.date; viaSend(dev, 0x0C);
}
static void tagStep(IOHIDDeviceRef dev, TagJob *j, const uint8_t *r, CFIndex len) {
    gViaAt[[NSValue valueWithPointer:dev]] = NSDate.date;
    if (j.phase == 0) { if (r[0] != 0x0C) return; j.count = r[1]; j.phase = 1; viaSend(dev, 0x0D); return; }
    if (j.phase == 1) {
        if (r[0] != 0x0D) return; j.size = (r[1] << 8) | r[2];
        if (j.count < 1 || j.size < 16 || j.size > 8192) { tagFinish(dev, j.write ? nil : @"", @"This keyboard has no macro memory."); return; }
        j.buf = [NSMutableData dataWithLength:j.size]; j.off = 0; j.phase = 2; tagRead(dev, j); return;
    }
    if (j.phase == 2) {
        if (r[0] != 0x0E || r[1] != (uint8_t)(j.off >> 8) || r[2] != (uint8_t)j.off) return;
        int n = MIN(28, j.size - j.off); memcpy((uint8_t *)j.buf.mutableBytes + j.off, r + 4, MIN(n, (int)len - 4)); j.off += n;
        if (j.off < j.size) { tagRead(dev, j); return; }
        const uint8_t *b = j.buf.bytes; int start = 0, seen = 0; for (int i = 0; i < j.size && seen < j.count - 1; i++) if (b[i] == 0) { seen++; start = i + 1; }
        if (seen < j.count - 1 || start + 11 > j.size) { tagFinish(dev, j.write ? nil : @"", @"The macro memory is full."); return; }
        NSString *have = tagAt(b, j.size, start);
        if (have.length || !j.write) { tagFinish(dev, have, nil); return; }
        if (b[start] != 0) { tagFinish(dev, nil, @"The last macro slot is in use. Clear it in the keyboard tool first."); return; }
        uint8_t w[15] = { 0x0F, (uint8_t)(start >> 8), (uint8_t)start, 11 }; memcpy(w + 4, "MHK:", 4); memcpy(w + 8, j.write.UTF8String, 6); w[14] = 0;
        j.start = start; j.phase = 3; viaSendN(dev, w, 15); return;
    }
    if (j.phase == 3) { if (r[0] != 0x0F) return; j.phase = 4; uint8_t c[4] = { 0x0E, (uint8_t)(j.start >> 8), (uint8_t)j.start, 11 }; viaSendN(dev, c, 4); return; }
    if (j.phase == 4) {
        if (r[0] != 0x0E) return;
        if (len >= 15 && [tagAt(r + 4, 11, 0) isEqualToString:j.write]) tagFinish(dev, j.write, nil);
        else tagFinish(dev, nil, @"The keyboard did not keep it. A Vial keyboard must be unlocked first (keyboard tool → menu → locked).");
    }
}
/* VIA replies: protocol version, Vial check, then the ID if needed. */
static void onViaReport(void *ctx, IOReturn res, void *sender, IOHIDReportType type, uint32_t rid, uint8_t *r, CFIndex len) {
    IOHIDDeviceRef dev = (IOHIDDeviceRef)sender; if (!dev || len < 16) return;
    NSValue *k = [NSValue valueWithPointer:dev]; NSString *key = gByDev[k]; if (!key) return;
    Device *d = key.length ? (gDevices[key] ?: gPending[key]) : nil;      // nil while the ID is being read
    int stage = gViaStage[k].intValue;
    if (stage == 0) {
        if (r[0] != 0x01) return;                                   // not ours
        gViaProto[k] = @((r[1] << 8) | r[2]); gViaText[k] = [NSString stringWithFormat:@"VIA %d", (r[1] << 8) | r[2]]; if (d && ![d.via hasPrefix:@"Vial"]) { d.via = gViaText[k]; gDirty = YES; }
        gViaStage[k] = @1; viaSend(dev, 0xFE);
    } else if (stage == 1) {
        if (r[0] != 0xFF && r[0] != 0xFE && r[0] != 0x01) { BOOL uid = NO; for (int i = 4; i < 12; i++) if (r[i]) uid = YES;
            if (uid) { gViaText[k] = [NSString stringWithFormat:@"Vial %d (VIA %d)", r[0], gViaProto[k].intValue]; if (d) { d.via = gViaText[k]; gDirty = YES; } } }
        gViaStage[k] = @2;
        tagStart(dev, nil, nil);      // always read: an ID written elsewhere is recognised
    } else { TagJob *j = gTagJob[k]; if (j) tagStep(dev, j, r, len); }
}
static NSString *baseKeyFor(IOHIDDeviceRef dev) {
    int vid = propInt(dev, CFSTR(kIOHIDVendorIDKey)), pid = propInt(dev, CFSTR(kIOHIDProductIDKey));
    CFTypeRef bi = IOHIDDeviceGetProperty(dev, CFSTR(kIOHIDBuiltInKey));
    BOOL builtin = bi && CFGetTypeID(bi) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)bi);
    NSString *serial = propStr(dev, CFSTR(kIOHIDSerialNumberKey));
    if (builtin || (!vid && !pid)) return @"builtin";
    serial = [[serial stringByReplacingOccurrencesOfString:@":" withString:@"_"] stringByReplacingOccurrencesOfString:@"#" withString:@"_"];
    return [NSString stringWithFormat:@"%04X:%04X%@", vid, pid, serial.length ? [@":" stringByAppendingString:serial] : @""];
}
/* Record for key, created if missing. */
static Device *ensure(NSString *key, IOHIDDeviceRef dev) {
    int vid = propInt(dev, CFSTR(kIOHIDVendorIDKey)), pid = propInt(dev, CFSTR(kIOHIDProductIDKey));
    Device *d = gDevices[key] ?: gPending[key];
    if (!d) {
        d = [Device new]; d.key = key; d.first = stamp();
        if ([key isEqualToString:@"builtin"]) d.product = @"Built-in keyboard"; else { d.vid = [NSString stringWithFormat:@"%04X", vid]; d.pid = [NSString stringWithFormat:@"%04X", pid]; }
        gPending[key] = d;                                          // saved once it types or answers on VIA
    }
    if (![key isEqualToString:@"builtin"]) {
        NSString *p = propStr(dev, CFSTR(kIOHIDProductKey)), *m = propStr(dev, CFSTR(kIOHIDManufacturerKey)); int v = propInt(dev, CFSTR(kIOHIDVersionNumberKey));
        if (p.length) d.product = p; if (m.length) d.maker = m; d.serial = propStr(dev, CFSTR(kIOHIDSerialNumberKey)); if (v) d.fw = [NSString stringWithFormat:@"%X.%02X", v >> 8, v & 0xFF];
    }
    return d;
}
static void refreshOnline(void) {
    for (Device *d in gDevices.allValues) { d.online = NO; d.viaOnline = NO; } for (Device *d in gPending.allValues) { d.online = NO; d.viaOnline = NO; }
    for (NSValue *o in gByDev) { Device *d = gDevices[gByDev[o]] ?: gPending[gByDev[o]]; if (!d) continue; if (gViaBuf[o]) d.viaOnline = YES; else d.online = YES; }
}
/* Re-map plugged-in devices to records (housing switched, ID read). */
static void reassign(void) {
    for (NSValue *o in gByDev.allKeys) {
        IOHIDDeviceRef dev = (IOHIDDeviceRef)o.pointerValue; NSString *key = unitKey(baseKeyFor(dev), propInt(dev, CFSTR(kIOHIDLocationIDKey)));
        if (!key) { gByDev[o] = @""; continue; }
        Device *d = ensure(key, dev); gByDev[o] = key; if (gViaBuf[o]) { keep(d); if (gViaText[o].length && ![d.via isEqualToString:gViaText[o]]) { d.via = gViaText[o]; gDirty = YES; } }
    }
    refreshOnline();
    for (Device *d in gDevices.allValues)                           // drop empty placeholder records
        if ([gSettings[[@"split:" stringByAppendingString:d.key]] isEqualToString:@"tag"] && !d.online && !d.viaOnline && !d.name.length && !d.days.count && !d.secs.count) { [gDevices removeObjectForKey:d.key]; gDirty = YES; }
}
/* Retry unanswered requests every few seconds; give up on the ID after four tries. */
static void viaWatch(void) {
    BOOL changed = NO;
    for (NSValue *k in gViaBuf.allKeys) {
        IOHIDDeviceRef dev = (IOHIDDeviceRef)k.pointerValue; TagJob *j = gTagJob[k]; int stage = gViaStage[k].intValue;
        if (stage == 2 && !j) continue;
        if (-[gViaAt[k] timeIntervalSinceNow] < 2.5) continue;
        int tries = gViaTry[k].intValue + 1; gViaTry[k] = @(tries); gViaAt[k] = NSDate.date;
        if (j.write) { tagFinish(dev, nil, @"The keyboard stopped answering."); continue; }      // writes are not retried
        if (tries <= 4) { [gTagJob removeObjectForKey:k]; if (stage < 2) { gViaStage[k] = @0; viaSend(dev, 0x01); } else tagStart(dev, nil, nil); continue; }
        [gTagJob removeObjectForKey:k]; gViaStage[k] = @2; NSNumber *loc = @(propInt(dev, CFSTR(kIOHIDLocationIDKey)));
        if (!gTags[loc] && [gSettings[[@"split:" stringByAppendingString:baseKeyFor(dev)]] isEqualToString:@"tag"]) { gTags[loc] = @""; logLine(@"keyboard ID: no answer, counted under the board"); changed = YES; }
    }
    if (changed) reassign();
}
static void onMatch(void *ctx, IOReturn res, void *sender, IOHIDDeviceRef dev) {
    int page = propInt(dev, CFSTR(kIOHIDPrimaryUsagePageKey)), usage = propInt(dev, CFSTR(kIOHIDPrimaryUsageKey));
    BOOL isVia = page == 0xFF60 && usage == 0x61;
    NSString *key = unitKey(baseKeyFor(dev), propInt(dev, CFSTR(kIOHIDLocationIDKey)));
    Device *d = key ? ensure(key, dev) : nil;
    d.last = stamp(); gByDev[[NSValue valueWithPointer:dev]] = key ?: @"";
    if (isVia) {
        d.viaOnline = YES; if (d) keep(d);
        NSValue *k = [NSValue valueWithPointer:dev]; NSMutableData *buf = [NSMutableData dataWithLength:64]; gViaBuf[k] = buf; [gViaProto removeObjectForKey:k]; gViaStage[k] = @0; [gTagJob removeObjectForKey:k]; gViaAt[k] = NSDate.date; gViaTry[k] = @0;
        if (!gHidOpen) IOHIDDeviceOpen(dev, kIOHIDOptionsTypeNone);      // not counting: open the VIA interface only (no key data)
        IOHIDDeviceRegisterInputReportCallback(dev, buf.mutableBytes, 64, onViaReport, NULL);
        viaSend(dev, 0x01);
    } else d.online = YES;
}
static void onRemove(void *ctx, IOReturn res, void *sender, IOHIDDeviceRef dev) {
    NSValue *k = [NSValue valueWithPointer:dev]; NSString *key = gByDev[k];
    if (gViaBuf[k]) [gTags removeObjectForKey:@(propInt(dev, CFSTR(kIOHIDLocationIDKey)))];      // re-read the ID on reconnect
    TagJob *job = gTagJob[k]; if (job.done) job.done(nil, @"The keyboard was unplugged.");
    [gByDev removeObjectForKey:k]; [gViaBuf removeObjectForKey:k]; [gViaProto removeObjectForKey:k]; [gViaStage removeObjectForKey:k]; [gTagJob removeObjectForKey:k]; [gViaAt removeObjectForKey:k]; [gViaTry removeObjectForKey:k]; [gViaText removeObjectForKey:k];
    if (!key) return;
    refreshOnline();
}
static void onValue(void *ctx, IOReturn res, void *sender, IOHIDValueRef value) {
    if (!gCount) return;
    IOHIDElementRef el = IOHIDValueGetElement(value);
    if (IOHIDElementGetUsagePage(el) != 7) return;
    uint32_t u = IOHIDElementGetUsage(el); if (u < 4 || u > 0xE7) return;       // skip rollover codes
    if (IOHIDValueGetIntegerValue(value) == 0) return;                           // key up; HID has no auto-repeat
    IOHIDDeviceRef dev = IOHIDElementGetDevice(el); if (!dev) return;
    NSString *key = gByDev[[NSValue valueWithPointer:dev]]; if (!key.length) return;
    Device *d = gDevices[key]; if (!d) { d = gPending[key]; if (!d) return; keep(d); }
    NSNumber *day = @(dayNum(NSDate.date)); d.days[day] = @(d.days[day].intValue + 1); gDirty = YES;     // count only, never the key
}
static void hidStart(void) {
    if (gHid) return;
    gByDev = [NSMutableDictionary dictionary]; gViaBuf = [NSMutableDictionary dictionary]; gViaProto = [NSMutableDictionary dictionary];
    gTags = [NSMutableDictionary dictionary]; gViaStage = [NSMutableDictionary dictionary]; gTagJob = [NSMutableDictionary dictionary]; gViaAt = [NSMutableDictionary dictionary]; gViaTry = [NSMutableDictionary dictionary]; gViaText = [NSMutableDictionary dictionary];
    gHid = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
    NSArray *match = @[ @{ @(kIOHIDDeviceUsagePageKey): @1, @(kIOHIDDeviceUsageKey): @6 }, @{ @(kIOHIDDeviceUsagePageKey): @0xFF60, @(kIOHIDDeviceUsageKey): @0x61 } ];
    IOHIDManagerSetDeviceMatchingMultiple(gHid, (__bridge CFArrayRef)match);
    IOHIDManagerRegisterDeviceMatchingCallback(gHid, onMatch, NULL);
    IOHIDManagerRegisterDeviceRemovalCallback(gHid, onRemove, NULL);
    IOHIDManagerRegisterInputValueCallback(gHid, onValue, NULL);
    IOHIDManagerScheduleWithRunLoop(gHid, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
    [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) { viaWatch(); }];
    if (gCount) gHidOpen = IOHIDManagerOpen(gHid, kIOHIDOptionsTypeNone) == kIOReturnSuccess;   // fails without Input Monitoring
}

#pragma mark - 한/영 typo repair

static CFMachPortRef gTap; static CFRunLoopSourceRef gTapSrc;
/* caps: typed with Caps Lock on (capitals in Latin, no effect in Korean, macOS 26).
   keys: as pressed; the Latin text is the same letters with case swapped. */
static struct { char keys[48]; int len; BOOL trail, bad, caps; int rep; pid_t pid; } gW;
static void wordReset(void) { gW.len = 0; gW.keys[0] = 0; gW.trail = NO; gW.bad = NO; gW.caps = NO; gW.rep = -1; gW.pid = 0; }
static NSString *swapCase(NSString *t) { NSMutableString *o = [NSMutableString string]; for (NSUInteger i = 0; i < t.length; i++) { unichar c = [t characterAtIndex:i]; [o appendFormat:@"%C", (unichar)(isupper(c) ? tolower(c) : toupper(c))]; } return o; }
static void capsOff(void) {
    io_service_t sv = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass)); if (!sv) return;
    io_connect_t c = 0; if (IOServiceOpen(sv, mach_task_self(), kIOHIDParamConnectType, &c) == KERN_SUCCESS) { IOHIDSetModifierLockState(c, kIOHIDCapsLockState, false); IOServiceClose(c); }
    IOObjectRelease(sv);
}

static char letterFor(int kc) {     // US/Korean key legend
    static const struct { int kc; char c; } T[] = { {0,'a'},{1,'s'},{2,'d'},{3,'f'},{4,'h'},{5,'g'},{6,'z'},{7,'x'},{8,'c'},{9,'v'},{11,'b'},{12,'q'},{13,'w'},{14,'e'},{15,'r'},{16,'y'},{17,'t'},{31,'o'},{32,'u'},{34,'i'},{35,'p'},{37,'l'},{38,'j'},{40,'k'},{45,'n'},{46,'m'} };
    for (size_t i = 0; i < sizeof T / sizeof T[0]; i++) if (T[i].kc == kc) return T[i].c;
    return 0;
}
static NSString *sourceID(TISInputSourceRef s) { return s ? [(__bridge NSString *)TISGetInputSourceProperty(s, kTISPropertyInputSourceID) copy] : nil; }   // copy: source may be released
static BOOL isKorean2(NSString *sid) { return [sid containsString:@"Korean.2Set"] || [sid hasSuffix:@"Gureum.han2"]; }
/* 1 Korean (2-set), 0 Latin, -1 other */
static int imeMode(void) {
    TISInputSourceRef cur = TISCopyCurrentKeyboardInputSource(); NSString *sid = sourceID(cur); if (cur) CFRelease(cur);
    if (!sid) return -1;
    if (isKorean2(sid)) return 1;
    if ([sid hasPrefix:@"com.apple.keylayout."] || [sid hasSuffix:@"Gureum.qwerty"] || [sid hasSuffix:@"Gureum.system"]) return 0;
    return -1;
}
static void post(CGEventRef e) { CGEventSetIntegerValueField(e, kCGEventSourceUserData, MAGIC); CGEventSetFlags(e, 0); CGEventPost(kCGSessionEventTap, e); CFRelease(e); }
static void tapKey(CGKeyCode kc) { CGEventRef d = CGEventCreateKeyboardEvent(NULL, kc, true), u = CGEventCreateKeyboardEvent(NULL, kc, false); if (d) post(d); if (u) post(u); }
/* Input source switching.
   TISSelectInputSource from a background app only updates the menu bar; the focused window keeps the old source (macOS 26).
   Key codes 102/104 posted by an app do nothing. The source is applied when focus moves, so we select it,
   give focus to an invisible panel briefly, then hand it back. Keys typed meanwhile are held (gHold) and replayed.
   MKEYS_SWITCH=tis (test build): select only. A non-activating panel was tried and is not enough. */
static void selectDirect(int korean) {
    if (!korean) { TISInputSourceRef a = TISCopyCurrentASCIICapableKeyboardLayoutInputSource(); if (a) { TISSelectInputSource(a); CFRelease(a); } return; }
    CFArrayRef list = TISCreateInputSourceList(NULL, false); if (!list) return;
    for (CFIndex i = 0; i < CFArrayGetCount(list); i++) { TISInputSourceRef s = (TISInputSourceRef)CFArrayGetValueAtIndex(list, i); if (isKorean2(sourceID(s))) { TISSelectInputSource(s); break; } }
    CFRelease(list);
}
@interface KeyPanel : NSPanel @end
@implementation KeyPanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end
static BOOL gHold; static NSMutableArray *gHeld; static int gHoldSeq;
static void holdEnd(void) {
    gHold = NO; gHoldSeq++; NSArray *q = gHeld.copy; [gHeld removeAllObjects];
    for (id e in q) CGEventPost(kCGSessionEventTap, (__bridge CGEventRef)e);
}
static void holdStart(void) {
    if (!gHeld) gHeld = [NSMutableArray array]; gHold = YES; int seq = ++gHoldSeq;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ if (gHold && seq == gHoldSeq) { logLine(@"typo repair: held keys let go by the safety timer"); holdEnd(); } });   // safety release
}
/* Poll step every 10 ms until ok() or timeout, then call then(). */
static void waitFor(BOOL (^ok)(void), int ms, void (^then)(BOOL)) {
    if (ok()) { then(YES); return; } if (ms <= 0) { then(NO); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ waitFor(ok, ms - 10, then); });
}
static void switchTo(int korean, void (^done)(void)) {
    static int kind = -1; if (kind < 0) { const char *e = TENV("MKEYS_SWITCH"); kind = e && !strcmp(e, "tis") ? 1 : 2; }
    selectDirect(korean);
    if (kind == 1) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 70 * NSEC_PER_MSEC), dispatch_get_main_queue(), done); return; }
    static KeyPanel *w; if (!w) { w = [[KeyPanel alloc] initWithContentRect:NSMakeRect(0, 0, 3, 3) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO]; w.alphaValue = 0; w.ignoresMouseEvents = YES; w.level = NSFloatingWindowLevel; w.hidesOnDeactivate = NO; w.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary; }
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication; pid_t fp = front.processIdentifier; NSDate *t0 = NSDate.date;
    if (!front || fp == getpid()) { done(); return; }                  // our own window is focused
    [NSApp activateIgnoringOtherApps:YES]; [w makeKeyAndOrderFront:nil];
    waitFor(^BOOL { return NSApp.isActive && w.isKeyWindow; }, 400, ^(BOOL got) {
        double t1 = -t0.timeIntervalSinceNow;
        [w orderOut:nil]; [front activateWithOptions:NSApplicationActivateIgnoringOtherApps];
        waitFor(^BOOL { return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == fp && !NSApp.isActive; }, 500, ^(BOOL back) {
            if (TENV("MKEYS_TEST") || !got || !back) logLine([NSString stringWithFormat:@"typo repair: switch to %@, focus taken %d (%.0f ms), given back %d (%.0f ms)", korean ? @"Korean" : @"English", (int)got, t1 * 1000, (int)back, -t0.timeIntervalSinceNow * 1000]);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_MSEC), dispatch_get_main_queue(), done);
        });
    });
}
static void sendText(NSString *t) {
    for (NSUInteger i = 0; i < t.length; i += 16) {
        NSString *part = [t substringWithRange:NSMakeRange(i, MIN((NSUInteger)16, t.length - i))]; unichar buf[16]; [part getCharacters:buf range:NSMakeRange(0, part.length)];
        CGEventRef d = CGEventCreateKeyboardEvent(NULL, 0, true), u = CGEventCreateKeyboardEvent(NULL, 0, false);
        if (d) { CGEventKeyboardSetUnicodeString(d, part.length, buf); post(d); } if (u) { CGEventKeyboardSetUnicodeString(u, part.length, buf); post(u); }
    }
}
/* Replace the word with its other-layout form and switch the input source. Running it twice restores the original.
   Text is posted as finished characters, bypassing the input method. Keys typed meanwhile are held and replayed. */
static void flip(void) {
    if (gW.len == 0 || gW.rep < 0) { holdEnd(); return; }
    NSString *keys = [NSString stringWithUTF8String:gW.keys]; ComposeInfo ci; NSString *ko = compose(keys, &ci);
    if (ci.unsure) { holdEnd(); return; }
    int rep = gW.rep; BOOL trail = gW.trail;
    NSUInteger back = (rep == 1 ? ko.length : keys.length) + (trail ? 1 : 0);
    NSString *latin = gW.caps ? swapCase(keys) : keys;                    // Latin text on screen
    NSString *text = [(rep == 1 ? latin : ko) stringByAppendingString:trail ? @" " : @""];
    gW.rep = 1 - rep; holdStart();
    if (rep == 0 && gW.caps) capsOff();                                   // Caps Lock would affect the next word
    void (^put)(void) = ^{ for (NSUInteger i = 0; i < back; i++) tapKey(51); sendText(text); };
    if (rep == 1) switchTo(0, ^{ put(); dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ holdEnd(); }); });   // switch first: commits the pending syllable
    else { put(); dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ switchTo(1, ^{ holdEnd(); }); }); }           // text must land before focus moves
}
/* Convert/undo shortcut. mods: 1 ctrl, 2 opt, 4 shift, 8 cmd */
static int gHotMods = 4, gHotKey = 51; static BOOL gCapturing;
static int modsOf(CGEventFlags fl) { return ((fl & kCGEventFlagMaskControl) ? 1 : 0) | ((fl & kCGEventFlagMaskAlternate) ? 2 : 0) | ((fl & kCGEventFlagMaskShift) ? 4 : 0) | ((fl & kCGEventFlagMaskCommand) ? 8 : 0); }
static char letterFor(int kc);
static NSString *hotBad(int mods, int kc) {
    if (kc < 0 || kc > 126 || kc == 53) return @"That key cannot be used.";
    if (!mods) return @"Hold ⌃, ⌥, ⇧ or ⌘.";
    BOOL typing = (kc <= 50 && kc != 36 && kc != 48) || (kc >= 65 && kc <= 92);
    if ((mods & ~6) == 0 && typing && !(mods == 4 && kc == 49)) return @"With ⇧ or ⌥ alone that is ordinary typing. Add ⌃ or ⌘.";      // shift+space allowed
    return nil;
}
static NSString *hotName(int mods, int kc) {
    static NSDictionary<NSNumber *, NSString *> *N; if (!N) N = @{ @51: @"Backspace", @117: @"Forward Delete", @36: @"Return", @48: @"Tab", @49: @"Space", @76: @"Enter", @122: @"F1", @120: @"F2", @99: @"F3", @118: @"F4", @96: @"F5", @97: @"F6", @98: @"F7", @100: @"F8", @101: @"F9", @109: @"F10", @103: @"F11", @111: @"F12", @123: @"←", @124: @"→", @125: @"↓", @126: @"↑", @115: @"Home", @119: @"End", @116: @"Page Up", @121: @"Page Down" };
    char c = letterFor(kc); NSString *k = N[@(kc)] ?: (c ? [NSString stringWithFormat:@"%c", toupper(c)] : [NSString stringWithFormat:@"Key %d", kc]);
    return [NSString stringWithFormat:@"%@%@%@%@%@", (mods & 1) ? @"⌃" : @"", (mods & 2) ? @"⌥" : @"", (mods & 4) ? @"⇧" : @"", (mods & 8) ? @"⌘" : @"", k];
}
/* Auto-convert at Space: off by default (it guesses). MKEYS_AUTO: test build. */
static BOOL autoFix(void) { const char *t = TENV("MKEYS_AUTO"); if (t) return t[0] == '1'; return [gSettings[@"auto"] isEqualToString:@"1"]; }
static void hotLoad(void) { NSArray<NSString *> *p = [gSettings[@"hotkey"] componentsSeparatedByString:@":"]; if (p.count == 2 && !hotBad(p[0].intValue, p[1].intValue)) { gHotMods = p[0].intValue; gHotKey = p[1].intValue; } }
/* Remote desktop and VM windows: the other machine does its own repair. */
static BOOL remoteFront(void) {
    static NSSet *ids; static dispatch_once_t once;
    dispatch_once(&once, ^{ ids = [NSSet setWithArray:@[@"com.microsoft.rdc.macos", @"com.microsoft.windowsapp", @"com.microsoft.rdc.osx.beta", @"com.microsoft.rdc.mac", @"com.apple.ScreenSharing",
        @"com.parallels.desktop.console", @"com.vmware.fusion", @"com.utmapp.UTM", @"org.virtualbox.app.VirtualBoxVM", @"com.realvnc.vncviewer",
        @"com.teamviewer.TeamViewer", @"com.p5sys.jump.mac.viewer", @"com.anydesk.anydeskmacos", @"com.parsec.www", @"com.citrix.receiver.icaviewer.mac"]]; });
    NSString *b = NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier;
    return b && [ids containsObject:b];
}
static CGEventRef onTap(CGEventTapProxy proxy, CGEventType type, CGEventRef ev, void *ctx) {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) { if (gTap) CGEventTapEnable(gTap, true); return ev; }
    if (type == kCGEventKeyDown || type == kCGEventKeyUp) {
        if (CGEventGetIntegerValueField(ev, kCGEventSourceUserData) == MAGIC) return ev;
        if (gHold) { CGEventRef c = CGEventCreateCopy(ev); if (c) { [gHeld addObject:(__bridge_transfer id)c]; return NULL; } }      // focus is on our panel: queue the key
        if (type == kCGEventKeyUp) return ev;
    } else { wordReset(); return ev; }                                             // mouse click: caret may have moved
    if (IsSecureEventInputEnabled()) { wordReset(); return ev; }                    // secure input: ignore
    if (remoteFront()) { wordReset(); return ev; }
    CGEventFlags fl = CGEventGetFlags(ev); int kc = (int)CGEventGetIntegerValueField(ev, kCGKeyboardEventKeycode);
    if (gCapturing || CGEventGetIntegerValueField(ev, kCGKeyboardEventAutorepeat)) { wordReset(); return ev; }
    if (kc == gHotKey && modsOf(fl) == gHotMods) {                                   // shortcut: consumed
        if (gW.len == 0 || gW.bad || gW.pid != NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier) { wordReset(); return ev; }
        if (gW.rep < 0) gW.rep = imeMode();
        if (gW.rep < 0) { wordReset(); return ev; }
        holdStart(); dispatch_async(dispatch_get_main_queue(), ^{ flip(); });
        return NULL;
    }
    if (fl & (kCGEventFlagMaskCommand | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate)) { wordReset(); return ev; }
    BOOL shift = (fl & kCGEventFlagMaskShift) != 0;
    pid_t front = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    char c = letterFor(kc);
    if (c) {
        if (gW.trail || gW.pid != front) { wordReset(); gW.pid = front; }
        BOOL caps = (fl & kCGEventFlagMaskAlphaShift) != 0;
        if (gW.len >= 40 || (gW.len > 0 && caps != gW.caps)) gW.bad = YES; else { gW.caps = caps; gW.keys[gW.len++] = shift ? (char)toupper(c) : c; gW.keys[gW.len] = 0; }
        return ev;
    }
    if (gW.len == 0 || gW.pid != front) { wordReset(); return ev; }
    if (kc == 49 && !shift && !gW.trail) {
        gW.trail = YES; if (gW.bad || !autoFix()) return ev;      // auto mode off: shortcut only
        gW.rep = imeMode(); if (gW.rep < 0) { gW.bad = YES; return ev; }
        NSString *k = [NSString stringWithUTF8String:gW.keys];
        if (gW.rep == 0 ? toKorean(k) : toEnglish(k))                                // let Space through first, it commits the syllable
            { holdStart(); dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ flip(); }); }
        return ev;
    }
    wordReset(); return ev;
}
static void typoStop(void) {
    if (gTap) { CGEventTapEnable(gTap, false); if (gTapSrc) { CFRunLoopRemoveSource(CFRunLoopGetMain(), gTapSrc, kCFRunLoopCommonModes); CFRelease(gTapSrc); gTapSrc = NULL; } CFRelease(gTap); gTap = NULL; }
    if (gHold) holdEnd();
    typoUnload(); wordReset();
}
/* NO if not available. gTypoWhy: 1 word lists missing, 2 no Accessibility, 3 tap refused */
static int gTypoWhy;
static BOOL typoStart(void) {
    if (gTap) return YES;
    gTypoWhy = 1; if (!typoLoad()) { logLine(@"typo repair: word lists missing from the app"); return NO; }
    gTypoWhy = 2; if (!AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{ (__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES })) { logLine(@"typo repair: macOS says Accessibility is not allowed for this copy"); return NO; }
    gTypoWhy = 3;
    CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp) | CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventRightMouseDown) | CGEventMaskBit(kCGEventOtherMouseDown);
    gTap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, mask, onTap, NULL);
    if (!gTap) { logLine(@"typo repair: macOS refused the event tap"); return NO; }
    gTypoWhy = 0; logLine(@"typo repair: on");
    gTapSrc = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, gTap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), gTapSrc, kCFRunLoopCommonModes); CGEventTapEnable(gTap, true); wordReset();
    return YES;
}

#pragma mark - menu

#pragma mark - statistics window

static NSColor *rgb(int v) { return [NSColor colorWithSRGBRed:((v >> 16) & 255) / 255.0 green:((v >> 8) & 255) / 255.0 blue:(v & 255) / 255.0 alpha:1]; }
static void txt(NSString *s, CGFloat x, CGFloat y, CGFloat w, NSFont *f, NSColor *c, NSTextAlignment al) {
    NSMutableParagraphStyle *p = [NSMutableParagraphStyle new]; p.alignment = al; p.lineBreakMode = NSLineBreakByTruncatingTail;
    [s drawInRect:NSMakeRect(x, y, w, ceil(f.pointSize * 1.45)) withAttributes:@{ NSFontAttributeName: f, NSForegroundColorAttributeName: c, NSParagraphStyleAttributeName: p }];
}
static NSString *numS(long long n) { return [NSNumberFormatter localizedStringFromNumber:@(n) numberStyle:NSNumberFormatterDecimalStyle]; }
/* Ranking view, custom-drawn to match the Windows app. */
static BOOL gFxOn = YES;                                              // level effects on names (setting "fx")
static double gFxClock = -1;                                          // fixed time for frame captures
static NSMutableDictionary<NSString *, NSNumber *> *gLab;            // test build: a movement per keyboard
@interface StatsView : NSView
@property int mode;          // 0 time connected, 1 keys 30 days, 2 keys all time
@property NSMutableDictionary<NSString *, NameFx *> *fx; @property double lastT; @property BOOL moving; @property NSTimer *anim;
@end
@implementation StatsView
- (BOOL)isFlipped { return YES; }
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        _fx = [NSMutableDictionary dictionary];
        __weak StatsView *me = self;
        _anim = [NSTimer timerWithTimeInterval:1 / 30.0 repeats:YES block:^(NSTimer *t) { StatsView *v = me; if (!v) { [t invalidate]; return; } if (v.moving && v.window.visible && !v.window.miniaturized && gFxClock < 0) v.needsDisplay = YES; }];
        [NSRunLoop.mainRunLoop addTimer:_anim forMode:NSRunLoopCommonModes];
    }
    return self;
}
- (long long)val:(Device *)d { NSDate *now = NSDate.date; return self.mode == 0 ? d.up : [d sumFrom:self.mode == 1 ? dayNum([now dateByAddingTimeInterval:-29 * 86400]) : 0]; }
- (NSArray<Device *> *)ranked {
    return [shownDevices() sortedArrayUsingComparator:^NSComparisonResult(Device *a, Device *b) {
        long long x = [self val:a], y = [self val:b]; if (x != y) return x > y ? NSOrderedAscending : NSOrderedDescending;
        NSComparisonResult r = [a.title localizedCaseInsensitiveCompare:b.title]; return r != NSOrderedSame ? r : [a.key compare:b.key]; }];
}
- (void)fit { NSRect f = self.frame; f.size.height = MAX(self.enclosingScrollView.contentSize.height, 12 + 72.0 * MAX(1, shownDevices().count)); f.size.width = self.enclosingScrollView.contentSize.width; self.frame = f; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirty {
    [rgb(0x111111) set]; NSRectFill(self.bounds);
    for (NSString *k in self.fx.allKeys) if (!findDevice(k)) [self.fx removeObjectForKey:k];       // forgotten keyboards
    NSArray<Device *> *ds = [self ranked]; CGFloat W = self.bounds.size.width, R = W - 24;
    NSColor *fg = rgb(0xF2F2F2), *mid = rgb(0xA8A8A8), *dim = rgb(0x777777), *acc = rgb(0xFF6A00);
    if (!ds.count) { self.moving = NO; txt(@"No keyboards yet. Type on one.", 24, 30, W - 48, [NSFont systemFontOfSize:13], mid, NSTextAlignmentLeft); return; }
    NSDate *now = NSDate.date; int today = dayNum(now), d30 = dayNum([now dateByAddingTimeInterval:-29 * 86400]);
    long long top = MAX(1, [self val:ds[0]]); int i = 0;
    static double t0; if (!t0) t0 = CACurrentMediaTime();
    double ft = gFxClock >= 0 ? gFxClock : CACurrentMediaTime() - t0, dt = MIN(.05, MAX(0, ft - self.lastT)); self.lastT = ft; BOOL mv = NO;
    NSFont *nameF = [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold], *badgeF = [NSFont systemFontOfSize:10 weight:NSFontWeightSemibold];
    for (Device *d in ds) {
        CGFloat y = 8 + 72.0 * i; i++; BOOL on = d.online || d.viaOnline; long long v = [self val:d];
        txt([NSString stringWithFormat:@"%d", i], 20, y + 8, 34, [NSFont monospacedDigitSystemFontOfSize:24 weight:NSFontWeightLight], i == 1 ? acc : (v > 0 ? fg : dim), NSTextAlignmentLeft);
        NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(60, y + 16, 8, 8)];
        if (on) { [acc set]; [dot fill]; } else { [rgb(0x555555) set]; dot.lineWidth = 1.5; [dot stroke]; }
        {   // name, by level (Fx.m)
            int lv = gFxOn ? LvOf(d.up + [d sumFrom:0]) : 0;      // experience = seconds connected + one second per key press
            NSString *bd = gFxOn ? LvBadge(lv) : @""; CGFloat bw = gFxOn ? [bd sizeWithAttributes:@{ NSFontAttributeName: badgeF }].width + 8 : 0;
            NameFx *nf = self.fx[d.key]; if (!nf) { nf = [[NameFx alloc] initWithSeed:(uint32_t)d.key.hash]; self.fx[d.key] = nf; }
            NSNumber *lm = gLab[d.key]; nf.motion = lm ? lm.intValue : [NameFx motionFor:lv];
            CGFloat used = [nf draw:d.title font:nameF x:78 y:y + 9 maxW:MAX(40, R - 78 - 130 - bw) level:lv online:on time:ft dt:dt];
            if (gFxOn) txt(bd, 78 + ceil(used) + 7, y + 12.5, bw + 10, badgeF, FxBadgeColor(lv), NSTextAlignmentLeft);
            if (on && [NameFx moves:lv]) mv = YES;
        }
        txt(self.mode == 0 ? span(v) : numS(v), R - 130, y + 7, 130, [NSFont monospacedDigitSystemFontOfSize:16 weight:NSFontWeightRegular], v > 0 ? fg : dim, NSTextAlignmentRight);
        NSString *sub = [NSString stringWithFormat:@"connected %@   ·   today %@   ·   30 days %@   ·   total %@%@", span(d.up), numS([d sumFrom:today]), numS([d sumFrom:d30]), numS([d sumFrom:0]), on ? @"" : d.elsewhere ? @"   ·   on another computer" : @"   ·   not connected"];
        txt(sub, 78, y + 31, R - 78, [NSFont systemFontOfSize:11], dim, NSTextAlignmentLeft);
        [rgb(0x2A2A2A) set]; [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(78, y + 54, R - 78, 4) xRadius:2 yRadius:2] fill];
        CGFloat bw = (R - 78) * v / (double)top; if (v > 0) { [(i == 1 ? acc : rgb(0x8A8A8A)) set]; [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(78, y + 54, MAX(4, bw), 4) xRadius:2 yRadius:2] fill]; }
    }
    self.moving = mv;
}
@end
static NSWindow *gStatsWin; static StatsView *gStatsView; static NSTextField *gStatsSum; static BOOL gDemo;
static void statsRefresh(void) {
    if (!gStatsWin.visible) return;
    int on = 0; NSArray<Device *> *all = shownDevices(); for (Device *d in all) if (d.online || d.viaOnline) on++;
    gStatsSum.stringValue = [NSString stringWithFormat:@"%lu keyboard%@  ·  %d connected", (unsigned long)all.count, all.count == 1 ? @"" : @"s", on];
    [gStatsView fit];
}
void usageChanged(void) { statsRefresh(); usageRedraw(); }

@interface App : NSObject <NSApplicationDelegate, NSMenuDelegate>
@property NSStatusItem *item; @property NSTimer *timer;
- (void)openStats:(id)s;
@end
@implementation App
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    logLine(@"launching");
    @try { storeLoad(); hotLoad(); } @catch (NSException *e) { onException(e); }
    gFxOn = ![gSettings[@"fx"] isEqualToString:@"0"];
#ifdef TESTKEYS
    if ([self levelFrames]) return;
    { NSArray<NSString *> *a = NSProcessInfo.processInfo.arguments; NSUInteger at = [a indexOfObject:@"--usage-shots"]; if (at != NSNotFound && at + 1 < a.count) { gNoSave = YES; usageShots(a[at + 1]); exit(0); }
      at = [a indexOfObject:@"--firm-test"]; if (at != NSNotFound && at + 3 < a.count) { gNoSave = YES; firmwareTest(a[at + 1], a[at + 2], a[at + 3]); exit(0); }
      at = [a indexOfObject:@"--account-test"]; if (at != NSNotFound && at + 1 < a.count) { gNoSave = YES; accountTest(a[at + 1]); exit(0); } }
#endif
    wordReset();
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--demo"]) {      // fake keyboards for screenshots
        gDemo = gNoSave = YES; [gDevices removeAllObjects];
        NSArray *a = @[@[@"4D48:0065", @"책상 F87", @"Geon F1-8X v2", @1, @604800, @210717], @[@"FEED:6060", @"출장용", @"Tofu60 Redux", @0, @194400, @40340], @[@"4B50:1337", @"", @"Orca60", @1, @180000, @56978]];
        for (NSArray *t in a) { Device *d = [Device new]; d.key = t[0]; d.vid = [t[0] substringToIndex:4]; d.pid = [t[0] substringFromIndex:5]; d.name = t[1]; d.product = t[2]; d.online = [t[3] boolValue];
            d.secs[@(dayNum(NSDate.date))] = t[4]; d.days[@(dayNum(NSDate.date))] = @([t[5] intValue] / 20); d.days[@(dayNum([NSDate.date dateByAddingTimeInterval:-5 * 86400]))] = t[5]; gDevices[d.key] = d; }
    }
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    {   // drawn icon; the keyboard glyph renders badly on some versions
        NSImage *im = [NSImage imageWithSize:NSMakeSize(22, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
            [NSColor.blackColor set];
            NSBezierPath *o = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(1.5, 2.5, 19, 11) xRadius:2.5 yRadius:2.5]; o.lineWidth = 1.3; [o stroke];
            for (int row = 0; row < 2; row++) for (int c = 0; c < 5; c++) [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(4 + c * 3.1, 9 - row * 2.6, 1.7, 1.5) xRadius:.4 yRadius:.4] fill];
            [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(6.5, 4.2, 9, 1.4) xRadius:.5 yRadius:.5] fill];
            return YES; }];
        im.template = YES; self.item.button.image = im; self.item.button.toolTip = @"Mkeys";
    }
    NSMenu *m = [NSMenu new]; m.delegate = self; m.autoenablesItems = NO; self.item.menu = m;
    logLine(@"menu bar item is up");
    // start HID after launch
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gDemo) { [self openStats:nil]; return; }
        accountStart(dataPath().stringByDeletingLastPathComponent);
        @try {
            if (!gSettings[@"count"].length) { BOOL any = NO; for (Device *d in gDevices.allValues) if (d.days.count) any = YES; gSettings[@"count"] = any ? @"1" : @"0"; gDirty = YES; }      // keep counting on upgrade
            gCount = [gSettings[@"count"] isEqualToString:@"1"];
            if (gCount) { if (@available(macOS 10.15, *)) IOHIDRequestAccess(kIOHIDRequestTypeListenEvent); }
            hidStart(); logLine([NSString stringWithFormat:@"keyboards: %lu seen, counting %@", (unsigned long)gByDev.count, !gCount ? @"off" : gHidOpen ? @"on" : @"on, input monitoring not allowed yet"]);
            if ([gSettings[@"typo"] isEqualToString:@"1"]) typoStart();
            if (TENV("MKEYS_UPDATE_AUTO")) updateCheck();      // test build
            if (TENV("MKEYS_TEST_HOT")) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self askHot:nil]; logLine([NSString stringWithFormat:@"test: shortcut is now %@ (%d:%d), stored %@", hotName(gHotMods, gHotKey), gHotMods, gHotKey, gSettings[@"hotkey"]]); });      // test build
        } @catch (NSException *e) { onException(e); }
    });
    // seconds connected per day; gaps (sleep) not counted
    __block NSDate *at = NSDate.date; __block double rest = 0;
    [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *t) {
        NSDate *n = NSDate.date; double el = [n timeIntervalSinceDate:at]; at = n; if (el <= 0 || el > 30) return;
        rest += el; int add = (int)rest; if (add < 1) return; rest -= add;
        NSNumber *day = @(dayNum(n));
        if (!gDemo) for (Device *d in gDevices.allValues) if (d.online || d.viaOnline) { d.secs[day] = @(d.secs[day].intValue + add); gDirty = YES; }
        statsRefresh();
    }];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:60 repeats:YES block:^(NSTimer *t) { storeSave(); if (gCount && !gHidOpen && gHid) gHidOpen = IOHIDManagerOpen(gHid, kIOHIDOptionsTypeNone) == kIOReturnSuccess; }];
    self.timer.tolerance = 20;
}
- (void)applicationWillTerminate:(NSNotification *)n { typoStop(); storeSave(); }

- (NSMenuItem *)line:(NSString *)t in:(NSMenu *)m { NSMenuItem *i = [m addItemWithTitle:t action:nil keyEquivalent:@""]; i.enabled = NO; return i; }
- (NSMenuItem *)act:(NSString *)t sel:(SEL)s obj:(id)o in:(NSMenu *)m { NSMenuItem *i = [m addItemWithTitle:t action:s keyEquivalent:@""]; i.target = self; i.representedObject = o; return i; }
static NSString *num(long long n) { return [NSNumberFormatter localizedStringFromNumber:@(n) numberStyle:NSNumberFormatterDecimalStyle]; }

- (void)menuNeedsUpdate:(NSMenu *)m {
    [m removeAllItems]; if (!gDemo) accountSyncIfOld();
    NSDate *now = NSDate.date; int today = dayNum(now), d7 = dayNum([now dateByAddingTimeInterval:-6 * 86400]), d30 = dayNum([now dateByAddingTimeInterval:-29 * 86400]);
    NSArray<Device *> *ds = [shownDevices() sortedArrayUsingComparator:^NSComparisonResult(Device *a, Device *b) {
        long long ua = a.up, ub = b.up; if (ua != ub) return ua > ub ? NSOrderedAscending : NSOrderedDescending;      // by time connected
        BOOL ao = a.online || a.viaOnline, bo = b.online || b.viaOnline; if (ao != bo) return ao ? NSOrderedAscending : NSOrderedDescending;
        long long x = [a sumFrom:d30], y = [b sumFrom:d30]; return x == y ? [a.key compare:b.key] : (x > y ? NSOrderedAscending : NSOrderedDescending); }];
    long long all30 = 0; for (Device *d in ds) all30 += [d sumFrom:d30];
    [self act:@"Statistics…" sel:@selector(openStats:) obj:nil in:m];
    [self act:@"Usage by Period…" sel:@selector(openUsage:) obj:nil in:m]; if (!gDemo) accountMenu(m); [m addItem:NSMenuItem.separatorItem];
    if (gCount && !gHidOpen) [self act:@"⚠ Allow “Input Monitoring” for Mkeys…" sel:@selector(openPrivacy:) obj:@"Privacy_ListenEvent" in:m];
    if (!ds.count) [self line:@"No keyboards yet. Type on one." in:m];
    int rank = 0;
    for (Device *d in ds) {
        BOOL on = d.online || d.viaOnline; long long s30 = [d sumFrom:d30]; rank++;
        NSMenuItem *top = [m addItemWithTitle:[NSString stringWithFormat:@"%@ #%d  %@   %@   %@ today", on ? @"●" : @"○", rank, d.title, span(d.up), num([d sumFrom:today])] action:nil keyEquivalent:@""];
        NSMenu *s = [NSMenu new]; s.autoenablesItems = NO; top.submenu = s;
        NSMenuItem *ok = [self act:@"Open keymap" sel:@selector(openKeymap:) obj:d in:s]; ok.enabled = d.vid.length > 0;
        NSMenuItem *vf = [self act:@"Vial Firmware…" sel:@selector(firmware:) obj:d in:s]; vf.enabled = d.vid.length > 0;
        if (d.elsewhere) { [self line:@"On another computer" in:s]; continue; }
        [self act:@"Rename…" sel:@selector(rename:) obj:d in:s];
        [self act:@"Details…" sel:@selector(openStats:) obj:nil in:s];      // figures live in the window, not the menu
        (void)s30; (void)d7; (void)all30;
        if (d.vid.length) {
            [s addItem:NSMenuItem.separatorItem];
            NSString *b = baseOf(d.key), *mode = gSettings[[@"split:" stringByAppendingString:b]];
            if ([mode isEqualToString:@"manual"]) {
                NSString *cur = gSettings[[@"cur:" stringByAppendingString:b]];
                for (Device *u in [gDevices.allValues sortedArrayUsingComparator:^NSComparisonResult(Device *x, Device *y) { return [x.key compare:y.key]; }])
                    if ([u.key hasPrefix:[b stringByAppendingString:@"#"]]) { NSMenuItem *it = [self act:[@"Plugged in now:  " stringByAppendingString:u.title] sel:@selector(housingUse:) obj:u in:s]; it.state = [u.key isEqualToString:cur] ? NSControlStateValueOn : NSControlStateValueOff; }
                [self act:@"New housing…" sel:@selector(housingNew:) obj:d in:s];
                [self act:@"Stop telling them apart" sel:@selector(splitOff:) obj:d in:s];
            } else if ([mode isEqualToString:@"tag"]) {
                if ([d.key isEqualToString:b]) [self act:@"Record name on keyboard…" sel:@selector(splitAsk:) obj:d in:s];
                [self act:@"Stop telling them apart" sel:@selector(splitOff:) obj:d in:s];
            } else [self act:@"Record name on keyboard…" sel:@selector(splitAsk:) obj:d in:s];
        }
        [s addItem:NSMenuItem.separatorItem];
        [self act:@"Forget this keyboard" sel:@selector(forget:) obj:d in:s];
    }
    [m addItem:NSMenuItem.separatorItem];
    NSMenuItem *ct = [self act:@"Count key presses" sel:@selector(toggleCount:) obj:nil in:m]; ct.state = gCount ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *ty = [self act:@"Fix words typed in the wrong 한/영 mode (experimental)" sel:@selector(toggleTypo:) obj:nil in:m]; ty.state = gTap ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *au = [self act:@"    Also convert by itself at Space" sel:@selector(toggleAuto:) obj:nil in:m]; au.state = autoFix() ? NSControlStateValueOn : NSControlStateValueOff;
    [self act:[NSString stringWithFormat:@"    Shortcut:  %@   (change…)", hotName(gHotMods, gHotKey)] sel:@selector(askHot:) obj:nil in:m];
    NSMenuItem *fe = [self act:@"Level effects on names" sel:@selector(toggleFx:) obj:nil in:m]; fe.state = gFxOn ? NSControlStateValueOn : NSControlStateValueOff;
    if (@available(macOS 13.0, *)) { NSMenuItem *lg = [self act:@"Start at login" sel:@selector(toggleLogin:) obj:nil in:m]; lg.state = SMAppService.mainAppService.status == SMAppServiceStatusEnabled ? NSControlStateValueOn : NSControlStateValueOff; }
    [self line:@"Only the number of key presses is kept, never which keys." in:m];
    [m addItem:NSMenuItem.separatorItem];
    [self line:[NSString stringWithFormat:@"Version %@", [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]] in:m];
    [self act:@"Check for Updates…" sel:@selector(checkUpdates:) obj:nil in:m];
    [self act:@"Quit Mkeys" sel:@selector(quit:) obj:nil in:m];
}
- (void)quit:(id)s { [NSApp terminate:nil]; }
- (void)checkUpdates:(id)s { updateCheck(); }
- (void)statsMode:(NSSegmentedControl *)c { gStatsView.mode = (int)c.selectedSegment; statsRefresh(); }
- (void)windowDidResize:(NSNotification *)n { statsRefresh(); }
- (void)openStats:(id)s {
    if (!gStatsWin) {
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 560, 470) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        w.title = @"Mkeys Statistics"; w.releasedWhenClosed = NO; w.minSize = NSMakeSize(420, 300); w.backgroundColor = rgb(0x111111);
        w.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]; w.titlebarAppearsTransparent = YES; w.delegate = (id)self;
        NSView *c = w.contentView; CGFloat W = 560, H = 470, top = 104;
        NSTextField *(^label)(NSString *, NSRect, NSFont *, NSColor *) = ^(NSString *t, NSRect r, NSFont *f, NSColor *col) {
            NSTextField *l = [NSTextField labelWithString:t]; l.frame = r; l.font = f; l.textColor = col; l.autoresizingMask = NSViewMinYMargin; [c addSubview:l]; return l; };
        label(@"MKEYS", NSMakeRect(24, H - 30, 200, 16), [NSFont systemFontOfSize:10 weight:NSFontWeightSemibold], rgb(0xFF6A00));
        label(@"Ranking", NSMakeRect(24, H - 62, 200, 30), [NSFont systemFontOfSize:24 weight:NSFontWeightLight], rgb(0xF2F2F2));
        gStatsSum = label(@"", NSMakeRect(W - 284, H - 54, 260, 16), [NSFont systemFontOfSize:11], rgb(0xA8A8A8)); gStatsSum.alignment = NSTextAlignmentRight; gStatsSum.autoresizingMask = NSViewMinYMargin | NSViewMinXMargin;
        NSSegmentedControl *seg = [NSSegmentedControl segmentedControlWithLabels:@[@"Time connected", @"Keys · 30 days", @"Keys · all time"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(statsMode:)];
        seg.selectedSegment = 0; [seg sizeToFit]; NSRect sf = seg.frame; sf.origin = NSMakePoint(22, H - top + 6); seg.frame = sf; seg.autoresizingMask = NSViewMinYMargin; [c addSubview:seg];
        NSScrollView *sc = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, W, H - top)]; sc.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; sc.hasVerticalScroller = YES; sc.drawsBackground = NO; sc.borderType = NSNoBorder;
        gStatsView = [[StatsView alloc] initWithFrame:NSMakeRect(0, 0, W, H - top)]; sc.documentView = gStatsView; [c addSubview:sc];
        [w center]; gStatsWin = w;
    }
    [NSApp activateIgnoringOtherApps:YES]; [gStatsWin makeKeyAndOrderFront:nil]; statsRefresh();
}
- (void)openUsage:(id)s { usageOpen(); }
- (void)openPrivacy:(NSMenuItem *)s { [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?" stringByAppendingString:s.representedObject]]]; }
/* Open the keymap page for this board. WebHID needs Chrome or Edge. */
- (void)openKeymap:(NSMenuItem *)s {
    Device *d = s.representedObject; if (!d.vid.length) return;
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@?kb=%@:%@", SITE, d.vid, d.pid]];
    NSURL *app = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.google.Chrome"] ?: [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.microsoft.edgemac"];
    if (app) [NSWorkspace.sharedWorkspace openURLs:@[url] withApplicationAtURL:app configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
    else [NSWorkspace.sharedWorkspace openURL:url];
}
- (void)firmware:(NSMenuItem *)s { firmwareOpen(s.representedObject, ^{ [self openKeymap:s]; }); }
- (void)rename:(NSMenuItem *)s {
    Device *d = s.representedObject;
    NSAlert *a = [NSAlert new]; a.messageText = @"Name this keyboard"; a.informativeText = [NSString stringWithFormat:@"%@  %@:%@", d.product, d.vid, d.pid];
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)]; f.stringValue = d.name; f.placeholderString = d.product; a.accessoryView = f;
    [a addButtonWithTitle:@"Save"]; [a addButtonWithTitle:@"Cancel"]; a.window.initialFirstResponder = f;
    [NSApp activateIgnoringOtherApps:YES];
    if ([a runModal] == NSAlertFirstButtonReturn) { d.name = clean(f.stringValue); gDirty = YES; storeSave(); }
}
- (void)forget:(NSMenuItem *)s {
    Device *d = s.representedObject;
    NSAlert *a = [NSAlert new]; a.messageText = [NSString stringWithFormat:@"Forget “%@” and its counts?", d.title]; [a addButtonWithTitle:@"Forget"]; [a addButtonWithTitle:@"Cancel"];
    [NSApp activateIgnoringOtherApps:YES];
    if ([a runModal] != NSAlertFirstButtonReturn) return;
    [gDevices removeObjectForKey:d.key]; d.days = [NSMutableDictionary dictionary]; d.name = @""; gPending[d.key] = d; gDirty = YES; storeSave();   // reappears if it types again
}
static void rekey(Device *d, NSString *key) {
    if (gDevices[key] || [d.key isEqualToString:key]) return;
    NSString *old = d.key; [gDevices removeObjectForKey:old]; [gPending removeObjectForKey:old]; d.key = key; gDevices[key] = d;
    for (NSValue *o in gByDev.allKeys) if ([gByDev[o] isEqualToString:old]) gByDev[o] = key;
    gDirty = YES;
}
- (void)splitAsk:(NSMenuItem *)s {
    Device *d = s.representedObject; NSString *b = baseOf(d.key);
    BOOL tagOnly = [gSettings[[@"split:" stringByAppendingString:b]] isEqualToString:@"tag"];
    NSAlert *a = [NSAlert new]; a.messageText = @"Record name on keyboard";      // nothing written until confirmed
    a.informativeText = [NSString stringWithFormat:@"For two or more keyboards built on the same board. Without this they look identical to the computer and share one name and one count.\n\nThis writes to the keyboard's VIA / Vial memory: an 11-byte ID goes into the last macro slot of the keyboard plugged in now. That slot must be empty; nothing else is changed. Vial: unlock first. The name you type stays on this computer.%@", tagOnly ? @"" : @"\n\nSwitch by hand instead: nothing is written. You pick which keyboard is plugged in from this menu."];
    [a addButtonWithTitle:@"Write to keyboard"]; if (!tagOnly) [a addButtonWithTitle:@"Switch by hand instead"]; [a addButtonWithTitle:@"Cancel"];
    [NSApp activateIgnoringOtherApps:YES]; NSModalResponse r = [a runModal];
    if (r == NSAlertFirstButtonReturn) { gSettings[[@"split:" stringByAppendingString:b]] = @"tag"; gDirty = YES; storeSave(); [self tagWrite:s]; }
    else if (r == NSAlertSecondButtonReturn && !tagOnly) {
        gSettings[[@"split:" stringByAppendingString:b]] = @"manual";
        if ([d.key isEqualToString:b]) { int n = 1; while (gDevices[[NSString stringWithFormat:@"%@#%d", b, n]]) n++; rekey(d, [NSString stringWithFormat:@"%@#%d", b, n]); }
        gSettings[[@"cur:" stringByAppendingString:b]] = d.key; gDirty = YES; reassign(); storeSave();
    }
}
- (void)splitOff:(NSMenuItem *)s { NSString *b = baseOf([(Device *)s.representedObject key]); gSettings[[@"split:" stringByAppendingString:b]] = @"off"; gSettings[[@"cur:" stringByAppendingString:b]] = @""; gDirty = YES; reassign(); storeSave(); }      // "off", not empty: an existing ID must not re-enable it
- (void)housingUse:(NSMenuItem *)s { Device *u = s.representedObject; gSettings[[@"cur:" stringByAppendingString:baseOf(u.key)]] = u.key; gDirty = YES; reassign(); storeSave(); }
- (void)housingNew:(NSMenuItem *)s {
    Device *from = s.representedObject; NSString *b = baseOf(from.key); int n = 1; while (gDevices[[NSString stringWithFormat:@"%@#%d", b, n]]) n++;
    Device *d = [Device new]; d.key = [NSString stringWithFormat:@"%@#%d", b, n]; d.vid = from.vid; d.pid = from.pid; d.product = from.product; d.maker = from.maker; d.serial = from.serial; d.name = [NSString stringWithFormat:@"Housing %d", n]; d.first = stamp();
    gDevices[d.key] = d; gSettings[[@"cur:" stringByAppendingString:b]] = d.key; gDirty = YES; reassign(); storeSave();
    NSMenuItem *it = [NSMenuItem new]; it.representedObject = d; [self rename:it];
}
/* Write an ID to the keyboard and move its record. */
- (void)tagWrite:(NSMenuItem *)s {
    Device *d = s.representedObject; NSString *b = baseOf(d.key); IOHIDDeviceRef via = NULL;
    for (NSValue *o in gByDev) if ([gByDev[o] isEqualToString:d.key] && gViaBuf[o]) via = (IOHIDDeviceRef)o.pointerValue;
    void (^say)(NSString *) = ^(NSString *t) { NSAlert *a = [NSAlert new]; a.messageText = @"Could not write the ID"; a.informativeText = t; [NSApp activateIgnoringOtherApps:YES]; [a runModal]; };
    if (!via) { say(@"This keyboard is not connected, or has no VIA / Vial channel."); return; }
    tagStart(via, newTag(), ^(NSString *tag, NSString *err) {
        if (!tag.length) { NSString *e = err ?: @"The keyboard did not answer."; dispatch_async(dispatch_get_main_queue(), ^{ say(e); }); return; }
        Device *cur = gDevices[b]; if (cur) rekey(cur, [NSString stringWithFormat:@"%@#%@", b, tag]);
        dispatch_async(dispatch_get_main_queue(), ^{ storeSave(); Device *now = gDevices[[NSString stringWithFormat:@"%@#%@", b, tag]]; if (now && !now.name.length) { NSMenuItem *it = [NSMenuItem new]; it.representedObject = now; [self rename:it]; } });      // then ask for a name
    });
}
- (void)askHot:(id)s {
    NSAlert *a = [NSAlert new]; a.messageText = @"Shortcut"; a.informativeText = @"Press the new combination. It converts or undoes the last word.";
    NSTextField *f = [NSTextField labelWithString:hotName(gHotMods, gHotKey)]; f.frame = NSMakeRect(0, 0, 260, 30); f.font = [NSFont systemFontOfSize:20 weight:NSFontWeightLight]; a.accessoryView = f;
    [a addButtonWithTitle:@"Save"]; [a addButtonWithTitle:@"Cancel"]; [a addButtonWithTitle:@"Default"];
    __block int mods = gHotMods, kc = gHotKey;
    id mon = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        int m = ((e.modifierFlags & NSEventModifierFlagControl) ? 1 : 0) | ((e.modifierFlags & NSEventModifierFlagOption) ? 2 : 0) | ((e.modifierFlags & NSEventModifierFlagShift) ? 4 : 0) | ((e.modifierFlags & NSEventModifierFlagCommand) ? 8 : 0);
        if (!m && (e.keyCode == 36 || e.keyCode == 53 || e.keyCode == 76)) return e;          // Return/Esc still hit the buttons
        NSString *bad = hotBad(m, e.keyCode);
        if (bad) a.informativeText = [NSString stringWithFormat:@"Not accepted: %@. %@ Still %@.", hotName(m, e.keyCode), bad, hotName(mods, kc)]; else { mods = m; kc = e.keyCode; f.stringValue = hotName(m, kc); a.informativeText = @"Press Save to keep it."; }
        a.buttons[0].enabled = !bad;      // invalid combo: disable Save
        return nil; }];
    gCapturing = YES; [NSApp activateIgnoringOtherApps:YES]; NSModalResponse r = [a runModal]; gCapturing = NO; [NSEvent removeMonitor:mon];
    if (r == NSAlertSecondButtonReturn) return;
    if (r == NSAlertThirdButtonReturn) { mods = 4; kc = 51; }
    gHotMods = mods; gHotKey = kc; gSettings[@"hotkey"] = [NSString stringWithFormat:@"%d:%d", mods, kc]; gDirty = YES; storeSave();
}
/* Key counting: opt-in, explained when enabled. */
- (void)toggleCount:(id)s {
    if (!gCount) {
        NSAlert *a = [NSAlert new]; a.messageText = @"Count key presses per keyboard?";
        a.informativeText = @"While this is on, Mkeys receives every key press so it can be counted. Only the number per keyboard and day is kept, not which key.\n\nmacOS will ask you to allow “Input Monitoring” for Mkeys.\n\nKeyboards without a VIA / Vial channel are listed only while this is on.";
        [a addButtonWithTitle:@"Turn on"]; [a addButtonWithTitle:@"Cancel"]; [NSApp activateIgnoringOtherApps:YES];
        if ([a runModal] != NSAlertFirstButtonReturn) return;
        gCount = YES; gSettings[@"count"] = @"1";
        if (@available(macOS 10.15, *)) IOHIDRequestAccess(kIOHIDRequestTypeListenEvent);
        if (gHid && !gHidOpen) gHidOpen = IOHIDManagerOpen(gHid, kIOHIDOptionsTypeNone) == kIOReturnSuccess;
    } else { gCount = NO; gSettings[@"count"] = @"0"; }      // devices stay open until restart; input is ignored
    gDirty = YES; storeSave();
}
- (void)toggleFx:(id)s { gFxOn = !gFxOn; gSettings[@"fx"] = gFxOn ? @"1" : @"0"; gDirty = YES; storeSave(); gStatsView.needsDisplay = YES; }
#ifdef TESTKEYS
/* --levels-frames <dir> <count>: draws the list with keyboards at every level (MKEYS_LAB=motions: one per movement) into PNGs at 30 fps, then quits */
- (BOOL)levelFrames {
    NSArray<NSString *> *a = NSProcessInfo.processInfo.arguments; NSUInteger at = [a indexOfObject:@"--levels-frames"];
    if (at == NSNotFound || at + 2 >= a.count) return NO;
    NSString *dir = a[at + 1]; int count = a[at + 2].intValue; gNoSave = YES; [gDevices removeAllObjects];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    int today = dayNum(NSDate.date);
    const char *lab = getenv("MKEYS_LAB");
    if (lab && !strcmp(lab, "motions")) {
        static const int LV[] = { 15, 25, 35, 45, 55, 65, 75, 85, 100, 95, 38, 58 }; NSArray<NSString *> *mn = NameFx.motionNames; gLab = [NSMutableDictionary dictionary];
        for (int i = 0; i < (int)mn.count; i++) { Device *d = [Device new]; d.key = [NSString stringWithFormat:@"MO%d", 100 + i]; d.name = [mn[i] stringByAppendingString:@" 책상 F87"]; d.product = @"Geon F1-8X"; d.online = YES; d.secs[@(today)] = @(LvNeed(LV[i]) * 3600 + 60 * (20 - i)); gDevices[d.key] = d; gLab[d.key] = @(i); }
    } else {
        int steps[] = { 0, 1, 4, 7, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100 };
        for (int i = 0; i < 23; i++) { Device *d = [Device new]; d.key = [NSString stringWithFormat:@"LV%d", 100 + i]; d.name = @"책상 F87"; d.product = @"Geon F1-8X"; d.online = YES; d.secs[@(today)] = @(LvNeed(steps[i]) * 3600 + i); gDevices[d.key] = d; }
    }
    CGFloat W = 560, H = 12 + 72.0 * gDevices.count;
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, W, H) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    StatsView *v = [[StatsView alloc] initWithFrame:NSMakeRect(0, 0, W, H)]; w.contentView = v;
    NSDate *t0 = NSDate.date;
    for (int f = 0; f < count; f++) {
        gFxClock = 1 + f / 30.0;
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)(W * 2) pixelsHigh:(NSInteger)(H * 2) bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        rep.size = NSMakeSize(W, H);
        @autoreleasepool { [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep]; [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"f%03d.png", f]] atomically:NO]; }
    }
    NSString *res = [NSString stringWithFormat:@"done %d  %.1f s\n", count, -[t0 timeIntervalSinceNow]];
    [res writeToFile:[dir stringByAppendingPathComponent:@"result.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    exit(0);
}
#endif
- (void)toggleAuto:(id)s { gSettings[@"auto"] = autoFix() ? @"0" : @"1"; gDirty = YES; storeSave(); }
- (void)toggleTypo:(id)s {
    if (gTap) { typoStop(); gSettings[@"typo"] = @"0"; }
    else if (typoStart()) gSettings[@"typo"] = @"1";
    else {
        NSAlert *a = [NSAlert new];
        if (gTypoWhy == 1) { a.messageText = @"The word lists are missing"; a.informativeText = @"Install the app again from the .dmg."; }
        else { a.messageText = @"macOS has not allowed this copy yet";
            a.informativeText = @"System Settings › Privacy & Security › Accessibility.\n\nIf Mkeys is already listed and on, that entry belongs to an older copy of the app: select it, press – to remove it, then choose this menu item again and allow the new one.\n\nEvery update of this app needs that once (it is not signed by a registered developer)."; }
        [NSApp activateIgnoringOtherApps:YES]; [a runModal];
        if (gTypoWhy != 1) [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
    }
    gDirty = YES; storeSave();
}
- (void)toggleLogin:(id)s {
    if (@available(macOS 13.0, *)) { SMAppService *sv = SMAppService.mainAppService; NSError *e = nil; if (sv.status == SMAppServiceStatusEnabled) [sv unregisterAndReturnError:&e]; else [sv registerAndReturnError:&e]; }
}
@end

/* ~/Library/Logs/Mkeys.log: startup steps and crashes. Tells a crash apart from a launch Gatekeeper blocked. */
static int gLogFd = -1;
void logLine(NSString *t) {
    if (gLogFd < 0) return;
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    NSData *d = [[NSString stringWithFormat:@"%@  %@\n", [f stringFromDate:NSDate.date], t] dataUsingEncoding:NSUTF8StringEncoding];
    write(gLogFd, d.bytes, d.length);
}
static void onSignal(int sig) {                     // async-signal-safe: write() only
    static const char m[] = "CRASHED with signal ";
    if (gLogFd >= 0) { write(gLogFd, m, sizeof m - 1); char n[4] = { (char)('0' + sig / 10), (char)('0' + sig % 10), '\n', 0 }; write(gLogFd, n, 3); }
    signal(sig, SIG_DFL); raise(sig);
}
static void onException(NSException *e) { logLine([NSString stringWithFormat:@"EXCEPTION %@: %@\n%@", e.name, e.reason, [e.callStackSymbols componentsJoinedByString:@"\n"]]); }
static void logStart(void) {
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *p = [dir stringByAppendingPathComponent:@"Mkeys.log"];
    NSDictionary *a = [NSFileManager.defaultManager attributesOfItemAtPath:p error:nil];
    if (a.fileSize > 200000) [NSFileManager.defaultManager removeItemAtPath:p error:nil];
    gLogFd = open(p.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    NSSetUncaughtExceptionHandler(onException);
    int sigs[] = { SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGFPE, SIGTRAP }; for (size_t i = 0; i < sizeof sigs / sizeof sigs[0]; i++) signal(sigs[i], onSignal);
    NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
    logLine([NSString stringWithFormat:@"started  version %@  macOS %ld.%ld.%ld  from %@", [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"], (long)v.majorVersion, (long)v.minorVersion, (long)v.patchVersion, NSBundle.mainBundle.bundlePath]);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        logStart();
        NSApplication *app = NSApplication.sharedApplication; App *d = [App new];
        app.delegate = d; [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app run];
    }
    return 0;
}
