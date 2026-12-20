#import <Cocoa/Cocoa.h>
#import <CommonCrypto/CommonDigest.h>
#import "Firmware.h"
#import "Account.h"
#import "Log.h"

static NSString *const SITE = @"https://mholic.com";
static const unsigned long long MAXZIP = 32 << 20;
static BOOL gOpen;
static NSString *gFile, *gOut;
static NSMutableArray<NSMutableDictionary *> *gJobs;      // token id title state(open done failed) text dir at

static NSString *plain(id v) {
    NSString *s = [[stringOf(v) componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet]
        componentsJoinedByString:@" "];
    return s.length > 400 ? [s substringWithRange:[s rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 400)]]
        : s;
}

static NSModalResponse show(NSString *t, NSString *i, NSArray<NSString *> *buttons) {
    NSAlert *a = [NSAlert new];
    a.messageText = t; a.informativeText = i ?: @"";
    for (NSString *b in buttons) [a addButtonWithTitle:b];
    [NSApp activateIgnoringOtherApps:YES];
    return [a runModal];
}

static void tell(NSString *t) { show(@"Vial firmware", t, @[@"OK"]); }

#pragma mark - requests

/* Redirects are refused, so the token cannot be led elsewhere. */
@interface FirmNet : NSObject <NSURLSessionTaskDelegate>
@property (copy) void (^sent)(int percent);
@end

@implementation FirmNet
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r
        newRequest:(NSURLRequest *)q completionHandler:(void (^)(NSURLRequest *))h {
    h(nil);
}

- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didSendBodyData:(int64_t)a totalBytesSent:(int64_t)b
        totalBytesExpectedToSend:(int64_t)c {
    if (c > 0) {
        int p = (int)(b * 100 / c);
        dispatch_async(dispatch_get_main_queue(), ^{ if (self.sent) self.sent(p); });
    }
}
@end

static FirmNet *gNet;

static NSURLSession *session(void) {
    static NSURLSession *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        c.HTTPShouldSetCookies = NO; c.URLCache = nil;
        c.TLSMinimumSupportedProtocolVersion = tls_protocol_version_TLSv12;
        c.timeoutIntervalForRequest = 60; c.timeoutIntervalForResource = 300;
        gNet = [FirmNet new];
        s = [NSURLSession sessionWithConfiguration:c delegate:gNet delegateQueue:nil];
    });
    return s;
}

static NSMutableURLRequest *request(NSString *method, NSString *path, NSString *token) {
    NSString *base = [SITE stringByAppendingString:@"/api/vg"];
#ifdef TESTKEYS
    if (getenv("MKEYS_VG")) base = @(getenv("MKEYS_VG"));
#endif
    NSMutableURLRequest *q = [NSMutableURLRequest
        requestWithURL:[NSURL URLWithString:[path hasPrefix:@"https://"] ? path
        : [base stringByAppendingString:path]]];
    q.HTTPMethod = method;
    q.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    [q setValue:[@"Mkeys/" stringByAppendingString:[NSBundle.mainBundle
        objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0"] forHTTPHeaderField:@"User-Agent"];
    if (token) [q setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    return q;
}

// err is nil when it worked. On the main queue
typedef void (^Got)(NSInteger status, NSData *body, NSDictionary *json, NSString *err);

static void (^answer(Got then))(NSData *, NSURLResponse *, NSError *) {
    return ^(NSData *d, NSURLResponse *r, NSError *e) {
        NSInteger st = e ? 0 : [(NSHTTPURLResponse *)r statusCode];
        id j = d.length && d.length < (16 << 20) ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil]
            : nil;
        if (![j isKindOfClass:NSDictionary.class]) j = nil;
        NSString *t = nil;
        if (e) t = [NSString stringWithFormat:@"Could not reach mholic.com (%@)", e.localizedDescription];
        else if (st != 200) {
            t = plain(j[@"error"]);
            if (!t.length) t = [NSString stringWithFormat:@"The server answered %ld.", (long)st];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ then(st, d, j, t); });
    };
}

static void ask(NSString *method, NSString *path, NSString *token, Got then) {
    [[session() dataTaskWithRequest:request(method, path, token) completionHandler:answer(then)] resume];
}

#pragma mark - packing: what belongs to the keyboard, as a .zip

static NSString *tempPath(NSString *ext) {
    return [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString
        stringWithFormat:@"mkeys-%@%@", NSUUID.UUID.UUIDString, ext]];
}

static NSArray<NSString *> *list(NSString *dir) {
    return [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]
        sortedArrayUsingSelector:@selector(compare:)] ?: @[];
}

