#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^YTMGlassMediaImportCompletion)(NSUInteger importedCount,
                                            NSError * _Nullable error);

@interface YTMGlassMediaImporter : NSObject

+ (void)importURLs:(NSArray<NSURL *> *)URLs
          category:(NSString *)category
        completion:(YTMGlassMediaImportCompletion)completion;

@end

NS_ASSUME_NONNULL_END
