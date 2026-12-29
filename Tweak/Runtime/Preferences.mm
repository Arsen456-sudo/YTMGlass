#import "Preferences.h"
#import "Localization.h"
#import "../Features/Downloads/SABRDownloader.h"

#import <UIKit/UIKit.h>

NSString * const YTMGlassMasterEnabledKey = @"YTMGlass.Preference.Enabled";
NSString * const YTMGlassOLEDKey = @"YTMGlass.Preference.Appearance.OLED";
NSString * const YTMGlassNoAdsKey = @"YTMGlass.Preference.Ads.Blocking";
NSString * const YTMGlassSponsorBlockKey = @"YTMGlass.Preference.SponsorBlock.Enabled";
NSString * const YTMGlassDownloadKey = @"YTMGlass.Preference.Downloads.Enabled";
NSString * const YTMGlassBackgroundPlaybackKey = @"YTMGlass.Preference.Playback.BackgroundAudio";
NSString * const YTMGlassPiPKey = @"YTMGlass.Preference.Player.PiP";
NSString * const YTMGlassPiPButtonOnlyKey = @"YTMGlass.Preference.Player.PiPButtonOnly";
NSString * const YTMGlassFullscreenOrientationKey = @"YTMGlass.Preference.Player.FullscreenOrientation";
NSString * const YTMGlassSpeedKey = @"YTMGlass.Preference.Player.SpeedControls";
NSString * const YTMGlassLoopKey = @"YTMGlass.Preference.Player.Loop";
NSString * const YTMGlassSleepTimerKey = @"YTMGlass.Preference.Player.SleepTimer";
NSString * const YTMGlassPreferencesDidChangeNotification =
    @"YTMGlassPreferencesDidChangeNotification";

static NSUserDefaults *YTMGlassDefaults(void) {
    return NSUserDefaults.standardUserDefaults;
}

static void YTMGlassAnnouncePreferenceChange(NSString *key) {
    if (key.length == 0) return;
    if ([key isEqualToString:@"YTMGlass.Preference.Language"]) {
        YTMGlassResetLocalizationCache();
    }
    void (^post)(void) = ^{
        [NSNotificationCenter.defaultCenter
            postNotificationName:YTMGlassPreferencesDidChangeNotification
                          object:nil
                        userInfo:@{@"key": key}];
    };
    if (NSThread.isMainThread) {
        post();
    } else {
        dispatch_async(dispatch_get_main_queue(), post);
    }
}

