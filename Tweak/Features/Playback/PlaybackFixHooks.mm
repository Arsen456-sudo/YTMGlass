/*
 * Playback error recovery adapted from YTPlaybackFix by Mark02.
 * https://github.com/Mark02-2012/YTPlaybackFix
 *
 * Copyright (c) 2026 Mark02
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */

#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"
#import "../../Runtime/Localization.h"
#import <UIKit/UIKit.h>

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const YTMGlassPlaybackFixKey = @"YTMGlass.Preference.Playback.Fix";
static const NSTimeInterval YTMGlassStallGrace = 0.8;
static const double YTMGlassProgressEpsilon = 0.15;

static NSString *const YTMGlassPlaybackErrorDomain =
    @"com.google.ios.youtube.ErrorDomain.playback";

static double gLatestTime = 0.0;
static BOOL gIsTimeToRetry = NO;
static bool gEmergencyCheckRunning = false;

static IMP OriginalCurrentVideoMediaTime;
static IMP OriginalSeekToTime;
static IMP OriginalHandleError;

NSInteger YTMGlassPlaybackFixMode(void) {
    if (!YTMGlassMasterEnabled()) return 0;
    id stored = YTMGlassPreferenceObject(@"YTMGlass.Preference.Playback.FixMode");
    if ([stored respondsToSelector:@selector(integerValue)]) {
        const NSInteger mode = [stored integerValue];
        return mode >= 0 && mode <= 3 ? mode : 0;
    }
    if (YTMGlassFeatureEnabled(@"YTMGlass.Preference.Playback.HLSMode")) return 2;
    return YTMGlassFeatureEnabled(YTMGlassPlaybackFixKey) ? 1 : 0;
}

static BOOL YTMGlassPlaybackFixEnabled(void) {
    return YTMGlassPlaybackFixMode() == 1;
}

static id YTMGlassParentResponder(id overlay) {
    SEL responderGetter = NSSelectorFromString(@"parentResponder");
    if (![overlay respondsToSelector:responderGetter]) {
        YTMGlassDownloadLog(@"fix", @"parentResponder unavailable");
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(overlay, responderGetter);
}

static void YTMGlassSendRetryEvent(id overlay, NSString *stage) {
    id responder = YTMGlassParentResponder(overlay);
    if (responder == nil) {
        YTMGlassDownloadLog(@"fix", @"%@ no responder", stage);
        return;
    }
    Class eventClass = NSClassFromString(@"YTPlayerTapToRetryResponderEvent");
    SEL factory = NSSelectorFromString(@"eventWithFirstResponder:");
    if (eventClass == Nil || ![eventClass respondsToSelector:factory]) {
        YTMGlassDownloadLog(@"fix", @"%@ event class missing", stage);
        return;
    }
    id event = ((id (*)(Class, SEL, id))objc_msgSend)(eventClass, factory,
                                                      responder);
    SEL send = NSSelectorFromString(@"send");
    if (event == nil || ![event respondsToSelector:send]) {
        YTMGlassDownloadLog(@"fix", @"%@ event not created", stage);
        return;
    }
    ((void (*)(id, SEL))objc_msgSend)(event, send);
    YTMGlassDownloadLog(@"fix", @"%@ retry event sent to %@", stage,
                      NSStringFromClass([responder class]));
}

static BOOL YTMGlassReloadPlayer(id pvc, NSString *stage) {
    SEL activeGetter = NSSelectorFromString(@"activeVideo");
    if (pvc == nil || ![pvc respondsToSelector:activeGetter]) return NO;
    id video = ((id (*)(id, SEL))objc_msgSend)(pvc, activeGetter);
    SEL reloadSel = NSSelectorFromString(@"player:reloadWithContext:");
    SEL mediaGetter = NSSelectorFromString(@"mediaPlayer");
    Class contextClass = NSClassFromString(@"MLPlayerReloadContext");
    SEL contextInit = NSSelectorFromString(
        @"initWithStartPlayback:refreshStreamingData:");
    if (video == nil || contextClass == Nil ||
        ![video respondsToSelector:reloadSel] ||
        ![video respondsToSelector:mediaGetter]) {
        YTMGlassDownloadLog(@"fix", @"%@ player reload unavailable on %@", stage,
                          video == nil ? @"nil" : NSStringFromClass([video class]));
        YTMGlassDebugLog(@"fix", @"%@ reload pvc=%@ video=%@ reload=%d media=%d context=%d", stage,
                       NSStringFromClass([pvc class]), video ? NSStringFromClass([video class]) : @"nil",
                       [video respondsToSelector:reloadSel], [video respondsToSelector:mediaGetter],
                       contextClass != Nil);
        return NO;
    }
    id allocated = [contextClass alloc];
    if (![allocated respondsToSelector:contextInit]) return NO;
    id context = ((id (*)(id, SEL, BOOL, BOOL))objc_msgSend)(
        allocated, contextInit, YES, YES);
    if (context == nil) return NO;
    id media = ((id (*)(id, SEL))objc_msgSend)(video, mediaGetter);
    ((void (*)(id, SEL, id, id))objc_msgSend)(video, reloadSel, media, context);
    YTMGlassDownloadLog(@"fix", @"%@ player reload on %@", stage,
                      NSStringFromClass([video class]));
    return YES;
}

static void YTMGlassSeek(id player, double position, NSString *stage) {
    SEL seek = NSSelectorFromString(@"seekToTime:");
    if (![player respondsToSelector:seek]) {
        YTMGlassDownloadLog(@"fix", @"%@ seek unavailable", stage);
        return;
    }
    ((void (*)(id, SEL, double))objc_msgSend)(player, seek, position);
    YTMGlassDownloadLog(@"fix", @"%@ seek %.2f", stage, position);
}


static void YTMGlassScheduleCaptionRestore(id player) {
    __weak id weakPlayer = player;
    const double delays[] = { 0.6, 1.5, 3.0 };
    for (size_t index = 0; index < sizeof(delays) / sizeof(delays[0]); index++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(delays[index] * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            YTMGlassCaptionsRestore(weakPlayer);
        });
    }
}

