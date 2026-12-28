#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const YTMGlassLanguageKey;

FOUNDATION_EXPORT NSString *YTMGlassLocalized(NSString *key);
FOUNDATION_EXPORT NSArray<NSString *> *YTMGlassAvailableLanguages(void);
FOUNDATION_EXPORT NSString *YTMGlassLanguageDisplayName(NSString *code);
FOUNDATION_EXPORT void YTMGlassResetLocalizationCache(void);

NS_ASSUME_NONNULL_END
