#import "Store.h"
#import "Account.h"
#import "Format.h"

/* data.tsv, tab separated, same layout as Windows:
   S setting value / D keyboard / C keyboard day presses / T keyboard day seconds */

NSMutableDictionary<NSString *, Device *> *gDevices;
NSMutableDictionary<NSString *, Device *> *gPending;
NSMutableDictionary<NSString *, NSString *> *gSettings;
BOOL gDirty, gNoSave;

NSArray<Device *> *shownDevices(void) {
    accountLink();
    return gAll && gFar.count ? [gDevices.allValues arrayByAddingObjectsFromArray:gFar.allValues]
        : gDevices.allValues;
}

Device *findDevice(NSString *key) { return gDevices[key] ?: (gAll ? gFar[key] : nil); }
NSString *settingGet(NSString *k) { return gSettings[k] ?: @""; }

void settingPut(NSString *k, NSString *v) {
    gSettings[k] = v;
    gDirty = YES;
    storeSave();
}

NSString *dataPath(void) {
    NSString *dir = [[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask,
        YES).firstObject stringByAppendingPathComponent:@"Mkeys"] copy];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *now = [dir stringByAppendingPathComponent:@"data.tsv"];
    static BOOL moved;
    if (!moved) {
        moved = YES;      // pre-1.6 name was "Mholic Keys": migrate its data
        NSString *was = [[[dir stringByDeletingLastPathComponent]
            stringByAppendingPathComponent:[@"Mholic" stringByAppendingString:@"Keys"]]
            stringByAppendingPathComponent:@"data.tsv"];
        if (![NSFileManager.defaultManager fileExistsAtPath:now]
                && [NSFileManager.defaultManager fileExistsAtPath:was])
            [NSFileManager.defaultManager copyItemAtPath:was toPath:now error:nil];
    }
    return now;
}

void storeLoad(void) {
    gDevices = [NSMutableDictionary dictionary];
    gPending = [NSMutableDictionary dictionary];
    gSettings = [NSMutableDictionary dictionary];
    NSString *all = [NSString stringWithContentsOfFile:dataPath() encoding:NSUTF8StringEncoding error:nil];
    if (!all) return;
    for (NSString *line in [all componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *f = [line componentsSeparatedByString:@"\t"];
        if ([f[0] isEqualToString:@"D"] && f.count >= 12) {
            Device *d = [Device new];
            d.key = f[1];
            d.vid = f[2];
            d.pid = f[3];
            d.serial = f[4];
            d.product = f[5];
            d.maker = f[6];
            d.fw = f[7];
            d.via = f[8];
            d.name = f[9];
            d.first = f[10];
            d.last = f[11];
            gDevices[d.key] = d;
        } else if ([f[0] isEqualToString:@"C"] && f.count >= 4) {
            Device *d = gDevices[f[1]];
            int day = f[2].intValue, n = f[3].intValue;
            if (d && day > 0 && n > 0) d.days[@(day)] = @(n);
        } else if ([f[0] isEqualToString:@"T"] && f.count >= 4) {
            Device *d = gDevices[f[1]];
            int day = f[2].intValue, n = f[3].intValue;
            if (d && day > 0 && n > 0) d.secs[@(day)] = @(n);
        } else if ([f[0] isEqualToString:@"S"] && f.count >= 3) gSettings[f[1]] = f[2];
    }
}

void storeSave(void) {
    if (!gDirty || gNoSave) return;
    NSMutableString *b = [NSMutableString string];
    [gSettings enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v,
        BOOL *stop) { [b appendFormat:@"S\t%@\t%@\n", k, clean(v)]; }];
    for (Device *d in gDevices.allValues) {
        [b appendFormat:@"D\t%@\t%@\t%@\t%@\t%@\t%@\t%@\t%@\t%@\t%@\t%@\n", d.key, d.vid, d.pid, clean(d.serial),
            clean(d.product), clean(d.maker), clean(d.fw), clean(d.via), clean(d.name), d.first, d.last];
        for (NSNumber *day in [d.days.allKeys sortedArrayUsingSelector:@selector(compare:)])
            [b appendFormat:@"C\t%@\t%@\t%@\n", d.key, day, d.days[day]];
        for (NSNumber *day in [d.secs.allKeys sortedArrayUsingSelector:@selector(compare:)])
            [b appendFormat:@"T\t%@\t%@\t%@\n", d.key, day, d.secs[day]];
    }
    if ([b writeToFile:dataPath() atomically:YES encoding:NSUTF8StringEncoding error:nil]) gDirty = NO;      // atomic write
}
