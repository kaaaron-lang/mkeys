// Keyboards over IOKit HID: plugged in, key-press count, VIA / Vial version, ID on the keyboard.
#import "Keyboards.h"
#import "Format.h"
#import "Log.h"
#import "Store.h"

IOHIDManagerRef gHid;
BOOL gHidOpen;
BOOL gCount;      // off: keyboards are not opened for input, no Input Monitoring prompt
NSMutableDictionary<NSValue *, NSString *> *gByDev;      // device -> key ("" = not counted)
NSMutableDictionary<NSValue *, NSMutableData *> *gViaBuf;      // VIA channel -> reply buffer
static NSMutableDictionary<NSValue *, NSNumber *> *gViaProto;

static NSString *propStr(IOHIDDeviceRef dev, CFStringRef k) {
    CFTypeRef v = IOHIDDeviceGetProperty(dev, k);
    return (v && CFGetTypeID(v) == CFStringGetTypeID()) ? clean((__bridge NSString *)v) : @"";
}

static int propInt(IOHIDDeviceRef dev, CFStringRef k) {
    CFTypeRef v = IOHIDDeviceGetProperty(dev, k);
    int n = 0;
    if (v && CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &n);
    return n;
}

static void keep(Device *d) {
    if (!gDevices[d.key]) { gDevices[d.key] = d; gDirty = YES; }
    [gPending removeObjectForKey:d.key];
}

static void viaSendN(IOHIDDeviceRef dev, const uint8_t *p, int n) {
    uint8_t o[32] = {0};
    memcpy(o, p, MIN(n, 32));
    IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 0, o, sizeof o);
}

static void viaSend(IOHIDDeviceRef dev, uint8_t cmd) { viaSendN(dev, &cmd, 1); }

/* One board model in several housings.
   macOS sees the same thing for every board of one model, so the user chooses per model how they are told apart:
   "manual" - several records, the user says which one is plugged in now;
   "tag" - an ID ("MHK:" + six characters) written once into the keyboard's LAST macro slot. */
static NSMutableDictionary<NSNumber *, NSString *> *gTags;      // USB location -> ID on the keyboard ("" = none)
// VIA channel -> 0 protocol asked, 1 Vial asked, 2 idle
static NSMutableDictionary<NSValue *, NSNumber *> *gViaStage;
static NSMutableDictionary<NSValue *, NSDate *> *gViaAt;      // last request time
static NSMutableDictionary<NSValue *, NSNumber *> *gViaTry;      // retries
static NSMutableDictionary<NSValue *, NSString *> *gViaText;      // protocol string

@interface TagJob : NSObject
@property int phase, count, size, off, start;
@property NSMutableData *buf;
@property NSString *write;
@property (copy) void (^done)(NSString *tag, NSString *err);
@end

@implementation TagJob
@end

static NSMutableDictionary<NSValue *, TagJob *> *gTagJob;

NSString *baseOf(NSString *key) {
    NSRange h = [key rangeOfString:@"#"];
    return h.location == NSNotFound ? key : [key substringToIndex:h.location];
}

static NSString *unitKey(NSString *base, int loc) {
    NSString *mode = gSettings[[@"split:" stringByAppendingString:base]];
    if ([mode isEqualToString:@"manual"]) {
        NSString *c = gSettings[[@"cur:" stringByAppendingString:base]];
        return (c.length && gDevices[c]) ? c : base;
    }
    if ([mode isEqualToString:@"tag"]) {
        NSString *t = gTags[@(loc)];
        if (!t) return nil;      // ID not read yet: count nothing
        return t.length ? [NSString stringWithFormat:@"%@#%@", base, t] : base;
    }
    return base;
}

