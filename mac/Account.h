#import <Cocoa/Cocoa.h>

/* Optional account: adds up the counts of every computer signed in to it. Nothing is sent before signing in. */
void accountStart(NSString *dir);      // dir: where data.tsv is
void accountMenu(NSMenu *m);      // adds the account items
void accountLink(void);      // call when keyboards were added, removed or renamed to another key
void accountSyncIfOld(void);
NSString *stringOf(id v);      // "" when a JSON value is not text
#ifdef TESTKEYS
void accountTest(NSString *dir);
#endif
