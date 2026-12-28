#import "../Interface/AiSList.h"
#import "DownloadCoordinator.h"
#import "DownloadLog.h"
#import "SABRDownloader.h"
#import "StreamResolver.h"
#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../UI/Notice.h"
#import "../../Runtime/Localization.h"
#import "../../UI/OverlayButtonHost.h"
#import "../../UI/Assets.h"
#import <objc/message.h>
#import <objc/runtime.h>

UIImage *YTMGlassDownloadGlyphImage(void) {
    UIImageSymbolConfiguration *configuration =
        [UIImageSymbolConfiguration configurationWithPointSize:22.0
                                                        weight:UIImageSymbolWeightMedium];
    UIImage *image = [YTMGlassDownloadTabImage(NO)
        imageByApplyingSymbolConfiguration:configuration];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static IMP OriginalSetPlayerResponse;
static IMP OriginalSetPoToken;
static IMP OriginalMintWithVideoID;
static IMP OriginalMakePlayerRequest;
static IMP OriginalMakePlaybackRequest;
static IMP OriginalMakePrefetchPlayerRequest;
static IMP OriginalFactoryRequest;
static IMP OriginalFactoryRequestExtended;
static IMP OriginalOnesieRequest;
static IMP OriginalOnesieRequestAsync;
static IMP OriginalOnesieRequestCompletion;
static IMP OriginalHAMBuildURLRequest;
static id YTMGlassLastPlayerService;
static id YTMGlassLastPlayerRequest;
static id YTMGlassLastPlaybackRequest;
static id YTMGlassLastPlayerFactory;
static id YTMGlassLastRequestProperties;
static NSMutableDictionary<NSString *, NSArray *> *YTMGlassPlayerRequests;
static NSMutableDictionary<NSString *, id> *YTMGlassPlaybackRequests;
static NSInteger YTMGlassPlayerHookAttempts;
static NSString *YTMGlassLastCapturedVideoID;
id YTMGlassLatestPlayerAuthorization;

NSString *YTMGlassLastVideoID(void) {
    return [YTMGlassLastCapturedVideoID copy];
}
static NSString *YTMGlassRequestVideoID(id request);
static void YTMGlassPersistPlayerRequest(id request);
static BOOL YTMGlassUsingRestoredRequest;
static id YTMGlassCopyObject(id object);

static NSURLRequest *YTMGlassURLRequestFromObject(id object) {
    if ([object isKindOfClass:NSURLRequest.class]) return object;
    SEL builder = NSSelectorFromString(@"buildURLRequest");
    if ([object respondsToSelector:builder]) {
        id result = ((id (*)(id, SEL))objc_msgSend)(object, builder);
        if ([result isKindOfClass:NSURLRequest.class]) return result;
    }
    return nil;
}

@interface YTMGlassOnesieSessionState : NSObject
@property(nonatomic, strong) id factory;
@property(nonatomic, strong) id playerRequest;
@property(nonatomic, strong, nullable) id authorization;
@property(nonatomic, strong) id dataLoader;
@property(nonatomic, strong) id context;
@property(nonatomic, strong) id cryptor;
@property(nonatomic, copy) NSString *videoID;
@property(nonatomic, assign) NSInteger observedRequestNumber;
@property(nonatomic, assign) NSInteger nextRequestNumber;
@property(nonatomic, assign) BOOL asynchronous;
@property(nonatomic, strong) NSDate *capturedAt;
@end

@implementation YTMGlassOnesieSessionState
@end

static NSMutableDictionary<NSString *, YTMGlassOnesieSessionState *> *
    YTMGlassOnesieSessions;
static YTMGlassOnesieSessionState *YTMGlassLastOnesieSession;

static void YTMGlassPruneOnesieSessions(void) {
    NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-900.0];
    NSMutableArray<NSString *> *expired = [NSMutableArray array];
    for (NSString *key in YTMGlassOnesieSessions) {
        YTMGlassOnesieSessionState *state = YTMGlassOnesieSessions[key];
        if ([state.capturedAt compare:cutoff] == NSOrderedAscending) {
            [expired addObject:key];
        }
    }
    [YTMGlassOnesieSessions removeObjectsForKeys:expired];
    if (YTMGlassOnesieSessions.count <= 16) return;
    NSArray<NSString *> *keys = [YTMGlassOnesieSessions keysSortedByValueUsingComparator:
        ^NSComparisonResult(YTMGlassOnesieSessionState *left,
                            YTMGlassOnesieSessionState *right) {
            return [left.capturedAt compare:right.capturedAt];
        }];
    NSUInteger removeCount = YTMGlassOnesieSessions.count - 16;
    [YTMGlassOnesieSessions removeObjectsForKeys:
        [keys subarrayWithRange:NSMakeRange(0, removeCount)]];
}

static void YTMGlassCaptureOnesieSession(id factory,
                                       id playerRequest,
                                       id authorization,
                                       id dataLoader,
                                       id context,
                                       id cryptor,
                                       NSInteger requestNumber,
                                       BOOL asynchronous) {
    if (factory == nil || playerRequest == nil || dataLoader == nil ||
        context == nil || cryptor == nil) {
        return;
    }
    NSString *videoID = YTMGlassRequestVideoID(playerRequest);
    if (videoID.length == 0) videoID = YTMGlassLastCapturedVideoID;
    YTMGlassOnesieSessionState *state = [YTMGlassOnesieSessionState new];
    state.factory = factory;
    state.playerRequest = YTMGlassCopyObject(playerRequest);
    state.authorization = YTMGlassCopyObject(authorization);
    if (authorization != nil) YTMGlassLatestPlayerAuthorization = authorization;
    state.dataLoader = dataLoader;
    state.context = context;
    state.cryptor = cryptor;
    state.videoID = videoID ?: @"";
    state.observedRequestNumber = requestNumber;
    state.nextRequestNumber = requestNumber + 1;
    state.asynchronous = asynchronous;
    state.capturedAt = NSDate.date;
    @synchronized (YTMGlassSABRDownloader.class) {
        if (YTMGlassOnesieSessions == nil) {
            YTMGlassOnesieSessions = [NSMutableDictionary dictionary];
        }
        YTMGlassLastOnesieSession = state;
        if (videoID.length != 0) YTMGlassOnesieSessions[videoID] = state;
        YTMGlassPruneOnesieSessions();
    }
}

static YTMGlassOnesieSessionState *YTMGlassOnesieSessionForVideo(
    NSString *videoID) {
    @synchronized (YTMGlassSABRDownloader.class) {
        YTMGlassPruneOnesieSessions();
        YTMGlassOnesieSessionState *state = YTMGlassOnesieSessions[videoID];
        if (state != nil) return state;
        if (YTMGlassLastOnesieSession.videoID.length == 0 ||
            [YTMGlassLastOnesieSession.videoID isEqualToString:videoID]) {
            return YTMGlassLastOnesieSession;
        }
        return nil;
    }
}

BOOL YTMGlassHasNativeOnesieSession(NSString *videoID) {
    return YTMGlassOnesieSessionForVideo(videoID) != nil;
}

void YTMGlassBuildNativeOnesieRequest(
    NSString *videoID,
    YTMGlassNativeRequestCompletion completion) {
    YTMGlassOnesieSessionState *state = YTMGlassOnesieSessionForVideo(videoID);
    if (state == nil) {
        completion(nil, NSNotFound, [NSError errorWithDomain:@"YTMGlassOnesie"
            code:1 userInfo:@{NSLocalizedDescriptionKey:
                @"No native Onesie session is available."}]);
        return;
    }
    NSInteger requestNumber = 0;
    @synchronized (YTMGlassSABRDownloader.class) {
        requestNumber = MAX(state.nextRequestNumber,
            state.observedRequestNumber + 1);
        state.nextRequestNumber = requestNumber + 1;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (state.asynchronous && OriginalOnesieRequestAsync != NULL) {
            void (^nativeCompletion)(id, NSError *) = ^(id result, NSError *error) {
                NSURLRequest *request = YTMGlassURLRequestFromObject(result);
                if (request != nil) YTMGlassSABRSetNativeRequest(request);
                completion(request, requestNumber, error);
            };
            ((void (*)(id, SEL, id, id, id, id, id, NSInteger, id))
                OriginalOnesieRequestAsync)(
                    state.factory,
                    NSSelectorFromString(
                        @"onesieRequestForPlayerRequest:authorization:dataLoader:"
                         "context:cryptor:requestNumber:completionHandler:"),
                    YTMGlassCopyObject(state.playerRequest), state.authorization,
                    state.dataLoader, state.context, state.cryptor,
                    requestNumber, nativeCompletion);
            return;
        }
        if (OriginalOnesieRequest != NULL) {
            NSError *error = nil;
            id result = ((id (*)(id, SEL, id, id, id, id, NSInteger, NSError **))
                OriginalOnesieRequest)(
                    state.factory,
                    NSSelectorFromString(
                        @"onesieRequestForPlayerRequest:dataLoader:context:"
                         "cryptor:requestNumber:error:"),
                    YTMGlassCopyObject(state.playerRequest), state.dataLoader,
                    state.context, state.cryptor, requestNumber, &error);
            NSURLRequest *request = YTMGlassURLRequestFromObject(result);
            if (request != nil) YTMGlassSABRSetNativeRequest(request);
            completion(request, requestNumber, error);
            return;
        }
        completion(nil, requestNumber, [NSError errorWithDomain:@"YTMGlassOnesie"
            code:2 userInfo:@{NSLocalizedDescriptionKey:
                @"YouTube's native Onesie factory is unavailable."}]);
    });
}

