#import "SponsorClient.h"
#import "SponsorPreferences.h"
#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../UI/Notice.h"
#import "../../Runtime/Localization.h"
#import "../Downloads/DownloadLog.h"
#import "../../UI/Assets.h"
#import "../Interface/AiSList.h"

#import <QuartzCore/QuartzCore.h>
#import <AudioToolbox/AudioToolbox.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>

static IMP OriginalDidActivateVideo;
static IMP OriginalSingleVideoTimeChanged;
static IMP OriginalMutatedVideoTimeChanged;
static IMP OriginalPlayerBarLayout;
static IMP OriginalMiniplayerBarLayout;

static const void *YTMGlassSponsorSegmentsAssociation = &YTMGlassSponsorSegmentsAssociation;
static const void *YTMGlassSponsorVideoAssociation = &YTMGlassSponsorVideoAssociation;
static const void *YTMGlassSponsorSkippedAssociation = &YTMGlassSponsorSkippedAssociation;
static const void *YTMGlassSponsorMarkerAssociation = &YTMGlassSponsorMarkerAssociation;
static const void *YTMGlassSponsorRenderedSegmentsAssociation = &YTMGlassSponsorRenderedSegmentsAssociation;
static const void *YTMGlassSponsorMarkerBoundsAssociation = &YTMGlassSponsorMarkerBoundsAssociation;
static const void *YTMGlassSponsorMarkerDurationAssociation = &YTMGlassSponsorMarkerDurationAssociation;
static __weak id YTMGlassCurrentSponsorController;
static const void *YTMGlassSponsorWhitelistedAssociation = &YTMGlassSponsorWhitelistedAssociation;
static const void *YTMGlassSponsorHandleAssociation = &YTMGlassSponsorHandleAssociation;
static NSString * const YTMGlassSponsorWhitelistKey = @"YTMGlass.Preference.SponsorBlock.Whitelist";
static NSHashTable<UIView *> *YTMGlassSponsorBars;
static BOOL YTMGlassSponsorTimeUpdatesEnabled;
static BOOL YTMGlassPlaybackTimeNotificationsNeeded;
static id YTMGlassPlaybackPreferenceObserver;

static void YTMGlassRefreshPlaybackTimePreferenceState(void) {
    YTMGlassSponsorTimeUpdatesEnabled =
        YTMGlassFeatureEnabled(YTMGlassSponsorBlockKey);
    YTMGlassPlaybackTimeNotificationsNeeded =
        YTMGlassFeatureEnabled(@"shortsProgress") ||
        YTMGlassFeatureEnabled(@"autoSkipShorts") ||
        YTMGlassFeatureEnabled(YTMGlassSpeedKey) ||
        YTMGlassFeatureEnabled(YTMGlassSleepTimerKey) ||
        YTMGlassFeatureEnabled(YTMGlassLoopKey) ||
        YTMGlassFeatureEnabled(@"YTMGlass.Preference.Playback.LocalQueue") ||
        YTMGlassFeatureEnabled(@"YTMGlass.Preference.Player.ExitFullscreenAtEnd");
}

static void YTMGlassPublishPlaybackTime(id receiver, double time) {
    if (!YTMGlassPlaybackTimeNotificationsNeeded) return;
    [NSNotificationCenter.defaultCenter
        postNotificationName:@"YTMGlassPlaybackTimeDidChange"
        object:receiver
        userInfo:@{@"time": @(time)}];
}

static id YTMGlassObjectMessage(id receiver, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (receiver == nil || ![receiver respondsToSelector:selector]) {
        return nil;
    }
    return ((id (*)(id, SEL))objc_msgSend)(receiver, selector);
}

static double YTMGlassDoubleMessage(id receiver, NSArray<NSString *> *selectorNames) {
    for (NSString *selectorName in selectorNames) {
        SEL selector = NSSelectorFromString(selectorName);
        if ([receiver respondsToSelector:selector]) {
            return ((double (*)(id, SEL))objc_msgSend)(receiver, selector);
        }
    }
    return 0.0;
}

static NSString *YTMGlassVideoIDFromObject(id object) {
    if ([object isKindOfClass:NSString.class]) {
        return object;
    }
    for (NSString *selector in @[@"videoID", @"videoId", @"currentVideoID", @"identifier"]) {
        id value = YTMGlassObjectMessage(object, selector);
        if ([value isKindOfClass:NSString.class] && [value length] != 0) {
            return value;
        }
    }
    id details = YTMGlassObjectMessage(object, @"videoDetails");
    if (details != nil && details != object) {
        return YTMGlassVideoIDFromObject(details);
    }
    return nil;
}

