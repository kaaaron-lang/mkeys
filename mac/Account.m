// Account client for mholic.com/api/mk.
// Sent: per keyboard and day the number of key presses and seconds connected, keyboard name, model, VID:PID,
// computer name.
// Serial numbers leave only inside a SHA-256. The token is kept in the login keychain.
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>
#import "Device.h"
#import "Account.h"
#import "Log.h"

NSMutableDictionary<NSString *, Device *> *gFar;
BOOL gAll = YES;

static NSString *const SERVICE = @"com.mholic.mkeys.account";
static NSString *gMail = @"", *gTok = @"", *gSeen = @"", *gNote = @"", *gDir;
static NSArray *gOthers;
static int gComputers;
static NSDate *gLast;
static BOOL gBusy, gAgain, gAsking;
// what the server has from this run
static NSMutableDictionary<NSString *, NSMutableDictionary<NSNumber *, NSString *> *> *gSent;
static NSSet *gLinked;

static BOOL on(void) { return gTok.length > 0; }
NSString *stringOf(id v) { return [v isKindOfClass:NSString.class] ? v : @""; }

static long long numberIn(id v) {
    return [v isKindOfClass:NSNumber.class] ? MAX(0, MIN((long long)INT_MAX, [v longLongValue])) : 0;
}

static NSString *plain(id v) {
    NSString *s = [[stringOf(v) componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet]
        componentsJoinedByString:@" "];
    return s.length > 80 ? [s substringWithRange:[s rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 80)]]
        : s;
}

static BOOL hexOf(NSString *s, NSUInteger n) {
    return s.length == n && [s rangeOfCharacterFromSet:[NSCharacterSet
        characterSetWithCharactersInString:@"0123456789abcdefABCDEF"].invertedSet].location == NSNotFound;
}

static NSString *hex(const unsigned char *b, int n) {
    NSMutableString *s = [NSMutableString string];
    for (int i = 0; i < n; i++) [s appendFormat:@"%02x", b[i]];
    return s;
}

#pragma mark - keychain

static NSMutableDictionary *item(void) {
    return [@{ (id)kSecClass: (id)kSecClassGenericPassword, (id)kSecAttrService: SERVICE,
        (id)kSecAttrAccount: @"session" } mutableCopy];
}

static BOOL keySave(NSString *mail, NSString *tok) {
    NSData *d = [[NSString stringWithFormat:@"%@\n%@", mail, tok] dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableDictionary *q = item();
    q[(id)kSecValueData] = d; q[(id)kSecAttrLabel] = @"Mkeys account";
    q[(id)kSecAttrSynchronizable] = @NO;
    OSStatus r = SecItemAdd((CFDictionaryRef)q, NULL);
    if (r == errSecDuplicateItem)
        r = SecItemUpdate((CFDictionaryRef)item(), (CFDictionaryRef)@{ (id)kSecValueData: d });
    if (r != errSecSuccess) {
        logLine([NSString stringWithFormat:@"account: keychain %d", (int)r]);
        return NO;
    }
    gMail = mail; gTok = tok;
    return YES;
}

static void keyLoad(void) {
    NSMutableDictionary *q = item();
    q[(id)kSecReturnData] = @YES; q[(id)kSecMatchLimit] = (id)kSecMatchLimitOne;
    CFTypeRef out = NULL;
    if (SecItemCopyMatching((CFDictionaryRef)q, &out) != errSecSuccess) return;
    NSArray *f = [[[NSString alloc] initWithData:CFBridgingRelease(out) encoding:NSUTF8StringEncoding]
        componentsSeparatedByString:@"\n"];
    if (f.count == 2 && [f[1] hasPrefix:@"mk1_"]) { gMail = f[0]; gTok = f[1]; }
}

static void keyClear(void) { gMail = gTok = @""; SecItemDelete((CFDictionaryRef)item()); }

#pragma mark - requests

/* The address is fixed and https. Redirects are refused, so the token cannot be led elsewhere. */
@interface Net : NSObject <NSURLSessionTaskDelegate>
@end

@implementation Net
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r
        newRequest:(NSURLRequest *)q completionHandler:(void (^)(NSURLRequest *))h {
    h(nil);
}
@end

typedef void (^Reply)(NSInteger status, NSDictionary *data, NSString *err);      // err is nil when it worked

static void call(NSString *path, NSDictionary *body, NSString *tok, Reply then) {
    static NSURLSession *ses;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        c.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
        c.HTTPShouldSetCookies = NO; c.URLCache = nil;
        c.TLSMinimumSupportedProtocolVersion = tls_protocol_version_TLSv12;
        c.timeoutIntervalForRequest = 20; c.timeoutIntervalForResource = 60;
        ses = [NSURLSession sessionWithConfiguration:c delegate:[Net new] delegateQueue:nil];
    });
    NSString *base = @"https://mholic.com/api/mk";
