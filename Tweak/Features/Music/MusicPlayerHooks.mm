#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Player and Premium features for YouTube Music 9.49.

NSString * const YTMGlassAVSwitchKey = @"YTMGlass.Preference.Music.AVSwitch";
NSString * const YTMGlassSkipWarningKey = @"YTMGlass.Preference.Music.SkipContentWarning";
NSString * const YTMGlassNoAutoRadioKey = @"YTMGlass.Preference.Music.NoAutoRadio";
NSString * const YTMGlassNoStickyHeadersKey = @"YTMGlass.Preference.Music.NoStickyHeaders";
static NSString * const YTMGlassPromptsKey = @"YTMGlass.Preference.Ads.PremiumPromosHidden";

static NSMutableArray<NSString *> *YTMGlassMissingHooks;

static void YTMGlassNoteHook(BOOL ok, NSString *cls, NSString *sel) {
    if (ok) return;
    if (YTMGlassMissingHooks == nil) YTMGlassMissingHooks = [NSMutableArray array];
    [YTMGlassMissingHooks addObject:[NSString stringWithFormat:@"%@ %@", cls, sel]];
}

// BOOL getter that returns `value` while `key` is on.
static void YTMGlassHookBool(NSString *cls, NSString *sel, NSString *key, BOOL value) {
    IMP *original = (IMP *)calloc(1, sizeof(IMP));
    SEL selector = NSSelectorFromString(sel);
    IMP imp = imp_implementationWithBlock(^BOOL(id self) {
        if (YTMGlassFeatureEnabled(key)) return value;
        return *original != NULL && ((BOOL (*)(id, SEL))*original)(self, selector);
    });
    YTMGlassNoteHook(YTMGlassInstallInstanceHook(cls, sel, imp, original), cls, sel);
}

// BOOL setter that stores `value` while `key` is on.
__attribute__((unused)) static void YTMGlassHookBoolSetter(NSString *cls, NSString *sel, NSString *key, BOOL value) {
    IMP *original = (IMP *)calloc(1, sizeof(IMP));
    SEL selector = NSSelectorFromString(sel);
    IMP imp = imp_implementationWithBlock(^(id self, BOOL incoming) {
        if (YTMGlassFeatureEnabled(key)) incoming = value;
        if (*original != NULL) ((void (*)(id, SEL, BOOL))*original)(self, selector, incoming);
    });
    YTMGlassNoteHook(YTMGlassInstallInstanceHook(cls, sel, imp, original), cls, sel);
}

// Method that does nothing while `key` is on. Arguments are passed through
// untouched otherwise (pointer-sized arguments only).
static void YTMGlassHookSkip(NSString *cls, NSString *sel, NSString *key) {
    IMP *original = (IMP *)calloc(1, sizeof(IMP));
    SEL selector = NSSelectorFromString(sel);
    IMP imp = imp_implementationWithBlock(^(id self, void *a, void *b, void *c, void *d, void *e) {
        if (YTMGlassFeatureEnabled(key)) return;
        if (*original != NULL)
            ((void (*)(id, SEL, void *, void *, void *, void *, void *))*original)(self, selector, a, b, c, d, e);
    });
    YTMGlassNoteHook(YTMGlassInstallInstanceHook(cls, sel, imp, original), cls, sel);
}

