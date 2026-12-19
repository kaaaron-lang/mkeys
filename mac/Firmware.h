#import "Device.h"

/* Vial firmware from QMK source, built on this Mac by Resources/vialgen.py. Nothing is uploaded or flashed. */
void firmwareOpen(Device *d, void (^keymap)(void));      // keymap: opens the keyboard tool
#ifdef TESTKEYS
void firmwareTest(NSString *ids, NSString *src, NSString *out);
#endif