#ifdef TESTKEYS
    if (getenv("MKEYS_API")) base = @(getenv("MKEYS_API"));
#endif
    NSMutableURLRequest *q = [NSMutableURLRequest
        requestWithURL:[NSURL URLWithString:[base stringByAppendingString:path]]];
    q.HTTPMethod = @"POST";
    q.HTTPBody = [NSJSONSerialization dataWithJSONObject:body ?: @{} options:0 error:nil];
    [q setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [q setValue:[@"Mkeys/" stringByAppendingString:[NSBundle.mainBundle
        objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0"] forHTTPHeaderField:@"User-Agent"];
    if (tok) [q setValue:[@"Bearer " stringByAppendingString:tok] forHTTPHeaderField:@"Authorization"];
    [[ses dataTaskWithRequest:q completionHandler:^(NSData *d, NSURLResponse *res, NSError *er) {
        NSInteger code = er ? 0 : [(NSHTTPURLResponse *)res statusCode];
        id j = d.length && d.length < (16 << 20) ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil]
            : nil;
        NSString *e = nil;
        if (![j isKindOfClass:NSDictionary.class]) j = nil;
        if (er) e = [NSString stringWithFormat:@"Could not reach mholic.com (%@)", er.localizedDescription];
        else if (code != 200) {
            e = plain(j[@"error"]);
            if (!e.length) e = [NSString stringWithFormat:@"The server answered %ld.", (long)code];
        } else if (!j) e = @"The server's answer could not be read.";
        dispatch_async(dispatch_get_main_queue(), ^{ then(code, j, e); });
    }] resume];
}

#pragma mark - counts

static NSString *install(void) {
    NSString *v = settingGet(@"install");
    if (hexOf(v, 32)) return v;
    unsigned char b[16];
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof b, b) != errSecSuccess) arc4random_buf(b, sizeof b);
    v = hex(b, 16);
    settingPut(@"install", v);
    return v;
}

/* Keyboard number in the account. Same as on Windows. "builtin" is a different keyboard on every computer. */
static NSString *numberOf(NSString *key, NSString *inst) {
    NSString *s = [@"mkeys-kb|" stringByAppendingString:key];
    if ([key hasPrefix:@"builtin"]) s = [NSString stringWithFormat:@"%@|%@", s, inst];
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, h);
    return hex(h, 16);
}

static BOOL dayOk(int d) {
    if (d < 20200101) return NO;
    static NSCalendar *g;
    if (!g) {
        g = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        g.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    }
    NSDateComponents *c = [NSDateComponents new];
    c.year = d / 10000; c.month = d / 100 % 100; c.day = d % 100;
    if (![c isValidDateInCalendar:g]) return NO;
    return [[g dateFromComponents:c] timeIntervalSinceNow] <= 14 * 3600;
}

