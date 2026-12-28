#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"

#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static BOOL YTMGlassHasRememberedSource;
static NSMutableSet<NSString *> *YTMGlassAppliedKeys;
static NSMutableDictionary<NSString *, NSNumber *> *YTMGlassRestoredAt;
static const NSTimeInterval YTMGlassRestoreWindow = 4.0;
static NSMutableSet<NSString *> *YTMGlassFailedKeys;
static NSString *YTMGlassLastAppliedKey;

static BOOL YTMGlassCaptionKeyFailed(NSString *key) {
    if (key.length == 0 || YTMGlassFailedKeys == nil) return NO;
    @synchronized (YTMGlassFailedKeys) {
        return [YTMGlassFailedKeys containsObject:key];
    }
}

static NSString *YTMGlassCurrentVideoID(id player) {
    SEL selector = NSSelectorFromString(@"currentVideoID");
    if (![player respondsToSelector:selector]) return nil;
    id value = ((id (*)(id, SEL))objc_msgSend)(player, selector);
    return [value isKindOfClass:NSString.class] ? value : nil;
}
static NSTimeInterval YTMGlassCaptionBackoffUntil;

static __weak id YTMGlassRememberedTrack;
static NSString *YTMGlassRememberedVSSID;
static NSString *YTMGlassRememberedLanguage;
static long long YTMGlassRememberedSource;
static BOOL YTMGlassHasRememberedTrack;
static NSString *const YTMGlassCaptionsUserOffKey = @"YTMGlass.State.CaptionsUserOff";

static NSString *YTMGlassCaptionString(id track, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (track == nil || ![track respondsToSelector:selector]) return nil;
    id value = ((id (*)(id, SEL))objc_msgSend)(track, selector);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static id YTMGlassCaptionValueForKey(id receiver, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (receiver == nil || ![receiver respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(receiver, selector);
}

static void YTMGlassRememberTrack(id track, long long source) {
    YTMGlassRememberedTrack = track;
    YTMGlassRememberedVSSID = [YTMGlassCaptionString(track, @"VSSID") copy];
    YTMGlassRememberedLanguage = [YTMGlassCaptionString(track, @"languageCode") copy];
    YTMGlassRememberedSource = source;
    YTMGlassHasRememberedSource = YES;
    YTMGlassHasRememberedTrack = YES;
}

static id YTMGlassMatchingTrack(id player) {
    id video = YTMGlassCaptionValueForKey(player, @"activeVideo");
    id available = YTMGlassCaptionValueForKey(video, @"availableCaptionTracks")
        ?: YTMGlassCaptionValueForKey(player, @"availableCaptionTracks");
    if (![available isKindOfClass:NSArray.class]) return YTMGlassRememberedTrack;
    for (id track in (NSArray *)available) {
        NSString *vssID = YTMGlassCaptionString(track, @"VSSID");
        if (YTMGlassRememberedVSSID.length != 0 &&
            [vssID isEqualToString:YTMGlassRememberedVSSID]) {
            return track;
        }
    }
    for (id track in (NSArray *)available) {
        NSString *language = YTMGlassCaptionString(track, @"languageCode");
        if (YTMGlassRememberedLanguage.length != 0 &&
            [language isEqualToString:YTMGlassRememberedLanguage]) {
            return track;
        }
    }
    return YTMGlassRememberedTrack;
}


static NSString *const YTMGlassPreferredLanguageKey =
    @"YTMGlass.Preference.Playback.CaptionLanguage";

void YTMGlassCaptionsSnapshot(id player) {
    id video = YTMGlassCaptionValueForKey(player, @"activeVideo");
    id active = YTMGlassCaptionValueForKey(video, @"activeCaptionTrack");
    if (active != nil) {
        YTMGlassRememberTrack(active, YTMGlassRememberedSource);
    }
}

void YTMGlassCaptionsRestore(id player) {
    if (!YTMGlassHasRememberedTrack) return;
    if (YTMGlassCaptionBackoffUntil != 0 &&
        CACurrentMediaTime() < YTMGlassCaptionBackoffUntil) {
        return;
    }
    id video = YTMGlassCaptionValueForKey(player, @"activeVideo");
    if (YTMGlassCaptionValueForKey(video, @"activeCaptionTrack") != nil) return;

    id track = YTMGlassMatchingTrack(player);
    if (track == nil) return;

    NSString *videoID = YTMGlassCurrentVideoID(player);
    NSString *language = YTMGlassCaptionString(track, @"languageCode") ?: @"?";
    NSString *restoreKey = videoID.length != 0
        ? [NSString stringWithFormat:@"%@|%@", videoID, language] : nil;
    if (YTMGlassRestoredAt == nil) {
        YTMGlassRestoredAt = [NSMutableDictionary dictionary];
    }
    const NSTimeInterval now = CACurrentMediaTime();
    NSNumber *lastRestore = restoreKey != nil ? YTMGlassRestoredAt[restoreKey] : nil;
    if (lastRestore != nil && now - lastRestore.doubleValue < YTMGlassRestoreWindow) {
        return;
    }
    if (YTMGlassCaptionKeyFailed(restoreKey)) return;

    SEL setter = NSSelectorFromString(@"setActiveCaptionTrack:source:");
    if (![player respondsToSelector:setter]) return;
    if (restoreKey != nil) {
        if (YTMGlassRestoredAt.count >= 64) {
            [YTMGlassRestoredAt removeAllObjects];
        }
        YTMGlassRestoredAt[restoreKey] = @(now);
        YTMGlassLastAppliedKey = restoreKey;
    }
    ((void (*)(id, SEL, id, long long))objc_msgSend)(
        player, setter, track, YTMGlassRememberedSource);
    YTMGlassDownloadLog(@"fix", @"captions restored %@ video=%@", language,
                      videoID ?: @"?");
}