// Only plain content warnings are confirmed: never paid offers, trailers,
// rentals or age verification, which go through the same dialogs.
static BOOL YTMGlassIsPlainContentWarning(id controller) {
    Ivar ivar = class_getInstanceVariable([controller class], "_userActionRequest");
    id request = ivar ? object_getIvar(controller, ivar) : nil;
    SEL statusGetter = NSSelectorFromString(@"playabilityStatus");
    id status = [request respondsToSelector:statusGetter] ? ((id (*)(id, SEL))objc_msgSend)(request, statusGetter) : nil;
    if (status == nil) return NO;
    SEL rental = NSSelectorFromString(@"isOfflineRentalActivated");
    if ([request respondsToSelector:rental] && ((BOOL (*)(id, SEL))objc_msgSend)(request, rental)) return NO;
    for (NSString *name in @[@"isAgeVerificationRequired", @"isKoreanAgeVerificationRequired",
                             @"isModernDialogAgeVerificationUseCase"]) {
        SEL selector = NSSelectorFromString(name);
        if ([status respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(status, selector)) return NO;
    }
    id screen = [status respondsToSelector:NSSelectorFromString(@"errorScreen")]
        ? ((id (*)(id, SEL))objc_msgSend)(status, NSSelectorFromString(@"errorScreen")) : nil;
    for (NSString *name in @[@"hasPlayerLegacyDesktopYpcOfferRenderer", @"hasYpcTrailerRenderer",
                             @"hasPlayerKavRenderer"]) {
        SEL selector = NSSelectorFromString(name);
        if ([screen respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(screen, selector)) return NO;
    }
    int code = [status respondsToSelector:@selector(status)] ? ((int (*)(id, SEL))objc_msgSend)(status, @selector(status)) : -1;
    NSString *title = [status respondsToSelector:NSSelectorFromString(@"reasonTitle")]
        ? ((id (*)(id, SEL))objc_msgSend)(status, NSSelectorFromString(@"reasonTitle")) : nil;
    YTMGlassDownloadLog(@"music", @"content warning status=%d title=%@", code, title);
    return YES;
}

// Content warnings: answer "play anyway" instead of showing the dialog.
static void YTMGlassHookAutoConfirm(NSString *sel, NSString *confirm) {
    NSString *cls = @"YTPlayabilityResolutionUserActionUIControllerImpl";
    IMP *original = (IMP *)calloc(1, sizeof(IMP));
    SEL selector = NSSelectorFromString(sel);
    SEL confirmSelector = NSSelectorFromString(confirm);
    IMP imp = imp_implementationWithBlock(^(id self) {
        if (YTMGlassFeatureEnabled(YTMGlassSkipWarningKey) && [self respondsToSelector:confirmSelector] &&
            YTMGlassIsPlainContentWarning(self)) {
            YTMGlassDownloadLog(@"music", @"content warning skipped via %@", confirm);
            ((void (*)(id, SEL))objc_msgSend)(self, confirmSelector);
            return;
        }
        if (*original != NULL) ((void (*)(id, SEL))*original)(self, selector);
    });
    YTMGlassNoteHook(YTMGlassInstallInstanceHook(cls, sel, imp, original), cls, sel);
}

// The partly-disabled audio/video switch shows a Premium prompt; toggle instead.
static IMP OriginalPartialAVTap;
static void YTMGlassPartialAVTap(id self, SEL _cmd) {
    SEL toggle = NSSelectorFromString(@"toggleAudioVideoMode");
    if (YTMGlassFeatureEnabled(YTMGlassAVSwitchKey) && [self respondsToSelector:toggle]) {
        ((void (*)(id, SEL))objc_msgSend)(self, toggle);
        return;
    }
    if (OriginalPartialAVTap != NULL) ((void (*)(id, SEL))OriginalPartialAVTap)(self, _cmd);
}

static UIView *YTMGlassFindSleepButton(UIView *root) {
    Class controls = NSClassFromString(@"YTMPlayerControlsView");
    SEL getter = NSSelectorFromString(@"sleepTimerButton");
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    while (queue.count > 0) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (controls != Nil && [view isKindOfClass:controls] && [view respondsToSelector:getter]) {
            return ((id (*)(id, SEL))objc_msgSend)(view, getter);
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return nil;
}

static IMP OriginalSleepTap;
static void YTMGlassSleepTap(UIViewController *self, SEL _cmd) {
    if (YTMGlassFeatureEnabled(YTMGlassSleepTimerKey)) {
        YTMGlassPresentSleepTimerFromView(YTMGlassFindSleepButton(self.view) ?: self.view);
        return;
    }
    if (OriginalSleepTap != NULL) ((void (*)(id, SEL))OriginalSleepTap)(self, _cmd);
}

// Hold previous or next to skip back or forward.
NSString * const YTMGlassHoldSeekKey = @"YTMGlass.Preference.Music.HoldSeekSeconds";
static const void *YTMGlassHoldSeekAttached = &YTMGlassHoldSeekAttached;

static NSInteger YTMGlassHoldSeekSeconds(void) {
    NSInteger seconds = [YTMGlassPreferenceObject(YTMGlassHoldSeekKey) integerValue];
    return seconds == 5 || seconds == 10 || seconds == 15 || seconds == 30 ? seconds : 0;
}

// Uses Music's own seek actions on the now playing screen; the jump length
// comes from the config hooks below.
static void YTMGlassHoldSeek(UIView *button, NSInteger direction) {
    SEL action = NSSelectorFromString(direction > 0 ? @"didTapSeekForwardButton" : @"didTapSeekBackwardButton");
    Class nowPlaying = NSClassFromString(@"YTMNowPlayingViewController");
    for (UIResponder *r = button; r != nil; r = r.nextResponder) {
        if (nowPlaying != Nil && [r isKindOfClass:nowPlaying] && [r respondsToSelector:action]) {
            ((void (*)(id, SEL))objc_msgSend)(r, action);
            YTMGlassDebugLog(@"music", @"hold seek %+ld", (long)(direction * YTMGlassHoldSeekSeconds()));
            return;
        }
    }
    YTMGlassDownloadLog(@"music", @"hold seek: no now playing controller");
}

// Seek buttons: tapping previous/next seeks, holding changes song.
NSString * const YTMGlassSeekButtonsKey = @"YTMGlass.Preference.Music.SeekButtonSeconds";
static const void *YTMGlassSeekButtonsAttached = &YTMGlassSeekButtonsAttached;
static BOOL YTMGlassSeekButtonBypass;

static NSInteger YTMGlassSeekButtonSeconds(void) {
    NSInteger seconds = [YTMGlassPreferenceObject(YTMGlassSeekButtonsKey) integerValue];
    return seconds == 5 || seconds == 10 || seconds == 15 || seconds == 30 ? seconds : 0;
}

static NSInteger YTMGlassConfiguredSeekSeconds(void) {
    if (YTMGlassSeekButtonSeconds() > 0) return YTMGlassSeekButtonSeconds();
    return YTMGlassHoldSeekSeconds();
}

static IMP OriginalSeekForwardTime, OriginalSeekBackwardTime;
static NSInteger YTMGlassSeekForwardTime(id self, SEL _cmd) {
    if (YTMGlassConfiguredSeekSeconds() > 0) return YTMGlassConfiguredSeekSeconds();
    return OriginalSeekForwardTime ? ((NSInteger (*)(id, SEL))OriginalSeekForwardTime)(self, _cmd) : 10;
}
static NSInteger YTMGlassSeekBackwardTime(id self, SEL _cmd) {
    if (YTMGlassConfiguredSeekSeconds() > 0) return YTMGlassConfiguredSeekSeconds();
    return OriginalSeekBackwardTime ? ((NSInteger (*)(id, SEL))OriginalSeekBackwardTime)(self, _cmd) : 10;
}

@interface YTMGlassHoldSeekTarget : NSObject
@property(nonatomic) NSInteger direction;
@property(nonatomic, weak) UIView *button;
@property(nonatomic, strong) NSTimer *timer;
@end

@implementation YTMGlassHoldSeekTarget
- (void)held:(UILongPressGestureRecognizer *)gesture {
    if (YTMGlassSeekButtonSeconds() > 0) return;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        YTMGlassHoldSeek(self.button, self.direction);
        __weak YTMGlassHoldSeekTarget *weakSelf = self;
        self.timer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(__unused NSTimer *t) {
            YTMGlassHoldSeekTarget *strongSelf = weakSelf;
            if (strongSelf != nil) YTMGlassHoldSeek(strongSelf.button, strongSelf.direction);
        }];
    } else if (gesture.state != UIGestureRecognizerStateChanged) {
        [self.timer invalidate];
        self.timer = nil;
    }
}
@end

static void YTMGlassAttachHoldSeek(UIView *button, NSInteger direction) {
    if (![button isKindOfClass:UIView.class] || objc_getAssociatedObject(button, YTMGlassHoldSeekAttached)) return;
    YTMGlassHoldSeekTarget *target = [YTMGlassHoldSeekTarget new];
    target.direction = direction;
    target.button = button;
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:target
                                                                                       action:@selector(held:)];
    press.minimumPressDuration = 0.4;
    [button addGestureRecognizer:press];
    // The recognizer holds its target weakly; keep it alive with the button.
    objc_setAssociatedObject(button, YTMGlassHoldSeekAttached, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Taps on previous/next become seeks while seek buttons are on; the hold
// gesture below calls through with the bypass set to change song instead.
static IMP OriginalTapPrev, OriginalTapNext;
static void YTMGlassTapPrev(id self, SEL _cmd) {
    if (YTMGlassSeekButtonSeconds() > 0 && !YTMGlassSeekButtonBypass) {
        SEL seek = NSSelectorFromString(@"didTapSeekBackwardButton");
        if ([self respondsToSelector:seek]) {
            ((void (*)(id, SEL))objc_msgSend)(self, seek);
            YTMGlassDebugLog(@"music", @"seek button -%ld", (long)YTMGlassSeekButtonSeconds());
            return;
        }
    }
    if (OriginalTapPrev != NULL) ((void (*)(id, SEL))OriginalTapPrev)(self, _cmd);
}
static void YTMGlassTapNext(id self, SEL _cmd) {
    if (YTMGlassSeekButtonSeconds() > 0 && !YTMGlassSeekButtonBypass) {
        SEL seek = NSSelectorFromString(@"didTapSeekForwardButton");
        if ([self respondsToSelector:seek]) {
            ((void (*)(id, SEL))objc_msgSend)(self, seek);
            YTMGlassDebugLog(@"music", @"seek button +%ld", (long)YTMGlassSeekButtonSeconds());
            return;
        }
    }
    if (OriginalTapNext != NULL) ((void (*)(id, SEL))OriginalTapNext)(self, _cmd);
}

@interface YTMGlassSeekButtonTarget : NSObject
@property(nonatomic) NSInteger direction;
@property(nonatomic, weak) UIView *button;
@end

@implementation YTMGlassSeekButtonTarget
- (void)held:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || YTMGlassSeekButtonSeconds() == 0) return;
    SEL action = NSSelectorFromString(self.direction > 0 ? @"didTapNextButton" : @"didTapPrevButton");
    Class nowPlaying = NSClassFromString(@"YTMNowPlayingViewController");
    for (UIResponder *r = self.button; r != nil; r = r.nextResponder) {
        if (nowPlaying != Nil && [r isKindOfClass:nowPlaying] && [r respondsToSelector:action]) {
            YTMGlassSeekButtonBypass = YES;
            ((void (*)(id, SEL))objc_msgSend)(r, action);
            YTMGlassSeekButtonBypass = NO;
            YTMGlassDebugLog(@"music", @"seek button hold: %@", NSStringFromSelector(action));
            return;
        }
    }
}
@end

