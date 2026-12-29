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
static char YTMGlassAccountCloseKey, YTMGlassAccountRowKey;

static id YTMGlassAccountField(id object, const char *name) {
    if (!object) return nil;
    Ivar field = class_getInstanceVariable([object class], name);
    const char *type = field ? ivar_getTypeEncoding(field) : NULL;
    return type && *type == '@' ? object_getIvar(object, field) : nil;
}

// Let UIKit lay out the entire list, keeping Music's controls as the action source.
@interface YTMGlassAccountList : NSObject <UITableViewDataSource, UITableViewDelegate>
@property(nonatomic, strong) UITableView *table;
@property(nonatomic, copy) NSArray<NSArray<UIButton *> *> *groups;
@property(nonatomic, strong) UIImageView *cover;
@property(nonatomic, strong) UIVisualEffectView *fallback;
@property(nonatomic, strong) NSURL *url;
@property(nonatomic, strong) NSURLSessionDataTask *request;
@property(nonatomic, strong) UIImage *download;
@end

@implementation YTMGlassAccountList
- (instancetype)init {
    if ((self = [super init])) {
        _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
        _table.dataSource = self;
        _table.delegate = self;
        _table.rowHeight = UITableViewAutomaticDimension;
        _table.estimatedRowHeight = UITableViewAutomaticDimension;
        _table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        [_table registerClass:UITableViewCell.class forCellReuseIdentifier:@"account"];
        _cover = [UIImageView new];
        _cover.clipsToBounds = YES;
        _cover.contentMode = UIViewContentModeScaleAspectFill;
        _cover.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        _fallback = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
        [_cover addSubview:_fallback];
    }
    return self;
}
- (NSInteger)numberOfSectionsInTableView:(__unused UITableView *)table { return self.groups.count; }
- (NSInteger)tableView:(__unused UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return self.groups[section].count;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UIButton *source = self.groups[path.section][path.row];
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"account" forIndexPath:path];
    UIListContentConfiguration *content = cell.defaultContentConfiguration;
    content.text = source.currentTitle ?: source.currentAttributedTitle.string ?: source.titleLabel.text ?: source.accessibilityLabel;
    UIImage *icon = source.currentImage ?: source.imageView.image;
    if ([content.text isEqualToString:@"YTMGlass"]) icon = [UIImage systemImageNamed:@"gearshape"];
    content.image = [icon imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    content.imageProperties.tintColor = UIColor.labelColor;
    content.imageProperties.reservedLayoutSize = CGSizeMake(UIListContentImageStandardDimension, UIListContentImageStandardDimension);
    cell.contentConfiguration = content;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.userInteractionEnabled = source.enabled;
    cell.accessibilityIdentifier = source.accessibilityIdentifier;
    cell.accessibilityHint = source.accessibilityHint;
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    UIButton *source = self.groups[path.section][path.row];
    if (source.enabled) [source sendActionsForControlEvents:UIControlEventTouchUpInside];
}
- (void)dealloc { [_request cancel]; }
@end

static id YTMGlassAccountValue(id object, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    if (![object respondsToSelector:sel]) return nil;
    NSMethodSignature *sig = [object methodSignatureForSelector:sel];
    return sig && sig.methodReturnType[0] == '@' ? ((id (*)(id, SEL))objc_msgSend)(object, sel) : nil;
}

static NSURL *YTMGlassBannerURL(id controller) {
    id header = YTMGlassAccountField(controller, "_activeAccountHeaderRenderer");
    for (NSString *name in @[@"banner", @"channelBanner", @"bannerImage", @"mobileBanner"]) {
        id banner = YTMGlassAccountValue(header, name);
        NSArray *images = YTMGlassAccountValue(banner, @"thumbnailsArray");
        if (![images isKindOfClass:NSArray.class]) continue;
        id value = YTMGlassAccountValue(images.lastObject, @"URL") ?: YTMGlassAccountValue(images.lastObject, @"url");
        NSURL *url = [value isKindOfClass:NSString.class] ? [NSURL URLWithString:value] : nil;
        NSString *host = url.host.lowercaseString;
        if ([url.scheme.lowercaseString isEqualToString:@"https"] &&
            ([host hasSuffix:@".googleusercontent.com"] || [host hasSuffix:@".ggpht.com"] || [host hasSuffix:@".ytimg.com"])) return url;
    }
    return nil;
}

static void YTMGlassProfileCover(YTMGlassAccountList *list, UIView *view, UIViewController *controller, UIView *identity) {
    if (!identity || identity.hidden || !identity.superview) return;
    UIImage *original = YTMGlassAccountField(controller, "_accountBannerImage");
    NSURL *url = original ? nil : YTMGlassBannerURL(controller);
    if (url != list.url && ![url isEqual:list.url]) {
        [list.request cancel];
        list.download = nil;
        list.url = url;
        if (url) {
            __weak YTMGlassAccountList *weakList = list;
            __weak UIView *weakView = view;
            list.request = [NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, __unused NSURLResponse *response, NSError *error) {
                UIImage *image = !error && data.length && data.length < 12000000 ? [UIImage imageWithData:data] : nil;
                dispatch_async(dispatch_get_main_queue(), ^{
                    YTMGlassAccountList *live = weakList;
                    if (!image || ![live.url isEqual:url]) return;
                    live.download = image;
                    [weakView setNeedsLayout];
                });
            }];
            [list.request resume];
        }
    }
    UIImageView *avatar = YTMGlassAccountField(identity, "_avatarView");
    UIImage *image = original ?: list.download;
    UIImageView *cover = list.cover;
    if (cover.superview != identity.superview) [identity.superview insertSubview:cover belowSubview:identity];
    CGRect frame = identity.frame;
    CGFloat y = MAX(0, CGRectGetMinY(frame) - 54);
    cover.frame = CGRectMake(0, y, identity.superview.bounds.size.width, MAX(0, CGRectGetMaxY(frame) - y));
    cover.image = image ?: avatar.image ?: YTMGlassAccountField(identity, "_avatar");
    list.fallback.frame = cover.bounds;
    list.fallback.hidden = image != nil;
    if (!cover.image) return;
    UIView *shade = [cover viewWithTag:829431];
    if (!shade) {
        shade = [UIView new];
        shade.tag = 829431;
        shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.4];
        [cover addSubview:shade];
    }
    shade.frame = cover.bounds;
    identity.backgroundColor = UIColor.clearColor;
    avatar.layer.cornerRadius = MIN(avatar.bounds.size.width, avatar.bounds.size.height) / 2;
    avatar.clipsToBounds = YES;
    for (NSString *key in @[@"_nameLabel", @"_handleLabel", @"_emailLabel", @"_manageAccountLabel"]) {
        UILabel *label = YTMGlassAccountField(identity, key.UTF8String);
        label.textColor = UIColor.whiteColor;
    }
}

