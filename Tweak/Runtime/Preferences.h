#import <Foundation/Foundation.h>

@class UIColor, UITraitCollection;

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const YTMGlassMasterEnabledKey;
FOUNDATION_EXPORT NSString * const YTMGlassOLEDKey;
FOUNDATION_EXPORT NSString * const YTMGlassNoAdsKey;
FOUNDATION_EXPORT NSString * const YTMGlassSponsorBlockKey;
FOUNDATION_EXPORT NSString * const YTMGlassDownloadKey;
FOUNDATION_EXPORT NSString * const YTMGlassBackgroundPlaybackKey;
FOUNDATION_EXPORT NSString * const YTMGlassPiPKey;
FOUNDATION_EXPORT NSString * const YTMGlassPiPButtonOnlyKey;
FOUNDATION_EXPORT NSString * const YTMGlassFullscreenOrientationKey;
FOUNDATION_EXPORT NSString * const YTMGlassSpeedKey;
FOUNDATION_EXPORT NSString * const YTMGlassLoopKey;
FOUNDATION_EXPORT NSString * const YTMGlassSleepTimerKey;
FOUNDATION_EXPORT NSString * const YTMGlassPreferencesDidChangeNotification;

typedef NS_ENUM(NSInteger, YTMGlassFullscreenOrientation) {
    YTMGlassFullscreenOrientationNeither = 0,
    YTMGlassFullscreenOrientationLeft,
    YTMGlassFullscreenOrientationRight,
};

FOUNDATION_EXPORT void YTMGlassRegisterDefaults(void);
FOUNDATION_EXPORT BOOL YTMGlassMasterEnabled(void);
FOUNDATION_EXPORT BOOL YTMGlassFeatureEnabled(NSString *key);
FOUNDATION_EXPORT BOOL YTMGlassDownloadsEnabled(void);
FOUNDATION_EXPORT NSInteger YTMGlassDownloadPlacement(void);
FOUNDATION_EXPORT BOOL YTMGlassOLEDActive(UITraitCollection * _Nullable traits);
FOUNDATION_EXPORT UIColor *YTMGlassInterfaceBackgroundColor(
    UITraitCollection * _Nullable traits);
FOUNDATION_EXPORT UIColor *YTMGlassInterfaceSurfaceColor(
    UITraitCollection * _Nullable traits);
FOUNDATION_EXPORT BOOL YTMGlassSponsorBlockEnabled(void);
FOUNDATION_EXPORT void YTMGlassSetPreference(NSString *key, BOOL enabled);
FOUNDATION_EXPORT id _Nullable YTMGlassPreferenceObject(NSString *key);
FOUNDATION_EXPORT void YTMGlassSetPreferenceObject(NSString *key, id _Nullable value);
FOUNDATION_EXPORT NSURL *YTMGlassApplicationSupportDirectory(void);
FOUNDATION_EXPORT NSUInteger YTMGlassPurgeSystemCaches(void);

NS_ASSUME_NONNULL_END