static int kind(NSString *p, unsigned long long *size) {
    // 1 file, 2 folder, 0 anything else (links too)
    NSDictionary *a = [NSFileManager.defaultManager attributesOfItemAtPath:p error:nil];
    if (size) *size = a.fileSize;
    return [a.fileType isEqual:NSFileTypeRegular] ? 1 : [a.fileType isEqual:NSFileTypeDirectory] ? 2 : 0;
}

static BOOL skipped(NSString *n) { return [@[@".git", @".build", @"node_modules"] containsObject:n.lowercaseString]; }
@interface Pack : NSObject
@property NSString *stage, *err;
@property int n;
@property unsigned long long size;
@end

@implementation Pack

- (void)file:(NSString *)f to:(NSString *)to {
    static NSSet *ext;
    if (!ext) ext = [NSSet setWithArray:@[@"c", @"h", @"cpp", @"hpp", @"s", @"inc", @"def", @"ld", @"json", @"mk"]];
    unsigned long long z = 0;
    if (self.err || ![ext containsObject:f.pathExtension.lowercaseString] || kind(f, &z) != 1) return;
    self.size += z;
    if (++_n > 15000 || self.size > 200 << 20) {
        self.err = @"This folder is too large. Choose the keyboard's own folder.";
        return;
    }
    NSString *d = [self.stage stringByAppendingPathComponent:to];
    NSError *e = nil;
    [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    if (![NSFileManager.defaultManager copyItemAtPath:f toPath:[d stringByAppendingPathComponent:f.lastPathComponent]
            error:&e])
        self.err = e.localizedDescription;
}

- (void)all:(NSString *)dir to:(NSString *)to deep:(int)deep {
    if (deep > 24 || self.err) return;
    for (NSString *n in list(dir)) {
        NSString *p = [dir stringByAppendingPathComponent:n];
        int k = kind(p, NULL);
        if (k == 1) [self file:p to:to];
        else if (k == 2 && !skipped(n)) [self all:p to:[to stringByAppendingPathComponent:n] deep:deep + 1];
    }
}

/* does a keyboard below dir have this product ID? */
- (BOOL)has:(NSRegularExpression *)pid in:(NSString *)dir deep:(int)deep {
    if (deep > 12) return NO;
    for (NSString *n in @[@"keyboard.json", @"info.json", @"config.h"]) {
        NSData *d = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:n]];
        NSString *t = d.length && d.length < 4 << 20 ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]
            ?: [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding] : nil;
        if (t && [pid firstMatchInString:t options:0 range:NSMakeRange(0, t.length)]) return YES;
    }
    for (NSString *n in list(dir)) {
        NSString *p = [dir stringByAppendingPathComponent:n];
        if (![n isEqual:@"keymaps"] && !skipped(n) && kind(p, NULL) == 2 && [self has:pid in:p deep:deep + 1])
            return YES;
    }
    return NO;
}