static UIImage *YTMGlassSeekButtonImage(NSInteger direction, CGFloat pointSize) {
    NSString *name = [NSString stringWithFormat:@"%@.%ld", direction > 0 ? @"goforward" : @"gobackward",
                      (long)YTMGlassSeekButtonSeconds()];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:pointSize
                                                                                         weight:UIImageSymbolWeightRegular];
    return [[UIImage systemImageNamed:name withConfiguration:config] imageWithTintColor:UIColor.whiteColor
                                                                          renderingMode:UIImageRenderingModeAlwaysOriginal];
}

static const void *YTMGlassSeekButtonImageAssociation = &YTMGlassSeekButtonImageAssociation;
static const void *YTMGlassSeekButtonOriginalImageAssociation = &YTMGlassSeekButtonOriginalImageAssociation;

static void YTMGlassApplySeekButton(UIButton *button, NSInteger direction) {
    if (![button isKindOfClass:UIButton.class]) return;
    if (YTMGlassSeekButtonSeconds() == 0) {
        UIImage *original = objc_getAssociatedObject(button, YTMGlassSeekButtonOriginalImageAssociation);
        if (original != nil && [button imageForState:UIControlStateNormal] == objc_getAssociatedObject(button, YTMGlassSeekButtonImageAssociation)) {
            [button setImage:original forState:UIControlStateNormal];
        }
        return;
    }
    if (!objc_getAssociatedObject(button, YTMGlassSeekButtonsAttached)) {
        YTMGlassSeekButtonTarget *target = [YTMGlassSeekButtonTarget new];
        target.direction = direction;
        target.button = button;
        UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:target action:@selector(held:)];
        press.minimumPressDuration = 0.5;
        [button addGestureRecognizer:press];
        objc_setAssociatedObject(button, YTMGlassSeekButtonsAttached, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Music resets the icons on some state changes, so this runs every layout.
    UIImage *current = [button imageForState:UIControlStateNormal];
    UIImage *ours = objc_getAssociatedObject(button, YTMGlassSeekButtonImageAssociation);
    NSString *wanted = [NSString stringWithFormat:@"%ld", (long)YTMGlassSeekButtonSeconds()];
    if (ours == nil || ![ours.accessibilityIdentifier isEqualToString:wanted]) {
        CGFloat size = MAX(24.0, MIN(CGRectGetHeight(button.bounds), CGRectGetWidth(button.bounds)) * 0.55);
        ours = YTMGlassSeekButtonImage(direction, size);
        ours.accessibilityIdentifier = wanted;
        objc_setAssociatedObject(button, YTMGlassSeekButtonImageAssociation, ours, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (current != ours) {
        if (current != nil) objc_setAssociatedObject(button, YTMGlassSeekButtonOriginalImageAssociation, current, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [button setImage:ours forState:UIControlStateNormal];
        [button setImage:ours forState:UIControlStateSelected];
        [button setImage:ours forState:UIControlStateHighlighted];
    }
}

static IMP OriginalControlsLayout;
static void YTMGlassControlsLayout(UIView *self, SEL _cmd) {
    if (OriginalControlsLayout != NULL) ((void (*)(id, SEL))OriginalControlsLayout)(self, _cmd);
    SEL prevSel = NSSelectorFromString(@"prevButton"), nextSel = NSSelectorFromString(@"nextButton");
    UIView *prevButton = [self respondsToSelector:prevSel] ? ((id (*)(id, SEL))objc_msgSend)(self, prevSel) : nil;
    UIView *nextButton = [self respondsToSelector:nextSel] ? ((id (*)(id, SEL))objc_msgSend)(self, nextSel) : nil;
    YTMGlassApplySeekButton((UIButton *)prevButton, -1);
    YTMGlassApplySeekButton((UIButton *)nextButton, 1);
    // Hold to Seek and seek buttons share the buttons; seek buttons win.
    if (YTMGlassHoldSeekSeconds() == 0 || YTMGlassSeekButtonSeconds() > 0) return;
    SEL prev = NSSelectorFromString(@"prevButton"), next = NSSelectorFromString(@"nextButton");
    if ([self respondsToSelector:prev]) YTMGlassAttachHoldSeek(((id (*)(id, SEL))objc_msgSend)(self, prev), -1);
    if ([self respondsToSelector:next]) YTMGlassAttachHoldSeek(((id (*)(id, SEL))objc_msgSend)(self, next), 1);
}

// Sleep timer button in the player's top bar, left of cast / Ask Music / ⋯.
static const void *YTMGlassSleepButtonAssociation = &YTMGlassSleepButtonAssociation;

@interface YTMGlassSleepButtonTarget : NSObject
+ (instancetype)shared;
@end
@implementation YTMGlassSleepButtonTarget
+ (instancetype)shared {
    static YTMGlassSleepButtonTarget *target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ target = [self new]; });
    return target;
}
- (void)tapped:(UIButton *)sender { YTMGlassPresentSleepTimerFromView(sender); }

static UIViewController *YTMGlassFindController(UIViewController *root, Class cls) {
    if (root == nil) return nil;
    if ([root isKindOfClass:cls]) return root;
    for (UIViewController *child in root.childViewControllers) {
        UIViewController *found = YTMGlassFindController(child, cls);
        if (found != nil) return found;
    }
    return YTMGlassFindController(root.presentedViewController, cls);
}

// Opens Music's own playback speed menu.
- (void)speedTapped:(UIButton *)sender {
    Class nowPlaying = NSClassFromString(@"YTMNowPlayingViewController");
    UIViewController *controller = nil;
    for (UIResponder *r = sender; r != nil && controller == nil; r = r.nextResponder) {
        if (nowPlaying != Nil && [r isKindOfClass:nowPlaying]) controller = (UIViewController *)r;
    }
    if (controller == nil && nowPlaying != Nil) controller = YTMGlassFindController(sender.window.rootViewController, nowPlaying);
    SEL action = NSSelectorFromString(@"didTapPlaybackRateButton");
    if ([controller respondsToSelector:action]) ((void (*)(id, SEL))objc_msgSend)(controller, action);
    else YTMGlassDownloadLog(@"music", @"speed: no now playing controller");
}
@end

static const void *YTMGlassSpeedButtonAssociation = &YTMGlassSpeedButtonAssociation;

static UIView *YTMGlassHeaderView(UIView *header, NSString *name) {
    SEL getter = NSSelectorFromString(name);
    if (![header respondsToSelector:getter]) return nil;
    UIView *view = ((id (*)(id, SEL))objc_msgSend)(header, getter);
    return [view isKindOfClass:UIView.class] && !view.hidden && view.alpha > 0.01 &&
        view.superview != nil && CGRectGetWidth(view.frame) > 1.0 ? view : nil;
}

static void YTMGlassLayoutSpeedButton(UIView *self);
static void YTMGlassLayoutSleepButton(UIView *self);

static IMP OriginalHeaderLayout;
static void YTMGlassMoveOffAVSwitch(UIView *self);

// Music's route controller shows the cast button again whenever devices
// change, so Hide Cast is applied on every layout too.
void YTMGlassHideCastIn(UIView *view) {
    if (!YTMGlassFeatureEnabled(@"YTMGlass.Preference.Music.CastButtonHidden")) return;
    SEL getter = NSSelectorFromString(@"castButton");
    if (![view respondsToSelector:getter]) return;
    UIView *cast = ((id (*)(id, SEL))objc_msgSend)(view, getter);
    if (![cast isKindOfClass:UIView.class]) return;
    cast.hidden = YES;
    cast.alpha = 0.0;
    cast.userInteractionEnabled = NO;
}

static void YTMGlassHeaderLayout(UIView *self, SEL _cmd) {
    if (OriginalHeaderLayout != NULL) ((void (*)(id, SEL))OriginalHeaderLayout)(self, _cmd);
    YTMGlassHideCastIn(self);
    YTMGlassLayoutSleepButton(self);
    YTMGlassLayoutSpeedButton(self);
    YTMGlassMoveOffAVSwitch(self);
}

static void YTMGlassLayoutSleepButton(UIView *self) {
    UIButton *button = objc_getAssociatedObject(self, YTMGlassSleepButtonAssociation);
    UIView *menu = YTMGlassHeaderView(self, @"actionButton");
    if (!YTMGlassFeatureEnabled(YTMGlassSleepTimerKey) || menu == nil) {
        button.hidden = YES;
        return;
    }
    if (button == nil) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        UIImageSymbolConfiguration *config =
            [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightMedium];
        [button setImage:[UIImage systemImageNamed:@"moon.zzz" withConfiguration:config] forState:UIControlStateNormal];
        button.tintColor = UIColor.whiteColor;
        button.accessibilityLabel = @"Sleep Timer";
        [button addTarget:YTMGlassSleepButtonTarget.shared action:@selector(tapped:)
         forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(self, YTMGlassSleepButtonAssociation, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self addSubview:button];
    }
    button.hidden = NO;
    CGFloat left = CGRectGetMinX(menu.frame);
    for (NSString *name in @[@"castButton", @"askMusicButtonView"]) {
        UIView *other = YTMGlassHeaderView(self, name);
        if (other != nil && !other.hidden && other.alpha > 0.01 && CGRectGetMidY(other.frame) > CGRectGetMinY(menu.frame) &&
            CGRectGetMidY(other.frame) < CGRectGetMaxY(menu.frame)) {
            left = MIN(left, CGRectGetMinX(other.frame));
        }
    }
    const CGFloat size = MAX(CGRectGetHeight(menu.frame), 40.0);
    button.frame = CGRectMake(left - size, CGRectGetMidY(menu.frame) - size / 2.0, size, size);
    [self bringSubviewToFront:button];
}

extern id YTMGlassSponsorActiveController(void);

// The player view controller itself has no rate; it lives on the active
// video's rate model.
static UIViewController *YTMGlassFindPlayerController(UIViewController *root, Class cls, NSUInteger depth) {
    if (root == nil || cls == Nil || depth > 12) return nil;
    if ([root isKindOfClass:cls]) return root;
    for (UIViewController *child in root.childViewControllers) {
        UIViewController *found = YTMGlassFindPlayerController(child, cls, depth + 1);
        if (found != nil) return found;
    }
    return YTMGlassFindPlayerController(root.presentedViewController, cls, depth + 1);
}

static double YTMGlassMusicCurrentRate(void) {
    id player = YTMGlassSponsorActiveController();
    if (player == nil) {
        UIWindow *window = nil;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) if (w.isKeyWindow) window = w;
        }
        player = YTMGlassFindPlayerController(window.rootViewController, NSClassFromString(@"YTPlayerViewController"), 0);
    }
    @try {
        id video = [player respondsToSelector:NSSelectorFromString(@"activeVideo")] ? [player valueForKey:@"activeVideo"] : nil;
        SEL modelSel = NSSelectorFromString(@"activePlaybackRateModel");
        id model = [video respondsToSelector:modelSel] ? ((id (*)(id, SEL))objc_msgSend)(video, modelSel) : nil;
        SEL rateSel = NSSelectorFromString(@"activeRate");
        if ([model respondsToSelector:rateSel]) {
            float rate = ((float (*)(id, SEL))objc_msgSend)(model, rateSel);
            if (rate >= 0.25f && rate <= 5.0f) return rate;
        }
        // 8.x keeps the rate on the video itself.
        SEL videoRate = NSSelectorFromString(@"playbackRate");
        if (model == nil && [video respondsToSelector:videoRate] &&
            [video methodSignatureForSelector:videoRate].methodReturnType[0] == 'f') {
            float rate = ((float (*)(id, SEL))objc_msgSend)(video, videoRate);
            if (rate >= 0.25f && rate <= 5.0f) return rate;
        }
    } @catch (__unused id e) {}
    for (NSString *name in @[@"playbackRate", @"currentPlaybackRate"]) {
        SEL selector = NSSelectorFromString(name);
        if (![player respondsToSelector:selector]) continue;
        const char *type = [player methodSignatureForSelector:selector].methodReturnType;
        if (type[0] == 'd') return ((double (*)(id, SEL))objc_msgSend)(player, selector);
        if (type[0] == 'f') return ((float (*)(id, SEL))objc_msgSend)(player, selector);
    }
    return 1.0;
}

