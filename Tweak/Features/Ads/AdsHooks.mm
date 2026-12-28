#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdint.h>
#import <string.h>

static IMP OriginalShouldBlockUpgradeDialog;
static IMP OriginalAdShieldSignals;
static IMP OriginalAdShieldSignalsWithoutIDFA;
static IMP OriginalAdsDecorateContext;
static IMP OriginalAccountAdsDecorateContext;
static IMP OriginalPlayerAdsArray;
static IMP OriginalAdSlotsArray;
static IMP OriginalAdPlacementsArray;
static IMP OriginalAdBreakParams;
static IMP OriginalAdNextParams;
static IMP OriginalAdParams;
static IMP OriginalEnableSkippableAd;
static IMP OriginalMDXSessionImplAdPlaying;
static IMP OriginalIsPlayingAd;
static IMP OriginalIsPlayingAdSurvey;
static IMP OriginalIsPlayingAdIntro;
static IMP OriginalCreateAdsPlaybackCoordinator;
static IMP OriginalReelContentModel;
static IMP OriginalReelShouldDisplay;
static IMP OriginalCompanionAd;
static IMP OriginalHasCompanionAdRenderer;
static IMP OriginalHasAppPromoCompanionAdRenderer;
static IMP OriginalHasShoppingCompanionAdRenderer;
static const void *YTMGlassAdObjectAssociation = &YTMGlassAdObjectAssociation;
static const void *YTMGlassSectionContentsAssociation =
    &YTMGlassSectionContentsAssociation;
static const void *YTMGlassSectionContentCountAssociation =
    &YTMGlassSectionContentCountAssociation;
static IMP OriginalURLSessionTaskResume;

static const char * const YTMGlassAdMarkers[] = {
    "eml.ad",
    "eml_ad",
    "pagead/",
    "yt-ads-web-view-id",
    "compact_promoted",
    "grid_promoted",
    "promoted_sparkles",
    "promoted_discovery",
    "promoted_15_click",
    "promoted_native_text",
    ".promoted_video",
    "_promoted_video",
    "promoted_app_install",
    "promoted_text_banner",
    "shopping_ad_info_card",
    ".display_ad",
    "_display_ad",
    ".infeed_ad",
    "_infeed_ad",
    ".ad_slot",
    "_ad_slot",
    ".ad_badge",
    "_ad_badge",
    ".native_ad_badge",
    "_native_ad_badge",
    ".simple_ad_badge",
    "_simple_ad_badge",
    "YTIReelNonVideoAdsCustomData",
    "reelNonVideoAdsCustomData",
    "YTIReelNonVideoAdsCustomData_reelNonVideoAdsCustomData",
    "adsVideoWithContext",
    "ads_video_with_context",
    "shorts_ad",
    "shortsAd",
    "reel_ad",
    "reelAd"
};

typedef struct {
    int16_t next[128];
    int16_t fail;
    BOOL terminal;
} YTMGlassAdTrieNode;

static YTMGlassAdTrieNode YTMGlassAdTrie[512];
static int32_t YTMGlassAdTrieCount;

static void YTMGlassAdTrieReset(int32_t node) {
    for (NSUInteger byte = 0; byte < 128; byte++) {
        YTMGlassAdTrie[node].next[byte] = -1;
    }
    YTMGlassAdTrie[node].fail = 0;
    YTMGlassAdTrie[node].terminal = NO;
}

static void YTMGlassAdTrieInsert(const char *marker) {
    int32_t state = 0;
    for (const unsigned char *byte = (const unsigned char *)marker;
         *byte != '\0'; byte++) {
        if (*byte >= 128) return;
        if (YTMGlassAdTrie[state].next[*byte] < 0) {
            const int32_t capacity =
                (int32_t)(sizeof(YTMGlassAdTrie) / sizeof(YTMGlassAdTrie[0]));
            // Out of room: skip the rest of this marker instead of writing
            // past the table.
            if (YTMGlassAdTrieCount + 1 >= capacity) return;
            int32_t node = ++YTMGlassAdTrieCount;
            YTMGlassAdTrieReset(node);
            YTMGlassAdTrie[state].next[*byte] = (int16_t)node;
        }
        state = YTMGlassAdTrie[state].next[*byte];
    }
    YTMGlassAdTrie[state].terminal = YES;
}

