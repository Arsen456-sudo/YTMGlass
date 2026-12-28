// YouTube Music's tabs in the iPhone Duo's system vertical tab bar.
//
// On the Duo (iOS 27.1 and later) the system draws a tab bar controller's tabs
// in the vertical bar beside the status items: a glass column that expands
// with labels when held or dragged. YouTube Music keeps its own bottom bar
// (YTPivotBarView) there instead, under the status column.
//
// While the vertical bar shows, YouTube's tabs are mirrored into the system bar
// with DuoKit's DUOMirroredTabBar (Vendor/DuoKit). Choosing a tab presses
// YouTube's own tab, so YouTube's navigation runs unchanged; YouTube's column
// stays laid out but is not drawn or touchable. Unfolded portrait has no
// vertical bar, so there the tabs go to the system's floating bottom tab bar.
// On other iPhones nothing changes.
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "DuoKit.h"
#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"

void YTMGlassSelectPivotItem(UIView *item);

NSString * const YTMGlassDuoNativeTabBarKey = @"YTMGlass.Preference.Tabs.DuoNativeBar";

// YTMGlass draws some tabs' icons and labels in its own views, with YouTube's
// button image and title hidden or empty (TabBarHooks.mm): its own tab with
// the first pair of tags, and added tabs such as History with the second.
static const NSInteger YTMGlassTabIconTags[] = {0x59414345, 0x59414349};
static const NSInteger YTMGlassTabLabelTags[] = {0x59414347, 0x5941434A};

#pragma mark - Reading YouTube's tabs

static void YTMGlassCollectItems(UIView *view, NSMutableArray<UIView *> *items) {
    for (UIView *subview in view.subviews) {
        if ([NSStringFromClass(subview.class) isEqualToString:@"YTPivotBarItemView"]) {
            if (!subview.hidden && CGRectGetWidth(subview.bounds) > 0.0) [items addObject:subview];
            continue;
        }
        YTMGlassCollectItems(subview, items);
    }
}

static NSArray<UIView *> *YTMGlassBarItems(UIView *bar) {
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    YTMGlassCollectItems(bar, items);
    [items sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGRect fa = [a convertRect:a.bounds toView:bar];
        CGRect fb = [b convertRect:b.bounds toView:bar];
        if (fabs(CGRectGetMinY(fa) - CGRectGetMinY(fb)) > 1.0) {
            return CGRectGetMinY(fa) < CGRectGetMinY(fb) ? NSOrderedAscending : NSOrderedDescending;
        }
        return CGRectGetMinX(fa) < CGRectGetMinX(fb) ? NSOrderedAscending : NSOrderedDescending;
    }];
    return items;
}