static double YTMGlassPosition(id player) {
    SEL time = NSSelectorFromString(@"currentVideoMediaTime");
    if (![player respondsToSelector:time]) return -1.0;
    return ((double (*)(id, SEL))objc_msgSend)(player, time);
}

static double YTMGlassCurrentVideoMediaTime(id receiver, SEL selector) {
    const double value = OriginalCurrentVideoMediaTime == NULL
        ? 0.0
        : ((double (*)(id, SEL))OriginalCurrentVideoMediaTime)(receiver, selector);
    gLatestTime = value;
    return value;
}

static void YTMGlassSeekToTime(id receiver, SEL selector, double time) {
    gLatestTime = time;
    if (OriginalSeekToTime != NULL) {
        ((void (*)(id, SEL, double))OriginalSeekToTime)(receiver, selector, time);
    }
}


// The player's "Something went wrong" screen: add the real reason, a hint for
// what to try in YTMGlass, and a button that copies the log for an issue.
static NSString *YTMGlassErrorReason;
static NSString *YTMGlassErrorChain;
static BOOL YTMGlassErrorNetwork;
static CFAbsoluteTime YTMGlassErrorTime;
static IMP OriginalErrorShowMessage;
static IMP OriginalErrorLayout;
static IMP OriginalErrorShowReason;
static IMP OriginalErrorUpdateState;
static const void *YTMGlassErrorInfoKey = &YTMGlassErrorInfoKey;

static void YTMGlassRememberPlaybackError(id error) {
    if (![error isKindOfClass:NSError.class]) return;
    NSMutableArray<NSString *> *chain = [NSMutableArray array];
    NSString *reason = nil;
    BOOL network = NO;
    NSError *current = error;
    for (int depth = 0; current != nil && depth < 6; depth++) {
        [chain addObject:[NSString stringWithFormat:@"%@ %ld", current.domain, (long)current.code]];
        if ([current.domain isEqualToString:NSURLErrorDomain]) network = YES;
        NSString *text = current.userInfo[NSLocalizedDescriptionKey];
        if ([text isKindOfClass:NSString.class] && text.length != 0) reason = text;
        current = current.userInfo[NSUnderlyingErrorKey];
    }
    YTMGlassErrorReason = reason;
    YTMGlassErrorChain = [chain componentsJoinedByString:@" > "];
    YTMGlassErrorNetwork = network;
    YTMGlassErrorTime = CFAbsoluteTimeGetCurrent();
    YTMGlassDownloadLog(@"fix", @"player error %@ reason=%@", YTMGlassErrorChain, reason ?: @"-");
}