static void YTMGlassAdTrieBuild(void) {
    YTMGlassAdTrieCount = 0;
    YTMGlassAdTrieReset(0);
    NSUInteger markerCount = sizeof(YTMGlassAdMarkers) / sizeof(YTMGlassAdMarkers[0]);
    for (NSUInteger marker = 0; marker < markerCount; marker++) {
        YTMGlassAdTrieInsert(YTMGlassAdMarkers[marker]);
    }

    int16_t queue[512];
    int32_t head = 0;
    int32_t tail = 0;
    for (NSUInteger byte = 0; byte < 128; byte++) {
        int16_t next = YTMGlassAdTrie[0].next[byte];
        if (next < 0) {
            YTMGlassAdTrie[0].next[byte] = 0;
        } else {
            queue[tail++] = next;
        }
    }
    while (head < tail) {
        int16_t state = queue[head++];
        int16_t failure = YTMGlassAdTrie[state].fail;
        YTMGlassAdTrie[state].terminal =
            YTMGlassAdTrie[state].terminal || YTMGlassAdTrie[failure].terminal;
        for (NSUInteger byte = 0; byte < 128; byte++) {
            int16_t next = YTMGlassAdTrie[state].next[byte];
            if (next < 0) {
                YTMGlassAdTrie[state].next[byte] =
                    YTMGlassAdTrie[failure].next[byte];
            } else {
                YTMGlassAdTrie[next].fail =
                    YTMGlassAdTrie[failure].next[byte];
                queue[tail++] = next;
            }
        }
    }
}

static BOOL YTMGlassAdBytes(NSData *data) {
    const uint8_t *bytes = (const uint8_t *)data.bytes;
    NSUInteger length = data.length;
    int32_t state = 0;
    for (NSUInteger index = 0; index < length; index++) {
        uint8_t byte = bytes[index];
        if (byte >= 128) {
            state = 0;
            continue;
        }
        state = YTMGlassAdTrie[state].next[byte];
        if (YTMGlassAdTrie[state].terminal) return YES;
    }
    return NO;
}

static BOOL YTMGlassAdsHostMatches(NSString *host, NSString *suffix) {
    NSUInteger hostLength = host.length;
    NSUInteger suffixLength = suffix.length;
    if (hostLength < suffixLength) return NO;
    if (![host hasSuffix:suffix]) return NO;
    if (hostLength == suffixLength) return YES;
    return [host characterAtIndex:hostLength - suffixLength - 1] == '.';
}

static BOOL YTMGlassAdsHostIsBlocked(NSString *host) {
    if (host.length == 0) return NO;
    return YTMGlassAdsHostMatches(host, @"doubleclick.net") ||
        YTMGlassAdsHostMatches(host, @"googleadservices.com") ||
        YTMGlassAdsHostMatches(host, @"googlesyndication.com");
}

static BOOL YTMGlassAdsURLIsBlocked(NSURL *URL) {
    NSString *host = URL.host.lowercaseString;
    if (YTMGlassAdsHostIsBlocked(host)) return YES;
    if (YTMGlassAdsHostMatches(host, @"youtube.com") ||
        YTMGlassAdsHostMatches(host, @"google.com")) {
        NSString *path = URL.path.lowercaseString;
        return [path hasPrefix:@"/pagead/"] ||
            [path hasPrefix:@"/ads/"] ||
            [path hasPrefix:@"/api/stats/ads"];
    }
    return NO;
}