- (NSString *)zip:(NSString *)src pid:(NSString *)pid {
    unsigned long long z = 0;
    if (kind(src, &z) == 1) {
        if (z > MAXZIP) {
            self.err = @"This .zip is larger than 32 MB. Unpack it and choose the folder.";
            return nil;
        }
        return src;
    }
    self.stage = tempPath(@"");
    NSArray<NSString *> *p = src.stringByStandardizingPath.pathComponents;
    NSUInteger k = 0;
    for (NSUInteger i = 1; i + 1 < p.count; i++)
        if ([p[i] isEqual:@"keyboards"]) k = i;
    if (k) {
        // a folder inside a whole QMK: what stands in the folders above belongs to the keyboard too
        NSSet *beside = [NSSet setWithArray:@[@"keymaps", @"lib", @"common", @"shared", @"ld", @"boards",
            @"halconf"]];
        NSString *d = [NSString pathWithComponents:[p subarrayWithRange:NSMakeRange(0, k + 1)]], *to = @"keyboards";
        for (NSUInteger i = k + 1; i < p.count; i++) {
            d = [d stringByAppendingPathComponent:p[i]];
            to = [to stringByAppendingPathComponent:p[i]];
            if (i == p.count - 1) { [self all:d to:to deep:0]; break; }
            for (NSString *n in list(d)) {
                NSString *f = [d stringByAppendingPathComponent:n];
                int q = kind(f, NULL);
                if (q == 1) [self file:f to:to];
                else if (q == 2 && [beside containsObject:n] && ![n isEqual:p[i + 1]])
                    [self all:f to:[to stringByAppendingPathComponent:n] deep:0];
            }
        }
    } else {
        NSString *in = [src stringByAppendingPathComponent:@"keyboards"], *top = kind(in, NULL) == 2 ? in
            : [src.lastPathComponent isEqual:@"keyboards"] ? src : nil;
        if (top) {
            NSString *short_ = [pid stringByReplacingOccurrencesOfString:@"^0+" withString:@""
                options:NSRegularExpressionSearch range:NSMakeRange(0, pid.length)];
            NSRegularExpression *r = [NSRegularExpression
                regularExpressionWithPattern:[NSString stringWithFormat:@"\\b0x0*%@\\b", short_]
                options:NSRegularExpressionCaseInsensitive error:nil];
            int n = 0;
            for (NSString *v in list(top)) {
                NSString *d = [top stringByAppendingPathComponent:v];
                if (kind(d, NULL) == 2 && [self has:r in:d deep:0]) {
                    [self all:d to:[@"keyboards" stringByAppendingPathComponent:v] deep:0];
                    n++;
                }
            }
            if (!n)
                self.err = [NSString stringWithFormat:@"No keyboard with the product ID %@ in this QMK source.", pid];
        } else [self all:src to:src.lastPathComponent deep:0];
    }
    NSString *o = nil;
    if (!self.err && !self.n) self.err = @"No source files in this folder.";
    if (!self.err) {
        o = tempPath(@".zip");
        NSTask *t = [NSTask new];
        t.launchPath = @"/usr/bin/zip";
        t.arguments = @[@"-q", @"-r", @"-X", o, @"."];
        t.currentDirectoryPath = self.stage;
        t.standardOutput = t.standardError = NSFileHandle.fileHandleWithNullDevice;
        @try {
            [t launch];
            [t waitUntilExit];
            if (t.terminationStatus) self.err = @"The source could not be packed.";
        } @catch (NSException *e) { self.err = @"The source could not be packed."; }
        if (!self.err) {
            kind(o, &z);
            if (z > MAXZIP) self.err = @"The source is larger than 32 MB. Choose the keyboard's own folder.";
        }
        if (self.err) { [NSFileManager.defaultManager removeItemAtPath:o error:nil]; o = nil; }
    }
    [NSFileManager.defaultManager removeItemAtPath:self.stage error:nil];
    return o;
}
@end

#pragma mark - sending

/* files: source, firmware (or nil), definition as data (or nil). The body is written to a file first, so memory
   stays small. */
