#import <Cocoa/Cocoa.h>

@interface Device : NSObject
@property NSString *key, *vid, *pid, *serial, *product, *maker, *fw, *via, *name, *first, *last;
@property NSMutableDictionary<NSNumber *, NSNumber *> *days, *secs;      // yyyymmdd -> key presses / seconds connected
@property BOOL online, viaOnline;
- (NSString *)title;
@end

extern NSMutableDictionary<NSString *, Device *> *gDevices;
