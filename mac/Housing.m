// Name, forget, and telling apart keyboards built on the same board.
#import "App.h"
#import "Format.h"
#import "Keyboards.h"
#import "Store.h"

static void rekey(Device *d, NSString *key) {
    if (gDevices[key] || [d.key isEqualToString:key]) return;
    NSString *old = d.key;
    [gDevices removeObjectForKey:old];
    [gPending removeObjectForKey:old];
    d.key = key;
    gDevices[key] = d;
    for (NSValue *o in gByDev.allKeys)
        if ([gByDev[o] isEqualToString:old]) gByDev[o] = key;
    gDirty = YES;
}

@implementation App (Housing)

- (void)rename:(NSMenuItem *)s {
    Device *d = s.representedObject;
    NSAlert *a = [NSAlert new];
    a.messageText = @"Name this keyboard";
    a.informativeText = [NSString stringWithFormat:@"%@  %@:%@", d.product, d.vid, d.pid];
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
    f.stringValue = d.name; f.placeholderString = d.product;
    a.accessoryView = f;
    [a addButtonWithTitle:@"Save"];
    [a addButtonWithTitle:@"Cancel"];
    a.window.initialFirstResponder = f;
    [NSApp activateIgnoringOtherApps:YES];
    if ([a runModal] == NSAlertFirstButtonReturn) {
        d.name = clean(f.stringValue);
        gDirty = YES;
        storeSave();
    }
}

- (void)forget:(NSMenuItem *)s {
    Device *d = s.representedObject;
    NSAlert *a = [NSAlert new];
    a.messageText = [NSString stringWithFormat:@"Forget “%@” and its counts?", d.title];
    [a addButtonWithTitle:@"Forget"];
    [a addButtonWithTitle:@"Cancel"];
    [NSApp activateIgnoringOtherApps:YES];
    if ([a runModal] != NSAlertFirstButtonReturn) return;
    [gDevices removeObjectForKey:d.key];
    d.days = [NSMutableDictionary dictionary];
    d.name = @"";
    gPending[d.key] = d;
    gDirty = YES;
    storeSave();      // reappears if it types again
}

- (void)splitAsk:(NSMenuItem *)s {
    Device *d = s.representedObject;
    NSString *b = baseOf(d.key);
    BOOL tagOnly = [gSettings[[@"split:" stringByAppendingString:b]] isEqualToString:@"tag"];
    NSAlert *a = [NSAlert new];
    a.messageText = @"Record name on keyboard";      // nothing written until confirmed
    a.informativeText =
        [NSString
        stringWithFormat:@"For two or more keyboards built on the same board. Without this they look identical to the computer and share one name and one count.\n\nThis writes to the keyboard's VIA / Vial memory: an 11-byte ID goes into the last macro slot of the keyboard plugged in now. That slot must be empty; nothing else is changed. Vial: unlock first. The name you type stays on this computer.%@", tagOnly ? @"" : @"\n\nSwitch by hand instead: nothing is written. You pick which keyboard is plugged in from this menu."];
    [a addButtonWithTitle:@"Write to keyboard"];
    if (!tagOnly) [a addButtonWithTitle:@"Switch by hand instead"];
    [a addButtonWithTitle:@"Cancel"];
    [NSApp activateIgnoringOtherApps:YES];
    NSModalResponse r = [a runModal];
    if (r == NSAlertFirstButtonReturn) {
        gSettings[[@"split:" stringByAppendingString:b]] = @"tag";
        gDirty = YES;
        storeSave();
        [self tagWrite:s];
    } else if (r == NSAlertSecondButtonReturn && !tagOnly) {
        gSettings[[@"split:" stringByAppendingString:b]] = @"manual";
        if ([d.key isEqualToString:b]) {
            int n = 1;
            while (gDevices[[NSString stringWithFormat:@"%@#%d", b, n]]) n++;
            rekey(d, [NSString stringWithFormat:@"%@#%d", b, n]);
        }
        gSettings[[@"cur:" stringByAppendingString:b]] = d.key;
        gDirty = YES;
        reassign();
        storeSave();
    }
}

// "off", not empty: an existing ID must not re-enable it
- (void)splitOff:(NSMenuItem *)s {
    NSString *b = baseOf([(Device *)s.representedObject key]);
    gSettings[[@"split:" stringByAppendingString:b]] = @"off";
    gSettings[[@"cur:" stringByAppendingString:b]] = @"";
    gDirty = YES;
    reassign();
    storeSave();
}

- (void)housingUse:(NSMenuItem *)s {
    Device *u = s.representedObject;
    gSettings[[@"cur:" stringByAppendingString:baseOf(u.key)]] = u.key;
    gDirty = YES;
    reassign();
    storeSave();
}

- (void)housingNew:(NSMenuItem *)s {
    Device *from = s.representedObject;
    NSString *b = baseOf(from.key);
    int n = 1;
    while (gDevices[[NSString stringWithFormat:@"%@#%d", b, n]]) n++;
    Device *d = [Device new];
    d.key = [NSString stringWithFormat:@"%@#%d", b, n];
    d.vid = from.vid; d.pid = from.pid; d.product = from.product; d.maker = from.maker;
    d.serial = from.serial;
    d.name = [NSString stringWithFormat:@"Housing %d", n];
    d.first = stamp();
    gDevices[d.key] = d;
    gSettings[[@"cur:" stringByAppendingString:b]] = d.key;
    gDirty = YES;
    reassign();
    storeSave();
    NSMenuItem *it = [NSMenuItem new];
    it.representedObject = d;
    [self rename:it];
}

/* Write an ID to the keyboard and move its record. */
- (void)tagWrite:(NSMenuItem *)s {
    Device *d = s.representedObject;
    NSString *b = baseOf(d.key);
    IOHIDDeviceRef via = NULL;
    for (NSValue *o in gByDev)
        if ([gByDev[o] isEqualToString:d.key] && gViaBuf[o]) via = (IOHIDDeviceRef)o.pointerValue;
    void (^say)(NSString *) = ^(NSString *t) {
        NSAlert *a = [NSAlert new];
        a.messageText = @"Could not write the ID"; a.informativeText = t;
        [NSApp activateIgnoringOtherApps:YES];
        [a runModal];
    };
    if (!via) { say(@"This keyboard is not connected, or has no VIA / Vial channel."); return; }
    tagStart(via, newTag(), ^(NSString *tag, NSString *err) {
        if (!tag.length) {
            NSString *e = err ?: @"The keyboard did not answer.";
            dispatch_async(dispatch_get_main_queue(), ^{ say(e); });
            return;
        }
        Device *cur = gDevices[b];
        if (cur) rekey(cur, [NSString stringWithFormat:@"%@#%@", b, tag]);
        // then ask for a name
        dispatch_async(dispatch_get_main_queue(), ^{
            storeSave();
            Device *now = gDevices[[NSString stringWithFormat:@"%@#%@", b, tag]];
            if (now && !now.name.length) {
                NSMenuItem *it = [NSMenuItem new];
                it.representedObject = now;
                [self rename:it];
            }
        });
    });
}
@end
