#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static IMP OriginalTopMoveToWindow;
static IMP OriginalTopMoveToSuperview;
static IMP OriginalTopLayout;
static IMP OriginalTopPointInside;
static IMP OriginalTopDidAddSubview;
static IMP OriginalTopSetFrame;
static IMP OriginalHeaderLayout;
static IMP OriginalMultiSearchLayout;
static IMP OriginalSettingsLayout;
static IMP OriginalSetHidesShared;
static IMP OriginalSetLeftItems;
static IMP OriginalSetRightItems;
static IMP OriginalSetLeftItem;
static IMP OriginalSetRightItem;
static IMP OriginalMultiSearchMoveToWindow;
static IMP OriginalHeaderMoveToWindow;

static const void *YTMGlassTopGlassAssociation = &YTMGlassTopGlassAssociation;
static const void *YTMGlassSearchBoxGlassAssociation = &YTMGlassSearchBoxGlassAssociation;
static const void *YTMGlassSearchBarGlassAssociation = &YTMGlassSearchBarGlassAssociation;
static const void *YTMGlassSearchBackGlassAssociation = &YTMGlassSearchBackGlassAssociation;
static const void *YTMGlassHeaderGlassAssociation = &YTMGlassHeaderGlassAssociation;
static const void *YTMGlassHeaderTouchedAssociation = &YTMGlassHeaderTouchedAssociation;
static const void *YTMGlassSettingsTouchedAssociation = &YTMGlassSettingsTouchedAssociation;
static const void *YTMGlassPillGlassAssociation = &YTMGlassPillGlassAssociation;
static const void *YTMGlassLeftGlassAssociation = &YTMGlassLeftGlassAssociation;
static const void *YTMGlassWrapGlassAssociation = &YTMGlassWrapGlassAssociation;
static const void *YTMGlassSideGlassAssociation = &YTMGlassSideGlassAssociation;
static const void *YTMGlassSideButtonsAssociation = &YTMGlassSideButtonsAssociation;




static BOOL YTMGlassGlassChromeEnabled(void) {
    return YTMGlassLiquidGlassAvailable() && YTMGlassFeatureEnabled(@"YTMGlass.Preference.Glass.TopBar");
}

static UIVisualEffectView *YTMGlassChromeGlass(UIView *owner, const void *key) {
    UIVisualEffectView *glass = objc_getAssociatedObject(owner, key);
    if (glass != nil) return glass;
    Class effectClass = NSClassFromString(@"UIGlassEffect");
    SEL styleSelector = NSSelectorFromString(@"effectWithStyle:");
    UIVisualEffect *effect = [effectClass respondsToSelector:styleSelector]
        ? ((id (*)(id, SEL, NSInteger))objc_msgSend)(effectClass, styleSelector, 0)
        : [effectClass new];
    glass = [[UIVisualEffectView alloc] initWithEffect:effect];
    glass.userInteractionEnabled = NO;
    glass.backgroundColor = UIColor.clearColor;
    glass.clipsToBounds = YES;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    objc_setAssociatedObject(owner, key, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return glass;
}

static const void *YTMGlassTouchesMovedAssociation = &YTMGlassTouchesMovedAssociation;


static void YTMGlassRemoveChromeGlass(UIView *owner, const void *key) {
    UIVisualEffectView *glass = objc_getAssociatedObject(owner, key);
    [glass removeFromSuperview];
}

static void YTMGlassPlaceBehind(UIVisualEffectView *glass, UIView *view, CGRect frame) {
    UIView *host = view.superview;
    if (host == nil) return;
    if (glass.superview != host) {
        [glass removeFromSuperview];
        [host insertSubview:glass belowSubview:view];
    } else {
        NSUInteger glassIndex = [host.subviews indexOfObjectIdenticalTo:glass];
        NSUInteger viewIndex = [host.subviews indexOfObjectIdenticalTo:view];
        if (glassIndex == NSNotFound || viewIndex == NSNotFound || glassIndex + 1 != viewIndex) {
            [host insertSubview:glass belowSubview:view];
        }
    }
    glass.frame = frame;
    glass.layer.cornerRadius = MIN(CGRectGetHeight(frame) * 0.5, 24.0);
}

static void YTMGlassCollectControls(UIView *view, NSMutableArray<UIView *> *controls) {
    for (UIView *subview in view.subviews) {
        if (subview.hidden || subview.alpha <= 0.01 || CGRectIsEmpty(subview.bounds)) continue;
        if ([subview isKindOfClass:UIControl.class]) {
            [controls addObject:subview];
            continue;
        }
        YTMGlassCollectControls(subview, controls);
    }
}

@interface YTMGlassTapProbe : NSObject
+ (instancetype)shared;
@end

@implementation YTMGlassTapProbe
+ (instancetype)shared {
    static YTMGlassTapProbe *probe;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ probe = [YTMGlassTapProbe new]; });
    return probe;
}
- (void)forward:(UITapGestureRecognizer *)recognizer {
    UIView *glass = recognizer.view;
    UIControl *control = (UIControl *)glass.superview;
    if (![control isKindOfClass:UIControl.class] || !control.enabled) {
        return;
    }
    [control sendActionsForControlEvents:UIControlEventTouchUpInside];
}

@end

static BOOL YTMGlassNativeButtons(void) {
    id value = YTMGlassPreferenceObject(@"YTMGlass.Preference.Glass.NativeButtons");
    return value == nil || [value boolValue];
}

static void YTMGlassRestoreButtonsForKey(UIView *container, const void *key) {
    UIVisualEffectView *glass = objc_getAssociatedObject(container, key);
    if (glass.superview != container) return;
    for (UIView *subview in glass.contentView.subviews.copy) {
        // YTMGlass's copy only lives in the glass; the original shows again.
        if (subview.tag == 0x59544B51) {
            [subview removeFromSuperview];
            continue;
        }
        [container addSubview:subview];
    }
}

static void YTMGlassRestoreButtons(UIView *container) {
    YTMGlassRestoreButtonsForKey(container, YTMGlassTopGlassAssociation);
}

static void YTMGlassQuietButtonsIn(UIView *view);

static CGFloat YTMGlassResultsSearchHeight(UIView *container) {
    UIView *header = container.superview;
    while (header != nil && ![NSStringFromClass(header.class) isEqualToString:@"YTHeaderView"]) header = header.superview;
    if (header == nil) return 0.0;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:header];
    NSUInteger visited = 0;
    while (queue.count != 0 && visited < 200) {
        UIView *node = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;
        if ([NSStringFromClass(node.class) isEqualToString:@"YTSearchBarView"]) {
            return node.hidden || node.window == nil ? 0.0 : CGRectGetHeight(node.bounds);
        }
        [queue addObjectsFromArray:node.subviews];
    }
    return 0.0;
}

// YTMGlass's own top bar button (the playlist download) lives next to
// YouTube's row; the row's glass pill stretches over it so they share one pill.
static UIView *YTMGlassTopGlassCompanion(UIView *container) {
    for (UIView *sibling in container.superview.subviews) {
        if (sibling == container || sibling.hidden || sibling.alpha <= 0.01) continue;
        if (sibling.tag == 0x59544B50 || [sibling viewWithTag:0x59544B50] != nil) return sibling;
    }
    return nil;
}

// YouTube's buttons sit inside the glass, so they stretch and move with it.
// YTMGlass's button belongs to another bar, so a copy of it goes inside the
// glass and the original stays as an invisible placeholder for the layout.
static const void *YTMGlassCompanionMirrorAssociation = &YTMGlassCompanionMirrorAssociation;