static NSString *tagAt(const uint8_t *b, int len, int at) {
    if (at + 11 > len || memcmp(b + at, "MHK:", 4) != 0 || b[at + 10] != 0) return @"";
    for (int i = 4; i < 10; i++) {
        uint8_t c = b[at + i];
        if (!((c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'))) return @"";
    }
    return [[NSString alloc] initWithBytes:b + at + 4 length:6 encoding:NSASCIIStringEncoding];
}

NSString *newTag(void) {
    static const char A[] = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    char t[7] = {0};
    for (int i = 0; i < 6; i++) t[i] = A[arc4random_uniform(32)];
    return [NSString stringWithUTF8String:t];
}

static NSString *baseKeyFor(IOHIDDeviceRef dev);

static void tagFinish(IOHIDDeviceRef dev, NSString *tag, NSString *err) {
    NSValue *k = [NSValue valueWithPointer:dev];
    TagJob *j = gTagJob[k];
    [gTagJob removeObjectForKey:k];
    if (!j) return;
    if (tag.length && !j.write) {
        NSString *sk = [@"split:" stringByAppendingString:baseKeyFor(dev)];
        if (![gSettings[sk] length]) { gSettings[sk] = @"tag"; gDirty = YES; }
    }
    if (tag) {
        gTags[@(propInt(dev, CFSTR(kIOHIDLocationIDKey)))] = tag;
        logLine([NSString stringWithFormat:@"keyboard ID: %@", tag.length ? tag : @"none"]);
    } else logLine([NSString stringWithFormat:@"keyboard ID failed: %@", err ?: @"?"]);
    if (j.done) j.done(tag, err);
    reassign();
}

static void tagRead(IOHIDDeviceRef dev, TagJob *j) {
    int n = MIN(28, j.size - j.off);
    uint8_t c[4] = { 0x0E, (uint8_t)(j.off >> 8), (uint8_t)j.off, (uint8_t)n };
    viaSendN(dev, c, 4);
}

/* Read, and optionally write, the ID. One request at a time, each reply triggers the next. */
void tagStart(IOHIDDeviceRef dev, NSString *write, void (^done)(NSString *, NSString *)) {
    NSValue *k = [NSValue valueWithPointer:dev];
    if (gTagJob[k] || gViaStage[k].intValue != 2) {
        if (done) done(nil, @"The keyboard is busy. Try again.");
        return;
    }
    TagJob *j = [TagJob new];
    j.write = write; j.done = done;
    gTagJob[k] = j;
    gViaAt[k] = NSDate.date;
    viaSend(dev, 0x0C);
}

static void tagStep(IOHIDDeviceRef dev, TagJob *j, const uint8_t *r, CFIndex len) {
    gViaAt[[NSValue valueWithPointer:dev]] = NSDate.date;
    if (j.phase == 0) {
        if (r[0] != 0x0C) return;
        j.count = r[1];
        j.phase = 1;
        viaSend(dev, 0x0D);
        return;
    }
    if (j.phase == 1) {
        if (r[0] != 0x0D) return;
        j.size = (r[1] << 8) | r[2];
        if (j.count < 1 || j.size < 16 || j.size > 8192) {
            tagFinish(dev, j.write ? nil : @"", @"This keyboard has no macro memory.");
            return;
        }
        j.buf = [NSMutableData dataWithLength:j.size];
        j.off = 0; j.phase = 2;
        tagRead(dev, j);
        return;
    }
    if (j.phase == 2) {
        if (r[0] != 0x0E || r[1] != (uint8_t)(j.off >> 8) || r[2] != (uint8_t)j.off) return;
        int n = MIN(28, j.size - j.off);
        memcpy((uint8_t *)j.buf.mutableBytes + j.off, r + 4, MIN(n, (int)len - 4));
        j.off += n;
        if (j.off < j.size) { tagRead(dev, j); return; }
        const uint8_t *b = j.buf.bytes;
        int start = 0, seen = 0;
        for (int i = 0; i < j.size && seen < j.count - 1; i++)
            if (b[i] == 0) { seen++; start = i + 1; }
        if (seen < j.count - 1 || start + 11 > j.size) {
            tagFinish(dev, j.write ? nil : @"", @"The macro memory is full.");
            return;
        }
        NSString *have = tagAt(b, j.size, start);
        if (have.length || !j.write) { tagFinish(dev, have, nil); return; }
        if (b[start] != 0) {
            tagFinish(dev, nil, @"The last macro slot is in use. Clear it in the keyboard tool first.");
            return;
        }
        uint8_t w[15] = { 0x0F, (uint8_t)(start >> 8), (uint8_t)start, 11 };
        memcpy(w + 4, "MHK:", 4); memcpy(w + 8, j.write.UTF8String, 6);
        w[14] = 0;
        j.start = start; j.phase = 3;
        viaSendN(dev, w, 15);
        return;
    }
    if (j.phase == 3) {
        if (r[0] != 0x0F) return;
        j.phase = 4;
        uint8_t c[4] = { 0x0E, (uint8_t)(j.start >> 8), (uint8_t)j.start, 11 };
        viaSendN(dev, c, 4);
        return;
    }
    if (j.phase == 4) {
        if (r[0] != 0x0E) return;
        if (len >= 15 && [tagAt(r + 4, 11, 0) isEqualToString:j.write]) tagFinish(dev, j.write, nil);
        else
            tagFinish(dev, nil,
                @"The keyboard did not keep it. A Vial keyboard must be unlocked first (keyboard tool → menu → locked).");
    }
}

/* VIA replies: protocol version, Vial check, then the ID if needed. */
static void onViaReport(void *ctx, IOReturn res, void *sender, IOHIDReportType type, uint32_t rid, uint8_t *r,
        CFIndex len) {
    IOHIDDeviceRef dev = (IOHIDDeviceRef)sender;
    if (!dev || len < 16) return;
    NSValue *k = [NSValue valueWithPointer:dev];
    NSString *key = gByDev[k];
    if (!key) return;
    Device *d = key.length ? (gDevices[key] ?: gPending[key]) : nil;      // nil while the ID is being read
    int stage = gViaStage[k].intValue;
    if (stage == 0) {
        if (r[0] != 0x01) return;      // not ours
        gViaProto[k] = @((r[1] << 8) | r[2]);
        gViaText[k] = [NSString stringWithFormat:@"VIA %d", (r[1] << 8) | r[2]];
        if (d && ![d.via hasPrefix:@"Vial"]) { d.via = gViaText[k]; gDirty = YES; }
        gViaStage[k] = @1;
        viaSend(dev, 0xFE);
    } else if (stage == 1) {
        if (r[0] != 0xFF && r[0] != 0xFE && r[0] != 0x01) {
            BOOL uid = NO;
            for (int i = 4; i < 12; i++)
                if (r[i]) uid = YES;
            if (uid) {
                gViaText[k] = [NSString stringWithFormat:@"Vial %d (VIA %d)", r[0], gViaProto[k].intValue];
                if (d) { d.via = gViaText[k]; gDirty = YES; }
            }
        }
        gViaStage[k] = @2;
        tagStart(dev, nil, nil);      // always read: an ID written elsewhere is recognised
    } else {
        TagJob *j = gTagJob[k];
        if (j) tagStep(dev, j, r, len);
    }
}

static NSString *baseKeyFor(IOHIDDeviceRef dev) {
    int vid = propInt(dev, CFSTR(kIOHIDVendorIDKey)), pid = propInt(dev, CFSTR(kIOHIDProductIDKey));
    CFTypeRef bi = IOHIDDeviceGetProperty(dev, CFSTR(kIOHIDBuiltInKey));
    BOOL builtin = bi && CFGetTypeID(bi) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)bi);
    NSString *serial = propStr(dev, CFSTR(kIOHIDSerialNumberKey));
    if (builtin || (!vid && !pid)) return @"builtin";
    serial = [[serial stringByReplacingOccurrencesOfString:@":" withString:@"_"]
        stringByReplacingOccurrencesOfString:@"#" withString:@"_"];
    return [NSString stringWithFormat:@"%04X:%04X%@", vid, pid, serial.length ? [@":" stringByAppendingString:serial]
        : @""];
}

/* Record for key, created if missing. */
static Device *ensure(NSString *key, IOHIDDeviceRef dev) {
    int vid = propInt(dev, CFSTR(kIOHIDVendorIDKey)), pid = propInt(dev, CFSTR(kIOHIDProductIDKey));
    Device *d = gDevices[key] ?: gPending[key];
    if (!d) {
        d = [Device new];
        d.key = key;
        d.first = stamp();
        if ([key isEqualToString:@"builtin"]) d.product = @"Built-in keyboard";
        else {
            d.vid = [NSString stringWithFormat:@"%04X", vid];
            d.pid = [NSString stringWithFormat:@"%04X", pid];
        }
        gPending[key] = d;      // saved once it types or answers on VIA
    }
    if (![key isEqualToString:@"builtin"]) {
        NSString *p = propStr(dev, CFSTR(kIOHIDProductKey)), *m = propStr(dev, CFSTR(kIOHIDManufacturerKey));
        int v = propInt(dev, CFSTR(kIOHIDVersionNumberKey));
        if (p.length) d.product = p;
        if (m.length) d.maker = m;
        d.serial = propStr(dev, CFSTR(kIOHIDSerialNumberKey));
        if (v) d.fw = [NSString stringWithFormat:@"%X.%02X", v >> 8, v & 0xFF];
    }
    return d;
}

static void refreshOnline(void) {
    for (Device *d in gDevices.allValues) { d.online = NO; d.viaOnline = NO; }
    for (Device *d in gPending.allValues) { d.online = NO; d.viaOnline = NO; }
    for (NSValue *o in gByDev) {
        Device *d = gDevices[gByDev[o]] ?: gPending[gByDev[o]];
        if (!d) continue;
        if (gViaBuf[o]) d.viaOnline = YES;
        else d.online = YES;
    }
}

/* Re-map plugged-in devices to records (housing switched, ID read). */
void reassign(void) {
    for (NSValue *o in gByDev.allKeys) {
        IOHIDDeviceRef dev = (IOHIDDeviceRef)o.pointerValue;
        NSString *key = unitKey(baseKeyFor(dev), propInt(dev, CFSTR(kIOHIDLocationIDKey)));
        if (!key) { gByDev[o] = @""; continue; }
        Device *d = ensure(key, dev);
        gByDev[o] = key;
        if (gViaBuf[o]) {
            keep(d);
            if (gViaText[o].length && ![d.via isEqualToString:gViaText[o]]) {
                d.via = gViaText[o];
                gDirty = YES;
            }
        }
    }
    refreshOnline();
    for (Device *d in gDevices.allValues)      // drop empty placeholder records
        if ([gSettings[[@"split:" stringByAppendingString:d.key]] isEqualToString:@"tag"] && !d.online && !d.viaOnline
                && !d.name.length && !d.days.count && !d.secs.count) {
            [gDevices removeObjectForKey:d.key];
            gDirty = YES;
        }
}

/* Retry unanswered requests every few seconds; give up on the ID after four tries. */
static void viaWatch(void) {
    BOOL changed = NO;
    for (NSValue *k in gViaBuf.allKeys) {
        IOHIDDeviceRef dev = (IOHIDDeviceRef)k.pointerValue;
        TagJob *j = gTagJob[k];
        int stage = gViaStage[k].intValue;
        if (stage == 2 && !j) continue;
        if (-[gViaAt[k] timeIntervalSinceNow] < 2.5) continue;
        int tries = gViaTry[k].intValue + 1;
        gViaTry[k] = @(tries);
        gViaAt[k] = NSDate.date;
        if (j.write) { tagFinish(dev, nil, @"The keyboard stopped answering."); continue; }      // writes are not retried
        if (tries <= 4) {
            [gTagJob removeObjectForKey:k];
            if (stage < 2) { gViaStage[k] = @0; viaSend(dev, 0x01); }
            else tagStart(dev, nil, nil);
            continue;
        }
        [gTagJob removeObjectForKey:k];
        gViaStage[k] = @2;
        NSNumber *loc = @(propInt(dev, CFSTR(kIOHIDLocationIDKey)));
        if (!gTags[loc] && [gSettings[[@"split:" stringByAppendingString:baseKeyFor(dev)]] isEqualToString:@"tag"]) {
            gTags[loc] = @"";
            logLine(@"keyboard ID: no answer, counted under the board");
            changed = YES;
        }
    }
    if (changed) reassign();
}

static void onMatch(void *ctx, IOReturn res, void *sender, IOHIDDeviceRef dev) {
    int page = propInt(dev, CFSTR(kIOHIDPrimaryUsagePageKey)), usage = propInt(dev, CFSTR(kIOHIDPrimaryUsageKey));
    BOOL isVia = page == 0xFF60 && usage == 0x61;
    NSString *key = unitKey(baseKeyFor(dev), propInt(dev, CFSTR(kIOHIDLocationIDKey)));
    Device *d = key ? ensure(key, dev) : nil;
    d.last = stamp();
    gByDev[[NSValue valueWithPointer:dev]] = key ?: @"";
    if (isVia) {
        d.viaOnline = YES;
        if (d) keep(d);
        NSValue *k = [NSValue valueWithPointer:dev];
        NSMutableData *buf = [NSMutableData dataWithLength:64];
        gViaBuf[k] = buf;
        [gViaProto removeObjectForKey:k];
        gViaStage[k] = @0;
        [gTagJob removeObjectForKey:k];
        gViaAt[k] = NSDate.date;
        gViaTry[k] = @0;
        if (!gHidOpen) IOHIDDeviceOpen(dev, kIOHIDOptionsTypeNone);      // not counting: open the VIA interface only (no key data)
        IOHIDDeviceRegisterInputReportCallback(dev, buf.mutableBytes, 64, onViaReport, NULL);
        viaSend(dev, 0x01);
    } else d.online = YES;
}

static void onRemove(void *ctx, IOReturn res, void *sender, IOHIDDeviceRef dev) {
    NSValue *k = [NSValue valueWithPointer:dev];
    NSString *key = gByDev[k];
    if (gViaBuf[k]) [gTags removeObjectForKey:@(propInt(dev, CFSTR(kIOHIDLocationIDKey)))];      // re-read the ID on reconnect
    TagJob *job = gTagJob[k];
    if (job.done) job.done(nil, @"The keyboard was unplugged.");
    [gByDev removeObjectForKey:k];
    [gViaBuf removeObjectForKey:k];
    [gViaProto removeObjectForKey:k];
    [gViaStage removeObjectForKey:k];
    [gTagJob removeObjectForKey:k];
    [gViaAt removeObjectForKey:k];
    [gViaTry removeObjectForKey:k];
    [gViaText removeObjectForKey:k];
    if (!key) return;
    refreshOnline();
}

static void onValue(void *ctx, IOReturn res, void *sender, IOHIDValueRef value) {
    if (!gCount) return;
    IOHIDElementRef el = IOHIDValueGetElement(value);
    if (IOHIDElementGetUsagePage(el) != 7) return;
    uint32_t u = IOHIDElementGetUsage(el);
    if (u < 4 || u > 0xE7) return;      // skip rollover codes
    if (IOHIDValueGetIntegerValue(value) == 0) return;      // key up; HID has no auto-repeat
    IOHIDDeviceRef dev = IOHIDElementGetDevice(el);
    if (!dev) return;
    NSString *key = gByDev[[NSValue valueWithPointer:dev]];
    if (!key.length) return;
    Device *d = gDevices[key];
    if (!d) {
        d = gPending[key];
        if (!d) return;
        keep(d);
    }
    NSNumber *day = @(dayNum(NSDate.date));
    d.days[day] = @(d.days[day].intValue + 1);
    gDirty = YES;      // count only, never the key
}

void hidStart(void) {
    if (gHid) return;
    gByDev = [NSMutableDictionary dictionary];
    gViaBuf = [NSMutableDictionary dictionary];
    gViaProto = [NSMutableDictionary dictionary];
    gTags = [NSMutableDictionary dictionary];
    gViaStage = [NSMutableDictionary dictionary];
    gTagJob = [NSMutableDictionary dictionary];
    gViaAt = [NSMutableDictionary dictionary];
    gViaTry = [NSMutableDictionary dictionary];
    gViaText = [NSMutableDictionary dictionary];
    gHid = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
    NSArray *match = @[ @{ @(kIOHIDDeviceUsagePageKey): @1, @(kIOHIDDeviceUsageKey): @6 },
        @{ @(kIOHIDDeviceUsagePageKey): @0xFF60, @(kIOHIDDeviceUsageKey): @0x61 } ];
    IOHIDManagerSetDeviceMatchingMultiple(gHid, (__bridge CFArrayRef)match);
    IOHIDManagerRegisterDeviceMatchingCallback(gHid, onMatch, NULL);
    IOHIDManagerRegisterDeviceRemovalCallback(gHid, onRemove, NULL);
    IOHIDManagerRegisterInputValueCallback(gHid, onValue, NULL);
    IOHIDManagerScheduleWithRunLoop(gHid, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
    [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) { viaWatch(); }];
    if (gCount) gHidOpen = IOHIDManagerOpen(gHid, kIOHIDOptionsTypeNone) == kIOReturnSuccess;      // fails without Input Monitoring
}
