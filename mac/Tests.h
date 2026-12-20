#import <Cocoa/Cocoa.h>

/* MKEYS_SWITCH, MKEYS_TEST, MKEYS_TEST_HOT, MKEYS_BOUNCE_MS: test build only (-DTESTKEYS) */
#ifdef TESTKEYS
BOOL testsRun(void);      // YES: a test took over the launch
#define TENV(x) getenv(x)
#else
#define TENV(x) ((const char *)NULL)
#endif