static void sendJob(NSString *ids, NSString *pid, NSString *src, NSString *fw, NSData *def, void (^step)(NSString *),
        void (^end)(NSString *token, NSString *err)) {
    step(@"Packing…");
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            Pack *p = [Pack new];
            NSString *zip = [p zip:src pid:pid], *err = p.err, *body = tempPath(@".body"),
                *B = [@"mkeys" stringByAppendingString:[NSUUID.UUID.UUIDString
                stringByReplacingOccurrencesOfString:@"-" withString:@""]];
            unsigned long long z = 0;
            if (!err && fw && (kind(fw, &z) != 1 || z > 8 << 20))
                err = @"The present firmware is not a firmware file.";
            if (!err) {
                [NSFileManager.defaultManager createFileAtPath:body contents:nil
                    attributes:@{ NSFilePosixPermissions: @0600 }];
                NSFileHandle *o = [NSFileHandle fileHandleForWritingAtPath:body];
                void (^t)(NSString *) = ^(NSString *s) { [o writeData:[s dataUsingEncoding:NSUTF8StringEncoding]]; };
                void (^part)(NSString *, NSString *, NSData *) = ^(NSString *n, NSString *name, NSData *d) {
                    t([NSString
                        stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"%@\"; filename=\"%@\"\r\nContent-Type: application/octet-stream\r\n\r\n", B, n, name]);
                    [o writeData:d];
                    t(@"\r\n");
                };
                NSData *a = [NSData dataWithContentsOfFile:zip], *b = fw ? [NSData dataWithContentsOfFile:fw] : nil;
                if (!o || !a || (fw && !b)) err = @"The files could not be read.";
                else @try {
                    t([NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"id\"\r\n\r\n%@\r\n",
                        B, ids]);
                    part(@"source", @"source.zip", a);
                    if (b)
                        part(@"firmware", [@"firmware." stringByAppendingString:fw.pathExtension.lowercaseString], b);
                    if (def) part(@"definition", @"definition.json", def);
                    t([NSString stringWithFormat:@"--%@--\r\n", B]);
                } @catch (NSException *e) {
                    err = @"The request could not be written to the disk.";
                }
                [o closeFile];
            }
            if (zip && ![zip isEqual:src]) [NSFileManager.defaultManager removeItemAtPath:zip error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (err) {
                    [NSFileManager.defaultManager removeItemAtPath:body error:nil];
                    end(nil, err);
                    return;
                }
                NSMutableURLRequest *q = request(@"POST", @"/jobs", nil);
                [q setValue:[@"multipart/form-data; boundary=" stringByAppendingString:B]
                    forHTTPHeaderField:@"Content-Type"];
                NSURLSession *s = session();
                gNet.sent = ^(int c) { step([NSString stringWithFormat:@"Sending…  %d%%", c]); };
                [[s uploadTaskWithRequest:q fromFile:[NSURL fileURLWithPath:body]
                    completionHandler:answer(^(NSInteger st, NSData *d, NSDictionary *j, NSString *e) {
                    gNet.sent = nil;
                    [NSFileManager.defaultManager removeItemAtPath:body error:nil];
                    NSString *k = stringOf(j[@"token"]);
                    BOOL good = k.length == 47 && [k hasPrefix:@"vg1_"]
                        && [k rangeOfString:@"^[A-Za-z0-9_-]+$" options:NSRegularExpressionSearch].length == 47;
                    end(e || !good ? nil : k, e ?: good ? nil : @"The server's answer could not be read.");
                })] resume];
            });
        }
    });
}

#pragma mark - requests on their way

static void jobsSave(void) {
    while (gJobs.count > 50) {
        NSUInteger i = [gJobs indexOfObjectPassingTest:^BOOL(NSMutableDictionary *j, NSUInteger x,
            BOOL *s) { return ![j[@"state"] isEqual:@"open"]; }];
        if (i == NSNotFound) break;
        [gJobs removeObjectAtIndex:i];
    }
    if (!gFile) return;
    [NSFileManager.defaultManager createDirectoryAtPath:gFile.stringByDeletingLastPathComponent
        withIntermediateDirectories:YES attributes:nil error:nil];
    [[NSPropertyListSerialization dataWithPropertyList:gJobs format:NSPropertyListXMLFormat_v1_0 options:0 error:nil]
        writeToFile:gFile atomically:YES];
    [NSFileManager.defaultManager setAttributes:@{ NSFilePosixPermissions: @0600 } ofItemAtPath:gFile error:nil];
}

static NSMutableDictionary *jobOf(NSString *ids) {
    for (NSMutableDictionary *j in gJobs.reverseObjectEnumerator)
        if ([j[@"id"] isEqual:ids]) return j;
    return nil;
}

/* a small panel in the corner; it does not take the keyboard away from what the user is doing */
@interface Notice : NSObject
@property NSPanel *win;
@property NSString *dir;
@end

static NSMutableArray<Notice *> *gNotices;
@implementation Notice
- (void)close:(id)s { [self.win orderOut:nil]; [gNotices removeObject:self]; }

