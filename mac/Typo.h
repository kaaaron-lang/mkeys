#import <Cocoa/Cocoa.h>

extern CFMachPortRef gTap;      // set while typo repair is on
extern int gTypoWhy;
BOOL typoStart(void);
void typoStop(void);
void wordReset(void);      // forget the word being typed
BOOL autoFix(void);

/* Shortcut. mods: 1 ctrl, 2 opt, 4 shift, 8 cmd */
extern int gHotMods, gHotKey;
extern BOOL gCapturing;      // the shortcut window is open
void hotLoad(void);
NSString *hotBad(int mods, int kc);      // why it cannot be used, or nil
NSString *hotName(int mods, int kc);