static NSString *YTMGlassMusicRateText(double rate) {
    if (rate <= 0.0) rate = 1.0;
    NSString *text = [NSString stringWithFormat:@"%.2f", rate];
    while ([text hasSuffix:@"0"]) text = [text substringToIndex:text.length - 1];
    if ([text hasSuffix:@"."]) text = [text substringToIndex:text.length - 1];
    return [text stringByAppendingString:@"x"];
}

static void YTMGlassUpdateSpeedTitle(UIButton *button) {
    NSString *title = YTMGlassMusicRateText(YTMGlassMusicCurrentRate());
    if (![[button titleForState:UIControlStateNormal] isEqualToString:title]) {
        [UIView performWithoutAnimation:^{
            [button setTitle:title forState:UIControlStateNormal];
            [button layoutIfNeeded];
        }];
    }
}

// Playback speed button, left of the sleep timer button (or of ⋯ when that's off).
// Shows the current speed.
static void YTMGlassLayoutSpeedButton(UIView *self) {
    UIButton *button = objc_getAssociatedObject(self, YTMGlassSpeedButtonAssociation);
    UIView *menu = YTMGlassHeaderView(self, @"actionButton");
    if (!YTMGlassFeatureEnabled(YTMGlassSpeedKey) || menu == nil) {
        button.hidden = YES;
        return;
    }
    if (button == nil) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
        button.titleLabel.adjustsFontSizeToFitWidth = YES;
        button.titleLabel.minimumScaleFactor = 0.7;
        [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        button.tintColor = UIColor.whiteColor;
        __weak UIButton *weakButton = button;
        NSTimer *timer = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
            UIButton *strong = weakButton;
            if (strong == nil) { [t invalidate]; return; }
            if (strong.window != nil && !strong.hidden) YTMGlassUpdateSpeedTitle(strong);
        }];
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
        button.accessibilityLabel = @"Playback Speed";
        [button addTarget:YTMGlassSleepButtonTarget.shared action:@selector(speedTapped:)
         forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(self, YTMGlassSpeedButtonAssociation, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self addSubview:button];
    }
    button.hidden = NO;
    UIButton *sleep = objc_getAssociatedObject(self, YTMGlassSleepButtonAssociation);
    CGRect anchor = sleep != nil && !sleep.hidden ? sleep.frame : menu.frame;
    for (NSString *name in @[@"castButton", @"askMusicButtonView"]) {
        UIView *other = YTMGlassHeaderView(self, name);
        if (other != nil && !other.hidden && other.alpha > 0.01 && CGRectGetMinX(other.frame) < CGRectGetMinX(anchor) &&
            CGRectGetMidY(other.frame) > CGRectGetMinY(menu.frame) && CGRectGetMidY(other.frame) < CGRectGetMaxY(menu.frame)) {
            anchor = other.frame;
        }
    }
    YTMGlassUpdateSpeedTitle(button);
    const CGFloat size = MAX(CGRectGetHeight(menu.frame), 40.0);
    const CGFloat width = MAX(size, ceil([[button titleForState:UIControlStateNormal]
        sizeWithAttributes:@{NSFontAttributeName: button.titleLabel.font}].width) + 12.0);
    button.frame = CGRectMake(CGRectGetMinX(anchor) - width, CGRectGetMidY(menu.frame) - size / 2.0, width, size);
    [self bringSubviewToFront:button];
}