static void YTMGlassMirrorCompanion(UIView *companion, UIVisualEffectView *glass) {
    UIButton *source = companion.tag == 0x59544B50 && [companion isKindOfClass:UIButton.class]
        ? (UIButton *)companion : (UIButton *)[companion viewWithTag:0x59544B50];
    if (![source isKindOfClass:UIButton.class]) return;
    UIButton *mirror = objc_getAssociatedObject(companion, YTMGlassCompanionMirrorAssociation);
    if (mirror == nil) {
        mirror = [UIButton buttonWithType:UIButtonTypeSystem];
        mirror.tag = 0x59544B51;
        for (id target in source.allTargets) {
            for (NSString *action in [source actionsForTarget:target
                                              forControlEvent:UIControlEventTouchUpInside]) {
                [mirror addTarget:target action:NSSelectorFromString(action)
                 forControlEvents:UIControlEventTouchUpInside];
            }
        }
        objc_setAssociatedObject(companion, YTMGlassCompanionMirrorAssociation, mirror,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    mirror.accessibilityLabel = source.accessibilityLabel;
    mirror.tintColor = source.tintColor;
    [mirror setImage:[source imageForState:UIControlStateNormal] forState:UIControlStateNormal];
    if (mirror.superview != glass.contentView) [glass.contentView addSubview:mirror];
    mirror.frame = [companion convertRect:companion.bounds toView:glass.contentView];
    source.alpha = 0.0;
    companion.userInteractionEnabled = NO;
    source.userInteractionEnabled = NO;
}

static void YTMGlassApplyNativeGlass(UIView *container, const void *key) {
    UIVisualEffectView *glass = YTMGlassChromeGlass(container, key);
    if (glass.superview != container) {
        [glass removeFromSuperview];
        UIVisualEffect *effect = glass.effect;
        SEL interactive = NSSelectorFromString(@"setInteractive:");
        if ([effect respondsToSelector:interactive]) {
            UIVisualEffect *copy = [effect copy];
            ((void (*)(id, SEL, BOOL))objc_msgSend)(copy, interactive, YES);
            glass.effect = copy;
        }
        [container insertSubview:glass atIndex:0];
    }
    glass.userInteractionEnabled = YES;
    glass.clipsToBounds = NO;
    CGRect target = container.bounds;
    CGFloat compact = YTMGlassResultsSearchHeight(container);
    if (compact > 20.0 && compact < CGRectGetHeight(target) - 1.0) {
        CGFloat inset = (CGRectGetHeight(target) - compact) * 0.5;
        target = CGRectInset(target, inset, inset);
    }
    UIView *companion = key == YTMGlassTopGlassAssociation ? YTMGlassTopGlassCompanion(container) : nil;
    if (companion != nil) {
        CGRect extra = [companion convertRect:companion.bounds toView:container];
        CGFloat minX = MIN(CGRectGetMinX(target), CGRectGetMinX(extra));
        CGFloat maxX = MAX(CGRectGetMaxX(target), CGRectGetMaxX(extra));
        target = CGRectMake(minX, CGRectGetMinY(target), maxX - minX, CGRectGetHeight(target));
    }
    for (UIView *subview in container.subviews.copy) {
        if (subview == glass) continue;
        CGRect frame = subview.frame;
        [glass.contentView addSubview:subview];
        subview.frame = frame;
    }
    glass.frame = target;
    glass.layer.cornerRadius = CGRectGetHeight(target) * 0.5;
    CGRect content = glass.contentView.bounds;
    if (!CGPointEqualToPoint(content.origin, target.origin)) {
        content.origin = target.origin;
        glass.contentView.bounds = content;
    }
    CGFloat rowHeight = CGRectGetHeight(container.bounds);
    for (UIView *subview in glass.contentView.subviews) {
        CGRect frame = subview.frame;
        CGFloat centeredY = (rowHeight - CGRectGetHeight(frame)) * 0.5;
        if (CGRectGetHeight(frame) < rowHeight && fabs(CGRectGetMinY(frame) - centeredY) > 0.5) {
            frame.origin.y = centeredY;
            subview.frame = frame;
        }
    }
    container.backgroundColor = UIColor.clearColor;
    if (companion != nil) YTMGlassMirrorCompanion(companion, glass);
    YTMGlassQuietButtonsIn(glass.contentView);
}

static void YTMGlassApplyNativeTopGlass(UIView *container) {
    YTMGlassApplyNativeGlass(container, YTMGlassTopGlassAssociation);
}

UIView *YTMGlassMakeSettingsGlass(void) {
    if (!YTMGlassLiquidGlassAvailable() || !YTMGlassTabBarOwnGlass()) return nil;
    Class effectClass = NSClassFromString(@"UIGlassEffect");
    SEL styleSelector = NSSelectorFromString(@"effectWithStyle:");
    UIVisualEffect *effect = [effectClass respondsToSelector:styleSelector]
        ? ((id (*)(id, SEL, NSInteger))objc_msgSend)(effectClass, styleSelector, 0)
        : [effectClass new];
    UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:effect];
    glass.userInteractionEnabled = NO;
    glass.clipsToBounds = YES;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    return glass;
}

void YTMGlassApplyTopNavigationGlass(UIView *container) {
    if (!YTMGlassGlassChromeEnabled() || container.window == nil || container.superview == nil ||
        CGRectIsEmpty(container.bounds)) {
        YTMGlassRestoreButtons(container);
        YTMGlassRemoveChromeGlass(container, YTMGlassTopGlassAssociation);
        return;
    }
    NSMutableArray<UIView *> *controls = [NSMutableArray array];
    YTMGlassCollectControls(container, controls);
    CGRect area = controls.count != 0 ? container.bounds : CGRectNull;
    if (CGRectIsNull(area)) {
        YTMGlassRemoveChromeGlass(container, YTMGlassTopGlassAssociation);
        return;
    }
    if (YTMGlassNativeButtons()) {
        YTMGlassApplyNativeTopGlass(container);
        return;
    }
    area = CGRectInset(area, -6.0, -4.0);
    area = CGRectIntersection(area, container.bounds);
    CGFloat height = MAX(44.0, CGRectGetHeight(area));
    CGFloat width = MAX(height, CGRectGetWidth(area));
    CGRect local = CGRectMake(CGRectGetMidX(area) - width * 0.5, CGRectGetMidY(area) - height * 0.5,
                              width, height);
    UIVisualEffectView *glass = YTMGlassChromeGlass(container, YTMGlassTopGlassAssociation);
    if (CGAffineTransformIsIdentity(glass.transform)) {
        YTMGlassPlaceBehind(glass, container, [container convertRect:local toView:container.superview]);
    }
    UIView *screen = container.superview;
    while (screen != nil && ![screen.nextResponder isKindOfClass:UIViewController.class]) screen = screen.superview;
    container.backgroundColor = UIColor.clearColor;
}












static void YTMGlassPlaceCircle(UIView *owner, const void *key, UIView *button, UIView *host) {
    UIVisualEffectView *glass = YTMGlassChromeGlass(owner, key);
    if (glass.superview != host) {
        [glass removeFromSuperview];
        UIView *branch = button;
        while (branch.superview != nil && branch.superview != host) branch = branch.superview;
        if (branch.superview == host) [host insertSubview:glass belowSubview:branch];
        else [host insertSubview:glass atIndex:0];
    }
    CGRect buttonFrame = [button convertRect:button.bounds toView:host];
    CGFloat side = 36.0;
    CGRect frame = CGRectMake(CGRectGetMidX(buttonFrame) - side * 0.5,
                              CGRectGetMidY(buttonFrame) - side * 0.5, side, side);
    if (host == owner) {
        CGRect safe = UIEdgeInsetsInsetRect(host.bounds, host.safeAreaInsets);
        if (!CGRectIsEmpty(safe) && CGRectGetMinY(frame) < CGRectGetMinY(safe)) {
            frame.origin.y = CGRectGetMinY(safe);
        }
    }
    glass.hidden = NO;
    if (CGAffineTransformIsIdentity(glass.transform)) {
        glass.frame = frame;
        glass.layer.cornerRadius = side * 0.5;
    }
    if (button.superview == host) [host insertSubview:glass belowSubview:button];
}




static BOOL YTMGlassButtonHasContent(UIButton *button) {
    if (button.hidden || button.alpha <= 0.01) return NO;
    if (button.currentImage != nil || button.currentTitle.length != 0 || button.currentBackgroundImage != nil) {
        return YES;
    }
    for (UIView *subview in button.subviews) {
        if (subview.hidden || subview.alpha <= 0.01 || CGRectIsEmpty(subview.bounds)) continue;
        if ([subview isKindOfClass:UIImageView.class]) {
            if (((UIImageView *)subview).image != nil) return YES;
            continue;
        }
        if ([subview isKindOfClass:UILabel.class]) {
            if (((UILabel *)subview).text.length != 0) return YES;
            continue;
        }
        return YES;
    }
    return NO;
}

static void YTMGlassCollectHeaderButtons(UIView *view, NSMutableArray<UIButton *> *buttons) {
    for (UIView *subview in view.subviews) {
        if (subview.hidden || subview.alpha <= 0.01 || CGRectIsEmpty(subview.bounds)) continue;
        CGSize size = subview.bounds.size;
        if ([subview isKindOfClass:UIButton.class] && size.width <= 64.0 && size.height <= 64.0 &&
            YTMGlassButtonHasContent((UIButton *)subview)) {
            [buttons addObject:(UIButton *)subview];
            continue;
        }
        YTMGlassCollectHeaderButtons(subview, buttons);
    }
}

static void YTMGlassUpdateHeader(UIView *header) {
    UIVisualEffectView *existing = objc_getAssociatedObject(header, YTMGlassHeaderGlassAssociation);
    if (!YTMGlassGlassChromeEnabled() || header.window == nil || CGRectIsEmpty(header.bounds)) {
        if (objc_getAssociatedObject(header, YTMGlassHeaderTouchedAssociation) == nil) return;
        objc_setAssociatedObject(header, YTMGlassHeaderTouchedAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [existing removeFromSuperview];
        NSMutableArray<UIView *> *rows = [NSMutableArray array];
        NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:header];
        while (queue.count != 0) {
            UIView *node = queue.firstObject;
            [queue removeObjectAtIndex:0];
            if ([NSStringFromClass(node.class) isEqualToString:@"YTLeftNavigationButtons"]) [rows addObject:node];
            else [queue addObjectsFromArray:node.subviews];
        }
        for (UIView *row in rows) {
            YTMGlassRestoreButtonsForKey(row, YTMGlassLeftGlassAssociation);
            YTMGlassRemoveChromeGlass(row, YTMGlassLeftGlassAssociation);
        }
        return;
    }
    objc_setAssociatedObject(header, YTMGlassHeaderTouchedAssociation, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSMutableArray<UIButton *> *buttons = [NSMutableArray array];
    YTMGlassCollectHeaderButtons(header, buttons);
    CGFloat width = CGRectGetWidth(header.bounds);
    UIButton *best = nil;
    CGFloat bestMinX = CGFLOAT_MAX;
    for (UIButton *button in buttons) {
        CGRect frame = [header convertRect:button.bounds fromView:button];
        if (CGRectGetMidX(frame) >= width * 0.5 || CGRectGetMinX(frame) > width * 0.28) continue;
        if (CGRectGetMinX(frame) < bestMinX) {
            bestMinX = CGRectGetMinX(frame);
            best = button;
        }
    }
    if (best == nil) {
        existing.hidden = YES;
        return;
    }
    UIView *row = best.superview;
    while (row != nil && row != header && ![NSStringFromClass(row.class) isEqualToString:@"YTLeftNavigationButtons"]) {
        row = row.superview;
    }
    if (YTMGlassNativeButtons() && row != nil && row != header) {
        [existing removeFromSuperview];
        YTMGlassApplyNativeGlass(row, YTMGlassLeftGlassAssociation);
        return;
    }
    YTMGlassPlaceCircle(header, YTMGlassHeaderGlassAssociation, best, header);
}

static void YTMGlassHeaderLayout(UIView *receiver, SEL selector) {
    if (OriginalHeaderLayout != NULL) ((void (*)(id, SEL))OriginalHeaderLayout)(receiver, selector);
    YTMGlassUpdateHeader(receiver);
}

static void YTMGlassHeaderMoveToWindow(UIView *receiver, SEL selector) {
    if (OriginalHeaderMoveToWindow != NULL) ((void (*)(id, SEL))OriginalHeaderMoveToWindow)(receiver, selector);
    if (receiver.window != nil) {
        dispatch_async(dispatch_get_main_queue(), ^{ YTMGlassUpdateHeader(receiver); });
    }
}

static const void *YTMGlassInsideGlassAssociation = &YTMGlassInsideGlassAssociation;
static const void *YTMGlassMirrorAssociation = &YTMGlassMirrorAssociation;
static const void *YTMGlassMirroredIconAssociation = &YTMGlassMirroredIconAssociation;

static UIImageView *YTMGlassFindIcon(UIView *view, UIView *skip) {
    for (UIView *subview in view.subviews) {
        if (subview == skip || subview.hidden) continue;
        if ([subview isKindOfClass:UIImageView.class] && ((UIImageView *)subview).image != nil &&
            !CGRectIsEmpty(subview.bounds)) {
            return (UIImageView *)subview;
        }
        UIImageView *found = YTMGlassFindIcon(subview, skip);
        if (found != nil) return found;
    }
    return nil;
}

static BOOL YTMGlassMirrorIcon(UIView *button, UIVisualEffectView *glass) {
    UIImageView *icon = objc_getAssociatedObject(button, YTMGlassMirroredIconAssociation);
    if (icon == nil || icon.superview == nil || ![icon isDescendantOfView:button]) {
        icon = YTMGlassFindIcon(button, glass);
        objc_setAssociatedObject(button, YTMGlassMirroredIconAssociation, icon, OBJC_ASSOCIATION_ASSIGN);
    }
    UIImageView *mirror = objc_getAssociatedObject(button, YTMGlassMirrorAssociation);
    if (icon == nil) {
        [mirror removeFromSuperview];
        return NO;
    }
    if (mirror == nil) {
        mirror = [UIImageView new];
        mirror.userInteractionEnabled = NO;
        objc_setAssociatedObject(button, YTMGlassMirrorAssociation, mirror, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (mirror.superview != glass.contentView) [glass.contentView addSubview:mirror];
    mirror.image = icon.image;
    mirror.tintColor = icon.tintColor;
    mirror.contentMode = icon.contentMode;
    mirror.frame = [icon convertRect:icon.bounds toView:glass.contentView];
    icon.alpha = 0.0;
    return YES;
}

static const void *YTMGlassQuietButtonAssociation = &YTMGlassQuietButtonAssociation;
static IMP OriginalQTMSetBackground;
static IMP OriginalQTMTouchesBegan;

static BOOL YTMGlassButtonIsQuiet(UIView *button) {
    return YTMGlassGlassChromeEnabled() && objc_getAssociatedObject(button, YTMGlassQuietButtonAssociation) != nil;
}

static void YTMGlassHideButtonFeedback(UIView *button) {
    for (NSString *key in @[@"_touchFeedbackView", @"_inkView", @"_hitTargetBorderView"]) {
        id view = nil;
        @try { view = [button valueForKey:key]; } @catch (__unused NSException *exception) {}
        if ([view isKindOfClass:UIView.class]) {
            ((UIView *)view).hidden = YES;
            ((UIView *)view).alpha = 0.0;
        }
    }
}

static void YTMGlassQuietSystemButton(UIView *button) {
    if (![button isKindOfClass:UIButton.class]) return;
    for (UIView *subview in button.subviews) {
        if (![NSStringFromClass(subview.class) isEqualToString:@"_UISystemBackgroundView"]) continue;
        subview.hidden = NO;
        subview.alpha = 1.0;
        for (UIView *fill in subview.subviews) {
            CGFloat alpha = fill.backgroundColor != nil ? CGColorGetAlpha(fill.backgroundColor.CGColor) : 0.0;
            if (alpha > 0.0 || fill.layer.borderWidth > 0.0) fill.alpha = 0.0;
        }
    }
}

static void YTMGlassQuietButton(UIView *button) {
    static Class qtmClass;
    if (qtmClass == Nil) qtmClass = NSClassFromString(@"YTLightweightQTMButton");
    YTMGlassQuietSystemButton(button);
    if (qtmClass == Nil || ![button isKindOfClass:qtmClass]) return;
    objc_setAssociatedObject(button, YTMGlassQuietButtonAssociation, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassHideButtonFeedback(button);
    SEL enabled = NSSelectorFromString(@"setEnabledBackgroundColor:");
    if ([button respondsToSelector:enabled]) {
        ((void (*)(id, SEL, id))objc_msgSend)(button, enabled, UIColor.clearColor);
    }
    button.backgroundColor = UIColor.clearColor;
    button.layer.backgroundColor = UIColor.clearColor.CGColor;
}

static void YTMGlassQuietButtonsIn(UIView *view) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:UIButton.class]) YTMGlassQuietButton(subview);
        YTMGlassQuietButtonsIn(subview);
    }
}

static void YTMGlassQTMSetBackground(UIView *receiver, SEL selector, UIColor *color) {
    if (YTMGlassButtonIsQuiet(receiver)) color = UIColor.clearColor;
    if (OriginalQTMSetBackground != NULL) ((void (*)(id, SEL, id))OriginalQTMSetBackground)(receiver, selector, color);
}

static void YTMGlassQTMTouchesBegan(UIView *receiver, SEL selector, NSSet *touches, UIEvent *event) {
    if (OriginalQTMTouchesBegan != NULL) {
        ((void (*)(id, SEL, id, id))OriginalQTMTouchesBegan)(receiver, selector, touches, event);
    }
    if (YTMGlassButtonIsQuiet(receiver)) YTMGlassHideButtonFeedback(receiver);
}

static BOOL YTMGlassInsideGlassView(UIView *view, UIView *stop) {
    for (UIView *current = view.superview; current != nil && current != stop; current = current.superview) {
        if ([current isKindOfClass:UIVisualEffectView.class]) return YES;
    }
    return NO;
}

static void YTMGlassGlassInsideButton(UIView *button, CGFloat side) {
    YTMGlassQuietButton(button);
    if ([button.superview isKindOfClass:NSClassFromString(@"_UIVisualEffectContentView")]) {
        return;
    }
    UIVisualEffectView *glass = objc_getAssociatedObject(button, YTMGlassInsideGlassAssociation);
    if (glass == nil) {
        glass = YTMGlassChromeGlass(button, YTMGlassInsideGlassAssociation);
        UIVisualEffect *effect = glass.effect;
        SEL interactive = NSSelectorFromString(@"setInteractive:");
        if ([effect respondsToSelector:interactive]) {
            UIVisualEffect *copy = [effect copy];
            ((void (*)(id, SEL, BOOL))objc_msgSend)(copy, interactive, YES);
            glass.effect = copy;
        }
        glass.userInteractionEnabled = YES;
        glass.clipsToBounds = YES;
        if ([button isKindOfClass:UIControl.class]) {
            UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:YTMGlassTapProbe.shared
                                                                                  action:@selector(forward:)];
            tap.cancelsTouchesInView = NO;
            [glass addGestureRecognizer:tap];
        }
    }
    if (glass.superview != button) [button insertSubview:glass atIndex:0];
    else [button sendSubviewToBack:glass];
    CGRect bounds = button.bounds;
    glass.frame = CGRectMake(CGRectGetMidX(bounds) - side * 0.5, CGRectGetMidY(bounds) - side * 0.5, side, side);
    glass.layer.cornerRadius = side * 0.5;
    glass.hidden = NO;
    button.clipsToBounds = NO;
    YTMGlassMirrorIcon(button, glass);
}

