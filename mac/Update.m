// Check for updates: latest GitHub release of kaaaron-lang/mkeys.
// The .dmg is used only if its SHA-256 is in the release notes and on mholic.com,
// and the app inside is signed with the same certificate as this one.
#import <Cocoa/Cocoa.h>
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>
#import <unistd.h>
#import "Update.h"
#import "Log.h"

static NSString *const API = @"https://api.github.com/repos/kaaaron-lang/mkeys/releases/latest";
static NSString *const PAGE = @"https://mholic.com/kb/app.html";
static NSString *const REL = @"https://github.com/kaaaron-lang/mkeys/releases";
static BOOL busy;

#ifdef TESTKEYS
static const char *fakeVer(void) { return getenv("MKEYS_FAKE_VER"); }
static BOOL autoYes(void) { return getenv("MKEYS_UPDATE_AUTO") != NULL; }
#else
static const char *fakeVer(void) { return NULL; }
static BOOL autoYes(void) { return NO; }
#endif

static NSString *myVer(void) {
    const char *f = fakeVer();
    return f ? @(f) : [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
}

static BOOL newer(NSString *a, NSString *b) { return [a compare:b options:NSNumericSearch] == NSOrderedDescending; }

static void say(NSString *msg, BOOL warn) {
    logLine([@"update: " stringByAppendingString:msg]);
    if (autoYes()) return;
    NSAlert *a = [NSAlert new];
    a.messageText = warn ? @"Mkeys update" : @"Mkeys";
    a.informativeText = msg;
    a.alertStyle = warn ? NSAlertStyleWarning : NSAlertStyleInformational;
    [NSApp activateIgnoringOtherApps:YES];
    [a runModal];
}

static NSData *fetchAt(NSString *url, NSString **err, NSURL **at) {
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60];
    [r setValue:[@"Mkeys/" stringByAppendingString:[NSBundle.mainBundle
        objectForInfoDictionaryKey:@"CFBundleShortVersionString"]] forHTTPHeaderField:@"User-Agent"];
    __block NSData *out = nil;
    __block NSString *e = nil;
    __block NSURL *final = nil;
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    [[NSURLSession.sharedSession dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *res, NSError *er) {
        NSInteger code = [(NSHTTPURLResponse *)res statusCode];
        if (er) e = er.localizedDescription;
        else if (code != 200) e = [NSString stringWithFormat:@"HTTP %ld", (long)code];
        else out = d;
        final = res.URL;
        dispatch_semaphore_signal(s);
    }] resume];
    dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
    if (err) *err = e;
    if (at) *at = final;
    return out;
}

static NSData *fetch(NSString *url, NSString **err) { return fetchAt(url, err, NULL); }

static NSString *sha256(NSData *d) {
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, h);
    NSMutableString *s = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [s appendFormat:@"%02x", h[i]];
    return s;
}

static int run(NSString *tool, NSArray *args, NSString **out) {
    NSTask *t = [NSTask new];
    t.launchPath = tool; t.arguments = args;
    NSPipe *p = [NSPipe pipe];
    t.standardOutput = p; t.standardError = p;
    @try {
        [t launch];
    } @catch (NSException *e) { return -1; }
    NSData *d = [p.fileHandleForReading readDataToEndOfFile];
    [t waitUntilExit];
    if (out) *out = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    return t.terminationStatus;
}

/* the new app must satisfy this app's own designated requirement (same identifier, same certificate) */
static BOOL sameSigner(NSString *app) {
    SecCodeRef me = NULL;
    SecStaticCodeRef mine = NULL, other = NULL;
    SecRequirementRef req = NULL;
    BOOL ok = NO;
    if (SecCodeCopySelf(kSecCSDefaultFlags, &me) == errSecSuccess
            && SecCodeCopyStaticCode(me, kSecCSDefaultFlags, &mine) == errSecSuccess
            && SecCodeCopyDesignatedRequirement(mine, kSecCSDefaultFlags, &req) == errSecSuccess
            && SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:app], kSecCSDefaultFlags,
            &other) == errSecSuccess)
        ok = SecStaticCodeCheckValidity(other, kSecCSCheckAllArchitectures | kSecCSStrictValidate
            | kSecCSCheckNestedCode, req) == errSecSuccess;
    if (me) CFRelease(me);
    if (mine) CFRelease(mine);
    if (other) CFRelease(other);
    if (req) CFRelease(req);
    return ok;
}