// With cast and Ask Music both showing there's no room right of the song and
// video switch, so buttons that would sit on it go left of it instead,
// after the collapse button.
static void YTMGlassMoveOffAVSwitch(UIView *self) {
    UIView *pill = YTMGlassHeaderView(self, @"audioVideoSwitch");
    UIView *collapse = YTMGlassHeaderView(self, @"collapseButton");
    if (pill == nil || pill.hidden || pill.alpha < 0.01 || collapse == nil) return;
    CGFloat left = CGRectGetMaxX(collapse.frame) + 4.0;
    UIButton *speed = objc_getAssociatedObject(self, YTMGlassSpeedButtonAssociation);
    UIButton *sleep = objc_getAssociatedObject(self, YTMGlassSleepButtonAssociation);
    for (UIButton *button in @[speed ?: (id)NSNull.null, sleep ?: (id)NSNull.null]) {
        if (![button isKindOfClass:UIButton.class] || button.hidden) continue;
        if (CGRectGetMinX(button.frame) >= CGRectGetMaxX(pill.frame) - 2.0) continue;
        CGRect frame = button.frame;
        frame.origin.x = left;
        if (CGRectGetMaxX(frame) > CGRectGetMinX(pill.frame)) continue;
        button.frame = frame;
        left = CGRectGetMaxX(frame);
    }
}