static void YTMGlassClearInsideGlass(UIView *button) {
    UIView *glass = objc_getAssociatedObject(button, YTMGlassInsideGlassAssociation);
    [glass removeFromSuperview];
    UIImageView *icon = objc_getAssociatedObject(button, YTMGlassMirroredIconAssociation);
    icon.alpha = 1.0;
}

static void YTMGlassCollectButtons(UIView *view, NSMutableArray<UIView *> *buttons) {
    for (UIView *subview in view.subviews) {
        if (subview.hidden || subview.alpha <= 0.01 || CGRectIsEmpty(subview.bounds)) continue;
        if ([subview isKindOfClass:UIButton.class]) {
            [buttons addObject:subview];
            continue;
        }
        YTMGlassCollectButtons(subview, buttons);
    }
}

static void YTMGlassUpdateMultiSearch(UIView *field) {
    UIView *pill = field.superview;
    UIView *strip = pill.superview;
    if (pill == nil || strip == nil) return;
    if (!YTMGlassGlassChromeEnabled() || field.window == nil || CGRectIsEmpty(pill.bounds)) {
        YTMGlassRemoveChromeGlass(pill, YTMGlassPillGlassAssociation);
        return;
    }
    UIVisualEffectView *glass = YTMGlassChromeGlass(pill, YTMGlassPillGlassAssociation);
    if (glass.superview != pill) [pill insertSubview:glass atIndex:0];
    else [pill sendSubviewToBack:glass];
    glass.frame = pill.bounds;
    glass.layer.cornerRadius = pill.layer.cornerRadius > 0.0 ? pill.layer.cornerRadius : CGRectGetHeight(pill.bounds) * 0.5;
    pill.backgroundColor = UIColor.clearColor;
    pill.layer.backgroundColor = UIColor.clearColor.CGColor;
    CGRect pillFrame = [pill convertRect:pill.bounds toView:strip];
    NSHashTable<UIView *> *known = objc_getAssociatedObject(strip, YTMGlassSideButtonsAssociation);
    for (UIView *button in known) {
        UIView *wrap = objc_getAssociatedObject(button, YTMGlassWrapGlassAssociation);
        if (wrap != nil && !button.hidden && button.alpha > 0.01) wrap.hidden = NO;
    }
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    for (UIView *subview in strip.subviews) {
        if (subview == pill || subview.hidden || subview.alpha <= 0.01) continue;
        if ([subview isKindOfClass:UIButton.class]) [buttons addObject:subview];
        else YTMGlassCollectButtons(subview, buttons);
    }
    NSUInteger rightSide = 0;
    for (UIView *button in buttons) {
        CGRect frame = [button convertRect:button.bounds toView:strip];
        if (CGRectGetMinX(frame) >= CGRectGetMaxX(pillFrame) - 2.0 && CGRectGetWidth(frame) <= 64.0) rightSide++;
    }
    NSHashTable<UIView *> *previous = objc_getAssociatedObject(strip, YTMGlassSideButtonsAssociation);
    NSHashTable<UIView *> *current = [NSHashTable weakObjectsHashTable];
    for (UIView *button in buttons) {
        CGRect frame = [button convertRect:button.bounds toView:strip];
        BOOL beside = CGRectGetMaxX(frame) <= CGRectGetMinX(pillFrame) + 2.0 ||
            CGRectGetMinX(frame) >= CGRectGetMaxX(pillFrame) - 2.0;
        BOOL small = CGRectGetWidth(frame) <= 64.0 && CGRectGetHeight(frame) <= 64.0;
        if (!beside || !small) continue;
        BOOL grouped = CGRectGetMinX(frame) >= CGRectGetMaxX(pillFrame) - 2.0 && rightSide > 1;
        if (grouped || YTMGlassInsideGlassView(button, strip)) {
            YTMGlassClearInsideGlass(button);
            YTMGlassQuietButton(button);
            continue;
        }
        YTMGlassGlassInsideButton(button, CGRectGetHeight(pillFrame));
        YTMGlassRemoveChromeGlass(button, YTMGlassSideGlassAssociation);
        [current addObject:button];
    }
    for (UIView *button in previous) {
        if ([current containsObject:button]) continue;
        YTMGlassRemoveChromeGlass(button, YTMGlassSideGlassAssociation);
        UIView *wrap = objc_getAssociatedObject(button, YTMGlassWrapGlassAssociation);
        wrap.hidden = YES;
    }
    objc_setAssociatedObject(strip, YTMGlassSideButtonsAssociation, current, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static IMP OriginalSearchBarLayout;

static void YTMGlassSearchBarLayout(UIView *receiver, SEL selector) {
    if (OriginalSearchBarLayout != NULL) ((void (*)(id, SEL))OriginalSearchBarLayout)(receiver, selector);
    if (!YTMGlassGlassChromeEnabled() || CGRectIsEmpty(receiver.bounds)) {
        YTMGlassRemoveChromeGlass(receiver, YTMGlassSearchBarGlassAssociation);
        return;
    }
    UIVisualEffectView *glass = YTMGlassChromeGlass(receiver, YTMGlassSearchBarGlassAssociation);
    if (glass.superview != receiver) [receiver insertSubview:glass atIndex:0];
    else if (receiver.subviews.firstObject != glass) [receiver sendSubviewToBack:glass];
    glass.frame = receiver.bounds;
    glass.layer.cornerRadius = CGRectGetHeight(receiver.bounds) * 0.5;
    receiver.backgroundColor = UIColor.clearColor;
}

static void YTMGlassMultiSearchLayout(UIView *receiver, SEL selector) {
    if (OriginalMultiSearchLayout != NULL) ((void (*)(id, SEL))OriginalMultiSearchLayout)(receiver, selector);
    YTMGlassUpdateMultiSearch(receiver);
}

static void YTMGlassMultiSearchMoveToWindow(UIView *receiver, SEL selector) {
    if (OriginalMultiSearchMoveToWindow != NULL) {
        ((void (*)(id, SEL))OriginalMultiSearchMoveToWindow)(receiver, selector);
    }
    dispatch_async(dispatch_get_main_queue(), ^{ YTMGlassUpdateMultiSearch(receiver); });
}

static void YTMGlassCollectTopButtons(UIView *view, UIView *window, NSMutableArray<UIView *> *buttons) {
    for (UIView *subview in view.subviews) {
        if (subview.hidden || subview.alpha <= 0.01 || CGRectIsEmpty(subview.bounds)) continue;
        CGRect frame = [subview convertRect:subview.bounds toView:window];
        if (CGRectGetMinY(frame) > 140.0) continue;
        BOOL isButton = [subview isKindOfClass:UIButton.class]
            ? YTMGlassButtonHasContent((UIButton *)subview)
            : ([subview isKindOfClass:UIControl.class] && ![subview isKindOfClass:UITextField.class] &&
               ![subview isKindOfClass:UISearchBar.class] && subview.subviews.count != 0);
        if (isButton && CGRectGetWidth(frame) <= 64.0 && CGRectGetHeight(frame) <= 64.0 &&
            CGRectGetWidth(frame) >= 20.0) {
            [buttons addObject:subview];
            continue;
        }
        YTMGlassCollectTopButtons(subview, window, buttons);
    }
}

static void YTMGlassShareBarItems(UINavigationItem *item) {
    if (item == nil) return;
    NSMutableArray<UIBarButtonItem *> *items = [NSMutableArray array];
    [items addObjectsFromArray:item.leftBarButtonItems ?: @[]];
    [items addObjectsFromArray:item.rightBarButtonItems ?: @[]];
    if (item.backBarButtonItem != nil) [items addObject:item.backBarButtonItem];
    SEL getter = NSSelectorFromString(@"hidesSharedBackground");
    SEL setter = NSSelectorFromString(@"setHidesSharedBackground:");
    BOOL wanted = !YTMGlassGlassChromeEnabled();
    for (UIBarButtonItem *barItem in items) {
        if (![barItem respondsToSelector:getter] || ![barItem respondsToSelector:setter]) continue;
        BOOL before = ((BOOL (*)(id, SEL))objc_msgSend)(barItem, getter);
        if (before != wanted) ((void (*)(id, SEL, BOOL))objc_msgSend)(barItem, setter, wanted);
    }
}

static void YTMGlassUpdateSettingsButtons(UIViewController *controller) {
    UIView *window = controller.view.window;
    if (window == nil) return;
    BOOL enabled = YTMGlassGlassChromeEnabled();
    if (!enabled && objc_getAssociatedObject(controller, YTMGlassSettingsTouchedAssociation) == nil) return;
    objc_setAssociatedObject(controller, YTMGlassSettingsTouchedAssociation, enabled ? @YES : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassShareBarItems(controller.navigationItem);
    UIViewController *top = controller.navigationController.topViewController;
    if (top != nil && top != controller) YTMGlassShareBarItems(top.navigationItem);
    NSMutableArray<UIView *> *roots = [NSMutableArray arrayWithObject:controller.view];
    UINavigationBar *bar = controller.navigationController.navigationBar;
    if (bar != nil && !bar.hidden) [roots addObject:bar];
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    for (UIView *root in roots) YTMGlassCollectTopButtons(root, window, buttons);
    for (UIView *button in buttons) {
        BOOL inBar = bar != nil && [button isDescendantOfView:bar];
        if (enabled && inBar) {
            YTMGlassClearInsideGlass(button);
            YTMGlassQuietButton(button);
        } else if (enabled) {
            YTMGlassGlassInsideButton(button, 36.0);
        } else {
            YTMGlassClearInsideGlass(button);
        }
    }
}

static void YTMGlassSettingsLayout(UIViewController *receiver, SEL selector) {
    if (OriginalSettingsLayout != NULL) ((void (*)(id, SEL))OriginalSettingsLayout)(receiver, selector);
    YTMGlassUpdateSettingsButtons(receiver);
}

static void YTMGlassBarItemSetHidesShared(UIBarButtonItem *receiver, SEL selector, BOOL hides) {
    BOOL applied = YTMGlassGlassChromeEnabled() ? NO : hides;
    if (hides && !applied) {
    }
    if (OriginalSetHidesShared != NULL) ((void (*)(id, SEL, BOOL))OriginalSetHidesShared)(receiver, selector, applied);
}

static void YTMGlassShareItems(NSArray<UIBarButtonItem *> *items) {
    if (!YTMGlassGlassChromeEnabled()) return;
    SEL setter = NSSelectorFromString(@"setHidesSharedBackground:");
    for (UIBarButtonItem *item in items) {
        if ([item respondsToSelector:setter]) ((void (*)(id, SEL, BOOL))objc_msgSend)(item, setter, NO);
    }
}

static void YTMGlassSetLeftItems(UINavigationItem *receiver, SEL selector, NSArray *items, BOOL animated) {
    YTMGlassShareItems(items);
    if (OriginalSetLeftItems != NULL) ((void (*)(id, SEL, id, BOOL))OriginalSetLeftItems)(receiver, selector, items, animated);
}

static void YTMGlassSetRightItems(UINavigationItem *receiver, SEL selector, NSArray *items, BOOL animated) {
    YTMGlassShareItems(items);
    if (OriginalSetRightItems != NULL) ((void (*)(id, SEL, id, BOOL))OriginalSetRightItems)(receiver, selector, items, animated);
}

static void YTMGlassSetLeftItem(UINavigationItem *receiver, SEL selector, UIBarButtonItem *item, BOOL animated) {
    if (item != nil) YTMGlassShareItems(@[item]);
    if (OriginalSetLeftItem != NULL) ((void (*)(id, SEL, id, BOOL))OriginalSetLeftItem)(receiver, selector, item, animated);
}

static void YTMGlassSetRightItem(UINavigationItem *receiver, SEL selector, UIBarButtonItem *item, BOOL animated) {
    if (item != nil) YTMGlassShareItems(@[item]);
    if (OriginalSetRightItem != NULL) ((void (*)(id, SEL, id, BOOL))OriginalSetRightItem)(receiver, selector, item, animated);
}

static void YTMGlassTopRefreshSoon(UIView *container) {
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMGlassApplyTopNavigationGlass(container);
    });
}

static void YTMGlassTopMoveToWindow(UIView *receiver, SEL selector) {
    if (OriginalTopMoveToWindow != NULL) ((void (*)(id, SEL))OriginalTopMoveToWindow)(receiver, selector);
    YTMGlassTopRefreshSoon(receiver);
}

// The row's buttons change after it first shows (coming back to the app,
// YTMGlass's playlist button); the pill is sized again on every layout so it
// never keeps an old size.
static void YTMGlassTopLayout(UIView *receiver, SEL selector) {
    if (selector != NULL && OriginalTopLayout != NULL) {
        ((void (*)(id, SEL))OriginalTopLayout)(receiver, selector);
    }
    static BOOL applying;
    if (receiver == nil || applying || receiver.window == nil) return;
    // Skip when neither the row nor YTMGlass's button beside it moved.
    UIView *companion = YTMGlassTopGlassCompanion(receiver);
    NSString *shape = [NSString stringWithFormat:@"%@|%@|%d",
        NSStringFromCGRect(receiver.bounds),
        companion == nil ? @"" : NSStringFromCGRect([companion convertRect:companion.bounds toView:receiver]),
        YTMGlassGlassChromeEnabled()];
    static const void *shapeKey = &shapeKey;
    if ([objc_getAssociatedObject(receiver, shapeKey) isEqualToString:shape] &&
        objc_getAssociatedObject(receiver, YTMGlassTopGlassAssociation) != nil) {
        return;
    }
    objc_setAssociatedObject(receiver, shapeKey, shape, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    applying = YES;
    YTMGlassApplyTopNavigationGlass(receiver);
    applying = NO;
}

// The glass stretches past the row over YTMGlass's button; touches there have
// to reach the glass and the button copy inside it.
static BOOL YTMGlassTopPointInside(UIView *receiver, SEL selector, CGPoint point, UIEvent *event) {
    BOOL inside = OriginalTopPointInside != NULL
        ? ((BOOL (*)(id, SEL, CGPoint, id))OriginalTopPointInside)(receiver, selector, point, event)
        : NO;
    if (inside) return YES;
    UIView *glass = objc_getAssociatedObject(receiver, YTMGlassTopGlassAssociation);
    return glass.superview == receiver && !glass.hidden && CGRectContainsPoint(glass.frame, point);
}

static void YTMGlassTopLayout(UIView *receiver, SEL selector);

// YouTube adds buttons to the row (the gear on the You tab) and resizes it
// after it first shows, without laying it out again.
static void YTMGlassTopDidAddSubview(UIView *receiver, SEL selector, UIView *subview) {
    if (OriginalTopDidAddSubview != NULL) {
        ((void (*)(id, SEL, id))OriginalTopDidAddSubview)(receiver, selector, subview);
    }
    if ([subview isKindOfClass:UIVisualEffectView.class]) return;
    __weak UIView *weakRow = receiver;
    dispatch_async(dispatch_get_main_queue(), ^{ YTMGlassTopLayout(weakRow, NULL); });
}

static void YTMGlassTopSetFrame(UIView *receiver, SEL selector, CGRect frame) {
    CGSize before = receiver.bounds.size;
    if (OriginalTopSetFrame != NULL) ((void (*)(id, SEL, CGRect))OriginalTopSetFrame)(receiver, selector, frame);
    if (CGSizeEqualToSize(before, receiver.bounds.size)) return;
    __weak UIView *weakRow = receiver;
    dispatch_async(dispatch_get_main_queue(), ^{ YTMGlassTopLayout(weakRow, NULL); });
}

static void YTMGlassTopMoveToSuperview(UIView *receiver, SEL selector) {
    if (OriginalTopMoveToSuperview != NULL) ((void (*)(id, SEL))OriginalTopMoveToSuperview)(receiver, selector);
    YTMGlassTopRefreshSoon(receiver);
}


// Music's own top bar (YTMNavigationBarView): its buttons sit directly in the
// bar. Top Bar Buttons: 0 Off, 1 Grouped (one capsule per side), 2 Individual
// (each button inside its own circle, so both stretch when it's pressed). An
// old YES reads as Grouped.
static IMP OriginalMusicNavLayout;
static const void *YTMGlassMusicNavGlassAssociation = &YTMGlassMusicNavGlassAssociation;

static NSInteger YTMGlassMusicTopGlassMode(void) {
    if (!YTMGlassLiquidGlassAvailable()) return 0;
    id value = YTMGlassPreferenceObject(@"YTMGlass.Preference.Glass.TopBar");
    NSInteger mode = [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : 0;
    return mode == 1 || mode == 2 ? mode : 0;
}

static UIVisualEffectView *YTMGlassMusicNavGlass(NSMutableArray<UIVisualEffectView *> *pool, NSUInteger index) {
    while (pool.count <= index) {
        Class effectClass = NSClassFromString(@"UIGlassEffect");
        SEL styleSelector = NSSelectorFromString(@"effectWithStyle:");
        UIVisualEffect *effect = [effectClass respondsToSelector:styleSelector]
            ? ((id (*)(id, SEL, NSInteger))objc_msgSend)(effectClass, styleSelector, 0)
            : [effectClass new];
        UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:effect];
        glass.userInteractionEnabled = NO;
        glass.clipsToBounds = YES;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        [pool addObject:glass];
    }
    return pool[index];
}

// An explicit path keeps the shadow outside the glass without darkening
// its backdrop. The full-width edge fade is managed independently.
static void YTMGlassNavShadow(UIVisualEffectView *glass) {
    CALayer *layer = glass.layer;
    layer.masksToBounds = NO;
    layer.shadowColor = UIColor.blackColor.CGColor;
    layer.shadowOpacity = glass.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? 0.26f : 0.16f;
    layer.shadowOffset = CGSizeMake(0, 2.0);
    layer.shadowRadius = 6.0;
    layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:glass.bounds
                                                 cornerRadius:layer.cornerRadius].CGPath;
}

static void YTMGlassMusicNavPlace(UIView *bar, UIVisualEffectView *glass, CGRect frame, UIView *below) {
    if (glass.superview != bar || [bar.subviews indexOfObjectIdenticalTo:glass] + 1 != [bar.subviews indexOfObjectIdenticalTo:below]) {
        [bar insertSubview:glass belowSubview:below];
    }
    glass.hidden = NO;
    glass.frame = frame;
    glass.layer.cornerRadius = CGRectGetHeight(frame) * 0.5;
    YTMGlassNavShadow(glass);
}

static const NSInteger YTMGlassMusicNavWrapTag = 0x4D4E4157;

static BOOL YTMGlassIsMusicNavWrap(UIView *view) {
    return view.tag == YTMGlassMusicNavWrapTag && [view isKindOfClass:UIVisualEffectView.class];
}

// Takes a button's own glass away and puts the button back in the bar.
static void YTMGlassMusicNavUnwrap(UIView *bar, UIVisualEffectView *glass) {
    for (UIView *item in glass.contentView.subviews.copy) {
        CGRect frame = item.frame;
        [bar addSubview:item];
        item.frame = frame;
    }
    [glass removeFromSuperview];
}

// A pressed button can stretch past the bar. Under it the header cuts it off,
// and in Library the chip row (a solid view) covers it. So while one is pressed
// the bar goes on top and the header stops clipping; both are put back after,
// since the header needs the clipping when it collapses on scroll.
static const void *YTMGlassMusicNavFreedAssociation = &YTMGlassMusicNavFreedAssociation;
static const void *YTMGlassMusicNavPressAssociation = &YTMGlassMusicNavPressAssociation;

@interface YTMGlassMusicNavPress : NSObject <UIGestureRecognizerDelegate>
@end

@implementation YTMGlassMusicNavPress

+ (instancetype)shared {
    static YTMGlassMusicNavPress *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}

- (void)pressed:(UILongPressGestureRecognizer *)press {
    UIView *bar = press.view.superview;
    if (bar == nil) return;
    if (press.state == UIGestureRecognizerStateBegan) {
        // A new press cancels the restore the last one scheduled.
        objc_setAssociatedObject(bar, YTMGlassMusicNavPressAssociation, [NSObject new], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSMutableArray<UIView *> *freed = objc_getAssociatedObject(bar, YTMGlassMusicNavFreedAssociation);
        if (freed == nil) {
            freed = [NSMutableArray array];
            objc_setAssociatedObject(bar, YTMGlassMusicNavFreedAssociation, freed, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        bar.layer.zPosition = 1.0;
        // The header only, not the page behind it.
        for (UIView *view = bar.superview; view != nil && CGRectGetHeight(view.bounds) < 300.0; view = view.superview) {
            if (!view.clipsToBounds) continue;
            view.clipsToBounds = NO;
            [freed addObject:view];
        }
    } else if (press.state == UIGestureRecognizerStateEnded || press.state == UIGestureRecognizerStateCancelled ||
               press.state == UIGestureRecognizerStateFailed) {
        // Give the glass time to spring back.
        id token = objc_getAssociatedObject(bar, YTMGlassMusicNavPressAssociation);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (objc_getAssociatedObject(bar, YTMGlassMusicNavPressAssociation) != token) return;
            NSMutableArray<UIView *> *freed = objc_getAssociatedObject(bar, YTMGlassMusicNavFreedAssociation);
            for (UIView *view in freed) view.clipsToBounds = YES;
            [freed removeAllObjects];
            bar.layer.zPosition = 0.0;
        });
    }
}

- (BOOL)gestureRecognizer:(__unused UIGestureRecognizer *)gesture
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(__unused UIGestureRecognizer *)other {
    return YES;
}

@end

static void YTMGlassMusicNavWrap(UIView *bar, UIButton *button) {
    UIView *around = button.superview.superview;
    UIVisualEffectView *glass = around.superview == bar && YTMGlassIsMusicNavWrap(around)
        ? (UIVisualEffectView *)around : nil;
    if (glass == nil) {
        Class effectClass = NSClassFromString(@"UIGlassEffect");
        SEL styleSelector = NSSelectorFromString(@"effectWithStyle:");
        UIVisualEffect *effect = [effectClass respondsToSelector:styleSelector]
            ? ((id (*)(id, SEL, NSInteger))objc_msgSend)(effectClass, styleSelector, 0)
            : [effectClass new];
        SEL interactive = NSSelectorFromString(@"setInteractive:");
        if ([effect respondsToSelector:interactive]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, interactive, YES);
        }
        glass = [[UIVisualEffectView alloc] initWithEffect:effect];
        glass.tag = YTMGlassMusicNavWrapTag;
        UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc]
            initWithTarget:YTMGlassMusicNavPress.shared action:@selector(pressed:)];
        press.minimumPressDuration = 0.0;
        press.allowableMovement = CGFLOAT_MAX;
        press.cancelsTouchesInView = NO;
        press.delaysTouchesEnded = NO;
        press.delegate = YTMGlassMusicNavPress.shared;
        [glass addGestureRecognizer:press];
        glass.clipsToBounds = NO;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
    }
    const CGRect b = button.frame;
    if (glass.superview != bar) [bar addSubview:glass];
    if (button.superview != glass.contentView) {
        [glass.contentView addSubview:button];
        button.frame = b;
    }
    const CGFloat height = MIN(MAX(40.0, CGRectGetHeight(b) - 4.0), 44.0);
    const CGFloat width = MAX(height, CGRectGetWidth(b) - 4.0);
    const CGRect frame = CGRectMake(CGRectGetMidX(b) - width * 0.5, CGRectGetMidY(b) - height * 0.5, width, height);
    // Center and bounds, not frame: the glass is scaled while it's pressed.
    const CGPoint center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    if (!CGPointEqualToPoint(glass.center, center)) glass.center = center;
    if (!CGSizeEqualToSize(glass.bounds.size, frame.size)) glass.bounds = CGRectMake(0.0, 0.0, width, height);
    glass.layer.cornerRadius = height * 0.5;
    YTMGlassNavShadow(glass);
    // The inside keeps the bar's coordinates, so Music can keep placing its buttons.
    CGRect content = glass.contentView.bounds;
    if (!CGPointEqualToPoint(content.origin, frame.origin)) {
        content.origin = frame.origin;
        glass.contentView.bounds = content;
    }
}

