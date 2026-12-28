#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT UIViewController *YTMGlassMakeSettingsPage(NSString *pageID);
// Clear table and rows, so whatever is behind the page shows through.
FOUNDATION_EXPORT void YTMGlassSetSettingsPageClear(UIViewController *controller);
FOUNDATION_EXPORT NSArray<NSDictionary *> *YTMGlassSettingsMenu(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakePlayerControlsController(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeSponsorBlockController(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeTabBarOptionsController(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeOverlayOptionsController(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeStreamingOptionsController(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeNavigationOptionsController(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeShortsOptionsController(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeGlassOptionsController(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeMiscOptionsController(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeGestureOptionsController(void);
FOUNDATION_EXPORT void YTMGlassStartupDestinations(
    NSArray<NSString *> * _Nullable * _Nullable titles,
    NSArray<NSString *> * _Nullable * _Nullable values);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeStartupPickerController(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeWiFiQualityController(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeCellularQualityController(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeCreditsController(void);
FOUNDATION_EXPORT NSString *YTMGlassPickerSummary(NSString *key,
                                                NSArray<NSString *> *titles,
                                                NSArray *values,
                                                NSUInteger defaultIndex);
FOUNDATION_EXPORT void YTMGlassShowRestartNotice(UIViewController *controller);
FOUNDATION_EXPORT BOOL YTMGlassPreferenceNeedsRestart(NSString *key);
typedef void (^YTMGlassChoiceHandler)(NSUInteger index);
FOUNDATION_EXPORT void YTMGlassPresentSelectionMenu(UIViewController *presenter,
                                                  UIView *sourceView,
                                                  NSString *title,
                                                  NSArray<NSString *> *titles,
                                                  NSUInteger selectedIndex,
                                                  YTMGlassChoiceHandler handler);
FOUNDATION_EXPORT void YTMGlassPresentChoiceMenu(UIViewController *presenter,
                                               UIView *sourceView,
                                               NSString *title,
                                               NSArray<NSString *> *titles,
                                               NSArray *values,
                                               NSString *key,
                                               NSUInteger defaultIndex,
                                               YTMGlassChoiceHandler handler);

FOUNDATION_EXPORT NSArray<NSDictionary *> *YTMGlassAllPageDefinitions(void);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeSettingsResultsController(
    NSArray<NSArray<NSDictionary *> *> *sections,
    NSArray<NSString *> *sectionTitles);
FOUNDATION_EXPORT void YTMGlassUpdateSettingsResultsController(
    UIViewController *controller,
    NSArray<NSArray<NSDictionary *> *> *sections,
    NSArray<NSString *> *sectionTitles);

NS_ASSUME_NONNULL_END