// Newer YouTube versions renamed this to MLOnesieRequestFactoryImpl.
static NSString *YTMGlassOnesieFactoryClass(void) {
    return NSClassFromString(@"MLOnesieRequestFactoryImpl") != Nil ? @"MLOnesieRequestFactoryImpl"
                                                                    : @"MLOnesieRequestFactory";
}

static id YTMGlassOnesieRequest(id receiver,
                              SEL selector,
                              id playerRequest,
                              id dataLoader,
                              id context,
                              id cryptor,
                              NSInteger requestNumber,
                              NSError **error) {
    if (YTMGlassPlaybackFixMode() == 2) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:@"YTMGlassHLS" code:1
                userInfo:@{NSLocalizedDescriptionKey: @"Onesie is off for HLS streams."}];
        }
        return nil;
    }
    id result = OriginalOnesieRequest != NULL
        ? ((id (*)(id, SEL, id, id, id, id, NSInteger, NSError **))OriginalOnesieRequest)(
            receiver, selector, playerRequest, dataLoader, context, cryptor,
            requestNumber, error)
        : nil;
    NSURLRequest *builtRequest = YTMGlassURLRequestFromObject(result);
    if (builtRequest != nil) {
        NSURLRequest *request = builtRequest;
        YTMGlassSABRSetNativeRequest(request);
    }
    YTMGlassCaptureOnesieSession(receiver, playerRequest, nil, dataLoader,
        context, cryptor, requestNumber, NO);
    return result;
}

static void YTMGlassOnesieRequestAsync(id receiver,
                                     SEL selector,
                                     id playerRequest,
                                     id authorization,
                                     id dataLoader,
                                     id context,
                                     id cryptor,
                                     NSInteger requestNumber,
                                     void (^completion)(id, NSError *)) {
    if (YTMGlassPlaybackFixMode() == 2) {
        if (completion != nil) {
            completion(nil, [NSError errorWithDomain:@"YTMGlassHLS" code:1
                userInfo:@{NSLocalizedDescriptionKey: @"Onesie is off for HLS streams."}]);
        }
        return;
    }
    void (^wrapped)(id, NSError *) = ^(id result, NSError *error) {
        NSURLRequest *builtRequest = YTMGlassURLRequestFromObject(result);
        if (builtRequest != nil) {
            NSURLRequest *request = builtRequest;
            YTMGlassSABRSetNativeRequest(request);
        }
        YTMGlassCaptureOnesieSession(receiver, playerRequest, authorization,
            dataLoader, context, cryptor, requestNumber, YES);
        if (completion != nil) completion(result, error);
    };
    if (OriginalOnesieRequestAsync != NULL) {
        ((void (*)(id, SEL, id, id, id, id, id, NSInteger, id))OriginalOnesieRequestAsync)(
            receiver, selector, playerRequest, authorization, dataLoader, context,
            cryptor, requestNumber, wrapped);
    }
}

static void YTMGlassOnesieRequestCompletion(id receiver,
                                          SEL selector,
                                          id request,
                                          id error) {
    NSURLRequest *builtRequest = YTMGlassURLRequestFromObject(request);
    if (builtRequest != nil) {
        NSURLRequest *URLRequest = builtRequest;
        YTMGlassSABRSetNativeRequest(URLRequest);
    }
    if (OriginalOnesieRequestCompletion != NULL) {
        ((void (*)(id, SEL, id, id))OriginalOnesieRequestCompletion)(
            receiver, selector, request, error);
    }
}

static id YTMGlassHAMBuildURLRequest(id receiver, SEL selector) {
    id result = OriginalHAMBuildURLRequest != NULL
        ? ((id (*)(id, SEL))OriginalHAMBuildURLRequest)(receiver, selector)
        : nil;
    if ([result isKindOfClass:NSURLRequest.class]) {
        NSURLRequest *request = result;
        NSString *host = request.URL.host.lowercaseString;
        if ([host containsString:@"googlevideo.com"] &&
            [request.HTTPMethod.uppercaseString isEqualToString:@"POST"]) {
            NSData *rawBody = nil;
            SEL bodySelector = NSSelectorFromString(@"HTTPBody");
            if ([receiver respondsToSelector:bodySelector]) {
                rawBody = ((id (*)(id, SEL))objc_msgSend)(receiver, bodySelector);
            }
            NSMutableURLRequest *nativeRequest = [request mutableCopy];
            if ([rawBody isKindOfClass:NSData.class] && rawBody.length != 0) {
                nativeRequest.HTTPBody = rawBody;
                [nativeRequest setValue:nil forHTTPHeaderField:@"Content-Encoding"];
            }
            YTMGlassSABRSetNativeRequest(nativeRequest);
            if (YTMGlassTVPlaybackEnabled()) return YTMGlassTVRewriteStreamRequest(request, rawBody);
        }
    }
    return result;
}

static id YTMGlassGetValue(id object, NSArray<NSString *> *keys) {
    if (object == nil) return nil;
    for (NSString *key in keys) {
        SEL selector = NSSelectorFromString(key);
        if ([object respondsToSelector:selector]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(object, selector);
            if (value != nil) return value;
        }
        @try {
            id value = [object valueForKey:key];
            if (value != nil) return value;
        } @catch (__unused NSException *exception) {
        }
    }
    return nil;
}