// AVFoundation download tasks (YouTube's offline downloads) throw on
// currentRequest, which crashed every launch while one was queued.
static NSURLRequest *YTMGlassTaskRequest(NSURLSessionTask *task) {
    static Class assetTask, aggregateTask;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        assetTask = NSClassFromString(@"AVAssetDownloadTask");
        aggregateTask = NSClassFromString(@"AVAggregateAssetDownloadTask");
    });
    if ((assetTask != Nil && [task isKindOfClass:assetTask]) ||
        (aggregateTask != Nil && [task isKindOfClass:aggregateTask])) return nil;
    @try {
        return task.currentRequest ?: task.originalRequest;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static void YTMGlassURLSessionTaskResume(NSURLSessionTask *task, SEL selector) {
    NSURLRequest *request = YTMGlassTaskRequest(task);
    if (YTMGlassShouldBlockPlaybackHeartbeat(request.URL) ||
        (YTMGlassFeatureEnabled(YTMGlassNoAdsKey) && YTMGlassAdsURLIsBlocked(request.URL))) {
        [task cancel];
        return;
    }
    if (OriginalURLSessionTaskResume != NULL) {
        ((void (*)(id, SEL))OriginalURLSessionTaskResume)(task, selector);
    }
}

static id YTMGlassCallObjectGetter(IMP implementation, id receiver, SEL selector) {
    return implementation == NULL
        ? nil
        : ((id (*)(id, SEL))implementation)(receiver, selector);
}

static BOOL YTMGlassCallBooleanGetter(IMP implementation, id receiver, SEL selector) {
    return implementation != NULL &&
        ((BOOL (*)(id, SEL))implementation)(receiver, selector);
}

static BOOL YTMGlassShouldBlockUpgradeDialog(id receiver, SEL selector) {
    return YTMGlassFeatureEnabled(YTMGlassNoAdsKey)
        ? YES
        : YTMGlassCallBooleanGetter(OriginalShouldBlockUpgradeDialog, receiver, selector);
}

static id YTMGlassEmptyDictionary(IMP original, id receiver, SEL selector) {
    return YTMGlassFeatureEnabled(YTMGlassNoAdsKey)
        ? @{}
        : YTMGlassCallObjectGetter(original, receiver, selector);
}

static id YTMGlassAdShieldSignals(id receiver, SEL selector) {
    return YTMGlassEmptyDictionary(OriginalAdShieldSignals, receiver, selector);
}

static id YTMGlassAdShieldSignalsWithoutIDFA(id receiver, SEL selector) {
    return YTMGlassEmptyDictionary(OriginalAdShieldSignalsWithoutIDFA, receiver, selector);
}

static void YTMGlassAdsDecorateContext(id receiver, SEL selector, id context) {
    if (!YTMGlassFeatureEnabled(YTMGlassNoAdsKey) && OriginalAdsDecorateContext != NULL) {
        ((void (*)(id, SEL, id))OriginalAdsDecorateContext)(receiver, selector, context);
    }
}

static void YTMGlassAccountAdsDecorateContext(id receiver, SEL selector, id context) {
    if (!YTMGlassFeatureEnabled(YTMGlassNoAdsKey) &&
        OriginalAccountAdsDecorateContext != NULL) {
        ((void (*)(id, SEL, id))OriginalAccountAdsDecorateContext)(
            receiver,
            selector,
            context
        );
    }
}

static IMP OriginalAccountAdsDecorateService;
static IMP OriginalAdsDecorateService;

static void YTMGlassCallAdsDecorateService(IMP original,
                                         id receiver,
                                         SEL selector,
                                         id context,
                                         long long type) {
    if (!YTMGlassFeatureEnabled(YTMGlassNoAdsKey) && original != NULL) {
        ((void (*)(id, SEL, id, long long))original)(
            receiver,
            selector,
            context,
            type
        );
    }
}

static void YTMGlassAccountAdsDecorateService(id receiver,
                                            SEL selector,
                                            id context,
                                            long long type) {
    YTMGlassCallAdsDecorateService(OriginalAccountAdsDecorateService,
                                 receiver,
                                 selector,
                                 context,
                                 type);
}

static void YTMGlassAdsDecorateService(id receiver,
                                     SEL selector,
                                     id context,
                                     long long type) {
    YTMGlassCallAdsDecorateService(OriginalAdsDecorateService,
                                 receiver,
                                 selector,
                                 context,
                                 type);
}

static id YTMGlassPlayerAdsArray(id receiver, SEL selector) {
    return YTMGlassFeatureEnabled(YTMGlassNoAdsKey)
        ? [NSMutableArray array]
        : YTMGlassCallObjectGetter(OriginalPlayerAdsArray, receiver, selector);
}

static id YTMGlassAdSlotsArray(id receiver, SEL selector) {
    return YTMGlassFeatureEnabled(YTMGlassNoAdsKey)
        ? [NSMutableArray array]
        : YTMGlassCallObjectGetter(OriginalAdSlotsArray, receiver, selector);
}

static id YTMGlassAdPlacementsArray(id receiver, SEL selector) {
    return YTMGlassFeatureEnabled(YTMGlassNoAdsKey)
        ? [NSMutableArray array]
        : YTMGlassCallObjectGetter(OriginalAdPlacementsArray, receiver, selector);
}

static id YTMGlassNilParameter(IMP original, id receiver, SEL selector) {
    return YTMGlassFeatureEnabled(YTMGlassNoAdsKey)
        ? nil
        : YTMGlassCallObjectGetter(original, receiver, selector);
}

static id YTMGlassAdBreakParams(id receiver, SEL selector) {
    return YTMGlassNilParameter(OriginalAdBreakParams, receiver, selector);
}

static id YTMGlassAdNextParams(id receiver, SEL selector) {
    return YTMGlassNilParameter(OriginalAdNextParams, receiver, selector);
}

static id YTMGlassAdParams(id receiver, SEL selector) {
    return YTMGlassNilParameter(OriginalAdParams, receiver, selector);
}

static BOOL YTMGlassEnableSkippableAd(id receiver, SEL selector) {
    return YTMGlassFeatureEnabled(YTMGlassNoAdsKey)
        ? YES
        : YTMGlassCallBooleanGetter(OriginalEnableSkippableAd, receiver, selector);
}

static void YTMGlassMDXSessionImplAdPlaying(id receiver,
                                          SEL selector,
                                          uintptr_t value) {
    if (!YTMGlassFeatureEnabled(YTMGlassNoAdsKey) &&
        OriginalMDXSessionImplAdPlaying != NULL) {
        ((void (*)(id, SEL, uintptr_t))OriginalMDXSessionImplAdPlaying)(
            receiver,
            selector,
            value
        );
    }
}

static BOOL YTMGlassNotPlayingAd(IMP original, id receiver, SEL selector) {
    return YTMGlassFeatureEnabled(YTMGlassNoAdsKey)
        ? NO
        : YTMGlassCallBooleanGetter(original, receiver, selector);
}

static BOOL YTMGlassIsPlayingAd(id receiver, SEL selector) {
    return YTMGlassNotPlayingAd(OriginalIsPlayingAd, receiver, selector);
}

static BOOL YTMGlassIsPlayingAdSurvey(id receiver, SEL selector) {
    return YTMGlassNotPlayingAd(OriginalIsPlayingAdSurvey, receiver, selector);
}

static BOOL YTMGlassIsPlayingAdIntro(id receiver, SEL selector) {
    return YTMGlassNotPlayingAd(OriginalIsPlayingAdIntro, receiver, selector);
}

static id YTMGlassNoAdsPlaybackCoordinator(id receiver, SEL selector) {
    id coordinator = YTMGlassCallObjectGetter(
        OriginalCreateAdsPlaybackCoordinator,
        receiver,
        selector
    );
    return YTMGlassFeatureEnabled(YTMGlassNoAdsKey) ? nil : coordinator;
}

static id YTMGlassObjectValue(id object, NSString *selectorName) {
    if (object == nil) return nil;
    SEL selector = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:selector]) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static BOOL YTMGlassObjectHasAd(id object) {
    if (object == nil) return NO;
    NSNumber *cached = objc_getAssociatedObject(object, YTMGlassAdObjectAssociation);
    if (cached != nil) return cached.boolValue;
    SEL dataSelector = @selector(data);
    if (![object respondsToSelector:dataSelector]) return NO;
    id value = ((id (*)(id, SEL))objc_msgSend)(object, dataSelector);
    if (![value isKindOfClass:NSData.class]) return NO;
    BOOL ad = YTMGlassAdBytes(value);
    objc_setAssociatedObject(object, YTMGlassAdObjectAssociation, @(ad),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return ad;
}

static BOOL YTMGlassObjectBool(id object, NSString *selectorName) {
    if (object == nil) return NO;
    SEL selector = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:selector]) return NO;
    @try {
        return ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static BOOL YTMGlassReelObjectLooksLikeAd(id object, NSUInteger depth) {
    if (object == nil || depth > 3) return NO;

    NSString *className = NSStringFromClass([object class]).lowercaseString;
    if ([className containsString:@"nonvideoad"] ||
        [className containsString:@"reelad"] ||
        [className containsString:@"adselection"] ||
        [className containsString:@"miniappad"]) {
        return YES;
    }

    for (NSString *selectorName in @[
        @"isAd", @"isAdVideo", @"isVideoAd", @"hasAdLoggingData"
    ]) {
        if (YTMGlassObjectBool(object, selectorName)) return YES;
    }

    SEL videoTypeSelector = NSSelectorFromString(@"videoType");
    if ([object respondsToSelector:videoTypeSelector]) {
        NSInteger videoType = ((NSInteger (*)(id, SEL))objc_msgSend)(
            object,
            videoTypeSelector
        );
        if (videoType == 3) return YES;
    }

    for (NSString *selectorName in @[
        @"adLoggingData",
        @"adSlotRenderer",
        @"reelNonVideoAdRenderer",
        @"nonVideoAdRenderer",
        @"sequenceItemAdSelectionRenderer"
    ]) {
        if (YTMGlassObjectValue(object, selectorName) != nil) return YES;
    }

    for (NSString *selectorName in @[
        @"reelModel", @"command", @"watchModel", @"parentWatchModel"
    ]) {
        id child = YTMGlassObjectValue(object, selectorName);
        if (child != object && YTMGlassReelObjectLooksLikeAd(child, depth + 1)) {
            return YES;
        }
    }
    return NO;
}

static BOOL YTMGlassReelShouldDisplay(id receiver, SEL selector) {
    BOOL shouldDisplay = OriginalReelShouldDisplay == NULL ||
        ((BOOL (*)(id, SEL))OriginalReelShouldDisplay)(receiver, selector);
    if (!shouldDisplay || !YTMGlassFeatureEnabled(YTMGlassNoAdsKey)) {
        return shouldDisplay;
    }
    if (YTMGlassObjectValue(receiver, @"nonVideoContentModel") != nil) {
        return NO;
    }
    return !YTMGlassReelObjectLooksLikeAd(receiver, 0);
}

static BOOL YTMGlassShortsAdBytes(NSData *data) {
    const uint8_t *bytes = (const uint8_t *)data.bytes;
    NSUInteger length = data.length;
    for (NSUInteger index = 0; index + 3 < length; index++) {
        if (bytes[index] != 0x82 || bytes[index + 1] != 0x01) continue;
        NSUInteger cursor = index + 2;
        NSUInteger size = 0;
        NSUInteger shift = 0;
        while (cursor < length && shift < 28) {
            uint8_t byte = bytes[cursor++];
            size |= (NSUInteger)(byte & 0x7f) << shift;
            if ((byte & 0x80) == 0) break;
            shift += 7;
        }
        if (size < 2 || cursor + size > length) continue;
        for (NSUInteger end = cursor + size; cursor + 1 < end; cursor++) {
            if (bytes[cursor] == 0x08 && bytes[cursor + 1] == 0x01) {
                return YES;
            }
        }
    }
    return NO;
}

static id YTMGlassReelContentModel(id receiver, SEL selector, id entry) {
    if (YTMGlassFeatureEnabled(YTMGlassNoAdsKey)) {
        NSData *data = ((id (*)(id, SEL))objc_msgSend)(entry, @selector(data));
        if (YTMGlassAdBytes(data) || YTMGlassShortsAdBytes(data)) {
            return nil;
        }
    }
    return ((id (*)(id, SEL, id))OriginalReelContentModel)(
        receiver,
        selector,
        entry
    );
}

NSArray *YTMGlassFilterAdSections(NSArray *sections) {
    if (!YTMGlassFeatureEnabled(YTMGlassNoAdsKey) ||
        ![sections isKindOfClass:NSArray.class] || sections.count == 0) {
        return sections;
    }
    NSMutableIndexSet *drop = [NSMutableIndexSet indexSet];
    for (NSUInteger index = 0; index < sections.count; index++) {
        id section = sections[index];
        SEL contentsSelector = @selector(contentsArray);
        NSArray *contents = [section respondsToSelector:contentsSelector]
            ? ((id (*)(id, SEL))objc_msgSend)(section, contentsSelector)
            : nil;
        if (![contents isKindOfClass:NSArray.class]) contents = nil;
        if (contents.count == 0) {
            if (YTMGlassObjectHasAd(section)) {
                [drop addIndex:index];
            }
            continue;
        }
        NSArray *processedContents = objc_getAssociatedObject(
            section, YTMGlassSectionContentsAssociation);
        NSNumber *processedCount = objc_getAssociatedObject(
            section, YTMGlassSectionContentCountAssociation);
        NSUInteger contentCount = contents.count;
        NSUInteger startIndex = 0;
        if (processedContents == contents && processedCount != nil) {
            NSUInteger previousCount = processedCount.unsignedIntegerValue;
            if (previousCount == contentCount) continue;
            if (previousCount < contentCount) startIndex = previousCount;
        }
        NSMutableIndexSet *contentDrop = nil;
        for (NSUInteger contentIndex = startIndex;
             contentIndex < contentCount; contentIndex++) {
            if (YTMGlassObjectHasAd(contents[contentIndex])) {
                if (contentDrop == nil) {
                    contentDrop = [NSMutableIndexSet indexSet];
                }
                [contentDrop addIndex:contentIndex];
            }
        }
        if (contentDrop.count != 0) {
            if (![contents isKindOfClass:NSMutableArray.class]) {
                if (contentDrop.count == contentCount) {
                    [drop addIndex:index];
                }
                objc_setAssociatedObject(section,
                                         YTMGlassSectionContentsAssociation,
                                         contents,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(section,
                                         YTMGlassSectionContentCountAssociation,
                                         @(contentCount),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                continue;
            }
            [(NSMutableArray *)contents removeObjectsAtIndexes:contentDrop];
        }
        objc_setAssociatedObject(section,
                                 YTMGlassSectionContentsAssociation,
                                 contents,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(section,
                                 YTMGlassSectionContentCountAssociation,
                                 @(contents.count),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (contents.count == 0) {
            [drop addIndex:index];
        }
    }
    if (drop.count == 0) {
        return sections;
    }
    NSMutableArray *filtered = [sections mutableCopy];
    [filtered removeObjectsAtIndexes:drop];
    return filtered;
}

static id YTMGlassNoCompanionAd(id receiver, SEL selector) {
    return YTMGlassFeatureEnabled(YTMGlassNoAdsKey)
        ? nil
        : YTMGlassCallObjectGetter(OriginalCompanionAd, receiver, selector);
}

static BOOL YTMGlassNoCompanionFlag(IMP original, id receiver, SEL selector) {
    return YTMGlassFeatureEnabled(YTMGlassNoAdsKey)
        ? NO
        : YTMGlassCallBooleanGetter(original, receiver, selector);
}

static BOOL YTMGlassHasCompanionAdRenderer(id receiver, SEL selector) {
    return YTMGlassNoCompanionFlag(
        OriginalHasCompanionAdRenderer,
        receiver,
        selector
    );
}

static BOOL YTMGlassHasAppPromoCompanionAdRenderer(id receiver, SEL selector) {
    return YTMGlassNoCompanionFlag(
        OriginalHasAppPromoCompanionAdRenderer,
        receiver,
        selector
    );
}

static BOOL YTMGlassHasShoppingCompanionAdRenderer(id receiver, SEL selector) {
    return YTMGlassNoCompanionFlag(
        OriginalHasShoppingCompanionAdRenderer,
        receiver,
        selector
    );
}

static void YTMGlassInstallAdsDecorateServiceHook(NSString *className,
                                                IMP replacement,
                                                IMP *originalStorage) {
    Class cls = NSClassFromString(className);
    if (cls == Nil) return;

    Method method = class_getInstanceMethod(
        cls,
        NSSelectorFromString(@"decorateContext:serviceType:")
    );
    if (method == NULL) return;

    const char *types = method_getTypeEncoding(method);
    if (types == NULL || strcmp(types, "v32@0:8@16q24") != 0) {
        return;
    }

    YTMGlassInstallInstanceHook(className,
                              @"decorateContext:serviceType:",
                              replacement,
                              originalStorage);
}

void YTMGlassInstallAdsHooks(void) {
    YTMGlassAdTrieBuild();
    YTMGlassInstallInstanceHook(@"NSURLSessionTask",
                              @"resume",
                              (IMP)YTMGlassURLSessionTaskResume,
                              &OriginalURLSessionTaskResume);
    YTMGlassInstallInstanceHook(@"YTGlobalConfig",
                              @"shouldBlockUpgradeDialog",
                              (IMP)YTMGlassShouldBlockUpgradeDialog,
                              &OriginalShouldBlockUpgradeDialog);
    YTMGlassInstallClassHook(@"YTAdShieldUtils",
                           @"spamSignalsDictionary",
                           (IMP)YTMGlassAdShieldSignals,
                           &OriginalAdShieldSignals);
    YTMGlassInstallClassHook(@"YTAdShieldUtils",
                           @"spamSignalsDictionaryWithoutIDFA",
                           (IMP)YTMGlassAdShieldSignalsWithoutIDFA,
                           &OriginalAdShieldSignalsWithoutIDFA);
    YTMGlassInstallInstanceHook(@"YTAdsInnerTubeContextDecorator",
                              @"decorateContext:",
                              (IMP)YTMGlassAdsDecorateContext,
                              &OriginalAdsDecorateContext);
    // Renamed to ...Impl in YouTube 21.46.
    NSString *accountDecorator =
        NSClassFromString(@"YTAccountScopedAdsInnerTubeContextDecoratorImpl") != Nil
            ? @"YTAccountScopedAdsInnerTubeContextDecoratorImpl"
            : @"YTAccountScopedAdsInnerTubeContextDecorator";
    YTMGlassInstallInstanceHook(accountDecorator,
                              @"decorateContext:",
                              (IMP)YTMGlassAccountAdsDecorateContext,
                              &OriginalAccountAdsDecorateContext);
    YTMGlassInstallAdsDecorateServiceHook(
        accountDecorator,
        (IMP)YTMGlassAccountAdsDecorateService,
        &OriginalAccountAdsDecorateService
    );
    YTMGlassInstallAdsDecorateServiceHook(
        @"YTAdsInnerTubeContextDecoratorImpl",
        (IMP)YTMGlassAdsDecorateService,
        &OriginalAdsDecorateService
    );

    YTMGlassInstallInstanceHook(@"YTIPlayerResponse",
                              @"playerAdsArray",
                              (IMP)YTMGlassPlayerAdsArray,
                              &OriginalPlayerAdsArray);
    YTMGlassInstallInstanceHook(@"YTIPlayerResponse",
                              @"adSlotsArray",
                              (IMP)YTMGlassAdSlotsArray,
                              &OriginalAdSlotsArray);
    YTMGlassInstallInstanceHook(@"YTIPlayerResponse",
                              @"adPlacementsArray",
                              (IMP)YTMGlassAdPlacementsArray,
                              &OriginalAdPlacementsArray);
    YTMGlassInstallInstanceHook(@"YTIPlayerResponse",
                              @"adBreakParams",
                              (IMP)YTMGlassAdBreakParams,
                              &OriginalAdBreakParams);
    YTMGlassInstallInstanceHook(@"YTIPlayerResponse",
                              @"adNextParams",
                              (IMP)YTMGlassAdNextParams,
                              &OriginalAdNextParams);
    YTMGlassInstallInstanceHook(@"YTIPlayerResponse",
                              @"adParams",
                              (IMP)YTMGlassAdParams,
                              &OriginalAdParams);
    YTMGlassInstallInstanceHook(@"YTIClientMdxGlobalConfig",
                              @"enableSkippableAd",
                              (IMP)YTMGlassEnableSkippableAd,
                              &OriginalEnableSkippableAd);
    YTMGlassInstallInstanceHook(@"MDXSessionImpl",
                              @"adPlaying:",
                              (IMP)YTMGlassMDXSessionImplAdPlaying,
                              &OriginalMDXSessionImplAdPlaying);
    YTMGlassInstallInstanceHook(@"YTLocalPlaybackController",
                              @"isPlayingAd",
                              (IMP)YTMGlassIsPlayingAd,
                              &OriginalIsPlayingAd);
    YTMGlassInstallInstanceHook(@"YTLocalPlaybackController",
                              @"isPlayingAdSurvey",
                              (IMP)YTMGlassIsPlayingAdSurvey,
                              &OriginalIsPlayingAdSurvey);
    YTMGlassInstallInstanceHook(@"YTLocalPlaybackController",
                              @"isPlayingAdIntro",
                              (IMP)YTMGlassIsPlayingAdIntro,
                              &OriginalIsPlayingAdIntro);
    // Not in Music: songs play through the ads coordinator, so without one
    // playback fails with "Something went wrong". Ads are already removed
    // from the player response above.
    (void)YTMGlassNoAdsPlaybackCoordinator;
    YTMGlassInstallInstanceHook(@"YTReelDataSource",
                              @"makeContentModelForEntry:",
                              (IMP)YTMGlassReelContentModel,
                              &OriginalReelContentModel);
    YTMGlassInstallInstanceHook(@"YTReelContentModel",
                              @"shouldDisplay",
                              (IMP)YTMGlassReelShouldDisplay,
                              &OriginalReelShouldDisplay);
    YTMGlassInstallInstanceHook(@"YTIElementRenderer",
                              @"companionAd",
                              (IMP)YTMGlassNoCompanionAd,
                              &OriginalCompanionAd);
    YTMGlassInstallInstanceHook(@"YTIElementRenderer",
                              @"hasCompanionAdRenderer",
                              (IMP)YTMGlassHasCompanionAdRenderer,
                              &OriginalHasCompanionAdRenderer);
    YTMGlassInstallInstanceHook(@"YTIElementRenderer",
                              @"hasAppPromoCompanionAdRenderer",
                              (IMP)YTMGlassHasAppPromoCompanionAdRenderer,
                              &OriginalHasAppPromoCompanionAdRenderer);
    YTMGlassInstallInstanceHook(@"YTIElementRenderer",
                              @"hasShoppingCompanionAdRenderer",
                              (IMP)YTMGlassHasShoppingCompanionAdRenderer,
                              &OriginalHasShoppingCompanionAdRenderer);
}
