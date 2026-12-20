#import <Cocoa/Cocoa.h>

@interface App : NSObject <NSApplicationDelegate, NSMenuDelegate>
@property NSStatusItem *item;
@property NSTimer *timer;
@end

@interface App (Stats)      // Stats.m
- (void)openStats:(id)s;
@end

@interface App (Housing)      // Housing.m
- (void)rename:(NSMenuItem *)s;
- (void)forget:(NSMenuItem *)s;
- (void)splitAsk:(NSMenuItem *)s;
- (void)splitOff:(NSMenuItem *)s;
- (void)housingUse:(NSMenuItem *)s;
- (void)housingNew:(NSMenuItem *)s;
- (void)tagWrite:(NSMenuItem *)s;
@end

@interface App (Options)      // Options.m
- (void)askHot:(id)s;
- (void)toggleCount:(id)s;
- (void)toggleFx:(id)s;
- (void)toggleAuto:(id)s;
- (void)toggleTypo:(id)s;
- (void)toggleLogin:(id)s;
@end