- (void)open:(id)s {
    [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:self.dir isDirectory:YES]];
    [self close:s];
}
@end

static void notice(NSDictionary *j) {
    BOOL ok = [j[@"state"] isEqual:@"done"];
    Notice *n = [Notice new];
    n.dir = j[@"dir"];
    if (!gNotices) gNotices = [NSMutableArray array];
    NSRect v = NSScreen.mainScreen.visibleFrame;
    n.win = [[NSPanel alloc] initWithContentRect:NSMakeRect(NSMaxX(v) - 376,
        NSMaxY(v) - 176 - 20 * (gNotices.count % 6), 356, 132)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskNonactivatingPanel | NSWindowStyleMaskUtilityWindow
        backing:NSBackingStoreBuffered defer:NO];
    n.win.title = ok ? @"Vial firmware is ready" : @"Vial firmware could not be made";
    n.win.releasedWhenClosed = NO; n.win.hidesOnDeactivate = NO;
    n.win.level = NSFloatingWindowLevel; n.win.becomesKeyOnlyIfNeeded = YES;
    NSTextField *t = [NSTextField wrappingLabelWithString:[NSString
        stringWithFormat:@"%@\n%@", j[@"title"], j[@"text"]]];
    t.frame = NSMakeRect(16, 48, 324, 76);
    t.font = [NSFont systemFontOfSize:12];
    t.selectable = NO;
    [n.win.contentView addSubview:t];
    NSButton *c = [NSButton buttonWithTitle:@"Close" target:n action:@selector(close:)];
    c.frame = NSMakeRect(262, 10, 84, 30);
    [n.win.contentView addSubview:c];
    if (ok) {
        NSButton *o = [NSButton buttonWithTitle:@"Show in Finder" target:n action:@selector(open:)];
        o.frame = NSMakeRect(132, 10, 128, 30);
        [n.win.contentView addSubview:o];
    }
    [gNotices addObject:n];
    [n.win orderFrontRegardless];
}

static NSString *keep(NSDictionary *j, NSDictionary *r, NSData *b, NSString **dir) {
    // returns an error or nil
    NSString *name = stringOf(r[@"name"]);
    unsigned char h[32];
    CC_SHA256(b.bytes, (CC_LONG)b.length, h);
    NSMutableString *x = [NSMutableString string];
    for (int i = 0; i < 32; i++) [x appendFormat:@"%02x", h[i]];
    if (![name rangeOfString:@"^[0-9a-f]{8}_vial\\.(bin|hex|uf2)$" options:NSRegularExpressionSearch].length)
        return @"The server's answer could not be read.";
    if (![x isEqual:r[@"sha256"]]) return @"The file arrived damaged.";
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HHmmss";
    NSString *nm = [[stringOf(j[@"title"]) componentsSeparatedByCharactersInSet:[NSCharacterSet
        characterSetWithCharactersInString:@"/:"]] componentsJoinedByString:@"_"];
    if ([nm hasPrefix:@"."]) nm = [@"_" stringByAppendingString:nm];
    NSString *d = [[gOut ?: NSSearchPathForDirectoriesInDomains(NSDownloadsDirectory, NSUserDomainMask,
        YES).firstObject stringByAppendingPathComponent:@"Mkeys firmware"]
        stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ %@", nm, [f stringFromDate:NSDate.date]]];
    NSError *e = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil
            error:&e] || ![b writeToFile:[d stringByAppendingPathComponent:name] options:NSDataWritingAtomic error:&e])
        return e.localizedDescription;
    *dir = d;
    return nil;
}

static void settle(NSMutableDictionary *j, NSString *state, NSString *text, NSString *dir) {
    if (![gJobs containsObject:j]) return;
    j[@"text"] = text;
    if ([state isEqual:@"open"]) return;
    NSString *k = j[@"token"];
    j[@"state"] = state; j[@"dir"] = dir ?: @""; j[@"token"] = @"";
    jobsSave();
    if ([state isEqual:@"done"])
        ask(@"POST", @"/job/delete", k, ^(NSInteger st, NSData *d, NSDictionary *r, NSString *e) { });
    logLine([NSString stringWithFormat:@"firmware request %@", state]);
    notice(j);
}