/* The other computers' counts go on the same keyboard if it is known here, else on one of their own. */
void accountLink(void) {
    NSSet *now = [NSSet setWithArray:gDevices.allKeys];
    if (gLinked && [gLinked isEqual:now]) return;
    gLinked = now;
    for (Device *d in gDevices.allValues) { d.odays = nil; d.osecs = nil; }
    if (!gFar) gFar = [NSMutableDictionary dictionary];
    [gFar removeAllObjects];
    if (!gOthers.count) return;
    NSString *inst = install();
    NSMutableDictionary<NSString *, Device *> *here = [NSMutableDictionary dictionary];
    for (Device *d in gDevices.allValues) here[numberOf(d.key, inst)] = d;
    for (NSDictionary *b in gOthers) {
        if (![b isKindOfClass:NSDictionary.class]) continue;
        NSString *k = stringOf(b[@"k"]), *vid = stringOf(b[@"vid"]), *pid = stringOf(b[@"pid"]);
        if (!hexOf(k, 32)) continue;
        if (!hexOf(vid, 4) || !hexOf(pid, 4)) vid = pid = @"";      // they go into a web address
        NSMutableDictionary *ds = [NSMutableDictionary dictionary], *ss = [NSMutableDictionary dictionary];
        if ([b[@"d"] isKindOfClass:NSArray.class])
            for (NSArray *r in b[@"d"]) {
                if (![r isKindOfClass:NSArray.class] || r.count != 3) continue;
                int day = (int)numberIn(r[0]);
                if (!dayOk(day)) continue;
                long long n = numberIn(r[1]), s = numberIn(r[2]);
                if (n) ds[@(day)] = @(n);
                if (s) ss[@(day)] = @(s);
            }
        Device *d = here[k];
        if (!d) {
            d = [Device new];
            d.key = [@"far:" stringByAppendingString:k];
            d.elsewhere = YES;
            d.name = plain(b[@"name"]);
            d.product = plain(b[@"product"]);
            d.vid = vid; d.pid = pid;
            if (!d.product.length)
                d.product = vid.length ? [NSString stringWithFormat:@"%@:%@", vid, pid] : @"Keyboard";
            gFar[d.key] = d;
        }
        d.odays = ds; d.osecs = ss;
    }
}

static NSString *cache(void) { return [gDir stringByAppendingPathComponent:@"others.json"]; }

static void relink(void) {
    gLinked = nil;
    accountLink();
    usageChanged();
}

static void signOutHere(void) {
    keyClear();
    gSeen = @""; gOthers = nil; gComputers = 0; gLast = nil;
    [gSent removeAllObjects];
    [NSFileManager.defaultManager removeItemAtPath:cache() error:nil];
    relink();
}

static void syncNow(void);
static void sendFrom(NSArray *keep, NSArray *boards, NSArray *ks, NSArray<NSArray *> *rows, NSUInteger at,
        NSString *tok, NSString *mark) {
    NSArray *part = [rows subarrayWithRange:NSMakeRange(at, MIN((NSUInteger)2500, rows.count - at))];
    NSUInteger end = at + part.count;
    call(@"/sync", @{ @"boards": boards, @"rows": part, @"seen": mark, @"keep": keep }, tok,
        ^(NSInteger st, NSDictionary *d, NSString *err) {
        if (![gTok isEqual:tok]) {
            gBusy = gAgain = NO;
            if (on()) syncNow();
            return;
        }      // signed out, or into another account, meanwhile
        if (st == 401) {
            gBusy = gAgain = NO;
            signOutHere();
            gNote = @"Signed out by the server.";
            return;
        }
        if (err) {
            gBusy = gAgain = NO; gNote = err;
            return;
        }
        for (NSArray *r in part) {
            NSString *k = ks[[r[0] intValue]];
            if (!gSent[k]) gSent[k] = [NSMutableDictionary dictionary];
            gSent[k][r[1]] = [NSString stringWithFormat:@"%@/%@", r[2], r[3]];
        }
        NSString *seen = stringOf(d[@"seen"]);
        if ([d[@"others"] isKindOfClass:NSArray.class]) {
            gOthers = d[@"others"];
            gComputers = (int)numberIn(d[@"computers"]);
            gSeen = seen;
            relink();
            [[NSJSONSerialization dataWithJSONObject:@{ @"seen": gSeen, @"computers": @(gComputers),
                @"others": gOthers } options:0 error:nil] writeToFile:cache() options:NSDataWritingAtomic error:nil];
        }
        if (end < rows.count) { sendFrom(keep, boards, ks, rows, end, tok, seen); return; }
        for (NSString *k in gSent.allKeys)
            if (![ks containsObject:k]) [gSent removeObjectForKey:k];
        gBusy = NO; gNote = @""; gLast = NSDate.date;
        if (gAgain) { gAgain = NO; syncNow(); }
    });
}

