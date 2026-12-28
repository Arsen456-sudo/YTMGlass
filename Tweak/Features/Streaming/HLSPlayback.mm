#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"
#import "../Downloads/SABRDownloader.h"

#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <objc/message.h>
#import <objc/runtime.h>

// visionOS client identifiers from yt-dlp (Unlicense, public domain)
static NSString *const YTMGlassVisionClientName    = @"VISIONOS";
static NSString *const YTMGlassVisionClientVersion = @"1.02";
static NSString *const YTMGlassVisionDeviceMake    = @"Apple";
static NSString *const YTMGlassVisionDeviceModel   = @"RealityDevice17,1";
static NSString *const YTMGlassVisionOSName        = @"visionOS";
static NSString *const YTMGlassVisionOSVersion     = @"26.5.23O471";
static NSString *const YTMGlassVisionUserAgent     =
    @"Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 "
     "(KHTML, like Gecko) Version/26.0 Safari/605.1.15";

static const NSTimeInterval YTMGlassHLSCacheLifetime = 4.0 * 60.0 * 60.0;

static IMP YTMGlassHLSOrigInitFull;
static IMP YTMGlassHLSOrigInitShort;
static IMP YTMGlassHLSOrigInitRental;
static IMP YTMGlassHLSOrigParseString;
static IMP YTMGlassHLSOrigSetConstraint;
static IMP YTMGlassHLSOrigPlay;
static IMP YTMGlassHLSOrigPause;
static IMP YTMGlassHLSOrigScrubStart;
static IMP YTMGlassHLSOrigScrubEnd;

static NSMutableDictionary<NSString *, NSDictionary *> *YTMGlassHLSCache;
static NSMutableDictionary<NSString *, NSMutableArray *> *YTMGlassHLSPending;
static NSMutableDictionary<NSString *, id> *YTMGlassHLSOriginals;

static NSMutableDictionary<NSString *, NSString *> *YTMGlassHLSSources;
static NSMutableSet<NSString *> *YTMGlassHLSFallbacks;
static BOOL YTMGlassHLSInScrubStart;
static BOOL YTMGlassHLSScrubPaused;
static NSUInteger YTMGlassHLSScrubGeneration;

static BOOL YTMGlassHLSEnabled(void) {
    return YTMGlassPlaybackFixMode() == 2;
}

