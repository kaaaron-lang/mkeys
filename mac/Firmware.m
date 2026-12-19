#import <Cocoa/Cocoa.h>
#import "Firmware.h"

void logLine(NSString *t);
static BOOL gOpen; static NSString *gTemp;
static void finish(void) { gOpen = NO; if (gTemp) [NSFileManager.defaultManager removeItemAtPath:gTemp error:nil]; gTemp = nil; }

static NSModalResponse show(NSString *t, NSString *i, NSArray<NSString *> *buttons) {
    NSAlert *a = [NSAlert new]; a.messageText = t; a.informativeText = i ?: @""; for (NSString *b in buttons) [a addButtonWithTitle:b];
    [NSApp activateIgnoringOtherApps:YES]; return [a runModal];
}
static void get(NSString *url, void (^then)(id json)) {
    NSMutableURLRequest *q = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
    [[NSURLSession.sharedSession dataTaskWithRequest:q completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        id j = !e && [(NSHTTPURLResponse *)r statusCode] == 200 && d.length < (16 << 20) ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ then(j); }); }] resume];
}

#pragma mark - the script

@interface GenRun : NSObject
@property NSTask *task; @property NSMutableData *rest; @property NSString *fail, *check; @property NSDictionary *info; @property BOOL done, stopped; @property (copy) void (^step)(NSString *); @property (copy) void (^end)(GenRun *);
@end
@implementation GenRun
- (void)line:(NSString *)l {
    if ([l hasPrefix:@"@step "]) { if (self.step) self.step([l substringFromIndex:6]); }
    else if ([l hasPrefix:@"@fail "]) self.fail = [l substringFromIndex:6]; else if ([l hasPrefix:@"@done "]) self.done = YES; else if ([l hasPrefix:@"@check "]) self.check = [l substringFromIndex:7];
    else if ([l hasPrefix:@"@info "]) { id j = [NSJSONSerialization JSONObjectWithData:[[l substringFromIndex:6] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil]; if ([j isKindOfClass:NSDictionary.class]) self.info = j; }
}
- (void)feed:(NSData *)d {
    [self.rest appendData:d]; const char *b = self.rest.bytes; NSUInteger from = 0;
    for (NSUInteger i = 0; i < self.rest.length; i++) if (b[i] == '\n') { NSString *l = [[NSString alloc] initWithBytes:b + from length:i - from encoding:NSUTF8StringEncoding]; from = i + 1; if (l) [self line:l]; b = self.rest.bytes; }
    [self.rest replaceBytesInRange:NSMakeRange(0, from) withBytes:NULL length:0];
}
- (void)stop { self.stopped = YES; [[self.task.standardInput fileHandleForWriting] closeFile]; }      // the script sees this, stops the build and cleans up
@end
/* args: check | setup | build ...   end is called on the main thread */
static GenRun *gen(NSArray<NSString *> *args, void (^step)(NSString *), void (^end)(GenRun *)) {
    GenRun *g = [GenRun new]; g.rest = [NSMutableData data]; g.step = step; g.end = end; NSTask *t = [NSTask new]; g.task = t;
    t.launchPath = @"/usr/bin/python3"; t.arguments = [@[@"-I", @"-u", [NSBundle.mainBundle pathForResource:@"vialgen" ofType:@"py"], @"--watch"] arrayByAddingObjectsFromArray:args];
    t.standardInput = [NSPipe pipe]; NSPipe *o = [NSPipe pipe]; t.standardOutput = o; t.standardError = NSFileHandle.fileHandleWithNullDevice;
    @try { [t launch]; } @catch (NSException *e) { g.fail = @"Python could not be started."; dispatch_async(dispatch_get_main_queue(), ^{ end(g); }); return g; }
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        for (;;) { NSData *d = o.fileHandleForReading.availableData; if (!d.length) break; dispatch_sync(dispatch_get_main_queue(), ^{ [g feed:d]; }); }
        [t waitUntilExit]; dispatch_async(dispatch_get_main_queue(), ^{ g.end(g); g.end = nil; g.step = nil; }); });
    return g;
}

#pragma mark - progress panel

