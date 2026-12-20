#import <Cocoa/Cocoa.h>

/* Level from experience: seconds connected plus one second per key press.
   Level 1 after 1 h, each next level one hour longer, from level 10 on 10 h each. Level 100 = 955 h. */
int levelNeed(int L);
int levelOf(long long secs);
NSString *levelBadge(int L);
NSColor *levelColor(int L);

/* The name of one keyboard, drawn by its level. Same tiers and movements as the Windows app (NameFx.cs, Motion.cs). */
@interface NameFx : NSObject
@property int motion;      // -1: letters stay put
- (instancetype)initWithSeed:(uint32_t)seed;

/* draws into the current (flipped) context; y is the top of the line. Returns the width used. */
- (CGFloat)draw:(NSString *)name font:(NSFont *)font x:(CGFloat)x y:(CGFloat)y maxW:(CGFloat)maxW level:(int)L
    online:(BOOL)online time:(double)t dt:(double)dt;
+ (BOOL)moves:(int)L;
+ (int)motionFor:(int)L;
+ (NSArray<NSString *> *)motionNames;
@end