static BOOL YTMGlassSponsorFeedbackEnabled(void) {
    return YTMGlassFeatureEnabled(@"YTMGlass.Preference.SponsorBlock.AudioFeedback");
}

static NSString *YTMGlassSponsorCategoryTitle(NSString *category) {
    for (NSDictionary *definition in YTMGlassSponsorCategoryDefinitions()) {
        if ([definition[@"id"] isEqualToString:category]) return definition[@"title"];
    }
    return YTMGlassLocalized(@"Sponsor");
}

static UIViewController *YTMGlassTopController(void) {
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] ||
            scene.activationState != UISceneActivationStateForegroundActive) {
            continue;
        }
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow) {
                window = candidate;
                break;
            }
        }
    }
    UIViewController *controller = window.rootViewController;
    while (controller.presentedViewController != nil) {
        controller = controller.presentedViewController;
    }
    if ([controller isKindOfClass:UINavigationController.class]) {
        controller = ((UINavigationController *)controller).visibleViewController;
    } else if ([controller isKindOfClass:UITabBarController.class]) {
        controller = ((UITabBarController *)controller).selectedViewController;
    }
    return controller;
}

static void YTMGlassSeekToTime(id controller, double time) {
    YTMGlassDebugLog(@"sponsor", @"seek to %.1f responds=%d", time,
                   [controller respondsToSelector:NSSelectorFromString(@"seekToTime:")]);
    SEL selector = NSSelectorFromString(@"seekToTime:");
    if ([controller respondsToSelector:selector]) {
        ((void (*)(id, SEL, double))objc_msgSend)(controller, selector, time);
    }
}

static UIVisualEffectView *YTMGlassSponsorBannerGlass(UIView *banner) {
    for (UIView *subview in banner.subviews) {
        if ([subview isKindOfClass:UIVisualEffectView.class]) return (UIVisualEffectView *)subview;
    }
    return nil;
}

static const void *YTMGlassSponsorBannerExpired = &YTMGlassSponsorBannerExpired;

static void YTMGlassFadeOutSponsorBanner(UIView *banner) {
    if (banner == nil || banner.superview == nil) return;
    for (UIGestureRecognizer *gesture in banner.gestureRecognizers) {
        if (gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged) {
            objc_setAssociatedObject(banner, YTMGlassSponsorBannerExpired, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
    }
    UIVisualEffectView *glass = YTMGlassSponsorBannerGlass(banner);
    [UIView animateWithDuration:0.25 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseIn
                     animations:^{
        banner.alpha = 0.0;
        banner.transform = CGAffineTransformScale(banner.transform, 0.96, 0.96);
        glass.effect = nil;
    } completion:^(__unused BOOL finished) {
        [banner removeFromSuperview];
    }];
}

static void YTMGlassFadeInSponsorBanner(UIView *banner) {
    UIVisualEffectView *glass = YTMGlassSponsorBannerGlass(banner);
    UIVisualEffect *effect = glass.effect;
    [banner.superview layoutIfNeeded];
    banner.alpha = 0.0;
    banner.transform = CGAffineTransformMakeScale(0.96, 0.96);
    glass.effect = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.3 delay:0.0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            banner.alpha = 1.0;
            banner.transform = CGAffineTransformIdentity;
            glass.effect = effect;
        } completion:nil];
    });
}

@interface YTMGlassSponsorBannerSwipe : NSObject
+ (instancetype)shared;
- (void)panned:(UIPanGestureRecognizer *)pan;
@end