static void look(NSMutableDictionary *j) {
    if (j[@"asking"]) return;
    j[@"asking"] = @YES;
    NSString *k = j[@"token"];
    ask(@"GET", @"/job", k, ^(NSInteger st, NSData *d, NSDictionary *r, NSString *e) {
        [j removeObjectForKey:@"asking"];
        NSString *s = stringOf(r[@"state"]);
        if (st == 404) settle(j, @"failed", @"The server no longer has this request.", nil);
        else if (e) settle(j, @"open", [e stringByAppendingString:@"  Trying again."], nil);
        else if ([s isEqual:@"waiting"]) {
            int n = [r[@"ahead"] isKindOfClass:NSNumber.class] ? [r[@"ahead"] intValue] : 0;
            settle(j, @"open", ![r[@"online"] isEqual:@YES]
                ? @"Sent. The converter is off right now. It starts when the converter is back."
                : n ? [NSString stringWithFormat:@"Waiting. %d before this one.", n] : @"Waiting.", nil);
        } else if ([s isEqual:@"building"]) {
            NSString *p = plain(r[@"step"]);
            settle(j, @"open", p.length ? [p stringByAppendingString:@"…"] : @"Starting…", nil);
        } else if ([s isEqual:@"failed"]) settle(j, @"failed", plain(r[@"error"]), nil);
        else if ([s isEqual:@"done"]) {
            j[@"asking"] = @YES;
            ask(@"GET", @"/job/file", k, ^(NSInteger st2, NSData *b, NSDictionary *x, NSString *e2) {
                [j removeObjectForKey:@"asking"];
                NSString *dir = nil;
                e2 = e2 ?: keep(j, r, b, &dir);
                if (e2) {
                    settle(j, @"open", [e2 stringByAppendingString:@"  Trying again."], nil);
                    return;
                }
                NSDictionary *n = [r[@"note"] isKindOfClass:NSDictionary.class] ? r[@"note"] : nil;
                NSMutableString *t = [@"Saved in Downloads / Mkeys firmware." mutableCopy];
                if ([n[@"reduced"] isEqual:@YES])
                    [t appendFormat:@" Small chip: tap dance, combos, key overrides and QMK settings are left out%@.",
                        [n[@"layers"] isKindOfClass:NSNumber.class]
                        ? [NSString stringWithFormat:@", %@ layers", n[@"layers"]] : @""];
                if ([n[@"present"] isEqual:@"matches"]) [t appendString:@" The IDs match the present firmware."];
                settle(j, @"done", t, dir);
            });
        }
    });
}

void firmwareStart(NSString *dir) {
    gFile = [dir stringByAppendingPathComponent:@"firmware.plist"];
    gJobs = [NSMutableArray array];
    id a = [NSArray arrayWithContentsOfFile:gFile];
    if (a)
        for (id x in a)
            if ([x isKindOfClass:NSDictionary.class]) {
                NSMutableDictionary *j = [x mutableCopy];
                [j removeObjectForKey:@"asking"];
                for (NSString *k in @[@"token", @"id", @"title", @"state", @"text", @"dir"]) j[k] = stringOf(j[k]);
                [gJobs addObject:j];
            }
    __block int n = 0;
    // every 5 s for the first ten minutes, then every 30 s
    [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *t) {
        n++;
        for (NSMutableDictionary *j in gJobs.copy)
            if ([j[@"state"] isEqual:@"open"] && (n % 6 == 1
                    || [NSDate.date timeIntervalSinceDate:j[@"at"] ?: NSDate.distantPast] < 600))
                look(j);
    }];
}

static void jobAdd(NSString *token, NSString *ids, NSString *title) {
    [gJobs filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *j, id b) {
        return ![j[@"id"] isEqual:ids] || [j[@"state"] isEqual:@"open"];
    }]];
    [gJobs addObject:[@{ @"token": token, @"id": ids, @"title": title, @"state": @"open", @"text": @"Sent.",
        @"dir": @"", @"at": NSDate.date } mutableCopy]];
    jobsSave();
}