void YTMGlassRegisterDefaults(void) {
    id legacyBrightnessSide = [YTMGlassDefaults()
        objectForKey:@"YTMGlass.Preference.Gestures.BrightnessSide"];
    id legacyVolumeSide = [YTMGlassDefaults()
        objectForKey:@"YTMGlass.Preference.Gestures.VolumeSide"];
    BOOL hasLeftAction = [YTMGlassDefaults()
        objectForKey:@"YTMGlass.Preference.Gestures.LeftAction"] != nil;
    BOOL hasRightAction = [YTMGlassDefaults()
        objectForKey:@"YTMGlass.Preference.Gestures.RightAction"] != nil;
    id legacyDownloadButton = [YTMGlassDefaults()
        objectForKey:@"YTMGlass.Preference.Downloads.Enabled"];
    BOOL hasPlacement = [YTMGlassDefaults()
        objectForKey:@"YTMGlass.Preference.Downloads.Placement"] != nil;
    [YTMGlassDefaults() registerDefaults:@{
        YTMGlassMasterEnabledKey: @YES,
        @"YTMGlass.Preference.Music.AskMusicButtonHidden": @YES,
        YTMGlassNoAdsKey: @YES,
        @"YTMGlass.Preference.Tabs.DuoNativeBar": @NO,
        @"YTMGlass.Preference.Music.DuoLayout": @YES,
        @"YTMGlass.Preference.Music.SaveCover": @NO,
        @"YTMGlass.Preference.Music.TranslateLyrics": @NO,
        // Music's Upgrade tab only sells Premium; hidden unless turned back on.
        @"YTMGlass.Preference.Tabs.Hidden.Upgrade": @YES,
        @"YTMGlass.Preference.Player.DuoDeskSplit": @NO,
        @"YTMGlass.Preference.Player.DuoStatusBarHidden": @NO,
        YTMGlassOLEDKey: @NO,
        YTMGlassDownloadKey: @NO,
        YTMGlassBackgroundPlaybackKey: @YES,
        YTMGlassPiPKey: @NO,
        YTMGlassPiPButtonOnlyKey: @NO,
        YTMGlassSpeedKey: @NO,
        YTMGlassLoopKey: @NO,
        @"YTMGlass.Preference.Player.QualityButton": @NO,
        @"YTMGlass.Preference.Player.QualityButtonStyle": @0,
        @"YTMGlass.Preference.Playback.YouThereDisabled": @NO,
        @"YTMGlass.Preference.Playback.BlockHeartbeat": @NO,
        @"YTMGlass.Preference.Player.AutoFullscreen": @NO,
        @"YTMGlass.Preference.Player.AutoFullscreenDuoOpenOnly": @NO,
        @"YTMGlass.Preference.Player.FullscreenOnUnfold": @NO,
        YTMGlassFullscreenOrientationKey: @(YTMGlassFullscreenOrientationNeither),
        @"YTMGlass.Preference.Player.ExitFullscreenAtEnd": @NO,
        @"YTMGlass.Preference.Player.NotchSafeVideo": @NO,
        @"YTMGlass.Preference.Player.DuoAvoidCameraHole": @NO,
        @"YTMGlass.Preference.Player.AmbientDisabled": @NO,
        @"YTMGlass.Preference.Feed.AISummariesHidden": @NO,
        @"YTMGlass.Preference.Gestures.SwipeToSeek": @NO,
        @"YTMGlass.Preference.Gestures.SwipeSeekRange": @90,
        @"YTMGlass.Preference.Gestures.SwipeSeekWholeLimit": @0,
        @"YTMGlass.Preference.Playback.CustomDoubleTap": @NO,
        @"YTMGlass.Preference.Playback.TapToSeek": @NO,
        @"YTMGlass.Preference.Sharing.NativeSheet": @NO,
        @"YTMGlass.Preference.Playback.OpenPaused": @NO,
        @"YTMGlass.Preference.Playback.Transcript": @NO,
        @"YTMGlass.Preference.Downloads.Subtitles": @NO,
        @"YTMGlass.Preference.Playback.CaptionLanguage": @"",
        @"YTMGlass.Preference.Shorts.PinchFullscreen": @NO,
        @"YTMGlass.Preference.Shorts.RemixHidden": @NO,
        @"YTMGlass.Preference.Shorts.ShareHidden": @NO,
        @"YTMGlass.Preference.Shorts.SaveHidden": @NO,
        @"YTMGlass.Preference.Downloads.PlaylistEnabled": @NO,
        // Music: downloads from the ⋯ menu and the Download button, on by default.
        @"YTMGlass.Preference.Downloads.Placement": @2,
        @"YTMGlass.Preference.Shorts.CommentsHidden": @NO,
        @"YTMGlass.Preference.Shorts.LikeHidden": @NO,
        @"YTMGlass.Preference.Shorts.SoundHidden": @NO,
        @"YTMGlass.Preference.Shorts.AskHidden": @NO,
        @"YTMGlass.Preference.Shorts.LensHidden": @NO,
        @"YTMGlass.Preference.Shorts.LiveHidden": @NO,
        @"YTMGlass.Preference.Shorts.PostsHidden": @NO,
        @"YTMGlass.Preference.Shorts.DownloadPosition": @0,
        @"YTMGlass.Preference.Overlay.ProductsHidden": @NO,
        @"YTMGlass.Preference.Player.HoldSpeedSwipe": @NO,
        @"YTMGlass.Preference.Shorts.AutoScrollWaitForComments": @NO,
        @"YTMGlass.Preference.Overlay.MoreVideosHidden": @NO,
        @"YTMGlass.Preference.Fullscreen.LikeHidden": @NO,
        @"YTMGlass.Preference.Fullscreen.DislikeHidden": @NO,
        @"YTMGlass.Preference.Fullscreen.CommentsHidden": @NO,
        @"YTMGlass.Preference.Fullscreen.SaveHidden": @NO,
        @"YTMGlass.Preference.Fullscreen.ShareHidden": @NO,
        @"YTMGlass.Preference.Fullscreen.AskHidden": @NO,
        @"YTMGlass.Preference.Fullscreen.OverflowHidden": @NO,
        @"YTMGlass.Preference.Feed.CommunityPostsHidden": @NO,
        @"YTMGlass.Preference.Feed.ChannelPostsKept": @NO,
        @"YTMGlass.Preference.Feed.HorizontalShelvesHidden": @NO,
        @"YTMGlass.Preference.Feed.MixesHidden": @NO,
        @"YTMGlass.Preference.Feed.HomeLiveHidden": @NO,
        @"YTMGlass.Preference.Feed.PlayablesHidden": @NO,
        @"YTMGlass.Preference.Navigation.MessagesHidden": @NO,
        @"YTMGlass.Preference.Navigation.HoldSearchOpenLink": @NO,
        @"YTMGlass.Preference.ActionBar.LikeHidden": @NO,
        @"YTMGlass.Preference.ActionBar.DislikeHidden": @NO,
        @"YTMGlass.Preference.ActionBar.ReturnDislike": @NO,
        @"YTMGlass.Preference.ActionBar.ReturnDislikeVotes": @NO,
        @"YTMGlass.Preference.Shorts.DislikeCount": @NO,
        @"YTMGlass.Preference.ActionBar.ShareHidden": @NO,
        @"YTMGlass.Preference.ActionBar.DownloadHidden": @NO,
        @"YTMGlass.Preference.ActionBar.SaveHidden": @NO,
        @"YTMGlass.Preference.ActionBar.ClipHidden": @NO,
        @"YTMGlass.Preference.ActionBar.RemixHidden": @NO,
        @"YTMGlass.Preference.ActionBar.ThanksHidden": @NO,
        @"YTMGlass.Preference.ActionBar.HypeHidden": @NO,
        @"YTMGlass.Preference.ActionBar.ReportHidden": @NO,
        @"YTMGlass.Preference.ActionBar.AskHidden": @NO,
        @"YTMGlass.Preference.ActionBar.OverflowHidden": @NO,
        @"YTMGlass.Preference.Overlay.FullscreenActionsHidden": @NO,
        @"YTMGlass.Preference.Player.HoldSpeedEnabled": @NO,
        @"YTMGlass.Preference.Player.HoldSpeedRate": @2.0,
        @"YTMGlass.Preference.Gestures.LandscapeOnly": @NO,
        @"YTMGlass.Preference.Profiles.Preview": @YES,
        @"YTMGlass.Preference.Posts.SaveImage": @YES,
        @"YTMGlass.Preference.Downloads.SaveLocation": @0,
        @"YTMGlass.Preference.Appearance.LaunchAnimationDisabled": @NO,
        @"YTMGlass.Preference.Appearance.ClassicFont": @NO,
        @"YTMGlass.Preference.Overlay.CommentGIFsHidden": @NO,
        @"YTMGlass.Preference.Player.StartRate": @0,
        @"YTMGlass.Preference.Player.CustomRate": @1.5,
        @"YTMGlass.Preference.Playback.DoubleTapSeconds": @10.0,
        @"YTMGlass.Preference.Gestures.HoldSeekSeconds": @10.0,
        @"YTMGlass.Preference.Gestures.VolumeSide": @2,
        @"YTMGlass.Preference.Gestures.BrightnessSide": @2,
        @"YTMGlass.Preference.Gestures.Enabled": @NO,
        @"YTMGlass.Preference.Gestures.ActivationArea": @20.0,
        @"YTMGlass.Preference.Gestures.LeftAction": @0,
        @"YTMGlass.Preference.Gestures.RightAction": @0,
        @"YTMGlass.Preference.Gestures.HUDEnabled": @YES,
        @"YTMGlass.Preference.Gestures.HUDSize": @1,
        @"YTMGlass.Preference.Gestures.HUDPosition": @0,
        @"YTMGlass.Preference.Tabs.Startup": @"",
        @"YTMGlass.Preference.Feed.HomeTabsHidden": @NO,
        @"YTMGlass.Preference.Shorts.LimitEnabled": @NO,
        @"YTMGlass.Preference.Shorts.FeedHidden": @NO,
        @"YTMGlass.Preference.Shorts.HomeKept": @NO,
        @"YTMGlass.Preference.Shorts.SubscriptionsKept": @NO,
        @"YTMGlass.Preference.Shorts.SearchKept": @NO,
        @"YTMGlass.Preference.Shorts.ChannelsKept": @NO,
        @"YTMGlass.Preference.Playback.HLSMode": @NO,
        @"YTMGlass.Preference.Playback.Fix": @NO,
        @"YTMGlass.Preference.Shorts.LimitCount": @20,
        @"YTMGlass.Preference.Tabs.FrostedHidden": @NO,
        @"YTMGlass.Preference.Tabs.GlassMinimize": @NO,
        @"YTMGlass.Preference.Tabs.SelectedTint": @0,
        @"YTMGlass.Preference.Glass.Menus": @YES,
        @"YTMGlass.Preference.Glass.Notices": @NO,
        @"YTMGlass.Preference.Glass.Player": @YES,
        @"YTMGlass.Preference.Playback.WiFiQuality": @0,
        @"YTMGlass.Preference.Playback.CellularQuality": @0,
        @"YTMGlass.Preference.Playback.AirPlayWiFiQuality": @(-1),
        @"YTMGlass.Preference.Playback.AirPlayCellularQuality": @(-1),
        @"YTMGlass.Preference.Playback.LowPowerQuality": @(-1),
        @"YTMGlass.Preference.SponsorBlock.Mode": @0,
        @"YTMGlass.Preference.SponsorBlock.SkipAlertSeconds": @4.0,
        @"YTMGlass.Preference.SponsorBlock.UnskipAlertSeconds": @4.0,
        @"YTMGlass.Preference.Downloads.ClearOnStartup": @NO,
        @"YTMGlass.Preference.Tabs.Hidden.Create": @YES,
        @"YTMGlass.Preference.Tabs.Hidden.Music": @YES,
        @"YTMGlass.Preference.Tabs.Hidden.Live": @YES,
        @"YTMGlass.Preference.Tabs.Hidden.Gaming": @YES,
        @"YTMGlass.Preference.Tabs.Hidden.News": @YES,
        @"YTMGlass.Preference.Tabs.Hidden.Posts": @YES,
        @"YTMGlass.Preference.Tabs.Hidden.Sports": @YES,
        @"YTMGlass.Preference.Tabs.Hidden.Learning": @YES,
        @"YTMGlass.Preference.Tabs.Hidden.Fashion": @YES,
        @"YTMGlass.Preference.Tabs.Hidden.Playlists": @YES,
        @"YTMGlass.Preference.Tabs.Hidden.History": @YES,
        @"YTMGlass.Preference.Tabs.Hidden.Notifs": @YES,
        @"YTMGlass.Preference.Tabs.Hidden.WatchLater": @YES,
        @"YTMGlass.Preference.Tabs.Hidden.CustomPlaylist": @YES,
        @"YTMGlass.Preference.Glass.ArtworkCurve": @YES,
        @"YTMGlass.Preference.Tabs.Order": @[@"home", @"explore", @"samples", @"library", @"upgrade", @"search"]
    }];
    // Apply once to saved tab orders too. Later edits in the tab editor win.
    NSUserDefaults *defaults = YTMGlassDefaults();
    if (![defaults boolForKey:@"YTMGlass.TabOrder.v1"]) {
        NSString *key = @"YTMGlass.Preference.Tabs.Order";
        NSMutableArray *tabs = [[defaults arrayForKey:key] mutableCopy];
        [tabs removeObject:@"search"];
        [tabs removeObject:@"explore"];
        [tabs insertObject:@"explore" atIndex:MIN((NSUInteger)1, tabs.count)];
        [tabs addObject:@"search"];
        [defaults setObject:tabs forKey:key];
        [defaults setBool:YES forKey:@"YTMGlass.TabOrder.v1"];
    }
    if (!hasPlacement && [legacyDownloadButton boolValue]) {
        [YTMGlassDefaults() setInteger:1
                              forKey:@"YTMGlass.Preference.Downloads.Placement"];
    }
    if ((!hasLeftAction || !hasRightAction) &&
        (legacyBrightnessSide != nil || legacyVolumeSide != nil)) {
        NSInteger brightness = legacyBrightnessSide != nil
            ? [legacyBrightnessSide integerValue] : 2;
        NSInteger volume = legacyVolumeSide != nil
            ? [legacyVolumeSide integerValue] : 2;
        BOOL leftBrightness = brightness == 1;
        BOOL rightBrightness = brightness == 0;
        BOOL leftVolume = volume == 1 || volume == 3;
        BOOL rightVolume = volume == 0 || volume == 3;
        NSInteger leftAction = leftBrightness && leftVolume
            ? 3 : (leftVolume ? 2 : (leftBrightness ? 1 : 0));
        NSInteger rightAction = rightBrightness && rightVolume
            ? 3 : (rightVolume ? 2 : (rightBrightness ? 1 : 0));
        if (!hasLeftAction) {
            [YTMGlassDefaults() setInteger:leftAction
                                  forKey:@"YTMGlass.Preference.Gestures.LeftAction"];
        }
        if (!hasRightAction) {
            [YTMGlassDefaults() setInteger:rightAction
                                   forKey:@"YTMGlass.Preference.Gestures.RightAction"];
        }
    }
    [YTMGlassDefaults() setBool:YES forKey:YTMGlassMasterEnabledKey];
    if ([YTMGlassDefaults() objectForKey:@"YTMGlass.Preference.Shorts.ProductsHidden"] != nil) {
        if ([YTMGlassDefaults() boolForKey:@"YTMGlass.Preference.Shorts.ProductsHidden"]) {
            [YTMGlassDefaults() setBool:YES
                               forKey:@"YTMGlass.Preference.Overlay.ProductsHidden"];
        }
        [YTMGlassDefaults() removeObjectForKey:@"YTMGlass.Preference.Shorts.ProductsHidden"];
    }
    if ([YTMGlassDefaults() boolForKey:@"YTMGlass.Preference.Downloads.ClearOnStartup"]) {
        NSDate *lastClear = [YTMGlassDefaults() objectForKey:@"YTMGlass.Preference.Downloads.LastCacheClear"];
        if (![lastClear isKindOfClass:NSDate.class] ||
            -lastClear.timeIntervalSinceNow >= 86400.0) {
            NSURL *cache = [YTMGlassApplicationSupportDirectory()
                URLByAppendingPathComponent:@"Cache"
                                isDirectory:YES];
            [NSFileManager.defaultManager removeItemAtURL:cache error:nil];
            YTMGlassPurgeSystemCaches();
            [YTMGlassDefaults() setObject:NSDate.date
                                 forKey:@"YTMGlass.Preference.Downloads.LastCacheClear"];
        }
    }
    YTMGlassPurgeDownloadScratch(NO);
}