static id YTMGlassHLSGet(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (object == nil || ![object respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static BOOL YTMGlassHLSBool(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (object == nil || ![object respondsToSelector:selector]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
}

static long long YTMGlassHLSInteger(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (object == nil || ![object respondsToSelector:selector]) return LLONG_MIN;
    const char *type = [object methodSignatureForSelector:selector].methodReturnType;
    if (type[0] == 'i') return ((int (*)(id, SEL))objc_msgSend)(object, selector);
    if (type[0] == 'q' || type[0] == 'l') return ((long long (*)(id, SEL))objc_msgSend)(object, selector);
    if (type[0] == 'B' || type[0] == 'c') return ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
    return LLONG_MIN;
}

static NSDictionary *YTMGlassVisionContext(NSString *visitor) {
    NSMutableDictionary *client = [@{
        @"clientName": YTMGlassVisionClientName,
        @"clientVersion": YTMGlassVisionClientVersion,
        @"deviceMake": YTMGlassVisionDeviceMake,
        @"deviceModel": YTMGlassVisionDeviceModel,
        @"osName": YTMGlassVisionOSName,
        @"osVersion": YTMGlassVisionOSVersion,
        @"userAgent": YTMGlassVisionUserAgent,
        @"hl": @"en",
        @"gl": @"US"
    } mutableCopy];
    if (visitor.length != 0) client[@"visitorData"] = visitor;
    return @{@"client": client};
}

static NSMutableURLRequest *YTMGlassVisionRequest(NSString *path, NSDictionary *body, NSString *visitor) {
    NSURL *url = [NSURL URLWithString:[@"https://youtubei.googleapis.com/youtubei/v1/" stringByAppendingString:path]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 12;
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:YTMGlassVisionUserAgent forHTTPHeaderField:@"User-Agent"];
    if (visitor.length != 0) [request setValue:visitor forHTTPHeaderField:@"X-Goog-Visitor-Id"];
    return request;
}

static NSString *YTMGlassVisionVisitor(void) {
    NSDictionary *cached = YTMGlassPreferenceObject(@"YTMGlass.Cache.DirectVisitor");
    NSString *value = [cached isKindOfClass:NSDictionary.class] ? cached[@"id"] : nil;
    if ([value isKindOfClass:NSString.class] && value.length != 0) return value;
    static NSString *fetched;
    if (fetched.length != 0) return fetched;
    __block NSString *visitor = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [[NSURLSession.sharedSession dataTaskWithRequest:YTMGlassVisionRequest(
        @"guide?prettyPrint=false&fields=responseContext.visitorData",
        @{@"context": YTMGlassVisionContext(nil)}, nil)
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        id found = [json isKindOfClass:NSDictionary.class] ? json[@"responseContext"][@"visitorData"] : nil;
        if ([found isKindOfClass:NSString.class]) visitor = found;
        if (visitor == nil) {
            YTMGlassDownloadLog(@"hls", @"visitor failed http=%ld bytes=%lu error=%@",
                              [response isKindOfClass:NSHTTPURLResponse.class] ? (long)((NSHTTPURLResponse *)response).statusCode : 0L,
                              (unsigned long)data.length,
                              error != nil ? [NSString stringWithFormat:@"%@ %ld %@", error.domain, (long)error.code,
                                              error.localizedDescription] : @"none");
        }
        dispatch_semaphore_signal(done);
    }] resume];
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)));
    fetched = visitor;
    return visitor;
}

static NSString *YTMGlassHLSCachedURL(NSString *videoID) {
    @synchronized (YTMGlassHLSCache) {
        NSDictionary *entry = YTMGlassHLSCache[videoID];
        if (entry == nil) return nil;
        if (NSDate.date.timeIntervalSince1970 - [entry[@"time"] doubleValue] > YTMGlassHLSCacheLifetime) {
            [YTMGlassHLSCache removeObjectForKey:videoID];
            return nil;
        }
        return entry[@"url"];
    }
}

static void YTMGlassHLSFetchVisionThen(NSString *videoID, void (^done)(BOOL ready));

static void YTMGlassHLSFetchVision(NSString *videoID) {
    YTMGlassHLSFetchVisionThen(videoID, nil);
}