static BOOL YTMGlassSetValue(id object, NSString *key, id value) {
    if (object == nil || key.length == 0) return NO;
    NSString *first = [[key substringToIndex:1] uppercaseString];
    NSString *setterName = [NSString stringWithFormat:@"set%@%@:", first,
        [key substringFromIndex:1]];
    SEL setter = NSSelectorFromString(setterName);
    if ([object respondsToSelector:setter]) {
        ((void (*)(id, SEL, id))objc_msgSend)(object, setter, value);
        return YES;
    }
    @try {
        [object setValue:value forKey:key];
        return YES;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static id YTMGlassCopyObject(id object) {
    if ([object respondsToSelector:@selector(copyWithZone:)]) {
        return [object copy];
    }
    return object;
}

static NSString *YTMGlassRequestVideoID(id request) {
    id value = YTMGlassGetValue(request, @[@"videoId", @"videoID", @"videoIdString"]);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static void YTMGlassCaptureService(id receiver, id request) {
    NSString *videoID = YTMGlassRequestVideoID(request);
    if (videoID.length != 0) YTMGlassLastCapturedVideoID = videoID;
    YTMGlassSABRSetCurrentVideoID(videoID);
    id requestCopy = YTMGlassCopyObject(request);
    @synchronized (YTMGlassSABRDownloader.class) {
        YTMGlassLastPlayerService = receiver;
        YTMGlassLastPlayerRequest = requestCopy;
        YTMGlassUsingRestoredRequest = NO;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            YTMGlassPersistPlayerRequest(requestCopy ?: request);
        });
        if (YTMGlassPlayerRequests == nil) YTMGlassPlayerRequests = [NSMutableDictionary dictionary];
        if (videoID.length != 0) {
            YTMGlassPlayerRequests[videoID] = @[receiver, requestCopy ?: request];
        }
    }
}

static NSMutableDictionary<NSString *, id> *YTMGlassPlayerResponses;
static NSMutableArray<NSString *> *YTMGlassPlayerResponseOrder;

static NSString *YTMGlassResponseVideoID(id response) {
    if (response == nil) return nil;
    id details = YTMGlassGetValue(response, @[@"videoDetails"]);
    id value = YTMGlassGetValue(details != nil ? details : response,
                              @[@"videoId", @"videoID", @"videoIdString"]);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

__attribute__((unused))
static void YTMGlassReportStreamingData(id response) {
    static NSUInteger logged = 0;
    if (response == nil || logged >= 2) return;
    SEL selector = NSSelectorFromString(@"streamingData");
    if (![response respondsToSelector:selector]) {
        YTMGlassDownloadLog(@"spoof", @"player response has no streamingData (%@)",
                          NSStringFromClass([response class]));
        logged++;
        return;
    }
    id streaming = ((id (*)(id, SEL))objc_msgSend)(response, selector);
    if (streaming == nil) {
        YTMGlassDownloadLog(@"spoof", @"player response streamingData nil");
        logged++;
        return;
    }
    logged++;
    NSString *text = [[streaming description]
        stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    while ([text containsString:@"  "]) {
        text = [text stringByReplacingOccurrencesOfString:@"  " withString:@" "];
    }
    const NSUInteger limit = 1500;
    for (NSUInteger offset = 0; offset < text.length && offset < limit * 3;
         offset += limit) {
        const NSUInteger length = MIN(limit, text.length - offset);
        YTMGlassDownloadLog(@"spoof", @"streaming[%lu] %@",
                          (unsigned long)(offset / limit),
                          [text substringWithRange:NSMakeRange(offset, length)]);
    }
}

static void YTMGlassCachePlayerResponse(id response) {
    if (response == nil) return;
    NSString *videoID =
        [YTMGlassStreamResolver videoIDFromPlayerResponse:response];
    if (videoID.length == 0) videoID = YTMGlassResponseVideoID(response);
    if (videoID.length == 0) return;
    @synchronized (YTMGlassSABRDownloader.class) {
        if (YTMGlassPlayerResponses == nil) {
            YTMGlassPlayerResponses = [NSMutableDictionary dictionary];
            YTMGlassPlayerResponseOrder = [NSMutableArray array];
        }
        if (YTMGlassPlayerResponses[videoID] == nil) {
            [YTMGlassPlayerResponseOrder addObject:videoID];
        }
        YTMGlassPlayerResponses[videoID] = response;
        while (YTMGlassPlayerResponseOrder.count > 8) {
            NSString *oldest = YTMGlassPlayerResponseOrder.firstObject;
            [YTMGlassPlayerResponseOrder removeObjectAtIndex:0];
            [YTMGlassPlayerResponses removeObjectForKey:oldest];
        }
    }
}

void YTMGlassStorePlayerResponse(NSString *videoID, id response) {
    if (videoID.length == 0 || response == nil) return;
    @synchronized (YTMGlassSABRDownloader.class) {
        if (YTMGlassPlayerResponses == nil) {
            YTMGlassPlayerResponses = [NSMutableDictionary dictionary];
            YTMGlassPlayerResponseOrder = [NSMutableArray array];
        }
        if (YTMGlassPlayerResponses[videoID] == nil) {
            [YTMGlassPlayerResponseOrder addObject:videoID];
        }
        YTMGlassPlayerResponses[videoID] = response;
        while (YTMGlassPlayerResponseOrder.count > 8) {
            NSString *oldest = YTMGlassPlayerResponseOrder.firstObject;
            [YTMGlassPlayerResponseOrder removeObjectAtIndex:0];
            [YTMGlassPlayerResponses removeObjectForKey:oldest];
        }
    }
}

// A retry needs a new response: the saved one's stream links may be dead.
void YTMGlassForgetPlayerResponse(NSString *videoID) {
    if (videoID.length == 0) return;
    @synchronized (YTMGlassSABRDownloader.class) {
        [YTMGlassPlayerResponses removeObjectForKey:videoID];
        [YTMGlassPlayerResponseOrder removeObject:videoID];
    }
}

id YTMGlassCachedPlayerResponse(NSString *videoID) {
    if (videoID.length == 0) return nil;
    id original = YTMGlassHLSOriginalResponse(videoID);
    if (original != nil) return original;
    @synchronized (YTMGlassSABRDownloader.class) {
        return YTMGlassPlayerResponses[videoID];
    }
}

static id YTMGlassObservedResponseBlock(id responseBlock) {
    if (responseBlock == nil) return nil;
    void (^original)(id, void *) = responseBlock;
    return [^(id playerResponse, void *cacheContext) {
        YTMGlassCachePlayerResponse(playerResponse);
        original(playerResponse, cacheContext);
    } copy];
}

static void YTMGlassMakePlayerRequest(id receiver,
                                    SEL selector,
                                    id request,
                                    id responseBlock,
                                    id errorBlock) {
    YTMGlassCaptureService(receiver, request);
    if (YTMGlassTVPlaybackEnabled()) YTMGlassTVPrefetch(YTMGlassRequestVideoID(request));
    YTMGlassMusicDislikePrefetch(YTMGlassRequestVideoID(request));
    if (OriginalMakePlayerRequest != NULL) {
        ((void (*)(id, SEL, id, id, id))OriginalMakePlayerRequest)(
            receiver, selector, request,
            YTMGlassObservedResponseBlock(responseBlock), errorBlock
        );
    }
}

static id YTMGlassMakePlaybackRequest(id receiver,
                                    SEL selector,
                                    id request,
                                    id responseBlock,
                                    id errorBlock) {
    YTMGlassCaptureService(receiver, request);
    if (YTMGlassTVPlaybackEnabled()) YTMGlassTVPrefetch(YTMGlassRequestVideoID(request));
    YTMGlassMusicDislikePrefetch(YTMGlassRequestVideoID(request));
    @synchronized (YTMGlassSABRDownloader.class) {
        YTMGlassLastPlaybackRequest = YTMGlassCopyObject(request);
        NSString *videoID = YTMGlassRequestVideoID(request);
        if (YTMGlassPlaybackRequests == nil) {
            YTMGlassPlaybackRequests = [NSMutableDictionary dictionary];
        }
        if (videoID.length != 0) {
            YTMGlassPlaybackRequests[videoID] = YTMGlassCopyObject(request);
        }
    }
    return OriginalMakePlaybackRequest != NULL
        ? ((id (*)(id, SEL, id, id, id))OriginalMakePlaybackRequest)(
            receiver, selector, request,
            YTMGlassObservedResponseBlock(responseBlock), errorBlock)
        : nil;
}

static void YTMGlassMakePrefetchPlayerRequest(id receiver,
                                            SEL selector,
                                            id request,
                                            id responseBlock,
                                            id errorBlock) {
    YTMGlassCaptureService(receiver, request);
    if (OriginalMakePrefetchPlayerRequest != NULL) {
        ((void (*)(id, SEL, id, id, id))OriginalMakePrefetchPlayerRequest)(
            receiver, selector, request, responseBlock, errorBlock
        );
    }
}

static void YTMGlassCaptureFactory(id receiver, id request, id properties, id result) {
    NSString *videoID = YTMGlassRequestVideoID(request);
    if (videoID.length != 0) YTMGlassLastCapturedVideoID = videoID;
    YTMGlassSABRSetCurrentVideoID(videoID);
    @synchronized (YTMGlassSABRDownloader.class) {
        YTMGlassLastPlayerFactory = receiver;
        YTMGlassLastPlayerRequest = YTMGlassCopyObject(request);
        YTMGlassUsingRestoredRequest = NO;
        id persistCopy = YTMGlassLastPlayerRequest;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            YTMGlassPersistPlayerRequest(persistCopy);
        });
        YTMGlassLastRequestProperties = properties;
        if (videoID.length != 0 && YTMGlassLastPlayerService != nil) {
            if (YTMGlassPlayerRequests == nil) {
                YTMGlassPlayerRequests = [NSMutableDictionary dictionary];
            }
            YTMGlassPlayerRequests[videoID] = @[
                YTMGlassLastPlayerService, YTMGlassCopyObject(request)
            ];
            if (YTMGlassLastPlaybackRequest != nil) {
                if (YTMGlassPlaybackRequests == nil) {
                    YTMGlassPlaybackRequests = [NSMutableDictionary dictionary];
                }
                YTMGlassPlaybackRequests[videoID] =
                    YTMGlassCopyObject(YTMGlassLastPlaybackRequest);
            }
        }
    }
    static BOOL dumped = YES;
    if (!dumped) {
        dumped = YES;
        for (NSArray *pair in @[@[@"request", request ?: [NSNull null]],
                                @[@"result", result ?: [NSNull null]]]) {
            id value = pair[1];
            if (value == [NSNull null]) continue;
            NSString *text = [[value description]
                stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
            while ([text containsString:@"  "]) {
                text = [text stringByReplacingOccurrencesOfString:@"  "
                                                       withString:@" "];
            }
            const NSUInteger limit = 1800;
            for (NSUInteger offset = 0; offset < text.length && offset < limit * 3;
                 offset += limit) {
                const NSUInteger length = MIN(limit, text.length - offset);
                YTMGlassDownloadLog(@"spoof", @"%@[%lu] %@", pair[0],
                                  (unsigned long)(offset / limit),
                                  [text substringWithRange:NSMakeRange(offset, length)]);
            }
        }
    }
}

static id YTMGlassFactoryRequest(id receiver, SEL selector, id request, id properties) {
    YTMGlassSABRSetCurrentVideoID(YTMGlassRequestVideoID(request));
    id result = OriginalFactoryRequest != NULL
        ? ((id (*)(id, SEL, id, id))OriginalFactoryRequest)(receiver, selector, request, properties)
        : nil;
    YTMGlassCaptureFactory(receiver, request, properties, result);
    return result;
}

static id YTMGlassFactoryRequestExtended(id receiver,
                                       SEL selector,
                                       id request,
                                       id properties,
                                       BOOL relaxation,
                                       id cacheToken,
                                       BOOL skipCache) {
    YTMGlassSABRSetCurrentVideoID(YTMGlassRequestVideoID(request));
    id result = OriginalFactoryRequestExtended != NULL
        ? ((id (*)(id, SEL, id, id, BOOL, id, BOOL))OriginalFactoryRequestExtended)(
            receiver, selector, request, properties, relaxation, cacheToken, skipCache)
        : nil;
    YTMGlassCaptureFactory(receiver, request, properties, result);
    return result;
}

static id YTMGlassLastInnerTubeContext;
static IMP OriginalContextShort;
static IMP OriginalContextMedium;
static IMP OriginalContextLong;

static void YTMGlassCaptureContext(id context) {
    if (context == nil) return;
    @synchronized (YTMGlassSABRDownloader.class) {
        if (YTMGlassLastInnerTubeContext == nil) {
        }
        YTMGlassLastInnerTubeContext = context;
    }
}

static id YTMGlassContextShort(id receiver, SEL selector, id pageID,
                             BOOL incognito, int criticality, id tracking,
                             BOOL sendIdentifier, long long serviceType) {
    id result = OriginalContextShort == NULL ? nil :
        ((id (*)(id, SEL, id, BOOL, int, id, BOOL, long long))OriginalContextShort)(
            receiver, selector, pageID, incognito, criticality, tracking,
            sendIdentifier, serviceType);
    YTMGlassCaptureContext(result);
    return result;
}

static id YTMGlassContextMedium(id receiver, SEL selector, id pageID,
                              BOOL incognito, int criticality, id tracking,
                              BOOL sendIdentifier, id nonce, id jars,
                              id attestation, long long serviceType) {
    id result = OriginalContextMedium == NULL ? nil :
        ((id (*)(id, SEL, id, BOOL, int, id, BOOL, id, id, id, long long))
            OriginalContextMedium)(receiver, selector, pageID, incognito,
                criticality, tracking, sendIdentifier, nonce, jars,
                attestation, serviceType);
    YTMGlassCaptureContext(result);
    return result;
}

static id YTMGlassContextLong(id receiver, SEL selector, id pageID,
                            BOOL incognito, int criticality, id tracking,
                            BOOL sendIdentifier, id nonce, id jars,
                            id attestation, id reauth, long long serviceType,
                            BOOL isPrefetch) {
    id result = OriginalContextLong == NULL ? nil :
        ((id (*)(id, SEL, id, BOOL, int, id, BOOL, id, id, id, id, long long, BOOL))
            OriginalContextLong)(receiver, selector, pageID, incognito,
                criticality, tracking, sendIdentifier, nonce, jars, attestation,
                reauth, serviceType, isPrefetch);
    YTMGlassCaptureContext(result);
    return result;
}

static IMP OriginalPlayerServiceInit;

static id YTMGlassPlayerServiceInit(id receiver, SEL selector) {
    id result = OriginalPlayerServiceInit == NULL ? receiver :
        ((id (*)(id, SEL))OriginalPlayerServiceInit)(receiver, selector);
    if (result != nil) {
        @synchronized (YTMGlassSABRDownloader.class) {
            if (YTMGlassLastPlayerService == nil) {
                YTMGlassLastPlayerService = result;
            }
        }
    }
    return result;
}

static void YTMGlassInstallPlayerServiceHook(void) {
    YTMGlassInstallInstanceHook(@"YTPlayerService", @"init",
                              (IMP)YTMGlassPlayerServiceInit,
                              &OriginalPlayerServiceInit);
    YTMGlassInstallInstanceHook(@"YTAccountScopedInnerTubeContextFactory",
        @"contextWithPageID:isIncognitoActive:criticality:clickTrackingInfo:sendDeviceIdentifier:serviceType:",
        (IMP)YTMGlassContextShort, &OriginalContextShort);
    YTMGlassInstallInstanceHook(@"YTAccountScopedInnerTubeContextFactory",
        @"contextWithPageID:isIncognitoActive:criticality:clickTrackingInfo:sendDeviceIdentifier:clientScreenNonce:consistencyTokenJars:attestationResponseData:serviceType:",
        (IMP)YTMGlassContextMedium, &OriginalContextMedium);
    YTMGlassInstallInstanceHook(@"YTAccountScopedInnerTubeContextFactory",
        @"contextWithPageID:isIncognitoActive:criticality:clickTrackingInfo:sendDeviceIdentifier:clientScreenNonce:consistencyTokenJars:attestationResponseData:reauthProofToken:serviceType:isPrefetch:",
        (IMP)YTMGlassContextLong, &OriginalContextLong);
    BOOL serviceInstalled = YTMGlassInstallInstanceHook(
        @"YTPlayerService",
        @"makePlayerRequest:responseBlock:errorBlock:",
        (IMP)YTMGlassMakePlayerRequest,
        &OriginalMakePlayerRequest
    );
    BOOL playbackInstalled = YTMGlassInstallInstanceHook(
        @"YTPlayerService",
        @"makePlaybackRequest:responseBlock:errorBlock:",
        (IMP)YTMGlassMakePlaybackRequest,
        &OriginalMakePlaybackRequest
    );
    BOOL prefetchInstalled = YTMGlassInstallInstanceHook(
        @"YTPlayerService",
        @"makePrefetchPlayerRequest:responseBlock:errorBlock:",
        (IMP)YTMGlassMakePrefetchPlayerRequest,
        &OriginalMakePrefetchPlayerRequest
    );
    BOOL factoryInstalled = YTMGlassInstallInstanceHook(
        @"YTPlayerRequestFactoryImpl",
        @"requestForPlayerWithPlayerRequest:URLRequestProperties:",
        (IMP)YTMGlassFactoryRequest,
        &OriginalFactoryRequest
    );
    BOOL extendedInstalled = YTMGlassInstallInstanceHook(
        @"YTPlayerRequestFactoryImpl",
        @"requestForPlayerWithPlayerRequest:URLRequestProperties:enablePlayerResponseCacheKeyRelaxation:playerResponseCacheToken:skipInnertubeCacheLookup:",
        (IMP)YTMGlassFactoryRequestExtended,
        &OriginalFactoryRequestExtended
    );
    BOOL onesieInstalled = YTMGlassInstallInstanceHook(
        YTMGlassOnesieFactoryClass(),
        @"onesieRequestForPlayerRequest:dataLoader:context:cryptor:requestNumber:error:",
        (IMP)YTMGlassOnesieRequest,
        &OriginalOnesieRequest
    );
    BOOL onesieAsyncInstalled = YTMGlassInstallInstanceHook(
        YTMGlassOnesieFactoryClass(),
        @"onesieRequestForPlayerRequest:authorization:dataLoader:context:cryptor:requestNumber:completionHandler:",
        (IMP)YTMGlassOnesieRequestAsync,
        &OriginalOnesieRequestAsync
    );
    BOOL onesieCompletionInstalled = YTMGlassInstallInstanceHook(
        @"MLOnesieUMPFetcherTask",
        @"onRequestFactoryCompletionWithRequest:error:",
        (IMP)YTMGlassOnesieRequestCompletion,
        &OriginalOnesieRequestCompletion
    );
    BOOL HAMRequestInstalled = YTMGlassInstallInstanceHook(
        @"HAMDataLoadRequest",
        @"buildURLRequest",
        (IMP)YTMGlassHAMBuildURLRequest,
        &OriginalHAMBuildURLRequest
    );
    if (serviceInstalled && playbackInstalled && prefetchInstalled &&
        factoryInstalled && extendedInstalled && onesieInstalled &&
        onesieAsyncInstalled && onesieCompletionInstalled && HAMRequestInstalled) {
        YTMGlassDownloadLog(@"reload", @"player path hooked");
        return;
    }
    YTMGlassPlayerHookAttempts += 1;
    if (YTMGlassPlayerHookAttempts >= 30) {
        YTMGlassDownloadLog(@"reload", @"player path unavailable service=%d playback=%d prefetch=%d factory=%d extended=%d onesie=%d async=%d completion=%d ham=%d",
            serviceInstalled, playbackInstalled, prefetchInstalled,
            factoryInstalled, extendedInstalled, onesieInstalled,
            onesieAsyncInstalled, onesieCompletionInstalled, HAMRequestInstalled);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC),
        dispatch_get_main_queue(), ^{ YTMGlassInstallPlayerServiceHook(); });
}

void YTMGlassPreparePlayerWithRoute(NSString *videoID,
                                  BOOL forcePlayerRoute,
                                  YTMGlassPlayerReloadCompletion completion) {
    id service = nil;
    id request = nil;
    id playbackRequest = nil;
    @synchronized (YTMGlassSABRDownloader.class) {
        NSArray *pair = YTMGlassPlayerRequests[videoID];
        service = pair.count > 0 ? pair[0] : nil;
        request = pair.count > 1 ? pair[1] : nil;
        playbackRequest = YTMGlassPlaybackRequests[videoID];
        if (service == nil &&
            [YTMGlassRequestVideoID(YTMGlassLastPlayerRequest) isEqualToString:videoID]) {
            service = YTMGlassLastPlayerService;
            request = YTMGlassLastPlayerRequest;
            playbackRequest = YTMGlassLastPlaybackRequest;
        }
    }
    if (service == nil || request == nil) {
        NSError *error = [NSError errorWithDomain:@"YTMGlassPlayerPrepare" code:1
            userInfo:@{NSLocalizedDescriptionKey:
                @"YouTube has not created a player request for this video."}];
        completion(nil, error);
        return;
    }
    if (forcePlayerRoute) playbackRequest = nil;
    YTMGlassSABRSetCurrentVideoID(videoID);
    YTMGlassDownloadLog(@"prepare", @"native request video=%@ route=%@", videoID,
        playbackRequest != nil && OriginalMakePlaybackRequest != NULL
            ? @"playback" : @"player");
    dispatch_async(dispatch_get_main_queue(), ^{
        void (^response)(id, id) = ^(id playerResponse, __unused id cacheContext) {
            completion(YTMGlassHLSOriginalResponse(videoID) ?: playerResponse, nil);
        };
        void (^failure)(NSError *) = ^(NSError *error) {
            completion(nil, error);
        };
        if (playbackRequest != nil && OriginalMakePlaybackRequest != NULL) {
            ((id (*)(id, SEL, id, id, id))OriginalMakePlaybackRequest)(
                service,
                NSSelectorFromString(@"makePlaybackRequest:responseBlock:errorBlock:"),
                YTMGlassCopyObject(playbackRequest), response, failure);
        } else if (OriginalMakePlayerRequest != NULL) {
            ((void (*)(id, SEL, id, id, id))OriginalMakePlayerRequest)(
                service,
                NSSelectorFromString(@"makePlayerRequest:responseBlock:errorBlock:"),
                YTMGlassCopyObject(request), response, failure);
        } else {
            NSError *error = [NSError errorWithDomain:@"YTMGlassPlayerPrepare" code:2
                userInfo:@{NSLocalizedDescriptionKey:
                    @"YouTube's player service is unavailable."}];
            completion(nil, error);
        }
    });
}

void YTMGlassPreparePlayer(NSString *videoID,
                         YTMGlassPlayerReloadCompletion completion) {
    YTMGlassPreparePlayerWithRoute(videoID, NO, completion);
}

static NSURL *YTMGlassRequestSeedURL(void) {
    return [YTMGlassApplicationSupportDirectory()
        URLByAppendingPathComponent:@"player-request.pb"];
}

static void YTMGlassPersistPlayerRequest(id request) {
    static NSTimeInterval lastWrite;
    NSTimeInterval now = NSDate.date.timeIntervalSinceReferenceDate;
    if (now - lastWrite < 60.0) return;
    if (![request respondsToSelector:NSSelectorFromString(@"data")]) {
        return;
    }
    NSData *encoded = ((id (*)(id, SEL))objc_msgSend)(
        request, NSSelectorFromString(@"data"));
    if (![encoded isKindOfClass:NSData.class] || encoded.length == 0) return;
    lastWrite = now;
    [encoded writeToURL:YTMGlassRequestSeedURL() atomically:YES];
}

NSString *YTMGlassPlayerOnBehalfOfUser(void) {
    id request = nil;
    @synchronized (YTMGlassSABRDownloader.class) {
        request = YTMGlassLastPlayerRequest;
    }
    if (request == nil) return nil;
    @try {
        id value = [request valueForKeyPath:@"context.user.onBehalfOfUser"];
        return [value isKindOfClass:NSString.class] && [value length] != 0 ? value : nil;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

void YTMGlassDiscardRestoredRequest(void) {
    BOOL restored = NO;
    @synchronized (YTMGlassSABRDownloader.class) {
        restored = YTMGlassUsingRestoredRequest;
        if (restored) {
            YTMGlassLastPlayerRequest = nil;
            YTMGlassUsingRestoredRequest = NO;
        }
    }
    if (!restored) return;
    [NSFileManager.defaultManager removeItemAtURL:YTMGlassRequestSeedURL()
                                            error:NULL];
    YTMGlassDownloadLog(@"resolve", @"discarded stale player request seed");
}

void YTMGlassRestorePlayerRequest(void) {
    @synchronized (YTMGlassSABRDownloader.class) {
        if (YTMGlassLastPlayerRequest != nil) return;
    }
    NSData *encoded = [NSData dataWithContentsOfURL:YTMGlassRequestSeedURL()];
    if (encoded.length == 0) return;
    Class requestClass = NSClassFromString(@"YTIPlayerRequest");
    SEL parse = NSSelectorFromString(@"parseFromData:error:");
    if (requestClass == Nil || ![requestClass respondsToSelector:parse]) return;
    NSError *error = nil;
    id restored = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(
        requestClass, parse, encoded, &error);
    if (restored == nil) {
        YTMGlassDownloadLog(@"resolve", @"request seed parse failed error=%@",
            error.localizedDescription ?: @"unknown");
        return;
    }
    @synchronized (YTMGlassSABRDownloader.class) {
        YTMGlassLastPlayerRequest = restored;
        YTMGlassUsingRestoredRequest = YES;
    }
    YTMGlassDownloadLog(@"resolve", @"restored player request bytes=%lu",
        (unsigned long)encoded.length);
}

static IMP OriginalOfflineVideoExecute;
static IMP OriginalOfflineVideoExecuteCompletion;

static __weak UIView *YTMGlassMenuSourceView;

static void YTMGlassCaptureMenuSource(id view) {
    if ([view isKindOfClass:UIView.class]) {
        YTMGlassMenuSourceView = view;
    }
}

static IMP OriginalShowMenuCompletion;
static IMP OriginalShowMenuSkipCompletion;
static IMP OriginalActionsForRenderersLog;

static void YTMGlassShowMenuCompletion(id receiver, SEL selector, id renderer,
                                     id view, id entry, id block, BOOL cancel,
                                     BOOL log, id responder, id completion) {
    YTMGlassCaptureMenuSource(view);
    if (OriginalShowMenuCompletion == NULL) return;
    YTMGlassPrepareNativeMenu(view);
    ((void (*)(id, SEL, id, id, id, id, BOOL, BOOL, id, id))
        OriginalShowMenuCompletion)(receiver, selector, renderer, view, entry,
                                    block, cancel, log, responder, completion);
    YTMGlassPrepareNativeMenu(nil);
}

static void YTMGlassShowMenuSkipCompletion(id receiver, SEL selector, id renderer,
                                         id view, id entry, id block,
                                         BOOL cancel, BOOL log, BOOL skip,
                                         id responder, id completion) {
    YTMGlassCaptureMenuSource(view);
    if (OriginalShowMenuSkipCompletion == NULL) return;
    YTMGlassPrepareNativeMenu(view);
    ((void (*)(id, SEL, id, id, id, id, BOOL, BOOL, BOOL, id, id))
        OriginalShowMenuSkipCompletion)(receiver, selector, renderer, view,
                                        entry, block, cancel, log, skip,
                                        responder, completion);
    YTMGlassPrepareNativeMenu(nil);
}

static NSString *YTMGlassMenuItemIcon(id renderer) {
    NSString *text = nil;
    @try {
        text = [renderer description];
    } @catch (__unused NSException *exception) {
        return nil;
    }
    NSRange range = [text rangeOfString:@"icon_type: "];
    if (range.location == NSNotFound) return nil;
    NSUInteger start = NSMaxRange(range);
    NSUInteger end = start;
    while (end < text.length) {
        unichar character = [text characterAtIndex:end];
        if (!((character >= 'A' && character <= 'Z') || character == '_' || (character >= '0' && character <= '9'))) break;
        end++;
    }
    return end > start ? [text substringWithRange:NSMakeRange(start, end - start)] : nil;
}

static id YTMGlassFilteredMenuRenderers(id renderers) {
    if (![renderers isKindOfClass:NSArray.class] || [renderers count] == 0) return renderers;
    if (YTMGlassDebugLogsEnabled()) {
        NSMutableArray *icons = [NSMutableArray array];
        for (id renderer in (NSArray *)renderers) [icons addObject:YTMGlassMenuItemIcon(renderer) ?: NSStringFromClass([renderer class])];
        YTMGlassDebugLog(@"menu", @"items %@", [icons componentsJoinedByString:@","]);
    }
    NSDictionary<NSString *, NSString *> *hidden = @{
        @"CAST_ICON": @"YTMGlass.Preference.Menu.CastHidden",
        @"QUEUE_PLAY_NEXT": @"YTMGlass.Preference.Menu.PlayNextHidden",
        @"QUEUE_PLAY_LAST": @"YTMGlass.Preference.Menu.PlayLastHidden",
        @"ADD_TO_REMOTE_QUEUE": @"YTMGlass.Preference.Menu.PlayLastHidden",
        @"FLAG": @"YTMGlass.Preference.Menu.ReportHidden",
        @"ADD_TO_WATCH_LATER": @"YTMGlass.Preference.Menu.WatchLaterHidden",
        @"BOOKMARK_BORDER": @"YTMGlass.Preference.Menu.SaveHidden",
        @"OFFLINE_ADD": @"YTMGlass.Preference.Menu.DownloadHidden",
        @"SHARE_ARROW": @"YTMGlass.Preference.Menu.ShareHidden",
        @"HIDE": @"YTMGlass.Preference.Menu.NotInterestedHidden",
        @"PERSON_CIRCLE_SLASH": @"YTMGlass.Preference.Menu.DontRecommendHidden",
        @"OUTLINE_YOUTUBE_MUSIC": @"YTMGlass.Preference.Menu.YouTubeMusicHidden"
    };
    BOOL any = NO;
    for (NSString *key in [NSSet setWithArray:hidden.allValues]) {
        if (YTMGlassFeatureEnabled(key)) any = YES;
    }
    if (!any) return renderers;
    NSMutableArray *kept = [NSMutableArray arrayWithCapacity:[renderers count]];
    for (id renderer in (NSArray *)renderers) {
        NSString *key = hidden[YTMGlassMenuItemIcon(renderer) ?: @""];
        if (key != nil && YTMGlassFeatureEnabled(key)) continue;
        [kept addObject:renderer];
    }
    return kept.count == [renderers count] ? renderers : kept;
}

static id YTMGlassActionsForRenderersLog(id receiver, SEL selector, id renderers,
                                       id view, id entry, BOOL log,
                                       id responder) {
    id allRenderers = renderers;
    renderers = YTMGlassFilteredMenuRenderers(renderers);
    YTMGlassCaptureMenuSource(view);
    if (OriginalActionsForRenderersLog == NULL) return nil;
    id actions = ((id (*)(id, SEL, id, id, id, BOOL, id))OriginalActionsForRenderersLog)(
        receiver, selector, renderers, view, entry, log, responder);
    YTMGlassRouteSpeedMenuItem(renderers, actions, view, responder);
    return YTMGlassAiSListAppendMenuAction(allRenderers, actions);
}

static UIView *YTMGlassOverflowButtonInside(UIView *root) {
    if (root == nil || root.window == nil) return nil;
    NSString *identifier = root.accessibilityIdentifier.lowercaseString ?: @"";
    if ([identifier containsString:@"menu"] ||
        [identifier containsString:@"overflow"] ||
        [identifier containsString:@"action_button"]) {
        CGRect frame = root.bounds;
        if (CGRectGetWidth(frame) > 8.0 && CGRectGetWidth(frame) < 80.0 &&
            CGRectGetHeight(frame) > 8.0) {
            return root;
        }
    }
    for (UIView *child in root.subviews) {
        UIView *found = YTMGlassOverflowButtonInside(child);
        if (found != nil) return found;
    }
    return nil;
}

static NSString *YTMGlassOfflineCommandVideoID(id command) {
    for (NSString *name in @[@"offlineVideoEndpoint", @"offlineVideoCommand"]) {
        id endpoint = YTMGlassGetValue(command, @[name]);
        id value = YTMGlassGetValue(endpoint, @[@"videoId", @"videoID"]);
        if ([value isKindOfClass:NSString.class] && [value length] != 0) {
            return value;
        }
    }
    id direct = YTMGlassGetValue(command, @[@"videoId", @"videoID"]);
    if ([direct isKindOfClass:NSString.class] && [direct length] != 0) {
        return direct;
    }
    NSString *dump = nil;
    @try {
        dump = [command description];
    } @catch (__unused NSException *exception) {
        return nil;
    }
    if (dump.length == 0) return nil;
    static NSRegularExpression *expression;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        expression = [NSRegularExpression
            regularExpressionWithPattern:
                @"video_?[Ii]d:\\s*\"([A-Za-z0-9_-]{11})\""
                                 options:0
                                   error:NULL];
    });
    NSTextCheckingResult *match = [expression firstMatchInString:dump options:0
        range:NSMakeRange(0, dump.length)];
    if (match != nil) {
        return [dump substringWithRange:[match rangeAtIndex:1]];
    }
    static NSRegularExpression *packed;
    static dispatch_once_t packedToken;
    dispatch_once(&packedToken, ^{
        packed = [NSRegularExpression
            regularExpressionWithPattern:@"\\\\n\\\\013([A-Za-z0-9_-]{11})"
                                 options:0
                                   error:NULL];
    });
    NSTextCheckingResult *packedMatch = [packed firstMatchInString:dump options:0
        range:NSMakeRange(0, dump.length)];
    if (packedMatch != nil) {
        return [dump substringWithRange:[packedMatch rangeAtIndex:1]];
    }
    YTMGlassDownloadLog(@"feed", @"no video id in command dump=%@",
        dump.length > 300 ? [dump substringToIndex:300] : dump);
    return nil;
}

static BOOL YTMGlassHandleFeedDownload(id command, id view, id sender) {
    const NSInteger placement = YTMGlassDownloadPlacement();
    NSString *videoID = YTMGlassOfflineCommandVideoID(command);
    UIView *anchor = [view isKindOfClass:UIView.class] ? view : nil;
    if (anchor.window == nil && [sender isKindOfClass:UIView.class]) {
        anchor = sender;
    }
    if (anchor.window == nil) {
        id senderView = YTMGlassGetValue(sender, @[@"view", @"contentView", @"cell", @"_cell"]);
        if ([senderView respondsToSelector:@selector(contentView)] &&
            ![senderView isKindOfClass:UIView.class]) {
            senderView = YTMGlassGetValue(senderView, @[@"contentView"]);
        }
        if ([senderView isKindOfClass:UIView.class]) {
            UIView *cell = senderView;
            UIView *overflow = YTMGlassOverflowButtonInside(cell);
            anchor = overflow ?: cell;
        }
    }
    if (anchor.window == nil && YTMGlassMenuSourceView.window != nil) {
        anchor = YTMGlassMenuSourceView;
    }
    if (placement != 2 && placement != 3) return NO;
    if (videoID.length == 0) return NO;
    YTMGlassShowNotice(YTMGlassLocalized(@"Preparing download"));
    YTMGlassResolvePlayerResponse(videoID, ^(id response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (response == nil) {
                YTMGlassDownloadLog(@"feed", @"resolve failed video=%@ error=%@",
                    videoID, error.localizedDescription ?: @"unknown");
                YTMGlassShowNotice(YTMGlassLocalized(@"Download unavailable"));
                return;
            }
            [YTMGlassDownloadCoordinator.sharedCoordinator
                showDownloadMenuForResponse:response
                                 sourceView:anchor];
        });
    });
    return YES;
}

