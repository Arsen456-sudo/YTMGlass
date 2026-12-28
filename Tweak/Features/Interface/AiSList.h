#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT void YTMGlassAiSListRefreshIfStale(void);
FOUNDATION_EXPORT BOOL YTMGlassAiSListReady(void);
FOUNDATION_EXPORT BOOL YTMGlassAiSListReportingEnabled(void);
FOUNDATION_EXPORT void YTMGlassLookupChannelHandle(NSString *videoID,
                                                 void (^completion)(NSString * _Nullable handle,
                                                                    NSString * _Nullable channel,
                                                                    NSString * _Nullable title));
FOUNDATION_EXPORT void YTMGlassAiSListReportVideo(NSString *videoID);
FOUNDATION_EXPORT id _Nullable YTMGlassAiSListAppendMenuAction(id _Nullable renderers, id _Nullable actions);
FOUNDATION_EXPORT BOOL YTMGlassAiSListMatches(NSData *bytes, BOOL blocklist, BOOL warnlist,
                                           NSString * _Nullable * _Nullable matched);

NS_ASSUME_NONNULL_END
