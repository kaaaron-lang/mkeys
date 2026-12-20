// Menu switches and the shortcut window.
#import "App.h"
#import "Keyboards.h"
#import "Stats.h"
#import "Store.h"
#import "Typo.h"
#import <IOKit/hidsystem/IOHIDLib.h>
#import <ServiceManagement/ServiceManagement.h>

@implementation App (Options)

- (void)askHot:(id)s {
    NSAlert *a = [NSAlert new];
    a.messageText = @"Shortcut";
    a.informativeText = @"Press the new combination. It converts or undoes the last word.";
    NSTextField *f = [NSTextField labelWithString:hotName(gHotMods, gHotKey)];
    f.frame = NSMakeRect(0, 0, 260, 30);
    f.font = [NSFont systemFontOfSize:20 weight:NSFontWeightLight];
    a.accessoryView = f;
    [a addButtonWithTitle:@"Save"];
    [a addButtonWithTitle:@"Cancel"];
    [a addButtonWithTitle:@"Default"];
    __block int mods = gHotMods, kc = gHotKey;
    id mon = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        int m = ((e.modifierFlags & NSEventModifierFlagControl) ? 1 : 0)
            | ((e.modifierFlags & NSEventModifierFlagOption) ? 2 : 0)
            | ((e.modifierFlags & NSEventModifierFlagShift) ? 4 : 0)
            | ((e.modifierFlags & NSEventModifierFlagCommand) ? 8 : 0);
        if (!m && (e.keyCode == 36 || e.keyCode == 53 || e.keyCode == 76)) return e;      // Return/Esc still hit the buttons
        NSString *bad = hotBad(m, e.keyCode);
        if (bad)
            a.informativeText = [NSString stringWithFormat:@"Not accepted: %@. %@ Still %@.", hotName(m, e.keyCode),
                bad, hotName(mods, kc)];
        else {
            mods = m; kc = e.keyCode;
            f.stringValue = hotName(m, kc);
            a.informativeText = @"Press Save to keep it.";
        }
        a.buttons[0].enabled = !bad;      // invalid combo: disable Save
        return nil;
    }];
    gCapturing = YES;
    [NSApp activateIgnoringOtherApps:YES];
    NSModalResponse r = [a runModal];
    gCapturing = NO;
    [NSEvent removeMonitor:mon];
    if (r == NSAlertSecondButtonReturn) return;
    if (r == NSAlertThirdButtonReturn) { mods = 4; kc = 51; }
    gHotMods = mods; gHotKey = kc;
    gSettings[@"hotkey"] = [NSString stringWithFormat:@"%d:%d", mods, kc];
    gDirty = YES;
    storeSave();
}

/* Key counting: opt-in, explained when enabled. */
- (void)toggleCount:(id)s {
    if (!gCount) {
        NSAlert *a = [NSAlert new];
        a.messageText = @"Count key presses per keyboard?";
        a.informativeText =
            @"While this is on, Mkeys receives every key press so it can be counted. Only the number per keyboard and day is kept, not which key.\n\nmacOS will ask you to allow “Input Monitoring” for Mkeys.\n\nKeyboards without a VIA / Vial channel are listed only while this is on.";
        [a addButtonWithTitle:@"Turn on"];
        [a addButtonWithTitle:@"Cancel"];
        [NSApp activateIgnoringOtherApps:YES];
        if ([a runModal] != NSAlertFirstButtonReturn) return;
        gCount = YES;
        gSettings[@"count"] = @"1";
        if (@available(macOS 10.15, *)) IOHIDRequestAccess(kIOHIDRequestTypeListenEvent);
        if (gHid && !gHidOpen) gHidOpen = IOHIDManagerOpen(gHid, kIOHIDOptionsTypeNone) == kIOReturnSuccess;
    } else { gCount = NO; gSettings[@"count"] = @"0"; }      // devices stay open until restart; input is ignored
    gDirty = YES;
    storeSave();
}

- (void)toggleFx:(id)s {
    gFxOn = !gFxOn;
    gSettings[@"fx"] = gFxOn ? @"1" : @"0";
    gDirty = YES;
    storeSave();
    gStatsView.needsDisplay = YES;
}

- (void)toggleAuto:(id)s {
    gSettings[@"auto"] = autoFix() ? @"0" : @"1";
    gDirty = YES;
    storeSave();
}

- (void)toggleTypo:(id)s {
    if (gTap) { typoStop(); gSettings[@"typo"] = @"0"; }
    else if (typoStart()) gSettings[@"typo"] = @"1";
    else {
        NSAlert *a = [NSAlert new];
        if (gTypoWhy == 1) {
            a.messageText = @"The word lists are missing";
            a.informativeText = @"Install the app again from the .dmg.";
        } else {
            a.messageText = @"macOS has not allowed this copy yet";
            a.informativeText =
                @"System Settings › Privacy & Security › Accessibility.\n\nIf Mkeys is already listed and on, that entry belongs to an older copy of the app: select it, press – to remove it, then choose this menu item again and allow the new one.\n\nEvery update of this app needs that once (it is not signed by a registered developer).";
        }
        [NSApp activateIgnoringOtherApps:YES];
        [a runModal];
        if (gTypoWhy != 1)
            [NSWorkspace.sharedWorkspace openURL:[NSURL
                URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
    }
    gDirty = YES;
    storeSave();
}

- (void)toggleLogin:(id)s {
    if (@available(macOS 13.0, *)) {
        SMAppService *sv = SMAppService.mainAppService;
        NSError *e = nil;
        if (sv.status == SMAppServiceStatusEnabled) [sv unregisterAndReturnError:&e];
        else [sv registerAndReturnError:&e];
    }
}
@end