static void YTMGlassHLSFetchVisionThen(NSString *videoID, void (^done)(BOOL ready)) {
    @synchronized (YTMGlassHLSCache) {
        const BOOL cached = YTMGlassHLSCachedURL(videoID) != nil;
        if (cached) {
            if (done != nil) done(YES);
            return;
        }
        NSMutableArray *waiters = YTMGlassHLSPending[videoID];
        if (waiters != nil) {
            if (done != nil) [waiters addObject:[done copy]];
            return;
        }
        waiters = [NSMutableArray array];
        if (done != nil) [waiters addObject:[done copy]];
        YTMGlassHLSPending[videoID] = waiters;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *visitor = YTMGlassVisionVisitor();
        NSDictionary *body = @{
            @"context": YTMGlassVisionContext(visitor),
            @"videoId": videoID,
            @"contentCheckOk": @YES,
            @"racyCheckOk": @YES
        };
        [[NSURLSession.sharedSession dataTaskWithRequest:YTMGlassVisionRequest(@"player?prettyPrint=false", body, visitor)
            completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            NSDictionary *root = [json isKindOfClass:NSDictionary.class] ? json : @{};
            const NSInteger http = [response isKindOfClass:NSHTTPURLResponse.class]
                ? ((NSHTTPURLResponse *)response).statusCode : 0;
            NSDictionary *playability = [root[@"playabilityStatus"] isKindOfClass:NSDictionary.class]
                ? root[@"playabilityStatus"] : @{};
            NSDictionary *streaming = [root[@"streamingData"] isKindOfClass:NSDictionary.class]
                ? root[@"streamingData"] : @{};
            NSString *hls = [streaming[@"hlsManifestUrl"] isKindOfClass:NSString.class] ? streaming[@"hlsManifestUrl"] : nil;
            NSArray *waiters;
            @synchronized (YTMGlassHLSCache) {
                waiters = [YTMGlassHLSPending[videoID] copy];
                [YTMGlassHLSPending removeObjectForKey:videoID];
                if (hls.length != 0) {
                    YTMGlassHLSCache[videoID] = @{@"url": hls, @"time": @(NSDate.date.timeIntervalSince1970)};
                }
            }
            if (hls.length == 0) {
                // A missing status means the request itself failed (network,
                // proxy, non-JSON reply), not that YouTube refused the video.
                YTMGlassDownloadLog(@"hls", @"vision video=%@ playability=%@ reason=%@ http=%ld bytes=%lu visitor=%d error=%@",
                                  videoID, playability[@"status"] ?: @"-", playability[@"reason"] ?: @"-", (long)http,
                                  (unsigned long)data.length, visitor.length != 0,
                                  error != nil ? [NSString stringWithFormat:@"%@ %ld %@", error.domain, (long)error.code,
                                                  error.localizedDescription] : @"none");
            }
            for (void (^waiter)(BOOL) in waiters) waiter(hls.length != 0);
        }] resume];
    });
}

static NSString *YTMGlassHLSLastVideo;

BOOL YTMGlassHLSBeginFallback(NSString *videoID, void (^ready)(BOOL available)) {
    if (!YTMGlassHLSEnabled() || YTMGlassHLSSources == nil) return NO;
    @synchronized (YTMGlassHLSSources) {
        // the player has no video yet when the manifest fails on load
        if (videoID.length == 0) videoID = YTMGlassHLSLastVideo;
        if (videoID.length == 0) return NO;
        if (![YTMGlassHLSSources[videoID] isEqualToString:@"ios"]) return NO;
        if ([YTMGlassHLSFallbacks containsObject:videoID]) return YES;
        [YTMGlassHLSFallbacks addObject:videoID];
    }
    YTMGlassHLSFetchVisionThen(videoID, ^(BOOL available) {
        dispatch_async(dispatch_get_main_queue(), ^{
            ready(available);
            @synchronized (YTMGlassHLSSources) {
                [YTMGlassHLSFallbacks removeObject:videoID];
            }
        });
    });
    return YES;
}

id YTMGlassHLSOriginalResponse(NSString *videoID) {
    if (videoID.length == 0 || YTMGlassHLSOriginals == nil) return nil;
    @synchronized (YTMGlassHLSOriginals) {
        return YTMGlassHLSOriginals[videoID];
    }
}

static void YTMGlassHLSKeepOriginal(NSString *videoID, id data) {
    if (![data respondsToSelector:@selector(copyWithZone:)]) return;
    id copy = [data copy];
    if (copy == nil) return;
    @synchronized (YTMGlassHLSOriginals) {
        if (YTMGlassHLSOriginals.count > 20) [YTMGlassHLSOriginals removeAllObjects];
        YTMGlassHLSOriginals[videoID] = copy;
    }
}

