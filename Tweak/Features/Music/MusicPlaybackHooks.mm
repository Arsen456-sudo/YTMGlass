#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"

#import <objc/runtime.h>
#import <objc/message.h>
#import <UIKit/UIKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <dlfcn.h>

// Background play for free accounts. Selectors are from YouTube Music 9.49.

static BOOL YTMGlassMusicBackground(void) {
    return YTMGlassFeatureEnabled(YTMGlassBackgroundPlaybackKey);
}

// Picture in picture for video mode, using Music's own PiP controller.
static BOOL YTMGlassMusicPiP(void) {
    return YTMGlassFeatureEnabled(@"YTMGlass.Preference.Music.PiP");
}

static BOOL YTMGlassMusicPrompts(void) {
    return YTMGlassFeatureEnabled(@"YTMGlass.Preference.Ads.PremiumPromosHidden");
}

#define YTMGlass_BOOL_GETTER(name, gate)                                      \
    static IMP Original##name;                                              \
    static BOOL YTMGlass##name(id self, SEL _cmd) {                           \
        if (gate()) return YES;                                             \
        return Original##name != NULL && ((BOOL (*)(id, SEL))Original##name)(self, _cmd); \
    }

#define YTMGlass_NIL_GETTER(name, gate)                                       \
    static IMP Original##name;                                              \
    static id YTMGlass##name(id self, SEL _cmd) {                             \
        if (gate()) return nil;                                             \
        return Original##name != NULL ? ((id (*)(id, SEL))Original##name)(self, _cmd) : nil; \
    }

#define YTMGlass_VOID_SKIP(name, gate)                                        \
    static IMP Original##name;                                              \
    static void YTMGlass##name(id self, SEL _cmd) {                           \
        if (gate()) return;                                                 \
        if (Original##name != NULL) ((void (*)(id, SEL))Original##name)(self, _cmd); \
    }

YTMGlass_BOOL_GETTER(StatusPlayable, YTMGlassMusicBackground)
YTMGlass_BOOL_GETTER(DataPlayable, YTMGlassMusicBackground)
YTMGlass_BOOL_GETTER(MetadataBackground, YTMGlassMusicBackground)
YTMGlass_BOOL_GETTER(LocalBackgroundable, YTMGlassMusicBackground)
YTMGlass_BOOL_GETTER(RendererBackgroundable, YTMGlassMusicBackground)
YTMGlass_VOID_SKIP(PauseIneligible, YTMGlassMusicBackground)
YTMGlass_VOID_SKIP(SkipIneligible, YTMGlassMusicBackground)
YTMGlass_VOID_SKIP(MaybeStopBackground, YTMGlassMusicBackground)
YTMGlass_VOID_SKIP(ScheduleUpsellNotification, YTMGlassMusicBackground)
YTMGlass_NIL_GETTER(UpsellNotificationTrigger, YTMGlassMusicBackground)
YTMGlass_NIL_GETTER(StatusBackgroundUpsell, YTMGlassMusicBackground)
YTMGlass_NIL_GETTER(ResponseBackgroundUpsell, YTMGlassMusicBackground)
YTMGlass_NIL_GETTER(RendererBackgroundUpsell, YTMGlassMusicBackground)
YTMGlass_NIL_GETTER(StatusOfflineUpsell, YTMGlassMusicPrompts)
YTMGlass_NIL_GETTER(ResponseOfflineUpsell, YTMGlassMusicPrompts)

YTMGlass_BOOL_GETTER(PiPHotEnabled, YTMGlassMusicPiP)
YTMGlass_BOOL_GETTER(PiPNonBackgroundable, YTMGlassMusicPiP)
YTMGlass_BOOL_GETTER(PiPNonPremium, YTMGlassMusicPiP)
YTMGlass_BOOL_GETTER(PiPUserSettings, YTMGlassMusicPiP)
YTMGlass_BOOL_GETTER(PiPCanEnable, YTMGlassMusicPiP)
YTMGlass_BOOL_GETTER(PiPStatusPlayable, YTMGlassMusicPiP)
YTMGlass_BOOL_GETTER(PiPStatusHas, YTMGlassMusicPiP)
YTMGlass_BOOL_GETTER(PiPSupported, YTMGlassMusicPiP)

