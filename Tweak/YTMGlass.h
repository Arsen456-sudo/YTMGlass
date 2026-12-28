#import <Foundation/Foundation.h>

@class UIView;
@class CALayer;
@class UIImage;
@class UIColor;

NS_ASSUME_NONNULL_BEGIN

void YTMGlassRouteSpeedMenuItem(id _Nullable renderers, id _Nullable actions, UIView *_Nullable view, id _Nullable responder);

FOUNDATION_EXPORT NSString * const YTMGlassVersion;

void YTMGlassInstallAdsHooks(void);
NSArray *YTMGlassFilterAdSections(NSArray *sections);
void YTMGlassInstallPromoHooks(void);
void YTMGlassInstallSponsorBlockHooks(void);
void YTMGlassInstallDownloadHooks(void);
NSString * _Nullable YTMGlassLastVideoID(void);
void YTMGlassInstallCommentGIFHooks(void);
double YTMGlassStartPlaybackRate(void);
UIImage *YTMGlassSpeedButtonImage(BOOL plus);
void YTMGlassInstallLinkCleaningHooks(void);
id _Nullable YTMGlassSponsorActiveController(void);
NSArray<NSDictionary *> *_Nullable YTMGlassParseCaptionCues(NSData *data);
NSArray *_Nullable YTMGlassCaptionTracksForResponse(id playerResponse);
NSArray<NSDictionary *> *_Nullable YTMGlassCaptionChoicesForResponse(id playerResponse);
NSString *YTMGlassCaptionTrackLabel(id track);
NSString *_Nullable YTMGlassCaptionTrackLanguage(id track);
NSURL *_Nullable YTMGlassCaptionTrackURL(id track);
void YTMGlassFetchCuesForURL(NSURL *_Nullable url,
                           void (^completion)(NSArray<NSDictionary *> *_Nullable cues));
void YTMGlassFetchCaptionCues(id playerResponse,
                            void (^completion)(NSArray<NSDictionary *> *_Nullable cues,
                                               NSString *_Nullable language));
void YTMGlassCaptionsSnapshot(id player);
void YTMGlassCaptionsRestore(id player);
void YTMGlassInstallSleepTimerHooks(void);
void YTMGlassPauseYouTubePlayer(void);
void YTMGlassSetShortsOverlayFullscreen(UIView *overlay, BOOL fullscreen);
void YTMGlassSetShortsElementsFullscreen(UIView *container, BOOL fullscreen);
UIView *YTMGlassShortsContainerForView(UIView *view, UIView *fallbackRoot);
BOOL YTMGlassShortsNewFullscreenActive(void);
void YTMGlassRegisterFadedShortsContainer(UIView *container);
void YTMGlassFadeShortsElement(UIView *element);
BOOL YTMGlassShortsPivotShowBlocked(void);
void YTMGlassSetShortsNewFullscreen(UIView *_Nullable container, BOOL fullscreen);
BOOL YTMGlassPlayerIsShorts(id player);
void YTMGlassInstallProgressBarHooks(void);
void YTMGlassApplyProgressStyleToBar(UIView *bar);
void YTMGlassStyleProgressLayer(CALayer *layer, CGFloat trackWidth);
UIImage *YTMGlassProgressFillImage(CGFloat width, CGFloat height);
UIColor *YTMGlassProgressScrubberTint(void);
void YTMGlassInstallStreamingHooks(void);
void YTMGlassInstallHLSPlaybackHooks(void);
void YTMGlassInstallTVPlaybackHooks(void);
BOOL YTMGlassTVPlaybackEnabled(void);
void YTMGlassTVPrefetch(NSString * _Nullable videoID);
NSURLRequest * _Nullable YTMGlassTVRewriteStreamRequest(NSURLRequest * _Nullable request, NSData * _Nullable rawBody);
NSInteger YTMGlassPlaybackFixMode(void);
id _Nullable YTMGlassHLSOriginalResponse(NSString * _Nullable videoID);
BOOL YTMGlassHLSBeginFallback(NSString * _Nullable videoID, void (^ _Nonnull ready)(BOOL available));
void YTMGlassInstallSideloadCompatibilityHooks(void);
void YTMGlassInstallCastCompatibilityHooks(void);
void YTMGlassStartCastDiscovery(void);
void YTMGlassInstallTabBarHooks(void);
void YTMGlassInstallLowContrastHooks(void);
void YTMGlassInstallDuoTabBarHooks(void);
// The laptop panel below the crease (CGRectNull for the crease hides it).
// Crops the laptop layout's picture to fill the half above the crease.
extern NSString * const YTMGlassDuoDeskFillKey;
void YTMGlassRefreshPivotBarBackground(void);
BOOL YTMGlassLiquidGlassAvailable(void);
void YTMGlassPrepareNativeMenu(UIView * _Nullable source);
void YTMGlassSetSheetRowImages(NSDictionary<NSString *, UIImage *> * _Nullable images);
UIImage * _Nullable YTMGlassSheetRowImage(NSString * _Nullable title);
NSInteger YTMGlassTabBarGlassMode(void);
BOOL YTMGlassTabBarOwnGlass(void);
NSInteger YTMGlassFrostedTabBarMode(void);
void YTMGlassApplyTopNavigationGlass(UIView *container);
UIView *YTMGlassMakeSettingsGlass(void);
void YTMGlassInstallPlaylistDownloaderHooks(void);
NSAttributedString * _Nullable YTMGlassSubtitleWithoutProductCount(id _Nullable node,
    NSAttributedString * _Nullable text);