@implementation YTMGlassSponsorBannerSwipe
+ (instancetype)shared {
    static YTMGlassSponsorBannerSwipe *shared;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ shared = [YTMGlassSponsorBannerSwipe new]; });
    return shared;
}
- (void)panned:(UIPanGestureRecognizer *)pan {
    UIView *banner = pan.view;
    CGPoint move = [pan translationInView:banner.superview];
    CGFloat dx = move.x;
    CGFloat dy = MAX(move.y, 0.0);
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        CGFloat distance = MAX(fabs(dx), dy);
        banner.transform = CGAffineTransformMakeTranslation(dx, dy);
        banner.alpha = MAX(0.2, 1.0 - distance / 160.0);
        return;
    }
    if (pan.state != UIGestureRecognizerStateEnded && pan.state != UIGestureRecognizerStateCancelled) return;
    CGPoint velocity = [pan velocityInView:banner.superview];
    BOOL sideways = fabs(dx) > 70.0 || fabs(velocity.x) > 600.0;
    BOOL down = dy > 30.0 || velocity.y > 400.0;
    if (pan.state == UIGestureRecognizerStateEnded && (sideways || down)) {
        CGAffineTransform away = sideways
            ? CGAffineTransformMakeTranslation((dx < 0 ? -1.0 : 1.0) * banner.superview.bounds.size.width, dy)
            : CGAffineTransformMakeTranslation(dx, dy + 120.0);
        banner.userInteractionEnabled = NO;
        [UIView animateWithDuration:0.22 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            banner.transform = away;
            banner.alpha = 0.0;
        } completion:^(__unused BOOL finished) {
            [banner removeFromSuperview];
        }];
        return;
    }
    if ([objc_getAssociatedObject(banner, YTMGlassSponsorBannerExpired) boolValue]) {
        YTMGlassFadeOutSponsorBanner(banner);
        return;
    }
    [UIView animateWithDuration:0.35 delay:0.0 usingSpringWithDamping:0.75 initialSpringVelocity:0.0
                        options:UIViewAnimationOptionAllowUserInteraction animations:^{
        banner.transform = CGAffineTransformIdentity;
        banner.alpha = 1.0;
    } completion:nil];
}
@end

static void YTMGlassAddSponsorBannerSwipe(UIView *banner) {
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:YTMGlassSponsorBannerSwipe.shared action:@selector(panned:)];
    pan.cancelsTouchesInView = YES;
    [banner addGestureRecognizer:pan];
}

@interface YTMGlassSponsorUndoTarget : NSObject
+ (instancetype)sharedTarget;
@property(nonatomic, weak) id controller;
@property(nonatomic, assign) double startTime;
@property(nonatomic, weak) UIView *banner;
- (void)unskip;
@end

@implementation YTMGlassSponsorUndoTarget
+ (instancetype)sharedTarget {
    static YTMGlassSponsorUndoTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ target = [YTMGlassSponsorUndoTarget new]; });
    return target;
}
- (void)unskip {
    id controller = self.controller;
    if (controller != nil) {
        YTMGlassSeekToTime(controller, self.startTime);
    }
    YTMGlassFadeOutSponsorBanner(self.banner);
}
@end

static void YTMGlassShowSponsorSkippedHUD(id controller, double start, NSString *category) {
    NSInteger notificationMode = YTMGlassSponsorNotificationMode();
    if (notificationMode == 2) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *presenter = YTMGlassTopController();
        if (presenter.view.window == nil) {
            return;
        }
        YTMGlassSponsorUndoTarget *target = YTMGlassSponsorUndoTarget.sharedTarget;
        YTMGlassFadeOutSponsorBanner(target.banner);
        UIView *banner = [UIView new];
        banner.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.94];
        banner.layer.cornerRadius = 12.0;
        banner.translatesAutoresizingMaskIntoConstraints = NO;
        UILabel *label = [UILabel new];
        label.text = [NSString stringWithFormat:@"%@ %@",
                      YTMGlassSponsorCategoryTitle(category),
                      YTMGlassLocalized(@"segment skipped")];
        label.textColor = UIColor.whiteColor;
        label.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        UIButton *undo = [UIButton buttonWithType:UIButtonTypeSystem];
        [undo setTitle:YTMGlassLocalized(@"Unskip") forState:UIControlStateNormal];
        [undo setTitleColor:YTMGlassAccentColor() forState:UIControlStateNormal];
        undo.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        [undo addTarget:target action:@selector(unskip)
            forControlEvents:UIControlEventTouchUpInside];
        NSArray *views = notificationMode == 0 ? @[label, undo] : @[label];
        UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:views];
        content.axis = UILayoutConstraintAxisHorizontal;
        content.alignment = UIStackViewAlignmentCenter;
        content.spacing = 18.0;
        content.translatesAutoresizingMaskIntoConstraints = NO;
        [banner addSubview:content];
        YTMGlassApplyGlassBackground(banner, YES);
        [presenter.view addSubview:banner];
        UILayoutGuide *safe = presenter.view.safeAreaLayoutGuide;
        [NSLayoutConstraint activateConstraints:@[
            [banner.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
            [banner.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-54.0],
            [banner.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-28.0],
            [content.topAnchor constraintEqualToAnchor:banner.topAnchor constant:11.0],
            [content.leadingAnchor constraintEqualToAnchor:banner.leadingAnchor constant:16.0],
            [content.trailingAnchor constraintEqualToAnchor:banner.trailingAnchor constant:-12.0],
            [content.bottomAnchor constraintEqualToAnchor:banner.bottomAnchor constant:-11.0]
        ]];
        target.controller = controller;
        target.startTime = start;
        target.banner = banner;
        YTMGlassAddSponsorBannerSwipe(banner);
        YTMGlassFadeInSponsorBanner(banner);
        NSTimeInterval duration = notificationMode == 0
            ? YTMGlassSponsorUnskipAlertDuration()
            : YTMGlassSponsorSkipAlertDuration();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(duration * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
                if (target.banner == banner) {
                    YTMGlassFadeOutSponsorBanner(banner);
                }
            });
    });
}

