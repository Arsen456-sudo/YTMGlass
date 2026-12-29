#import "../YTMGlass.h"
#import "../Runtime/Hooking.h"
#import "../UI/Assets.h"
#import "../Features/Downloads/DownloadLog.h"
#import "YTMGlassRootOptionsController.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Adds a YTMGlass row to the account menu (tap your avatar).

static IMP OriginalSetAccountButtons;

static UIViewController *YTMGlassOwningController(UIView *view) {
    for (UIResponder *responder = view; responder != nil; responder = responder.nextResponder) {
        if ([responder isKindOfClass:[UIViewController class]]) return (UIViewController *)responder;
    }
    return nil;
}

static void YTMGlassPresentSettings(UIView *source) {
    UIViewController *presenter = YTMGlassOwningController(source);
    while (presenter.presentedViewController != nil) presenter = presenter.presentedViewController;
    if (presenter == nil) return;
    [presenter presentViewController:YTMGlassMakeSettingsNavigationController() animated:YES completion:nil];
}

static void YTMGlassSetAccountButtons(UIView *self, SEL _cmd, NSArray *upper, NSArray *lower) {
    NSMutableArray *buttons = [NSMutableArray arrayWithArray:upper ?: @[]];
    Class buttonClass = NSClassFromString(@"YTMAccountButton");
    SEL init = NSSelectorFromString(@"initWithTitle:identifier:icon:actionBlock:");
    if (buttonClass != Nil && [buttonClass instancesRespondToSelector:init]) {
        __weak UIView *weakSelf = self;
        void (^action)(BOOL) = ^(__unused BOOL finished) {
            UIView *strongSelf = weakSelf;
            if (strongSelf != nil) YTMGlassPresentSettings(strongSelf);
        };
        // Pre-colored so the menu's blue default tint can't recolor it.
        UIImage *icon = [YTMGlassGearImage() imageWithTintColor:UIColor.whiteColor
                                                 renderingMode:UIImageRenderingModeAlwaysOriginal];
        id button = ((id (*)(id, SEL, id, id, id, id))objc_msgSend)(
            [buttonClass alloc], init, @"YTMGlass", @"ytmglass", icon, action);
        if (button != nil) {
            // Match Music's own rows instead of the default blue tint.
            UIView *sample = [upper.firstObject isKindOfClass:UIView.class] ? upper.firstObject : nil;
            ((UIView *)button).tintColor = sample.tintColor ?: UIColor.labelColor;
            [buttons insertObject:button atIndex:0];
        }
    }
    ((void (*)(id, SEL, NSArray *, NSArray *))OriginalSetAccountButtons)(self, _cmd, buttons, lower);
}

// Keep Music's authenticated identity, account switcher and action blocks in place.
static IMP OriginalAccountLayout, OriginalBannerImage;
static char YTMGlassAccountBannerKey, YTMGlassAccountCloseKey, YTMGlassAccountRowKey;

static id YTMGlassAccountField(id object, const char *name) {
    if (!object) return nil;
    Ivar field = class_getInstanceVariable([object class], name);
    const char *type = field ? ivar_getTypeEncoding(field) : NULL;
    return type && *type == '@' ? object_getIvar(object, field) : nil;
}