static NSString *YTMGlassErrorHint(void) {
    if (YTMGlassErrorNetwork) return YTMGlassLocalized(@"Check your connection and try again.");
    NSString *fix = YTMGlassLocalized(@"Playback Fix");
    // TV Streams fixes most refusals; if that's already on, HLS is the next thing to try.
    NSString *option = YTMGlassPlaybackFixMode() == 3 ? YTMGlassLocalized(@"HLS Streams") : YTMGlassLocalized(@"TV Streams");
    return [NSString stringWithFormat:YTMGlassLocalized(@"Try %@ > %@ in YTMGlass settings."), fix, option];
}

@interface YTMGlassErrorInfo : NSObject
@property(nonatomic, strong) UILabel *detail;
@end

@implementation YTMGlassErrorInfo
@end

static UIView *YTMGlassErrorSubview(UIView *view, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (![view respondsToSelector:selector]) return nil;
    id value = ((id (*)(id, SEL))objc_msgSend)(view, selector);
    return [value isKindOfClass:UIView.class] ? value : nil;
}

static void YTMGlassErrorAttach(UIView *receiver) {
    YTMGlassErrorInfo *info = objc_getAssociatedObject(receiver, YTMGlassErrorInfoKey);
    // The reason is only shown when the player itself just failed; the hint
    // shows on every error screen, since errors YouTube offers no retry for
    // (and ones from the server response, with no player error) are often
    // fixed by HLS too.
    const BOOL fresh = YTMGlassErrorTime != 0 && CFAbsoluteTimeGetCurrent() - YTMGlassErrorTime < 10.0;
    if (info == nil) {
        info = [YTMGlassErrorInfo new];
        UILabel *detail = [UILabel new];
        detail.numberOfLines = 2;
        detail.lineBreakMode = NSLineBreakByTruncatingTail;
        detail.textAlignment = NSTextAlignmentCenter;
        detail.font = [UIFont systemFontOfSize:11.0];
        detail.textColor = [UIColor colorWithWhite:1.0 alpha:0.7];
        info.detail = detail;
        [receiver addSubview:detail];
        objc_setAssociatedObject(receiver, YTMGlassErrorInfoKey, info, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Skip the reason when YouTube's own labels already say it.
    BOOL shown = NO;
    if (fresh && YTMGlassErrorReason.length != 0) {
        NSMutableArray<UIView *> *queue = [receiver.subviews mutableCopy];
        while (queue.count != 0 && !shown) {
            UIView *view = queue.firstObject;
            [queue removeObjectAtIndex:0];
            if (view == info.detail) continue;
            [queue addObjectsFromArray:view.subviews];
            NSString *text = [view isKindOfClass:UILabel.class] ? [(UILabel *)view text]
                : [view isKindOfClass:UITextView.class] ? [(UITextView *)view text] : nil;
            if ([text containsString:YTMGlassErrorReason]) shown = YES;
        }
    }
    info.detail.text = fresh && YTMGlassErrorReason.length != 0 && !shown
        ? [NSString stringWithFormat:@"%@\n%@", YTMGlassErrorReason, YTMGlassErrorHint()] : YTMGlassErrorHint();
    info.detail.hidden = NO;
    [receiver setNeedsLayout];
}

static void YTMGlassErrorShowMessage(UIView *receiver, SEL selector, id message,
                                   BOOL allowRetry, BOOL showRetry, BOOL background) {
    ((void (*)(id, SEL, id, BOOL, BOOL, BOOL))OriginalErrorShowMessage)(
        receiver, selector, message, allowRetry, showRetry, background);
    YTMGlassErrorAttach(receiver);
}

// Errors from the server's response ("Sign in to confirm you're not a bot"...) come through here.
static void YTMGlassErrorShowReason(UIView *receiver, SEL selector, id reason, id subreason, id learnMore,
                                  id proceed, id dismiss, BOOL disableOnClick,
                                  BOOL allowRetry, BOOL showRetry, BOOL background) {
    ((void (*)(id, SEL, id, id, id, id, id, BOOL, BOOL, BOOL, BOOL))OriginalErrorShowReason)(
        receiver, selector, reason, subreason, learnMore, proceed, dismiss, disableOnClick,
        allowRetry, showRetry, background);
    YTMGlassErrorAttach(receiver);
}

// Both error screens update through here too; catches any other way in.
static void YTMGlassErrorUpdateState(UIView *receiver, SEL selector, BOOL allowRetry, BOOL showRetry, BOOL background) {
    ((void (*)(id, SEL, BOOL, BOOL, BOOL))OriginalErrorUpdateState)(receiver, selector, allowRetry, showRetry, background);
    YTMGlassErrorAttach(receiver);
}

// The lowest visible text on the error screen, for screens without YouTube's usual labels.
static UIView *YTMGlassErrorLowestText(UIView *receiver, UIView *skip) {
    UIView *lowest = nil;
    NSMutableArray<UIView *> *queue = [receiver.subviews mutableCopy];
    while (queue.count != 0) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (view == skip || view.hidden || view.alpha < 0.01) continue;
        [queue addObjectsFromArray:view.subviews];
        BOOL text = [view isKindOfClass:UILabel.class] ? [(UILabel *)view text].length != 0
            : [view isKindOfClass:UITextView.class];
        if (!text) continue;
        CGRect frame = [view convertRect:view.bounds toView:receiver];
        if (lowest == nil || CGRectGetMaxY(frame) > CGRectGetMaxY([lowest convertRect:lowest.bounds toView:receiver])) lowest = view;
    }
    return lowest;
}

static void YTMGlassErrorLayout(UIView *receiver, SEL selector) {
    ((void (*)(id, SEL))OriginalErrorLayout)(receiver, selector);
    YTMGlassErrorInfo *info = objc_getAssociatedObject(receiver, YTMGlassErrorInfoKey);
    if (info == nil || info.detail.hidden) return;
    UIView *retry = YTMGlassErrorSubview(receiver, @"errorTapToRetryLabel");
    UIView *message = YTMGlassErrorSubview(receiver, @"errorPlainTextLabel");
    // Under the lowest text on the screen: retry, the message, or the reason's "Learn more" link.
    UIView *anchor = YTMGlassErrorLowestText(receiver, info.detail);
    if (anchor == nil) anchor = retry != nil && !retry.hidden ? retry : message;
    if (anchor == nil) return;
    const CGFloat width = MIN(CGRectGetWidth(receiver.bounds) - 40.0, 480.0);
    const CGFloat y = CGRectGetMaxY([anchor convertRect:anchor.bounds toView:receiver]) + 4.0;
    const CGFloat room = CGRectGetHeight(receiver.bounds) - 6.0 - y;
    // When there isn't room under YouTube's text, nudge everything up.
    CGSize size = [info.detail sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
    const CGFloat shift = MAX(0.0, size.height - room);
    for (UIView *view in receiver.subviews) {
        if (view == info.detail || CGRectGetHeight(view.frame) >= CGRectGetHeight(receiver.bounds) - 1.0) continue;
        view.frame = CGRectOffset(view.frame, 0.0, -shift);
    }
    info.detail.frame = CGRectMake((CGRectGetWidth(receiver.bounds) - width) / 2.0, y - shift, width, size.height);
    [receiver bringSubviewToFront:info.detail];
}

static void YTMGlassCallOriginalHandleError(id receiver, SEL selector, id error) {
    if (OriginalHandleError != NULL) {
        ((void (*)(id, SEL, id))OriginalHandleError)(receiver, selector, error);
    }
}

static id YTMGlassFixValue(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (object == nil || ![object respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

// currentVideoID can be nil while the player is in an error state
static NSString *YTMGlassPlayerVideoID(id pvc) {
    NSArray<NSArray<NSString *> *> *paths = @[
        @[@"currentVideoID"], @[@"contentVideoID"], @[@"activeVideo", @"videoID"],
        @[@"contentPlayerResponse", @"playerData", @"videoDetails", @"videoId"],
        @[@"playerResponse", @"playerData", @"videoDetails", @"videoId"]
    ];
    for (NSArray<NSString *> *path in paths) {
        id value = pvc;
        for (NSString *name in path) value = YTMGlassFixValue(value, name);
        if ([value isKindOfClass:NSString.class] && [value length] != 0) {
            YTMGlassDebugLog(@"hls", @"video id from %@", [path componentsJoinedByString:@"."]);
            return value;
        }
    }
    return nil;
}

static void YTMGlassHandleError(id receiver, SEL selector, id error) {
    YTMGlassRememberPlaybackError(error);
    if (YTMGlassPlaybackFixMode() == 2) {
        NSError *hlsError = [error isKindOfClass:NSError.class] ? error : nil;
        YTMGlassDownloadLog(@"hls", @"player error domain=%@ code=%ld", hlsError.domain ?: @"-",
                          (long)hlsError.code);
        SEL parentGetter = NSSelectorFromString(@"parentViewController");
        id pvc = [receiver respondsToSelector:parentGetter]
            ? ((id (*)(id, SEL))objc_msgSend)(receiver, parentGetter) : nil;
        NSString *videoID = YTMGlassPlayerVideoID(pvc);
        const double savedTime = YTMGlassPosition(pvc);
        __weak id weakReceiver = receiver;
        __weak id weakPlayer = pvc;
        const BOOL started = YTMGlassHLSBeginFallback(videoID, ^(BOOL available) {
                id strongReceiver = weakReceiver;
                id strongPlayer = weakPlayer;
                BOOL switched = NO;
                if (available && strongPlayer != nil) YTMGlassCaptionsSnapshot(strongPlayer);
                if (available && strongPlayer != nil && YTMGlassReloadPlayer(strongPlayer, @"hls fallback")) {
                    YTMGlassDownloadLog(@"hls", @"fallback to vision at %.2f", savedTime);
                    switched = YES;
                } else if (available && strongReceiver != nil) {
                    YTMGlassSendRetryEvent(strongReceiver, @"hls fallback");
                    YTMGlassDownloadLog(@"hls", @"fallback to vision at %.2f retry", savedTime);
                    switched = YES;
                }
                if (switched) {
                    // pick up where the failed stream stopped
                    if (strongPlayer != nil && savedTime > 1.0) {
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)),
                                       dispatch_get_main_queue(), ^{
                            YTMGlassSeek(weakPlayer, savedTime, @"hls fallback");
                            YTMGlassScheduleCaptionRestore(weakPlayer);
                        });
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                                       dispatch_get_main_queue(), ^{
                            const double now = YTMGlassPosition(weakPlayer);
                            YTMGlassDownloadLog(@"hls", @"fallback verify saved=%.2f now=%.2f", savedTime, now);
                            if (now >= 0 && now < savedTime - 2.0) YTMGlassSeek(weakPlayer, savedTime, @"hls verify");
                        });
                    }
                    return;
                }
                YTMGlassDownloadLog(@"hls", @"fallback unavailable video=%@", videoID);
                if (strongReceiver != nil) YTMGlassCallOriginalHandleError(strongReceiver, selector, error);
            });
        if (started) return;
        YTMGlassCallOriginalHandleError(receiver, selector, error);
        return;
    }
    if (!YTMGlassPlaybackFixEnabled()) {
        YTMGlassCallOriginalHandleError(receiver, selector, error);
        return;
    }

    if (gIsTimeToRetry) {
        YTMGlassDownloadLog(@"fix", @"retry already in flight, passing through");
        YTMGlassCallOriginalHandleError(receiver, selector, error);
        return;
    }

    NSError *failure = [error isKindOfClass:NSError.class] ? (NSError *)error : nil;
    if (failure != nil) {
        YTMGlassDownloadLog(@"fix", @"handleError domain=%@ code=%ld",
                          failure.domain, (long)failure.code);
    } else {
        YTMGlassDownloadLog(@"fix", @"handleError non-NSError %@",
                          NSStringFromClass([error class]));
    }

    if (failure != nil &&
        [failure.domain isEqualToString:YTMGlassPlaybackErrorDomain] &&
        (failure.code == 14 || failure.code == 0)) {
        gIsTimeToRetry = YES;

        SEL parentGetter = NSSelectorFromString(@"parentViewController");
        id pvc = [receiver respondsToSelector:parentGetter]
            ? ((id (*)(id, SEL))objc_msgSend)(receiver, parentGetter)
            : nil;
        const double savedTime = gLatestTime;
        YTMGlassDownloadLog(@"fix", @"intercepted code=%ld at %.2f parent=%@",
                          (long)failure.code, savedTime,
                          pvc == nil ? @"nil" : NSStringFromClass([pvc class]));

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(YTMGlassStallGrace * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            const double moved = YTMGlassPosition(pvc);
            if (moved > savedTime + YTMGlassProgressEpsilon) {
                gIsTimeToRetry = NO;
                YTMGlassDownloadLog(@"fix", @"still playing %.2f -> %.2f, no retry",
                                  savedTime, moved);
                return;
            }
            YTMGlassDownloadLog(@"fix", @"stalled at %.2f, retrying", savedTime);
            YTMGlassCaptionsSnapshot(pvc);
            if (!YTMGlassReloadPlayer(pvc, @"primary")) {
                YTMGlassSendRetryEvent(receiver, @"primary");
            }

            if (pvc) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                             (int64_t)(0.20 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    YTMGlassSeek(pvc, savedTime, @"primary");

                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                                 (int64_t)(0.10 * NSEC_PER_SEC)),
                                   dispatch_get_main_queue(), ^{
                        YTMGlassScheduleCaptionRestore(pvc);

                        if (!gEmergencyCheckRunning) {
                            gEmergencyCheckRunning = true;

                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                                         (int64_t)(3.00 * NSEC_PER_SEC)),
                                           dispatch_get_main_queue(), ^{
                                const double currentTime = YTMGlassPosition(pvc);
                                YTMGlassDownloadLog(@"fix",
                                    @"verify saved=%.2f now=%.2f", savedTime,
                                    currentTime);

                                if (currentTime <= savedTime + 0.05) {
                                    YTMGlassDownloadLog(@"fix", @"still stalled");
                                    if (!YTMGlassReloadPlayer(pvc, @"emergency")) {
                                        YTMGlassSendRetryEvent(receiver, @"emergency");
                                    }
                                    YTMGlassSeek(pvc, savedTime, @"emergency");

                                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                                                 (int64_t)(0.20 * NSEC_PER_SEC)),
                                                   dispatch_get_main_queue(), ^{
                                        YTMGlassScheduleCaptionRestore(pvc);
                                        gIsTimeToRetry = NO;
                                        YTMGlassDownloadLog(@"fix", @"emergency done");
                                    });
                                } else {
                                    gIsTimeToRetry = NO;
                                    YTMGlassDownloadLog(@"fix", @"recovered");
                                }

                                gEmergencyCheckRunning = false;
                            });
                        } else {
                            YTMGlassDownloadLog(@"fix", @"emergency check busy");
                        }
                    });
                });
            } else {
                gIsTimeToRetry = NO;
                YTMGlassDownloadLog(@"fix", @"no parent view controller");
            }
        });

        return;
    }

    YTMGlassCallOriginalHandleError(receiver, selector, error);
}