static void YTMGlassPerformSponsorSkip(id controller, double start, double end,
                                     NSString *category) {
    YTMGlassSeekToTime(controller, end);
    YTMGlassShowSponsorSkippedHUD(controller, start, category);
    if (YTMGlassSponsorFeedbackEnabled()) {
        AudioServicesPlaySystemSound(1057);
        UINotificationFeedbackGenerator *feedback =
            [UINotificationFeedbackGenerator new];
        [feedback notificationOccurred:UINotificationFeedbackTypeSuccess];
    }
}

@interface YTMGlassSponsorSkipTarget : NSObject
+ (instancetype)sharedTarget;
@property(nonatomic, weak) id controller;
@property(nonatomic, assign) double startTime;
@property(nonatomic, assign) double endTime;
@property(nonatomic, copy) NSString *category;
@property(nonatomic, weak) UIView *banner;
- (void)skip;
@end

@implementation YTMGlassSponsorSkipTarget
+ (instancetype)sharedTarget {
    static YTMGlassSponsorSkipTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ target = [YTMGlassSponsorSkipTarget new]; });
    return target;
}
- (void)skip {
    id controller = self.controller;
    [self.banner removeFromSuperview];
    if (controller != nil) {
        YTMGlassPerformSponsorSkip(controller, self.startTime, self.endTime, self.category);
    }
}
@end

static void YTMGlassAskToSkipSponsor(id controller, double start, double end,
                                   NSString *category) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *presenter = YTMGlassTopController();
        if (presenter.view.window == nil) {
            return;
        }
        YTMGlassSponsorSkipTarget *target = YTMGlassSponsorSkipTarget.sharedTarget;
        YTMGlassFadeOutSponsorBanner(target.banner);
        UIView *banner = [UIView new];
        banner.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.94];
        banner.layer.cornerRadius = 12.0;
        banner.translatesAutoresizingMaskIntoConstraints = NO;
        UILabel *label = [UILabel new];
        label.text = [NSString stringWithFormat:@"%@ segment detected",
                      YTMGlassSponsorCategoryTitle(category)];
        label.textColor = UIColor.whiteColor;
        label.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        UIButton *skip = [UIButton buttonWithType:UIButtonTypeSystem];
        [skip setTitle:YTMGlassLocalized(@"Skip") forState:UIControlStateNormal];
        [skip setTitleColor:YTMGlassAccentColor() forState:UIControlStateNormal];
        skip.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        [skip addTarget:target action:@selector(skip)
            forControlEvents:UIControlEventTouchUpInside];
        UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[
            label, skip
        ]];
        content.axis = UILayoutConstraintAxisHorizontal;
        content.alignment = UIStackViewAlignmentCenter;
        content.spacing = 18.0;
        content.translatesAutoresizingMaskIntoConstraints = NO;
        [banner addSubview:content];
        YTMGlassApplyGlassBackground(banner, YES);
        [presenter.view addSubview:banner];
        UILayoutGuide *safe = presenter.view.safeAreaLayoutGuide;
        [NSLayoutConstraint activateConstraints:@[
            [banner.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
            [banner.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-54.0],
            [banner.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-28.0],
            [content.topAnchor constraintEqualToAnchor:banner.topAnchor constant:11.0],
            [content.leadingAnchor constraintEqualToAnchor:banner.leadingAnchor constant:16.0],
            [content.trailingAnchor constraintEqualToAnchor:banner.trailingAnchor constant:-12.0],
            [content.bottomAnchor constraintEqualToAnchor:banner.bottomAnchor constant:-11.0]
        ]];
        target.controller = controller;
        target.startTime = start;
        target.endTime = end;
        target.category = category;
        target.banner = banner;
        YTMGlassAddSponsorBannerSwipe(banner);
        YTMGlassFadeInSponsorBanner(banner);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(YTMGlassSponsorSkipAlertDuration() * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
                if (target.banner == banner) {
                    YTMGlassFadeOutSponsorBanner(banner);
                }
            });
    });
}