static void YTMGlassAccountGroup(NSArray *items) {
    if (![items isKindOfClass:NSArray.class]) return;
    NSMutableArray<UIButton *> *rows = [NSMutableArray array];
    for (UIButton *item in items)
        if ([item isKindOfClass:UIButton.class] && item.superview && !item.hidden) [rows addObject:item];
    for (UIButton *item in rows) {
        CGFloat width = CGRectGetWidth(item.superview.bounds);
        CGFloat height = CGRectGetHeight(item.bounds);
        if (width < 200 || height < 24) continue;
        CGFloat margin = MAX(16, item.superview.safeAreaInsets.left + 12);
        CGRect frame = CGRectMake(margin, CGRectGetMinY(item.frame), width - margin * 2, height);
        if (!CGRectEqualToRect(frame, item.frame)) item.frame = frame;
        UIView *line = objc_getAssociatedObject(item, &YTMGlassAccountRowKey);
        if (!line) {
            line = [UIView new];
            line.userInteractionEnabled = NO;
            line.backgroundColor = UIColor.separatorColor;
            [item addSubview:line];
            objc_setAssociatedObject(item, &YTMGlassAccountRowKey, line, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            item.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
            item.titleLabel.adjustsFontForContentSizeCategory = YES;
            item.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
            item.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
            [item setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
            UIImage *icon = [item imageForState:UIControlStateNormal];
            if (icon) [item setImage:[icon imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]
                           forState:UIControlStateNormal];
            item.tintColor = UIColor.labelColor;
            item.layer.cornerCurve = kCACornerCurveContinuous;
            item.clipsToBounds = YES;
        }
        CACornerMask corners = 0;
        if (item == rows.firstObject) corners |= kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        if (item == rows.lastObject) corners |= kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        item.layer.maskedCorners = corners;
        item.layer.cornerRadius = MIN(20, height / 2);
        item.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        CGFloat pixel = 1.0 / MAX(1.0, item.window.screen.scale);
        line.frame = CGRectMake(54, height - pixel, MAX(0, frame.size.width - 54), pixel);
        line.hidden = item == rows.lastObject;
    }
}

static void YTMGlassAccountLayout(UIView *view, SEL cmd) {
    ((void (*)(id, SEL))OriginalAccountLayout)(view, cmd);
    if (!view.window || !YTMGlassLiquidGlassAvailable() || CGRectGetWidth(view.bounds) < 200) return;
    UIViewController *controller = YTMGlassOwningController(view);
    if (![controller isKindOfClass:NSClassFromString(@"YTMAvatarAccountViewController")]) return;
    UIView *identity = YTMGlassAccountField(view, "_accountIdentityView");
    UILabel *title = YTMGlassAccountField(view, "_titleLabel");
    UIView *menu = YTMGlassAccountField(view, "_menuView");
    view.overrideUserInterfaceStyle = YTMGlassMusicLightThemeOn() ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    menu.backgroundColor = UIColor.clearColor;
    [YTMGlassAccountField(view, "_dividerView") setHidden:YES];
    YTMGlassAccountGroup(YTMGlassAccountField(view, "_menuUpperButtons"));
    YTMGlassAccountGroup(YTMGlassAccountField(view, "_menuLowerButtons"));
    CGFloat width = CGRectGetWidth(view.bounds);
    CGFloat top = view.safeAreaInsets.top;
    UIImage *image = YTMGlassAccountField(controller, "_accountBannerImage");
    UIImageView *banner = objc_getAssociatedObject(view, &YTMGlassAccountBannerKey);
    if (!banner) {
        banner = [UIImageView new];
        banner.contentMode = UIViewContentModeScaleAspectFill;
        banner.clipsToBounds = YES;
        banner.isAccessibilityElement = NO;
        banner.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        [view insertSubview:banner atIndex:0];
        objc_setAssociatedObject(view, &YTMGlassAccountBannerKey, banner, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect identityFrame = [identity convertRect:identity.bounds toView:view];
    CGFloat bottom = identity && !identity.hidden ? CGRectGetMaxY(identityFrame) : top + 56;
    banner.frame = CGRectMake(0, 0, width, MAX(0, bottom));
    if (banner.image != image) banner.image = image;
    identity.backgroundColor = UIColor.clearColor;
    UIImageView *avatar = YTMGlassAccountField(identity, "_avatarView");
    avatar.layer.cornerRadius = MIN(avatar.bounds.size.width, avatar.bounds.size.height) / 2;
    avatar.clipsToBounds = YES;
    avatar.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.85].CGColor;
    avatar.layer.borderWidth = image ? 2 : 0;
    UILabel *name = YTMGlassAccountField(identity, "_nameLabel");
    UILabel *handle = YTMGlassAccountField(identity, "_handleLabel");
    name.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    handle.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    // Darken only the supplied banner, never the identity or the status bar.
    UIView *shade = banner.subviews.firstObject;
    if (!shade) {
        shade = [UIView new];
        shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.48];
        [banner addSubview:shade];
    }
    shade.frame = banner.bounds;
    shade.hidden = image == nil;
    for (NSString *key in @[@"_nameLabel", @"_handleLabel", @"_emailLabel", @"_manageAccountLabel"]) {
        UILabel *label = YTMGlassAccountField(identity, key.UTF8String);
        label.textColor = image ? UIColor.whiteColor : (label == name ? UIColor.labelColor : UIColor.secondaryLabelColor);
    }
    SEL closeAction = NSSelectorFromString(@"didTapClose");
    if (![controller respondsToSelector:closeAction]) return;
    UIButton *close = objc_getAssociatedObject(view, &YTMGlassAccountCloseKey);
    if (!close) {
        SEL glass = NSSelectorFromString(@"glassButtonConfiguration");
        if (![UIButtonConfiguration.class respondsToSelector:glass]) return;
        UIButtonConfiguration *config = ((id (*)(id, SEL))objc_msgSend)(UIButtonConfiguration.class, glass);
        if (!config) return;
        config.image = [UIImage systemImageNamed:@"xmark"];
        config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        config.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold];
        close = [UIButton buttonWithConfiguration:config primaryAction:nil];
        [close addTarget:controller action:closeAction forControlEvents:UIControlEventTouchUpInside];
        close.accessibilityLabel = [UIButton buttonWithType:UIButtonTypeClose].accessibilityLabel;
        [view addSubview:close];
        objc_setAssociatedObject(view, &YTMGlassAccountCloseKey, close, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    title.hidden = YES;
    for (UIView *child in view.subviews) {
        if (child == close || ![child isKindOfClass:UIControl.class]) continue;
        if ([[(UIControl *)child actionsForTarget:controller forControlEvent:UIControlEventTouchUpInside]
              containsObject:@"didTapClose"]) child.hidden = YES;
    }
    CGFloat x = view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft
        ? view.safeAreaInsets.left + 16 : width - view.safeAreaInsets.right - 60;
    close.frame = CGRectMake(x, top + 4, 44, 44);
    [view bringSubviewToFront:close];
}

static void YTMGlassAccountBannerChanged(UIViewController *controller, SEL cmd, UIImage *image) {
    ((void (*)(id, SEL, id))OriginalBannerImage)(controller, cmd, image);
    [controller.viewIfLoaded setNeedsLayout];
    [YTMGlassAccountField(controller, "_accountView") setNeedsLayout];
}

void YTMGlassInstallMusicSettingsEntryHooks(void) {
    YTMGlassInstallInstanceHook(@"YTMAvatarAccountView", @"layoutSubviews",
                                (IMP)YTMGlassAccountLayout, &OriginalAccountLayout);
    YTMGlassInstallInstanceHook(@"YTMAvatarAccountViewController", @"setAccountBannerImage:",
                                (IMP)YTMGlassAccountBannerChanged, &OriginalBannerImage);
    BOOL ok = YTMGlassInstallInstanceHook(@"YTMAvatarAccountView",
                                        @"setAccountMenuUpperButtons:lowerButtons:",
                                        (IMP)YTMGlassSetAccountButtons,
                                        &OriginalSetAccountButtons);
    YTMGlassDownloadLog(@"music", @"settings entry hook=%d", ok);
}
