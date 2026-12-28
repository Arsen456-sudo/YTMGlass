#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^YTMGlassSponsorCompletion)(
    NSArray<NSDictionary<NSString *, id> *> *segments
);

@interface YTMGlassSponsorClient : NSObject
+ (instancetype)sharedClient;
- (void)segmentsForVideoID:(NSString *)videoID
                completion:(YTMGlassSponsorCompletion)completion;
- (void)segmentsForVideoID:(NSString *)videoID
                categories:(NSArray<NSString *> *)categories
                completion:(YTMGlassSponsorCompletion)completion;
@end

NS_ASSUME_NONNULL_END
