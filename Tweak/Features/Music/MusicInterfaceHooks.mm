#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../Runtime/Localization.h"
#import "../Downloads/DownloadLog.h"

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

// Top bar and banner cleanup for YouTube Music 9.49.

NSString * const YTMGlassHideCastKey = @"YTMGlass.Preference.Music.CastButtonHidden";
NSString * const YTMGlassHideHistoryKey = @"YTMGlass.Preference.Music.HistoryButtonHidden";
static NSString * const YTMGlassHideNotificationsKey = @"YTMGlass.Preference.Music.NotificationsButtonHidden";
static NSString * const YTMGlassHideAskMusicKey = @"YTMGlass.Preference.Music.AskMusicButtonHidden";

// The bell and Ask Music are the same button class with the same ID; only the
// bell has the red unread dot.
static NSString *YTMGlassActivityButtonKind(UIView *button) {
    Class activity = NSClassFromString(@"YTMNavbarActivityButton");
    if (activity == Nil || ![button isKindOfClass:activity]) return nil;
    Ivar dot = class_getInstanceVariable(button.class, "_redDotView");
    Ivar count = class_getInstanceVariable(button.class, "_unreadCountLabel");
    BOOL bell = (dot && object_getIvar(button, dot) != nil) || (count && object_getIvar(button, count) != nil);
    return bell ? YTMGlassHideNotificationsKey : YTMGlassHideAskMusicKey;
}
NSString * const YTMGlassHideChipsKey = @"YTMGlass.Preference.Music.FilterChipsHidden";
static NSString * const YTMGlassPromptsKey = @"YTMGlass.Preference.Ads.PremiumPromosHidden";

static void YTMGlassAddLibraryDownloadsButton(UIView *bar);

static IMP OriginalAddHistory;
static void YTMGlassAddHistory(id self, SEL _cmd) {
    if (!YTMGlassFeatureEnabled(YTMGlassHideHistoryKey) && OriginalAddHistory != NULL)
        ((void (*)(id, SEL))OriginalAddHistory)(self, _cmd);
    // The Library page is the one that gets History; the Downloads button
    // goes beside it (even when History itself is hidden).
    SEL barGetter = NSSelectorFromString(@"navigationBarView");
    UIView *bar = [self respondsToSelector:barGetter] ? ((id (*)(id, SEL))objc_msgSend)(self, barGetter) : nil;
    if ([bar isKindOfClass:UIView.class]) YTMGlassAddLibraryDownloadsButton(bar);
}

static void YTMGlassHideView(UIView *view);

static IMP OriginalInnerTubeLayout;
static void YTMGlassInnerTubeLayout(UIViewController *self, SEL _cmd) {
    if (OriginalInnerTubeLayout != NULL) ((void (*)(id, SEL))OriginalInnerTubeLayout)(self, _cmd);
    if (!YTMGlassFeatureEnabled(YTMGlassHideHistoryKey)) return;
    SEL getter = NSSelectorFromString(@"navigationBarHistoryButton");
    if ([self respondsToSelector:getter]) YTMGlassHideView(((id (*)(id, SEL))objc_msgSend)(self, getter));
}

static IMP OriginalHeaderHistory;
static void YTMGlassHeaderHistory(id self, SEL _cmd, UIView *button) {
    if (OriginalHeaderHistory != NULL) ((void (*)(id, SEL, id))OriginalHeaderHistory)(self, _cmd, button);
    if (YTMGlassFeatureEnabled(YTMGlassHideHistoryKey)) YTMGlassHideView(button);
}

static BOOL YTMGlassIsHistoryButton(UIView *button) {
    if (![button isKindOfClass:UIControl.class]) return NO;
    UIControl *control = (UIControl *)button;
    for (id target in control.allTargets) {
        for (NSString *action in [control actionsForTarget:target forControlEvent:UIControlEventTouchUpInside]) {
            if ([action rangeOfString:@"History" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
        }
    }
    NSString *ident = control.accessibilityIdentifier ?: @"";
    return [ident rangeOfString:@"history" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

// Downloads button in the Library top bar (the only page with History),
// opening YTMGlass's downloads.
@interface YTMGlassLibraryDownloadsTarget : NSObject
+ (instancetype)shared;
- (void)tapped:(id)sender;
@end
@implementation YTMGlassLibraryDownloadsTarget
+ (instancetype)shared {
    static YTMGlassLibraryDownloadsTarget *target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ target = [self new]; });
    return target;
}
- (void)tapped:(id)sender {
    YTMGlassPresentMusicDownloads(nil);
}
@end

static const void *YTMGlassLibraryDownloadsAssociation = &YTMGlassLibraryDownloadsAssociation;

static UIButton *YTMGlassMakeLibraryDownloadsButton(void) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightRegular];
    [button setImage:[UIImage systemImageNamed:@"arrow.down.circle" withConfiguration:config] forState:UIControlStateNormal];
    button.tintColor = UIColor.whiteColor;
    button.accessibilityLabel = YTMGlassLocalized(@"Downloaded");
    button.accessibilityIdentifier = @"ytmglass.library.downloads";
    button.frame = CGRectMake(0, 0, 40.0, 40.0);
    [button addTarget:YTMGlassLibraryDownloadsTarget.shared action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

static IMP OriginalAddRight;

// The bar's right buttons are rebuilt on every chip change; the Downloads
// settings button coming back (or not) decides the embedded list.
static BOOL YTMGlassBarHasOfflineButton(UIView *view) {
    if (view.hidden || view.alpha < 0.01) return NO;
    if ([view.accessibilityIdentifier isEqualToString:@"id.navigation.offlinesettings.button"]) return view.window != nil;
    for (UIView *sub in view.subviews) if (YTMGlassBarHasOfflineButton(sub)) return YES;
    return NO;
}

static IMP OriginalResetRight;
static void YTMGlassResetRight(UIView *self, SEL _cmd) {
    if (OriginalResetRight != NULL) ((void (*)(id, SEL))OriginalResetRight)(self, _cmd);
    [self setNeedsLayout]; // clears the glass of the buttons that just left
    // The button can be added back right after a reset, so check a bit later.
    __weak UIView *weakBar = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *bar = weakBar;
        if (bar == nil) return;
        BOOL present = YTMGlassBarHasOfflineButton(bar);
        YTMGlassSetLibraryDownloadsShown(bar, present);
    });
}

// Music rebuilds the bar's buttons when the page comes back, so the button is
// added again unless it's still in this bar.
static void YTMGlassAddLibraryDownloadsButton(UIView *bar) {
    // Downloads now show in Music's own Downloads chip instead.
    if (YES || !YTMGlassDownloadsEnabled() || OriginalAddRight == NULL) return;
    UIButton *existing = objc_getAssociatedObject(bar, YTMGlassLibraryDownloadsAssociation);
    if (existing != nil && existing.superview != nil && [existing isDescendantOfView:bar]) return;
    UIButton *downloads = YTMGlassMakeLibraryDownloadsButton();
    objc_setAssociatedObject(bar, YTMGlassLibraryDownloadsAssociation, downloads, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void (*)(id, SEL, id))OriginalAddRight)(bar, @selector(addRightButton:), downloads);
    YTMGlassDebugLog(@"music", @"library downloads button added");
}

