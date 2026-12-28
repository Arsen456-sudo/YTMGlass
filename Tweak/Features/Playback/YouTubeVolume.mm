// Volume Boost: YouTube Music's own volume on top of the phone's. The player's
// audio objects get their volume multiplied by this level, so it can go louder
// than 100%. The player's volume bar sets it past 100%; the level is saved and
// only applies while Volume Boost is on.
#import "YouTubeVolume.h"
#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString * const YTMGlassYouTubeVolumeLevelKey = @"YTMGlass.Preference.Music.VolumeBoostLevel";

static double YTMGlassYouTubeVolumeLevel = 1.0;
static BOOL YTMGlassYouTubeVolumeOn;
static NSHashTable *YTMGlassYouTubeVolumeTargets;
static const void *YTMGlassYouTubeVolumeBaseKey = &YTMGlassYouTubeVolumeBaseKey;

static IMP OriginalRendererSetVolume;
static IMP OriginalPlayerSetVolume;
static IMP OriginalRendererInit;
static IMP OriginalPlayerInit;
static IMP OriginalPlayerInitWithItem;
static IMP OriginalSynchronizerAddRenderer;

double YTMGlassYouTubeVolumeMax(void) {
    double max = [YTMGlassPreferenceObject(@"YTMGlass.Preference.Music.VolumeBoostMax") doubleValue];
    return max >= 1.0 ? MIN(8.0, max) : 2.0;
}

double YTMGlassYouTubeVolume(void) {
    return YTMGlassYouTubeVolumeLevel;
}

static BOOL YTMGlassYouTubeVolumeGestureOn(void) {
    return YTMGlassFeatureEnabled(@"YTMGlass.Preference.Music.VolumeBoost") || YTMGlassMusicBoostGestureOn();
}

BOOL YTMGlassVolumeBoostOn(void) {
    return YTMGlassYouTubeVolumeGestureOn();
}

// The multiplier actually used on the player: 100% while Volume Boost is off.
static double YTMGlassYouTubeVolumeEffective(void) {
    return YTMGlassYouTubeVolumeOn ? YTMGlassYouTubeVolumeLevel : 1.0;
}

static IMP YTMGlassYouTubeVolumeOriginal(id target) {
    return [target isKindOfClass:AVPlayer.class] ? OriginalPlayerSetVolume : OriginalRendererSetVolume;
}

static float YTMGlassYouTubeVolumeBase(id target) {
    NSNumber *base = objc_getAssociatedObject(target, YTMGlassYouTubeVolumeBaseKey);
    return base != nil ? base.floatValue : 1.0f;
}

static void YTMGlassYouTubeVolumeApply(id target) {
    IMP original = YTMGlassYouTubeVolumeOriginal(target);
    if (original == NULL) return;
    float volume = (float)(YTMGlassYouTubeVolumeBase(target) * YTMGlassYouTubeVolumeEffective());
    ((void (*)(id, SEL, float))original)(target, @selector(setVolume:), volume);
}

static void YTMGlassYouTubeVolumeTrack(id target) {
    if (target == nil) return;
    @synchronized (YTMGlassYouTubeVolumeTargets) {
        if ([YTMGlassYouTubeVolumeTargets containsObject:target]) return;
        [YTMGlassYouTubeVolumeTargets addObject:target];
    }
    // A player made after the level changed starts at the level too.
    if (YTMGlassYouTubeVolumeEffective() != 1.0) {
        dispatch_async(dispatch_get_main_queue(), ^{ YTMGlassYouTubeVolumeApply(target); });
    }
}

static void YTMGlassYouTubeVolumeApplyAll(void) {
    NSArray *targets;
    @synchronized (YTMGlassYouTubeVolumeTargets) {
        targets = YTMGlassYouTubeVolumeTargets.allObjects;
    }
    for (id target in targets) YTMGlassYouTubeVolumeApply(target);
    YTMGlassDebugLog(@"ytvolume", @"level %.0f%% on=%d on %lu players",
                   YTMGlassYouTubeVolumeLevel * 100.0, YTMGlassYouTubeVolumeOn, (unsigned long)targets.count);
}

void YTMGlassSetYouTubeVolume(double level) {
    level = MIN(YTMGlassYouTubeVolumeMax(), MAX(0.0, level));
    if (fabs(level - YTMGlassYouTubeVolumeLevel) < 0.001) return;
    YTMGlassYouTubeVolumeLevel = level;
    // Saved straight to defaults so a swipe doesn't post a change per step.
    [NSUserDefaults.standardUserDefaults setDouble:level forKey:YTMGlassYouTubeVolumeLevelKey];
    YTMGlassYouTubeVolumeApplyAll();
}

