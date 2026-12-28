#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^YTMGlassBackupCreationCompletion)(NSURL * _Nullable URL,
                                                NSError * _Nullable error);
typedef void (^YTMGlassBackupRestoreCompletion)(NSError * _Nullable error);

@interface YTMGlassBackupManager : NSObject

+ (void)createBackupWithCompletion:(YTMGlassBackupCreationCompletion)completion;
+ (void)createBackupIncludingDownloads:(BOOL)includeDownloads
                            completion:(YTMGlassBackupCreationCompletion)completion;
+ (void)restoreBackupFromURL:(NSURL *)URL
                  completion:(YTMGlassBackupRestoreCompletion)completion;

@end

NS_ASSUME_NONNULL_END