static void YTMGlassHLSSwap(id data) {
    if (!YTMGlassHLSEnabled() || data == nil) return;
    NSString *videoID = YTMGlassHLSGet(YTMGlassHLSGet(data, @"videoDetails"), @"videoId");
    if (![videoID isKindOfClass:NSString.class] || videoID.length == 0) {
        YTMGlassDebugLog(@"hls", @"skip no video id class=%@", NSStringFromClass([data class]));
        return;
    }
    id streaming = YTMGlassHLSGet(data, @"streamingData");
    if (streaming == nil) {
        YTMGlassDebugLog(@"hls", @"skip video=%@ no streaming data", videoID);
        return;
    }
    if (YTMGlassHLSBool(streaming, @"isLivePlayback")) {
        YTMGlassDebugLog(@"hls", @"skip video=%@ live", videoID);
        return;
    }
    SEL setHLS = NSSelectorFromString(@"setHlsManifestURL:");
    SEL setSABR = NSSelectorFromString(@"setHasServerAbrStreamingURL:");
    SEL setOnesie = NSSelectorFromString(@"setHasOnesieStreamingURL:");
    if (![streaming respondsToSelector:setHLS] || ![streaming respondsToSelector:setSABR] ||
        ![streaming respondsToSelector:setOnesie]) {
        YTMGlassDebugLog(@"hls", @"skip video=%@ setters missing class=%@", videoID,
                       NSStringFromClass([streaming class]));
        return;
    }
    NSString *ios = YTMGlassHLSGet(streaming, @"hlsManifestURL");
    if (![ios isKindOfClass:NSString.class]) ios = nil;
    const NSUInteger token = YTMGlassSABRPoTokenLength();
    const BOOL untrusted = token > 0 && token < 100;
    YTMGlassHLSFetchVision(videoID);
    NSString *vision = YTMGlassHLSCachedURL(videoID);
    if (vision.length == 0 && (untrusted || ios.length == 0)) {
        const CFAbsoluteTime deadline = CFAbsoluteTimeGetCurrent() + 1.5;
        while (vision.length == 0 && CFAbsoluteTimeGetCurrent() < deadline) {
            usleep(20000);
            vision = YTMGlassHLSCachedURL(videoID);
        }
    }
    YTMGlassDebugLog(@"hls", @"check video=%@ token=%lu ios=%d vision=%d", videoID, (unsigned long)token,
                   ios.length != 0, vision.length != 0);
    YTMGlassDownloadLog(@"hls", @"manifests video=%@ ios=%@ vision=%@", videoID, ios ?: @"-", vision ?: @"-");
    NSString *chosen = vision.length != 0 ? vision : ios;
    if (chosen.length == 0) {
        YTMGlassDownloadLog(@"hls", @"skip video=%@ no manifest", videoID);
        return;
    }
    YTMGlassHLSKeepOriginal(videoID, data);
    ((void (*)(id, SEL, id))objc_msgSend)(streaming, setHLS, chosen);
    ((void (*)(id, SEL, BOOL))objc_msgSend)(streaming, setSABR, NO);
    ((void (*)(id, SEL, BOOL))objc_msgSend)(streaming, setOnesie, NO);
    NSMutableArray *formats = YTMGlassHLSGet(streaming, @"adaptiveFormatsArray");
    if ([formats respondsToSelector:@selector(removeAllObjects)]) [formats removeAllObjects];
    @synchronized (YTMGlassHLSSources) {
        if (YTMGlassHLSSources.count > 50) [YTMGlassHLSSources removeAllObjects];
        YTMGlassHLSSources[videoID] = vision.length != 0 ? @"vision" : @"ios";
        YTMGlassHLSLastVideo = [videoID copy];
    }
    YTMGlassDownloadLog(@"hls", @"swap video=%@ source=%@ url=%@", videoID, vision.length != 0 ? @"vision" : @"ios", chosen);
}

static id YTMGlassHLSInitFull(id self, SEL _cmd, id data, id date, id offline, id state, BOOL trailer,
                            id qoe, id key, id context, id latency, BOOL rental) {
    YTMGlassHLSSwap(data);
    return ((id (*)(id, SEL, id, id, id, id, BOOL, id, id, id, id, BOOL))YTMGlassHLSOrigInitFull)(
        self, _cmd, data, date, offline, state, trailer, qoe, key, context, latency, rental);
}