#pragma mark - the questions

static NSString *pick(NSString *msg, BOOL dirs, NSArray *types) {
    NSOpenPanel *o = [NSOpenPanel openPanel];
    o.message = msg; o.canChooseDirectories = dirs; o.canChooseFiles = YES;
    o.allowsMultipleSelection = NO;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    o.allowedFileTypes = types;
#pragma clang diagnostic pop
    [NSApp activateIgnoringOtherApps:YES];
    return [o runModal] == NSModalResponseOK ? o.URL.path : nil;
}

static void askFiles(Device *d, NSData *def, NSString *defName) {
    NSString *ids = [d.vid stringByAppendingString:d.pid].lowercaseString,
        *src = pick(@"QMK source: the keyboard's folder, or a .zip of it", YES, @[@"zip"]), *fw = nil;
    if (!src) { gOpen = NO; return; }
    for (;;) {
        NSModalResponse r = show([@"Send to mholic.com? — " stringByAppendingString:d.title],
            [NSString
            stringWithFormat:@"QMK source:  %@\nPresent firmware:  %@\nKey positions:  %@\n\nConverted there automatically and deleted right after. The result arrives in Downloads / Mkeys firmware.\n\nNot tested on a keyboard. A wrong file can stop a keyboard from working: keep the original firmware and know how to enter the bootloader. Nothing is flashed.", src.lastPathComponent, fw ? fw.lastPathComponent : @"none (optional)", def ? defName : @"from the source"], @[@"Send", @"Present Firmware…", @"VIA Definition…", @"Cancel"]);
        if (r == NSAlertFirstButtonReturn) break;
        if (r == NSAlertSecondButtonReturn)
            fw = pick(@"The firmware the keyboard has now (.bin, .hex, .uf2)", NO, @[@"bin", @"hex", @"uf2"]) ?: fw;
        else if (r == NSAlertThirdButtonReturn) {
            NSString *f = pick(@"VIA definition of this keyboard", NO, @[@"json"]);
            NSData *x = f ? [NSData dataWithContentsOfFile:f] : nil;
            if (x) { def = x; defName = f.lastPathComponent; }
        } else { gOpen = NO; return; }
    }
    NSPanel *w = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 340, 76) styleMask:NSWindowStyleMaskTitled
        backing:NSBackingStoreBuffered defer:NO];
    w.title = @"Vial firmware"; w.releasedWhenClosed = NO; w.hidesOnDeactivate = NO;
    NSTextField *t = [NSTextField labelWithString:@""];
    t.frame = NSMakeRect(20, 44, 300, 18);
    [w.contentView addSubview:t];
    NSProgressIndicator *p = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(20, 18, 300, 16)];
    p.indeterminate = YES;
    [p startAnimation:nil];
    [w.contentView addSubview:p];
    [w center];
    [w makeKeyAndOrderFront:nil];
    sendJob(ids, d.pid, src, fw, def, ^(NSString *s) { t.stringValue = s; }, ^(NSString *token, NSString *err) {
        [w close];
        gOpen = NO;
        if (err) { tell(err); return; }
        jobAdd(token, ids, d.title);
    });
}

static void findDef(Device *d) {
    ask(@"GET", [SITE stringByAppendingFormat:@"/api/kb/defs/%@",
        [d.vid stringByAppendingString:d.pid].lowercaseString], nil,
        ^(NSInteger st, NSData *b, NSDictionary *j, NSString *e) {
        NSDictionary *best = nil;
        if ([j[@"defs"] isKindOfClass:NSArray.class])
            for (NSDictionary *x in j[@"defs"])
                if ([x isKindOfClass:NSDictionary.class] && [x[@"def"] isKindOfClass:NSDictionary.class]
                        && (!best || ([x[@"v"] isEqual:@"v3"] && ![best[@"v"] isEqual:@"v3"])))
                    best = x;
        askFiles(d, best ? [NSJSONSerialization dataWithJSONObject:best[@"def"] options:0 error:nil] : nil,
            [@"from mholic.com, " stringByAppendingString:plain(best[@"name"])]);
    });
}