// PiP needs the sample buffer player view (type 6), like YouMusicPiP forces.
#define YTMGlass_RENDER_TYPE(name)                                            \
    static IMP Original##name;                                              \
    static int YTMGlass##name(id self, SEL _cmd) {                            \
        if (YTMGlassMusicPiP()) return 6;                                     \
        return Original##name != NULL ? ((int (*)(id, SEL))Original##name)(self, _cmd) : 0; \
    }
YTMGlass_RENDER_TYPE(PiPRenderHot)
YTMGlass_RENDER_TYPE(PiPRenderConfig)

static IMP OriginalPiPPlayable;
static BOOL YTMGlassPiPPlayable(id self, SEL _cmd, id video) {
    if (YTMGlassMusicPiP()) return YES;
    return OriginalPiPPlayable != NULL && ((BOOL (*)(id, SEL, id))OriginalPiPPlayable)(self, _cmd, video);
}

static IMP OriginalPiPDidStart;
static void YTMGlassPiPDidStart(id self, SEL _cmd) {
    YTMGlassDebugLog(@"pip", @"started");
    if (OriginalPiPDidStart != NULL) ((void (*)(id, SEL))OriginalPiPDidStart)(self, _cmd);
}

static IMP OriginalPiPFailed;
static void YTMGlassPiPFailed(id self, SEL _cmd, NSError *error) {
    YTMGlassDebugLog(@"pip", @"failed %@", error);
    if (OriginalPiPFailed != NULL) ((void (*)(id, SEL, id))OriginalPiPFailed)(self, _cmd, error);
}

static IMP OriginalPiPResign;
static void YTMGlassPiPResign(id self, SEL _cmd) {
    if (YTMGlassMusicPiP()) {
        BOOL possible = [self respondsToSelector:@selector(isPictureInPicturePossible)]
            && ((BOOL (*)(id, SEL))objc_msgSend)(self, @selector(isPictureInPicturePossible));
        BOOL allowed = [self respondsToSelector:@selector(isPictureInPictureAllowed)]
            && ((BOOL (*)(id, SEL))objc_msgSend)(self, @selector(isPictureInPictureAllowed));
        id ml = nil, av = nil;
        @try { ml = [self valueForKey:@"_pipController"]; av = [ml valueForKey:@"_pictureInPictureController"]; } @catch (id e) {}
        BOOL autoStart = [av respondsToSelector:@selector(canStartPictureInPictureAutomaticallyFromInline)]
            && ((BOOL (*)(id, SEL))objc_msgSend)(av, @selector(canStartPictureInPictureAutomaticallyFromInline));
        BOOL avPossible = [av respondsToSelector:@selector(isPictureInPicturePossible)]
            && ((BOOL (*)(id, SEL))objc_msgSend)(av, @selector(isPictureInPicturePossible));
        YTMGlassDebugLog(@"pip", @"resign active possible=%d allowed=%d ml=%@ av=%@ avPossible=%d auto=%d",
                       possible, allowed, NSStringFromClass([ml class]), av, avPossible, autoStart);
    }
    if (OriginalPiPResign != NULL) ((void (*)(id, SEL))OriginalPiPResign)(self, _cmd);
}

static IMP OriginalShouldSkipIneligible;
static BOOL YTMGlassShouldSkipIneligible(id self, SEL _cmd, int policy) {
    if (YTMGlassMusicBackground()) return NO;
    return OriginalShouldSkipIneligible != NULL &&
        ((BOOL (*)(id, SEL, int))OriginalShouldSkipIneligible)(self, _cmd, policy);
}

typedef id (*YTMGlassPlayerStatusInit)(id, SEL, BOOL, BOOL, BOOL, int, BOOL, BOOL, id, id, id, BOOL, BOOL, int);
static IMP OriginalPlayerStatusInit;
static id YTMGlassPlayerStatusInitHook(id self, SEL _cmd, BOOL external, BOOL background, BOOL inlineActive,
                                     int layout, BOOL audioOnly, BOOL embargo, id embargoToken, id clipID,
                                     id linkState, BOOL muted, BOOL pip, int loopStatus) {
    if (YTMGlassMusicBackground()) background = YES;
    return ((YTMGlassPlayerStatusInit)OriginalPlayerStatusInit)(self, _cmd, external, background, inlineActive,
        layout, audioOnly, embargo, embargoToken, clipID, linkState, muted, pip, loopStatus);
}