NSInteger YTMGlassDownloadPlacement(void) {
    return [YTMGlassDefaults() integerForKey:@"YTMGlass.Preference.Downloads.Placement"];
}

BOOL YTMGlassDownloadsEnabled(void) {
    return YTMGlassDownloadPlacement() != 0;
}

BOOL YTMGlassMasterEnabled(void) {
    return YES;
}

BOOL YTMGlassFeatureEnabled(NSString *key) {
    if (!YTMGlassMasterEnabled() || key.length == 0) {
        return NO;
    }
    return [YTMGlassDefaults() boolForKey:key];
}

BOOL YTMGlassOLEDActive(UITraitCollection *traits) {
    if (!YTMGlassFeatureEnabled(YTMGlassOLEDKey)) {
        return NO;
    }
    UITraitCollection *current = traits;
    if (current == nil) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class] ||
                scene.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (window.isKeyWindow) {
                    current = window.traitCollection;
                    break;
                }
            }
            if (current != nil) break;
        }
    }
    current = current ?: UIScreen.mainScreen.traitCollection;
    return current.userInterfaceStyle == UIUserInterfaceStyleDark;
}

UIColor *YTMGlassInterfaceBackgroundColor(UITraitCollection *traits) {
    if (YTMGlassOLEDActive(traits)) return UIColor.blackColor;
    UIUserInterfaceStyle style = traits.userInterfaceStyle;
    if (style == UIUserInterfaceStyleUnspecified) {
        style = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    }
    return style == UIUserInterfaceStyleDark
        ? [UIColor colorWithWhite:0.075 alpha:1.0]
        : UIColor.whiteColor;
}

