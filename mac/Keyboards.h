#import <Cocoa/Cocoa.h>
#import <IOKit/hid/IOHIDLib.h>

extern IOHIDManagerRef gHid;
extern BOOL gHidOpen;
extern BOOL gCount;
extern NSMutableDictionary<NSValue *, NSString *> *gByDev;
extern NSMutableDictionary<NSValue *, NSMutableData *> *gViaBuf;
void hidStart(void);
NSString *baseOf(NSString *key);      // key without the housing part
void reassign(void);      // after a change of "split:" or "cur:" settings
NSString *newTag(void);
void tagStart(IOHIDDeviceRef dev, NSString *write, void (^done)(NSString *tag, NSString *err));      // write nil: read only