static void syncNow(void) {
    if (!on()) return;
    if (gBusy) { gAgain = YES; return; }
    gBusy = YES;
    NSMutableArray *keep = [NSMutableArray array];
    NSString *inst = install();
    NSMutableArray *boards = [NSMutableArray array], *ks = [NSMutableArray array], *rows = [NSMutableArray array];
    NSArray<Device *> *ds = [gDevices.allValues sortedArrayUsingComparator:^NSComparisonResult(Device *a, Device *b) {
        NSComparisonResult r = [b.last compare:a.last];
        return r ? r : [a.key compare:b.key];
    }];
    for (Device *d in ds) {
        if (!d.days.count && !d.secs.count) continue;
        NSString *k = numberOf(d.key, inst);
        if (keep.count < 1000) [keep addObject:k];
        if (ks.count >= 200) continue;      // the rest is named in keep, so the server does not take it for forgotten
        NSNumber *at = @(ks.count);
        [ks addObject:k];
        [boards addObject:@{ @"k": k, @"name": d.name, @"product": d.product, @"vid": d.vid, @"pid": d.pid }];
        NSMutableSet<NSNumber *> *days = [NSMutableSet setWithArray:d.days.allKeys];
        [days addObjectsFromArray:d.secs.allKeys];
        for (NSNumber *day in days) {
            if (!dayOk(day.intValue)) continue;
            NSNumber *n = @(MAX(0, MIN(5000000, d.days[day].intValue))),
                *s = @(MAX(0, MIN(90000, d.secs[day].intValue)));
            if ([gSent[k][day] isEqual:[NSString stringWithFormat:@"%@/%@", n, s]]) continue;
            [rows addObject:@[at, day, n, s]];
        }
    }
    sendFrom(keep, boards, ks, rows, 0, gTok, gSeen);
}

void accountSyncIfOld(void) {
    if (on() && !gBusy && (!gLast || -gLast.timeIntervalSinceNow > 60)) syncNow();
}

