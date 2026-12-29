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
    [YTMGlassOwningController(self).viewIfLoaded setNeedsLayout];
}

static IMP OriginalAccountLayout, OriginalAccountDisappear, OriginalAccountHeaderLayout;
static char YTMGlassAccountHeaderKey;
static char YTMGlassAccountRowKey;
extern CGRect YTMGlassAccountBackFrame(UIView *root);

static id YTMGlassAccountField(id object, const char *name) {
    if (!object) return nil;
    Ivar field = class_getInstanceVariable([object class], name);
    const char *type = field ? ivar_getTypeEncoding(field) : NULL;
    return type && *type == '@' ? object_getIvar(object, field) : nil;
}

static UILabel *YTMGlassLegalLabel(UIViewController *controller, NSInteger index) {
    id footerController = YTMGlassAccountField(controller, "_privacyTosFooterViewController");
    id footer = YTMGlassAccountField(footerController, "_privacyTosFooterView") ?:
                YTMGlassAccountField(controller, "_privacyTosFooterView");
    id label = YTMGlassAccountField(footer, index == 0 ? "_privacyTitleLabel" : "_tosTitleLabel");
    return [label isKindOfClass:UILabel.class] ? label : nil;
}

static NSString *YTMGlassLegalTitle(UIViewController *controller, NSInteger index) {
    UILabel *label = YTMGlassLegalLabel(controller, index);
    NSString *text = label.attributedText.string ?: label.text;
    if (text.length) return text;
    if ([NSLocale.preferredLanguages.firstObject hasPrefix:@"uk"])
        return index == 0 ? @"Конфіденційність" : @"Умови використання";
    return index == 0 ? @"Privacy" : @"Terms of Service";
}

static void YTMGlassOpenLegal(UIViewController *controller, NSInteger index) {
    UILabel *label = YTMGlassLegalLabel(controller, index);
    id delegate = YTMGlassAccountField(controller, "_privacyTosFooterViewController");
    id endpoint = YTMGlassAccountField(label, "_navigationEndpoint");
    SEL navigate = NSSelectorFromString(@"formattedStringLabel:didPressNavigationEndpoint:linkText:");
    if (endpoint && [delegate respondsToSelector:navigate]) {
        ((void (*)(id, SEL, id, id, id))objc_msgSend)(delegate, navigate, label, endpoint,
                                                     YTMGlassLegalTitle(controller, index));
        return;
    }
    NSAttributedString *text = label.attributedText;
    __block NSURL *link = nil;
    [text enumerateAttribute:NSLinkAttributeName inRange:NSMakeRange(0, text.length) options:0
                  usingBlock:^(id value, __unused NSRange range, BOOL *stop) {
        if ([value isKindOfClass:NSURL.class]) link = value;
        else if ([value isKindOfClass:NSString.class]) link = [NSURL URLWithString:value];
        if (link) *stop = YES;
    }];
    SEL urlAction = NSSelectorFromString(@"formattedStringLabel:didPressURL:");
    if (link && [delegate respondsToSelector:urlAction]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(delegate, urlAction, label, link);
        return;
    }
    NSURL *url = [NSURL URLWithString:index == 0 ? @"https://policies.google.com/privacy" : @"https://www.youtube.com/t/terms"];
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}

@interface YTMGlassAccountTable : UITableView
@end
@implementation YTMGlassAccountTable
@end

// UIKit measures the overlaid controls within this container. Pass through
// touches outside the back button so scrolling works right up to the edge.
@interface YTMGlassAccountBar : UIView
@end
@implementation YTMGlassAccountBar
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

static id YTMGlassAccountObject(id owner, NSString *name);
static void YTMGlassAccountEdge(UITableView *table, UIView *bar) {
    id soft = YTMGlassAccountObject(NSClassFromString(@"UIScrollEdgeEffectStyle"), @"softStyle");
    if (!soft) return;
    for (NSString *key in @[@"topEdgeEffect", @"bottomEdgeEffect"]) {
        id edge = YTMGlassAccountObject(table, key);
        if (!edge) continue;
        [edge setValue:soft forKey:@"style"];
        [edge setValue:@NO forKey:@"hidden"];
    }
    id interaction = [NSClassFromString(@"UIScrollEdgeElementContainerInteraction") new];
    if (!interaction) return;
    [interaction setValue:table forKey:@"scrollView"];
    [interaction setValue:@(UIRectEdgeTop) forKey:@"edge"];
    [bar addInteraction:interaction];
}

