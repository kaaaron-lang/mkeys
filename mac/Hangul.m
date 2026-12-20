// Hangul, two-set layout. Same as win/Hangul.cs.
#import "Hangul.h"
#import <ctype.h>

static NSString *const LOW = @"ㅁㅠㅊㅇㄷㄹㅎㅗㅑㅓㅏㅣㅡㅜㅐㅔㅂㄱㄴㅅㅕㅍㅈㅌㅛㅋ";
static NSString *const CHO = @"ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ";
static NSString *const JUNG = @"ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ";
static NSString *const JONG = @" ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ";
static NSString *const VV = @"ㅗㅏㅘㅗㅐㅙㅗㅣㅚㅜㅓㅝㅜㅔㅞㅜㅣㅟㅡㅣㅢ";
static NSString *const CC = @"ㄱㅅㄳㄴㅈㄵㄴㅎㄶㄹㄱㄺㄹㅁㄻㄹㅂㄼㄹㅅㄽㄹㅌㄾㄹㅍㄿㄹㅎㅀㅂㅅㅄ";

static NSInteger idx(NSString *s, unichar c) {
    NSRange r = [s rangeOfString:[NSString stringWithCharacters:&c length:1]];
    return r.location == NSNotFound ? -1 : (NSInteger)r.location;
}

static unichar pairOf(NSString *t, unichar a, unichar b) {
    for (NSUInteger i = 0; i + 2 < t.length; i += 3)
        if ([t characterAtIndex:i] == a && [t characterAtIndex:i + 1] == b) return [t characterAtIndex:i + 2];
    return 0;
}

static unichar jamoOf(char key) {
    switch (key) {
        case 'Q': return 0x3143;
        case 'W': return 0x3149;
        case 'E': return 0x3138;
        case 'R': return 0x3132;
        case 'T': return 0x3146;
        case 'O': return 0x3152;
        case 'P': return 0x3156;
    }
    char c = (char)tolower(key);
    return (c >= 'a' && c <= 'z') ? [LOW characterAtIndex:(NSUInteger)(c - 'a')] : 0;
}

/* What a two-set input method shows for these letter keys. */
NSString *compose(NSString *keys, ComposeInfo *info) {
    NSMutableString *out = [NSMutableString string];
    __block unichar cho = 0, jung = 0, j1 = 0, j2 = 0;
    __block int loose = 0;
    BOOL unsure = NO;
    void (^flush)(void) = ^{
        if (cho && jung) {
            unichar jong = j2 ? pairOf(CC, j1, j2) : j1;
            NSInteger ji = jong ? idx(JONG, jong) : 0;
            if (ji < 0) ji = 0;
            unichar s = (unichar)(0xAC00 + (idx(CHO, cho) * 21 + idx(JUNG, jung)) * 28 + ji);
            [out appendString:[NSString stringWithCharacters:&s length:1]];
        } else if (cho) { [out appendString:[NSString stringWithCharacters:&cho length:1]]; loose++; }
        else if (jung) { [out appendString:[NSString stringWithCharacters:&jung length:1]]; loose++; }
        cho = jung = j1 = j2 = 0;
    };
    for (NSUInteger i = 0; i < keys.length; i++) {
        unichar k = [keys characterAtIndex:i];
        unichar j = k < 128 ? jamoOf((char)k) : 0;
        if (!j) {
            flush();
            [out appendString:[NSString stringWithCharacters:&k length:1]];
            continue;
        }
        BOOL vowel = idx(JUNG, j) >= 0;
        if (!vowel) {
            if (!cho && !jung) cho = j;
            else if (!jung) {
                if (pairOf(CC, cho, j)) unsure = YES;
                flush();
                cho = j;
            } else if (!cho) { flush(); cho = j; }
            else if (!j1) {
                if (idx(JONG, j) > 0) j1 = j;
                else { flush(); cho = j; }
            } else if (!j2 && pairOf(CC, j1, j)) j2 = j;
            else { flush(); cho = j; }
        } else {
            if (!cho && !jung) jung = j;
            else if (!cho) {
                if (pairOf(VV, jung, j)) unsure = YES;
                flush();
                jung = j;
            } else if (!jung) jung = j;
            else if (!j1) {
                unichar v = pairOf(VV, jung, j);
                if (v) jung = v;
                else { flush(); jung = j; }
            } else {
                unichar next;
                if (j2) { next = j2; j2 = 0; }
                else { next = j1; j1 = 0; }
                flush();
                cho = next; jung = j;
            }
        }
    }
    flush();
    if (info) { info->loose = loose; info->unsure = unsure; }
    return out;
}
