#import <Cocoa/Cocoa.h>

/* loose: jamo left without a syllable. unsure: an input method may show it in another way */
typedef struct { int loose; BOOL unsure; } ComposeInfo;

/* What a two-set input method shows for these letter keys. */
NSString *compose(NSString *keys, ComposeInfo *info);
