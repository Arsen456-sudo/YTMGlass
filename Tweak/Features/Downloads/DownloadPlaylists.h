#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Saved playlists in the Downloads tab. Items are keys: the video ID of a
// YouTube download, or "file:<path under Downloads>" for files without one.
// A playlist downloaded from YouTube is grouped into one row in "All".
@interface YTMGlassDownloadPlaylist : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy, nullable) NSString *youtubeID;
@property(nonatomic, assign) BOOL downloaded;
@property(nonatomic, strong) NSDate *created;
@property(nonatomic, strong) NSMutableArray<NSString *> *items;
@end

@interface YTMGlassDownloadPlaylistStore : NSObject

+ (instancetype)sharedStore;

@property(nonatomic, copy, readonly) NSArray<YTMGlassDownloadPlaylist *> *playlists;

- (nullable YTMGlassDownloadPlaylist *)playlistWithIdentifier:(NSString *)identifier;
- (YTMGlassDownloadPlaylist *)createPlaylistWithTitle:(NSString *)title;
// Groups a playlist download. Downloading the same playlist again adds the
// new videos to the existing group.
- (void)recordDownloadOfPlaylist:(NSString *)groupID
                           title:(NSString *)title
                        videoIDs:(NSArray<NSString *> *)videoIDs
                       audioOnly:(BOOL)audioOnly;
// The key an item of a playlist download gets (audio copies are kept apart).
- (NSString *)keyForVideoID:(NSString *)videoID audioOnly:(BOOL)audioOnly;
- (nullable NSURL *)URLForKey:(NSString *)key library:(NSDictionary<NSString *, NSURL *> *)library;
- (void)renamePlaylist:(YTMGlassDownloadPlaylist *)playlist title:(NSString *)title;
- (void)deletePlaylist:(YTMGlassDownloadPlaylist *)playlist;
- (void)addKeys:(NSArray<NSString *> *)keys toPlaylist:(YTMGlassDownloadPlaylist *)playlist;
- (void)removeKey:(NSString *)key fromPlaylist:(YTMGlassDownloadPlaylist *)playlist;
- (void)setItems:(NSArray<NSString *> *)items forPlaylist:(YTMGlassDownloadPlaylist *)playlist;
- (void)moveItemInPlaylist:(YTMGlassDownloadPlaylist *)playlist
                 fromIndex:(NSUInteger)from
                   toIndex:(NSUInteger)to;
// A file without a video ID was renamed or deleted (destination nil).
- (void)fileMovedFrom:(NSURL *)source to:(nullable NSURL *)destination;

- (NSString *)keyForURL:(NSURL *)URL;
// Every downloaded media file, keyed like playlist items.
- (NSDictionary<NSString *, NSURL *> *)libraryFilesByKey;
- (NSArray<NSURL *> *)resolvedURLsForPlaylist:(YTMGlassDownloadPlaylist *)playlist
                                      library:(NSDictionary<NSString *, NSURL *> *)library;

@end

FOUNDATION_EXPORT NSURL *YTMGlassDownloadsRootDirectory(void);
FOUNDATION_EXPORT NSArray<NSURL *> *YTMGlassDownloadedMediaFiles(NSArray<NSString *> *categories);
FOUNDATION_EXPORT void YTMGlassDeleteDownloadedFile(NSURL *URL);
FOUNDATION_EXPORT void YTMGlassPostDownloadLibraryChanged(void);

// Thumbnail ("thumb", 16:9), "duration", "channel", "resolution" and "audio"
// for a downloaded file, loaded off the main thread and cached.
FOUNDATION_EXPORT NSDictionary * _Nullable YTMGlassCachedMediaInfo(NSURL *URL);
FOUNDATION_EXPORT void YTMGlassLoadMediaInfo(NSURL *URL, void (^completion)(NSDictionary *info));
FOUNDATION_EXPORT NSString *YTMGlassMediaDurationText(NSTimeInterval duration);

NS_ASSUME_NONNULL_END