@interface YTMGlassAccountList : NSObject <UITableViewDataSource, UITableViewDelegate>
@property(nonatomic, weak) UIViewController *controller;
@property(nonatomic, strong) UITableView *table;
@property(nonatomic, strong) UIButton *back;
@property(nonatomic, copy) NSArray<NSArray<UIButton *> *> *groups;
@property(nonatomic, copy) NSArray<NSString *> *legalTitles;
@property(nonatomic) BOOL hidNavigation;
@property(nonatomic, strong) YTMGlassAccountBar *bar;
@property(nonatomic, strong) UIStackView *header;
@property(nonatomic, strong) UIImageView *photo;
@property(nonatomic, strong) UILabel *nickname;
@property(nonatomic) CGFloat profileWidth, profileMargin;
@property(nonatomic, copy) NSString *measuredTitle, *measuredCategory;
@property(nonatomic) BOOL pendingLayout;
@property(nonatomic) BOOL placed;
- (void)updateProfile:(UIView *)account;
@end

@implementation YTMGlassAccountList
- (instancetype)init {
    if ((self = [super init])) {
        _table = [[YTMGlassAccountTable alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
        _bar = [YTMGlassAccountBar new];
        _bar.backgroundColor = UIColor.clearColor;
        _photo = [UIImageView new];
        _photo.contentMode = UIViewContentModeScaleAspectFill;
        _photo.clipsToBounds = YES;
        _photo.tintColor = UIColor.secondaryLabelColor;
        _photo.layer.cornerRadius = 52;
        _photo.layer.cornerCurve = kCACornerCurveCircular;
        [_photo.widthAnchor constraintEqualToConstant:104].active = YES;
        [_photo.heightAnchor constraintEqualToConstant:104].active = YES;
        _nickname = [UILabel new];
        _nickname.textColor = UIColor.labelColor;
        _nickname.textAlignment = NSTextAlignmentCenter;
        _nickname.numberOfLines = 0;
        _nickname.adjustsFontForContentSizeCategory = YES;
        _nickname.accessibilityTraits = UIAccessibilityTraitHeader;
        _header = [[UIStackView alloc] initWithArrangedSubviews:@[_photo, _nickname]];
        _header.axis = UILayoutConstraintAxisVertical;
        _header.alignment = UIStackViewAlignmentCenter;
        _header.spacing = UIStackViewSpacingUseSystem;
        _header.layoutMarginsRelativeArrangement = YES;
        _header.insetsLayoutMarginsFromSafeArea = NO;
        _table.dataSource = self;
        _table.delegate = self;
        _table.rowHeight = UITableViewAutomaticDimension;
        _table.estimatedRowHeight = UITableViewAutomaticDimension;
        _table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        _table.automaticallyAdjustsScrollIndicatorInsets = NO;
        _table.backgroundColor = UIColor.systemGroupedBackgroundColor;
        [_table registerClass:UITableViewCell.class forCellReuseIdentifier:@"account"];
        SEL factory = NSSelectorFromString(@"glassButtonConfiguration");
        if (![UIButtonConfiguration.class respondsToSelector:factory]) return nil;
        UIButtonConfiguration *config = ((id (*)(id, SEL))objc_msgSend)(UIButtonConfiguration.class, factory);
        if (!config) return nil;
        config.image = [UIImage systemImageNamed:@"chevron.backward"];
        config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        config.baseForegroundColor = UIColor.labelColor;
        config.contentInsets = NSDirectionalEdgeInsetsMake(0, 0, 0, 0);
        config.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:20 weight:UIImageSymbolWeightMedium];
        _back = [UIButton buttonWithConfiguration:config primaryAction:nil];
        [_bar addSubview:_back];
        _back.accessibilityLabel = [NSLocale.preferredLanguages.firstObject hasPrefix:@"uk"] ? @"Назад" : @"Back";
    }
    return self;
}
- (void)updateProfile:(UIView *)account {
    UIView *identity = YTMGlassAccountField(account, "_accountIdentityView");
    UIImageView *photo = YTMGlassAccountField(identity, "_avatarView");
    UIImage *avatar = YTMGlassAccountField(identity, "_avatar") ?: photo.image;
    NSString *handle = YTMGlassAccountField(identity, "_handle");
    if (!handle.length) handle = YTMGlassAccountField(identity, "_name");
    if (!handle.length) handle = YTMGlassAccountObject(account, @"handle") ?: YTMGlassAccountObject(account, @"name");
    if (avatar && self.photo.image != avatar) {
        self.photo.image = avatar;
    }
    if (!avatar && (!self.photo.image || !self.photo.image.isSymbolImage)) self.photo.image = [UIImage systemImageNamed:@"person.crop.circle.fill"];
    if (self.nickname.text != handle && ![self.nickname.text isEqualToString:handle]) self.nickname.text = handle;
    CGFloat width = self.table.bounds.size.width;
    if (width < 1) return;
    CGFloat margin = MAX(self.table.layoutMargins.left, self.table.layoutMargins.right);
    if (self.profileWidth == width && self.profileMargin == margin &&
        [self.measuredTitle isEqualToString:handle ?: @""] &&
        [self.measuredCategory isEqualToString:self.table.traitCollection.preferredContentSizeCategory]) return;
    self.profileWidth = width;
    self.profileMargin = margin;
    self.measuredTitle = handle ?: @"";
    self.measuredCategory = self.table.traitCollection.preferredContentSizeCategory;
    self.nickname.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2 compatibleWithTraitCollection:self.table.traitCollection];
    self.nickname.preferredMaxLayoutWidth = MAX(1, width - margin * 2);
    self.header.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(self.table.layoutMargins.top, margin, MAX(20.0, margin), margin);
    CGSize fit = [self.header systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height)
                           withHorizontalFittingPriority:UILayoutPriorityRequired
                                 verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    CGRect frame = CGRectMake(0, 0, width, ceil(fit.height));
    if (self.table.tableHeaderView != self.header || !CGSizeEqualToSize(frame.size, self.header.bounds.size)) {
        self.header.frame = frame;
        self.table.tableHeaderView = self.header;
    }
}
- (void)scrollViewWillBeginDragging:(__unused UIScrollView *)scrollView {
    self.pendingLayout = YES;
}
- (void)finishScrolling {
    if (!self.pendingLayout) return;
    self.pendingLayout = NO;
    [self.controller.viewIfLoaded setNeedsLayout];
}
- (void)scrollViewDidEndDragging:(__unused UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (!decelerate) [self finishScrolling];
}
- (void)scrollViewDidEndDecelerating:(__unused UIScrollView *)scrollView { [self finishScrolling]; }
- (void)scrollViewDidEndScrollingAnimation:(__unused UIScrollView *)scrollView { [self finishScrolling]; }
- (void)scrollViewDidScrollToTop:(__unused UIScrollView *)scrollView { [self finishScrolling]; }