void accountStart(NSString *dir) {
    gDir = dir;
    gSent = [NSMutableDictionary dictionary];
    gAll = ![settingGet(@"scope") isEqualToString:@"here"];
    keyLoad();
    if (on()) {
        NSData *d = [NSData dataWithContentsOfFile:cache()];
        NSDictionary *j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        if ([j isKindOfClass:NSDictionary.class] && [j[@"others"] isKindOfClass:NSArray.class]) {
            gOthers = j[@"others"];
            gSeen = stringOf(j[@"seen"]);
            gComputers = (int)numberIn(j[@"computers"]);
        }
    }
    accountLink();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ syncNow(); });
    NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:600 repeats:YES block:^(NSTimer *x) { syncNow(); }];
    t.tolerance = 60;
    if (!NSApp.mainMenu) {
        // a menu-bar app has no Edit menu, so Cmd+V would not work in the fields
        NSMenu *m = [NSMenu new], *e = [[NSMenu alloc] initWithTitle:@"Edit"];
        [m addItemWithTitle:@"Edit" action:nil keyEquivalent:@""].submenu = e;
        [e addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
        [e addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
        [e addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
        [e addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
        NSApp.mainMenu = m;
    }
}

#pragma mark - windows

static NSModalResponse ask(NSAlert *a) {
    [NSApp activateIgnoringOtherApps:YES];
    return [a runModal];
}

static void tell(NSString *t, NSString *i) {
    NSAlert *a = [NSAlert new];
    a.messageText = t; a.informativeText = i ?: @"";
    ask(a);
}

static NSAlert *mailAlert(NSString *mail, NSString *name, NSString *err, NSTextField **fm, NSTextField **fn) {
    NSAlert *a = [NSAlert new];
    a.messageText = @"Mkeys account";
    a.informativeText =
        [NSString
        stringWithFormat:@"%@Adds up the usage of all your computers. Optional.\nA new address makes an account. No password: a code is sent by mail.\n\nSent to mholic.com: for each keyboard and day, the number of key presses and the time connected; keyboard name, model and VID:PID; the name below. Never which keys. The history on this computer is included.\n\nYour address is stored only as a keyed hash. You can delete everything at any time.", err.length ? [err stringByAppendingString:@"\n\n"] : @""];
    NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 280, 104)];
    NSTextField *f[2];
    for (int i = 0; i < 2; i++) {
        NSTextField *l = [NSTextField labelWithString:i ? @"Name of this computer" : @"Email"];
        l.font = [NSFont systemFontOfSize:11];
        l.textColor = NSColor.secondaryLabelColor;
        l.frame = NSMakeRect(0, i ? 30 : 84, 280, 16);
        [v addSubview:l];
        f[i] = [[NSTextField alloc] initWithFrame:NSMakeRect(0, i ? 4 : 58, 280, 24)];
        [v addSubview:f[i]];
    }
    f[0].placeholderString = @"you@example.com"; f[0].stringValue = mail; f[1].stringValue = name;
    f[0].nextKeyView = f[1];
    f[1].nextKeyView = f[0];
    a.accessoryView = v;
    [a addButtonWithTitle:@"Send Code"];
    [a addButtonWithTitle:@"Cancel"];
    a.window.initialFirstResponder = f[0];
    *fm = f[0];
    *fn = f[1];
    return a;
}

static NSAlert *codeAlert(NSString *mail, NSString *err, NSTextField **fc) {
    NSAlert *a = [NSAlert new];
    a.messageText = @"Enter the code";
    a.informativeText = [NSString stringWithFormat:@"%@An 8-digit code was sent to %@. It works for 10 minutes.",
        err.length ? [err stringByAppendingString:@"\n\n"] : @"", mail];
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 200, 32)];
    f.font = [NSFont monospacedDigitSystemFontOfSize:20 weight:NSFontWeightRegular];
    f.placeholderString = @"0000 0000";
    a.accessoryView = f;
    [a addButtonWithTitle:@"Sign In"];
    [a addButtonWithTitle:@"Cancel"];
    a.window.initialFirstResponder = f;
    *fc = f;
    return a;
}

static void askMail(NSString *mail, NSString *name, NSString *err);

static void askCode(NSString *flow, NSString *mail, NSString *name, NSString *err) {
    NSTextField *f;
    NSAlert *a = codeAlert(mail, err, &f);
    if (ask(a) != NSAlertFirstButtonReturn) { gAsking = NO; return; }
    call(@"/login/finish", @{ @"flow": flow, @"code": f.stringValue, @"install": install(), @"os": @"mac",
        @"name": name }, nil, ^(NSInteger st, NSDictionary *d, NSString *e) {
        if (e) { askCode(flow, mail, name, e); return; }
        NSString *tok = stringOf(d[@"token"]);
        gAsking = NO;
        if (!keySave(mail, tok)) {
            call(@"/logout", nil, tok, ^(NSInteger s, NSDictionary *x, NSString *y) { });
            tell(@"Could not sign in", @"The keychain did not accept the sign-in.");
            return;
        }
        gNote = @""; gSeen = @""; gOthers = nil;
        [gSent removeAllObjects];
        relink();
        syncNow();
        tell(@"Signed in", @"Usage is added up every ten minutes. See Account in the menu.");
    });
}