// With background play on, iOS shows Now Playing in the Dynamic Island even
// while the app is open. Hold the info back while the app is active and hand
// it over as soon as the app resigns active.
static IMP OriginalSetNowPlayingInfo;
static NSDictionary *YTMGlassHeldNowPlaying;
static BOOL YTMGlassAppActive;

// Tapping Now Playing on the lock screen or in the Dynamic Island opens the
// app MediaRemote has as its parent. On sideloaded installs that isn't the
// installed app, so nothing opens. Point it at the bundle ID on disk.
static void YTMGlassFixNowPlayingParent(void) {
    static NSString *installed;
    static void *(*getOrigin)(void);
    static void (*setParent)(void *, CFStringRef);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *plist = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Info.plist"];
        installed = [[NSDictionary dictionaryWithContentsOfFile:plist][@"CFBundleIdentifier"] copy];
        void *handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
        if (handle != NULL) {
            getOrigin = (void *(*)(void))dlsym(handle, "MRMediaRemoteGetLocalOrigin");
            setParent = (void (*)(void *, CFStringRef))dlsym(handle, "MRMediaRemoteSetParentApplication");
        }
        YTMGlassDebugLog(@"island", @"now playing parent=%@ api=%d/%d", installed, getOrigin != NULL, setParent != NULL);
    });
    if (installed.length == 0 || getOrigin == NULL || setParent == NULL) return;
    void *origin = getOrigin();
    if (origin != NULL) setParent(origin, (__bridge CFStringRef)installed);
}

static void YTMGlassSetNowPlaying(id center, SEL selector, NSDictionary *info) {
    if (info != nil) dispatch_async(dispatch_get_main_queue(), ^{ YTMGlassFixNowPlayingParent(); });
    if (YTMGlassAppActive && YTMGlassMusicBackground()) {
        @synchronized ([MPNowPlayingInfoCenter class]) {
            YTMGlassHeldNowPlaying = [info copy];
        }
        ((void (*)(id, SEL, NSDictionary *))OriginalSetNowPlayingInfo)(center, selector, nil);
        return;
    }
    ((void (*)(id, SEL, NSDictionary *))OriginalSetNowPlayingInfo)(center, selector, info);
}

static void YTMGlassReleaseNowPlaying(void) {
    NSDictionary *info;
    @synchronized ([MPNowPlayingInfoCenter class]) {
        info = YTMGlassHeldNowPlaying;
        YTMGlassHeldNowPlaying = nil;
    }
    YTMGlassDebugLog(@"island", @"resign active, release now playing=%d", info != nil);
    if (info == nil || OriginalSetNowPlayingInfo == NULL) return;
    ((void (*)(id, SEL, NSDictionary *))OriginalSetNowPlayingInfo)(
        [MPNowPlayingInfoCenter defaultCenter], @selector(setNowPlayingInfo:), info);
    YTMGlassFixNowPlayingParent();
}

static void YTMGlassInstallNowPlayingHold(void) {
    if (!YTMGlassInstallInstanceHook(@"MPNowPlayingInfoCenter", @"setNowPlayingInfo:",
                                   (IMP)YTMGlassSetNowPlaying, &OriginalSetNowPlayingInfo)) return;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                     queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *note) {
        YTMGlassAppActive = YES;
        if (!YTMGlassMusicBackground()) return;
        MPNowPlayingInfoCenter *center = [MPNowPlayingInfoCenter defaultCenter];
        NSDictionary *current = center.nowPlayingInfo;
        YTMGlassDebugLog(@"island", @"became active, hold now playing=%d", current != nil);
        if (current != nil) center.nowPlayingInfo = current;
    }];
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil
                     queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *note) {
        YTMGlassAppActive = NO;
        YTMGlassReleaseNowPlaying();
    }];
}

