#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^YTMGlassOverlayConfigurator)(UIView *overlay, UIStackView *stack);

FOUNDATION_EXPORT void YTMGlassRegisterOverlayConfigurator(
    NSString *identifier,
    YTMGlassOverlayConfigurator configurator
);

FOUNDATION_EXPORT UIButton *YTMGlassOverlayButton(
    UIStackView *stack,
    NSString *identifier,
    NSString *symbolName,
    id target,
    SEL action
);

// A button's size changed (a new title): lay its row out again so the room
// made for it in YouTube's bars fits.
FOUNDATION_EXPORT void YTMGlassOverlayButtonResized(UIButton *_Nullable button);
FOUNDATION_EXPORT void YTMGlassFullscreenBarDidLayout(UIView *actions);
// The buttons placed in the fullscreen ⋯ menu, for the current player.
FOUNDATION_EXPORT NSArray<UIButton *> *YTMGlassOverlayMenuButtons(void);

// Draws a menu icon centered in a 24pt square, so sheet titles line up.
FOUNDATION_EXPORT UIImage *YTMGlassSheetIcon(UIImage *icon);

FOUNDATION_EXPORT void YTMGlassPresentNativeSheet(
    NSString *_Nullable title,
    NSString *_Nullable subtitle,
    UIView *_Nullable sourceView,
    NSArray<NSDictionary *> *actions
);

FOUNDATION_EXPORT id _Nullable YTMGlassMakeSheet(NSString *_Nullable title, NSString *_Nullable subtitle);
// Whether one of our sheets (YTMGlassShowSheet) is being presented right now: YouTube wraps it in
// its own controller, so the glass sheet asks this when it takes over. Ours never end in Cancel.
FOUNDATION_EXPORT BOOL YTMGlassOwnSheetPresenting(void);

FOUNDATION_EXPORT BOOL YTMGlassShowSheet(id _Nullable sheet, UIViewController *_Nullable presenter);

NS_ASSUME_NONNULL_END