static void askMail(NSString *mail, NSString *name, NSString *err) {
    NSTextField *fm, *fn;
    NSAlert *a = mailAlert(mail, name, err, &fm, &fn);
    if (ask(a) != NSAlertFirstButtonReturn) { gAsking = NO; return; }
    NSString *m = [fm.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet],
        *n = plain(fn.stringValue);
    call(@"/login/start", @{ @"email": m }, nil, ^(NSInteger st, NSDictionary *d, NSString *e) {
        if (e) askMail(m, n, e);
        else askCode(stringOf(d[@"flow"]), m, n, @"");
    });
}

@interface AccountMenu : NSObject
@end

@implementation AccountMenu

- (void)signIn:(id)s {
    if (gAsking) return;
    gAsking = YES; gNote = @"";
    askMail(@"", NSHost.currentHost.localizedName ?: @"Mac", @"");
}

- (void)sync:(id)s { syncNow(); }

- (void)scope:(id)s {
    gAll = !gAll;
    settingPut(@"scope", gAll ? @"all" : @"here");
    usageChanged();
}

// works here without a connection too
- (void)signOut:(id)s {
    NSString *t = gTok;
    signOutHere();
    gNote = @"";
    call(@"/logout", nil, t, ^(NSInteger st, NSDictionary *d, NSString *e) { });
}

/* for requests that need the token: YES if it worked */
static BOOL done(NSInteger st, NSString *e) {
    if (!e) return YES;
    if (st == 401) { signOutHere(); e = @"This computer is signed out."; }
    tell(@"Mkeys account", e);
    return NO;
}

- (void)everywhere:(id)s {
    NSAlert *a = [NSAlert new];
    a.messageText = @"Sign out on every computer?";
    a.informativeText = @"This one included. Usage stays in the account.";
    [a addButtonWithTitle:@"Sign Out"];
    [a addButtonWithTitle:@"Cancel"];
    if (ask(a) == NSAlertFirstButtonReturn)
        call(@"/logout", @{ @"everywhere": @YES }, gTok,
            ^(NSInteger st, NSDictionary *d, NSString *e) { if (done(st, e)) signOutHere(); });
}

- (void)erase:(id)s {
    NSAlert *a = [NSAlert new];
    a.alertStyle = NSAlertStyleCritical;
    a.messageText = @"Delete this account and all usage stored on the server?";
    a.informativeText = @"This cannot be undone. The counts kept on each computer stay there.";
    [a addButtonWithTitle:@"Cancel"];
    [a addButtonWithTitle:@"Delete"];
    if (ask(a) == NSAlertSecondButtonReturn)
        call(@"/delete", @{ @"confirm": @"DELETE" }, gTok, ^(NSInteger st, NSDictionary *d, NSString *e) {
            if (done(st, e)) { signOutHere(); tell(@"The account was deleted.", nil); }
        });
}

