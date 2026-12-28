#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface YTMGlassDownloadsController : UIViewController
@property(nonatomic, assign) BOOL hidesSettingsButton;
// Inside another page (Music's Library): no "YTMGlass" title.
@property(nonatomic, assign) BOOL embedded;
@end

NS_ASSUME_NONNULL_END