UIColor *YTMGlassInterfaceSurfaceColor(UITraitCollection *traits) {
    if (YTMGlassOLEDActive(traits)) {
        return UIColor.blackColor;
    }
    UIUserInterfaceStyle style = traits.userInterfaceStyle;
    if (style == UIUserInterfaceStyleUnspecified) {
        style = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    }
    return style == UIUserInterfaceStyleDark
        ? [UIColor colorWithWhite:0.16 alpha:1.0]
        : [UIColor colorWithWhite:0.95 alpha:1.0];
}

BOOL YTMGlassSponsorBlockEnabled(void) {
    if (!YTMGlassMasterEnabled()) {
        return NO;
    }

    return [YTMGlassDefaults() boolForKey:YTMGlassSponsorBlockKey];
}

void YTMGlassSetPreference(NSString *key, BOOL enabled) {
    if (key.length == 0) {
        return;
    }

    if ([key isEqualToString:YTMGlassMasterEnabledKey]) {
        [YTMGlassDefaults() setBool:YES forKey:key];
        YTMGlassAnnouncePreferenceChange(key);
        return;
    }
    [YTMGlassDefaults() setBool:enabled forKey:key];
    YTMGlassAnnouncePreferenceChange(key);
}

id YTMGlassPreferenceObject(NSString *key) {
    if (key.length == 0) {
        return nil;
    }
    return [YTMGlassDefaults() objectForKey:key];
}