- (void)computers:(id)s {
    call(@"/computers", nil, gTok, ^(NSInteger st, NSDictionary *d, NSString *e) {
        if (!done(st, e)) return;
        NSMutableString *l = [NSMutableString string];
        NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 28, 280, 26) pullsDown:NO];
        NSMutableArray *ids = [NSMutableArray array];
        if ([d[@"computers"] isKindOfClass:NSArray.class])
            for (NSDictionary *c in d[@"computers"]) {
                if (![c isKindOfClass:NSDictionary.class]) continue;
                BOOL here = [c[@"here"] isEqual:@YES];
                NSString *n = plain(c[@"name"]);
                [l appendFormat:@"%@  ·  %@  ·  %@%@\n", n, [c[@"os"] isEqual:@"mac"] ? @"macOS" : @"Windows",
                    here ? @"this computer" : [c[@"on"] isEqual:@YES] ? @"last seen " : @"signed out, last seen ",
                    here ? @"" : plain(c[@"last"])];
                if (!here) {
                    [p.menu addItem:[[NSMenuItem alloc] initWithTitle:n action:nil keyEquivalent:@""]];
                    [ids addObject:@(numberIn(c[@"id"]))];
                }
            }
        NSAlert *a = [NSAlert new];
        a.messageText = @"Computers"; a.informativeText = l;
        [a addButtonWithTitle:@"Close"];
        NSButton *u = [NSButton checkboxWithTitle:@"Also delete the usage it added" target:nil action:nil];
        u.frame = NSMakeRect(0, 0, 280, 20);
        if (ids.count) {
            NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 280, 56)];
            [v addSubview:p];
            [v addSubview:u];
            a.accessoryView = v;
            [a addButtonWithTitle:@"Remove"];
        }
        if (ask(a) != NSAlertSecondButtonReturn || p.indexOfSelectedItem < 0) return;
        call(@"/computers/remove", @{ @"id": ids[p.indexOfSelectedItem],
            @"usage": u.state == NSControlStateValueOn ? @YES : @NO }, gTok,
            ^(NSInteger st2, NSDictionary *d2, NSString *e2) { if (done(st2, e2)) syncNow(); });
    });
}
@end

void accountMenu(NSMenu *m) {
    static AccountMenu *t;
    if (!t) t = [AccountMenu new];
    NSMenuItem *(^add)(NSMenu *, NSString *, SEL) = ^(NSMenu *to, NSString *s, SEL a) {
        NSMenuItem *i = [to addItemWithTitle:s action:a keyEquivalent:@""];
        i.target = t; i.enabled = a != NULL;
        return i;
    };
    if (!on()) {
        add(m, gNote.length ? [NSString stringWithFormat:@"Account…  (%@)", gNote] : @"Account…",
            @selector(signIn:));
        return;
    }
    NSMenuItem *top = [m addItemWithTitle:@"Account" action:nil keyEquivalent:@""];
    NSMenu *s = [NSMenu new];
    s.autoenablesItems = NO;
    top.submenu = s;
    add(s, gMail, NULL);
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"HH:mm";
    add(s, gBusy ? @"Syncing…" : gNote.length ? [@"Not synced: " stringByAppendingString:gNote]
        : gLast ? [NSString stringWithFormat:@"Synced %@  ·  %d computer%@", [f stringFromDate:gLast], gComputers,
        gComputers == 1 ? @"" : @"s"] : @"Not synced yet", NULL);
    [s addItem:NSMenuItem.separatorItem];
    add(s, @"Sync Now", @selector(sync:)); add(s, @"Computers…", @selector(computers:));
    add(s, @"Show Usage from All Computers", @selector(scope:)).state = gAll ? NSControlStateValueOn
        : NSControlStateValueOff;
    [s addItem:NSMenuItem.separatorItem];
    add(s, @"Sign Out", @selector(signOut:));
    add(s, @"Sign Out Everywhere…", @selector(everywhere:));
    add(s, @"Delete Account…", @selector(erase:));
}

#ifdef TESTKEYS
/* Runs against MKEYS_API and writes what happened to dir/result.txt, the two windows to PNG. */
static NSMutableString *gOut;

static void waitFor(BOOL (^f)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:25];
    while (!f() && end.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
}