static void YTMGlassOfflineVideoExecute(id receiver, SEL selector, id command,
                                      id entry, id view, id sender) {
    if (YTMGlassHandleFeedDownload(command, view, sender)) return;
    if (OriginalOfflineVideoExecute == NULL) return;
    ((void (*)(id, SEL, id, id, id, id))OriginalOfflineVideoExecute)(
        receiver, selector, command, entry, view, sender);
}

static IMP OriginalLegacyOfflineVideoExecute;

static void YTMGlassLegacyOfflineVideoExecute(id receiver, SEL selector, id command,
                                            id entry, id view, id sender) {
    if (YTMGlassHandleFeedDownload(command, view, sender)) return;
    if (OriginalLegacyOfflineVideoExecute == NULL) return;
    ((void (*)(id, SEL, id, id, id, id))OriginalLegacyOfflineVideoExecute)(
        receiver, selector, command, entry, view, sender);
}

static void YTMGlassOfflineVideoExecuteCompletion(id receiver, SEL selector,
                                                id command, id entry, id view,
                                                id sender, id block) {
    if (YTMGlassHandleFeedDownload(command, view, sender)) return;
    if (OriginalOfflineVideoExecuteCompletion == NULL) return;
    ((void (*)(id, SEL, id, id, id, id, id))OriginalOfflineVideoExecuteCompletion)(
        receiver, selector, command, entry, view, sender, block);
}

