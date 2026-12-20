#import "Device.h"

@implementation Device

- (instancetype)init {
    if ((self = [super init])) {
        _key = _vid = _pid = _serial = _product = _maker = _fw = _via = _name = _first = _last = @"";
        _days = [NSMutableDictionary dictionary];
        _secs = [NSMutableDictionary dictionary];
    }
    return self;
}

- (NSString *)title {
    if (self.name.length) return self.name;
    NSRange h = [self.key rangeOfString:@"#"];
    NSString *b = self.product.length ? self.product
        : (h.location == NSNotFound ? self.key : [self.key substringToIndex:h.location]);
    return h.location == NSNotFound ? b : [NSString
        stringWithFormat:@"%@  #%@", b, [self.key substringFromIndex:h.location + 1]];
}

static long long total(NSDictionary<NSNumber *, NSNumber *> *a, int day) {
    __block long long n = 0;
    [a enumerateKeysAndObjectsUsingBlock:^(NSNumber *k, NSNumber *v,
        BOOL *stop) { if (k.intValue >= day) n += v.longLongValue; }];
    return n;
}

- (long long)up { return total(self.secs, 0) + (gAll ? total(self.osecs, 0) : 0); }

- (long long)keysOn:(int)day {
    return self.days[@(day)].longLongValue + (gAll ? self.odays[@(day)].longLongValue : 0);
}

- (long long)secsOn:(int)day {
    return self.secs[@(day)].longLongValue + (gAll ? self.osecs[@(day)].longLongValue : 0);
}

- (long long)sumFrom:(int)day { return total(self.days, day) + (gAll ? total(self.odays, day) : 0); }
@end
