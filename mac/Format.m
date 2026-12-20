#import "Format.h"

NSString *clean(NSString *s) {
    if (!s) return @"";
    NSMutableString *b = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < ' ') c = ' ';
        [b appendString:[NSString stringWithCharacters:&c length:1]];
    }
    NSString *t = [b stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    return t.length > 80 ? [t substringToIndex:80] : t;
}

NSString *span(long long s) {
    if (s < 60) return s > 0 ? @"<1m" : @"0m";
    long long m = s / 60, h = m / 60, d = h / 24;
    return d > 0 ? [NSString stringWithFormat:@"%lldd %lldh", d, h % 24]
        : h > 0 ? [NSString stringWithFormat:@"%lldh %lldm", h, m % 60] : [NSString stringWithFormat:@"%lldm", m];
}

NSString *num(long long n) {
    return [NSNumberFormatter localizedStringFromNumber:@(n) numberStyle:NSNumberFormatterDecimalStyle];
}

int dayNum(NSDate *t) {
    static NSCalendar *g;
    if (!g) g = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    NSDateComponents *c = [g components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:t];
    return (int)(c.year * 10000 + c.month * 100 + c.day);
}

NSString *stamp(void) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HH:mm";
    return [f stringFromDate:NSDate.date];
}
