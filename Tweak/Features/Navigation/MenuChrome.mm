#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static char MenuListKey, MenuBarKey, GlassControlKey, MenuCellKey, InkDisabledKey;

static id MenuField(id owner, const char *key) {
    if (!owner) return nil;
    Ivar ivar = class_getInstanceVariable([owner class], key);
    const char *encoding = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    return encoding && *encoding == '@' ? object_getIvar(owner, ivar) : nil;
}

static id MenuObject(id owner, NSString *key) {
    SEL selector = NSSelectorFromString(key);
    return [owner respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(owner, selector) : nil;
}

static BOOL MenuEnabled(void) {
    return YTMGlassLiquidGlassAvailable() && YTMGlassFeatureEnabled(@"YTMGlass.Preference.Glass.Menus");
}

BOOL YTMGlassIsMenuScroll(UIScrollView *scroll) {
    return objc_getAssociatedObject(scroll, &MenuListKey) != nil;
}

static void MenuEdgeVisibility(UIScrollView *list) {
    id edge = MenuObject(list, @"topEdgeEffect");
    if (!edge) return;
    BOOL hidden = list.contentOffset.y + list.adjustedContentInset.top <= 0.5;
    if ([[edge valueForKey:@"hidden"] boolValue] != hidden) [edge setValue:@(hidden) forKey:@"hidden"];
}

void YTMGlassMenuDidScroll(UIScrollView *list) {
    MenuEdgeVisibility(list);
}

// A list has its own scroll edge and must never drive the underlying Home tab.
void YTMGlassMenuEdge(UIScrollView *list, UIView *bar) {
    if (!list || !YTMGlassLiquidGlassAvailable()) return;
    id hard = MenuObject(NSClassFromString(@"UIScrollEdgeEffectStyle"), @"hardStyle");
    id edge = MenuObject(list, @"topEdgeEffect");
    if (!hard || !edge) return;
    objc_setAssociatedObject(list, &MenuListKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (![MenuObject(edge, @"style") isEqual:hard]) [edge setValue:hard forKey:@"style"];
    MenuEdgeVisibility(list);
    if (!bar || bar == list || [bar isDescendantOfView:list] || [list isDescendantOfView:bar]) return;
    id<UIInteraction> old = objc_getAssociatedObject(bar, &MenuBarKey);
    if (old && MenuObject(old, @"scrollView") == list && old.view == bar) return;
    if (old.view == bar) [bar removeInteraction:old];
    id interaction = [NSClassFromString(@"UIScrollEdgeElementContainerInteraction") new];
    if (!interaction) return;
    [interaction setValue:list forKey:@"scrollView"];
    [interaction setValue:@(UIRectEdgeTop) forKey:@"edge"];
    [bar addInteraction:interaction];
    objc_setAssociatedObject(bar, &MenuBarKey, interaction, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Disable only the extra Material / YouTube effects. UIKit still owns touch
// tracking, highlighting, accessibility, target-actions and context menus.
void YTMGlassRemoveMenuInk(UIView *view) {
    for (NSString *key in @[@"_inkView", @"_rippleView", @"_touchFeedbackView", @"_hitTargetBorderView"]) {
        UIView *ink = MenuField(view, key.UTF8String);
        if ([ink isKindOfClass:UIView.class] && !ink.hidden) ink.hidden = YES;
    }
    for (UIView *child in view.subviews) {
        NSString *name = NSStringFromClass(child.class);
        if ([name containsString:@"InkView"] || [name containsString:@"RippleView"] ||
            [name containsString:@"TouchFeedbackView"]) child.hidden = YES;
    }
    if (objc_getAssociatedObject(view, &InkDisabledKey)) return;
    objc_setAssociatedObject(view, &InkDisabledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (NSString *name in @[@"setInkColor:", @"setRippleColor:"]) {
        SEL setter = NSSelectorFromString(name);
        if ([view respondsToSelector:setter] && !objc_getAssociatedObject(view, &GlassControlKey))
            ((void (*)(id, SEL, id))objc_msgSend)(view, setter, UIColor.clearColor);
    }
}

void YTMGlassStyleMenuButton(UIButton *button) {
    if (!button || !YTMGlassLiquidGlassAvailable() || button.hidden) return;
    YTMGlassRemoveMenuInk(button);
    if (objc_getAssociatedObject(button, &GlassControlKey) && button.configuration) return;
    UIButtonConfiguration *config = MenuObject(UIButtonConfiguration.class, @"glassButtonConfiguration");
    if (!config) return;
    UIImage *icon = [button imageForState:UIControlStateNormal] ?: button.currentImage;
    NSString *title = button.currentTitle ?: button.currentAttributedTitle.string;
    if (!icon && !title.length) return;
    config.image = icon;
    config.title = title;
    config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    config.baseForegroundColor = UIColor.labelColor;
    config.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightMedium];
    if (title.length) {
        config.imagePadding = 8;
        config.buttonSize = UIButtonConfigurationSizeLarge;
    } else config.contentInsets = NSDirectionalEdgeInsetsMake(0, 0, 0, 0);
    objc_setAssociatedObject(button, &GlassControlKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    button.backgroundColor = UIColor.clearColor;
    button.clipsToBounds = NO;
    button.configuration = config;
}

static void MenuClear(UIView *v) {
    if (![v isKindOfClass:UIView.class]) return;
    if (v.backgroundColor && CGColorGetAlpha(v.backgroundColor.CGColor) > 0) v.backgroundColor = UIColor.clearColor;
    if (v.opaque) v.opaque = NO;
    if (v.layer.shadowOpacity > 0) v.layer.shadowOpacity = 0;
}

static void MenuToolbar(UIView *bar) {
    if (!bar || bar.hidden || [bar isKindOfClass:UINavigationBar.class]) return;
    MenuClear(bar);
    bar.clipsToBounds = NO;
    NSMutableArray *queue = [NSMutableArray arrayWithObject:bar];
    for (NSUInteger i = 0; i < queue.count && i < 70; ++i) {
        UIView *v = queue[i];
        if (v.hidden || [v isKindOfClass:UIScrollView.class] || [v isKindOfClass:UIVisualEffectView.class]) continue;
        if ([v isKindOfClass:UIButton.class]) {
            UIButton *button = (UIButton *)v;
            YTMGlassStyleMenuButton(button);
            if (!button.currentTitle.length && button.currentImage && button.translatesAutoresizingMaskIntoConstraints &&
                CGAffineTransformIsIdentity(v.transform) && v.bounds.size.width >= 28 && v.bounds.size.width <= 56 &&
                v.superview.bounds.size.height >= 44 && v.superview.bounds.size.width >= 44) {
                CGRect rect = CGRectMake(0, 0, 44, 44);
                if (!CGRectEqualToRect(v.bounds, rect)) v.bounds = rect;
            }
            continue;
        }
        NSString *name = NSStringFromClass(v.class);
        if ([name containsString:@"BarBackground"] || [name containsString:@"HeaderBackground"] ||
            [name containsString:@"StatusBarView"] || [name hasSuffix:@"NavigationBar"]) MenuClear(v);
        if ([name containsString:@"InkView"] || [name containsString:@"RippleView"]) v.hidden = YES;
        [queue addObjectsFromArray:v.subviews];
    }
}

// Keep Music's collection and data source alive for settings that change
// remotely. Use UIKit content for text rows, preserving live accessories.
static void MenuSettingsCell(UICollectionViewCell *cell) {
    if (!MenuEnabled() || !cell.window) return;
    YTMGlassRemoveMenuInk(cell);
    UILabel *title = MenuField(cell, "_titleLabel");
    UILabel *detail = MenuField(cell, "_detailTextLabel");
    UILabel *subtitle = MenuField(cell, "_titleDescriptionLabel");
    UIImageView *image = MenuField(cell, "_thumbnailImageView");
    UIListContentView *content = objc_getAssociatedObject(cell, &MenuCellKey);
    BOOL custom = [cell isKindOfClass:NSClassFromString(@"YTMSliderSettingsCell")] ||
        [cell isKindOfClass:NSClassFromString(@"YTMAsyncBooleanSettingsCell")] ||
        (subtitle.userInteractionEnabled && subtitle.text.length && !subtitle.hidden);
    BOOL simple = !custom && title.text.length && !title.hidden && cell.contentView.bounds.size.width > 100;
    if (!simple) {
        if (content) {
            content.hidden = YES;
            title.alpha = detail.alpha = subtitle.alpha = 1;
        }
        return;
    }
    CGFloat left = cell.contentView.layoutMargins.left;
    CGFloat right = cell.contentView.bounds.size.width - cell.contentView.layoutMargins.right;
    for (NSString *key in @[@"_switch", @"_checkmarkImageView", @"_errorIndicatorImageView", @"_spinner", @"_thumbnailImageView"]) {
        UIView *item = MenuField(cell, key.UTF8String);
        if (![item isKindOfClass:UIView.class] || !item.superview || item.hidden || item.alpha <= 0.01 ||
            item.bounds.size.width <= 0 || (item == image && !image.image)) continue;
        if ([item isKindOfClass:UIActivityIndicatorView.class] && ![(UIActivityIndicatorView *)item isAnimating]) continue;
        CGRect frame = [item convertRect:item.bounds toView:cell.contentView];
        if (CGRectGetMidX(frame) < cell.bounds.size.width / 2) left = MAX(left, CGRectGetMaxX(frame) + 8);
        else right = MIN(right, CGRectGetMinX(frame) - 8);
    }
    NSString *caption = subtitle.hidden ? nil : subtitle.text;
    NSString *value = detail.hidden ? nil : detail.text;
    UIListContentConfiguration *config = value.length && !caption.length ?
        [UIListContentConfiguration valueCellConfiguration] : [UIListContentConfiguration subtitleCellConfiguration];
    config.text = title.text;
    config.secondaryText = caption.length ? caption : value;
    config.textProperties.numberOfLines = 0;
    config.secondaryTextProperties.numberOfLines = 0;
    config.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(0,0,0,0);
    config.prefersSideBySideTextAndSecondaryText = value.length > 0 && !caption.length;
    if (!content) {
        content = [[UIListContentView alloc] initWithConfiguration:config];
        content.userInteractionEnabled = NO;
        content.accessibilityElementsHidden = YES;
        [cell.contentView addSubview:content];
        objc_setAssociatedObject(cell, &MenuCellKey, content, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (![content.configuration isEqual:config]) content.configuration = config;
    CGRect bounds = CGRectMake(left, 0, MAX(0, right - left), cell.contentView.bounds.size.height);
    if (!CGRectEqualToRect(content.frame, bounds)) content.frame = bounds;
    BOOL fits = bounds.size.width >= 80 && !(value.length && caption.length) &&
        [content sizeThatFits:bounds.size].height <= bounds.size.height + 1;
    content.hidden = !fits;
    title.alpha = detail.alpha = subtitle.alpha = fits ? 0 : 1;
}

static IMP OriginalMusicCellLayout;
static void MusicCellLayout(UICollectionViewCell *cell, SEL cmd) {
    ((void (*)(id, SEL))OriginalMusicCellLayout)(cell, cmd);
    MenuSettingsCell(cell);
}

void YTMGlassStyleMenuPage(UIViewController *page, UIView *header) {
    if (!MenuEnabled() || !page.viewIfLoaded.window) return;
    UIView *root = page.viewIfLoaded;
    NSMutableArray *queue = [NSMutableArray arrayWithObject:root];
    UIScrollView *list = nil;
    CGFloat largest = 0;
    BOOL sheet = [page isKindOfClass:NSClassFromString(@"YTBottomSheetController")] ||
                 [page isKindOfClass:NSClassFromString(@"YTContextualSheetViewController")];
    for (NSUInteger i = 0; i < queue.count && i < 180; ++i) {
        UIView *v = queue[i];
        if (v.hidden || v.alpha <= 0.01 || [v isKindOfClass:UIVisualEffectView.class]) continue;
        NSString *name = NSStringFromClass(v.class);
        if ([v isKindOfClass:UIScrollView.class] && ![v isKindOfClass:UITextView.class]) {
            CGFloat area = v.bounds.size.width * v.bounds.size.height;
            if (v.bounds.size.width >= root.bounds.size.width * 0.6 && area > largest) {
                largest = area;
                list = (UIScrollView *)v;
            }
        }
        if ([name containsString:@"Footer"] || [name containsString:@"BottomBar"] ||
            [name containsString:@"BottomShadow"] || [name containsString:@"BottomBackground"]) {
            MenuClear(v);
            MenuClear(MenuField(v, "_backgroundView"));
            if ([name containsString:@"Shadow"] || [name containsString:@"Gradient"]) v.hidden = YES;
        }
        if ([name hasSuffix:@"NavigationBarView"] || [name hasSuffix:@"Toolbar"] ||
            [name hasSuffix:@"ActionSheetHeaderView"] || [name hasSuffix:@"HeaderNavigationView"]) {
            if (!header) header = v;
            MenuToolbar(v);
            continue;
        }
        if ([v isKindOfClass:UIButton.class]) {
            UIButton *button = (UIButton *)v;
            BOOL row = v.bounds.size.width > root.bounds.size.width * 0.7;
            if (row) {
                YTMGlassRemoveMenuInk(v);
                if (sheet && button.currentTitle.length && !button.currentAttributedTitle.length) {
                    button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
                    button.titleLabel.adjustsFontForContentSizeCategory = YES;
                }
            } else if (![name hasPrefix:@"_UI"] && ![name containsString:@"Switch"] &&
                       ![name containsString:@"Segment"] && v.bounds.size.height >= 28 &&
                       v.bounds.size.height <= 64) YTMGlassStyleMenuButton(button);
            continue;
        }
        if ([v isKindOfClass:UIControl.class] || [v isKindOfClass:UITableViewCell.class] ||
            [v isKindOfClass:UICollectionViewCell.class]) continue;
        if (queue.count < 180) [queue addObjectsFromArray:v.subviews];
    }
    if (sheet) {
        MenuClear(MenuField(page, "_stickyFooter"));
        id panel = MenuField(page, "_sheetContainer");
        MenuClear(MenuField(panel, "_stickyFooterView"));
    }
    if (header) MenuToolbar(header);
    if (list) YTMGlassMenuEdge(list, header);
}

void YTMGlassStyleWrappedMenu(UIViewController *wrapper) {
    UIViewController *page = MenuObject(wrapper, @"contentViewController");
    if (!page || !MenuEnabled()) return;
    NSString *name = NSStringFromClass(page.class);
    if ([name containsString:@"AvatarAccount"] || [name containsString:@"Player"]) return;
    if (![name containsString:@"Settings"] && ![name containsString:@"Menu"] &&
        ![name containsString:@"Picker"] && ![name containsString:@"History"] &&
        ![name containsString:@"Downloads"] && ![name containsString:@"Preferences"] &&
        ![name containsString:@"SelectDialog"]) return;
    UIView *header = MenuObject(wrapper, @"headerView");
    MenuClear(MenuObject(wrapper, @"navigationBar"));
    MenuClear(MenuObject(wrapper, @"bottomBar"));
    MenuClear(MenuObject(wrapper, @"headerNavigationView"));
    id config = MenuObject(page, @"goo_headerConfig");
    SEL background = NSSelectorFromString(@"setBackgroundColor:");
    if ([config respondsToSelector:background] && ![MenuObject(config, @"backgroundColor") isEqual:UIColor.clearColor])
        ((void (*)(id, SEL, id))objc_msgSend)(config, background, UIColor.clearColor);
    YTMGlassStyleMenuPage(page, header);
}

static void ObserveMenuPage(NSString *name) {
    SEL sel = @selector(viewDidLayoutSubviews);
    IMP *old = (IMP *)calloc(1, sizeof(IMP));
    IMP hook = imp_implementationWithBlock(^(UIViewController *page) {
        ((void (*)(id, SEL))*old)(page, sel);
        if ([page.parentViewController isKindOfClass:NSClassFromString(@"GOOHeaderViewController")])
            YTMGlassStyleWrappedMenu(page.parentViewController);
        else YTMGlassStyleMenuPage(page, nil);
    });
    if (!YTMGlassInstallInstanceHook(name, NSStringFromSelector(sel), hook, old)) {
        imp_removeBlock(hook);
        free(old);
    }
}

// Some Music action sheets use a separate sticky footer whose border and
// elevation are CALayers, not views in the scrolling list.
static void MenuActionFooter(id sheet) {
    if (!MenuEnabled()) return;
    UIView *container = MenuField(sheet, "_stickyFooterButtonContainer");
    MenuClear(container);
    for (NSString *key in @[@"_stickyFooterShadowLayer", @"_stickyFooterButtonBorder"]) {
        CALayer *layer = MenuField(sheet, key.UTF8String);
        if ([layer isKindOfClass:CALayer.class] && !layer.hidden) layer.hidden = YES;
    }
    UIView *tapArea = MenuField(sheet, "_stickyFooterButtonTapArea");
    if ([tapArea isKindOfClass:UIView.class]) {
        MenuClear(tapArea);
        YTMGlassRemoveMenuInk(tapArea);
    }
    UIView *button = MenuField(sheet, "_stickyFooterButton");
    if ([button isKindOfClass:UIButton.class]) YTMGlassStyleMenuButton((UIButton *)button);
    else if ([button isKindOfClass:UIView.class]) MenuToolbar(button);
    UIScrollView *scroll = MenuField(sheet, "_dialogContainerScrollView");
    if ([scroll isKindOfClass:UIScrollView.class]) YTMGlassMenuEdge(scroll, MenuField(sheet, "_headerView"));
}

static IMP OriginalFooterSetup, OriginalFooterElevation, OriginalActionLayout;
static void MenuFooterSetup(id sheet, SEL cmd) {
    ((void (*)(id, SEL))OriginalFooterSetup)(sheet, cmd);
    MenuActionFooter(sheet);
}
static void MenuActionLayout(id sheet, SEL cmd) {
    ((void (*)(id, SEL))OriginalActionLayout)(sheet, cmd);
    MenuActionFooter(sheet);
}
static void MenuFooterElevation(id sheet, SEL cmd, BOOL elevated) {
    ((void (*)(id, SEL, BOOL))OriginalFooterElevation)(sheet, cmd, MenuEnabled() ? NO : elevated);
    MenuActionFooter(sheet);
}

__attribute__((constructor)) static void InstallMusicMenuChrome(void) {
    if (!YTMGlassLiquidGlassAvailable()) return;
    YTMGlassInstallInstanceHook(@"YTActionSheetController", @"setupStickyFooterIfNeeded",
                                (IMP)MenuFooterSetup, &OriginalFooterSetup);
    YTMGlassInstallInstanceHook(@"YTActionSheetController", @"setStickyFooterButtonElevated:",
                                (IMP)MenuFooterElevation, &OriginalFooterElevation);
    YTMGlassInstallInstanceHook(@"YTMActionSheetController", @"actionSheetDialogViewControllerViewWillLayoutSubviews",
                                (IMP)MenuActionLayout, &OriginalActionLayout);
    YTMGlassInstallInstanceHook(@"YTMSettingsCell", @"layoutSubviews", (IMP)MusicCellLayout, &OriginalMusicCellLayout);
    for (NSString *name in @[@"YTMBaseSettingsViewController", @"YTMSettingsViewController",
                             @"YTMSettingsResponseViewController", @"YTMParentSettingsViewController",
                             @"YTMCollaborationSettingsViewController", @"YTMCollaborationSettingsResponseViewController",
                             @"YTMSettingsExperimentsViewController", @"YTMPostCreationDialogViewController",
                             @"YTMPlaylistSearchViewController", @"YTActionSheetDialogViewController",
                             @"YTMWatchPageEngagementPanelViewController"]) ObserveMenuPage(name);
}
