#import <Cocoa/Cocoa.h>

@interface Device : NSObject
@property NSString *key, *vid, *pid, *serial, *product, *maker, *fw, *via, *name, *first, *last;
@property NSMutableDictionary<NSNumber *, NSNumber *> *days, *secs;      // yyyymmdd -> key presses / seconds connected
@property NSMutableDictionary<NSNumber *, NSNumber *> *odays, *osecs;    // same, from the account's other computers; nil without one
@property BOOL online, viaOnline, elsewhere;                             // elsewhere: known only from another computer
- (NSString *)title;
- (long long)up;
- (long long)sumFrom:(int)day;
- (long long)keysOn:(int)day;
- (long long)secsOn:(int)day;
@end

extern NSMutableDictionary<NSString *, Device *> *gDevices, *gFar; extern BOOL gAll;      // gAll NO: this computer only
NSArray<Device *> *shownDevices(void);
Device *findDevice(NSString *key);
NSString *settingGet(NSString *k);
void settingPut(NSString *k, NSString *v);
void usageChanged(void);      // redraw open windows