void YTMGlassSetPreferenceObject(NSString *key, id value) {
    if (key.length == 0) {
        return;
    }
    if (value == nil) {
        [YTMGlassDefaults() removeObjectForKey:key];
    } else {
        [YTMGlassDefaults() setObject:value forKey:key];
    }
    YTMGlassAnnouncePreferenceChange(key);
}

static NSString *YTMGlassRelativeStoragePath(NSURL *URL, NSURL *baseURL) {
    NSString *path = URL.URLByResolvingSymlinksInPath.path.stringByStandardizingPath;
    NSString *base = baseURL.URLByResolvingSymlinksInPath.path.stringByStandardizingPath;
    NSString *prefix = [base stringByAppendingString:@"/"];
    if (![path hasPrefix:prefix]) return nil;
    return [path substringFromIndex:prefix.length];
}

static void YTMGlassRepairDownloads(NSURL *root) {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *downloads = [root URLByAppendingPathComponent:@"Downloads" isDirectory:YES];
    NSArray<NSURL *> *items = [[manager enumeratorAtURL:downloads
        includingPropertiesForKeys:@[NSURLIsDirectoryKey]
                           options:0 errorHandler:nil] allObjects];
    for (NSURL *source in items) {
        NSNumber *directory = nil;
        [source getResourceValue:&directory forKey:NSURLIsDirectoryKey error:nil];
        if (directory.boolValue) continue;
        NSString *relative = YTMGlassRelativeStoragePath(source, downloads);
        NSArray<NSString *> *components = relative.pathComponents;
        NSUInteger categoryIndex = NSNotFound;
        NSString *category = nil;
        for (NSUInteger index = 0; index < components.count; index++) {
            for (NSString *candidate in @[@"Video", @"Audio", @"Shorts"]) {
                if ([components[index] caseInsensitiveCompare:candidate] == NSOrderedSame) {
                    categoryIndex = index;
                    category = candidate;
                    break;
                }
            }
            if (categoryIndex != NSNotFound) break;
        }
        if (categoryIndex == NSNotFound || categoryIndex + 1 >= components.count) continue;
        NSURL *target = [downloads URLByAppendingPathComponent:category isDirectory:YES];
        for (NSUInteger index = categoryIndex + 1; index < components.count; index++) {
            target = [target URLByAppendingPathComponent:components[index]];
        }
        if ([source.URLByResolvingSymlinksInPath.path
                isEqualToString:target.URLByResolvingSymlinksInPath.path]) continue;
        [manager createDirectoryAtURL:target.URLByDeletingLastPathComponent
          withIntermediateDirectories:YES attributes:nil error:nil];
        if ([manager fileExistsAtPath:target.path]) {
            [manager removeItemAtURL:source error:nil];
        } else {
            [manager moveItemAtURL:source toURL:target error:nil];
        }
    }
    for (NSString *name in @[@"Downloads", @"ownloads"]) {
        [manager removeItemAtURL:[downloads URLByAppendingPathComponent:name isDirectory:YES]
                           error:nil];
    }
}