static void YTMGlassAddRight(id self, SEL _cmd, UIView *button) {
    if ([button.accessibilityIdentifier isEqualToString:@"id.navigation.offlinesettings.button"]) {
        ((void (*)(id, SEL, id))OriginalAddRight)(self, _cmd, button);
        YTMGlassSetLibraryDownloadsShown(self, YES);
        return;
    }
    NSString *activityKey = YTMGlassActivityButtonKind(button);
    if (activityKey != nil && YTMGlassFeatureEnabled(activityKey)) return;
    if (YTMGlassIsHistoryButton(button)) {
        if (!YTMGlassFeatureEnabled(YTMGlassHideHistoryKey)) ((void (*)(id, SEL, id))OriginalAddRight)(self, _cmd, button);
        YTMGlassAddLibraryDownloadsButton(self);
        return;
    }
    YTMGlassDebugLog(@"music", @"navbar button %@ id=%@ label=%@ history=%d", NSStringFromClass(button.class),
                   button.accessibilityIdentifier, button.accessibilityLabel, YTMGlassIsHistoryButton(button));
    if (YTMGlassFeatureEnabled(YTMGlassHideHistoryKey) && YTMGlassIsHistoryButton(button)) return;
    ((void (*)(id, SEL, id))OriginalAddRight)(self, _cmd, button);
}

static void YTMGlassHideView(UIView *view) {
    if (![view isKindOfClass:UIView.class]) return;
    view.hidden = YES;
    view.alpha = 0.0;
    view.userInteractionEnabled = NO;
}

static IMP OriginalRegisterRoute;
static void YTMGlassRegisterRoute(id self, SEL _cmd, UIView *button, id color, id responder) {
    ((void (*)(id, SEL, id, id, id))OriginalRegisterRoute)(self, _cmd, button, color, responder);
    if (YTMGlassFeatureEnabled(YTMGlassHideCastKey)) YTMGlassHideView(button);
}

static IMP OriginalNewRoute;
static id YTMGlassNewRoute(id self, SEL _cmd, id color, id responder) {
    UIView *button = ((id (*)(id, SEL, id, id))OriginalNewRoute)(self, _cmd, color, responder);
    if (YTMGlassFeatureEnabled(YTMGlassHideCastKey)) YTMGlassHideView(button);
    return button;
}

static const void *YTMGlassHomeChipsAssociation = &YTMGlassHomeChipsAssociation;

