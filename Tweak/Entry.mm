#import "Features/Experiments/ExperimentFlags.h"
#import "YTMGlass.h"
#import "Features/Downloads/SABRDownloader.h"
#import "Features/Downloads/DownloadLog.h"
#import "Runtime/Preferences.h"
#import "Features/Playback/YouTubeVolume.h"

#import <UIKit/UIKit.h>

#ifndef YTMGlass_COMBINED_SABR
#define YTMGlass_COMBINED_SABR 0
#endif

NSString * const YTMGlassVersion = @YTMGlass_VERSION_STRING;

// Developer: names in YTMGlass.Preference.Developer.SkipModules are not installed.
#define YTMGlass_MODULE(name) do { \
    if (![skip containsObject:@#name]) name(); \
    else YTMGlassDownloadLog(@"modules", @"skipped %s", #name); \
} while (0)

static void YTMGlassInstallModules(void) {
    NSArray *skip = [NSUserDefaults.standardUserDefaults arrayForKey:@"YTMGlass.Preference.Developer.SkipModules"] ?: @[];
    YTMGlass_MODULE(YTMGlassInstallSideloadCompatibilityHooks);
    YTMGlass_MODULE(YTMGlassInstallCastCompatibilityHooks);
    YTMGlass_MODULE(YTMGlassInstallAdsHooks);
    YTMGlass_MODULE(YTMGlassInstallPromoHooks);
    YTMGlass_MODULE(YTMGlassInstallSponsorBlockHooks);
    YTMGlass_MODULE(YTMGlassInstallMusicPlaybackHooks);
    YTMGlass_MODULE(YTMGlassInstallMusicPlayerHooks);
    YTMGlass_MODULE(YTMGlassInstallMusicInterfaceHooks);
    YTMGlass_MODULE(YTMGlassInstallMusicExtrasHooks);
    YTMGlass_MODULE(YTMGlassInstallTabBarHooks);
    YTMGlass_MODULE(YTMGlassInstallDuoTabBarHooks);
    YTMGlass_MODULE(YTMGlassInstallPlaybackFixHooks);
    YTMGlass_MODULE(YTMGlassInstallDownloadHooks);
    YTMGlass_MODULE(YTMGlassInstallMusicDownloadHooks);
    YTMGlass_MODULE(YTMGlassInstallLinkCleaningHooks);
    YTMGlass_MODULE(YTMGlassSABRRestoreSeed);
    YTMGlass_MODULE(YTMGlassRestorePlayerRequest);
    YTMGlass_MODULE(YTMGlassInstallStreamingHooks);
    YTMGlass_MODULE(YTMGlassInstallHLSPlaybackHooks);
    YTMGlass_MODULE(YTMGlassInstallTVPlaybackHooks);
    YTMGlass_MODULE(YTMGlassInstallReturnDislikeHooks);
    YTMGlass_MODULE(YTMGlassInstallMusicActionBarHooks);
    YTMGlass_MODULE(YTMGlassInstallMusicMenuHooks);
    YTMGlass_MODULE(YTMGlassInstallCommentGIFHooks);
    YTMGlass_MODULE(YTMGlassInstallMusicSettingsEntryHooks);
    YTMGlass_MODULE(YTMGlassInstallUpdateCheck);
    YTMGlass_MODULE(YTMGlassInstallYouTubeVolumeHooks);
    YTMGlass_MODULE(YTMGlassInstallMusicGestureHooks);
    YTMGlass_MODULE(YTMGlassInstallMusicLightThemeHooks);
    YTMGlass_MODULE(YTMGlassInstallLowContrastHooks);
    // Last, so it can tell which flags YTMGlass already hooks.
    YTMGlass_MODULE(YTMGlassInstallExperimentHooks);
}

__attribute__((constructor))
static void YTMGlassEntryPoint(void) {
    @autoreleasepool {
        YTMGlassClearDownloadLog();
        YTMGlassRegisterDefaults();
        YTMGlassScheduleFirstLaunch();
        YTMGlassInstallModules();
    }
}
