#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
#define PS1PadView NSView
#else
#import <UIKit/UIKit.h>
#define PS1PadView UIView
#endif

NS_ASSUME_NONNULL_BEGIN
@interface PS1TouchPad : PS1PadView
@property(nonatomic,copy,nullable) void (^onInput)(uint16_t buttons, int16_t lx, int16_t ly, int16_t rx, int16_t ry);
@property(nonatomic,copy,nullable) void (^onMenu)(void);
@property(nonatomic) BOOL menuOnly;
@property(nonatomic) BOOL separatePanel;
- (void)resetTouches;
@end
NS_ASSUME_NONNULL_END
#undef PS1PadView
