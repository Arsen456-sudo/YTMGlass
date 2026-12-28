#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface YTMGlassRootOptionsController : UIViewController
@end

FOUNDATION_EXPORT UINavigationController *YTMGlassMakeSettingsNavigationController(void);
// The Quick Setup page on its own, as a sheet, for first launch.
FOUNDATION_EXPORT UINavigationController *_Nullable YTMGlassMakeSetupNavigationController(void);
FOUNDATION_EXPORT void YTMGlassApplyAppearance(UIViewController *controller);
FOUNDATION_EXPORT UIViewController *YTMGlassMakeDownloadLogController(void);
FOUNDATION_EXPORT NSString *YTMGlassDeviceInformationText(void);
FOUNDATION_EXPORT BOOL YTMGlassOwnsNavigationController(
    UINavigationController *_Nullable navigation);

NS_ASSUME_NONNULL_END
