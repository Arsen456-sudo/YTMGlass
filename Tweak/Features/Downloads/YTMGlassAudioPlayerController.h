#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class YTMGlassDownloadPlaybackSession;

@interface YTMGlassAudioPlayerController : UIViewController
- (instancetype)initWithSession:(YTMGlassDownloadPlaybackSession *)session;
@property(nonatomic, copy, nullable) dispatch_block_t minimizeHandler;
@end

NS_ASSUME_NONNULL_END