// The flexible header adds its own scrolled background independently of
// the button glass. Mark only the header that hosts Music's navigation row.
static char YTMGlassNavSurfaceKey, YTMGlassNavShadeKey;
BOOL YTMGlassFloatingNavSurface(UIView *view) {
    return objc_getAssociatedObject(view, &YTMGlassNavSurfaceKey) != nil;
}

static void YTMGlassClearNavSurface(UIView *surface, BOOL enabled) {
    NSArray *saved = objc_getAssociatedObject(surface, &YTMGlassNavSurfaceKey);
    if (enabled) {
        if (!saved) {
            saved = @[surface.backgroundColor ?: UIColor.clearColor, @(surface.opaque),
                      @(surface.layer.shadowOpacity)];
            objc_setAssociatedObject(surface, &YTMGlassNavSurfaceKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        surface.opaque = NO;
        if (surface.backgroundColor && CGColorGetAlpha(surface.backgroundColor.CGColor) > 0)
            surface.backgroundColor = UIColor.clearColor;
        surface.layer.shadowOpacity = 0;
    } else if (saved) {
        objc_setAssociatedObject(surface, &YTMGlassNavSurfaceKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        surface.backgroundColor = saved[0];
        surface.opaque = [saved[1] boolValue];
        surface.layer.shadowOpacity = [saved[2] floatValue];
    }
    for (UIView *child in surface.subviews) {
        if (![child isKindOfClass:NSClassFromString(@"YTMBevelView")]) continue;
        NSNumber *old = objc_getAssociatedObject(child, &YTMGlassNavShadeKey);
        if (enabled) {
            if (!old) objc_setAssociatedObject(child, &YTMGlassNavShadeKey, @(child.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            child.hidden = YES;
        } else if (old) {
            child.hidden = old.boolValue;
            objc_setAssociatedObject(child, &YTMGlassNavShadeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

// The flexible header is shorter than the fade. Keep the material behind
// its controls, out of hit testing and attached to the same page as the bar.
@interface YTMGlassTopFade : UIVisualEffectView
@property(nonatomic, weak) UIView *navigationRow;
@property(nonatomic, weak) UIScrollView *feed;
@property(nonatomic, strong) id<UIInteraction> edgeInteraction;
@property(nonatomic, strong) id previousStyle;
@property(nonatomic) BOOL wasHidden;
@property(nonatomic) BOOL clipped;
@property(nonatomic) BOOL nativeEdge;
@end
@implementation YTMGlassTopFade
@end

static char YTMGlassTopFadeKey;

static id YTMGlassEdgeValue(id object, NSString *name) {
    SEL getter = NSSelectorFromString(name);
    return [object respondsToSelector:getter] ? ((id (*)(id, SEL))objc_msgSend)(object, getter) : nil;
}

static void YTMGlassDetachTopEdge(YTMGlassTopFade *fade) {
    if (!fade.edgeInteraction) return;
    [fade.navigationRow removeInteraction:fade.edgeInteraction];
    id edge = YTMGlassEdgeValue(fade.feed, @"topEdgeEffect");
    if (edge && fade.previousStyle) {
        [edge setValue:fade.previousStyle forKey:@"style"];
        [edge setValue:@(fade.wasHidden) forKey:@"hidden"];
    }
    fade.feed = nil;
    fade.edgeInteraction = nil;
    fade.previousStyle = nil;
}

static void YTMGlassAttachTopEdge(YTMGlassTopFade *fade, UIView *host, UIView *bar) {
    UIScrollView *feed = YTMGlassEdgeValue(host, @"trackingScrollView");
    if (![feed isKindOfClass:UIScrollView.class] || feed.window != bar.window) feed = nil;
    if (fade.feed == feed && fade.navigationRow == bar && (!fade.edgeInteraction || feed)) return;
    YTMGlassDetachTopEdge(fade);
    fade.navigationRow = bar;
    if (!feed) return;
    id edge = YTMGlassEdgeValue(feed, @"topEdgeEffect");
    id soft = YTMGlassEdgeValue(NSClassFromString(@"UIScrollEdgeEffectStyle"), @"softStyle");
    id interaction = [NSClassFromString(@"UIScrollEdgeElementContainerInteraction") new];
    if (!edge || !soft || !interaction || ![edge respondsToSelector:@selector(setStyle:)] ||
        ![interaction respondsToSelector:@selector(setScrollView:)] ||
        ![interaction respondsToSelector:@selector(setEdge:)]) return;
    fade.previousStyle = YTMGlassEdgeValue(edge, @"style");
    fade.wasHidden = [[edge valueForKey:@"hidden"] boolValue];
    [edge setValue:soft forKey:@"style"];
    [edge setValue:@NO forKey:@"hidden"];
    [interaction setValue:feed forKey:@"scrollView"];
    [interaction setValue:@(UIRectEdgeTop) forKey:@"edge"];
    fade.edgeInteraction = interaction;
    fade.feed = feed;
    [bar addInteraction:interaction];
}

static void YTMGlassLayoutTopFade(UIView *host, UIView *bar, BOOL enabled) {
    YTMGlassTopFade *fade = objc_getAssociatedObject(host, &YTMGlassTopFadeKey);
    if (!enabled || !bar || ![bar isDescendantOfView:host]) {
        if (fade) {
            YTMGlassDetachTopEdge(fade);
            host.clipsToBounds = fade.clipped;
            [fade removeFromSuperview];
            objc_setAssociatedObject(host, &YTMGlassTopFadeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    UIWindow *window = bar.window;
    if (!window || CGRectIsEmpty(bar.bounds)) return;
    if (!fade) {
        fade = [[YTMGlassTopFade alloc] initWithEffect:
            [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
        fade.clipped = host.clipsToBounds;
        fade.userInteractionEnabled = NO;
        fade.accessibilityElementsHidden = YES;
        objc_setAssociatedObject(host, &YTMGlassTopFadeKey, fade, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    YTMGlassAttachTopEdge(fade, host, bar);
    if (host.clipsToBounds) host.clipsToBounds = NO;
    if (host.subviews.firstObject != fade) [host insertSubview:fade atIndex:0];
    CGRect row = [bar convertRect:bar.bounds toView:host];
    CGRect screen = [window convertRect:window.bounds toView:host];
    CGFloat rowBottom = CGRectGetMaxY(row);
    CGFloat top = MIN(CGRectGetMinY(host.bounds), CGRectGetMinY(row) - window.safeAreaInsets.top);
    CGFloat height = rowBottom - top + 44.0;
    CGRect frame = CGRectMake(CGRectGetMinX(screen), top, CGRectGetWidth(screen), height);
    BOOL native = fade.edgeInteraction != nil;
    if (CGRectEqualToRect(fade.frame, frame) && fade.maskView && fade.nativeEdge == native) return;
    fade.nativeEdge = native;
    fade.frame = frame;
    // A fixed-width material ensures the middle of the header gets a fade
    // even on pages where UIKit only finds controls near the corners.
    fade.contentView.backgroundColor = [UIColor colorWithWhite:0 alpha:native ? 0.11 : 0.18];
    UIView *mask = [[UIView alloc] initWithFrame:fade.bounds];
    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.frame = mask.bounds;
    CGFloat peak = native ? 0.56 : 0.86;
    CGFloat endOfRow = (height - 44.0) / height;
    gradient.locations = @[@0, @(endOfRow * 0.55), @(endOfRow), @((endOfRow + 1) * 0.5), @1];
    gradient.colors = @[(id)[UIColor colorWithWhite:0 alpha:peak].CGColor,
                        (id)[UIColor colorWithWhite:0 alpha:peak * 0.97].CGColor,
                        (id)[UIColor colorWithWhite:0 alpha:peak * 0.62].CGColor,
                        (id)[UIColor colorWithWhite:0 alpha:peak * 0.18].CGColor,
                        (id)UIColor.clearColor.CGColor];
    [mask.layer addSublayer:gradient];
    fade.maskView = mask;
}

static void YTMGlassFloatNavigation(UIView *bar, BOOL enabled) {
    YTMGlassClearNavSurface(bar, enabled);
    Class headerClass = NSClassFromString(@"MDCFlexibleHeaderView");
    UIView *header = bar.superview;
    while (header && ![header isKindOfClass:headerClass]) header = header.superview;
    YTMGlassLayoutTopFade(header ?: bar, bar, enabled);
    if (!header) return;
    for (UIView *v = bar.superview; v; v = v.superview) {
        YTMGlassClearNavSurface(v, enabled);
        if (v == header) break;
    }
}

static IMP YTMGlassOriginalFlexibleLayout;
static void YTMGlassFlexibleLayout(UIView *header, SEL selector) {
    ((void (*)(id, SEL))YTMGlassOriginalFlexibleLayout)(header, selector);
    if (YTMGlassFloatingNavSurface(header)) {
        BOOL enabled = YTMGlassMusicTopGlassMode() != 0;
        YTMGlassClearNavSurface(header, enabled);
        YTMGlassTopFade *fade = objc_getAssociatedObject(header, &YTMGlassTopFadeKey);
        if (fade) YTMGlassLayoutTopFade(header, fade.navigationRow, enabled);
    }
}

// Keep the original control, accessibility label, and target-actions.
// Only the image is masked while the compact mark is visible.
@interface YTMGlassMusicMark : NSObject
@property(nonatomic, weak) UIImageView *source;
@property(nonatomic, strong) CALayer *emptyMask;
@property(nonatomic, strong) UIVisualEffectView *glass;
@property(nonatomic, strong) UIImageView *symbol;
@end
@implementation YTMGlassMusicMark
@end
static char YTMGlassMarkKey;

static UIImageView *YTMGlassFindMark(UIView *view, NSInteger depth) {
    if (depth < 0 || view.hidden || view.alpha <= 0.01 || [view isKindOfClass:UIVisualEffectView.class]) return nil;
    if ([view isKindOfClass:UIImageView.class]) {
        UIImageView *source = (UIImageView *)view;
        UIImage *image = source.image;
        CGSize size = image.size;
        // Music ships the full wordmark (77x26) and the standalone disc (26x26).
        if (fabs(size.height - 26) < 0.6 && (fabs(size.width - 77) < 0.6 ||
            (fabs(size.width - 26) < 0.6 && [image isEqual:[UIImage imageNamed:@"ytm-logo-white-ringo3"]])))
            return source;
        if (size.height >= 18 && size.height <= 40 && size.width > 2.1 * size.height &&
            size.width < 5 * size.height && image.CGImage) return source;
    }
    for (UIView *child in view.subviews) {
        UIImageView *match = YTMGlassFindMark(child, depth - 1);
        if (match) return match;
    }
    return nil;
}

static void YTMGlassLayoutMark(UIView *bar, UIView *host, UIImageView *source, CGFloat diameter, CGFloat centerY) {
    YTMGlassMusicMark *mark = objc_getAssociatedObject(bar, &YTMGlassMarkKey);
    if (mark.source && mark.source != source && mark.source.layer.mask == mark.emptyMask)
        mark.source.layer.mask = nil;
    if (!source || !host || (source.layer.mask && source.layer.mask != mark.emptyMask)) {
        [mark.glass removeFromSuperview];
        mark.source = nil;
        return;
    }
    if (!mark) {
        mark = [YTMGlassMusicMark new];
        mark.emptyMask = [CALayer layer];
        mark.glass = YTMGlassMusicNavGlass([NSMutableArray array], 0);
        mark.symbol = [UIImageView new];
        mark.symbol.contentMode = UIViewContentModeScaleAspectFit;
        mark.symbol.isAccessibilityElement = NO;
        [mark.glass.contentView addSubview:mark.symbol];
        objc_setAssociatedObject(bar, &YTMGlassMarkKey, mark, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (mark.source != source || !mark.symbol.image) {
        UIImage *disc = [UIImage imageNamed:@"ytm-logo-white-ringo3"];
        if (!disc && source.image.CGImage) {
            CGFloat side = CGImageGetHeight(source.image.CGImage);
            CGImageRef crop = CGImageCreateWithImageInRect(source.image.CGImage, CGRectMake(0, 0, side, side));
            if (crop) {
                disc = [UIImage imageWithCGImage:crop scale:source.image.scale orientation:UIImageOrientationUp];
                CGImageRelease(crop);
            }
        }
        if (!disc) { [mark.glass removeFromSuperview]; return; }
        mark.symbol.image = [disc imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    }
    mark.source = source;
    if (source.layer.mask != mark.emptyMask) source.layer.mask = mark.emptyMask;
    CGRect icon = [source convertRect:source.bounds toView:bar];
    CGFloat x = MAX(4.0, CGRectGetMinX(icon) + (MIN(CGRectGetHeight(icon), 26.0) - diameter) * 0.5);
    CGRect frame = CGRectMake(x, centerY - diameter * 0.5, diameter, diameter);
    YTMGlassMusicNavPlace(bar, mark.glass, frame, host);
    mark.symbol.frame = CGRectInset(mark.glass.bounds, (diameter - 26.0) * 0.5, (diameter - 26.0) * 0.5);
}

static void YTMGlassUpdateMusicNav(UIView *bar) {
    NSMutableArray<UIVisualEffectView *> *pool = objc_getAssociatedObject(bar, YTMGlassMusicNavGlassAssociation);
    NSInteger mode = YTMGlassMusicTopGlassMode();
    YTMGlassFloatNavigation(bar, mode != 0);
    // Glass whose button is gone or hidden, or all of it when not Individual.
    for (UIView *subview in bar.subviews.copy) {
        if (!YTMGlassIsMusicNavWrap(subview)) continue;
        UIView *item = ((UIVisualEffectView *)subview).contentView.subviews.firstObject;
        if (mode != 2 || item == nil || item.hidden || item.alpha <= 0.01) {
            YTMGlassMusicNavUnwrap(bar, (UIVisualEffectView *)subview);
        }
    }
    if (mode == 0) {
        YTMGlassLayoutMark(bar, nil, nil, 0, 0);
        for (UIVisualEffectView *glass in pool) [glass removeFromSuperview];
        return;
    }
    if (pool == nil) {
        pool = [NSMutableArray array];
        objc_setAssociatedObject(bar, YTMGlassMusicNavGlassAssociation, pool, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSMutableArray<UIButton *> *left = [NSMutableArray array], *right = [NSMutableArray array];
    CGFloat width = CGRectGetWidth(bar.bounds);
    UIImageView *markImage = nil;
    UIView *markHost = nil;
    for (UIView *child in bar.subviews) {
        if (!markImage && CGRectGetMinX(child.frame) < width * 0.33 && CGRectGetWidth(child.bounds) <= 200) {
            markImage = YTMGlassFindMark(child, 3);
            if (markImage) { markHost = child; continue; }
        }
        UIView *subview = YTMGlassIsMusicNavWrap(child)
            ? ((UIVisualEffectView *)child).contentView.subviews.firstObject : child;
        if (![subview isKindOfClass:UIButton.class]) continue;
        CGSize size = subview.bounds.size;
        // Icon buttons only: page titles like "Library" are buttons too.
        if (size.height > 64.0 || size.width > 64.0 || !YTMGlassButtonHasContent((UIButton *)subview)) continue;
        [(CGRectGetMidX(subview.frame) < width * 0.5 ? left : right) addObject:(UIButton *)subview];
    }
    NSComparator byX = ^NSComparisonResult(UIView *a, UIView *b) {
        return CGRectGetMinX(a.frame) < CGRectGetMinX(b.frame) ? NSOrderedAscending : NSOrderedDescending;
    };
    [left sortUsingComparator:byX];
    [right sortUsingComparator:byX];
    NSUInteger used = 0;
    const CGFloat side = 40.0;
    CGRect reference = CGRectNull;
    if (mode == 1) {
        for (UIButton *button in right) reference = CGRectUnion(reference, button.frame);
    } else if (right.count) reference = right.lastObject.frame;
    CGFloat diameter = CGRectIsNull(reference) ? side :
        MIN(MAX(side, CGRectGetHeight(reference) - (mode == 2 ? 4.0 : 0)), 44.0);
    CGFloat centerY = CGRectIsNull(reference) ? CGRectGetMidY(markHost.frame) : CGRectGetMidY(reference);
    YTMGlassLayoutMark(bar, markHost, markImage, diameter, centerY);
    for (NSArray<UIButton *> *group in @[left, right]) {
        if (group.count == 0) continue;
        if (mode == 1) {
            CGRect frame = CGRectNull;
            for (UIButton *button in group) frame = CGRectUnion(frame, button.frame);
            CGFloat height = MIN(MAX(side, CGRectGetHeight(frame)), 44.0);
            frame = CGRectMake(CGRectGetMinX(frame) - 2.0, CGRectGetMidY(frame) - height * 0.5,
                               CGRectGetWidth(frame) + 4.0, height);
            UIView *below = group.firstObject;
            for (UIButton *button in group) {
                if ([bar.subviews indexOfObjectIdenticalTo:button] < [bar.subviews indexOfObjectIdenticalTo:below]) below = button;
            }
            YTMGlassMusicNavPlace(bar, YTMGlassMusicNavGlass(pool, used++), frame, below);
            continue;
        }
        for (UIButton *button in group) YTMGlassMusicNavWrap(bar, button);
    }
    for (NSUInteger i = used; i < pool.count; i++) [pool[i] removeFromSuperview];
}

static void YTMGlassMusicNavLayout(UIView *receiver, SEL selector) {
    if (OriginalMusicNavLayout != NULL) ((void (*)(id, SEL))OriginalMusicNavLayout)(receiver, selector);
    YTMGlassUpdateMusicNav(receiver);
}

__attribute__((constructor)) static void YTMGlassInstallGlassChrome(void) {
    if (!YTMGlassLiquidGlassAvailable()) return;
    YTMGlassInstallInstanceHook(@"MDCFlexibleHeaderView", @"layoutSubviews",
                              (IMP)YTMGlassFlexibleLayout, &YTMGlassOriginalFlexibleLayout);
    YTMGlassInstallInstanceHook(@"YTMNavigationBarView", @"layoutSubviews",
                              (IMP)YTMGlassMusicNavLayout, &OriginalMusicNavLayout);
    [NSNotificationCenter.defaultCenter addObserverForName:YTMGlassPreferencesDidChangeNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
            for (UIWindow *window in UIApplication.sharedApplication.windows) {
                NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:window];
                Class bar = NSClassFromString(@"YTMNavigationBarView");
                while (queue.count != 0) {
                    UIView *view = queue.firstObject;
                    [queue removeObjectAtIndex:0];
                    if (bar != Nil && [view isKindOfClass:bar]) [view setNeedsLayout];
                    else [queue addObjectsFromArray:view.subviews];
                }
            }
        }];
    YTMGlassInstallInstanceHook(@"YTLightweightQTMButton", @"setBackgroundColor:",
                              (IMP)YTMGlassQTMSetBackground, &OriginalQTMSetBackground);
    YTMGlassInstallInstanceHook(@"YTLightweightQTMButton", @"touchesBegan:withEvent:",
                              (IMP)YTMGlassQTMTouchesBegan, &OriginalQTMTouchesBegan);
    YTMGlassInstallInstanceHook(@"YTRightNavigationButtons", @"didMoveToWindow",
                              (IMP)YTMGlassTopMoveToWindow, &OriginalTopMoveToWindow);
    YTMGlassInstallInstanceHook(@"YTRightNavigationButtons", @"didMoveToSuperview",
                              (IMP)YTMGlassTopMoveToSuperview, &OriginalTopMoveToSuperview);
    YTMGlassInstallInstanceHook(@"YTRightNavigationButtons", @"layoutSubviews",
                              (IMP)YTMGlassTopLayout, &OriginalTopLayout);
    YTMGlassInstallInstanceHook(@"YTRightNavigationButtons", @"pointInside:withEvent:",
                              (IMP)YTMGlassTopPointInside, &OriginalTopPointInside);
    YTMGlassInstallInstanceHook(@"YTRightNavigationButtons", @"didAddSubview:",
                              (IMP)YTMGlassTopDidAddSubview, &OriginalTopDidAddSubview);
    YTMGlassInstallInstanceHook(@"YTRightNavigationButtons", @"setFrame:",
                              (IMP)YTMGlassTopSetFrame, &OriginalTopSetFrame);
    if (!YTMGlassGlassChromeEnabled()) return;
    YTMGlassInstallInstanceHook(@"YTMultiLineSearchBarView", @"layoutSubviews",
                                           (IMP)YTMGlassMultiSearchLayout, &OriginalMultiSearchLayout);
    YTMGlassInstallInstanceHook(@"YTSearchBarView", @"layoutSubviews",
                              (IMP)YTMGlassSearchBarLayout, &OriginalSearchBarLayout);
    YTMGlassInstallInstanceHook(@"YTMultiLineSearchBarView", @"didMoveToWindow",
                              (IMP)YTMGlassMultiSearchMoveToWindow, &OriginalMultiSearchMoveToWindow);
    YTMGlassInstallInstanceHook(@"UIBarButtonItem", @"setHidesSharedBackground:",
                                            (IMP)YTMGlassBarItemSetHidesShared, &OriginalSetHidesShared);
    YTMGlassInstallInstanceHook(@"UINavigationItem", @"setLeftBarButtonItems:animated:",
                                               (IMP)YTMGlassSetLeftItems, &OriginalSetLeftItems);
    YTMGlassInstallInstanceHook(@"UINavigationItem", @"setRightBarButtonItems:animated:",
                                                (IMP)YTMGlassSetRightItems, &OriginalSetRightItems);
    YTMGlassInstallInstanceHook(@"UINavigationItem", @"setLeftBarButtonItem:animated:",
                                              (IMP)YTMGlassSetLeftItem, &OriginalSetLeftItem);
    YTMGlassInstallInstanceHook(@"UINavigationItem", @"setRightBarButtonItem:animated:",
                                               (IMP)YTMGlassSetRightItem, &OriginalSetRightItem);
    YTMGlassInstallInstanceHook(@"YTSettingsViewController", @"viewDidLayoutSubviews",
                                              (IMP)YTMGlassSettingsLayout, &OriginalSettingsLayout);
    YTMGlassInstallInstanceHook(@"YTHeaderView", @"layoutSubviews",
                                            (IMP)YTMGlassHeaderLayout, &OriginalHeaderLayout);
    YTMGlassInstallInstanceHook(@"YTHeaderView", @"didMoveToWindow",
                              (IMP)YTMGlassHeaderMoveToWindow, &OriginalHeaderMoveToWindow);
}
