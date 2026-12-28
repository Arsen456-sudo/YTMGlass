#import <Foundation/Foundation.h>

@class YTMGlassStreamOption;

NS_ASSUME_NONNULL_BEGIN

typedef void (^YTMGlassSABRProgress)(double audioProgress,
                                  double videoProgress,
                                  int64_t audioBytes,
                                  int64_t videoBytes,
                                  NSInteger mediaPhase);
typedef void (^YTMGlassSABRCompletion)(NSURL * _Nullable videoURL,
                                    NSURL * _Nullable audioURL,
                                    NSError * _Nullable error);
typedef void (^YTMGlassPlayerReloadCompletion)(id _Nullable playerResponse,
                                             NSError * _Nullable error);
typedef void (^YTMGlassNativeRequestCompletion)(
    NSURLRequest * _Nullable request,
    NSInteger requestNumber,
    NSError * _Nullable error);

FOUNDATION_EXPORT void YTMGlassSABRSetPoToken(id _Nullable token);
FOUNDATION_EXPORT void YTMGlassSABRSetStandaloneClient(NSString *identifier,
    NSData * _Nullable clientInfo, NSDictionary<NSString *, NSString *> * _Nullable headers);
FOUNDATION_EXPORT NSString *_Nullable YTMGlassSABRPoTokenString(void);
FOUNDATION_EXPORT NSUInteger YTMGlassSABRPoTokenLength(void);
FOUNDATION_EXPORT void YTMGlassSABRSetNativeHeaders(
    NSDictionary<NSString *, NSString *> *headers);
FOUNDATION_EXPORT void YTMGlassSABRSetNativeRequest(NSURLRequest *request);
FOUNDATION_EXPORT void YTMGlassSABRSetCurrentVideoID(NSString * _Nullable videoID);
FOUNDATION_EXPORT id _Nullable YTMGlassCachedPlayerResponse(NSString *videoID);
FOUNDATION_EXPORT void YTMGlassStorePlayerResponse(NSString *videoID, id response);
FOUNDATION_EXPORT NSString * _Nullable YTMGlassSABRCurrentVideoIDValue(void);
FOUNDATION_EXPORT NSUInteger YTMGlassPurgeDownloadScratch(BOOL includeActive);
FOUNDATION_EXPORT void YTMGlassPreparePlayerWithRoute(NSString *videoID,
                                                    BOOL forcePlayerRoute,
                                                    YTMGlassPlayerReloadCompletion completion);
FOUNDATION_EXPORT void YTMGlassPreparePlayer(NSString *videoID,
                                           YTMGlassPlayerReloadCompletion completion);
FOUNDATION_EXPORT BOOL YTMGlassPlaybackTemplateReady(void);
FOUNDATION_EXPORT void YTMGlassSABRRestoreSeed(void);
FOUNDATION_EXPORT void YTMGlassRestorePlayerRequest(void);
FOUNDATION_EXPORT void YTMGlassInstallFeedDownloadHooks(void);
FOUNDATION_EXPORT void YTMGlassDiscardRestoredRequest(void);
FOUNDATION_EXPORT void YTMGlassResolvePlayerResponse(
    NSString *videoID,
    YTMGlassPlayerReloadCompletion completion);
FOUNDATION_EXPORT void YTMGlassReloadPlayer(NSString * _Nullable videoID,
                                         NSString *token,
                                         YTMGlassPlayerReloadCompletion completion);
FOUNDATION_EXPORT BOOL YTMGlassHasNativeOnesieSession(NSString *videoID);
FOUNDATION_EXPORT void YTMGlassBuildNativeOnesieRequest(
    NSString *videoID,
    YTMGlassNativeRequestCompletion completion);

@interface YTMGlassSABRTask : NSObject
- (void)cancel;
// Stops after the request in flight; nothing is torn down, so resume re-downloads nothing.
- (void)pause;
- (void)resume;
@end

@interface YTMGlassSABRDownloader : NSObject

+ (YTMGlassSABRTask *)downloadPlayerResponse:(id)playerResponse
                   videoOption:(YTMGlassStreamOption *)videoOption
                   audioOption:(YTMGlassStreamOption *)audioOption
                     audioOnly:(BOOL)audioOnly
                       videoID:(NSString *)videoID
                     identifier:(NSString *)identifier
                      progress:(nullable YTMGlassSABRProgress)progress
                    completion:(YTMGlassSABRCompletion)completion;

@end

NS_ASSUME_NONNULL_END
