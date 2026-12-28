#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT UIColor *YTMGlassAccentColor(void);
FOUNDATION_EXPORT NSBundle * _Nullable YTMGlassAssetsBundle(void);
FOUNDATION_EXPORT UIImage * _Nullable YTMGlassAssetImage(
    NSString *name,
    NSString * _Nullable fallbackSymbol
);
FOUNDATION_EXPORT UIImage * _Nullable YTMGlassYouTubeImage(
    NSArray<NSString *> *names,
    NSString * _Nullable fallbackSymbol
);
// A YouTube icon drawn from its icon type (YTIIcon), white, as a template.
FOUNDATION_EXPORT UIImage * _Nullable YTMGlassYouTubeIconImage(NSInteger iconType);
FOUNDATION_EXPORT UIImage * _Nullable YTMGlassGearImage(void);
FOUNDATION_EXPORT UIImage * _Nullable YTMGlassShortsImage(BOOL selected);
FOUNDATION_EXPORT UIImage * _Nullable YTMGlassDownloadTabImage(BOOL selected);

NS_ASSUME_NONNULL_END