void YTMGlassInstallFeedDownloadHooks(void) {
    YTMGlassInstallInstanceHook(@"YTMenuController",
        @"showMenuWithMenuRenderer:fromView:entry:dismissalBlock:addCancelAction:shouldLogItems:firstResponder:completion:",
        (IMP)YTMGlassShowMenuCompletion, &OriginalShowMenuCompletion);
    YTMGlassInstallInstanceHook(@"YTMenuController",
        @"showMenuWithMenuRenderer:fromView:entry:dismissalBlock:addCancelAction:shouldLogItems:skipCollapsedState:firstResponder:completion:",
        (IMP)YTMGlassShowMenuSkipCompletion, &OriginalShowMenuSkipCompletion);
    YTMGlassInstallInstanceHook(@"YTMenuController",
        @"actionsForRenderers:fromView:entry:shouldLogItems:firstResponder:",
        (IMP)YTMGlassActionsForRenderersLog, &OriginalActionsForRenderersLog);
    BOOL a = YTMGlassInstallInstanceHook(@"YTOfflineVideoEndpointCommandHandlerImpl",
        @"executeWithCommand:entry:fromView:sender:",
        (IMP)YTMGlassOfflineVideoExecute, &OriginalOfflineVideoExecute);
    BOOL b = YTMGlassInstallInstanceHook(@"YTOfflineVideoEndpointCommandHandlerImpl",
        @"executeWithCommand:entry:fromView:sender:completionBlock:",
        (IMP)YTMGlassOfflineVideoExecuteCompletion,
        &OriginalOfflineVideoExecuteCompletion);
    BOOL legacy = NO;
    if (!a) {
        legacy = YTMGlassInstallInstanceHook(@"YTOfflineVideoEndpointCommandHandler",
            @"executeWithCommand:entry:fromView:sender:",
            (IMP)YTMGlassLegacyOfflineVideoExecute, &OriginalLegacyOfflineVideoExecute);
    }
    YTMGlassDownloadLog(@"feed", @"hooks execute=%d completion=%d legacy=%d", a, b, legacy);
}

