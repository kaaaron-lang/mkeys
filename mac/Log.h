#import <Cocoa/Cocoa.h>

/* ~/Library/Logs/Mkeys.log */
void logStart(void);      // also installs the crash handlers
void logLine(NSString *t);
void onException(NSException *e);
