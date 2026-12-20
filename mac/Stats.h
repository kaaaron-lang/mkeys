#import "Device.h"
#import "Fx.h"

/* Ranking of the keyboards and its window. */
@interface StatsView : NSView
@property int mode;      // 0 time connected, 1 keys 30 days, 2 keys all time
@property NSMutableDictionary<NSString *, NameFx *> *fx;
@property double lastT;
@property BOOL moving;
@property NSTimer *anim;
@end

extern StatsView *gStatsView;
extern BOOL gFxOn;
extern double gFxClock;
extern NSMutableDictionary<NSString *, NSNumber *> *gLab;
void statsRefresh(void);