static UIButton *YTMGlassItemButton(UIView *item) {
    SEL selector = NSSelectorFromString(@"navigationButton");
    id button = [item respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(item, selector) : nil;
    return [button isKindOfClass:UIButton.class] ? button : nil;
}

static NSString *YTMGlassItemTitle(UIView *item) {
    for (NSInteger tag : YTMGlassTabLabelTags) {
        UILabel *custom = (UILabel *)[item viewWithTag:tag];
        if ([custom isKindOfClass:UILabel.class] && custom.text.length) return custom.text;
    }
    NSString *title = YTMGlassItemButton(item).titleLabel.text;
    if (title.length) return title;
    for (UIView *subview in item.subviews) {
        if (subview.accessibilityLabel.length) return subview.accessibilityLabel;
    }
    return item.accessibilityLabel ?: @"";
}

static UIImage *YTMGlassItemImage(UIView *item) {
    for (NSInteger tag : YTMGlassTabIconTags) {
        UIImageView *custom = (UIImageView *)[item viewWithTag:tag];
        if ([custom isKindOfClass:UIImageView.class] && !custom.hidden && custom.image) return custom.image;
    }
    UIButton *button = YTMGlassItemButton(item);
    return button.imageView.image ?: button.currentImage;
}

static BOOL YTMGlassItemSelected(UIView *item) {
    SEL selector = NSSelectorFromString(@"isSelected");
    if ([item respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(item, selector)) return YES;
    return (item.accessibilityTraits & UIAccessibilityTraitSelected) != 0;
}

#pragma mark - Mirroring

static DUOMirroredTabBar *YTMGlassDuoTabs;
static __weak UIView *YTMGlassDuoBar;
static NSPointerArray *YTMGlassDuoItems;
// YouTube shows a filled icon on the selected tab only, so each tab's outline
// and filled icons are remembered by title as they appear.
static NSMutableDictionary<NSString *, UIImage *> *YTMGlassDuoIcons;
static NSMutableDictionary<NSString *, UIImage *> *YTMGlassDuoSelectedIcons;

// With YTMGlass's debug logs on, records each change in what one bar decided
// and why, so a case seen only on a phone can be read back from its log.
static void YTMGlassLogDuoDecision(UIView *bar, NSString *decision) {
    static NSMapTable<UIView *, NSString *> *last;
    if (last == nil) last = [NSMapTable weakToStrongObjectsMapTable];
    if ([[last objectForKey:bar] isEqualToString:decision]) return;
    [last setObject:decision forKey:bar];
    YTMGlassDebugLog(@"duo-tabs", @"bar %p %@ frame=%@ window=%@ %@", bar, decision,
                   NSStringFromCGRect([bar convertRect:bar.bounds toView:nil]),
                   NSStringFromClass(bar.window.class), NSStringFromCGRect(bar.window.bounds));
}

// While the system bar has the tabs, Music's own bar is parked just below the
// screen (YTMGlassContentPivotFrame), so "showing" means only that Music itself
// hasn't hidden it.
static const void *YTMGlassDuoParkedKey = &YTMGlassDuoParkedKey;
// The player's layout, from YTMWatchView: 1 mini player, 6 nothing playing,
// 0 not known yet. Anything else is the player itself, which covers the tabs.
static const void *YTMGlassWatchLayoutKey = &YTMGlassWatchLayoutKey;

static BOOL YTMGlassPlayerCoversTabs(UIView *bar) {
    for (UIView *view in bar.superview.subviews) {
        if (![NSStringFromClass(view.class) isEqualToString:@"YTMWatchView"]) continue;
        long long layout = [objc_getAssociatedObject(view, YTMGlassWatchLayoutKey) longLongValue];
        return layout != 0 && layout != 1 && layout != 6;
    }
    return NO;
}

static BOOL YTMGlassDuoBarShowing(UIView *bar) {
    // Music hides its bar while the full player is open.
    UIView *content = bar.superview;
    if ([content respondsToSelector:@selector(pivotBarVisible)] &&
        !((BOOL (*)(id, SEL))objc_msgSend)(content, @selector(pivotBarVisible))) return NO;
    if (YTMGlassPlayerCoversTabs(bar)) return NO;
    if (![objc_getAssociatedObject(bar, YTMGlassDuoParkedKey) boolValue]) return DUOViewShowing(bar);
    if (bar.window == nil) return NO;
    for (UIView *current = bar; current != nil; current = current.superview) {
        if (current.hidden || current.alpha < 0.01) return NO;
    }
    return YES;
}

static void YTMGlassSetDuoParked(UIView *bar, BOOL parked) {
    if ([objc_getAssociatedObject(bar, YTMGlassDuoParkedKey) boolValue] == parked) return;
    objc_setAssociatedObject(bar, YTMGlassDuoParkedKey, @(parked), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [bar.superview setNeedsLayout];
    // The player lays its minimized frame out for the current layout again.
    for (UIView *view in bar.superview.subviews) {
        if (![NSStringFromClass(view.class) isEqualToString:@"YTMWatchView"]) continue;
        [view setNeedsLayout];
        SEL relayout = @selector(layoutMiniPlayerFramesForLayout:);
        id layout = [view respondsToSelector:@selector(currentLayout)] ? [view valueForKey:@"currentLayout"] : nil;
        if (layout != nil && [view respondsToSelector:relayout])
            ((void (*)(id, SEL, long long))objc_msgSend)(view, relayout, [layout longLongValue]);
    }
}

static void YTMGlassUpdateDuoTabs(UIView *bar) {
    BOOL enabled = YTMGlassFeatureEnabled(YTMGlassDuoNativeTabBarKey);
    BOOL showing = YTMGlassDuoBarShowing(bar);
    NSArray<UIView *> *items = enabled && showing ? YTMGlassBarItems(bar) : @[];
    NSInteger edge = DUOVerticalBarEdge(bar.window);
    // Unfolded portrait has no vertical bar; on a Duo the system's floating
    // bottom tab bar takes YouTube's tabs there, so every pose has the same
    // bar. Other iPhones keep YouTube's own bar.
    DUOObserveHinge(bar);
    BOOL bottomBar = DUOIsDuo();
    if (items.count == 0 || (edge == 0 && !bottomBar)) {
        YTMGlassLogDuoDecision(bar, [NSString stringWithFormat:@"youtube column: enabled=%d showing=%d items=%lu edge=%ld alpha=%.2f hidden=%d",
                                   enabled, showing, (unsigned long)items.count, (long)edge, bar.alpha, bar.hidden]);
        if (YTMGlassDuoBar == bar || YTMGlassDuoBar == nil) [YTMGlassDuoTabs hide];
        DUOSetViewCovered(bar, NO);
        YTMGlassSetDuoParked(bar, NO);
        return;
    }
    if (YTMGlassDuoTabs == nil) {
        YTMGlassDuoIcons = [NSMutableDictionary dictionary];
        YTMGlassDuoSelectedIcons = [NSMutableDictionary dictionary];
        YTMGlassDuoTabs = [[DUOMirroredTabBar alloc] initWithSelectHandler:^(NSUInteger index) {
            UIView *item = index < YTMGlassDuoItems.count
                ? (__bridge UIView *)[YTMGlassDuoItems pointerAtIndex:index] : nil;
            if (item != nil) YTMGlassSelectPivotItem(item);
        }];
    }
    YTMGlassDuoBar = bar;
    YTMGlassDuoItems = [NSPointerArray weakObjectsPointerArray];
    NSMutableArray<DUOMirroredTab *> *tabs = [NSMutableArray array];
    NSUInteger selectedIndex = NSNotFound;
    for (UIView *item in items) {
        NSString *title = YTMGlassItemTitle(item);
        BOOL selected = YTMGlassItemSelected(item);
        if (selected) selectedIndex = tabs.count;
        UIImage *image = YTMGlassItemImage(item);
        if (image != nil) (selected ? YTMGlassDuoSelectedIcons : YTMGlassDuoIcons)[title] = image;
        [tabs addObject:[DUOMirroredTab tabWithTitle:title
                                               image:YTMGlassDuoIcons[title]
                                       selectedImage:YTMGlassDuoSelectedIcons[title]]];
        [YTMGlassDuoItems addPointer:(__bridge void *)item];
    }
    YTMGlassDuoTabs.showsBottomBar = bottomBar;
    BOOL shown = [YTMGlassDuoTabs showTabs:tabs selectedIndex:selectedIndex inWindow:bar.window];
    YTMGlassLogDuoDecision(bar, [NSString stringWithFormat:@"%@: %lu tabs, edge=%ld",
                               shown ? @"system bar" : @"youtube column (system bar refused)",
                               (unsigned long)tabs.count, (long)edge]);
    DUOSetViewCovered(bar, shown);
    YTMGlassSetDuoParked(bar, shown);
}

// Layout runs often; update once per run loop turn.
static void YTMGlassScheduleDuoTabs(UIView *bar) {
    static NSHashTable<UIView *> *pending;
    if (pending == nil) pending = [NSHashTable weakObjectsHashTable];
    if ([pending containsObject:bar]) return;
    [pending addObject:bar];
    __weak UIView *weakBar = bar;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *strongBar = weakBar;
        if (strongBar == nil) return;
        [pending removeObject:strongBar];
        YTMGlassUpdateDuoTabs(strongBar);
    });
}

static UIView *YTMGlassFloatingBarAncestor(UIView *view) {
    for (UIView *current = view; current != nil; current = current.superview) {
        if ([NSStringFromClass(current.class) isEqualToString:@"YTPivotBarView"]) return current;
    }
    return nil;
}

#pragma mark - Hooks

static IMP YTMGlassOrigFloatingLayout;
static IMP YTMGlassOrigFloatingMoveToWindow;

static void YTMGlassFloatingLayout(UIView *self, SEL _cmd) {
    ((void (*)(id, SEL))YTMGlassOrigFloatingLayout)(self, _cmd);
    YTMGlassScheduleDuoTabs(self);
}

static void YTMGlassFloatingMoveToWindow(UIView *self, SEL _cmd) {
    if (YTMGlassOrigFloatingMoveToWindow) ((void (*)(id, SEL))YTMGlassOrigFloatingMoveToWindow)(self, _cmd);
    YTMGlassScheduleDuoTabs(self);
}

// Music lays its pages and mini player out above its bar; with the bar parked
// below the screen they take the space it used.
static IMP YTMGlassOrigContentPivotFrame;
static CGRect YTMGlassContentPivotFrame(UIView *self, SEL _cmd) {
    CGRect frame = ((CGRect (*)(id, SEL))YTMGlassOrigContentPivotFrame)(self, _cmd);
    UIView *bar = [self respondsToSelector:@selector(pivotBarView)]
        ? ((UIView *(*)(id, SEL))objc_msgSend)(self, @selector(pivotBarView)) : nil;
    if (bar != nil && [objc_getAssociatedObject(bar, YTMGlassDuoParkedKey) boolValue]) {
        frame.origin.y = CGRectGetHeight(self.bounds);
    }
    return frame;
}

static UIView *YTMGlassContentPivotBar(UIView *content) {
    UIView *bar = [content respondsToSelector:@selector(pivotBarView)]
        ? ((UIView *(*)(id, SEL))objc_msgSend)(content, @selector(pivotBarView)) : nil;
    return [objc_getAssociatedObject(bar, YTMGlassDuoParkedKey) boolValue] ? bar : nil;
}

static IMP YTMGlassOrigContentInsets;
static UIEdgeInsets YTMGlassContentInsets(UIView *self, SEL _cmd) {
    UIEdgeInsets insets = ((UIEdgeInsets (*)(id, SEL))YTMGlassOrigContentInsets)(self, _cmd);
    UIView *bar = YTMGlassContentPivotBar(self);
    if (bar != nil) insets.bottom = MAX(0.0, insets.bottom - CGRectGetHeight(bar.bounds));
    return insets;
}

// With pages under the column, lists still keep its inset and center their
// full-width rows in what's left. Cancel it on the sides.
static BOOL YTMGlassDuoPagesFullWidth(UIView *view) {
    if (!DUOIsDuo() || !YTMGlassFeatureEnabled(@"YTMGlass.Preference.Music.DuoLayout")) return NO;
    if (view.window == nil || DUOVerticalBarEdge(view.window) == 0) return NO;
    for (UIView *current = view.superview; current != nil; current = current.superview) {
        if ([NSStringFromClass(current.class) isEqualToString:@"YTMContentView"])
            return YTMGlassContentPivotBar(current) == nil;
    }
    return NO;
}

static IMP YTMGlassOrigListLayout;
static void YTMGlassListLayout(UIScrollView *self, SEL _cmd) {
    ((void (*)(id, SEL))YTMGlassOrigListLayout)(self, _cmd);
    if (!YTMGlassDuoPagesFullWidth(self)) return;
    UIEdgeInsets safe = self.safeAreaInsets;
    UIEdgeInsets inset = self.contentInset;
    if (inset.left != -safe.left || inset.right != -safe.right) {
        inset.left = -safe.left;
        inset.right = -safe.right;
        self.contentInset = inset;
    }
}

// Called after YTMContentView's layout (hooked in MusicInterfaceHooks.mm).
extern "C" void YTMGlassDuoContentLayout(UIView *self) {
    if (!DUOIsDuo() || DUOVerticalBarEdge(self.window) == 0) return;
    BOOL parked = YTMGlassContentPivotBar(self) != nil;
    // The side tabs need the layout; with Music's own bar it's a setting.
    if (!parked && !YTMGlassFeatureEnabled(@"YTMGlass.Preference.Music.DuoLayout")) {
        return;
    }
    UIView *browse = [self respondsToSelector:@selector(browseView)]
        ? ((UIView *(*)(id, SEL))objc_msgSend)(self, @selector(browseView)) : nil;
    UIView *container = browse.superview == self ? browse : nil;
    for (UIView *view in self.subviews) {
        if ([NSStringFromClass(view.class) isEqualToString:@"YTMBrowseContainerView"]) container = view;
    }
    if (container == nil) return;
    NSInteger edge = DUOVerticalBarEdge(self.window);
    // Music sizes rows to the page width but lays them out inside the safe
    // area, so with the column as a safe-area inset every row hung half the
    // column off each side.
    if (parked) {
        // The side tabs fill the column, so pages stop at it.
        CGRect frame = self.bounds;
        if (edge == 2) frame.size.width -= DUOVerticalBarColumnWidth;
        else if (edge == 1) { frame.origin.x += DUOVerticalBarColumnWidth; frame.size.width -= DUOVerticalBarColumnWidth; }
        if (!CGRectEqualToRect(container.frame, frame)) container.frame = frame;
    } else {
        // Pages run the full width, under the column, without its inset.
        CGRect frame = container.frame;
        frame.origin.x = 0.0;
        frame.size.width = CGRectGetWidth(self.bounds);
        if (!CGRectEqualToRect(container.frame, frame)) container.frame = frame;
    }
    UIViewController *pages = nil;
    for (UIResponder *responder = container.subviews.firstObject; responder != nil; responder = responder.nextResponder) {
        if ([responder isKindOfClass:[UIViewController class]]) { pages = (UIViewController *)responder; break; }
    }
    UIEdgeInsets extra = UIEdgeInsetsZero;
    if (!parked && edge == 2) extra.right = -DUOVerticalBarColumnWidth;
    else if (!parked && edge == 1) extra.left = -DUOVerticalBarColumnWidth;
    if (pages != nil && !UIEdgeInsetsEqualToEdgeInsets(pages.additionalSafeAreaInsets, extra))
        pages.additionalSafeAreaInsets = extra;
    YTMGlassDebugLog(@"duo-tabs", @"content insets %@ browse %@", NSStringFromUIEdgeInsets(YTMGlassContentInsets(self, @selector(contentInsets))),
                   NSStringFromCGRect(container.frame));
}

// The player's minimized frame: no bar to sit above, and it stops short of the
// vertical bar's column.
static BOOL YTMGlassWatchBarParked(UIView *watch) {
    UIView *bar = [watch respondsToSelector:@selector(pivotBarView)]
        ? ((UIView *(*)(id, SEL))objc_msgSend)(watch, @selector(pivotBarView)) : nil;
    return [objc_getAssociatedObject(bar, YTMGlassDuoParkedKey) boolValue];
}

static IMP YTMGlassOrigWatchPivotHeight;
static double YTMGlassWatchPivotHeight(UIView *self, SEL _cmd) {
    if (YTMGlassWatchBarParked(self)) return 0.0;
    return ((double (*)(id, SEL))YTMGlassOrigWatchPivotHeight)(self, _cmd);
}

// Where the lowered mini player's top edge is (window points), or 0 when the
// mini player wasn't lowered. Pages' "+ New" button keeps clear of it.
static CGFloat YTMGlassLoweredMiniTop;

// Music places the mini player at miniPlayerBottomOffset: the view's height
// minus pivotBarHeight, the mini player's 64, the network bar, the page
// insets provider's additionalStickyBottomInset (when _enablePebblesSupport
// is on) and 8 more for the floating mini player style. With the floating
// tab bar the provider's inset is the bar again, so the bar is counted twice
// and the mini player sits a whole bar too high. Give that inset back.
static BOOL YTMGlassMiniCorrected;

static BOOL YTMGlassWatchBoolIvar(id view, const char *name) {
    Ivar ivar = class_getInstanceVariable(object_getClass(view), name);
    if (ivar == NULL) return NO;
    const char *type = ivar_getTypeEncoding(ivar);
    if (type == NULL || (type[0] != 'B' && type[0] != 'c')) return NO;
    return *((unsigned char *)(__bridge void *)view + ivar_getOffset(ivar)) != 0;
}

// What MusicInterfaceHooks.mm adds to additionalStickyBottomInset.
extern double YTMGlassStickyInsetAdded(void);

static IMP YTMGlassOrigMiniBottomOffset;
static double YTMGlassMiniBottomOffset(UIView *self, SEL _cmd) {
    double offset = ((double (*)(id, SEL))YTMGlassOrigMiniBottomOffset)(self, _cmd);
    YTMGlassMiniCorrected = NO;
    if (YTMGlassWatchBarParked(self) || !YTMGlassWatchBoolIvar(self, "_enablePebblesSupport")) return offset;
    Ivar providerIvar = class_getInstanceVariable(object_getClass(self), "_pageInsetsProvider");
    id provider = providerIvar != NULL ? object_getIvar(self, providerIvar) : nil;
    SEL stickySel = NSSelectorFromString(@"additionalStickyBottomInset");
    if (![provider respondsToSelector:stickySel] || ![self respondsToSelector:@selector(pivotBarHeight)]) return offset;
    double sticky = ((double (*)(id, SEL))objc_msgSend)(provider, stickySel);
    double bar = ((double (*)(id, SEL))objc_msgSend)(self, @selector(pivotBarHeight));
    static double lastSticky = -1;
    if (fabs(sticky - lastSticky) > 0.5) {
        YTMGlassDebugLog(@"miniplayer", @"bottom offset %.0f, bar %.0f, sticky inset %.0f, floating mini %d",
                       offset, bar, sticky, YTMGlassWatchBoolIvar(self, "_enableFloatingMiniPlayer"));
        lastSticky = sticky;
    }
    // Our own padding always comes back in full: the bar's height varies by
    // phone and Display Zoom, so it can't be matched against the padding.
    double extra = bar > 0.0 ? YTMGlassStickyInsetAdded() : 0.0;
    double rest = sticky - extra;
    if (bar > 0.0 && fabs(rest - bar) < 1.0) extra += rest;
    if (extra <= 0.0) return offset;
    YTMGlassMiniCorrected = YES;
    return offset + extra;
}

extern CGFloat YTMGlassBarWidth(UIView *watch);
extern CGRect YTMGlassPlayerDock(UIView *watch);
extern void YTMGlassFitMini(UIView *mini, CGFloat width, CGFloat dockHeight);

static IMP YTMGlassOrigWatchMinimizedFrame;
static CGRect YTMGlassWatchMinimizedFrame(UIView *self, SEL _cmd, long long layout) {
    CGRect frame = ((CGRect (*)(id, SEL, long long))YTMGlassOrigWatchMinimizedFrame)(self, _cmd, layout);
    if (!YTMGlassWatchBarParked(self)) {
        if (layout == 1 && !DUOIsDuo()) {
            CGFloat width = YTMGlassBarWidth(self);
            if (width > 0 && width + 8.0 <= CGRectGetWidth(frame)) {
                // The glass sits 4pt inside the container on each side.
                frame.origin.x = CGRectGetMidX(frame) - (width + 8.0) * 0.5;
                frame.size.width = width + 8.0;
                CGRect dock = YTMGlassPlayerDock(self);
                if (CGRectIsEmpty(dock)) {
                    frame.origin.y -= 2.0;
                } else {
                    // Preserve the native touch row while matching the visible glass.
                    frame.origin.x = CGRectGetMinX(dock) - 4.0;
                    frame.origin.y = CGRectGetMidY(dock) - CGRectGetHeight(frame) * 0.5;
                }
            }
        }
        // Remember where the corrected mini player sits, for Library's
        // "+ New" button below.
        if (layout == 1) YTMGlassLoweredMiniTop = YTMGlassMiniCorrected ? CGRectGetMinY([self convertRect:frame toView:nil]) : 0;
        return frame;
    }
    NSInteger edge = DUOVerticalBarEdge(self.window);
    if (edge == 2) frame.size.width -= DUOVerticalBarColumnWidth;
    else if (edge == 1) { frame.origin.x += DUOVerticalBarColumnWidth; frame.size.width -= DUOVerticalBarColumnWidth; }
    // Clear of the home indicator now that no bar sits under it.
    frame.origin.y -= self.window.safeAreaInsets.bottom;
    return frame;
}

// The mini player keeps its full width inside the shortened frame unless told.
static IMP YTMGlassOriginalLayoutMini;
static void YTMGlassLayoutMini(UIView *self, SEL cmd, long long layout) {
    ((void (*)(id, SEL, long long))YTMGlassOriginalLayoutMini)(self, cmd, layout);
    if (![self respondsToSelector:@selector(miniPlayerView)]) return;
    UIView *mini = ((UIView *(*)(id, SEL))objc_msgSend)(self, @selector(miniPlayerView));
    if (!mini) return;
    CGFloat width = layout == 1 ? YTMGlassBarWidth(self) : 0;
    CGFloat height = width > 0 ? CGRectGetHeight(YTMGlassPlayerDock(self)) : 0;
    YTMGlassFitMini(mini, width, height);
    if (width > 0) [mini layoutIfNeeded];
}

static IMP YTMGlassOrigWatchLayoutMini;
static void YTMGlassWatchLayoutMini(UIView *self, SEL _cmd, long long layout) {
    ((void (*)(id, SEL, long long))YTMGlassOrigWatchLayoutMini)(self, _cmd, layout);
    NSNumber *previous = objc_getAssociatedObject(self, YTMGlassWatchLayoutKey);
    if (previous == nil || previous.longLongValue != layout) {
        objc_setAssociatedObject(self, YTMGlassWatchLayoutKey, @(layout), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIView *bar = [self respondsToSelector:@selector(pivotBarView)]
            ? ((UIView *(*)(id, SEL))objc_msgSend)(self, @selector(pivotBarView)) : nil;
        if (bar != nil) YTMGlassScheduleDuoTabs(bar);
    }
    if (!YTMGlassWatchBarParked(self)) return;
    UIView *mini = [self respondsToSelector:@selector(miniPlayerView)]
        ? ((UIView *(*)(id, SEL))objc_msgSend)(self, @selector(miniPlayerView)) : nil;
    UIView *box = mini.superview;
    if (box != nil && CGRectGetWidth(mini.frame) > CGRectGetWidth(box.bounds)) {
        CGRect frame = mini.frame;
        frame.size.width = CGRectGetWidth(box.bounds);
        mini.frame = frame;
    }
}

static IMP YTMGlassOrigContentSetPivotVisible;
static void YTMGlassContentSetPivotVisible(UIView *self, SEL _cmd, BOOL visible) {
    ((void (*)(id, SEL, BOOL))YTMGlassOrigContentSetPivotVisible)(self, _cmd, visible);
    UIView *bar = [self respondsToSelector:@selector(pivotBarView)]
        ? ((UIView *(*)(id, SEL))objc_msgSend)(self, @selector(pivotBarView)) : nil;
    if (bar != nil) YTMGlassScheduleDuoTabs(bar);
}

// The full player fills the screen, but its top bar's right-hand buttons would
// sit under the camera and status items, so the bar stops at their column.
static UIView *YTMGlassFindView(UIView *root, NSString *className, NSInteger depth) {
    if (depth < 0) return nil;
    for (UIView *view in root.subviews) {
        if ([NSStringFromClass(view.class) isEqualToString:className]) return view;
        UIView *found = YTMGlassFindView(view, className, depth - 1);
        if (found != nil) return found;
    }
    return nil;
}

static IMP YTMGlassOrigWatchLayoutHeader;
static void YTMGlassWatchLayoutHeader(UIView *self, SEL _cmd, long long layout) {
    ((void (*)(id, SEL, long long))YTMGlassOrigWatchLayoutHeader)(self, _cmd, layout);
    if (!DUOIsDuo() || !YTMGlassFeatureEnabled(YTMGlassDuoNativeTabBarKey)) return;
    NSInteger edge = DUOVerticalBarEdge(self.window);
    if (edge == 0) return;
    UIView *header = YTMGlassFindView(self, @"YTMPlayerHeaderView", 4);
    if (header == nil) return;
    CGRect inWatch = [header.superview convertRect:header.frame toView:self];
    CGFloat column = DUOVerticalBarColumnWidth;
    CGRect frame = header.frame;
    if (edge == 2 && CGRectGetMaxX(inWatch) > CGRectGetWidth(self.bounds) - column) {
        frame.size.width -= CGRectGetMaxX(inWatch) - (CGRectGetWidth(self.bounds) - column);
    } else if (edge == 1 && CGRectGetMinX(inWatch) < column) {
        CGFloat shift = column - CGRectGetMinX(inWatch);
        frame.origin.x += shift;
        frame.size.width -= shift;
    }
    if (!CGRectEqualToRect(frame, header.frame)) header.frame = frame;
}

// Music leaves the "+ New" button on Library where its floating tab bar
// layout expects the mini player to sit higher. With the mini player back on
// the bar, lift the button above it, 20 points clear like Music's own layout.
static UIButton *YTMGlassFindNewButton(UIView *root, int depth) {
    static Class button, wrapper;
    if (button == Nil) { button = NSClassFromString(@"MDCButton"); wrapper = NSClassFromString(@"UICollectionViewControllerWrapperView"); }
    if (root == nil || depth > 6) return nil;
    for (UIView *sub in root.subviews) {
        if (button != Nil && [sub isMemberOfClass:button] && [sub.superview isKindOfClass:wrapper] &&
            CGRectGetHeight(sub.bounds) <= 64.0) return (UIButton *)sub;
        UIButton *found = YTMGlassFindNewButton(sub, depth + 1);
        if (found != nil) return found;
    }
    return nil;
}

static IMP YTMGlassOrigNewButtonSetFrame;
static void YTMGlassNewButtonSetFrame(UIView *self, SEL _cmd, CGRect frame) {
    static Class wrapper;
    if (wrapper == Nil) wrapper = NSClassFromString(@"UICollectionViewControllerWrapperView");
    UIView *parent = self.superview;
    if (YTMGlassLoweredMiniTop > 0 && parent.window != nil && [parent isKindOfClass:wrapper] &&
        [self isMemberOfClass:NSClassFromString(@"MDCButton")] && CGRectGetHeight(frame) <= 64.0) {
        CGFloat bottom = CGRectGetMaxY([parent convertRect:frame toView:nil]);
        CGFloat limit = YTMGlassLoweredMiniTop - 20.0;
        if (bottom > limit + 0.5) {
            frame.origin.y -= bottom - limit;
            YTMGlassDebugLog(@"miniplayer", @"new button set to y=%.0f (mini top %.0f)", CGRectGetMinY(frame), YTMGlassLoweredMiniTop);
        }
    }
    ((void (*)(id, SEL, CGRect))YTMGlassOrigNewButtonSetFrame)(self, _cmd, frame);
}

static IMP YTMGlassOrigTabViewLayout;
static void YTMGlassTabViewLayout(UIView *self, SEL _cmd) {
    ((void (*)(id, SEL))YTMGlassOrigTabViewLayout)(self, _cmd);
    if (YTMGlassLoweredMiniTop <= 0 || self.window == nil) return;
    UIButton *newButton = YTMGlassFindNewButton(self, 0);
    if (newButton == nil || newButton.hidden || newButton.superview == nil) return;
    CGRect inWindow = [newButton.superview convertRect:newButton.frame toView:nil];
    CGFloat limit = YTMGlassLoweredMiniTop - 20.0;
    if (CGRectGetMaxY(inWindow) <= limit + 0.5) return;
    CGRect frame = newButton.frame;
    frame.origin.y -= CGRectGetMaxY(inWindow) - limit;
    newButton.frame = frame;
    YTMGlassDebugLog(@"miniplayer", @"new button lifted to y=%.0f (mini top %.0f)", CGRectGetMinY(frame), YTMGlassLoweredMiniTop);
}

// Called from TabBarHooks.mm's setSelected: hook (a method is hooked once).
void YTMGlassDuoTabsSelectionChanged(UIView *item) {
    if (!DUOIsDuo()) return;
    UIView *bar = YTMGlassFloatingBarAncestor(item);
    if (bar != nil) YTMGlassScheduleDuoTabs(bar);
}

void YTMGlassInstallDuoTabBarHooks(void) {
    if (NSClassFromString(@"YTPivotBarView") == Nil) return;
    if (!DUOIsDuo()) {
        YTMGlassInstallInstanceHook(@"YTMWatchView", @"layoutMiniPlayerForLayout:",
                                  (IMP)YTMGlassLayoutMini, &YTMGlassOriginalLayoutMini);
        YTMGlassInstallInstanceHook(@"YTMWatchView", @"minimizedContainerFrameForLayout:",
                                  (IMP)YTMGlassWatchMinimizedFrame, &YTMGlassOrigWatchMinimizedFrame);
        YTMGlassInstallInstanceHook(@"YTMWatchView", @"miniPlayerBottomOffset",
                                  (IMP)YTMGlassMiniBottomOffset, &YTMGlassOrigMiniBottomOffset);
        YTMGlassInstallInstanceHook(@"YTMTabView", @"layoutSubviews",
                                  (IMP)YTMGlassTabViewLayout, &YTMGlassOrigTabViewLayout);
        YTMGlassInstallInstanceHook(@"MDCButton", @"setFrame:",
                                  (IMP)YTMGlassNewButtonSetFrame, &YTMGlassOrigNewButtonSetFrame);
        return;
    }
    YTMGlassInstallInstanceHook(@"YTPivotBarView", @"layoutSubviews",
                              (IMP)YTMGlassFloatingLayout, &YTMGlassOrigFloatingLayout);
    YTMGlassInstallInstanceHook(@"YTPivotBarView", @"didMoveToWindow",
                              (IMP)YTMGlassFloatingMoveToWindow, &YTMGlassOrigFloatingMoveToWindow);
    YTMGlassInstallInstanceHook(@"YTMContentView", @"pivotBarFrame",
                              (IMP)YTMGlassContentPivotFrame, &YTMGlassOrigContentPivotFrame);
    YTMGlassInstallInstanceHook(@"YTMWatchView", @"pivotBarHeight",
                              (IMP)YTMGlassWatchPivotHeight, &YTMGlassOrigWatchPivotHeight);
    YTMGlassInstallInstanceHook(@"YTMWatchView", @"minimizedContainerFrameForLayout:",
                              (IMP)YTMGlassWatchMinimizedFrame, &YTMGlassOrigWatchMinimizedFrame);
    YTMGlassInstallInstanceHook(@"YTMWatchView", @"miniPlayerBottomOffset",
                              (IMP)YTMGlassMiniBottomOffset, &YTMGlassOrigMiniBottomOffset);
    YTMGlassInstallInstanceHook(@"YTMTabView", @"layoutSubviews",
                              (IMP)YTMGlassTabViewLayout, &YTMGlassOrigTabViewLayout);
    YTMGlassInstallInstanceHook(@"MDCButton", @"setFrame:",
                              (IMP)YTMGlassNewButtonSetFrame, &YTMGlassOrigNewButtonSetFrame);
    YTMGlassInstallInstanceHook(@"YTMWatchView", @"layoutMiniPlayerForLayout:",
                              (IMP)YTMGlassWatchLayoutMini, &YTMGlassOrigWatchLayoutMini);
    YTMGlassInstallInstanceHook(@"YTMContentView", @"setPivotBarVisible:",
                              (IMP)YTMGlassContentSetPivotVisible, &YTMGlassOrigContentSetPivotVisible);
    YTMGlassInstallInstanceHook(@"YTMWatchView", @"layoutHeaderForLayout:",
                              (IMP)YTMGlassWatchLayoutHeader, &YTMGlassOrigWatchLayoutHeader);
    YTMGlassInstallInstanceHook(@"YTLightweightAsyncCollectionView", @"layoutSubviews",
                              (IMP)YTMGlassListLayout, &YTMGlassOrigListLayout);
    YTMGlassInstallInstanceHook(@"YTMContentView", @"contentInsets",
                              (IMP)YTMGlassContentInsets, &YTMGlassOrigContentInsets);

}