static void YTMGlassEvaluateSponsorTime(id controller, double time) {
    if (!YTMGlassSponsorBlockEnabled()) {
        return;
    }
    if ([objc_getAssociatedObject(controller, YTMGlassSponsorWhitelistedAssociation) boolValue]) {
        return;
    }

    NSArray<NSDictionary<NSString *, id> *> *segments =
        objc_getAssociatedObject(controller, YTMGlassSponsorSegmentsAssociation);
    NSMutableSet<NSNumber *> *skipped =
        objc_getAssociatedObject(controller, YTMGlassSponsorSkippedAssociation);
    if (skipped == nil) {
        skipped = [NSMutableSet set];
        objc_setAssociatedObject(controller,
                                 YTMGlassSponsorSkippedAssociation,
                                 skipped,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    const double minimum = YTMGlassSponsorMinimumSegmentLength();
    [segments enumerateObjectsUsingBlock:
        ^(NSDictionary<NSString *, id> *segment, NSUInteger index, BOOL *stop) {
            double start = [segment[@"start"] doubleValue];
            double end = [segment[@"end"] doubleValue];
            NSString *category = [segment[@"category"] isKindOfClass:NSString.class]
                ? segment[@"category"] : @"sponsor";
            NSInteger behavior = YTMGlassSponsorCategoryBehavior(category);
            if (behavior == 2 || behavior == 3) return;
            // Segments shorter than the minimum just play.
            if (end - start < minimum) return;
            NSNumber *token = @(index);
            if (time < start - 1.0) {
                [skipped removeObject:token];
            }
            if (time >= start && time < end - 0.25 && ![skipped containsObject:token]) {
                [skipped addObject:token];
                if (behavior == 1) {
                    YTMGlassAskToSkipSponsor(controller, start, end, category);
                } else {
                    YTMGlassPerformSponsorSkip(controller, start, end, category);
                }
                *stop = YES;
            }
        }];
}

static __weak id YTMGlassLastPlayerController;

id YTMGlassSponsorActiveController(void) {
    return YTMGlassLastPlayerController;
}

NSString *YTMGlassSponsorActiveVideoID(void) {
    return objc_getAssociatedObject(YTMGlassLastPlayerController, YTMGlassSponsorVideoAssociation);
}

NSArray *YTMGlassSponsorActiveSegments(void) {
    id segments = objc_getAssociatedObject(YTMGlassLastPlayerController, YTMGlassSponsorSegmentsAssociation);
    return [segments isKindOfClass:NSArray.class] ? segments : @[];
}

double YTMGlassSponsorActiveTime(void) {
    return YTMGlassDoubleMessage(YTMGlassLastPlayerController, @[@"currentVideoMediaTime"]);
}

double YTMGlassSponsorActiveDuration(void) {
    return YTMGlassDoubleMessage(YTMGlassLastPlayerController, @[@"currentVideoTotalMediaTime",
                                                            @"currentVideoDuration", @"totalMediaTime"]);
}

void YTMGlassSponsorSeekActive(double time) {
    YTMGlassSeekToTime(YTMGlassLastPlayerController, time);
}

NSString *YTMGlassSponsorActiveHandle(void) {
    return objc_getAssociatedObject(YTMGlassLastPlayerController, YTMGlassSponsorHandleAssociation);
}

void YTMGlassSponsorSetActiveHandle(NSString *handle) {
    id controller = YTMGlassLastPlayerController;
    if (controller == nil || handle.length == 0) return;
    objc_setAssociatedObject(controller, YTMGlassSponsorHandleAssociation, handle, OBJC_ASSOCIATION_COPY_NONATOMIC);
    NSArray *whitelist = [NSUserDefaults.standardUserDefaults arrayForKey:YTMGlassSponsorWhitelistKey];
    objc_setAssociatedObject(controller, YTMGlassSponsorWhitelistedAssociation,
                             @([whitelist containsObject:handle.lowercaseString]), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void YTMGlassPauseYouTubePlayer(void) {
    id controller = YTMGlassLastPlayerController;
    SEL pause = NSSelectorFromString(@"pause");
    if ([controller respondsToSelector:pause]) {
        ((void (*)(id, SEL))objc_msgSend)(controller, pause);
    }
}

static void YTMGlassDidActivateVideo(id receiver,
                                   SEL selector,
                                   id playbackController,
                                   id video,
                                   id playbackData) {
    if (OriginalDidActivateVideo != NULL) {
        ((void (*)(id, SEL, id, id, id))OriginalDidActivateVideo)(
            receiver, selector, playbackController, video, playbackData
        );
    }

    YTMGlassLastPlayerController = receiver;

    if (!YTMGlassSponsorBlockEnabled()) {
        objc_setAssociatedObject(receiver,
                                 YTMGlassSponsorSegmentsAssociation,
                                 nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    NSString *videoID =
        YTMGlassVideoIDFromObject(receiver) ?:
        YTMGlassVideoIDFromObject(video) ?:
        YTMGlassVideoIDFromObject(playbackData);
    YTMGlassDebugLog(@"sponsor", @"activated video=%@ player=%@", videoID ?: @"-", NSStringFromClass([receiver class]));
    if (videoID.length == 0) {
        return;
    }

    objc_setAssociatedObject(receiver,
                             YTMGlassSponsorVideoAssociation,
                             videoID,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(receiver,
                             YTMGlassSponsorSegmentsAssociation,
                             @[],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(receiver,
                             YTMGlassSponsorSkippedAssociation,
                             [NSMutableSet set],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassCurrentSponsorController = receiver;
    objc_setAssociatedObject(receiver, YTMGlassSponsorWhitelistedAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(receiver, YTMGlassSponsorHandleAssociation, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    NSArray *whitelist = [NSUserDefaults.standardUserDefaults arrayForKey:YTMGlassSponsorWhitelistKey];
    if (whitelist.count != 0) {
        __weak id weakController = receiver;
        YTMGlassLookupChannelHandle(videoID, ^(NSString *handle, __unused NSString *channel, __unused NSString *title) {
            id strongController = weakController;
            NSString *current = objc_getAssociatedObject(strongController, YTMGlassSponsorVideoAssociation);
            if (strongController == nil || ![current isEqualToString:videoID] || handle.length == 0) return;
            objc_setAssociatedObject(strongController, YTMGlassSponsorHandleAssociation, handle,
                                     OBJC_ASSOCIATION_COPY_NONATOMIC);
            BOOL listed = [whitelist containsObject:handle.lowercaseString];
            objc_setAssociatedObject(strongController, YTMGlassSponsorWhitelistedAssociation, @(listed),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            YTMGlassDebugLog(@"sponsor", @"whitelist check %@ listed=%d", handle, listed);
        });
    }

    __weak id weakReceiver = receiver;
    [YTMGlassSponsorClient.sharedClient segmentsForVideoID:videoID
                                             completion:^(NSArray *segments) {
        id strongReceiver = weakReceiver;
        NSString *current =
            objc_getAssociatedObject(strongReceiver, YTMGlassSponsorVideoAssociation);
        if (strongReceiver == nil || ![current isEqualToString:videoID]) {
            return;
        }
        objc_setAssociatedObject(strongReceiver,
                                 YTMGlassSponsorSegmentsAssociation,
                                 segments,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        for (UIView *bar in YTMGlassSponsorBars.allObjects) {
            [bar setNeedsLayout];
            [bar layoutIfNeeded];
        }
    }];
}

static void YTMGlassSingleVideoTimeChanged(id receiver,
                                         SEL selector,
                                         id video,
                                         double time) {
    if (OriginalSingleVideoTimeChanged != NULL) {
        ((void (*)(id, SEL, id, double))OriginalSingleVideoTimeChanged)(
            receiver, selector, video, time
        );
    }
    double current = YTMGlassDoubleMessage(receiver, @[@"currentVideoMediaTime"]);
    double resolved = current > 0.0 ? current : time;
    if (YTMGlassSponsorTimeUpdatesEnabled) {
        YTMGlassEvaluateSponsorTime(receiver, resolved);
    }
    YTMGlassPublishPlaybackTime(receiver, resolved);
}

static void YTMGlassMutatedVideoTimeChanged(id receiver,
                                          SEL selector,
                                          id video,
                                          double time) {
    if (OriginalMutatedVideoTimeChanged != NULL) {
        ((void (*)(id, SEL, id, double))OriginalMutatedVideoTimeChanged)(
            receiver, selector, video, time
        );
    }
    double current = YTMGlassDoubleMessage(receiver, @[@"currentVideoMediaTime"]);
    double resolved = current > 0.0 ? current : time;
    if (YTMGlassSponsorTimeUpdatesEnabled) {
        YTMGlassEvaluateSponsorTime(receiver, resolved);
    }
    YTMGlassPublishPlaybackTime(receiver, resolved);
}

static BOOL YTMGlassTrackGeometry(UIView *target, CGFloat *thickness,
                                CGFloat *offset) {
    CGFloat width = CGRectGetWidth(target.bounds);
    if (width <= 0.0) return NO;
    CGFloat bestWidth = 0.0;
    CGFloat bestHeight = 0.0;
    CGFloat bestY = 0.0;
    BOOL found = NO;
    NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:target];
    NSUInteger visited = 0;
    while (pending.count != 0 && visited < 60) {
        UIView *node = pending.firstObject;
        [pending removeObjectAtIndex:0];
        visited++;
        if (node != target && !node.hidden && node.alpha > 0.05) {
            CGRect frame = [node convertRect:node.bounds toView:target];
            CGFloat nodeWidth = CGRectGetWidth(frame);
            CGFloat nodeHeight = CGRectGetHeight(frame);
            if (nodeWidth >= width * 0.55 && nodeHeight > 0.5 && nodeHeight <= 16.0) {
                BOOL better = !found;
                if (!better && nodeWidth > bestWidth + 2.0) better = YES;
                else if (!better && nodeWidth >= bestWidth - 2.0) {
                    if (CGRectGetMinY(frame) > bestY + 0.5) better = YES;
                    else if (fabs(CGRectGetMinY(frame) - bestY) <= 0.5 &&
                             nodeHeight > bestHeight) better = YES;
                }
                if (better) {
                    bestWidth = nodeWidth;
                    bestHeight = nodeHeight;
                    bestY = CGRectGetMinY(frame);
                    found = YES;
                }
            }
        }
        [pending addObjectsFromArray:node.subviews];
    }
    if (!found) return NO;
    *thickness = bestHeight;
    *offset = bestY;
    return YES;
}

static void YTMGlassRenderSponsorMarkers(UIView *receiver, UIView *target,
                                       BOOL fullHeight) {
    CAShapeLayer *container =
        objc_getAssociatedObject(receiver, YTMGlassSponsorMarkerAssociation);
    if (container == nil) {
        container = [CAShapeLayer layer];
        container.name = @"YTMGlassSponsorMarkers";
        objc_setAssociatedObject(receiver,
                                 YTMGlassSponsorMarkerAssociation,
                                 container,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL reattached = NO;
    if (container.superlayer != target.layer) {
        [container removeFromSuperlayer];
        [target.layer addSublayer:container];
        reattached = YES;
    }
    container.frame = target.bounds;
    container.zPosition = 10000.0;

    id controller = YTMGlassCurrentSponsorController;
    NSArray<NSDictionary<NSString *, id> *> *segments =
        objc_getAssociatedObject(controller, YTMGlassSponsorSegmentsAssociation);
    double duration = YTMGlassDoubleMessage(
        controller,
        @[@"currentVideoTotalMediaTime", @"currentVideoTotalTime",
          @"currentVideoDuration", @"totalMediaTime"]
    );
    BOOL enabled = YTMGlassSponsorBlockEnabled() && duration > 0.0 && segments.count != 0;
    container.hidden = !enabled;
    if (!enabled) return;

    CGFloat width = CGRectGetWidth(target.bounds);
    CGFloat height = CGRectGetHeight(target.bounds);
    NSArray *renderedSegments = objc_getAssociatedObject(
        receiver, YTMGlassSponsorRenderedSegmentsAssociation);
    BOOL rebuild = renderedSegments != segments || container.sublayers.count != segments.count;
    if (rebuild) {
        [container.sublayers makeObjectsPerformSelector:@selector(removeFromSuperlayer)];
        for (NSDictionary<NSString *, id> *segment in segments) {
            CALayer *marker = [CALayer layer];
            NSString *category = [segment[@"category"] isKindOfClass:NSString.class]
                ? segment[@"category"] : @"sponsor";
            marker.backgroundColor = YTMGlassSponsorCategoryColor(category).CGColor;
            marker.zPosition = 1.0;
            [container addSublayer:marker];
        }
        objc_setAssociatedObject(receiver,
                                 YTMGlassSponsorRenderedSegmentsAssociation,
                                 segments,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    CGFloat trackThickness = 2.0;
    CGFloat trackOffset = MAX(0.0, height - 2.0);
    if (!fullHeight) {
        CGFloat measured = 0.0;
        CGFloat measuredOffset = 0.0;
        if (YTMGlassTrackGeometry(target, &measured, &measuredOffset)) {
            trackThickness = measured;
            trackOffset = measuredOffset;
        }
    }
    CGRect previousBounds = [objc_getAssociatedObject(
        receiver, YTMGlassSponsorMarkerBoundsAssociation) CGRectValue];
    double previousDuration = [objc_getAssociatedObject(
        receiver, YTMGlassSponsorMarkerDurationAssociation) doubleValue];
    CGRect signature = CGRectMake(CGRectGetWidth(target.bounds),
                                  CGRectGetHeight(target.bounds),
                                  trackThickness, trackOffset);
    if (!rebuild && !reattached && CGRectEqualToRect(previousBounds, signature) &&
        fabs(previousDuration - duration) < 0.001) return;
    objc_setAssociatedObject(receiver,
                             YTMGlassSponsorMarkerBoundsAssociation,
                             [NSValue valueWithCGRect:signature],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(receiver,
                             YTMGlassSponsorMarkerDurationAssociation,
                             @(duration),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [segments enumerateObjectsUsingBlock:
        ^(NSDictionary<NSString *, id> *segment, NSUInteger index, __unused BOOL *stop) {
        double start = [segment[@"start"] doubleValue];
        double end = MIN([segment[@"end"] doubleValue], duration);
        CALayer *marker = container.sublayers[index];
        marker.hidden = end <= start;
        if (marker.hidden) return;
        CGFloat markerHeight = fullHeight ? MAX(height, 1.0) : trackThickness;
        marker.frame = CGRectMake((CGFloat)(start / duration) * width,
                                  fullHeight ? 0.0 : trackOffset,
                                  MAX(1.0, (CGFloat)((end - start) / duration) * width),
                                  markerHeight);
    }];
    [CATransaction commit];
}

static void YTMGlassPlayerBarLayout(UIView *receiver, SEL selector) {
    if (OriginalPlayerBarLayout != NULL) {
        ((void (*)(id, SEL))OriginalPlayerBarLayout)(receiver, selector);
    }

    [YTMGlassSponsorBars addObject:receiver];
    UIView *target = receiver;
    for (UIView *subview in receiver.subviews) {
        if ([NSStringFromClass(subview.class) isEqualToString:@"YTModularPlayerBarView"]) {
            target = subview;
            break;
        }
    }
    YTMGlassRenderSponsorMarkers(receiver, target, NO);
}

static void YTMGlassMiniplayerBarLayout(UIView *receiver, SEL selector) {
    if (OriginalMiniplayerBarLayout != NULL) {
        ((void (*)(id, SEL))OriginalMiniplayerBarLayout)(receiver, selector);
    }
    [YTMGlassSponsorBars addObject:receiver];
    YTMGlassApplyProgressStyleToBar(receiver);
    YTMGlassRenderSponsorMarkers(receiver, receiver, YES);
}

void YTMGlassInstallSponsorBlockHooks(void) {
    if (YTMGlassSponsorBars == nil) {
        YTMGlassSponsorBars = [NSHashTable weakObjectsHashTable];
    }
    YTMGlassRefreshPlaybackTimePreferenceState();
    if (YTMGlassPlaybackPreferenceObserver == nil) {
        YTMGlassPlaybackPreferenceObserver = [NSNotificationCenter.defaultCenter
            addObserverForName:YTMGlassPreferencesDidChangeNotification
            object:nil
            queue:NSOperationQueue.mainQueue
            usingBlock:^(__unused NSNotification *notification) {
                YTMGlassRefreshPlaybackTimePreferenceState();
            }];
    }
    YTMGlassInstallInstanceHook(@"YTPlayerViewController",
                              @"playbackController:didActivateVideo:withPlaybackData:",
                              (IMP)YTMGlassDidActivateVideo,
                              &OriginalDidActivateVideo);
    YTMGlassInstallInstanceHook(@"YTPlayerViewController",
                              @"singleVideo:currentVideoTimeDidChange:",
                              (IMP)YTMGlassSingleVideoTimeChanged,
                              &OriginalSingleVideoTimeChanged);
    YTMGlassInstallInstanceHook(@"YTPlayerViewController",
                              @"potentiallyMutatedSingleVideo:currentVideoTimeDidChange:",
                              (IMP)YTMGlassMutatedVideoTimeChanged,
                              &OriginalMutatedVideoTimeChanged);
    YTMGlassInstallInstanceHook(@"YTInlinePlayerBarContainerView",
                              @"layoutSubviews",
                              (IMP)YTMGlassPlayerBarLayout,
                              &OriginalPlayerBarLayout);
    YTMGlassInstallInstanceHook(@"YTWatchFloatingMiniplayerProgressBarView",
                              @"layoutSubviews",
                              (IMP)YTMGlassMiniplayerBarLayout,
                              &OriginalMiniplayerBarLayout);
}