static void install(NSString *ver, NSString *name, NSString *url, NSString *want) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *err = nil, *mnt = nil, *dmg = nil, *tmp = nil;
        @try {
            if (!want) {
                err = [@"The release has no checksum for " stringByAppendingString:name];
                return;
            }
            NSString *e = nil;
            NSData *d = fetch(url, &e);
            if (!d) { err = [NSString stringWithFormat:@"Download failed (%@).", e]; return; }
            NSString *got = sha256(d);
            if (![got isEqualToString:want]) {
                err = @"Checksum does not match the release. Nothing was installed.";
                return;
            }
            NSData *pg = fetch(PAGE, &e);
            if (!pg) {
                err =
                    [NSString
                    stringWithFormat:@"Could not check the file against mholic.com (%@). Nothing was installed.", e];
                return;
            }
            NSString *page = [[NSString alloc] initWithData:pg encoding:NSUTF8StringEncoding];
            if (!page || [page rangeOfString:got options:NSCaseInsensitiveSearch].location == NSNotFound) {
                err = @"The file is not listed on mholic.com. Nothing was installed.";
                return;
            }
            tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"mkeys-update-"
                stringByAppendingString:NSUUID.UUID.UUIDString]];
            [NSFileManager.defaultManager createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil
                error:nil];
            dmg = [tmp stringByAppendingPathComponent:name];
            [d writeToFile:dmg atomically:YES];
            mnt = [tmp stringByAppendingPathComponent:@"mnt"];
            NSString *o = nil;
            if (run(@"/usr/bin/hdiutil", @[@"attach", @"-nobrowse", @"-readonly", @"-noautoopen", @"-mountpoint", mnt,
                    dmg], &o) != 0) {
                mnt = nil;
                err = [@"Could not open the disk image. " stringByAppendingString:o ?: @""];
                return;
            }
            NSString *src = [mnt stringByAppendingPathComponent:@"Mkeys.app"];
            NSString *sv = [[NSDictionary dictionaryWithContentsOfFile:[src
                stringByAppendingPathComponent:@"Contents/Info.plist"]] objectForKey:@"CFBundleShortVersionString"];
            if (![sv isEqualToString:ver]) {
                err = [NSString stringWithFormat:@"The disk image holds version %@, not %@.", sv, ver];
                return;
            }
            if (!sameSigner(src)) {
                err = @"The new app is not signed with the same certificate as this one. Nothing was installed.";
                return;
            }
            NSString *old = NSBundle.mainBundle.bundlePath, *dir = old.stringByDeletingLastPathComponent;
            if (access(dir.fileSystemRepresentation, W_OK) != 0) {
                err =
                    [NSString
                    stringWithFormat:@"Mkeys cannot write to %@. Opening the disk image instead: drag Mkeys to Applications.", dir];
                [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:dmg]];
                tmp = nil;
                return;
            }
            NSString *neu = [dir stringByAppendingPathComponent:@".Mkeys-new.app"],
                *bak = [dir stringByAppendingPathComponent:@".Mkeys-old.app"];
            [NSFileManager.defaultManager removeItemAtPath:neu error:nil];
            [NSFileManager.defaultManager removeItemAtPath:bak error:nil];
            if (run(@"/usr/bin/ditto", @[src, neu], &o) != 0) {
                err = [@"Copy failed. " stringByAppendingString:o ?: @""];
                return;
            }
            if (!sameSigner(neu)) {
                [NSFileManager.defaultManager removeItemAtPath:neu error:nil];
                err = @"The copied app failed the signature check. Nothing was installed.";
                return;
            }
            run(@"/usr/bin/hdiutil", @[@"detach", mnt, @"-quiet"], nil);
            mnt = nil;
            // after this process has quit: swap the bundles (put the old one back if the swap fails), start the
            // new one
            NSTask *t = [NSTask new];
            t.launchPath = @"/bin/sh";
            t.arguments =
                @[@"-c",
                @"while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; if mv \"$2\" \"$4\"; then if mv \"$3\" \"$2\"; then rm -rf \"$4\"; else mv \"$4\" \"$2\"; fi; fi; rm -rf \"$5\"; open \"$2\"", @"sh", [NSString stringWithFormat:@"%d", getpid()], old, neu, bak, tmp];
            [t launch];
            logLine([NSString stringWithFormat:@"update: installing %@ over %@", ver, old]);
            dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
        } @catch (NSException *x) {
            err = [NSString stringWithFormat:@"Update failed (%@).", x.reason];
        } @finally {
            if (mnt) run(@"/usr/bin/hdiutil", @[@"detach", mnt, @"-quiet", @"-force"], nil);
            if (err && tmp) [NSFileManager.defaultManager removeItemAtPath:tmp error:nil];
            if (err) {
                NSString *m = err;
                dispatch_async(dispatch_get_main_queue(), ^{ busy = NO; say(m, YES); });
            }
        }
    });
}

