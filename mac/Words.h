#import <Cocoa/Cocoa.h>

BOOL typoLoad(void);      // word lists from the app bundle
void typoUnload(void);
BOOL toKorean(NSString *keys);      // Latin on screen, meant Korean
BOOL toEnglish(NSString *keys);      // Korean on screen, meant English
