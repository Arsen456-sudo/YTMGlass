#import <Foundation/Foundation.h>
#import "SABRDownloader.h"

@class YTMGlassStreamOption;

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString * const YTMGlassDownloadMethodKey;
FOUNDATION_EXPORT BOOL YTMGlassDirectDownloadsEnabled(void);
FOUNDATION_EXPORT BOOL YTMGlassTVDownloadsEnabled(void);

@interface YTMGlassDirectTask : NSObject
- (void)cancel;
// Drops the chunk in flight and waits; resume fetches that chunk again.
- (void)pause;
- (void)resume;
@end

@interface YTMGlassDirectDownloader : NSObject

+ (void)fetchOptionsForVideoID:(NSString *)videoID
                    completion:(void (^)(NSArray<YTMGlassStreamOption *> *options))completion;
+ (NSString *)codecNameForOption:(YTMGlassStreamOption *)option;

+ (YTMGlassDirectTask *)downloadVideoID:(NSString *)videoID
                          videoOption:(nullable YTMGlassStreamOption *)videoOption
                          audioOption:(YTMGlassStreamOption *)audioOption
                            audioOnly:(BOOL)audioOnly
                           identifier:(NSString *)identifier
                             progress:(nullable YTMGlassSABRProgress)progress
                           completion:(YTMGlassSABRCompletion)completion;

@end

NS_ASSUME_NONNULL_END