void updateCheck(void) {
    if (busy) return;
    busy = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *e = nil;
        NSData *d = fetch(API, &e);
        NSDictionary *r = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        NSString *ver = nil, *name = nil, *url = nil, *want = nil, *notes = @"";
        if (!d) {
            // the API is rate-limited per address (shared networks): read the release page instead
            NSURL *at = nil;
            NSString *e2 = nil;
            NSData *h = fetchAt([REL stringByAppendingString:@"/latest"], &e2, &at);
            NSString *html = h ? [[NSString alloc] initWithData:h encoding:NSUTF8StringEncoding] : nil;
            NSString *tag = at.lastPathComponent;
            NSRegularExpression *hx = [NSRegularExpression
                regularExpressionWithPattern:@"\\b([0-9a-f]{64})\\s+(Mkeys-(\\d+\\.\\d+\\.\\d+)\\.dmg)\\b" options:0
                error:nil];
            NSTextCheckingResult *m = html ? [hx firstMatchInString:html options:0 range:NSMakeRange(0, html.length)]
                : nil;
            if (m && [at.path containsString:@"/releases/tag/"]) {
                want = [html substringWithRange:[m rangeAtIndex:1]];
                name = [html substringWithRange:[m rangeAtIndex:2]];
                ver = [html substringWithRange:[m rangeAtIndex:3]];
                url = [NSString stringWithFormat:@"%@/download/%@/%@", REL, tag, name];
                d = h;
                logLine([NSString stringWithFormat:@"update: API %@, used the release page", e]);
            }
        }
        if ([r isKindOfClass:NSDictionary.class]) {
            NSRegularExpression *rx = [NSRegularExpression
                regularExpressionWithPattern:@"^Mkeys-(\\d+\\.\\d+\\.\\d+)\\.dmg$" options:0 error:nil];
            for (NSDictionary *a in r[@"assets"]) {
                NSString *n = a[@"name"];
                if (![n isKindOfClass:NSString.class]) continue;
                NSTextCheckingResult *m = [rx firstMatchInString:n options:0 range:NSMakeRange(0, n.length)];
                if (!m) continue;
                name = n;
                ver = [n substringWithRange:[m rangeAtIndex:1]];
                url = a[@"browser_download_url"];
            }
            NSString *body = [r[@"body"] isKindOfClass:NSString.class] ? r[@"body"] : @"";
            if (name) {
                NSRegularExpression *hx = [NSRegularExpression
                    regularExpressionWithPattern:[@"\\b([0-9a-f]{64})\\s+"
                    stringByAppendingString:[NSRegularExpression escapedPatternForString:name]] options:0 error:nil];
                NSTextCheckingResult *h = [hx firstMatchInString:body options:0 range:NSMakeRange(0, body.length)];
                if (h) want = [body substringWithRange:[h rangeAtIndex:1]];
            }
            NSRange cut = [body rangeOfString:@"SHA-256"];
            notes = [(cut.location != NSNotFound ? [body substringToIndex:cut.location] : body)
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!d) {
                busy = NO;
                say([NSString stringWithFormat:@"Could not reach GitHub (%@).", e], YES);
                return;
            }
            if (!ver) {
                busy = NO;
                say(@"No macOS file in the latest release.", YES);
                return;
            }
            if (!newer(ver, myVer())) {
                busy = NO;
                say([NSString stringWithFormat:@"Mkeys %@ is the latest version.", myVer()], NO);
                return;
            }
            logLine([NSString stringWithFormat:@"update: %@ available, have %@", ver, myVer()]);
            if (!autoYes()) {
                NSAlert *a = [NSAlert new];
                a.messageText = [NSString stringWithFormat:@"Mkeys %@ is available", ver];
                a.informativeText = [NSString stringWithFormat:@"You have %@.\n\n%@\n\nInstall now? Mkeys restarts.",
                    myVer(), notes];
                [a addButtonWithTitle:@"Install"];
                [a addButtonWithTitle:@"Later"];
                [NSApp activateIgnoringOtherApps:YES];
                if ([a runModal] != NSAlertFirstButtonReturn) { busy = NO; return; }
            }
            install(ver, name, url, want);
        });
    });
}
