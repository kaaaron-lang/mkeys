#import "Device.h"

/* Keyboards and settings, kept in data.tsv. gDevices: Device.h */
extern NSMutableDictionary<NSString *, Device *> *gPending;      // plugged in, not saved yet
extern NSMutableDictionary<NSString *, NSString *> *gSettings;
extern BOOL gDirty, gNoSave;      // gNoSave: demo and test runs
NSString *dataPath(void);
void storeLoad(void);
void storeSave(void);      // writes only when gDirty