NSUInteger YTMGlassPurgeSystemCaches(void) {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSArray<NSURL *> *roots = [manager URLsForDirectory:NSCachesDirectory
                                             inDomains:NSUserDomainMask];
    NSUInteger freed = 0;
    for (NSURL *root in roots) {
        NSArray<NSURL *> *entries = [manager contentsOfDirectoryAtURL:root
            includingPropertiesForKeys:@[NSURLTotalFileAllocatedSizeKey]
                               options:0 error:nil];
        for (NSURL *entry in entries) {
            NSDirectoryEnumerator *walker = [manager enumeratorAtURL:entry
                includingPropertiesForKeys:@[NSURLTotalFileAllocatedSizeKey]
                                   options:0 errorHandler:nil];
            NSNumber *own = nil;
            [entry getResourceValue:&own forKey:NSURLTotalFileAllocatedSizeKey
                              error:nil];
            freed += own.unsignedIntegerValue;
            for (NSURL *child in walker) {
                NSNumber *size = nil;
                [child getResourceValue:&size
                                 forKey:NSURLTotalFileAllocatedSizeKey error:nil];
                freed += size.unsignedIntegerValue;
            }
            [manager removeItemAtURL:entry error:nil];
        }
    }
    return freed;
}

NSURL *YTMGlassApplicationSupportDirectory(void) {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSURL *documents = [manager URLsForDirectory:NSDocumentDirectory
                                        inDomains:NSUserDomainMask].firstObject;
    NSURL *directory = [documents URLByAppendingPathComponent:@"YTMGlass"
                                                   isDirectory:YES];
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURL *support = [manager URLsForDirectory:NSApplicationSupportDirectory
                                         inDomains:NSUserDomainMask].firstObject;
        NSURL *legacy = [support URLByAppendingPathComponent:@"YTMGlass"
                                                  isDirectory:YES];
        BOOL targetExists = [manager fileExistsAtPath:directory.path];
        if (!targetExists && [manager fileExistsAtPath:legacy.path]) {
            [manager moveItemAtURL:legacy toURL:directory error:nil];
        }
        [manager createDirectoryAtURL:directory
          withIntermediateDirectories:YES
                           attributes:nil
                                error:nil];
        if ([manager fileExistsAtPath:legacy.path]) {
            NSDirectoryEnumerator<NSURL *> *items = [manager
                enumeratorAtURL:legacy
     includingPropertiesForKeys:@[NSURLIsDirectoryKey]
                        options:0
                   errorHandler:nil];
            for (NSURL *source in items) {
                NSString *relative = YTMGlassRelativeStoragePath(source, legacy);
                if (relative.length == 0) continue;
                NSURL *destination = [directory URLByAppendingPathComponent:relative];
                NSNumber *isDirectory = nil;
                [source getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:nil];
                if (isDirectory.boolValue) {
                    [manager createDirectoryAtURL:destination
                      withIntermediateDirectories:YES attributes:nil error:nil];
                } else if (![manager fileExistsAtPath:destination.path]) {
                    [manager createDirectoryAtURL:destination.URLByDeletingLastPathComponent
                      withIntermediateDirectories:YES attributes:nil error:nil];
                    [manager moveItemAtURL:source toURL:destination error:nil];
                }
            }
            [manager removeItemAtURL:legacy error:nil];
        }
        YTMGlassRepairDownloads(directory);
    });
    return directory;
}