void YTMGlassInstallPlaybackFixHooks(void) {
    const BOOL time = YTMGlassInstallInstanceHook(
        @"YTPlayerViewController", @"currentVideoMediaTime",
        (IMP)YTMGlassCurrentVideoMediaTime, &OriginalCurrentVideoMediaTime);
    const BOOL seek = YTMGlassInstallInstanceHook(
        @"YTPlayerViewController", @"seekToTime:",
        (IMP)YTMGlassSeekToTime, &OriginalSeekToTime);
    const BOOL handle = YTMGlassInstallInstanceHook(
        @"YTMainAppVideoPlayerOverlayViewController", @"handleError:",
        (IMP)YTMGlassHandleError, &OriginalHandleError);
    YTMGlassInstallInstanceHook(@"YTErrorPlayerOverlayView",
        @"showErrorWithMessage:allowTapToRetry:showTapToRetryMessage:showErrorBackground:",
        (IMP)YTMGlassErrorShowMessage, &OriginalErrorShowMessage);
    YTMGlassInstallInstanceHook(@"YTErrorPlayerOverlayView", @"layoutSubviews",
        (IMP)YTMGlassErrorLayout, &OriginalErrorLayout);
    const BOOL reason = YTMGlassInstallInstanceHook(@"YTErrorPlayerOverlayView",
        @"showErrorWithReason:subreason:learnMore:proceedButton:dismissButton:disableOnClick:"
         "allowTapToRetry:showTapToRetryMessage:showErrorBackground:",
        (IMP)YTMGlassErrorShowReason, &OriginalErrorShowReason);
    const BOOL update = YTMGlassInstallInstanceHook(@"YTErrorPlayerOverlayView",
        @"updateStateForNewErrorWithAllowTapToRetry:showTapToRetryMessage:showErrorBackground:",
        (IMP)YTMGlassErrorUpdateState, &OriginalErrorUpdateState);
    if (!reason || !update) {
        YTMGlassDownloadLog(@"fix", @"error screen hooks missing reason=%d update=%d", reason, update);
    }
    YTMGlassDownloadLog(@"fix", @"hooks time=%d seek=%d handle=%d enabled=%d",
                      time, seek, handle, YTMGlassPlaybackFixEnabled());
}