void firmwareOpen(Device *d, void (^keymap)(void)) {
    if (gOpen || !d.vid.length || !gJobs) return;
    gOpen = YES;
    NSString *ids = [d.vid stringByAppendingString:d.pid].lowercaseString,
        *title = [@"Vial firmware — " stringByAppendingString:d.title];
    NSMutableDictionary *was = jobOf(ids);
    if ([was[@"state"] isEqual:@"open"]) {
        look(was);
        if (show(title, [was[@"text"] stringByAppendingString:@"\n\nThe result arrives by itself."],
                @[@"OK", @"Cancel Request"]) == NSAlertSecondButtonReturn && [was[@"state"] isEqual:@"open"]) {
            NSString *k = was[@"token"];
            [gJobs removeObject:was];
            jobsSave();
            ask(@"POST", @"/job/delete", k, ^(NSInteger st, NSData *b, NSDictionary *j, NSString *e) { });
        }
        gOpen = NO;
        return;
    }
    if ([was[@"state"] isEqual:@"done"]) {
        NSModalResponse r = show(title, was[@"text"], @[@"Show in Finder", @"New Request…", @"Close"]);
        if (r == NSAlertFirstButtonReturn)
            [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:was[@"dir"] isDirectory:YES]];
        if (r != NSAlertSecondButtonReturn) { gOpen = NO; return; }
    }
    ask(@"GET", [SITE stringByAppendingString:@"/kb/fwout/index.json"], nil,
        ^(NSInteger st, NSData *b, NSDictionary *j, NSString *e) {
        BOOL has = j[ids] != nil;
        NSString *s = [d.via hasPrefix:@"Vial"] ? @"This keyboard already runs Vial."
            : has ? @"There is a ready-made one for this model."
            : j ? @"None ready-made for this model. It can be made from QMK source."
            : @"Could not look for a ready-made one.";
        if ([was[@"state"] isEqual:@"failed"]) s = [s stringByAppendingFormat:@"\n\nLast request:  %@", was[@"text"]];
        NSModalResponse r =
            show(title,
            [s
            stringByAppendingString:@"\n\nNeeded: the QMK source of the keyboard. A compiled file (.bin, .hex, .uf2) alone cannot be converted."], has ? @[@"Open Keyboard Tool", @"Make from Source…", @"Cancel"] : @[@"Make from Source…", @"Cancel"]);
        if (has && r == NSAlertFirstButtonReturn) {
            gOpen = NO;
            keymap();
            return;
        }
        if (r != (has ? NSAlertSecondButtonReturn : NSAlertFirstButtonReturn)) {
            gOpen = NO;
            return;
        }
        findDef(d);
    });
}

#ifdef TESTKEYS
/* sends the files, waits for the result the way the menu does, saves it below out */
void firmwareTest(NSString *ids, NSString *src, NSString *fw, NSString *out) {
    gOut = out;
    [NSFileManager.defaultManager createDirectoryAtPath:out withIntermediateDirectories:YES attributes:nil error:nil];
    firmwareStart(out);
    __block int st = 0;
    __block NSString *was = @"";
    NSDate *t0 = NSDate.date;
    void (^say)(NSString *) = ^(NSString *s) {
        if (![s isEqual:was]) {
            was = s;
            printf("%3.0fs %s\n", -t0.timeIntervalSinceNow, s.UTF8String);
            fflush(stdout);
        }
    };
    sendJob(ids, [ids substringFromIndex:4].uppercaseString, src, fw.length > 1 ? fw : nil, nil, say,
        ^(NSString *token, NSString *err) {
        if (err) { say([@"not sent: " stringByAppendingString:err]); st = 2; }
        else { jobAdd(token, ids, @"Test/board"); st = 1; }
    });
    while (st != 2 && -t0.timeIntervalSinceNow < 200) {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.2]];
        if (st == 1) {
            NSDictionary *j = jobOf(ids);
            say([NSString stringWithFormat:@"%@ | %@ | %@", j[@"state"], j[@"text"], j[@"dir"]]);
            if (![j[@"state"] isEqual:@"open"]) {
                [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2]];
                st = 2;
            }
        }
    }
}
#endif