BOOL YTMGlassPlaybackTemplateReady(void) {
    @synchronized (YTMGlassSABRDownloader.class) {
        if (YTMGlassLastPlayerRequest == nil) return NO;
        if (YTMGlassLastPlayerService != nil) return YES;
    }
    return NSClassFromString(@"YTPlayerService") != Nil;
}

void YTMGlassResolvePlayerResponse(NSString *videoID,
                                 YTMGlassPlayerReloadCompletion completion) {
    if (videoID.length == 0) {
        completion(nil, [NSError errorWithDomain:@"YTMGlassPlayerResolve" code:1
            userInfo:@{NSLocalizedDescriptionKey: @"No video identifier."}]);
        return;
    }
    id cached = YTMGlassCachedPlayerResponse(videoID);
    if (cached != nil) {
        YTMGlassDownloadLog(@"resolve", @"cached video=%@", videoID);
        completion(cached, nil);
        return;
    }
    id service = nil;
    id sourceRequest = nil;
    @synchronized (YTMGlassSABRDownloader.class) {
        NSArray *pair = YTMGlassPlayerRequests[videoID];
        if (pair.count > 1) {
            service = pair[0];
            sourceRequest = pair[1];
        } else {
            service = YTMGlassLastPlayerService;
            sourceRequest = YTMGlassLastPlayerRequest;
        }
    }
    if (service == nil) {
        Class serviceClass = NSClassFromString(@"YTPlayerService");
        if (serviceClass != Nil) {
            @try {
                service = [[serviceClass alloc] init];
            } @catch (__unused NSException *exception) {
                service = nil;
            }
            YTMGlassDownloadLog(@"resolve", @"constructed player service=%d",
                service != nil);
            if (service != nil) {
                @synchronized (YTMGlassSABRDownloader.class) {
                    if (YTMGlassLastPlayerService == nil) {
                        YTMGlassLastPlayerService = service;
                    }
                }
            }
        }
    }
    if (sourceRequest == nil && YTMGlassLastInnerTubeContext != nil) {
        id built = [NSClassFromString(@"YTIPlayerRequest") new];
        if (YTMGlassSetValue(built, @"context",
                           YTMGlassCopyObject(YTMGlassLastInnerTubeContext))) {
            sourceRequest = built;
        }
    }
    if (service == nil || sourceRequest == nil || OriginalMakePlayerRequest == NULL) {
        completion(nil, [NSError errorWithDomain:@"YTMGlassPlayerResolve" code:2
            userInfo:@{NSLocalizedDescriptionKey:
                [NSString stringWithFormat:
                    @"No player request template (service=%d context=%d).",
                    service != nil, YTMGlassLastInnerTubeContext != nil]}]);
        return;
    }
    id request = YTMGlassCopyObject(sourceRequest);
    if (!YTMGlassSetValue(request, @"videoId", videoID)) {
        completion(nil, [NSError errorWithDomain:@"YTMGlassPlayerResolve" code:3
            userInfo:@{NSLocalizedDescriptionKey:
                @"YouTube's player request could not be retargeted."}]);
        return;
    }
    YTMGlassSetValue(request, @"playlistId", @"");
    YTMGlassSetValue(request, @"params", @"");
    YTMGlassSetValue(request, @"playlistIndex", @0);
    id playback = YTMGlassGetValue(request, @[@"playbackContext"]);
    id contentPlayback = YTMGlassGetValue(playback, @[@"contentPlaybackContext"]);
    YTMGlassSetValue(contentPlayback, @"currentUrl", @"");
    YTMGlassSetValue(contentPlayback, @"referer", @"");
    YTMGlassDownloadLog(@"resolve", @"request video=%@", videoID);
    dispatch_async(dispatch_get_main_queue(), ^{
        ((void (*)(id, SEL, id, id, id))OriginalMakePlayerRequest)(
            service,
            NSSelectorFromString(@"makePlayerRequest:responseBlock:errorBlock:"),
            request,
            ^(id receivedResponse, __unused id cacheContext) {
                id playerResponse = YTMGlassHLSOriginalResponse(videoID) ?: receivedResponse;
                NSString *resolved = nil;
                id details = YTMGlassGetValue(playerResponse, @[@"videoDetails"]);
                id value = YTMGlassGetValue(details, @[@"videoId", @"videoID"]);
                if ([value isKindOfClass:NSString.class]) resolved = value;
                id streaming = YTMGlassGetValue(playerResponse, @[@"streamingData"]);
                if (streaming == nil) {
                    id nested = YTMGlassGetValue(playerResponse, @[@"playerData"]);
                    streaming = YTMGlassGetValue(nested, @[@"streamingData"]);
                }
                id ustreamer = YTMGlassGetValue(streaming,
                    @[@"mediaUstreamerRequestConfig"]);
                id config = YTMGlassGetValue(ustreamer,
                    @[@"videoPlaybackUstreamerConfig"]);
                YTMGlassDownloadLog(@"resolve",
                    @"response video=%@ resolved=%@ streaming=%d ustreamer=%d config=%d",
                    videoID, resolved ?: @"none", streaming != nil,
                    ustreamer != nil, config != nil);
                if (playerResponse != nil) {
                    YTMGlassStorePlayerResponse(videoID, playerResponse);
                }
                completion(playerResponse, nil);
            },
            ^(NSError *error) {
                YTMGlassDownloadLog(@"resolve", @"error video=%@ error=%@",
                    videoID, error.localizedDescription ?: @"unknown");
                completion(nil, error);
            });
    });
}