void YTMGlassReturnDislikeConsiderView(UIView *view);
NSAttributedString *YTMGlassDislikeMetaText(id node, NSAttributedString *value);
void YTMGlassInstallReturnDislikeHooks(void);
void YTMGlassScheduleFirstLaunch(void);
void YTMGlassInstallUpdateCheck(void);
void YTMGlassInstallMusicGestureHooks(void);
void YTMGlassInstallMusicLightThemeHooks(void);
BOOL YTMGlassMusicLightThemeOn(void);
UIColor *YTMGlassLightSurface(UIColor *color);
@class UILabel;
UIColor *YTMGlassMusicLightText(UILabel *label, UIColor *color);
BOOL YTMGlassMusicBoostGestureOn(void);
void YTMGlassInstallMusicPlaybackHooks(void);
void YTMGlassInstallMusicSettingsEntryHooks(void);
void YTMGlassInstallMusicPlayerHooks(void);
void YTMGlassInstallMusicInterfaceHooks(void);
void YTMGlassInstallMusicExtrasHooks(void);
void YTMGlassInstallMusicDownloadHooks(void);
void YTMGlassPresentMusicDownloads(id _Nullable from);
void YTMGlassSetLibraryDownloadsShown(id bar, BOOL shown);
void YTMGlassInstallMusicActionBarHooks(void);
void YTMGlassMusicDislikePrefetch(NSString * _Nullable videoID);
void YTMGlassInstallMusicMenuHooks(void);
void YTMGlassPresentSleepTimerFromView(UIView *source);

NS_ASSUME_NONNULL_END
void YTMGlassInstallPlaybackFixHooks(void);
BOOL YTMGlassShouldBlockPlaybackHeartbeat(NSURL * _Nullable URL);
NSDictionary<NSString *, NSString *> * _Nullable YTMGlassSolveChallenges(NSString * _Nullable playerID,
    NSString * _Nullable playerJS, NSString * _Nonnull type, NSArray<NSString *> * _Nonnull challenges);
NSData * _Nonnull YTMGlassTVClientInfo(void);
NSString * _Nonnull YTMGlassTVUserAgentForResponse(id _Nullable response);
BOOL YTMGlassTVResponseSignedIn(id _Nullable response);
NSString * _Nullable YTMGlassYouTubeAuthHeader(void);
NSDictionary<NSString *, NSString *> * _Nonnull YTMGlassTVHeaders(NSString * _Nullable visitor);
void YTMGlassTVFetchPlayerResponse(NSString * _Nonnull videoID,
    void (^ _Nonnull completion)(id _Nullable response, NSString * _Nullable visitor, NSError * _Nullable error));
NSString * _Nonnull YTMGlassSolveURLParameterN(NSString * _Nullable playerID, NSString * _Nullable playerJS,
    NSString * _Nonnull URLString);