static BOOL YTMGlassChipsAreHome(UIView *view) {
    NSNumber *cached = objc_getAssociatedObject(view, YTMGlassHomeChipsAssociation);
    if (cached != nil) return cached.boolValue;
    id entry = nil;
    @try { entry = [view valueForKey:@"entry"]; } @catch (__unused id e) {}
    if (entry == nil) return NO;
    // Home's mood chips use the large translucent style; queue and library chips don't.
    BOOL home = [[entry description] containsString:@"STYLE_LARGE_TRANSLUCENT"];
    objc_setAssociatedObject(view, YTMGlassHomeChipsAssociation, @(home), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return home;
}

// Hiding a view alone leaves its measured height in the flexible header.
static IMP YTMGlassOriginalChipSize;
static CGSize YTMGlassChipSize(UIView *view, SEL cmd, CGSize limit) {
    CGSize size = ((CGSize (*)(id, SEL, CGSize))YTMGlassOriginalChipSize)(view, cmd, limit);
    if (YTMGlassChipsAreHome(view)) size.height = 0;
    return size;
}

static IMP YTMGlassOriginalChipIntrinsic;
static CGSize YTMGlassChipIntrinsic(UIView *view, SEL cmd) {
    CGSize size = ((CGSize (*)(id, SEL))YTMGlassOriginalChipIntrinsic)(view, cmd);
    if (YTMGlassChipsAreHome(view)) size.height = 0;
    return size;
}

static char YTMGlassChipHeightKey;
static void YTMGlassCollapseHomeChips(UIView *view) {
    if (view.translatesAutoresizingMaskIntoConstraints ||
        objc_getAssociatedObject(view, &YTMGlassChipHeightKey)) return;
    NSLayoutConstraint *height = [view.heightAnchor constraintEqualToConstant:0];
    height.priority = UILayoutPriorityRequired - 1;
    objc_setAssociatedObject(view, &YTMGlassChipHeightKey, height, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    height.active = YES;
}

static char YTMGlassSuppressedMoods;
static IMP OriginalSetChipsEntry;
static void YTMGlassSetChipsEntry(UIView *self, SEL _cmd, id entry) {
    // A reused cloud can become Library or Queue filters.
    NSLayoutConstraint *height = objc_getAssociatedObject(self, &YTMGlassChipHeightKey);
    height.active = NO;
    objc_setAssociatedObject(self, &YTMGlassChipHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSArray *state = objc_getAssociatedObject(self, &YTMGlassSuppressedMoods);
    if (state) {
        self.hidden = [state[0] boolValue];
        self.alpha = [state[1] doubleValue];
        self.userInteractionEnabled = [state[2] boolValue];
        objc_setAssociatedObject(self, &YTMGlassSuppressedMoods, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(self, YTMGlassHomeChipsAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void (*)(id, SEL, id))OriginalSetChipsEntry)(self, _cmd, entry);
    objc_setAssociatedObject(self, YTMGlassHomeChipsAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self invalidateIntrinsicContentSize];
    [self.superview setNeedsLayout];
}

static IMP OriginalChipsLayout;
static void YTMGlassChipsLayout(UIView *self, SEL _cmd) {
    if (OriginalChipsLayout != NULL) ((void (*)(id, SEL))OriginalChipsLayout)(self, _cmd);
    // Previous optional behavior, kept for restoring the Home mood row:
    // if (YTMGlassFeatureEnabled(YTMGlassHideChipsKey) && YTMGlassChipsAreHome(self)) YTMGlassHideView(self);
    if (!YTMGlassChipsAreHome(self)) return;
    YTMGlassCollapseHomeChips(self);
    if (!objc_getAssociatedObject(self, &YTMGlassSuppressedMoods))
        objc_setAssociatedObject(self, &YTMGlassSuppressedMoods,
            @[@(self.hidden), @(self.alpha), @(self.userInteractionEnabled)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassHideView(self);
}

static IMP OriginalPromoLoad;
static void YTMGlassPromoLoad(UIView *self, SEL _cmd, id model) {
    ((void (*)(id, SEL, id))OriginalPromoLoad)(self, _cmd, model);
    if (YTMGlassFeatureEnabled(YTMGlassPromptsKey)) YTMGlassHideView(self);
}

// With the glass tab bar, Music's gray content background shows as a band
// behind the floating bar; match the page black and drop the separator line.
static IMP OriginalContentLayout;
extern "C" void YTMGlassDuoContentLayout(UIView *content);

static void YTMGlassContentLayout(UIView *self, SEL _cmd) {
    if (OriginalContentLayout != NULL) ((void (*)(id, SEL))OriginalContentLayout)(self, _cmd);
    YTMGlassDuoContentLayout(self);
    if (!YTMGlassTabBarOwnGlass()) return;
    if (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark) self.backgroundColor = UIColor.blackColor;
    // Let pages run under the floating glass bar instead of stopping above it.
    Class browse = NSClassFromString(@"YTMBrowseContainerView");
    for (UIView *child in self.subviews) {
        if (browse == Nil || ![child isKindOfClass:browse]) continue;
        CGRect frame = child.frame;
        if (CGRectGetMaxY(frame) < CGRectGetHeight(self.bounds)) {
            frame.size.height = CGRectGetHeight(self.bounds) - CGRectGetMinY(frame);
            child.frame = frame;
        }
    }
    Class pivot = NSClassFromString(@"YTPivotBarView");
    for (UIView *child in self.subviews) {
        if (pivot == Nil || ![child isKindOfClass:pivot]) continue;
        for (UIView *line in child.subviews) {
            if (line.class == UIView.class && CGRectGetHeight(line.frame) <= 1.0 && line.subviews.count == 0) line.hidden = YES;
        }
    }
}

// Music's tab items play a Material ink ripple on tap, which clashes with
// the glass tab bar's own highlight.
static IMP OriginalPivotItemLayout;
static void YTMGlassPivotItemLayout(UIView *self, SEL _cmd) {
    if (OriginalPivotItemLayout != NULL) ((void (*)(id, SEL))OriginalPivotItemLayout)(self, _cmd);
    if (!YTMGlassTabBarOwnGlass()) return;
    SEL getter = NSSelectorFromString(@"inkView");
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:self];
    [views addObjectsFromArray:self.subviews];
    for (UIView *view in views) {
        if (![view respondsToSelector:getter]) continue;
        UIView *ink = ((id (*)(id, SEL))objc_msgSend)(view, getter);
        if ([ink isKindOfClass:UIView.class] && !ink.hidden) {
            ink.hidden = YES;
            YTMGlassDebugLog(@"glass", @"tab ink hidden");
        }
    }
}

static IMP OriginalSetupInk;
static void YTMGlassSetupInk(UIView *self, SEL _cmd, id color) {
    if (YTMGlassTabBarOwnGlass()) {
        Class item = NSClassFromString(@"YTPivotBarItemView");
        for (UIView *v = self.superview; v != nil; v = v.superview) {
            if (item != Nil && [v isKindOfClass:item]) {
                YTMGlassDebugLog(@"glass", @"tab ink skipped");
                return;
            }
        }
    }
    ((void (*)(id, SEL, id))OriginalSetupInk)(self, _cmd, color);
}

static BOOL YTMGlassInTabBarWithGlass(UIView *view) {
    if (!YTMGlassTabBarOwnGlass()) return NO;
    Class pivot = NSClassFromString(@"YTPivotBarView");
    for (UIView *v = view.superview; v != nil; v = v.superview) {
        if (pivot != Nil && [v isKindOfClass:pivot]) return YES;
    }
    return NO;
}

static IMP OriginalInkBeganAnimation;
static void YTMGlassInkBeganAnimation(UIView *self, SEL _cmd, CGPoint point, void (^completion)(void)) {
    if (YTMGlassInTabBarWithGlass(self)) {
        if (completion) completion();
        return;
    }
    ((void (*)(id, SEL, CGPoint, id))OriginalInkBeganAnimation)(self, _cmd, point, completion);
}

static IMP OriginalInkBegan;
static void YTMGlassInkBegan(UIView *self, SEL _cmd, CGPoint point, BOOL animated, void (^completion)(void)) {
    if (YTMGlassInTabBarWithGlass(self)) {
        if (completion) completion();
        return;
    }
    ((void (*)(id, SEL, CGPoint, BOOL, id))OriginalInkBegan)(self, _cmd, point, animated, completion);
}

// The ripple is driven by Material touch controllers with their own gesture
// recognizer; don't let it begin inside the glass tab bar.
static IMP OriginalInkShouldBegin, OriginalRippleShouldBegin;
static BOOL YTMGlassTouchControllerInTabBar(id controller, UIGestureRecognizer *gesture) {
    UIView *view = gesture.view;
    if (view == nil) {
        @try { view = [controller valueForKey:@"view"]; } @catch (__unused id e) {}
    }
    if (![view isKindOfClass:UIView.class]) return NO;
    Class pivot = NSClassFromString(@"YTPivotBarView");
    if (pivot != Nil && [view isKindOfClass:pivot]) return YTMGlassTabBarOwnGlass();
    return YTMGlassInTabBarWithGlass(view);
}
static BOOL YTMGlassInkShouldBegin(id self, SEL _cmd, UIGestureRecognizer *gesture) {
    if (YTMGlassTouchControllerInTabBar(self, gesture)) return NO;
    return ((BOOL (*)(id, SEL, id))OriginalInkShouldBegin)(self, _cmd, gesture);
}
static BOOL YTMGlassRippleShouldBegin(id self, SEL _cmd, UIGestureRecognizer *gesture) {
    if (YTMGlassTouchControllerInTabBar(self, gesture)) return NO;
    return ((BOOL (*)(id, SEL, id))OriginalRippleShouldBegin)(self, _cmd, gesture);
}

// The gray circle on tab taps is YouTube's touch feedback view inside each
// tab item; keep it hidden under the glass tab bar.
static IMP OriginalFeedbackLayout, OriginalFeedbackSetHidden;
static void YTMGlassFeedbackLayout(UIView *self, SEL _cmd) {
    if (OriginalFeedbackLayout != NULL) ((void (*)(id, SEL))OriginalFeedbackLayout)(self, _cmd);
    if (YTMGlassInTabBarWithGlass(self) && !self.hidden) {
        ((void (*)(id, SEL, BOOL))OriginalFeedbackSetHidden)(self, @selector(setHidden:), YES);
    }
}
static void YTMGlassFeedbackSetHidden(UIView *self, SEL _cmd, BOOL hidden) {
    if (YTMGlassInTabBarWithGlass(self)) hidden = YES;
    ((void (*)(id, SEL, BOOL))OriginalFeedbackSetHidden)(self, _cmd, hidden);
}

// Pages now run under the glass bar; pad their end so the last row can
// scroll clear of it.
double YTMGlassStickyInsetAdded(void) {
    return YTMGlassTabBarOwnGlass() ? 82.0 : 0.0;
}

static IMP OriginalStickyBottomInset;
static double YTMGlassStickyBottomInset(id self, SEL _cmd) {
    double inset = OriginalStickyBottomInset ? ((double (*)(id, SEL))OriginalStickyBottomInset)(self, _cmd) : 0.0;
    return inset + YTMGlassStickyInsetAdded();
}

// Mini player as a floating glass capsule above the tab bar.
static NSString * const YTMGlassMiniGlassKey = @"YTMGlass.Preference.Glass.MiniPlayer";
static const NSInteger YTMGlassMiniGlassTag = 0x4D474C53;

static BOOL YTMGlassMiniGlassOn(void) {
    return YTMGlassLiquidGlassAvailable() && YTMGlassFeatureEnabled(YTMGlassMiniGlassKey);
}

static IMP OriginalMiniSetBackground;
static void YTMGlassMiniSetBackground(UIView *self, SEL _cmd, UIColor *color) {
    if (YTMGlassMiniGlassOn()) color = UIColor.clearColor;
    ((void (*)(id, SEL, id))OriginalMiniSetBackground)(self, _cmd, color);
}


extern void YTMGlassHideCastIn(UIView *view);

static NSHashTable<UIView *> *YTMGlassMiniRoundedViews(void) {
    static NSHashTable<UIView *> *rounded;
    if (rounded == nil) rounded = [NSHashTable weakObjectsHashTable];
    return rounded;
}

// All visible copies use one aperture in mini-player coordinates. Never
// translate the player, its thumbnail, or a carousel cell independently.
static char YTMGlassApertureKey;
static NSHashTable<UIView *> *YTMGlassClippedArt;

static void YTMGlassReleaseAperture(UIView *view) {
    CAShapeLayer *mask = objc_getAssociatedObject(view, &YTMGlassApertureKey);
    if (!mask) return;
    if (view.layer.mask == mask) view.layer.mask = nil;
    objc_setAssociatedObject(view, &YTMGlassApertureKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [YTMGlassClippedArt removeObject:view];
}

static void YTMGlassClipArtwork(UIView *mini, CGRect aperture, NSArray<UIView *> *copies) {
    if (!YTMGlassClippedArt) YTMGlassClippedArt = [NSHashTable weakObjectsHashTable];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (UIView *old in YTMGlassClippedArt.allObjects)
        if (![copies containsObject:old] || CGRectIsEmpty(aperture)) YTMGlassReleaseAperture(old);
    if (!CGRectIsEmpty(aperture)) for (UIView *v in copies) {
        if (v.window != mini.window) { YTMGlassReleaseAperture(v); continue; }
        CGRect local = [mini convertRect:aperture toView:v];
        if (!CGRectIntersectsRect(v.bounds, local) ||
            CGRectGetHeight(v.bounds) > 64 || CGRectGetWidth(v.bounds) > 64) {
            YTMGlassReleaseAperture(v);
            continue;
        }
        CAShapeLayer *mask = objc_getAssociatedObject(v, &YTMGlassApertureKey);
        if (v.layer.mask && v.layer.mask != mask) continue;
        if (CGRectEqualToRect(local, v.bounds)) {
            YTMGlassReleaseAperture(v);
            v.layer.cornerCurve = kCACornerCurveCircular;
            continue;
        }
        if (!mask) {
            mask = [CAShapeLayer layer];
            mask.fillColor = UIColor.blackColor.CGColor;
            objc_setAssociatedObject(v, &YTMGlassApertureKey, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [YTMGlassClippedArt addObject:v];
        }
        mask.frame = v.bounds;
        local = CGRectOffset(local, -CGRectGetMinX(v.bounds), -CGRectGetMinY(v.bounds));
        mask.path = [UIBezierPath bezierPathWithOvalInRect:local].CGPath;
        if (v.layer.mask != mask) v.layer.mask = mask;
    }
    [CATransaction commit];
}

static void YTMGlassMiniUnroundArtwork(void) {
    for (UIView *v in YTMGlassClippedArt.allObjects) YTMGlassReleaseAperture(v);
    NSHashTable<UIView *> *rounded = YTMGlassMiniRoundedViews();
    if (rounded.count == 0) return;
    YTMGlassDebugLog(@"glass", @"mini artwork unrounded %lu views", (unsigned long)rounded.count);
    for (UIView *v in rounded.allObjects) {
        v.layer.cornerRadius = 0.0;
        v.layer.masksToBounds = NO;
    }
    [rounded removeAllObjects];
}

static __weak UIView *YTMGlassMiniView;

// The mini player doesn't lay out in step with the artwork's animation, so
// the corners follow the player view's own size: off when it grows, and the
// mini player re-rounds them once it has shrunk back.
static IMP OriginalPlayerViewLayout;
static void YTMGlassPlayerViewLayout(UIView *self, SEL _cmd) {
    if (OriginalPlayerViewLayout != NULL) ((void (*)(id, SEL))OriginalPlayerViewLayout)(self, _cmd);
    UIView *mini = YTMGlassMiniView;
    if (mini != nil && YTMGlassMiniGlassOn() && CGRectGetHeight(self.bounds) <= CGRectGetHeight(mini.bounds) &&
        self.layer.cornerRadius < 1.0) {
        SEL playerGetter = NSSelectorFromString(@"playerView");
        if ([mini respondsToSelector:playerGetter] && ((id (*)(id, SEL))objc_msgSend)(mini, playerGetter) == self) {
            YTMGlassDebugLog(@"glass", @"mini artwork shrank, re-rounding");
            [mini setNeedsLayout];
        }
    }
    if (CGRectGetHeight(self.bounds) > 64.0 && [YTMGlassClippedArt containsObject:self])
        YTMGlassMiniUnroundArtwork();
    if (CGRectGetHeight(self.bounds) > 80.0 && [YTMGlassMiniRoundedViews() containsObject:self]) {
        YTMGlassDebugLog(@"glass", @"mini artwork player grew %@", NSStringFromCGRect(self.bounds));
        YTMGlassMiniUnroundArtwork();
    }
}

static char YTMGlassFittedKey, YTMGlassDockHeightKey;

// The native row owns the buttons and their hit areas. Shorten its trailing
// edge by 3pt, keeping the glass itself fixed to the outer container.
void YTMGlassFitMini(UIView *mini, CGFloat width, CGFloat dockHeight) {
    UIView *box = mini.superview;
    // While Music owns the interactive transition, keep the last collapsed
    // geometry. Its intermediate frames are not new mini player targets.
    if (!CGAffineTransformIsIdentity(mini.transform) || CGRectGetHeight(box.bounds) > 100.0) return;
    if (width > 0 && fabs(CGRectGetWidth(box.bounds) - width - 8.0) >= 0.5) return;
    BOOL fitted = width > 0 && box != nil &&
        CGRectGetHeight(mini.bounds) > 0 && CGRectGetHeight(mini.bounds) <= 80.0;
    BOOL previous = objc_getAssociatedObject(mini, &YTMGlassFittedKey) != nil;
    if (!fitted) dockHeight = 0;
    CGFloat oldHeight = [objc_getAssociatedObject(mini, &YTMGlassDockHeightKey) doubleValue];
    if (previous != fitted || fabs(dockHeight - oldHeight) > 0.01) {
        objc_setAssociatedObject(mini, &YTMGlassDockHeightKey, @(dockHeight), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(mini, &YTMGlassFittedKey, fitted ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [mini setNeedsLayout];
    }
    if (!fitted) return;
    CGRect row = mini.frame;
    row.origin.x = CGRectGetMinX(box.bounds);
    row.size.width = CGRectGetWidth(box.bounds) - 3.0;
    if (!CGRectEqualToRect(row, mini.frame)) mini.frame = row;
}

static CGFloat YTMGlassArtworkRadius(UIView *view, BOOL rounded) {
    return rounded ? MIN(CGRectGetWidth(view.bounds), CGRectGetHeight(view.bounds)) * 0.5 : 8.0;
}

static UIVisualEffect *YTMGlassMiniEffect(void) {
    Class effectClass = NSClassFromString(@"UIGlassEffect");
    UIVisualEffect *effect = [effectClass new];
    SEL interactive = NSSelectorFromString(@"setInteractive:");
    if ([effect respondsToSelector:interactive]) ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, interactive, YES);
    return effect;
}

extern void YTMGlassRestoreBarAfterPan(UIView *mini);
static NSUInteger YTMGlassPanGeneration;
static char YTMGlassPanObserverKey;

static void YTMGlassFinishMiniPan(NSUInteger generation, NSInteger retries) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC / 20)), dispatch_get_main_queue(), ^{
        UIView *mini = YTMGlassMiniView;
        if (generation != YTMGlassPanGeneration || !mini.window || !YTMGlassMiniGlassOn()) return;
        UIView *watch = mini.superview;
        Class watchClass = NSClassFromString(@"YTMWatchView");
        while (watch && ![watch isKindOfClass:watchClass]) watch = watch.superview;
        if (!watch) return;
        BOOL expanded = [watch respondsToSelector:@selector(isExpanded)] &&
            ((BOOL (*)(id, SEL))objc_msgSend)(watch, @selector(isExpanded));
        UIView *box = mini.superview;
        CALayer *shown = box.layer.presentationLayer;
        BOOL moving = shown && (fabs(shown.position.y - box.layer.position.y) > 0.5 ||
            fabs(shown.bounds.size.height - box.bounds.size.height) > 0.5 ||
            fabs(shown.opacity - box.layer.opacity) > 0.01);
        if (retries >= 16 || expanded || moving || mini.hidden || box.hidden || CGRectGetHeight(box.bounds) > 100 ||
            mini.alpha < 0.99 || box.alpha < 0.99 || !CGAffineTransformIsIdentity(mini.transform)) {
            if (retries > 0) YTMGlassFinishMiniPan(generation, retries - 1);
            return;
        }
        // A cancelled interactive animation can leave both backdrop effects
        // detached even though their UIVisualEffectViews are still present.
        [UIView performWithoutAnimation:^{
            [box setNeedsLayout];
            [box layoutIfNeeded];
            [mini setNeedsLayout];
            [mini layoutIfNeeded];
            UIVisualEffectView *glass = (UIVisualEffectView *)[mini viewWithTag:YTMGlassMiniGlassTag];
            if ([glass isKindOfClass:UIVisualEffectView.class]) {
                glass.effect = nil;
                glass.effect = YTMGlassMiniEffect();
            }
            YTMGlassRestoreBarAfterPan(mini);
        }];
    });
}

@interface YTMGlassMiniPanObserver : NSObject
@property(nonatomic) NSUInteger generation;
@end

@implementation YTMGlassMiniPanObserver
- (void)observePan:(UIPanGestureRecognizer *)pan {
    UIView *mini = YTMGlassMiniView;
    if (!mini.window || pan.view.window != mini.window) return;
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.generation = 0;
        CGPoint start = [pan locationInView:mini];
        CGPoint delta = [pan translationInView:mini];
        start.x -= delta.x;
        start.y -= delta.y;
        if (!mini.hidden && CGRectContainsPoint(CGRectInset(mini.bounds, -8, -16), start))
            self.generation = ++YTMGlassPanGeneration;
    } else if (self.generation && (pan.state == UIGestureRecognizerStateEnded ||
               pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed)) {
        if (fabs([pan translationInView:pan.view.window].y) > 8.0)
            YTMGlassFinishMiniPan(self.generation, 18);
        self.generation = 0;
    }
}
@end

// Observe Music's recognizers without adding a competing pan or changing delegates.
static void YTMGlassObserveMiniPans(UIView *mini) {
    for (UIView *host = mini; host && host != mini.window; host = host.superview) {
        for (UIGestureRecognizer *gesture in host.gestureRecognizers) {
            if (![gesture isKindOfClass:UIPanGestureRecognizer.class] ||
                objc_getAssociatedObject(gesture, &YTMGlassPanObserverKey)) continue;
            YTMGlassMiniPanObserver *observer = [YTMGlassMiniPanObserver new];
            objc_setAssociatedObject(gesture, &YTMGlassPanObserverKey, observer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [gesture addTarget:observer action:@selector(observePan:)];
        }
    }
}

static IMP OriginalMiniLayout;
static void YTMGlassMiniLayout(UIView *self, SEL _cmd) {
    if (OriginalMiniLayout != NULL) ((void (*)(id, SEL))OriginalMiniLayout)(self, _cmd);
    YTMGlassMiniView = self;
    YTMGlassHideCastIn(self);
    UIVisualEffectView *glass = [self viewWithTag:YTMGlassMiniGlassTag];
    if (!YTMGlassMiniGlassOn()) {
        YTMGlassMiniUnroundArtwork();
        [glass removeFromSuperview];
        return;
    }
    if (self.backgroundColor != nil && ![self.backgroundColor isEqual:UIColor.clearColor]) {
        ((void (*)(id, SEL, id))OriginalMiniSetBackground)(self, @selector(setBackgroundColor:), UIColor.clearColor);
    }
    if (glass == nil) {
        UIVisualEffect *effect = YTMGlassMiniEffect();
        glass = [[UIVisualEffectView alloc] initWithEffect:effect];
        glass.tag = YTMGlassMiniGlassTag;
        glass.userInteractionEnabled = NO;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        glass.clipsToBounds = YES;
        [self insertSubview:glass atIndex:0];
    }
    YTMGlassObserveMiniPans(self);
    glass.hidden = NO;
    glass.alpha = 1.0;
    BOOL fitted = objc_getAssociatedObject(self, &YTMGlassFittedKey) != nil;
    CGRect frame = CGRectInset(self.bounds, 4.0, 1.0);
    if (fitted) frame.size.width += 3.0;
    // Match the artwork and its overlays while the player is collapsed.
    BOOL roundedArt = YTMGlassFeatureEnabled(@"YTMGlass.Preference.Glass.ArtworkCurve");
    SEL playerGetter = NSSelectorFromString(@"playerView");
    UIView *player = [self respondsToSelector:playerGetter] ? ((id (*)(id, SEL))objc_msgSend)(self, playerGetter) : nil;
    CGFloat dockHeight = [objc_getAssociatedObject(self, &YTMGlassDockHeightKey) doubleValue];
    if (fitted && dockHeight > 0) {
        frame.origin.y = CGRectGetMidY(self.bounds) - dockHeight * 0.5;
        frame.size.height = dockHeight;
    }
    NSMutableArray<UIView *> *copies = [NSMutableArray array];
    CGRect aperture = CGRectZero;
    if (fitted && roundedArt && self.window && [player isKindOfClass:UIView.class] &&
        player.window == self.window && CGAffineTransformIsIdentity(self.transform)) {
        CGRect art = [player convertRect:player.bounds toView:self];
        CGFloat size = MIN(CGRectGetWidth(art), CGRectGetHeight(art));
        if (size >= 32 && size <= 60 && fabs(CGRectGetHeight(art) - CGRectGetWidth(art)) <= 2 &&
            fabs(CGRectGetMidY(art) - CGRectGetMidY(self.bounds)) <= 6 &&
            fabs(CGRectGetMidX(art) - CGRectGetMinX(frame) - size * 0.5) <= 20) {
            // Fit the leading end cap around the native image. The trailing
            // edge stays pinned to the controls, including in compact mode.
            CGFloat height = dockHeight > 0 ? dockHeight : MIN(size + 8.0, CGRectGetHeight(self.bounds));
            CGFloat diameter = MIN(size, height - 8.0);
            // Keep the original glass edges whenever the artwork covers the
            // target circle. Otherwise shift only as far as the image requires.
            CGFloat half = diameter * 0.5;
            CGFloat cx = MAX(CGRectGetMinX(art) + half,
                             MIN(CGRectGetMaxX(art) - half, CGRectGetMinX(frame) + height * 0.5));
            CGFloat cy = MAX(CGRectGetMinY(art) + half,
                             MIN(CGRectGetMaxY(art) - half, CGRectGetMidY(self.bounds)));
            CGFloat x = cx - height * 0.5, y = cy - height * 0.5;
            if (x >= 0 && y >= -1 && CGRectGetMaxY(art) <= CGRectGetHeight(self.bounds)) {
                frame = CGRectMake(x, y, CGRectGetMaxX(frame) - x, height);
                aperture = CGRectMake(cx - half, cy - half, diameter, diameter);
                [copies addObject:player];
            }
        }
    }
    CGFloat radius = CGRectGetHeight(frame) / 2.0;
    glass.frame = frame;
    glass.layer.cornerRadius = radius;
    [self sendSubviewToBack:glass];
    // Progress line just inside the capsule's flat bottom edge.
    SEL scrubberGetter = NSSelectorFromString(@"miniPlayerProgressBar");
    UIView *scrubber = [self respondsToSelector:scrubberGetter] ? ((id (*)(id, SEL))objc_msgSend)(self, scrubberGetter) : nil;
    if ([scrubber isKindOfClass:UIView.class]) {
        scrubber.frame = CGRectMake(CGRectGetMinX(frame) + radius, CGRectGetMaxY(frame) - 5.0,
                                    CGRectGetWidth(frame) - radius * 2.0, 2.0);
        scrubber.layer.cornerRadius = 1.0;
        scrubber.clipsToBounds = YES;
    }
    if ([player isKindOfClass:UIView.class]) {
        BOOL small = CGRectGetHeight(player.bounds) <= CGRectGetHeight(self.bounds);
        player.layer.cornerCurve = kCACornerCurveContinuous;
        player.layer.cornerRadius = small ? YTMGlassArtworkRadius(player, roundedArt) : 0.0;
        player.layer.masksToBounds = small;
        // Music stacks several artwork-sized views here (player, image,
        // overlays), not all inside the player view; round every one while
        // mini and put them back to square when the player opens.
        NSHashTable<UIView *> *rounded = YTMGlassMiniRoundedViews();
        if (small && self.window != nil) {
            CGRect art = [player convertRect:player.bounds toView:self.window];
            CGPoint corner = CGPointMake(CGRectGetMinX(art) + 1.0, CGRectGetMinY(art) + 1.0);
            NSMutableArray *stack = [NSMutableArray arrayWithObject:self.window];
            while (stack.count) {
                UIView *v = stack.lastObject; [stack removeLastObject];
                if (v.hidden || v.alpha < 0.01) continue;
                CGRect r = [v convertRect:v.bounds toView:self.window];
                if (!CGRectContainsPoint(r, corner)) continue;
                if (fabs(CGRectGetWidth(r) - CGRectGetWidth(art)) < 2.0 && fabs(CGRectGetHeight(r) - CGRectGetHeight(art)) < 2.0) {
                    v.layer.cornerCurve = kCACornerCurveContinuous;
                    v.layer.cornerRadius = YTMGlassArtworkRadius(v, roundedArt);
                    v.layer.masksToBounds = YES;
                    [rounded addObject:v];
                    if (![copies containsObject:v] && ([v isDescendantOfView:self] ||
                        [player isDescendantOfView:v] || v.superview == player.superview)) [copies addObject:v];
                }
                [stack addObjectsFromArray:v.subviews];
            }
        } else if (!small) {
            YTMGlassMiniUnroundArtwork();
        }
        YTMGlassDebugLog(@"glass", @"mini artwork %@ small=%d window=%d rounded=%lu", NSStringFromCGRect([player convertRect:player.bounds toView:self]), small, self.window != nil, (unsigned long)rounded.count);
    }
    // The queue carousel's cells draw their own copy of the artwork under the
    // player view; round those too.
    SEL carouselGetter = NSSelectorFromString(@"queueCarouselView");
    UIView *carousel = [self respondsToSelector:carouselGetter] ? ((id (*)(id, SEL))objc_msgSend)(self, carouselGetter) : nil;
    if ([carousel isKindOfClass:UIView.class]) {
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithArray:carousel.subviews];
        while (stack.count) {
            UIView *v = stack.lastObject;
            [stack removeLastObject];
            CGSize size = v.bounds.size;
            if (size.width >= 36.0 && size.width <= 60.0 && fabs(size.width - size.height) < 1.0) {
                v.layer.cornerCurve = kCACornerCurveContinuous;
                v.layer.cornerRadius = YTMGlassArtworkRadius(v, roundedArt);
                v.layer.masksToBounds = YES;
                CGRect cell = [v convertRect:v.bounds toView:self];
                if (CGRectContainsPoint(cell, CGPointMake(CGRectGetMidX(aperture), CGRectGetMidY(aperture))) &&
                    ![copies containsObject:v]) [copies addObject:v];
                continue;
            }
            [stack addObjectsFromArray:v.subviews];
        }
    }
    UIView *thumb = [self respondsToSelector:@selector(thumbnailView)]
        ? ((id (*)(id, SEL))objc_msgSend)(self, @selector(thumbnailView)) : nil;
    if ([thumb isKindOfClass:UIView.class]) {
        thumb.layer.cornerRadius = YTMGlassArtworkRadius(thumb, roundedArt);
        thumb.layer.cornerCurve = kCACornerCurveContinuous;
        thumb.clipsToBounds = YES;
        if (![copies containsObject:thumb]) [copies addObject:thumb];
    }
    YTMGlassClipArtwork(self, aperture, copies);
}

// The view Music puts behind the mini player: no gray fill or gradient while
// it's mini sized. Music recolors it on play/pause and song changes without
// a layout pass, so every color setter goes through here too. It can grow
// into the player's background, so the colors come back when it's big.
static const void *YTMGlassMiniBackdropColorAssociation = &YTMGlassMiniBackdropColorAssociation;
static const void *YTMGlassMiniStripColorAssociation = &YTMGlassMiniStripColorAssociation;
static IMP OriginalGradientSetBackground;

static const void *YTMGlassMiniShadowAssociation = &YTMGlassMiniShadowAssociation;

static void YTMGlassApplyMiniBackdrop(UIView *self) {
    Class mini = NSClassFromString(@"YTMMiniPlayerView");
    BOOL hasMini = NO;
    for (UIView *child in self.subviews) if (mini != Nil && [child isKindOfClass:mini]) hasMini = YES;
    if (!hasMini) return;
    BOOL clear = YTMGlassMiniGlassOn() && CGRectGetHeight(self.bounds) <= 100.0;
    Ivar gradientIvar = class_getInstanceVariable(self.class, "_gradientView");
    UIView *gradient = gradientIvar ? object_getIvar(self, gradientIvar) : nil;
    if ([gradient isKindOfClass:UIView.class]) gradient.hidden = clear;
    if (clear) {
        if (self.backgroundColor != nil && ![self.backgroundColor isEqual:UIColor.clearColor]) {
            objc_setAssociatedObject(self, YTMGlassMiniBackdropColorAssociation, self.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ((void (*)(id, SEL, id))OriginalGradientSetBackground)(self, @selector(setBackgroundColor:), UIColor.clearColor);
            YTMGlassDebugLog(@"glass", @"mini backdrop cleared");
        }
    } else {
        UIColor *saved = objc_getAssociatedObject(self, YTMGlassMiniBackdropColorAssociation);
        if (saved != nil) {
            ((void (*)(id, SEL, id))OriginalGradientSetBackground)(self, @selector(setBackgroundColor:), saved);
            objc_setAssociatedObject(self, YTMGlassMiniBackdropColorAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    // And the dark shadow around it, which showed as a glow around the glass.
    UIView *watch = self.superview;
    NSMutableArray<CALayer *> *shadowed = [NSMutableArray array];
    for (CALayer *layer in watch.layer.sublayers) [shadowed addObject:layer];
    for (UIView *sibling in watch.subviews) if (sibling != self) [shadowed addObject:sibling.layer];
    for (CALayer *layer in shadowed) {
        NSNumber *saved = objc_getAssociatedObject(layer, YTMGlassMiniShadowAssociation);
        if (clear && layer.shadowOpacity > 0.0) {
            objc_setAssociatedObject(layer, YTMGlassMiniShadowAssociation, @(layer.shadowOpacity), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            layer.shadowOpacity = 0.0;
        } else if (!clear && saved != nil) {
            layer.shadowOpacity = saved.floatValue;
            objc_setAssociatedObject(layer, YTMGlassMiniShadowAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    // Plus the black strip the watch view keeps right under it.
    for (UIView *sibling in self.superview.subviews) {
        if (sibling == self || sibling.class != UIView.class) continue;
        if (!CGRectEqualToRect(sibling.frame, self.frame) && objc_getAssociatedObject(sibling, YTMGlassMiniStripColorAssociation) == nil) continue;
        if (clear) {
            if (sibling.backgroundColor != nil && ![sibling.backgroundColor isEqual:UIColor.clearColor]) {
                objc_setAssociatedObject(sibling, YTMGlassMiniStripColorAssociation, sibling.backgroundColor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                sibling.backgroundColor = UIColor.clearColor;
                YTMGlassDebugLog(@"glass", @"mini black strip cleared");
            }
        } else {
            UIColor *saved = objc_getAssociatedObject(sibling, YTMGlassMiniStripColorAssociation);
            if (saved != nil) {
                sibling.backgroundColor = saved;
                objc_setAssociatedObject(sibling, YTMGlassMiniStripColorAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }
}

static IMP OriginalGradientLayout;
static void YTMGlassGradientLayout(UIView *self, SEL _cmd) {
    if (OriginalGradientLayout != NULL) ((void (*)(id, SEL))OriginalGradientLayout)(self, _cmd);
    YTMGlassApplyMiniBackdrop(self);
}

static void YTMGlassGradientSetBackground(UIView *self, SEL _cmd, UIColor *color) {
    ((void (*)(id, SEL, id))OriginalGradientSetBackground)(self, _cmd, color);
    if (color != nil && ![color isEqual:UIColor.clearColor]) {
        objc_setAssociatedObject(self, YTMGlassMiniBackdropColorAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    YTMGlassApplyMiniBackdrop(self);
}

static IMP OriginalGradientSetColors;
static void YTMGlassGradientSetColors(UIView *self, SEL _cmd, id colors) {
    ((void (*)(id, SEL, id))OriginalGradientSetColors)(self, _cmd, colors);
    YTMGlassApplyMiniBackdrop(self);
}

static IMP OriginalGradientSetScheme;
static void YTMGlassGradientSetScheme(UIView *self, SEL _cmd, id scheme) {
    ((void (*)(id, SEL, id))OriginalGradientSetScheme)(self, _cmd, scheme);
    YTMGlassApplyMiniBackdrop(self);
}

static IMP OriginalGradientSetFrame;
static void YTMGlassGradientSetFrame(UIView *self, SEL _cmd, CGRect frame) {
    ((void (*)(id, SEL, CGRect))OriginalGradientSetFrame)(self, _cmd, frame);
    YTMGlassApplyMiniBackdrop(self);
}

// YouTube Music has no light mode, but iOS light mode still turned its glass
// (tab bar, mini player, sheets) and YTMGlass's pages light. Keep its windows dark.
static void YTMGlassKeepWindowDark(NSNotification *note) {
    UIWindow *window = note.object;
    if (YTMGlassMusicLightThemeOn()) return;
    if ([window isKindOfClass:UIWindow.class] && window.overrideUserInterfaceStyle != UIUserInterfaceStyleDark)
        window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
}

static IMP YTMGlassAskRenderers[3];
static void YTMGlassInstallAskMusicFilter(NSString *name, NSUInteger index) {
    SEL selector = NSSelectorFromString(@"setAskMusicButtonRenderer:parentResponder:");
    IMP replacement = imp_implementationWithBlock(^(UIView *view, id renderer, id responder) {
        if (YTMGlassFeatureEnabled(YTMGlassHideAskMusicKey)) renderer = nil;
        ((void (*)(id, SEL, id, id))YTMGlassAskRenderers[index])(view, selector, renderer, responder);
    });
    if (!YTMGlassInstallInstanceHook(name, NSStringFromSelector(selector), replacement, &YTMGlassAskRenderers[index]))
        imp_removeBlock(replacement);
}

void YTMGlassInstallMusicInterfaceHooks(void) {
    YTMGlassInstallAskMusicFilter(@"YTMMiniPlayerView", 0);
    YTMGlassInstallAskMusicFilter(@"YTMPlayerHeaderView", 1);
    YTMGlassInstallAskMusicFilter(@"YTMVideoOverlayView", 2);
    [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeVisibleNotification object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) { YTMGlassKeepWindowDark(note); }];
    [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeKeyNotification object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) { YTMGlassKeepWindowDark(note); }];
    YTMGlassInstallInstanceHook(@"YTMMiniPlayerView", @"setBackgroundColor:",
                              (IMP)YTMGlassMiniSetBackground, &OriginalMiniSetBackground);
    YTMGlassInstallInstanceHook(@"YTMMiniPlayerView", @"layoutSubviews", (IMP)YTMGlassMiniLayout, &OriginalMiniLayout);
    YTMGlassInstallInstanceHook(@"YTPlayerView", @"layoutSubviews",
                              (IMP)YTMGlassPlayerViewLayout, &OriginalPlayerViewLayout);
    YTMGlassInstallInstanceHook(@"YTMGradientBackgroundView", @"layoutSubviews",
                              (IMP)YTMGlassGradientLayout, &OriginalGradientLayout);
    YTMGlassInstallInstanceHook(@"YTMGradientBackgroundView", @"setBackgroundColor:",
                              (IMP)YTMGlassGradientSetBackground, &OriginalGradientSetBackground);
    YTMGlassInstallInstanceHook(@"YTMGradientBackgroundView", @"setGradientBackgroundColors:",
                              (IMP)YTMGlassGradientSetColors, &OriginalGradientSetColors);
    YTMGlassInstallInstanceHook(@"YTMGradientBackgroundView", @"setColorScheme:",
                              (IMP)YTMGlassGradientSetScheme, &OriginalGradientSetScheme);
    YTMGlassInstallInstanceHook(@"YTMGradientBackgroundView", @"setFrame:",
                              (IMP)YTMGlassGradientSetFrame, &OriginalGradientSetFrame);
    YTMGlassInstallInstanceHook(@"YTMPageInsetsProviderImpl", @"additionalStickyBottomInset",
                              (IMP)YTMGlassStickyBottomInset, &OriginalStickyBottomInset);
    YTMGlassInstallInstanceHook(@"YTTouchFeedbackView", @"setHidden:", (IMP)YTMGlassFeedbackSetHidden, &OriginalFeedbackSetHidden);
    YTMGlassInstallInstanceHook(@"YTTouchFeedbackView", @"layoutSubviews", (IMP)YTMGlassFeedbackLayout, &OriginalFeedbackLayout);
    YTMGlassInstallInstanceHook(@"MDCInkTouchController", @"gestureRecognizerShouldBegin:",
                              (IMP)YTMGlassInkShouldBegin, &OriginalInkShouldBegin);
    YTMGlassInstallInstanceHook(@"MDCRippleTouchController", @"gestureRecognizerShouldBegin:",
                              (IMP)YTMGlassRippleShouldBegin, &OriginalRippleShouldBegin);
    YTMGlassInstallInstanceHook(@"MDCInkView", @"startTouchBeganAnimationAtPoint:completion:",
                              (IMP)YTMGlassInkBeganAnimation, &OriginalInkBeganAnimation);
    YTMGlassInstallInstanceHook(@"MDCInkView", @"startTouchBeganAtPoint:animated:withCompletion:",
                              (IMP)YTMGlassInkBegan, &OriginalInkBegan);
    YTMGlassInstallInstanceHook(@"QTMButton", @"setupInkViewWithColor:", (IMP)YTMGlassSetupInk, &OriginalSetupInk);
    YTMGlassInstallInstanceHook(@"YTPivotBarItemView", @"layoutSubviews", (IMP)YTMGlassPivotItemLayout, &OriginalPivotItemLayout);
    YTMGlassInstallInstanceHook(@"YTMContentView", @"layoutSubviews", (IMP)YTMGlassContentLayout, &OriginalContentLayout);
    BOOL history = YTMGlassInstallInstanceHook(@"YTMBaseInnerTubeViewController", @"maybeAddHistoryButton",
                                             (IMP)YTMGlassAddHistory, &OriginalAddHistory);
    history = YTMGlassInstallInstanceHook(@"YTMBaseInnerTubeViewController", @"viewWillLayoutSubviews",
                                        (IMP)YTMGlassInnerTubeLayout, &OriginalInnerTubeLayout) && history;
    YTMGlassInstallInstanceHook(@"YTMBrowseResponseViewController",
        @"maybeRegisterTooltipForHistoryOnHeaderHistoryButton:", (IMP)YTMGlassHeaderHistory, &OriginalHeaderHistory);
    YTMGlassInstallInstanceHook(@"YTMNavigationBarView", @"addRightButton:", (IMP)YTMGlassAddRight, &OriginalAddRight);
    YTMGlassInstallInstanceHook(@"YTMNavigationBarView", @"resetRightButtons", (IMP)YTMGlassResetRight, &OriginalResetRight);
    BOOL route = YTMGlassInstallInstanceHook(@"MDXPlaybackRouteButtonController",
        @"registerPlaybackRouteButton:withColor:responder:", (IMP)YTMGlassRegisterRoute, &OriginalRegisterRoute);
    BOOL newRoute = YTMGlassInstallInstanceHook(@"MDXPlaybackRouteButtonController",
        @"newRegisteredPlaybackRouteButtonWithColor:responder:", (IMP)YTMGlassNewRoute, &OriginalNewRoute);
    YTMGlassInstallInstanceHook(@"YTMChipCloudView", @"sizeThatFits:",
                              (IMP)YTMGlassChipSize, &YTMGlassOriginalChipSize);
    YTMGlassInstallInstanceHook(@"YTMChipCloudView", @"intrinsicContentSize",
                              (IMP)YTMGlassChipIntrinsic, &YTMGlassOriginalChipIntrinsic);
    BOOL chips = YTMGlassInstallInstanceHook(@"YTMChipCloudView", @"layoutSubviews",
                                           (IMP)YTMGlassChipsLayout, &OriginalChipsLayout) &&
        YTMGlassInstallInstanceHook(@"YTMChipCloudView", @"setEntry:",
                                  (IMP)YTMGlassSetChipsEntry, &OriginalSetChipsEntry);
    BOOL promo = YTMGlassInstallInstanceHook(@"YTMNavigationDrawerPromoView", @"loadModel:",
                                           (IMP)YTMGlassPromoLoad, &OriginalPromoLoad);
    YTMGlassDownloadLog(@"music", @"interface hooks history=%d route=%d/%d chips=%d promo=%d",
                      history, route, newRoute, chips, promo);
}
