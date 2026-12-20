#import <Cocoa/Cocoa.h>

int imeMode(void);      // 1 Korean (2-set), 0 Latin, -1 other
void switchTo(int korean, void (^done)(void));
void capsOff(void);