@interface GenPanel : NSObject
@property NSPanel *win; @property NSTextField *text; @property GenRun *run;
@end
@implementation GenPanel
- (instancetype)initWithTitle:(NSString *)t {
    if ((self = [super init])) {
        _win = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 380, 112) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO]; _win.title = t; _win.releasedWhenClosed = NO; _win.hidesOnDeactivate = NO;
        _text = [NSTextField labelWithString:@"Starting…"]; _text.frame = NSMakeRect(20, 78, 340, 18); _text.lineBreakMode = NSLineBreakByTruncatingTail; [_win.contentView addSubview:_text];
        NSProgressIndicator *p = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(20, 52, 340, 16)]; p.indeterminate = YES; [p startAnimation:nil]; [_win.contentView addSubview:p];
        NSButton *b = [NSButton buttonWithTitle:@"Stop" target:self action:@selector(stop:)]; b.frame = NSMakeRect(280, 12, 84, 30); [_win.contentView addSubview:b]; [_win center]; [NSApp activateIgnoringOtherApps:YES]; [_win makeKeyAndOrderFront:nil];
    }
    return self;
}
- (void)stop:(id)s { self.text.stringValue = @"Stopping…"; [self.run stop]; }
@end
static void work(NSString *title, NSArray *args, void (^ok)(GenRun *)) {
    GenPanel *p = [[GenPanel alloc] initWithTitle:title];
    p.run = gen(args, ^(NSString *s) { p.text.stringValue = [s stringByAppendingString:@"…"]; }, ^(GenRun *g) {
        [p.win close]; p.run = nil; if (g.done && !g.fail) { ok(g); return; }
        finish(); if (!g.stopped) show(@"Vial firmware", g.fail ?: @"The build tools stopped.", @[@"OK"]); });
}

#pragma mark - steps

