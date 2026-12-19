#import <Cocoa/Cocoa.h>

/* Usage over a chosen period: month calendar, totals, keyboards. */
void usageOpen(void);
void usageRedraw(void);
#ifdef TESTKEYS
void usageShots(NSString *dir);      // adds made-up keyboards and writes PNGs of the window
#endif