// 8.x builds have no playlistLoopStatus: argument.
typedef id (*YTMGlassPlayerStatusInitOld)(id, SEL, BOOL, BOOL, BOOL, int, BOOL, BOOL, id, id, id, BOOL, BOOL);
static IMP OriginalPlayerStatusInitOld;
static id YTMGlassPlayerStatusInitOldHook(id self, SEL _cmd, BOOL external, BOOL background, BOOL inlineActive,
                                        int layout, BOOL audioOnly, BOOL embargo, id embargoToken, id clipID,
                                        id linkState, BOOL muted, BOOL pip) {
    if (YTMGlassMusicBackground()) background = YES;
    return ((YTMGlassPlayerStatusInitOld)OriginalPlayerStatusInitOld)(self, _cmd, external, background, inlineActive,
        layout, audioOnly, embargo, embargoToken, clipID, linkState, muted, pip);
}

void YTMGlassInstallMusicPlaybackHooks(void) {
    YTMGlassInstallNowPlayingHold();
    YTMGlassInstallInstanceHook(@"YTPlayerStatus",
        @"initWithExternalPlayback:backgroundPlayback:inlinePlaybackActive:layout:userAudioOnlyModeActive:embargoActive:embargoStatusToken:clipID:accountLinkState:muted:pictureInPicture:",
        (IMP)YTMGlassPlayerStatusInitOldHook, &OriginalPlayerStatusInitOld);
    struct { NSString *cls; NSString *sel; IMP imp; IMP *orig; } hooks[] = {
        {@"YTIPlayabilityStatus", @"isPlayableInBackground", (IMP)YTMGlassStatusPlayable, &OriginalStatusPlayable},
        {@"YTIPlayabilityStatus", @"backgroundUpsell", (IMP)YTMGlassStatusBackgroundUpsell, &OriginalStatusBackgroundUpsell},
        {@"YTIPlayabilityStatus", @"offlineUpsell", (IMP)YTMGlassStatusOfflineUpsell, &OriginalStatusOfflineUpsell},
        {@"YTIPlayerResponse", @"backgroundUpsell", (IMP)YTMGlassResponseBackgroundUpsell, &OriginalResponseBackgroundUpsell},
        {@"YTIPlayerResponse", @"offlineUpsell", (IMP)YTMGlassResponseOfflineUpsell, &OriginalResponseOfflineUpsell},
        {@"YTIBackgroundabilityRenderer", @"backgroundable", (IMP)YTMGlassRendererBackgroundable, &OriginalRendererBackgroundable},
        {@"YTIBackgroundabilityRenderer", @"backgroundUpsell", (IMP)YTMGlassRendererBackgroundUpsell, &OriginalRendererBackgroundUpsell},
        {@"YTPlaybackData", @"isPlayableInBackground", (IMP)YTMGlassDataPlayable, &OriginalDataPlayable},
        {@"YTMMusicAppMetadataImpl", @"canPlayBackgroundableContent", (IMP)YTMGlassMetadataBackground, &OriginalMetadataBackground},
        {@"YTLocalPlaybackController", @"isPlaybackBackgroundable", (IMP)YTMGlassLocalBackgroundable, &OriginalLocalBackgroundable},
        {@"YTLocalPlaybackController", @"shouldSkipBackgroundIneligiblePlaybackWithPolicy:", (IMP)YTMGlassShouldSkipIneligible, &OriginalShouldSkipIneligible},
        {@"YTLocalPlaybackController", @"pauseBackgroundIneligiblePlayback", (IMP)YTMGlassPauseIneligible, &OriginalPauseIneligible},
        {@"YTLocalPlaybackController", @"skipBackgroundIneligiblePlayback", (IMP)YTMGlassSkipIneligible, &OriginalSkipIneligible},
        {@"YTLocalPlaybackController", @"maybeStopBackgroundPlayback", (IMP)YTMGlassMaybeStopBackground, &OriginalMaybeStopBackground},
        {@"YTMBackgroundUpsellNotificationController", @"maybeScheduleBackgroundUpsellNotification", (IMP)YTMGlassScheduleUpsellNotification, &OriginalScheduleUpsellNotification},
        {@"YTMBackgroundUpsellNotificationController", @"upsellNotificationTriggerOnBackground", (IMP)YTMGlassUpsellNotificationTrigger, &OriginalUpsellNotificationTrigger},
        {@"YTPlayerStatus", @"initWithExternalPlayback:backgroundPlayback:inlinePlaybackActive:layout:userAudioOnlyModeActive:embargoActive:embargoStatusToken:clipID:accountLinkState:muted:pictureInPicture:playlistLoopStatus:", (IMP)YTMGlassPlayerStatusInitHook, &OriginalPlayerStatusInit},
    };
    NSUInteger count = sizeof(hooks) / sizeof(hooks[0]), installed = 0;
    if (YTMGlassMusicPiP()) {
        struct { NSString *cls; NSString *sel; IMP imp; IMP *orig; } pip[] = {
            {@"YTIIosMediaHotConfig", @"enablePictureInPicture", (IMP)YTMGlassPiPHotEnabled, &OriginalPiPHotEnabled},
            {@"YTIIosMediaHotConfig", @"enablePipForNonBackgroundableContent", (IMP)YTMGlassPiPNonBackgroundable, &OriginalPiPNonBackgroundable},
            {@"YTIIosMediaHotConfig", @"enablePipForNonPremiumUsers", (IMP)YTMGlassPiPNonPremium, &OriginalPiPNonPremium},
            {@"YTBackgroundabilityPolicyImpl", @"isPlayableInPictureInPictureByUserSettings", (IMP)YTMGlassPiPUserSettings, &OriginalPiPUserSettings},
            {@"YTPlayerPIPController", @"canEnablePictureInPicture", (IMP)YTMGlassPiPCanEnable, &OriginalPiPCanEnable},
            {@"YTIPlayabilityStatus", @"isPlayableInPictureInPicture", (IMP)YTMGlassPiPStatusPlayable, &OriginalPiPStatusPlayable},
            {@"YTIPlayabilityStatus", @"hasPictureInPicture", (IMP)YTMGlassPiPStatusHas, &OriginalPiPStatusHas},
            {@"MLPIPControllerImpl", @"pictureInPictureSupported", (IMP)YTMGlassPiPSupported, &OriginalPiPSupported},
            {@"YTIHamplayerHotConfig", @"renderViewType", (IMP)YTMGlassPiPRenderHot, &OriginalPiPRenderHot},
            {@"YTIHamplayerConfig", @"renderViewType", (IMP)YTMGlassPiPRenderConfig, &OriginalPiPRenderConfig},
            {@"YTPlayerPIPController", @"isPlayableInPictureInPicture:", (IMP)YTMGlassPiPPlayable, &OriginalPiPPlayable},
            {@"YTPlayerPIPController", @"didStartPictureInPicture", (IMP)YTMGlassPiPDidStart, &OriginalPiPDidStart},
            {@"YTPlayerPIPController", @"pictureInPictureFailedToStartWithError:", (IMP)YTMGlassPiPFailed, &OriginalPiPFailed},
            {@"YTPlayerPIPController", @"appWillResignActive", (IMP)YTMGlassPiPResign, &OriginalPiPResign},
        };
        NSUInteger pipInstalled = 0, pipCount = sizeof(pip) / sizeof(pip[0]);
        for (NSUInteger i = 0; i < pipCount; i++) {
            if (YTMGlassInstallInstanceHook(pip[i].cls, pip[i].sel, pip[i].imp, pip[i].orig)) pipInstalled++;
        }
        YTMGlassDownloadLog(@"pip", @"hooks %lu/%lu", (unsigned long)pipInstalled, (unsigned long)pipCount);
    }
    NSMutableArray *missing = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) {
        if (YTMGlassInstallInstanceHook(hooks[i].cls, hooks[i].sel, hooks[i].imp, hooks[i].orig)) installed++;
        else [missing addObject:[NSString stringWithFormat:@"%@ %@", hooks[i].cls, hooks[i].sel]];
    }
    YTMGlassDownloadLog(@"music", @"playback hooks %lu/%lu missing=%@", (unsigned long)installed,
                      (unsigned long)count, missing);
}
