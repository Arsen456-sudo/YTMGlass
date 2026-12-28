#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSNotificationName const YTMGlassDownloadInfoDidChangeNotification;

FOUNDATION_EXPORT void YTMGlassAttachSponsorSegments(NSURL *fileURL, NSString *videoID,
                                                 NSString * _Nullable author);
FOUNDATION_EXPORT NSString * _Nullable YTMGlassStoredChannelName(NSURL *fileURL);
FOUNDATION_EXPORT NSString * _Nullable YTMGlassStoredVideoID(NSURL *fileURL);
FOUNDATION_EXPORT NSArray<NSDictionary<NSString *, id> *> *YTMGlassStoredSponsorSegments(NSURL *fileURL);
FOUNDATION_EXPORT void YTMGlassRefreshSponsorSegments(
    NSURL *fileURL, void (^completion)(NSArray<NSDictionary<NSString *, id> *> *segments));

NS_ASSUME_NONNULL_END
