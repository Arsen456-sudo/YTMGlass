#import "../../YTMGlass.h"
#import "../../UI/Assets.h"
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


static BOOL YTMGlassButtonIsQuiet(UIView *button) {
    return YTMGlassGlassChromeEnabled() && objc_getAssociatedObject(button, YTMGlassQuietButtonAssociation) != nil;
}

static void YTMGlassHideButtonFeedback(UIView *button) {
    for (NSString *key in @[@"_touchFeedbackView", @"_inkView", @"_rippleView", @"_hitTargetBorderView"]) {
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
        glass.userInteractionEnabled = NO;
        glass.clipsToBounds = YES;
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


// Use the original controls with the system button configuration.
static IMP OriginalMusicNavLayout;
static char YTMGlassPreviousConfig, YTMGlassProfileKey, YTMGlassLogoKey;
static NSInteger YTMGlassMusicTopGlassMode(void) {
    if (!YTMGlassLiquidGlassAvailable()) return 0;
    id value = YTMGlassPreferenceObject(@"YTMGlass.Preference.Glass.TopBar");
    NSInteger mode = [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : 0;
    return mode == 1 || mode == 2 ? mode : 0;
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
                      @(surface.layer.shadowOpacity), @(surface.clipsToBounds)];
            objc_setAssociatedObject(surface, &YTMGlassNavSurfaceKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        // Allow UIKit's glass press and stretch to extend beyond the row.
        if (surface.clipsToBounds) surface.clipsToBounds = NO;
        surface.opaque = NO;
        if (surface.backgroundColor && CGColorGetAlpha(surface.backgroundColor.CGColor) > 0)
            surface.backgroundColor = UIColor.clearColor;
        surface.layer.shadowOpacity = 0;
    } else if (saved) {
        objc_setAssociatedObject(surface, &YTMGlassNavSurfaceKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        surface.backgroundColor = saved[0];
        surface.opaque = [saved[1] boolValue];
        surface.layer.shadowOpacity = [saved[2] floatValue];
        surface.clipsToBounds = [saved[3] boolValue];
    }
    // Music owns a separate status-bar backdrop, independent of UIKit's scroll edge.
    Ivar status = class_getInstanceVariable(surface.class, "_statusBarView");
    UIView *backdrop = [surface isKindOfClass:NSClassFromString(@"YTMFlexibleHeaderView")] && status
        ? object_getIvar(surface, status) : nil;
    NSMutableArray *shades = surface.subviews.mutableCopy;
    if ([backdrop isKindOfClass:UIView.class] && ![shades containsObject:backdrop]) [shades addObject:backdrop];
    for (UIView *child in shades) {
        if (child != backdrop && ![child isKindOfClass:NSClassFromString(@"YTMBevelView")]) continue;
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

// UIKit owns the whole edge, including the extent and intensity of the
// blur. No overlaid material, shadow, or view participates in header layout.
@interface YTMGlassTopEdge : NSObject
@property(nonatomic, weak) UIView *navigationRow;
@property(nonatomic, weak) UIScrollView *feed;
@property(nonatomic, strong) id<UIInteraction> interaction;
@property(nonatomic, strong) id previousStyle;
@property(nonatomic) BOOL wasHidden;
@property(nonatomic, weak) UIView *host;
@property(nonatomic, weak) UIScrollView *activeFeed;
@property(nonatomic, strong) id activeStyle;
@property(nonatomic) BOOL hardHome;
@property(nonatomic) BOOL scrolled;
@end
@implementation YTMGlassTopEdge
@end

static char YTMGlassTopEdgeKey;

static id YTMGlassEdgeValue(id object, NSString *name) {
    SEL getter = NSSelectorFromString(name);
    return [object respondsToSelector:getter] ? ((id (*)(id, SEL))objc_msgSend)(object, getter) : nil;
}

static UIScrollView *YTMGlassHeaderFeed(UIView *host, UIView *bar) {
    UIScrollView *tracked = YTMGlassEdgeValue(host, @"trackingScrollView");
    if ([tracked isKindOfClass:UIScrollView.class] && tracked.window == bar.window) return tracked;
    // Some pages put the scrolling list next to the flexible header.
    // Search the closest page only, avoiding horizontal carousels and sheets.
    UIWindow *window = bar.window;
    if (!host.superview || host.superview == window || !window) return nil;
    CGRect row = [bar convertRect:bar.bounds toView:window];
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithArray:host.superview.subviews];
    for (NSUInteger i = 0; i < queue.count && i < 60; i++) {
        UIView *v = queue[i];
        if (v == host || v.hidden || v.alpha < 0.01 || v.window != window) continue;
        if ([v isKindOfClass:UIScrollView.class]) {
            UIScrollView *scroll = (UIScrollView *)v;
            CGRect frame = [v convertRect:v.bounds toView:window];
            if (CGRectGetHeight(frame) >= CGRectGetHeight(window.bounds) * 0.45 &&
                CGRectGetWidth(frame) >= CGRectGetWidth(window.bounds) * 0.8 &&
                CGRectContainsPoint(frame, CGPointMake(CGRectGetMidX(row), CGRectGetMaxY(row) - 1)) &&
                (scroll.alwaysBounceVertical || scroll.contentSize.height > CGRectGetHeight(frame))) return scroll;
            continue;
        }
        if (queue.count < 60) [queue addObjectsFromArray:v.subviews];
    }
    return nil;
}

static char YTMGlassFeedEdgeKey;

static NSHashTable<YTMGlassTopEdge *> *YTMGlassHeaders;
static NSString *YTMGlassEdgeReport;

NSString *YTMGlassEdgeStatus(void) {
    if (!YTMGlassMusicTopGlassMode()) return @"Scroll Edge off";
    return YTMGlassEdgeReport ?: @"Scroll Edge waiting for the main list";
}

static BOOL YTMGlassOverlapsRow(UIScrollView *feed, UIView *bar) {
    UIWindow *window = bar.window;
    if (!feed || feed.hidden || feed.alpha < 0.01 || !window || feed.window != window || [feed isDescendantOfView:bar] ||
        [bar isDescendantOfView:feed]) return NO;
    CGRect frame = [feed convertRect:feed.bounds toView:window];
    CGRect row = [bar convertRect:bar.bounds toView:window];
    if (CGRectGetWidth(frame) < CGRectGetWidth(window.bounds) * 0.75 ||
        CGRectGetHeight(frame) < CGRectGetHeight(window.bounds) * 0.4 ||
        !CGRectIntersectsRect(row, window.bounds) || !CGRectIntersectsRect(row, frame)) return NO;
    for (UIView *v = bar; v; v = v.superview)
        if (v.hidden || v.alpha < 0.01) return NO;
    UIView *common = bar.superview;
    while (common && ![feed isDescendantOfView:common]) common = common.superview;
    if (!common || common == window) return NO;
    for (UIView *v = feed; v && v != common; v = v.superview)
        if (v.hidden || v.alpha < 0.01) return NO;
    return CGRectGetMinY(frame) <= CGRectGetMidY(row) &&
        CGRectGetWidth(CGRectIntersection(row, frame)) >= CGRectGetWidth(row) * 0.75;
}

extern BOOL YTMGlassHomeTabSelected(UIWindow *window);
static BOOL YTMGlassHomeFeed(UIScrollView *feed, UIView *row) {
    // A playlist pushed from Home still has Home selected. Its own browse ID
    // takes precedence over the highlighted pivot.
    for (UIResponder *v = feed; v && v != feed.window; v = v.nextResponder) {
        if (![v isKindOfClass:NSClassFromString(@"YTMBrowseResponseViewController")]) continue;
        NSString *identifier = YTMGlassEdgeValue(v, @"browseID");
        if ([identifier isKindOfClass:NSString.class] && identifier.length)
            return [identifier caseInsensitiveCompare:@"FEmusic_home"] == NSOrderedSame;
    }
    if (!YTMGlassHomeTabSelected(feed.window)) return NO;
    for (UIView *child in row.subviews) {
        if ([child.accessibilityIdentifier isEqualToString:@"id.navigation.back.button"] && !child.hidden) return NO;
    }
    return YES;
}

// Only a drag away from the top can reveal the Home edge. During deceleration,
// pull-to-refresh and scroll-to-top, continue to observe the actual offset.
static void YTMGlassUpdateEdgeVisibility(YTMGlassTopEdge *state, id edge) {
    UIScrollView *feed = state.feed;
    if (state.hardHome) {
        CGFloat distance = feed.contentOffset.y + feed.adjustedContentInset.top;
        CGFloat pixel = 1.0 / MAX(1.0, feed.window.screen.scale);
        if (distance <= pixel * 0.5) state.scrolled = NO;
        else if (feed.dragging && distance >= pixel) state.scrolled = YES;
    } else state.scrolled = NO;
    BOOL hidden = state.hardHome && !state.scrolled;
    if ([[edge valueForKey:@"hidden"] boolValue] != hidden)
        [edge setValue:@(hidden) forKey:@"hidden"];
}

static void YTMGlassRefreshEdge(YTMGlassTopEdge *state) {
    UIScrollView *feed = state.feed;
    id edge = YTMGlassEdgeValue(feed, @"topEdgeEffect");
    if (!edge || !state.activeStyle) return;
    BOOL home = YTMGlassHomeFeed(feed, state.navigationRow);
    id hard = (home || YTMGlassFeatureEnabled(@"YTMGlass.Preference.Glass.Menus")) ? YTMGlassEdgeValue(NSClassFromString(@"UIScrollEdgeEffectStyle"), @"hardStyle") : nil;
    state.activeStyle = hard ?: YTMGlassEdgeValue(NSClassFromString(@"UIScrollEdgeEffectStyle"), @"softStyle");
    if (![YTMGlassEdgeValue(edge, @"style") isEqual:state.activeStyle])
        [edge setValue:state.activeStyle forKey:@"style"];
    state.hardHome = hard != nil;
    YTMGlassUpdateEdgeVisibility(state, edge);
    UIView *row = state.navigationRow;
    CGFloat depth = CGRectGetMaxY([row convertRect:row.bounds toView:feed]) - CGRectGetMinY(feed.bounds);
    BOOL attached = state.interaction.view == state.host && YTMGlassEdgeValue(state.interaction, @"scrollView") == feed;
    YTMGlassEdgeReport = [NSString stringWithFormat:@"%@ Edge %@ / %@ / row %.0f pt / safe %.0f pt", hard ? @"Hard" : @"Soft",
        !attached ? @"detached" : ([[edge valueForKey:@"hidden"] boolValue] ? @"hidden" : @"attached"),
        NSStringFromClass(feed.class), depth, feed.safeAreaInsets.top];
}

static void YTMGlassDetachTopEdge(YTMGlassTopEdge *state) {
    if (!state.interaction) return;
    if (objc_getAssociatedObject(state.feed, &YTMGlassFeedEdgeKey) == state)
        objc_setAssociatedObject(state.feed, &YTMGlassFeedEdgeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [state.interaction.view removeInteraction:state.interaction];
    state.activeStyle = nil;
    state.scrolled = NO;
    state.hardHome = NO;
    id edge = YTMGlassEdgeValue(state.feed, @"topEdgeEffect");
    if (edge && state.previousStyle) {
        [edge setValue:state.previousStyle forKey:@"style"];
        [edge setValue:@(state.wasHidden) forKey:@"hidden"];
    }
    state.feed = nil;
    state.interaction = nil;
    state.previousStyle = nil;
}

extern void YTMGlassBindBottomEdge(UIScrollView *feed);
static void YTMGlassLayoutTopEdge(UIView *host, UIView *bar, BOOL enabled) {
    YTMGlassTopEdge *state = objc_getAssociatedObject(host, &YTMGlassTopEdgeKey);
    if (!enabled || !bar.window || ![bar isDescendantOfView:host]) {
        YTMGlassDetachTopEdge(state);
        if (state) [YTMGlassHeaders removeObject:state];
        objc_setAssociatedObject(host, &YTMGlassTopEdgeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!state) {
        state = [YTMGlassTopEdge new];
        objc_setAssociatedObject(host, &YTMGlassTopEdgeKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    state.host = host;
    if (!YTMGlassHeaders) YTMGlassHeaders = [NSHashTable weakObjectsHashTable];
    [YTMGlassHeaders addObject:state];
    UIScrollView *feed = state.activeFeed;
    if (!YTMGlassOverlapsRow(feed, bar)) feed = YTMGlassHeaderFeed(host, bar);
    if (feed) YTMGlassBindBottomEdge(feed);
    if (state.feed == feed && feed && state.navigationRow == bar && state.interaction.view == host) {
        YTMGlassRefreshEdge(state);
        return;
    }
    YTMGlassDetachTopEdge(state);
    state.navigationRow = bar;
    if (!feed) return;
    id edge = YTMGlassEdgeValue(feed, @"topEdgeEffect");
    id soft = YTMGlassEdgeValue(NSClassFromString(@"UIScrollEdgeEffectStyle"), @"softStyle");
    id interaction = [NSClassFromString(@"UIScrollEdgeElementContainerInteraction") new];
    if (!edge || !soft || !interaction || ![edge respondsToSelector:@selector(setStyle:)] ||
        ![edge respondsToSelector:@selector(setHidden:)] ||
        ![interaction respondsToSelector:@selector(setScrollView:)] ||
        ![interaction respondsToSelector:@selector(setEdge:)]) {
        YTMGlassEdgeReport = @"Scroll Edge API unavailable";
        return;
    }
    YTMGlassTopEdge *other = objc_getAssociatedObject(feed, &YTMGlassFeedEdgeKey);
    if (other && other != state) YTMGlassDetachTopEdge(other);
    state.activeStyle = soft;
    state.previousStyle = YTMGlassEdgeValue(edge, @"style");
    state.wasHidden = [[edge valueForKey:@"hidden"] boolValue];
    [interaction setValue:feed forKey:@"scrollView"];
    [interaction setValue:@(UIRectEdgeTop) forKey:@"edge"];
    state.interaction = interaction;
    state.feed = feed;
    [host addInteraction:interaction];
    objc_setAssociatedObject(feed, &YTMGlassFeedEdgeKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassRefreshEdge(state);
}

// Reconcile the flexible header's tracking view with the list receiving the drag.
// Ignore horizontal carousels and scrolls in a separately presented window.
void YTMGlassTrackTopEdge(UIScrollView *feed) {
    if (!YTMGlassHeaders || !feed.window) return;
    YTMGlassTopEdge *known = objc_getAssociatedObject(feed, &YTMGlassFeedEdgeKey);
    if (known && known.host.window == feed.window && known.interaction.view == known.host) {
        id edge = YTMGlassEdgeValue(feed, @"topEdgeEffect");
        if (feed.dragging && known.activeFeed != feed) {
            known.activeFeed = feed;
            YTMGlassRefreshEdge(known);
        } else if (![YTMGlassEdgeValue(edge, @"style") isEqual:known.activeStyle]) {
            YTMGlassRefreshEdge(known);
        } else {
            YTMGlassUpdateEdgeVisibility(known, edge);
        }
        return;
    }
    if (!feed.dragging || (feed.contentSize.height <= feed.bounds.size.height && !feed.alwaysBounceVertical)) return;
    for (YTMGlassTopEdge *state in YTMGlassHeaders.allObjects) {
        if (!state.host || !state.navigationRow) continue;
        if (!YTMGlassOverlapsRow(feed, state.navigationRow)) continue;
        state.activeFeed = feed;
        YTMGlassLayoutTopEdge(state.host, state.navigationRow, YES);
        break;
    }
}

// Keep Music's row in its own header. The scrolling feed, edge effect
// and compact bottom bar still receive their usual scroll events.
static char YTMGlassPinnedHeader;
static void YTMGlassPinHeader(UIView *header, UIView *row) {
    if (!row || !header || ![row isDescendantOfView:header]) return;
    SEL get = NSSelectorFromString(@"shiftBehavior");
    SEL set = NSSelectorFromString(@"setShiftBehavior:");
    if (![header respondsToSelector:get] || ![header respondsToSelector:set]) return;
    NSInteger behavior = ((NSInteger (*)(id, SEL))objc_msgSend)(header, get);
    if (behavior == 0 && objc_getAssociatedObject(header, &YTMGlassPinnedHeader)) return;
    objc_setAssociatedObject(header, &YTMGlassPinnedHeader, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SEL reveal = NSSelectorFromString(@"shiftHeaderOnScreenAnimated:");
    SEL shifted = NSSelectorFromString(@"isShiftedOffscreen");
    if ([header respondsToSelector:reveal] && [header respondsToSelector:shifted] &&
        ((BOOL (*)(id, SEL))objc_msgSend)(header, shifted))
        ((void (*)(id, SEL, BOOL))objc_msgSend)(header, reveal, NO);
    if (behavior != 0) ((void (*)(id, SEL, NSInteger))objc_msgSend)(header, set, 0);
}

static void YTMGlassFloatNavigation(UIView *bar, BOOL enabled) {
    YTMGlassClearNavSurface(bar, enabled);
    Class headerClass = NSClassFromString(@"MDCFlexibleHeaderView");
    UIView *header = bar.superview;
    while (header && ![header isKindOfClass:headerClass]) header = header.superview;
    YTMGlassPinHeader(header, bar);
    YTMGlassLayoutTopEdge(header ?: bar, bar, enabled);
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
        YTMGlassTopEdge *state = objc_getAssociatedObject(header, &YTMGlassTopEdgeKey);
        YTMGlassPinHeader(header, state.navigationRow);
        if (state) YTMGlassLayoutTopEdge(header, state.navigationRow, enabled);
    }
}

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

static BOOL YTMGlassIsAccountControl(UIButton *button) {
    NSMutableString *identity = [NSMutableString stringWithFormat:@"%@ %@ %@",
        NSStringFromClass(button.class), button.accessibilityIdentifier ?: @"", button.accessibilityLabel ?: @""];
    for (id target in button.allTargets) {
        for (NSString *action in [button actionsForTarget:target forControlEvent:UIControlEventTouchUpInside])
            [identity appendFormat:@" %@", action];
    }
    NSString *lower = identity.lowercaseString;
    for (NSString *token in @[@"avatar", @"account", @"profile", @"userphoto", @"профіл", @"обліков", @"акаунт"])
        if ([lower containsString:token]) return YES;
    for (UIView *child in button.subviews) {
        if ([NSStringFromClass(child.class).lowercaseString containsString:@"avatar"]) return YES;
        if ([child isKindOfClass:UIImageView.class] && CGRectGetWidth(child.bounds) >= 22 &&
            child.layer.cornerRadius >= CGRectGetWidth(child.bounds) * 0.45) return YES;
    }
    return NO;
}

@interface YTMGlassButtonState : NSObject
@property(nonatomic, strong) id original;
@property(nonatomic) BOOL clips;
@property(nonatomic) UIControlContentHorizontalAlignment horizontal;
@property(nonatomic) UIControlContentVerticalAlignment vertical;
@property(nonatomic, weak) UIImageView *customView;
@property(nonatomic) CGFloat originalAlpha;
@property(nonatomic, strong) UIImage *source;
@property(nonatomic, strong) UIImage *rendered;
@property(nonatomic, strong) UIImage *background;
@end
@implementation YTMGlassButtonState
@end

static UIImageView *YTMGlassEmbeddedPhoto(UIView *root, UIImageView *system, NSInteger depth) {
    if (!depth) return nil;
    for (UIView *v in root.subviews) {
        if (v == system || v.hidden || [v isKindOfClass:UIVisualEffectView.class]) continue;
        if ([v isKindOfClass:UIImageView.class]) {
            UIImage *photo = ((UIImageView *)v).image;
            if (photo && !photo.isSymbolImage && photo.renderingMode != UIImageRenderingModeAlwaysTemplate &&
                photo.size.width >= 18 && fabs(photo.size.width - photo.size.height) <= 2 &&
                CGRectGetWidth(v.bounds) >= 18) return (UIImageView *)v;
        }
        UIImageView *match = YTMGlassEmbeddedPhoto(v, system, depth - 1);
        if (match) return match;
    }
    return nil;
}

static UIImage *YTMGlassRoundPhoto(UIImage *image, CGFloat size) {
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(size, size)];
    UIImage *result = [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, size, size)] addClip];
        CGFloat scale = size / MIN(image.size.width, image.size.height);
        CGFloat w = image.size.width * scale, h = image.size.height * scale;
        [image drawInRect:CGRectMake((size - w) / 2, (size - h) / 2, w, h)];
    }];
    return [result imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

extern void YTMGlassRemoveMenuInk(UIView *view);
static void YTMGlassNativeNavButton(UIButton *button, BOOL enabled, BOOL profile, CGFloat side) {
    if (@available(iOS 15.0, *)) {
        YTMGlassButtonState *state = objc_getAssociatedObject(button, &YTMGlassPreviousConfig);
        if (!enabled) {
            if (!state) return;
            objc_setAssociatedObject(button, &YTMGlassPreviousConfig, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            state.customView.alpha = state.originalAlpha;
            button.configuration = state.original;
            button.clipsToBounds = state.clips;
            button.contentHorizontalAlignment = state.horizontal;
            button.contentVerticalAlignment = state.vertical;
            if (state.background) [button setBackgroundImage:state.background forState:UIControlStateNormal];
            return;
        }
        UIImage *image = [button imageForState:UIControlStateNormal] ?: button.currentImage;
        UIImageView *embedded = profile ? YTMGlassEmbeddedPhoto(button, button.imageView, 4) : nil;
        UIButtonConfiguration *config = state ? button.configuration : nil;
        BOOL install = !config;
        if (install) config = YTMGlassEdgeValue(UIButtonConfiguration.class, @"glassButtonConfiguration");
        if (!config) return;
        if (!state) {
            state = [YTMGlassButtonState new];
            state.original = button.configuration;
            state.clips = button.clipsToBounds;
            state.horizontal = button.contentHorizontalAlignment;
            state.vertical = button.contentVerticalAlignment;
            objc_setAssociatedObject(button, &YTMGlassPreviousConfig, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (button.clipsToBounds) button.clipsToBounds = NO;
        if (install) {
            config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
            config.contentInsets = NSDirectionalEdgeInsetsMake(0, 0, 0, 0);
            config.imagePadding = 0;
            config.baseForegroundColor = UIColor.labelColor;
            config.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightMedium];
            config.image = image;
            button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
            button.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
        }
        if (profile) {
            if (embedded && embedded != state.customView) {
                state.customView.alpha = state.originalAlpha;
                state.originalAlpha = embedded.alpha;
                state.customView = embedded;
            }
            UIImage *background = [button backgroundImageForState:UIControlStateNormal];
            if (!embedded && !image && background && background.size.width >= 18 &&
                fabs(background.size.width - background.size.height) < 2) {
                state.background = background;
                [button setBackgroundImage:nil forState:UIControlStateNormal];
            }
            UIImage *photo = embedded.image ?: image ?: state.background;
            if (photo == state.rendered) photo = state.source;
            if (photo && MIN(photo.size.width, photo.size.height) > 0 && !photo.isSymbolImage) {
                CGFloat diameter = side - 8;
                if (state.source != photo || state.rendered.size.width != diameter) {
                    state.source = photo;
                    state.rendered = YTMGlassRoundPhoto(photo, diameter);
                }
                if (config.image != state.rendered) {
                    config.image = state.rendered;
                    install = YES;
                }
                if (embedded) embedded.alpha = 0;
            }
        }
        if (install) button.configuration = config;
    }
}

// Record the actual position of the leading Home control relative to the safe
// area. Share only geometry with the account panel, never the control itself.
static char YTMGlassHomeFrameKey;
CGRect YTMGlassAccountBackFrame(UIView *root) {
    UIWindow *window = root.window;
    NSValue *sample = objc_getAssociatedObject(window, &YTMGlassHomeFrameKey);
    CGRect metrics = sample.CGRectValue;
    UIEdgeInsets safe = root.safeAreaInsets;
    CGFloat margin = MIN(20.0, MAX(16.0, window.layoutMargins.left));
    CGFloat offset = 4;
    if (sample && fabs(metrics.size.width - window.bounds.size.width) < 1 &&
        fabs(metrics.size.height - window.bounds.size.height) < 1) {
        margin = metrics.origin.x;
        offset = metrics.origin.y;
    }
    BOOL rtl = root.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGFloat x = rtl ? root.bounds.size.width - safe.right - margin - 44 : safe.left + margin;
    return CGRectMake(x, safe.top + offset, 44, 44);
}

static void YTMGlassUpdateMusicNav(UIView *bar) {
    NSInteger mode = YTMGlassMusicTopGlassMode();
    if (!mode) YTMGlassFloatNavigation(bar, NO);
    CGFloat width = CGRectGetWidth(bar.bounds);
    if (width < 200) return;
    NSMutableArray<UIButton *> *left = [NSMutableArray array], *right = [NSMutableArray array];
    UIView *logo = nil;
    UIButton *profile = nil;
    for (UIView *child in bar.subviews.copy) {
        if (mode == 0 && [child isKindOfClass:UIButton.class])
            YTMGlassNativeNavButton((UIButton *)child, NO, NO, 0);
        if (objc_getAssociatedObject(child, &YTMGlassLogoKey)) {
            if (mode == 0) {
                child.hidden = NO;
                objc_setAssociatedObject(child, &YTMGlassLogoKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            } else { logo = child; continue; }
        }
        if (!mode || child.hidden || child.alpha <= 0.01) continue;
        if (CGRectGetMinX(child.frame) < width * 0.33 && CGRectGetWidth(child.bounds) <= 200 &&
            YTMGlassFindMark(child, 3)) {
            logo = child;
            continue;
        }
        if (![child isKindOfClass:UIButton.class] || CGRectGetWidth(child.bounds) > 64 ||
            CGRectGetHeight(child.bounds) > 64 || !YTMGlassButtonHasContent((UIButton *)child)) continue;
        UIButton *button = (UIButton *)child;
        if (objc_getAssociatedObject(button, &YTMGlassProfileKey) || YTMGlassIsAccountControl(button)) {
            if (!profile) profile = button;
        }
        [(CGRectGetMidX(child.frame) < width * 0.5 ? left : right) addObject:button];
    }
    if (!mode) return;
    NSComparator byX = ^NSComparisonResult(UIView *a, UIView *b) {
        return [@(CGRectGetMidX(a.frame)) compare:@(CGRectGetMidX(b.frame))];
    };
    [left sortUsingComparator:byX];
    [right sortUsingComparator:byX];
    // On Home the account control can have no identifier until the photo loads.
    if (logo && !profile && right.count && !left.count) {
        UIButton *last = right.lastObject;
        UIImage *image = last.currentImage;
        if (right.count > 1 || (image && image.renderingMode != UIImageRenderingModeAlwaysTemplate &&
            !image.isSymbolImage && fabs(image.size.width - image.size.height) < 1.0))
            profile = last;
    }
    if (logo && profile) {
        objc_setAssociatedObject(profile, &YTMGlassProfileKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(logo, &YTMGlassLogoKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        logo.hidden = YES;
        [right removeObject:profile];
        [left removeObject:profile];
        [left insertObject:profile atIndex:0];
    } else if (logo && objc_getAssociatedObject(logo, &YTMGlassLogoKey)) {
        logo.hidden = NO;
        objc_setAssociatedObject(logo, &YTMGlassLogoKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // Match the system content margins, including landscape sensor insets.
    CGFloat margin = MIN(20.0, MAX(16.0, bar.window.layoutMargins.left));
    CGFloat leading = MAX(bar.layoutMargins.left, bar.safeAreaInsets.left + margin);
    CGFloat trailing = MAX(bar.layoutMargins.right, bar.safeAreaInsets.right + margin);
    NSUInteger count = left.count + right.count;
    if (!count) return;
    CGFloat side = 44;
    CGFloat available = width - leading - trailing;
    if (side * count > available) {
        YTMGlassFloatNavigation(bar, YES);
        return;
    }
    CGFloat gap = MIN(mode == 1 ? 6.0 : 10.0, (available - side * count) / MAX(1.0, (CGFloat)count - 1));
    CGRect safe = UIEdgeInsetsInsetRect(bar.bounds, bar.safeAreaInsets);
    CGFloat mid = CGRectGetHeight(safe) >= side ? CGRectGetMidY(safe) : CGRectGetMidY(bar.bounds);
    CGFloat scale = MAX(1.0, bar.window.screen.scale);
    mid = round(mid * scale) / scale;
    if (profile && logo && bar.window && left.firstObject == profile) {
        UIWindow *window = bar.window;
        CGPoint top = [bar convertPoint:CGPointMake(leading, mid - side / 2) toView:window];
        CGFloat dx = top.x - window.safeAreaInsets.left, dy = top.y - window.safeAreaInsets.top;
        if (dx >= 12 && dx <= 32 && dy >= -2 && dy <= 24) {
            CGRect sample = CGRectMake(dx, dy, window.bounds.size.width, window.bounds.size.height);
            objc_setAssociatedObject(window, &YTMGlassHomeFrameKey, [NSValue valueWithCGRect:sample],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    for (NSArray<UIButton *> *group in @[left, right]) {
        CGFloat x = group == left ? leading : width - trailing - group.count * (side + gap) + gap;
        for (UIButton *button in group) {
            YTMGlassNativeNavButton(button, YES, button == profile, side);
            YTMGlassRemoveMenuInk(button);
            if ([button isKindOfClass:NSClassFromString(@"YTMNavbarActivityButton")]) {
                YTMGlassHideButtonFeedback(button);
                for (NSString *key in @[@"setInkColor:", @"setRippleColor:"]) {
                    SEL set = NSSelectorFromString(key);
                    if ([button respondsToSelector:set])
                        ((void (*)(id, SEL, id))objc_msgSend)(button, set, UIColor.clearColor);
                }
                for (UIView *v in button.subviews) {
                    NSString *name = NSStringFromClass(v.class);
                    if ([name containsString:@"InkView"] || [name containsString:@"RippleView"] ||
                        [name containsString:@"TouchFeedback"]) v.hidden = YES;
                }
            }
            if (CGAffineTransformIsIdentity(button.transform)) {
                CGRect rect = CGRectMake(x, mid - side * 0.5, side, side);
                if (!CGRectEqualToRect(rect, button.frame)) button.frame = rect;
            }
            x += side + gap;
        }
    }
    YTMGlassFloatNavigation(bar, YES);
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
