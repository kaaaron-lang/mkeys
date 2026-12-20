// Decides whether a word was typed in the wrong mode.
#import "Words.h"
#import "Hangul.h"
#import <ctype.h>
#import <zlib.h>

static NSSet<NSString *> *gWords;
static NSCharacterSet *gSyl;

BOOL typoLoad(void) {
    if (gWords) return YES;
    NSString *wp = [NSBundle.mainBundle pathForResource:@"words" ofType:@"gz"],
        *sp = [NSBundle.mainBundle pathForResource:@"syl" ofType:@"txt"];
    if (!wp || !sp) return NO;
    gzFile f = gzopen(wp.fileSystemRepresentation, "rb");
    if (!f) return NO;
    NSMutableSet *w = [NSMutableSet setWithCapacity:45000];
    char line[64];
    while (gzgets(f, line, sizeof line)) {
        size_t n = strlen(line);
        while (n && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = 0;
        if (n) [w addObject:[NSString stringWithUTF8String:line]];
    }
    gzclose(f);
    NSString *s = [NSString stringWithContentsOfFile:sp encoding:NSUTF8StringEncoding error:nil];
    if (!s) return NO;
    gWords = w;
    gSyl = [NSCharacterSet characterSetWithCharactersInString:s];
    return YES;
}

void typoUnload(void) { gWords = nil; gSyl = nil; }

static BOOL lettersOnly(NSString *k) {
    if (k.length < 2 || k.length > 40) return NO;
    for (NSUInteger i = 0; i < k.length; i++) {
        unichar c = [k characterAtIndex:i];
        if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))) return NO;
    }
    return YES;
}

static BOOL allCommon(NSString *t) {
    for (NSUInteger i = 0; i < t.length; i++)
        if (![gSyl characterIsMember:[t characterAtIndex:i]]) return NO;
    return YES;
}

/* typed in English, meant as Korean */
BOOL toKorean(NSString *keys) {
    if (!gWords || !lettersOnly(keys)) return NO;
    for (NSUInteger i = 0; i < keys.length; i++) {
        unichar c = [keys characterAtIndex:i];
        if (c >= 'A' && c <= 'Z' && !strchr("QWERTOP", (int)c)) return NO;
    }
    if ([gWords containsObject:keys.lowercaseString]) return NO;
    ComposeInfo ci;
    NSString *t = compose(keys, &ci);
    if (ci.loose > 0 || ci.unsure) return NO;
    return allCommon(t);
}

/* typed in Korean, meant as English */
BOOL toEnglish(NSString *keys) {
    if (!gWords || !lettersOnly(keys)) return NO;
    if (![gWords containsObject:keys.lowercaseString]) return NO;
    ComposeInfo ci;
    NSString *t = compose(keys, &ci);
    if (ci.unsure) return NO;
    if (ci.loose > 0) return YES;
    return !allCommon(t);
}