static id YTMGlassHLSInitShort(id self, SEL _cmd, id data, id date, id offline, id state, BOOL trailer) {
    YTMGlassHLSSwap(data);
    return ((id (*)(id, SEL, id, id, id, id, BOOL))YTMGlassHLSOrigInitShort)(
        self, _cmd, data, date, offline, state, trailer);
}

static id YTMGlassHLSInitRental(id self, SEL _cmd, id data, id date, id offline, id state, BOOL trailer,
                              BOOL rental) {
    YTMGlassHLSSwap(data);
    return ((id (*)(id, SEL, id, id, id, id, BOOL, BOOL))YTMGlassHLSOrigInitRental)(
        self, _cmd, data, date, offline, state, trailer, rental);
}

static BOOL YTMGlassHLSDeviceDecodesVP9(void) {
    static BOOL supported;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        supported = VTIsHardwareDecodeSupported('vp09');
        YTMGlassDownloadLog(@"hls", @"device vp9=%d", supported);
    });
    return supported;
}

static NSString *YTMGlassHLSFilterManifest(NSString *text) {
    if (![text containsString:@"vp09"] || YTMGlassHLSDeviceDecodesVP9()) return text;
    NSMutableArray<NSString *> *kept = [NSMutableArray array];
    NSUInteger dropped = 0, total = 0;
    BOOL skipNext = NO;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if (skipNext) {
            skipNext = NO;
            if (![line hasPrefix:@"#"]) continue;
        }
        if ([line hasPrefix:@"#EXT-X-STREAM-INF"]) {
            total++;
            if ([line containsString:@"vp09"]) {
                dropped++;
                skipNext = YES;
                continue;
            }
        }
        [kept addObject:line];
    }
    if (dropped == 0 || dropped == total) return text;
    return [kept componentsJoinedByString:@"\n"];
}

static id YTMGlassHLSParseString(id self, SEL _cmd, NSString *string, NSError **error) {
    if (YTMGlassHLSEnabled() && [string isKindOfClass:NSString.class]) string = YTMGlassHLSFilterManifest(string);
    return ((id (*)(id, SEL, id, NSError **))YTMGlassHLSOrigParseString)(self, _cmd, string, error);
}

static BOOL YTMGlassHLSSameConstraint(id current, id incoming) {
    if (current == incoming) return YES;
    if (current == nil || incoming == nil) return NO;
    if ([current isEqual:incoming]) return YES;
    if ([current class] != [incoming class]) return NO;
    for (NSString *key in @[@"videoQualitySetting", @"stickyResolutionCap", @"disableTrack"]) {
        if (YTMGlassHLSInteger(current, key) != YTMGlassHLSInteger(incoming, key)) return NO;
    }
    id currentLabel = YTMGlassHLSGet(current, @"qualityLabel");
    id incomingLabel = YTMGlassHLSGet(incoming, @"qualityLabel");
    return currentLabel == incomingLabel || [currentLabel isEqual:incomingLabel];
}

static void YTMGlassHLSSetConstraint(id self, SEL _cmd, id constraint) {
    if (YTMGlassHLSSameConstraint(YTMGlassHLSGet(self, @"videoFormatConstraint"), constraint)) return;
    ((void (*)(id, SEL, id))YTMGlassHLSOrigSetConstraint)(self, _cmd, constraint);
}

static void YTMGlassHLSScrubStart(id self, SEL _cmd, BOOL bar) {
    YTMGlassHLSScrubPaused = NO;
    YTMGlassHLSScrubGeneration++;
    YTMGlassHLSInScrubStart = YES;
    ((void (*)(id, SEL, BOOL))YTMGlassHLSOrigScrubStart)(self, _cmd, bar);
    YTMGlassHLSInScrubStart = NO;
}