// Restyle only the existing close control. Its target, hit area and position
// belong to the enclosing panel, which can be outside the account view.
static void YTMGlassStyleAccountClose(UIViewController *controller) {
    SEL factory = NSSelectorFromString(@"glassButtonConfiguration");
    if (![UIButtonConfiguration.class respondsToSelector:factory]) return;
    UIView *root = controller.viewIfLoaded;
    if (!root.window) return;
    NSMutableArray *queue = [NSMutableArray arrayWithObject:root];
    if (controller.navigationController.navigationBar)
        [queue addObject:controller.navigationController.navigationBar];
    for (UIView *p = root.superview; p && p != root.window && queue.count < 6; p = p.superview)
        [queue addObject:p];
    for (NSUInteger i = 0; i < queue.count && i < 180; i++) {
        UIView *v = queue[i];
        if (v.hidden || v.alpha < 0.01 || [v isKindOfClass:UITableView.class]) continue;
        if ([v isKindOfClass:UIButton.class]) {
            UIButton *button = (UIButton *)v;
            BOOL close = [button.accessibilityIdentifier isEqualToString:@"id.navigation.close.button"] ||
                         button.buttonType == UIButtonTypeClose;
            for (id target in button.allTargets) {
                NSArray *actions = [button actionsForTarget:target forControlEvent:UIControlEventTouchUpInside];
                if ([actions containsObject:@"didTapClose"] || [actions containsObject:@"didTapClose:"]) close = YES;
            }
            if (!close) continue;
            if (objc_getAssociatedObject(button, &YTMGlassAccountCloseKey)) return;
            UIButtonConfiguration *config = ((id (*)(id, SEL))objc_msgSend)(UIButtonConfiguration.class, factory);
            if (!config) return;
            config.image = [UIImage systemImageNamed:@"xmark"];
            config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
            config.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold];
            objc_setAssociatedObject(button, &YTMGlassAccountCloseKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            button.configuration = config;
            return;
        }
        for (UIView *child in v.subviews)
            if (![queue containsObject:child]) [queue addObject:child];
    }
}

static void YTMGlassAccountLayout(UIView *view, SEL cmd) {
    ((void (*)(id, SEL))OriginalAccountLayout)(view, cmd);
    if (!view.window || !YTMGlassLiquidGlassAvailable()) return;
    UIViewController *controller = YTMGlassOwningController(view);
    if (![controller isKindOfClass:NSClassFromString(@"YTMAvatarAccountViewController")]) return;
    YTMGlassAccountList *list = objc_getAssociatedObject(view, &YTMGlassAccountRowKey);
    if (!list) {
        list = [YTMGlassAccountList new];
        objc_setAssociatedObject(view, &YTMGlassAccountRowKey, list, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.overrideUserInterfaceStyle = YTMGlassMusicLightThemeOn() ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
        view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    }
    [YTMGlassAccountField(view, "_titleLabel") setHidden:YES];
    YTMGlassStyleAccountClose(controller);
    YTMGlassProfileCover(list, view, controller, YTMGlassAccountField(view, "_accountIdentityView"));
    UIView *menu = YTMGlassAccountField(view, "_menuView");
    if (!menu || CGRectIsEmpty(menu.bounds)) return;
    NSMutableArray *groups = [NSMutableArray array];
    for (NSString *key in @[@"_menuUpperButtons", @"_menuLowerButtons"]) {
        NSMutableArray *rows = [NSMutableArray array];
        for (UIButton *button in YTMGlassAccountField(view, key.UTF8String)) {
            if (![button isKindOfClass:UIButton.class] || button.hidden) continue;
            [rows addObject:button];
        }
        if (rows.count) [groups addObject:rows];
    }
    if (!groups.count) { list.table.hidden = YES; return; }
    [YTMGlassAccountField(view, "_dividerView") setHidden:YES];
    if (list.table.superview != menu) [menu addSubview:list.table];
    for (NSArray *group in groups) {
        for (UIButton *button in group) {
            button.alpha = 0;
            button.accessibilityElementsHidden = YES;
        }
    }
    list.table.hidden = NO;
    if (!CGRectEqualToRect(list.table.frame, menu.bounds)) list.table.frame = menu.bounds;
    if (![list.groups isEqualToArray:groups]) {
        list.groups = groups;
        [list.table reloadData];
    }
    list.table.alwaysBounceVertical = NO;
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
