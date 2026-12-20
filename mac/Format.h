#import <Cocoa/Cocoa.h>

NSString *clean(NSString *s);      // one line, at most 80 characters
NSString *span(long long s);      // seconds as "2d 5h", "3h 10m", "<1m"
NSString *num(long long n);      // 12,345
int dayNum(NSDate *t);      // yyyymmdd, Gregorian
NSString *stamp(void);      // now, "yyyy-MM-dd HH:mm"