static NSString *pick(NSString *msg, BOOL dirs, NSArray *types) {
    NSOpenPanel *o = [NSOpenPanel openPanel]; o.message = msg; o.canChooseDirectories = dirs; o.canChooseFiles = YES; o.allowsMultipleSelection = NO;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    o.allowedFileTypes = types;
#pragma clang diagnostic pop
    [NSApp activateIgnoringOtherApps:YES]; return [o runModal] == NSModalResponseOK ? o.URL.path : nil;
}
static void build(Device *d, NSString *src, NSString *def) {
    NSDateFormatter *f = [NSDateFormatter new]; f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; f.dateFormat = @"yyyy-MM-dd HHmmss";
    NSString *nm = [[d.title componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:"]] componentsJoinedByString:@"_"];
    NSString *out = [[[NSSearchPathForDirectoriesInDomains(NSDownloadsDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Mkeys firmware"] stringByAppendingPathComponent:[NSString stringWithFormat:@"%@ %@", nm, [f stringFromDate:NSDate.date]]] copy];
    NSMutableArray *a = [@[@"build", [d.vid stringByAppendingString:d.pid].lowercaseString, src, out] mutableCopy]; if (def) [a addObject:def];
    work([@"Vial firmware — " stringByAppendingString:d.title], a, ^(GenRun *g) {
        finish();
        BOOL small = [g.info[@"reduced"] isEqual:@YES];
        if (show(@"The firmware is made", [NSString stringWithFormat:@"%@Not tested on a keyboard. A wrong file can stop a keyboard from working: keep the original firmware and know how to enter the bootloader. Nothing was flashed.", small ? [NSString stringWithFormat:@"Small chip: tap dance, combos, key overrides and QMK settings are left out%@.\n\n", [g.info[@"layers"] isKindOfClass:NSNumber.class] ? [NSString stringWithFormat:@", %@ layers", g.info[@"layers"]] : @""] : @""], @[@"Show in Finder", @"Close"]) == NSAlertFirstButtonReturn)
            [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:out isDirectory:YES]]; });
}
static void askSource(Device *d, NSString *def, NSString *defName) {
    NSString *src = pick(@"QMK source: the keyboard's folder, a whole qmk_firmware folder, or a .zip of one", YES, @[@"zip"]); if (!src) { finish(); return; }
    NSModalResponse r = show(@"Key positions", def ? [@"From mholic.com: " stringByAppendingString:defName] : @"No VIA definition is known. The key positions in the source are used.", @[@"Make Firmware", @"Choose VIA Definition…", @"Cancel"]);
    if (r == NSAlertThirdButtonReturn) { finish(); return; }
    if (r == NSAlertSecondButtonReturn) { def = pick(@"VIA definition of this keyboard", NO, @[@"json"]); if (!def) { finish(); return; } }
    build(d, src, def);
}
static void findDef(Device *d) {
    get([@"https://mholic.com/api/kb/defs/" stringByAppendingString:[d.vid stringByAppendingString:d.pid].lowercaseString], ^(id j) {
        NSDictionary *best = nil; if ([j isKindOfClass:NSDictionary.class] && [j[@"defs"] isKindOfClass:NSArray.class]) for (NSDictionary *x in j[@"defs"]) if ([x isKindOfClass:NSDictionary.class] && [x[@"def"] isKindOfClass:NSDictionary.class] && (!best || ([x[@"v"] isEqual:@"v3"] && ![best[@"v"] isEqual:@"v3"]))) best = x;
        NSString *f = nil, *n = @""; if (best) { f = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"mkeys-%@.json", NSUUID.UUID.UUIDString]]; if (![[NSJSONSerialization dataWithJSONObject:best[@"def"] options:0 error:nil] writeToFile:f atomically:YES]) f = nil; n = [best[@"name"] isKindOfClass:NSString.class] ? best[@"name"] : @""; }
        gTemp = f; askSource(d, f, n); });
}
static void tools(Device *d) {
    if (![NSFileManager.defaultManager fileExistsAtPath:@"/Library/Developer/CommandLineTools/usr/bin/make"] && ![NSFileManager.defaultManager fileExistsAtPath:@"/Applications/Xcode.app"]) {
        gOpen = NO; if (show(@"Apple's command line tools are needed", @"They contain git, make and Python. Install them, then choose this again.", @[@"Install…", @"Cancel"]) == NSAlertFirstButtonReturn) [NSTask launchedTaskWithLaunchPath:@"/usr/bin/xcode-select" arguments:@[@"--install"]];
        return; }
    gen(@[@"check"], nil, ^(GenRun *g) {
        id j = g.check ? [NSJSONSerialization JSONObjectWithData:[g.check dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil; NSArray *m = [j isKindOfClass:NSDictionary.class] ? j[@"missing"] : nil;
        if (!m || m.count) { gOpen = NO; show(@"Vial firmware", m ? [@"Missing: " stringByAppendingString:[m componentsJoinedByString:@", "]] : @"Python could not be started.", @[@"OK"]); return; }
        if ([j[@"ready"] isEqual:@YES]) { findDef(d); return; }
        if (show(@"Set up the build tools?", @"Once. About 250 MB to download, 3 GB on disk, in ~/.mkeys-build.", @[@"Set Up", @"Cancel"]) != NSAlertFirstButtonReturn) { gOpen = NO; return; }
        work(@"Build tools", @[@"setup"], ^(GenRun *x) { findDef(d); }); });
}
void firmwareOpen(Device *d, void (^keymap)(void)) {
    if (gOpen || !d.vid.length) return; gOpen = YES; NSString *idn = [d.vid stringByAppendingString:d.pid].lowercaseString;
    get(@"https://mholic.com/kb/fwout/index.json", ^(id j) {
        BOOL has = [j isKindOfClass:NSDictionary.class] && j[idn];
        NSString *s = [d.via hasPrefix:@"Vial"] ? @"This keyboard already runs Vial." : has ? @"There is a ready-made one for this model." : j ? @"None ready-made for this model. It can be made from QMK source." : @"Could not look for a ready-made one.";
        NSModalResponse r = show([@"Vial firmware — " stringByAppendingString:d.title], [s stringByAppendingString:@"\n\nMade on this Mac, with no network and no access to your files. A compiled file (.bin, .hex, .uf2) is not source and cannot be converted."], has ? @[@"Open Keyboard Tool", @"Make from Source…", @"Cancel"] : @[@"Make from Source…", @"Cancel"]);
        if (has && r == NSAlertFirstButtonReturn) { gOpen = NO; keymap(); return; }
        if (r != (has ? NSAlertSecondButtonReturn : NSAlertFirstButtonReturn)) { gOpen = NO; return; }
        tools(d); });
}

#ifdef TESTKEYS
void firmwareTest(NSString *ids, NSString *src, NSString *out) {
    __block BOOL fin; __block GenRun *g; NSMutableString *l = [NSMutableString string];
    for (NSArray *a in @[@[@"check"], @[@"setup"], @[@"build", ids, src, out]]) {
        fin = NO; NSDate *t = NSDate.date; g = gen(a, ^(NSString *s) { [l appendFormat:@"  %@\n", s]; }, ^(GenRun *x) { fin = YES; }); while (!fin) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.1]];
        [l appendFormat:@"%@: done %d fail %@ check %@ info %@ in %.0fs\n", a[0], g.done, g.fail, g.check, g.info, -t.timeIntervalSinceNow]; }
    fin = NO; g = gen(@[@"build", ids, src, out], ^(NSString *s) { if ([s hasPrefix:@"Building"]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [g stop]; }); }, ^(GenRun *x) { fin = YES; }); while (!fin) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.1]];
    [l appendFormat:@"stopped while building: done %d\n", g.done]; printf("%s", l.UTF8String);
}
#endif