static void YTMGlassYouTubeVolumeRefresh(BOOL apply) {
    BOOL on = YTMGlassYouTubeVolumeGestureOn();
    double level = MIN(YTMGlassYouTubeVolumeMax(), YTMGlassYouTubeVolumeLevel);
    if (on == YTMGlassYouTubeVolumeOn && fabs(level - YTMGlassYouTubeVolumeLevel) < 0.001) return;
    YTMGlassYouTubeVolumeOn = on;
    YTMGlassYouTubeVolumeLevel = level;
    if (apply) YTMGlassYouTubeVolumeApplyAll();
}

static void YTMGlassRendererSetVolume(id self, SEL _cmd, float volume) {
    objc_setAssociatedObject(self, YTMGlassYouTubeVolumeBaseKey, @(volume), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassYouTubeVolumeTrack(self);
    ((void (*)(id, SEL, float))OriginalRendererSetVolume)(self, _cmd, (float)(volume * YTMGlassYouTubeVolumeEffective()));
}

static void YTMGlassPlayerSetVolume(id self, SEL _cmd, float volume) {
    objc_setAssociatedObject(self, YTMGlassYouTubeVolumeBaseKey, @(volume), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassYouTubeVolumeTrack(self);
    ((void (*)(id, SEL, float))OriginalPlayerSetVolume)(self, _cmd, (float)(volume * YTMGlassYouTubeVolumeEffective()));
}

static id YTMGlassRendererInit(id self, SEL _cmd) {
    id result = ((id (*)(id, SEL))OriginalRendererInit)(self, _cmd);
    YTMGlassYouTubeVolumeTrack(result);
    return result;
}

static id YTMGlassPlayerInit(id self, SEL _cmd) {
    id result = ((id (*)(id, SEL))OriginalPlayerInit)(self, _cmd);
    YTMGlassYouTubeVolumeTrack(result);
    return result;
}

static id YTMGlassPlayerInitWithItem(id self, SEL _cmd, id item) {
    id result = ((id (*)(id, SEL, id))OriginalPlayerInitWithItem)(self, _cmd, item);
    YTMGlassYouTubeVolumeTrack(result);
    return result;
}

static void YTMGlassSynchronizerAddRenderer(id self, SEL _cmd, id renderer) {
    ((void (*)(id, SEL, id))OriginalSynchronizerAddRenderer)(self, _cmd, renderer);
    if ([renderer isKindOfClass:AVSampleBufferAudioRenderer.class]) YTMGlassYouTubeVolumeTrack(renderer);
}

void YTMGlassInstallYouTubeVolumeHooks(void) {
    YTMGlassYouTubeVolumeTargets = [NSHashTable weakObjectsHashTable];
    id saved = [NSUserDefaults.standardUserDefaults objectForKey:YTMGlassYouTubeVolumeLevelKey];
    if ([saved isKindOfClass:NSNumber.class]) YTMGlassYouTubeVolumeLevel = MAX(0.0, [saved doubleValue]);
    YTMGlassYouTubeVolumeRefresh(NO);
    [NSNotificationCenter.defaultCenter addObserverForName:YTMGlassPreferencesDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(__unused NSNotification *note) {
        YTMGlassYouTubeVolumeRefresh(YES);
    }];
    YTMGlassInstallInstanceHook(@"AVSampleBufferAudioRenderer", @"setVolume:",
                              (IMP)YTMGlassRendererSetVolume, &OriginalRendererSetVolume);
    YTMGlassInstallInstanceHook(@"AVSampleBufferAudioRenderer", @"init",
                              (IMP)YTMGlassRendererInit, &OriginalRendererInit);
    YTMGlassInstallInstanceHook(@"AVSampleBufferRenderSynchronizer", @"addRenderer:",
                              (IMP)YTMGlassSynchronizerAddRenderer, &OriginalSynchronizerAddRenderer);
    YTMGlassInstallInstanceHook(@"AVPlayer", @"setVolume:",
                              (IMP)YTMGlassPlayerSetVolume, &OriginalPlayerSetVolume);
    YTMGlassInstallInstanceHook(@"AVPlayer", @"init",
                              (IMP)YTMGlassPlayerInit, &OriginalPlayerInit);
    YTMGlassInstallInstanceHook(@"AVPlayer", @"initWithPlayerItem:",
                              (IMP)YTMGlassPlayerInitWithItem, &OriginalPlayerInitWithItem);
}