void YTMGlassReloadPlayer(NSString * _Nullable videoID,
                        NSString *token,
                        YTMGlassPlayerReloadCompletion completion) {
    id service = nil;
    id request = nil;
    id playbackRequest = nil;
    @synchronized (YTMGlassSABRDownloader.class) {
        NSArray *pair = videoID.length != 0 ? YTMGlassPlayerRequests[videoID] : nil;
        service = pair.count > 0 ? pair[0] : YTMGlassLastPlayerService;
        request = pair.count > 1 ? pair[1] : YTMGlassLastPlayerRequest;
        playbackRequest = YTMGlassLastPlaybackRequest;
    }
    if ((OriginalMakePlayerRequest == NULL && OriginalMakePlaybackRequest == NULL) ||
        service == nil || request == nil || token.length == 0) {
        NSError *error = [NSError errorWithDomain:@"YTMGlassPlayerReload" code:1
            userInfo:@{NSLocalizedDescriptionKey: @"No matching YouTube player request is available."}];
        completion(nil, error);
        return;
    }
    id mutableRequest = YTMGlassCopyObject(request);
    id playback = YTMGlassCopyObject(YTMGlassGetValue(mutableRequest, @[@"playbackContext"]));
    if (playback == nil) playback = [NSClassFromString(@"YTIPlaybackContext") new];
    id params = [NSClassFromString(@"YTIReloadPlaybackParams") new];
    id reload = [NSClassFromString(@"YTIReloadPlaybackContext") new];
    BOOL configured = YTMGlassSetValue(params, @"token", token) &&
        YTMGlassSetValue(reload, @"reloadPlaybackParams", params) &&
        YTMGlassSetValue(playback, @"reloadPlaybackContext", reload) &&
        YTMGlassSetValue(mutableRequest, @"playbackContext", playback);
    if (!configured) {
        NSError *error = [NSError errorWithDomain:@"YTMGlassPlayerReload" code:2
            userInfo:@{NSLocalizedDescriptionKey: @"YouTube's reload request could not be configured."}];
        completion(nil, error);
        return;
    }
    id routedRequest = nil;
    if (playbackRequest != nil && OriginalMakePlaybackRequest != NULL) {
        Class playbackClass = NSClassFromString(@"YTPlaybackRequest");
        SEL initializer = NSSelectorFromString(
            @"initWithProtoRequest:URLRequestProperties:CPN:QOEController:latencyLogger:streamingWatchEnabled:enablePlayerResponseCacheKeyRelaxation:playerResponseCacheToken:streamingWatchHandlers:");
        id allocated = [playbackClass alloc];
        if ([allocated respondsToSelector:initializer]) {
            BOOL streaming = ((BOOL (*)(id, SEL))objc_msgSend)(
                playbackRequest, NSSelectorFromString(@"streamingWatchEnabled"));
            BOOL relaxation = ((BOOL (*)(id, SEL))objc_msgSend)(
                playbackRequest, NSSelectorFromString(@"enablePlayerResponseCacheKeyRelaxation"));
            routedRequest = ((id (*)(id, SEL, id, id, id, id, id, BOOL, BOOL, id, id))objc_msgSend)(
                allocated,
                initializer,
                mutableRequest,
                YTMGlassGetValue(playbackRequest, @[@"URLRequestProperties"]),
                YTMGlassGetValue(playbackRequest, @[@"CPN"]),
                YTMGlassGetValue(playbackRequest, @[@"QOEController"]),
                YTMGlassGetValue(playbackRequest, @[@"latencyLogger"]),
                streaming,
                relaxation,
                YTMGlassGetValue(playbackRequest, @[@"playerResponseCacheToken"]),
                YTMGlassGetValue(playbackRequest, @[@"streamingWatchHandlers"])
            );
        }
    }
    YTMGlassDownloadLog(@"reload", @"native request video=%@ token=%lu route=%@",
        videoID ?: @"unknown", (unsigned long)token.length,
        routedRequest != nil ? @"playback" : @"player");
    dispatch_async(dispatch_get_main_queue(), ^{
        void (^response)(id, id) = ^(id playerResponse, __unused id cacheContext) {
            YTMGlassDownloadLog(@"reload", @"native response video=%@ class=%@",
                videoID ?: @"unknown", NSStringFromClass([playerResponse class]));
            completion(playerResponse, nil);
        };
        void (^failure)(NSError *) = ^(NSError *error) {
            YTMGlassDownloadLog(@"reload", @"native error video=%@ error=%@",
                videoID ?: @"unknown", error.localizedDescription ?: @"unknown");
            completion(nil, error);
        };
        if (routedRequest != nil && OriginalMakePlaybackRequest != NULL) {
            ((id (*)(id, SEL, id, id, id))OriginalMakePlaybackRequest)(
                service, NSSelectorFromString(@"makePlaybackRequest:responseBlock:errorBlock:"),
                routedRequest, response, failure
            );
        } else {
            ((void (*)(id, SEL, id, id, id))OriginalMakePlayerRequest)(
                service, NSSelectorFromString(@"makePlayerRequest:responseBlock:errorBlock:"),
                mutableRequest, response, failure
            );
        }
    });
}