- (NSInteger)numberOfSectionsInTableView:(__unused UITableView *)table { return self.groups.count + 1; }
- (NSInteger)tableView:(__unused UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return section == (NSInteger)self.groups.count ? 2 : self.groups[section].count;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"account" forIndexPath:path];
    UIListContentConfiguration *content = cell.defaultContentConfiguration;
    BOOL legal = path.section == (NSInteger)self.groups.count;
    UIButton *source = legal ? nil : self.groups[path.section][path.row];
    if (legal) {
        content.text = self.legalTitles[path.row];
        content.image = [UIImage systemImageNamed:path.row == 0 ? @"hand.raised" : @"doc.text"];
    } else {
        content.text = source.currentTitle ?: source.currentAttributedTitle.string ?: source.titleLabel.text ?: source.accessibilityLabel;
        UIImage *icon = source.currentImage ?: source.imageView.image;
        if ([content.text isEqualToString:@"YTMGlass"]) icon = [UIImage systemImageNamed:@"gearshape"];
        content.image = [icon imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
    content.imageProperties.tintColor = UIColor.labelColor;
    content.imageProperties.reservedLayoutSize = CGSizeMake(UIListContentImageStandardDimension, UIListContentImageStandardDimension);
    cell.contentConfiguration = content;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.userInteractionEnabled = legal || source.enabled;
    cell.accessibilityIdentifier = legal ? (path.row == 0 ? @"account.privacy" : @"account.terms") : source.accessibilityIdentifier;
    cell.accessibilityHint = source.accessibilityHint;
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (path.section == (NSInteger)self.groups.count) {
        YTMGlassOpenLegal(self.controller, path.row);
        return;
    }
    UIButton *source = self.groups[path.section][path.row];
    if (source.enabled) [source sendActionsForControlEvents:UIControlEventTouchUpInside];
}
@end

// Music installs the close item on the content controller but draws it in
// a separate Google flexible header above the content, outside UINavigationBar.
static id YTMGlassAccountObject(id owner, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [owner respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(owner, sel) : nil;
}

static void YTMGlassAccountRemoveChrome(UIViewController *controller) {
    UINavigationItem *item = controller.navigationItem;
    if (item.leftBarButtonItem || item.leftBarButtonItems.count) [item setLeftBarButtonItems:nil animated:NO];
    if (item.title.length) item.title = nil;
    if (!item.hidesBackButton) [item setHidesBackButton:YES animated:NO];
    id config = YTMGlassAccountObject(controller, @"goo_headerConfig");
    if ([config respondsToSelector:@selector(setBackgroundColor:)] &&
        ![YTMGlassAccountObject(config, @"backgroundColor") isEqual:UIColor.clearColor])
        ((void (*)(id, SEL, UIColor *))objc_msgSend)(config, @selector(setBackgroundColor:), UIColor.clearColor);
    SEL shadow = NSSelectorFromString(@"setVisibleShadowOpacity:");
    SEL opacity = NSSelectorFromString(@"visibleShadowOpacity");
    if ([config respondsToSelector:shadow] && [config respondsToSelector:opacity] &&
        ((float (*)(id, SEL))objc_msgSend)(config, opacity) != 0)
        ((void (*)(id, SEL, float))objc_msgSend)(config, shadow, 0.0f);
}

static void YTMGlassSyncAccountHeader(UIViewController *wrapper) {
    if (![wrapper isKindOfClass:NSClassFromString(@"GOOHeaderViewController")]) return;
    UIViewController *content = YTMGlassAccountObject(wrapper, @"contentViewController");
    YTMGlassAccountList *list = objc_getAssociatedObject(content, &YTMGlassAccountRowKey);
    NSNumber *saved = objc_getAssociatedObject(wrapper, &YTMGlassAccountHeaderKey);
    if (!list && !saved) return;
    UIView *header = YTMGlassAccountObject(wrapper, @"headerView");
    if (![header isKindOfClass:UIView.class]) return;
    if (!list) {
        // A reusable wrapper must show its own header again on other pages.
        header.hidden = saved.boolValue;
        objc_setAssociatedObject(wrapper, &YTMGlassAccountHeaderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!saved) objc_setAssociatedObject(wrapper, &YTMGlassAccountHeaderKey, @(header.hidden),
                                        OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!header.hidden) header.hidden = YES;
    // The wrapper normally lays out the content below its full header height.
    // Let it place the account scroll view at the top, behind the hidden header.
    SEL front = NSSelectorFromString(@"headerViewInFrontOfContent");
    SEL setFront = NSSelectorFromString(@"setHeaderViewInFrontOfContent:");
    id config = YTMGlassAccountObject(content, @"goo_headerConfig");
    if ([config respondsToSelector:front] && [config respondsToSelector:setFront] &&
        !((BOOL (*)(id, SEL))objc_msgSend)(config, front))
        ((void (*)(id, SEL, BOOL))objc_msgSend)(config, setFront, YES);
    UIView *page = content.viewIfLoaded;
    UIView *container = wrapper.viewIfLoaded;
    if (page.superview == container && container && !CGRectIsEmpty(container.bounds) &&
        CGAffineTransformIsIdentity(page.transform) && !CGRectEqualToRect(page.frame, container.bounds))
        page.frame = container.bounds;
}

static void YTMGlassAccountHeaderLayout(UIViewController *wrapper, SEL cmd) {
    ((void (*)(id, SEL))OriginalAccountHeaderLayout)(wrapper, cmd);
    YTMGlassSyncAccountHeader(wrapper);
}

// Own the full account page, not the short menu rectangle inside its old scroll view.
static void YTMGlassAccountLayout(UIViewController *controller, SEL cmd) {
    ((void (*)(id, SEL))OriginalAccountLayout)(controller, cmd);
    UIView *root = controller.viewIfLoaded;
    UIView *view = YTMGlassAccountField(controller, "_accountView");
    SEL close = NSSelectorFromString(@"didTapClose");
    if (!view || !root.window || !YTMGlassLiquidGlassAvailable() || ![controller respondsToSelector:close]) return;
    YTMGlassAccountList *existing = objc_getAssociatedObject(controller, &YTMGlassAccountRowKey);
    if (existing.table.dragging || existing.table.decelerating) {
        existing.pendingLayout = YES;
        return;
    }
    NSMutableArray *groups = [NSMutableArray array];
    for (NSString *key in @[@"_menuUpperButtons", @"_menuLowerButtons"]) {
        NSMutableArray *rows = [NSMutableArray array];
        for (UIButton *button in YTMGlassAccountField(view, key.UTF8String)) {
            if (![button isKindOfClass:UIButton.class] || button.hidden) continue;
            [rows addObject:button];
        }
        if (rows.count) [groups addObject:rows];
    }
    if (!groups.count) return;
    YTMGlassAccountList *list = objc_getAssociatedObject(controller, &YTMGlassAccountRowKey);
    if (!list) {
        list = [YTMGlassAccountList new];
        if (!list) return;
        list.controller = controller;
        objc_setAssociatedObject(controller, &YTMGlassAccountRowKey, list, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [list.back addTarget:controller action:close forControlEvents:UIControlEventTouchUpInside];
        root.overrideUserInterfaceStyle = YTMGlassMusicLightThemeOn() ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
        root.backgroundColor = UIColor.systemGroupedBackgroundColor;
        if ([root isKindOfClass:UIScrollView.class]) ((UIScrollView *)root).scrollEnabled = NO;
    }
    if (list.table.superview != root) [root addSubview:list.table];
    if (list.bar.superview != root) [root addSubview:list.bar];
    // Never remove the only exit until the glass button is attached.
    YTMGlassAccountRemoveChrome(controller);
    YTMGlassSyncAccountHeader(controller.parentViewController);
    UINavigationController *nav = controller.navigationController;
    if (nav && nav.topViewController == controller && !nav.navigationBarHidden && !controller.isBeingDismissed &&
        !controller.isMovingFromParentViewController && !list.hidNavigation) {
        list.hidNavigation = YES;
        [nav setNavigationBarHidden:YES animated:NO];
    }
    for (NSString *field in @[@"_titleLabel", @"_accountIdentityView", @"_memberStatusView", @"_dividerView", @"_menuView"])
        [YTMGlassAccountField(view, field.UTF8String) setHidden:YES];
    [YTMGlassAccountField(controller, "_navDrawerPromoView") setHidden:YES];
    [YTMGlassAccountField(controller, "_privacyTosFooterView") setHidden:YES];
    if (root != view) view.accessibilityElementsHidden = YES;
    if (root.subviews.lastObject != list.bar) {
        [root bringSubviewToFront:list.table];
        [root bringSubviewToFront:list.bar];
    }
    if (root.accessibilityElements.firstObject != list.back) root.accessibilityElements = @[list.back, list.table];
    CGRect bounds = root.bounds;
    CGRect frame = YTMGlassAccountBackFrame(root);
    CGFloat barHeight = CGRectGetMaxY(frame) + 4;
    CGRect barFrame = CGRectMake(bounds.origin.x, bounds.origin.y, bounds.size.width, barHeight);
    if (!CGRectEqualToRect(list.bar.frame, barFrame)) list.bar.frame = barFrame;
    if (!CGRectEqualToRect(list.back.frame, frame)) list.back.frame = frame;
    if (!CGRectEqualToRect(list.table.frame, bounds)) list.table.frame = bounds;
    UIEdgeInsets inset = UIEdgeInsetsMake(barHeight, 0, root.safeAreaInsets.bottom, 0);
    BOOL atTop = !list.placed || fabs(list.table.contentOffset.y + list.table.contentInset.top) < 0.5;
    BOOL insetChanged = !UIEdgeInsetsEqualToEdgeInsets(list.table.contentInset, inset);
    if (insetChanged) {
        list.table.contentInset = inset;
        list.table.verticalScrollIndicatorInsets = inset;
    }
    [list updateProfile:view];
    NSArray *titles = @[YTMGlassLegalTitle(controller, 0), YTMGlassLegalTitle(controller, 1)];
    if (![list.groups isEqualToArray:groups] || ![list.legalTitles isEqualToArray:titles]) {
        BOOL reload = ![list.legalTitles isEqualToArray:titles] || groups.count != list.groups.count;
        for (NSUInteger section = 0; !reload && section < groups.count; ++section) {
            NSArray *old = list.groups[section], *rows = groups[section];
            reload = old.count != rows.count;
            for (NSUInteger i = 0; !reload && i < old.count; ++i) {
                UIButton *a = old[i], *b = rows[i];
                reload = a != b && ![(a.currentTitle ?: a.accessibilityLabel ?: @"") isEqualToString:(b.currentTitle ?: b.accessibilityLabel ?: @"")];
            }
        }
        list.groups = groups;
        list.legalTitles = titles;
        if (reload) [list.table reloadData];
    }
    if (!list.placed) YTMGlassAccountEdge(list.table, list.bar);
    if (!list.placed || (atTop && insetChanged)) {
        list.table.contentOffset = CGPointMake(0, -inset.top);
        list.placed = YES;
    }
}

static void YTMGlassAccountDisappear(UIViewController *controller, SEL cmd, BOOL animated) {
    YTMGlassAccountList *list = objc_getAssociatedObject(controller, &YTMGlassAccountRowKey);
    if (list.hidNavigation) {
        [controller.navigationController setNavigationBarHidden:NO animated:animated];
        list.hidNavigation = NO;
    }
    ((void (*)(id, SEL, BOOL))OriginalAccountDisappear)(controller, cmd, animated);
}

static void YTMGlassObserveProfile(NSString *name) {
    SEL sel = NSSelectorFromString(name);
    IMP *original = (IMP *)calloc(1, sizeof(IMP));
    IMP hook = imp_implementationWithBlock(^(UIView *view, id value) {
        id old = YTMGlassAccountField(view, [name isEqualToString:@"setAvatar:"] ? "_avatar" :
            ([name isEqualToString:@"setHandle:"] ? "_handle" : "_name"));
        ((void (*)(id, SEL, id))*original)(view, sel, value);
        if (old != value && ![old isEqual:value])
            [YTMGlassOwningController(view).viewIfLoaded setNeedsLayout];
    });
    if (!YTMGlassInstallInstanceHook(@"YTMAccountIdentityView", name, hook, original)) {
        imp_removeBlock(hook);
        free(original);
    }
}

void YTMGlassInstallMusicSettingsEntryHooks(void) {
    for (NSString *name in @[@"setAvatar:", @"setHandle:", @"setName:"]) YTMGlassObserveProfile(name);
    YTMGlassInstallInstanceHook(@"GOOHeaderViewController", @"viewDidLayoutSubviews",
                                (IMP)YTMGlassAccountHeaderLayout, &OriginalAccountHeaderLayout);
    YTMGlassInstallInstanceHook(@"YTMAvatarAccountViewController", @"viewDidLayoutSubviews",
                                (IMP)YTMGlassAccountLayout, &OriginalAccountLayout);
    YTMGlassInstallInstanceHook(@"YTMAvatarAccountViewController", @"viewWillDisappear:",
                                (IMP)YTMGlassAccountDisappear, &OriginalAccountDisappear);
    BOOL ok = YTMGlassInstallInstanceHook(@"YTMAvatarAccountView",
                                        @"setAccountMenuUpperButtons:lowerButtons:",
                                        (IMP)YTMGlassSetAccountButtons,
                                        &OriginalSetAccountButtons);
    YTMGlassDownloadLog(@"music", @"settings entry hook=%d", ok);
}
