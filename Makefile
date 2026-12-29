ARCHS = arm64
TARGET = iphone:clang:latest:15.0
THEOS_PACKAGE_SCHEME ?= rootless

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = YTMGlass

YTMGlass_FILES = \
	Tweak/Entry.mm \
	Tweak/Runtime/Hooking.mm \
	Tweak/Runtime/Preferences.mm \
	Tweak/Runtime/Localization.mm \
	Tweak/UI/Assets.mm \
	Tweak/UI/Notice.mm \
	Tweak/UI/OverlayButtonHost.mm \
	Tweak/UI/OverlayButtonLayout.mm \
	Tweak/Features/Experiments/ExperimentFlags.mm \
	Tweak/Features/Appearance/LowContrast.mm \
	Tweak/Settings/YTMGlassExperimentsController.mm \
	Tweak/Features/Ads/AdsHooks.mm \
	Tweak/Features/Ads/PromoHooks.mm \
	Tweak/Features/SponsorBlock/SponsorClient.mm \
	Tweak/Features/SponsorBlock/SponsorPreferences.mm \
	Tweak/Features/SponsorBlock/SponsorHooks.mm \
	Tweak/Features/Downloads/StreamResolver.mm \
	Tweak/Features/Downloads/SABRDownloader.mm \
	Tweak/Features/Downloads/DirectDownloader.mm \
	Tweak/Features/Downloads/FFmpegMuxer.mm \
	Tweak/Features/Downloads/YTMGlassBackupManager.mm \
	Tweak/Features/Downloads/YTMGlassMediaImporter.mm \
	Tweak/Features/Downloads/MediaArtwork.mm \
	Tweak/Features/Downloads/DownloadLog.mm \
	Tweak/Features/Downloads/DownloadProgressView.mm \
	Tweak/Features/Downloads/DownloadCoordinator.mm \
	Tweak/Features/Downloads/DownloadSponsor.mm \
	Tweak/Features/Downloads/DownloadHooks.mm \
	Tweak/Features/Downloads/PlaylistDownloader.mm \
	Tweak/Features/Downloads/DownloadPlaylists.mm \
	Tweak/Features/Downloads/YTMGlassDownloadPlayerController.mm \
	Tweak/Features/Downloads/YTMGlassAudioPlayerController.mm \
	Tweak/Features/Interface/CommentGIFs.mm \
	Tweak/Features/Playback/PlaybackFixHooks.mm \
	Tweak/Features/Playback/PlaybackHeartbeat.mm \
	Tweak/Features/Playback/ChallengeSolver.mm \
	Tweak/Features/Playback/SleepTimerControls.mm \
	Tweak/Features/Playback/ProgressBarStyle.mm \
	Tweak/Features/Streaming/StreamingHooks.mm \
	Tweak/Features/Streaming/TVClient.mm \
	Tweak/Features/Streaming/HLSPlayback.mm \
	Tweak/Features/Streaming/TVPlayback.mm \
	Tweak/Features/Streaming/CastDiscovery.mm \
	Tweak/Features/Playback/RemoteSkip.mm \
	Tweak/Runtime/Availability.mm \
	Tweak/Features/Playback/SpeedControls.mm \
	Tweak/Features/Playback/YouTubeVolume.mm \
	Tweak/Features/Music/MusicGestures.mm \
	Tweak/Features/Music/MusicLightTheme.mm \
	Tweak/Features/Playback/CaptionControls.mm \
	Tweak/Features/Playback/TranscriptExport.mm \
	Tweak/Features/Compatibility/SideloadCompatibility.mm \
	Tweak/Features/Compatibility/CastCompatibility.mm \
	Tweak/Features/Onboarding/FirstLaunch.mm \
	Tweak/Features/Onboarding/UpdateCheck.mm \
	Tweak/Features/Navigation/TabBarHooks.mm \
	Tweak/Features/Navigation/DuoTabBar.mm \
	Vendor/DuoKit/DuoKit.m \
	Vendor/DuoKit/DuoMirroredTabBar.m \
	Vendor/DuoKit/DuoDeskPosture.m \
	Tweak/Features/Navigation/GlassChrome.mm \
	Tweak/Features/Navigation/GlassSheets.mm \
	Tweak/Features/Navigation/MenuChrome.mm \
	Tweak/Features/Playback/PlayerGlass.mm \
	Tweak/Features/Interface/ActionBarModel.mm \
	Tweak/Features/Interface/AiSListReport.mm \
	Tweak/Features/Interface/LinkCleaning.mm \
	Tweak/Features/Interface/ReturnDislike.mm \
	Tweak/Features/Interface/OpenLink.mm \
	Tweak/Features/Music/MusicPlaybackHooks.mm \
	Tweak/Features/Music/MusicPlayerHooks.mm \
	Tweak/Features/Music/MusicInterfaceHooks.mm \
	Tweak/Features/Music/MusicExtrasHooks.mm \
	Tweak/Features/Music/MusicDownloadHooks.mm \
	Tweak/Features/Music/MusicActionBar.mm \
	Tweak/Features/Music/MusicMenuHooks.mm \
	Tweak/Settings/MusicSettingsEntry.mm \
	Tweak/Settings/YTMGlassRootOptionsController.mm \
	Tweak/Settings/YTMGlassSettingsPages.mm \
	Tweak/Settings/YTMGlassSettingsSearch.mm \
	Tweak/Settings/YTMGlassTabEditorController.mm \
	Tweak/Settings/YTMGlassAppIconController.mm \
	Tweak/Settings/YTMGlassActionBarLayoutView.mm \
	Tweak/Settings/YTMGlassButtonLayoutView.mm \
	Tweak/Settings/YTMGlassDownloadsController.mm \
	Tweak/Settings/YTMGlassDownloadPlaylistController.mm