// Made for kids songs come with a mini player rule that pauses them when the
// player is minimized; report the mode as allowed instead.
static IMP OriginalMiniplayerMode;
static int YTMGlassMiniplayerMode(id self, SEL _cmd) {
    int mode = OriginalMiniplayerMode ? ((int (*)(id, SEL))OriginalMiniplayerMode)(self, _cmd) : 0;
    if (!YTMGlassFeatureEnabled(@"YTMGlass.Preference.Music.KidsMiniPlayer")) return mode;
    YTMGlassDebugLog(@"kids", @"miniplayer mode %d -> 1", mode);
    return 1;
}

void YTMGlassInstallMusicPlayerHooks(void) {
    YTMGlassInstallInstanceHook(@"YTIMiniplayerRenderer", @"playbackMode",
                              (IMP)YTMGlassMiniplayerMode, &OriginalMiniplayerMode);
    (void)0;
    // Music's own speed and sleep timer buttons, which are off for most accounts.
    (void)YTMGlassSleepTap;
    YTMGlassInstallSleepTimerHooks();
    YTMGlassNoteHook(YTMGlassInstallInstanceHook(@"YTMPlayerHeaderView", @"layoutSubviews",
        (IMP)YTMGlassHeaderLayout, &OriginalHeaderLayout), @"YTMPlayerHeaderView", @"layoutSubviews");
    YTMGlassInstallInstanceHook(@"YTMNowPlayingViewController", @"didTapPrevButton", (IMP)YTMGlassTapPrev, &OriginalTapPrev);
    YTMGlassInstallInstanceHook(@"YTMNowPlayingViewController", @"didTapNextButton", (IMP)YTMGlassTapNext, &OriginalTapNext);
    YTMGlassInstallInstanceHook(@"YTColdConfig", @"iosPlayerClientSharedConfigTransportControlsSeekForwardTime",
                              (IMP)YTMGlassSeekForwardTime, &OriginalSeekForwardTime);
    YTMGlassInstallInstanceHook(@"YTColdConfig", @"iosPlayerClientSharedConfigTransportControlsSeekBackwardTime",
                              (IMP)YTMGlassSeekBackwardTime, &OriginalSeekBackwardTime);
    NSString *controls = @"YTMPlayerControlsView";
    YTMGlassNoteHook(YTMGlassInstallInstanceHook(controls, @"layoutSubviews",
        (IMP)YTMGlassControlsLayout, &OriginalControlsLayout), controls, @"layoutSubviews");

    // Audio/video switch for free accounts.
    NSString *av = @"YTMAudioVideoModeControllerInternalImpl";
    YTMGlassHookBool(av, @"isAudioOnlyBlocked", YTMGlassAVSwitchKey, NO);
    YTMGlassHookBool(@"YTMQueueConfigImpl", @"isAudioVideoModeSupportedForNonPodcasts", YTMGlassAVSwitchKey, YES);
    YTMGlassHookBool(@"YTMQueueConfigImpl", @"noVideoModeEnabledForMusic", YTMGlassAVSwitchKey, YES);
    YTMGlassNoteHook(YTMGlassInstallInstanceHook(av, @"handlePartiallyDisabledAVSwitchTap",
        (IMP)YTMGlassPartialAVTap, &OriginalPartialAVTap), av, @"handlePartiallyDisabledAVSwitchTap");

    // Premium prompts.
    YTMGlassHookSkip(@"YTMCastSessionControllerImpl", @"showAudioCastUpsellDialog", YTMGlassPromptsKey);
    YTMGlassHookSkip(@"YTMAudioCastUpsellDialogController",
                   @"showAudioCastUpsellDialogWithUpsellParentResponder:", YTMGlassPromptsKey);
    YTMGlassHookSkip(@"YTMUpsellDialogController", @"showUpsellDialogWithUpsell:upsellParentResponder:", YTMGlassPromptsKey);
    YTMGlassHookSkip(@"YTMUpsellDialogController", @"showUpsellDialogWithUpsellResponderEvent:", YTMGlassPromptsKey);
    YTMGlassHookSkip(@"YTMUpsellDialogController",
        @"showUpsellDialogWithUpsell:videoID:toastType:upsellParentResponder:shouldDismissOnBackgroundTap:",
        YTMGlassPromptsKey);

    // Content warnings.
    YTMGlassHookAutoConfirm(@"showConfirmAlert", @"confirmAlertDidPressConfirm");
    YTMGlassHookAutoConfirm(@"showModernDialog", @"confirmAlertDidPressConfirm");
    YTMGlassHookAutoConfirm(@"showElementsInterstitialOverlay", @"overlayDidPressConfirm");

    // Stop autoplay radio when the queue ends.
    YTMGlassHookBool(@"YTMQueueConfigImpl", @"autoplayEnabled", YTMGlassNoAutoRadioKey, NO);

    // Section headers that stay pinned while scrolling.
    YTMGlassHookSkip(@"YTMInnerTubeCollectionViewController", @"updateStickySectionHeadersForModel:",
                   YTMGlassNoStickyHeadersKey);
    YTMGlassHookBool(@"YTMFlowLayoutCollectionViewUIFormatter", @"shouldStyleStickySectionHeaders",
                   YTMGlassNoStickyHeadersKey, NO);

    YTMGlassDownloadLog(@"music", @"player hooks missing=%@", YTMGlassMissingHooks ?: @[]);
}
