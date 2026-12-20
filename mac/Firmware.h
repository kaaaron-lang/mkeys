#import "Device.h"

/* Vial firmware from QMK source. The files go to mholic.com, are converted there, and the result arrives in
   Downloads. Nothing is flashed. */
void firmwareStart(NSString *dir);      // dir: where data.tsv is. Goes on asking for requests still on their way
void firmwareOpen(Device *d, void (^keymap)(void));      // keymap: opens the keyboard tool
#ifdef TESTKEYS
void firmwareTest(NSString *ids, NSString *src, NSString *fw, NSString *out);
#endif