static void YTMGlassHLSScrubEnd(id self, SEL _cmd, BOOL bar, BOOL cancelled, int source) {
    ((void (*)(id, SEL, BOOL, BOOL, int))YTMGlassHLSOrigScrubEnd)(self, _cmd, bar, cancelled, source);
    if (!YTMGlassHLSScrubPaused) return;
    const NSUInteger generation = YTMGlassHLSScrubGeneration;
    __weak id weakOverlay = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        id overlay = weakOverlay;
        if (overlay == nil || !YTMGlassHLSScrubPaused || generation != YTMGlassHLSScrubGeneration) return;
        YTMGlassHLSScrubPaused = NO;
        SEL play = NSSelectorFromString(@"didPressPlay:");
        if ([overlay respondsToSelector:play]) ((void (*)(id, SEL, id))objc_msgSend)(overlay, play, nil);
    });
}

static void YTMGlassHLSPlay(id self, SEL _cmd) {
    YTMGlassHLSScrubPaused = NO;
    ((void (*)(id, SEL))YTMGlassHLSOrigPlay)(self, _cmd);
}

static void YTMGlassHLSPause(id self, SEL _cmd, int reason) {
    if (YTMGlassHLSInScrubStart) YTMGlassHLSScrubPaused = YES;
    ((void (*)(id, SEL, int))YTMGlassHLSOrigPause)(self, _cmd, reason);
}

void YTMGlassInstallHLSPlaybackHooks(void) {
    if (!YTMGlassHLSEnabled()) return;
    YTMGlassDownloadLog(@"hls", @"enabled");
    YTMGlassHLSCache = [NSMutableDictionary dictionary];
    YTMGlassHLSPending = [NSMutableDictionary dictionary];
    YTMGlassHLSOriginals = [NSMutableDictionary dictionary];
    YTMGlassHLSSources = [NSMutableDictionary dictionary];
    YTMGlassHLSFallbacks = [NSMutableSet set];
    NSString *response = @"YTPlayerResponse";
    YTMGlassInstallInstanceHook(response,
        @"initWithPlayerData:responseDate:offlineStateDate:mutableState:trailer:QOEController:cacheKey:cacheContext:latencyLogger:offlineRentalActivated:",
        (IMP)YTMGlassHLSInitFull, &YTMGlassHLSOrigInitFull);
    YTMGlassInstallInstanceHook(response,
        @"initWithPlayerData:responseDate:offlineStateDate:mutableState:trailer:",
        (IMP)YTMGlassHLSInitShort, &YTMGlassHLSOrigInitShort);
    YTMGlassInstallInstanceHook(response,
        @"initWithPlayerData:responseDate:offlineStateDate:mutableState:trailer:offlineRentalActivated:",
        (IMP)YTMGlassHLSInitRental, &YTMGlassHLSOrigInitRental);
    YTMGlassInstallInstanceHook(@"MLHLSMasterPlaylistParser", @"parseFromString:error:",
        (IMP)YTMGlassHLSParseString, &YTMGlassHLSOrigParseString);
    YTMGlassInstallInstanceHook(@"MLAVPlayer", @"setVideoFormatConstraint:",
        (IMP)YTMGlassHLSSetConstraint, &YTMGlassHLSOrigSetConstraint);
    YTMGlassInstallInstanceHook(@"MLAVPlayer", @"play", (IMP)YTMGlassHLSPlay, &YTMGlassHLSOrigPlay);
    YTMGlassInstallInstanceHook(@"MLAVPlayer", @"pauseWithStoppageReason:",
        (IMP)YTMGlassHLSPause, &YTMGlassHLSOrigPause);
    YTMGlassInstallInstanceHook(@"YTMainAppVideoPlayerOverlayViewController",
        @"didStartPlayerBarScrubbingWithGestureOriginatingInPlayerBar:",
        (IMP)YTMGlassHLSScrubStart, &YTMGlassHLSOrigScrubStart);
    YTMGlassInstallInstanceHook(@"YTMainAppVideoPlayerOverlayViewController",
        @"didEndPlayerBarScrubbingWithGestureOriginatingInPlayerBar:withSeekCancelled:seekSource:",
        (IMP)YTMGlassHLSScrubEnd, &YTMGlassHLSOrigScrubEnd);
}