static void dump(NSString *what) {
    NSMutableArray *l = [NSMutableArray array];
    for (Device *d in shownDevices())
        [l addObject:[NSString stringWithFormat:@"%@%@=%lld/%lld", d.title, d.elsewhere ? @"(far)" : @"",
            [d sumFrom:0], d.up]];
    [gOut appendFormat:@"%@: %@ | note [%@] computers %d\n", what,
        [[l sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "], gNote, gComputers];
}

static void png(NSAlert *a, NSString *file) {
    [a layout];
    NSView *v = a.window.contentView;
    NSBitmapImageRep *r = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:r];
    [[r representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:NO];
}

void accountTest(NSString *dir) {
    gOut = [NSMutableString string];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    [gDevices removeAllObjects];
    settingPut(@"install", @"00112233445566778899aabbccddeeff");
    accountStart(dir);
    keyClear();
    NSArray *keys = @[@"4D48:0065:SER123", @"builtin"];
    for (NSString *k in keys) {
        Device *d = [Device new];
        d.key = k; d.product = @"Board";
        if (![k isEqual:@"builtin"]) { d.vid = @"4D48"; d.pid = @"0065"; }
        d.days[@20261218] = @100; d.secs[@20261218] = @60;
        gDevices[k] = d;
        [gOut appendFormat:@"number %@ %@\n", k, numberOf(k, install())];
    }
    {
        Device *d = [Device new];
        d.key = @"many"; d.product = @"Many";
        NSDate *t = [NSDate dateWithTimeIntervalSince1970:1609459200];
        NSDateFormatter *f = [NSDateFormatter new];
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        f.dateFormat = @"yyyyMMdd";
        for (int i = 0; i < 1900; i++)
            d.days[@([f stringFromDate:[t dateByAddingTimeInterval:i * 86400.0]].intValue)] = @1;
        d.days[@20210231] = @5;
        gDevices[d.key] = d;
    }
    __block NSString *flow = nil, *err = nil;
    __block BOOL fin = NO;
    call(@"/login/start", @{ @"email": @"mac@example.com" }, nil, ^(NSInteger st, NSDictionary *d, NSString *e) {
        flow = stringOf(d[@"flow"]);
        err = e; fin = YES;
    });
    waitFor(^{ return fin; });
    [gOut appendFormat:@"start flow %@ err %@\n", flow, err];
    fin = NO;
    call(@"/login/finish", @{ @"flow": flow ?: @"", @"code": @"1234 5678", @"install": install(), @"os": @"mac",
        @"name": @"Mac" }, nil, ^(NSInteger st, NSDictionary *d, NSString *e) {
        err = e;
        if (!e) [gOut appendFormat:@"keychain save %d\n", keySave(@"mac@example.com", stringOf(d[@"token"]))];
        fin = YES;
    });
    waitFor(^{ return fin; });
    [gOut appendFormat:@"finish err %@\n", err];
    NSString *t = gTok;
    gTok = gMail = @"";
    keyLoad();
    [gOut appendFormat:@"keychain read back %d %@\n", on() && [gTok isEqual:t], gMail];
    syncNow();
    waitFor(^{ return (BOOL)!gBusy; });
    dump(@"sync 1");
    syncNow();
    waitFor(^{ return (BOOL)!gBusy; });
    dump(@"sync 2");
    gAll = NO;
    dump(@"this computer only");
    gAll = YES;
    fin = NO;
    call(@"/redirect", nil, gTok, ^(NSInteger st, NSDictionary *d, NSString *e) {
        [gOut appendFormat:@"redirect -> %ld %@\n", (long)st, e];
        fin = YES;
    });
    waitFor(^{ return fin; });
    fin = NO;
    call(@"/kick", nil, gTok, ^(NSInteger st, NSDictionary *d, NSString *e) { fin = YES; });
    waitFor(^{ return fin; });
    syncNow();
    waitFor(^{ return (BOOL)!gBusy; });
    dump(@"after kick");
    keyLoad();
    [gOut appendFormat:@"signed in %d cache left %d\n", on(),
        [NSFileManager.defaultManager fileExistsAtPath:cache()]];
    NSTextField *a, *b;
    png(mailAlert(@"", @"Mac", @"", &a, &b), [dir stringByAppendingPathComponent:@"mail.png"]);
    png(codeAlert(@"you@example.com", @"Wrong or expired code.", &a),
        [dir stringByAppendingPathComponent:@"code.png"]);
    [gOut writeToFile:[dir stringByAppendingPathComponent:@"result.txt"] atomically:YES encoding:NSUTF8StringEncoding
        error:nil];
}
#endif