static id YTMGlassMintWithVideoID(id receiver, SEL selector, id videoID) {
    if ([videoID isKindOfClass:NSString.class]) YTMGlassSABRSetCurrentVideoID(videoID);
    id result = nil;
    if (OriginalMintWithVideoID != NULL) {
        result = ((id (*)(id, SEL, id))OriginalMintWithVideoID)(receiver, selector, videoID);
    }
    YTMGlassSABRSetPoToken(result);
    if ([videoID isKindOfClass:NSString.class]) {
        static NSMutableArray<NSString *> *logged;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ logged = [NSMutableArray array]; });
        BOOL fresh = NO;
        @synchronized (logged) {
            if (![logged containsObject:videoID]) {
                [logged addObject:videoID];
                if (logged.count > 30) [logged removeObjectAtIndex:0];
                fresh = YES;
            }
        }
        if (fresh) {
            YTMGlassDownloadLog(@"token", @"video=%@ potoken=%lu", videoID,
                              (unsigned long)YTMGlassSABRPoTokenLength());
        }
    }
    return result;
}

static void YTMGlassSetPlayerResponse(id receiver,
                                    SEL selector,
                                    id playerResponse,
                                    id cpn) {
    if (OriginalSetPlayerResponse != NULL) {
        ((void (*)(id, SEL, id, id))OriginalSetPlayerResponse)(
            receiver, selector, playerResponse, cpn
        );
    }
    YTMGlassDownloadCoordinator.sharedCoordinator.playerResponse = playerResponse;
}

static void YTMGlassSetPoToken(id receiver, SEL selector, NSData *token) {
    if (OriginalSetPoToken != NULL) {
        ((void (*)(id, SEL, id))OriginalSetPoToken)(receiver, selector, token);
    }
    YTMGlassSABRSetPoToken(token);
}

void YTMGlassInstallDownloadHooks(void) {
    YTMGlassInstallInstanceHook(@"YTProofOfOriginTokenManager",
                              @"mintWithVideoID:",
                              (IMP)YTMGlassMintWithVideoID,
                              &OriginalMintWithVideoID);
    YTMGlassInstallInstanceHook(@"YTIServiceIntegrityDimensions",
                              @"setPoToken:",
                              (IMP)YTMGlassSetPoToken,
                              &OriginalSetPoToken);
    YTMGlassInstallPlayerServiceHook();
    YTMGlassInstallInstanceHook(YTMGlassOnesieFactoryClass(),
                              @"onesieRequestForPlayerRequest:dataLoader:context:cryptor:requestNumber:error:",
                              (IMP)YTMGlassOnesieRequest,
                              &OriginalOnesieRequest);
    YTMGlassInstallInstanceHook(@"YTMainAppVideoPlayerOverlayViewController",
                              @"setPlayerResponse:CPN:",
                              (IMP)YTMGlassSetPlayerResponse,
                              &OriginalSetPlayerResponse);


    YTMGlassRegisterOverlayConfigurator(@"downloads", ^(UIView *overlay, UIStackView *stack) {
        (void)overlay;
        UIButton *button = YTMGlassOverlayButton(
            stack,
            @"YTMGlass Download",
            @"arrow.down.circle.fill",
            YTMGlassDownloadCoordinator.sharedCoordinator,
            @selector(showDownloadMenuFromButton:)
        );
        [button setImage:YTMGlassDownloadGlyphImage()
                forState:UIControlStateNormal];
        const NSInteger placement = YTMGlassDownloadPlacement();
        button.hidden = placement != 1 && placement != 3;
    });
}