YTMGlass_CFLAGS = -fobjc-arc -Wall -Wextra -Werror=return-type -Wno-deprecated-declarations
YTMGlass_CFLAGS += -DYTMGlass_COMBINED_SABR=1
YTMGlass_CFLAGS += -DYTMGlass_VERSION_STRING=\"$(shell awk '/^Version:/ {print $$2}' $(THEOS_PROJECT_DIR)/control)\"
YTMGlass_CFLAGS += -Wno-module-import-in-extern-c
YTMGlass_CFLAGS += -I$(THEOS_PROJECT_DIR)/Vendor/FFmpeg/include
YTMGlass_CFLAGS += -I$(THEOS_PROJECT_DIR)/Vendor/DuoKit
YTMGlass_CCFLAGS = -std=c++17
YTMGlass_FRAMEWORKS = Foundation UIKit CoreText JavaScriptCore AVFoundation AVKit AudioToolbox Photos QuartzCore MediaPlayer Security SystemConfiguration UniformTypeIdentifiers VideoToolbox CoreMedia
YTMGlass_LIBRARIES = z icucore
YTMGlass_LDFLAGS = -Wl,-install_name,@rpath/YTMGlass.dylib
YTMGlass_LDFLAGS += $(THEOS_PROJECT_DIR)/Vendor/FFmpeg/lib/libavformat.a
YTMGlass_LDFLAGS += $(THEOS_PROJECT_DIR)/Vendor/FFmpeg/lib/libavcodec.a
YTMGlass_LDFLAGS += $(THEOS_PROJECT_DIR)/Vendor/FFmpeg/lib/libavutil.a
YTMGlass_LDFLAGS += $(THEOS_PROJECT_DIR)/Vendor/FFmpeg/lib/libswscale.a
YTMGlass_INSTALL_PATH = /Library/MobileSubstrate/DynamicLibraries

include $(THEOS_MAKE_PATH)/library.mk

after-all::
	@mkdir -p "$(THEOS_PROJECT_DIR)/dist"
	@cp "$(THEOS_OBJ_DIR)/YTMGlass.dylib" "$(THEOS_PROJECT_DIR)/dist/YTMGlass.dylib"

after-stage::
	@mkdir -p "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries" "$(THEOS_STAGING_DIR)/Library/Application Support"
	@cp -R "$(THEOS_PROJECT_DIR)/Resources/YTMGlass.bundle" "$(THEOS_STAGING_DIR)/Library/Application Support/YTMGlass.bundle"
	@cp "$(THEOS_PROJECT_DIR)/YTMGlass.plist" "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/YTMGlass.plist"
