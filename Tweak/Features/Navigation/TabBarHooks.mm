#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Localization.h"
#import "../../Runtime/Preferences.h"
#import "../../Settings/YTMGlassDownloadsController.h"
#import "../../UI/Assets.h"
#import "../Interface/NavigationVisibility.h"
#import "../Downloads/DownloadLog.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static IMP OriginalSetPivotRenderer;
static IMP OriginalSetFloatingPivotRenderer;
static IMP OriginalPivotItemLayout;
static IMP OriginalPivotItemSetSelected;
static IMP OriginalPivotItemTraitChanged;
static IMP OriginalPivotLabelSetHidden;
static IMP OriginalPivotLabelSetAlpha;
static IMP OriginalPivotButtonLayout;
static IMP OriginalPivotBarLayout;
static IMP OriginalPivotControllerAppear;
static IMP OriginalSetDefaultSelectedPivot;
static BOOL YTMGlassStartupNative;
static IMP OriginalPivotBarStyleColors;
static IMP OriginalPivotBarSetBackgroundStyle;
static IMP OriginalAppViewDidLoad;
static IMP OriginalBrowseViewDidLoad;
static IMP OriginalBrowseResponseViewDidLoad;
static IMP OriginalWrapperViewDidLoad;
static const void *YTMGlassDownloadsAssociation = &YTMGlassDownloadsAssociation;
static const void *YTMGlassTabAssociation = &YTMGlassTabAssociation;
static const void *YTMGlassTabSelectedAssociation = &YTMGlassTabSelectedAssociation;
static const void *YTMGlassTabDragOutAssociation = &YTMGlassTabDragOutAssociation;
static const void *YTMGlassBuiltTabAssociation = &YTMGlassBuiltTabAssociation;

static id YTMGlassValue(id receiver, NSString *selectorName);

// YouTube's own icon type for Subscriptions, so it draws the tab like its others.
static NSInteger YTMGlassSubscriptionsIconType(void) {
    static NSInteger value = -1;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class iconClass = NSClassFromString(@"YTIIcon");
        id descriptor = [iconClass respondsToSelector:@selector(descriptor)]
            ? ((id (*)(id, SEL))objc_msgSend)(iconClass, @selector(descriptor)) : nil;
        SEL fieldSelector = NSSelectorFromString(@"fieldWithName:");
        id field = [descriptor respondsToSelector:fieldSelector]
            ? ((id (*)(id, SEL, id))objc_msgSend)(descriptor, fieldSelector, @"iconType") : nil;
        id enumDescriptor = YTMGlassValue(field, @"enumDescriptor");
        SEL lookup = NSSelectorFromString(@"getValue:forEnumTextFormatName:");
        if (![enumDescriptor respondsToSelector:lookup]) return;
        for (NSString *name in @[@"TAB_SUBSCRIPTIONS_CAIRO", @"TAB_SUBSCRIPTIONS"]) {
            int32_t found = 0;
            if (((BOOL (*)(id, SEL, int32_t *, id))objc_msgSend)(enumDescriptor, lookup, &found, name)) {
                value = found;
                break;
            }
        }
    });
    return value;
}
static BOOL YTMGlassStencilRendering;
static NSString * const YTMGlassPivotIdentifier = @"FEYTMGlass";
static NSInteger const YTMGlassExtraIconTag = 0x59414349;
static NSInteger const YTMGlassExtraLabelTag = 0x5941434A;
static BOOL YTMGlassStartupApplied;
static NSString *YTMGlassFirstVisiblePivot;


static id YTMGlassValue(id receiver, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    return receiver != nil && [receiver respondsToSelector:selector]
        ? ((id (*)(id, SEL))objc_msgSend)(receiver, selector)
        : nil;
}

static void YTMGlassSetValue(id receiver, NSString *selectorName, id value) {
    SEL selector = NSSelectorFromString(selectorName);
    if (receiver != nil && [receiver respondsToSelector:selector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(receiver, selector, value);
    }
}

static id YTMGlassNew(NSString *className) {
    Class cls = NSClassFromString(className);
    return cls == Nil ? nil : [[cls alloc] init];
}

static id YTMGlassMakePivotItem(void) {
    Class rendererClass = NSClassFromString(@"YTIPivotBarRenderer");
    SEL factory = NSSelectorFromString(@"pivotSupportedRenderersWithBrowseId:title:iconType:");
    if (rendererClass != Nil && [rendererClass respondsToSelector:factory]) {
        id renderer = ((id (*)(id, SEL, id, id, NSInteger))objc_msgSend)(
            rendererClass,
            factory,
            YTMGlassPivotIdentifier,
            @"YTMGlass",
            77
        );
        id item = YTMGlassValue(renderer, @"pivotBarItemRenderer");
        if (item != nil) {
            YTMGlassSetValue(item, @"setPivotIdentifier:", YTMGlassPivotIdentifier);
        }
        if (renderer != nil) {
            return renderer;
        }
    }
    id browseEndpoint = YTMGlassNew(@"YTIBrowseEndpoint");
    id command = YTMGlassNew(@"YTICommand");
    id itemRenderer = YTMGlassNew(@"YTIPivotBarItemRenderer");
    id supportedRenderer = YTMGlassNew(@"YTIPivotBarSupportedRenderers");
    Class formattedClass = NSClassFromString(@"YTIFormattedString");
    SEL formattedSelector = NSSelectorFromString(@"formattedStringWithString:");
    if (browseEndpoint == nil || command == nil || itemRenderer == nil ||
        supportedRenderer == nil || formattedClass == Nil ||
        ![formattedClass respondsToSelector:formattedSelector]) {
        return nil;
    }

    YTMGlassSetValue(browseEndpoint, @"setBrowseId:", YTMGlassPivotIdentifier);
    YTMGlassSetValue(command, @"setBrowseEndpoint:", browseEndpoint);
    YTMGlassSetValue(itemRenderer, @"setPivotIdentifier:", YTMGlassPivotIdentifier);
    YTMGlassSetValue(itemRenderer, @"setNavigationEndpoint:", command);
    id title = ((id (*)(id, SEL, id))objc_msgSend)(
        formattedClass,
        formattedSelector,
        @"YTMGlass"
    );
    YTMGlassSetValue(itemRenderer, @"setTitle:", title);

    id icon = YTMGlassValue(itemRenderer, @"icon");
    SEL iconSelector = NSSelectorFromString(@"setIconType:");
    if ([icon respondsToSelector:iconSelector]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(icon, iconSelector, 77);
    }
    YTMGlassSetValue(
        supportedRenderer,
        @"setPivotBarItemRenderer:",
        itemRenderer
    );
    return supportedRenderer;
}

static id YTMGlassMakeBrowsePivotItem(NSString *browseID,
                                    NSString *title,
                                    NSInteger iconType) {
    Class rendererClass = NSClassFromString(@"YTIPivotBarRenderer");
    SEL factory = NSSelectorFromString(@"pivotSupportedRenderersWithBrowseId:title:iconType:");
    if (rendererClass != Nil && [rendererClass respondsToSelector:factory]) {
        id renderer = ((id (*)(id, SEL, id, id, NSInteger))objc_msgSend)(
            rendererClass, factory, browseID, title, iconType
        );
        id item = YTMGlassValue(renderer, @"pivotBarItemRenderer");
        if (item != nil) {
            YTMGlassSetValue(item, @"setPivotIdentifier:", browseID);
        }
        if (renderer != nil) {
            return renderer;
        }
    }
    id browseEndpoint = YTMGlassNew(@"YTIBrowseEndpoint");
    id command = YTMGlassNew(@"YTICommand");
    id itemRenderer = YTMGlassNew(@"YTIPivotBarItemRenderer");
    id supportedRenderer = YTMGlassNew(@"YTIPivotBarSupportedRenderers");
    Class formattedClass = NSClassFromString(@"YTIFormattedString");
    SEL formattedSelector = NSSelectorFromString(@"formattedStringWithString:");
    if (browseEndpoint == nil || command == nil || itemRenderer == nil ||
        supportedRenderer == nil || formattedClass == Nil ||
        ![formattedClass respondsToSelector:formattedSelector]) {
        return nil;
    }
    YTMGlassSetValue(browseEndpoint, @"setBrowseId:", browseID);
    YTMGlassSetValue(command, @"setBrowseEndpoint:", browseEndpoint);
    YTMGlassSetValue(itemRenderer, @"setPivotIdentifier:", browseID);
    YTMGlassSetValue(itemRenderer, @"setNavigationEndpoint:", command);
    id icon = YTMGlassValue(itemRenderer, @"icon");
    SEL setIconType = NSSelectorFromString(@"setIconType:");
    if ([icon respondsToSelector:setIconType]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(icon, setIconType, iconType);
    }
    id formatted = ((id (*)(id, SEL, id))objc_msgSend)(
        formattedClass, formattedSelector, title
    );
    YTMGlassSetValue(itemRenderer, @"setTitle:", formatted);
    YTMGlassSetValue(supportedRenderer, @"setPivotBarItemRenderer:", itemRenderer);
    return supportedRenderer;
}

static NSInteger YTMGlassInteger(id receiver, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    return receiver != nil && [receiver respondsToSelector:selector]
        ? ((NSInteger (*)(id, SEL))objc_msgSend)(receiver, selector)
        : 0;
}

static NSString *YTMGlassBrowseIdentifier(UIViewController *controller) {
    id endpoint = YTMGlassValue(controller, @"navigationEndpoint");
    if (endpoint == nil) {
        endpoint = YTMGlassValue(controller, @"navEndpoint");
    }
    if (endpoint == nil) {
        @try {
            endpoint = [controller valueForKey:@"_navEndpoint"];
        } @catch (__unused NSException *exception) {
        }
    }
    id browseEndpoint = YTMGlassValue(endpoint, @"browseEndpoint");
    if (browseEndpoint == nil &&
        [endpoint respondsToSelector:NSSelectorFromString(@"browseId")]) {
        browseEndpoint = endpoint;
    }
    return YTMGlassValue(browseEndpoint, @"browseId");
}

static void YTMGlassAttachDownloads(UIViewController *controller) {
    if (!YTMGlassMasterEnabled() ||
        ![YTMGlassBrowseIdentifier(controller) isEqualToString:YTMGlassPivotIdentifier] ||
        objc_getAssociatedObject(controller, YTMGlassDownloadsAssociation) != nil) {
        return;
    }
    YTMGlassDownloadsController *downloads = [YTMGlassDownloadsController new];
    [controller addChildViewController:downloads];
    downloads.view.frame = controller.view.bounds;
    downloads.view.autoresizingMask = UIViewAutoresizingFlexibleWidth |
        UIViewAutoresizingFlexibleHeight;
    [controller.view addSubview:downloads.view];
    [downloads didMoveToParentViewController:controller];
    objc_setAssociatedObject(controller,
                             YTMGlassDownloadsAssociation,
                             downloads,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void YTMGlassTryAttachDownloads(UIViewController *controller) {
    YTMGlassAttachDownloads(controller);
    if (objc_getAssociatedObject(controller, YTMGlassDownloadsAssociation) == nil) {
        dispatch_async(dispatch_get_main_queue(), ^{
            YTMGlassAttachDownloads(controller);
        });
    }
}

static void YTMGlassAppViewDidLoad(UIViewController *receiver, SEL selector) {
    if (OriginalAppViewDidLoad != NULL) {
        ((void (*)(id, SEL))OriginalAppViewDidLoad)(receiver, selector);
    }
    YTMGlassTryAttachDownloads(receiver);
}

static void YTMGlassBrowseViewDidLoad(UIViewController *receiver, SEL selector) {
    if (OriginalBrowseViewDidLoad != NULL) {
        ((void (*)(id, SEL))OriginalBrowseViewDidLoad)(receiver, selector);
    }
    YTMGlassTryAttachDownloads(receiver);
}

static void YTMGlassBrowseResponseViewDidLoad(UIViewController *receiver,
                                            SEL selector) {
    if (OriginalBrowseResponseViewDidLoad != NULL) {
        ((void (*)(id, SEL))OriginalBrowseResponseViewDidLoad)(receiver, selector);
    }
    YTMGlassTryAttachDownloads(receiver);
}

static void YTMGlassWrapperViewDidLoad(UIViewController *receiver, SEL selector) {
    if (OriginalWrapperViewDidLoad != NULL) {
        ((void (*)(id, SEL))OriginalWrapperViewDidLoad)(receiver, selector);
    }
    YTMGlassTryAttachDownloads(receiver);
}

static id YTMGlassTabValue(id receiver, NSArray<NSString *> *selectors) {
    for (NSString *name in selectors) {
        SEL selector = NSSelectorFromString(name);
        if ([receiver respondsToSelector:selector]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(receiver, selector);
            if (value != nil) {
                return value;
            }
        }
    }
    return nil;
}

static NSString *YTMGlassTabToken(id item) {
    for (NSString *selectorName in @[
        @"pivotIdentifier",
        @"tabIdentifier",
        @"browseId"
    ]) {
        id value = YTMGlassTabValue(item, @[selectorName]);
        if ([value isKindOfClass:NSString.class] && [value length] != 0) {
            return [value lowercaseString];
        }
    }
    NSArray<NSString *> *activeRenderers =
        YTMGlassInteger(item, @"hasPivotBarItemRenderer") != 0
            ? @[@"pivotBarItemRenderer"]
            : (YTMGlassInteger(item, @"hasPivotBarIconOnlyItemRenderer") != 0
                ? @[@"pivotBarIconOnlyItemRenderer"]
                : @[@"pivotBarItemRenderer", @"pivotBarIconOnlyItemRenderer"]);
    for (NSString *rendererName in activeRenderers) {
        id nested = YTMGlassTabValue(item, @[rendererName]);
        if (nested != nil && nested != item) {
            NSString *token = YTMGlassTabToken(nested);
            if (token.length != 0) {
                return token;
            }
        }
    }
    id renderer = YTMGlassTabValue(item, @[@"renderer"]);
    if (renderer != nil && renderer != item) {
        NSString *token = YTMGlassTabToken(renderer);
        if (token.length != 0) {
            return token;
        }
    }
    id endpoint = YTMGlassTabValue(item, @[@"navigationEndpoint", @"endpoint"]);
    id browseEndpoint = YTMGlassTabValue(endpoint, @[@"browseEndpoint"]);
    id browseID = YTMGlassTabValue(browseEndpoint ?: endpoint, @[@"browseId"]);
    if ([browseID isKindOfClass:NSString.class] && [browseID length] != 0) {
        return [browseID lowercaseString];
    }
    id identifier = YTMGlassTabValue(item, @[@"identifier"]);
    return [identifier isKindOfClass:NSString.class]
        ? [identifier lowercaseString]
        : @"";
}

static NSMutableDictionary<NSString *, NSString *> *YTMGlassStartupIdentifiers;

static NSString *YTMGlassRawTabIdentifier(id item, NSUInteger depth) {
    if (item == nil || depth > 3) return nil;
    for (NSString *name in @[@"pivotIdentifier", @"tabIdentifier", @"browseId"]) {
        id value = YTMGlassTabValue(item, @[name]);
        if ([value isKindOfClass:NSString.class] && [value length] != 0) {
            return value;
        }
    }
    for (NSString *name in @[@"pivotBarItemRenderer", @"pivotBarIconOnlyItemRenderer",
                             @"renderer", @"navigationEndpoint", @"endpoint",
                             @"browseEndpoint"]) {
        id nested = YTMGlassTabValue(item, @[name]);
        if (nested == nil || nested == item) continue;
        NSString *found = YTMGlassRawTabIdentifier(nested, depth + 1);
        if (found.length != 0) return found;
    }
    return nil;
}

static void YTMGlassNoteStartupIdentifier(NSString *canonical, id item) {
    if (canonical.length == 0) return;
    NSString *identifier = YTMGlassRawTabIdentifier(item, 0);
    if (identifier.length == 0) return;
    if (YTMGlassStartupIdentifiers == nil) {
        YTMGlassStartupIdentifiers = [NSMutableDictionary dictionary];
    }
    if ([YTMGlassStartupIdentifiers[canonical] isEqualToString:identifier]) return;
    YTMGlassStartupIdentifiers[canonical] = identifier;
    [NSUserDefaults.standardUserDefaults
        setObject:YTMGlassStartupIdentifiers.allKeys
           forKey:@"YTMGlass.Preference.Tabs.Known"];
}

// The playlist picked for the Playlist tab, as a browse id (VL + playlist id).
static NSString *YTMGlassCustomPlaylistBrowseID(void) {
    id stored = [NSUserDefaults.standardUserDefaults objectForKey:@"YTMGlass.Preference.Tabs.CustomPlaylist"];
    if (![stored isKindOfClass:NSString.class] || [stored length] == 0) return nil;
    return [@"VL" stringByAppendingString:stored];
}

// Playlist ids are random letters, so match the Playlist tab exactly and
// before the other tabs' substring checks.
static BOOL YTMGlassIsCustomPlaylistToken(NSString *token) {
    NSString *browseID = YTMGlassCustomPlaylistBrowseID();
    return browseID != nil && [token isEqualToString:browseID.lowercaseString];
}

// YouTube Music tabs (9.49): Home, Search, Explore, Samples, Library, Upgrade.
static NSString *YTMGlassMusicTabCanonical(NSString *token) {
    if ([token containsString:@"music_home"] || [token isEqualToString:@"home"]) return @"home";
    if ([token containsString:@"search"]) return @"search";
    if ([token containsString:@"explore"]) return @"explore";
    if ([token containsString:@"immersive"] || [token containsString:@"sample"]) return @"samples";
    if ([token containsString:@"library"]) return @"library";
    if ([token containsString:@"unlimited"] || [token containsString:@"upgrade"] ||
        [token containsString:@"premium"]) return @"upgrade";
    return nil;
}

static NSString *YTMGlassHideKeyForToken(NSString *token) {
    NSString *music = YTMGlassMusicTabCanonical(token);
    if (music == nil) return nil;
    NSDictionary *keys = @{
        @"home": @"YTMGlass.Preference.Tabs.Hidden.Home",
        @"search": @"YTMGlass.Preference.Tabs.Hidden.Search",
        @"explore": @"YTMGlass.Preference.Tabs.Hidden.ExploreTab",
        @"samples": @"YTMGlass.Preference.Tabs.Hidden.Samples",
        @"library": @"YTMGlass.Preference.Tabs.Hidden.Library",
        @"upgrade": @"YTMGlass.Preference.Tabs.Hidden.Upgrade"
    };
    return keys[music];
}

__attribute__((unused)) static NSString *YTMGlassYouTubeHideKeyForToken(NSString *token) {
    if (YTMGlassIsCustomPlaylistToken(token)) return @"YTMGlass.Preference.Tabs.Hidden.CustomPlaylist";
    if ([token containsString:@"uc-9-kytw8zkzndhqj6fgpwq"] ||
        [token containsString:@"music_home"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Music";
    }
    if ([token containsString:@"uc4r8dwomoi7cawx8_ljqhig"] ||
        [token containsString:@"trending_live"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Live";
    }
    if ([token containsString:@"ucopncn46ubxvtpkmrmu4abg"] ||
        [token containsString:@"gaming"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Gaming";
    }
    if ([token containsString:@"ucyfdidrxbb8qhf0nx7iooyw"] ||
        [token containsString:@"news"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.News";
    }
    if ([token containsString:@"fecommunity"] ||
        [token containsString:@"communit"] ||
        [token containsString:@"post"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Posts";
    }
    if ([token containsString:@"ucegdi0xixxz-qjofpf4jskw"] ||
        [token containsString:@"sports"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Sports";
    }
    if ([token containsString:@"uctfrv9o2ahqozjjynzrv-xg"] ||
        [token containsString:@"learning"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Learning";
    }
    if ([token containsString:@"ucrpq4p1ql_hg8rkxikm1moq"] ||
        [token containsString:@"fashion"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Fashion";
    }
    if ([token containsString:@"feplaylist_aggregation"] ||
        [token containsString:@"playlist_aggregation"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Playlists";
    }
    if ([token containsString:@"fehistory"] ||
        [token isEqualToString:@"history"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.History";
    }
    if ([token containsString:@"fenotifications_inbox"] ||
        [token containsString:@"notifications_inbox"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Notifs";
    }
    if ([token isEqualToString:@"vlwl"] ||
        [token containsString:@"watch_later"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.WatchLater";
    }
    if ([token containsString:@"short"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Shorts";
    }
    if ([token containsString:@"subscription"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Subscriptions";
    }
    if ([token containsString:@"library"] ||
        [token containsString:@"you_tab"] ||
        [token isEqualToString:@"you"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Library";
    }
    if ([token containsString:@"create"] ||
        [token containsString:@"upload"] ||
        [token containsString:@"plus"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Create";
    }
    if ([token containsString:@"home"] ||
        [token containsString:@"what_to_watch"]) {
        return @"YTMGlass.Preference.Tabs.Hidden.Home";
    }
    return nil;
}

// Unknown tabs keep their own token, so new or Premium-only tabs never come back nil.
static NSString *YTMGlassCanonicalTabToken(NSString *token) {
    return YTMGlassMusicTabCanonical(token) ?: (token.length != 0 ? token : @"unknown");
}

__attribute__((unused)) static NSString *YTMGlassYouTubeCanonicalTabToken(NSString *token) {
    if (YTMGlassIsCustomPlaylistToken(token)) return @"customplaylist";
    if ([token containsString:@"uc-9-kytw8zkzndhqj6fgpwq"] ||
        [token containsString:@"music_home"]) {
        return @"music";
    }
    if ([token containsString:@"uc4r8dwomoi7cawx8_ljqhig"] ||
        [token containsString:@"trending_live"]) {
        return @"live";
    }
    if ([token containsString:@"ucopncn46ubxvtpkmrmu4abg"] ||
        [token containsString:@"gaming"]) {
        return @"gaming";
    }
    if ([token containsString:@"ucyfdidrxbb8qhf0nx7iooyw"] ||
        [token containsString:@"news"]) {
        return @"news";
    }
    if ([token containsString:@"fecommunity"] ||
        [token containsString:@"communit"] ||
        [token containsString:@"post"]) {
        return @"posts";
    }
    if ([token containsString:@"ucegdi0xixxz-qjofpf4jskw"] ||
        [token containsString:@"sports"]) {
        return @"sports";
    }
    if ([token containsString:@"uctfrv9o2ahqozjjynzrv-xg"] ||
        [token containsString:@"learning"]) {
        return @"learning";
    }
    if ([token containsString:@"ucrpq4p1ql_hg8rkxikm1moq"] ||
        [token containsString:@"fashion"]) {
        return @"fashion";
    }
    if ([token containsString:@"feplaylist_aggregation"] ||
        [token containsString:@"playlist_aggregation"]) {
        return @"playlists";
    }
    if ([token containsString:@"fehistory"] ||
        [token isEqualToString:@"history"]) {
        return @"history";
    }
    if ([token containsString:@"fenotifications_inbox"] ||
        [token containsString:@"notifications_inbox"]) {
        return @"notifications";
    }
    if ([token isEqualToString:@"vlwl"] ||
        [token containsString:@"watch_later"]) {
        return @"watchlater";
    }
    if ([token containsString:@"short"] || [token containsString:@"reel"]) {
        return @"shorts";
    }
    if ([token containsString:@"subscription"]) {
        return @"subscriptions";
    }
    if ([token containsString:@"library"] ||
        [token containsString:@"you_tab"] ||
        [token isEqualToString:@"you"]) {
        return @"you";
    }
    if ([token containsString:@"create"] ||
        [token containsString:@"upload"] ||
        [token containsString:@"plus"]) {
        return @"create";
    }
    if ([token containsString:@"home"] ||
        [token containsString:@"what_to_watch"]) {
        return @"home";
    }
    return token;
}

static NSArray *YTMGlassTabItems(id renderer, NSString **setterName) {
    NSArray<NSString *> *getters = @[
        @"itemsArray",
        @"items",
        @"pivotBarItemsArray",
        @"pivotBarItems"
    ];
    NSArray<NSString *> *setters = @[
        @"setItemsArray:",
        @"setItems:",
        @"setPivotBarItemsArray:",
        @"setPivotBarItems:"
    ];
    for (NSUInteger index = 0; index < getters.count; index++) {
        id value = YTMGlassTabValue(renderer, @[getters[index]]);
        if ([value isKindOfClass:NSArray.class]) {
            if (setterName != NULL) {
                *setterName = setters[index];
            }
            return value;
        }
    }
    return nil;
}

static NSInteger YTMGlassTabOrderIndex(NSString *token, NSArray *order) {
    NSString *canonical = YTMGlassCanonicalTabToken(token);
    for (NSUInteger index = 0; index < order.count; index++) {
        id value = order[index];
        if (![value isKindOfClass:NSString.class]) continue;
        NSString *entry = [value lowercaseString];
        if ([canonical isEqualToString:entry] ||
            [canonical isEqualToString:YTMGlassCanonicalTabToken(entry)]) {
            return (NSInteger)index;
        }
    }
    for (NSUInteger index = 0; index < order.count; index++) {
        id value = order[index];
        if (![value isKindOfClass:NSString.class]) continue;
        if ([token containsString:[value lowercaseString]]) return (NSInteger)index;
    }
    return NSIntegerMax;
}

static void YTMGlassSetTabTitle(id target, NSString *text) {
    Class formattedClass = NSClassFromString(@"YTIFormattedString");
    SEL formattedSelector = NSSelectorFromString(@"formattedStringWithString:");
    id value = text;
    if (formattedClass != Nil && [formattedClass respondsToSelector:formattedSelector]) {
        value = ((id (*)(id, SEL, id))objc_msgSend)(
            formattedClass,
            formattedSelector,
            text
        );
    }
    SEL selector = NSSelectorFromString(@"setTitle:");
    if ([target respondsToSelector:selector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(target, selector, value);
    }
}

static void YTMGlassApplyTabName(id item, NSString *token) {
    NSDictionary *names =
        [NSUserDefaults.standardUserDefaults dictionaryForKey:@"YTMGlass.Preference.Tabs.Names"];
    NSString *replacement = names[token] ?: names[YTMGlassCanonicalTabToken(token)];
    if (![replacement isKindOfClass:NSString.class] || replacement.length == 0) {
        return;
    }
    // Only touch the renderer that's set. Reading an unset one makes an empty
    // renderer, and setting its title replaces the real tab with a blank one.
    id target = item;
    if (YTMGlassInteger(item, @"hasPivotBarItemRenderer") != 0) {
        target = YTMGlassTabValue(item, @[@"pivotBarItemRenderer"]);
    } else if (YTMGlassInteger(item, @"hasPivotBarIconOnlyItemRenderer") != 0) {
        return; // icon-only tabs have no title
    }
    if (target == nil) return;
    YTMGlassSetTabTitle(target, replacement);
}

static BOOL YTMGlassTabFieldSet(id message, NSString *field) {
    NSString *suffix = [[field substringToIndex:1].uppercaseString stringByAppendingString:[field substringFromIndex:1]];
    SEL has = NSSelectorFromString([@"has" stringByAppendingString:suffix]);
    return ![message respondsToSelector:has] || ((BOOL (*)(id, SEL))objc_msgSend)(message, has);
}

static NSString *YTMGlassTabSetter(NSString *field) {
    return [NSString stringWithFormat:@"set%@%@:", [field substringToIndex:1].uppercaseString,
                                      [field substringFromIndex:1]];
}

static int32_t YTMGlassOneofCase(id message, NSString *oneof) {
    SEL selector = NSSelectorFromString([oneof stringByAppendingString:@"OneOfCase"]);
    return [message respondsToSelector:selector] ? ((int32_t (*)(id, SEL))objc_msgSend)(message, selector) : 0;
}

static const int32_t YTMGlassIconOnlyItemCase = 318370163;

static id YTMGlassLabeledTab(id item) {
    if (YTMGlassFeatureEnabled(@"YTMGlass.Preference.Tabs.LabelsHidden") ||
        YTMGlassOneofCase(item, @"items") != YTMGlassIconOnlyItemCase) {
        return item;
    }
    id iconOnly = YTMGlassValue(item, @"pivotBarIconOnlyItemRenderer");
    id label = YTMGlassValue(YTMGlassValue(YTMGlassValue(iconOnly, @"accessibility"), @"accessibilityData"), @"label");
    id renderer = YTMGlassNew(@"YTIPivotBarItemRenderer");
    id supported = YTMGlassNew(@"YTIPivotBarSupportedRenderers");
    if (![label isKindOfClass:NSString.class] || [label length] == 0 || renderer == nil || supported == nil) {
        return item;
    }
    for (NSString *field in @[@"pivotIdentifier", @"targetId", @"navigationEndpoint", @"accessibility",
                              @"presentationStyle", @"trackingParams", @"progressIndicator",
                              @"onSelected", @"onDeselected", @"indicator", @"onLongPress"]) {
        if (YTMGlassTabFieldSet(iconOnly, field)) {
            YTMGlassSetValue(renderer, YTMGlassTabSetter(field), YTMGlassValue(iconOnly, field));
        }
    }
    NSString *image = @{@5: @"icon", @10: @"thumbnail", @16: @"avatar"}[@(YTMGlassOneofCase(iconOnly, @"image"))];
    if (image != nil) {
        YTMGlassSetValue(renderer, YTMGlassTabSetter(image), YTMGlassValue(iconOnly, image));
    }
    for (NSString *field in @[@"navigationType", @"notificationSelectionBehavior", @"isDisabled"]) {
        SEL getter = NSSelectorFromString(field);
        SEL setter = NSSelectorFromString(YTMGlassTabSetter(field));
        if (![iconOnly respondsToSelector:getter] || ![renderer respondsToSelector:setter] ||
            !YTMGlassTabFieldSet(iconOnly, field)) {
            continue;
        }
        if ([field isEqualToString:@"isDisabled"]) {
            BOOL value = ((BOOL (*)(id, SEL))objc_msgSend)(iconOnly, getter);
            ((void (*)(id, SEL, BOOL))objc_msgSend)(renderer, setter, value);
        } else {
            int32_t value = ((int32_t (*)(id, SEL))objc_msgSend)(iconOnly, getter);
            ((void (*)(id, SEL, int32_t))objc_msgSend)(renderer, setter, value);
        }
    }
    YTMGlassSetTabTitle(renderer, label);
    YTMGlassSetValue(supported, @"setPivotBarItemRenderer:", renderer);
    return supported;
}

static void YTMGlassFillEmptyTabTitle(id item) {
    if (YTMGlassFeatureEnabled(@"YTMGlass.Preference.Tabs.LabelsHidden")) return;
    id renderer = YTMGlassValue(item, @"pivotBarItemRenderer");
    if (renderer == nil) return;
    id title = YTMGlassValue(YTMGlassValue(renderer, @"title"), @"stringWithFormattingRemoved");
    if ([title isKindOfClass:NSString.class] && [title length] != 0) return;
    id label = YTMGlassValue(YTMGlassValue(YTMGlassValue(renderer, @"accessibility"), @"accessibilityData"), @"label");
    if (![label isKindOfClass:NSString.class] || [label length] == 0) return;
    YTMGlassSetTabTitle(renderer, label);
}

static BOOL YTMGlassIsDownloadTab(id item) {
    NSString *token = YTMGlassTabToken(item);
    if ([token containsString:@"ytmglass"]) {
        return YES;
    }
    NSString *identifier = YTMGlassRawTabIdentifier(item, 0);
    if (identifier.length != 0) {
        return [[identifier lowercaseString] containsString:@"ytmglass"];
    }
    NSString *description = [[item description] lowercaseString];
    return [description containsString:@"feytmglass"] ||
        [description containsString:@"ytmglass"];
}

static void YTMGlassSetPivotRenderer(id receiver, SEL selector, id renderer) {
    if (renderer != nil) {
        NSString *setterName = nil;
        NSArray *items = YTMGlassTabItems(renderer, &setterName);
        if (items != nil) {
            NSMutableArray *filtered = [NSMutableArray array];
            BOOL hasDownloadTab = NO;
            for (id item in items) {
                id candidate = item;
                NSString *token = YTMGlassTabToken(candidate);
                if (YTMGlassIsDownloadTab(candidate)) {
                    BOOL duplicate = hasDownloadTab;
                    hasDownloadTab = YES;
                    YTMGlassNoteStartupIdentifier(@"ytmglass", candidate);
                    if (!duplicate && YTMGlassMasterEnabled() &&
                        ![NSUserDefaults.standardUserDefaults boolForKey:@"YTMGlass.Preference.Tabs.Hidden.YTMGlassTab"]) {
                        [filtered addObject:candidate];
                    }
                    continue;
                }
                NSString *hideKey = YTMGlassHideKeyForToken(token);
                YTMGlassDebugLog(@"tabs", @"music tab token=%@ canonical=%@", token, YTMGlassCanonicalTabToken(token));
                YTMGlassNoteStartupIdentifier(YTMGlassCanonicalTabToken(token), candidate);
                if (YTMGlassMasterEnabled() && hideKey != nil &&
                    [NSUserDefaults.standardUserDefaults boolForKey:hideKey]) {
                    continue;
                }
                if (YTMGlassMasterEnabled()) {
                    candidate = YTMGlassLabeledTab(candidate);
                    YTMGlassApplyTabName(candidate, token);
                }
                [filtered addObject:candidate];
            }

            NSMutableArray<NSDictionary *> *extraTabs = [@[
                @{@"token": @"music", @"id": @"UC-9-kyTW8ZkZNDHQJ6FgpwQ",
                  @"title": @"Music", @"key": @"YTMGlass.Preference.Tabs.Hidden.Music", @"icon": @1001},
                @{@"token": @"live", @"id": @"UC4R8DWoMoI7CAwX8_LjQHig",
                  @"title": @"Live", @"key": @"YTMGlass.Preference.Tabs.Hidden.Live", @"icon": @1002},
                @{@"token": @"gaming", @"id": @"UCOpNcN46UbXVtpKMrmU4Abg",
                  @"title": @"Gaming", @"key": @"YTMGlass.Preference.Tabs.Hidden.Gaming", @"icon": @1003},
                @{@"token": @"news", @"id": @"UCYfdidRxbB8Qhf0Nx7ioOYw",
                  @"title": @"News", @"key": @"YTMGlass.Preference.Tabs.Hidden.News", @"icon": @1004},
                @{@"token": @"sports", @"id": @"UCEgdi0XIXXZ-qJOFPf4JSKw",
                  @"title": @"Sports", @"key": @"YTMGlass.Preference.Tabs.Hidden.Sports", @"icon": @1005},
                @{@"token": @"learning", @"id": @"UCtFRv9O2AHqOZjjynzrv-xg",
                  @"title": @"Learning", @"key": @"YTMGlass.Preference.Tabs.Hidden.Learning", @"icon": @1006},
                @{@"token": @"fashion", @"id": @"UCrpQ4p1Ql_hG8rKXIKM1MOQ",
                  @"title": @"Fashion", @"key": @"YTMGlass.Preference.Tabs.Hidden.Fashion", @"icon": @1007},
                @{@"token": @"playlists", @"id": @"FEplaylist_aggregation",
                  @"title": @"Playlists", @"key": @"YTMGlass.Preference.Tabs.Hidden.Playlists", @"icon": @1008},
                @{@"token": @"history", @"id": @"FEhistory",
                  @"title": @"History", @"key": @"YTMGlass.Preference.Tabs.Hidden.History", @"icon": @1009},
                @{@"token": @"notifications", @"id": @"FEnotifications_inbox",
                  @"title": @"Notifs", @"key": @"YTMGlass.Preference.Tabs.Hidden.Notifs", @"icon": @1010},
                @{@"token": @"watchlater", @"id": @"VLWL",
                  @"title": @"WLater", @"key": @"YTMGlass.Preference.Tabs.Hidden.WatchLater", @"icon": @1011},
                @{@"token": @"posts", @"id": @"FEpost_home",
                  @"title": @"Posts", @"key": @"YTMGlass.Preference.Tabs.Hidden.Posts", @"icon": @1012},
                @{@"token": @"subscriptions", @"id": @"FEsubscriptions",
                  @"title": YTMGlassLocalized(@"Subscriptions"),
                  @"key": @"YTMGlass.Preference.Tabs.Hidden.Subscriptions",
                  @"icon": @(YTMGlassSubscriptionsIconType() > 0 ? YTMGlassSubscriptionsIconType() : 1013)}
            ] mutableCopy];
            NSString *playlistBrowseID = YTMGlassCustomPlaylistBrowseID();
            if (playlistBrowseID != nil) {
                [extraTabs addObject:@{@"token": @"customplaylist", @"id": playlistBrowseID,
                    @"title": @"Playlist", @"key": @"YTMGlass.Preference.Tabs.Hidden.CustomPlaylist", @"icon": @1014}];
            }
            NSMutableSet<NSString *> *present = [NSMutableSet set];
            for (id item in filtered) {
                [present addObject:YTMGlassCanonicalTabToken(YTMGlassTabToken(item))];
            }
            NSDictionary *customNames =
                [NSUserDefaults.standardUserDefaults dictionaryForKey:@"YTMGlass.Preference.Tabs.Names"];
            [extraTabs removeAllObjects];
            // Explore, for accounts Music doesn't send it to. Only added once
            // it's turned on in Tabs, so accounts that already have it keep theirs.
            [extraTabs addObject:@{@"token": @"explore", @"id": @"FEmusic_explore",
                @"title": YTMGlassLocalized(@"Explore"), @"key": @"YTMGlass.Preference.Tabs.Hidden.ExploreTab",
                @"icon": @1015, @"optIn": @YES}];
            for (NSDictionary *entry in extraTabs) {
                NSString *token = entry[@"token"];
                if ([NSUserDefaults.standardUserDefaults boolForKey:entry[@"key"]] ||
                    [present containsObject:token]) {
                    continue;
                }
                if ([entry[@"optIn"] boolValue] &&
                    [NSUserDefaults.standardUserDefaults objectForKey:entry[@"key"]] == nil) {
                    continue;
                }
                NSString *title = customNames[token] ?: entry[@"title"];
                id item = YTMGlassMakeBrowsePivotItem(entry[@"id"],
                                                     title,
                                                     [entry[@"icon"] integerValue]);
                if (item != nil) {
                    id itemRenderer = YTMGlassValue(item, @"pivotBarItemRenderer");
                    if (itemRenderer != nil) {
                        objc_setAssociatedObject(itemRenderer, YTMGlassBuiltTabAssociation, @YES,
                                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    YTMGlassNoteStartupIdentifier(token, item);
                    [filtered addObject:item];
                    [present addObject:token];
                }
            }

            // No YTMGlass downloads tab in Music.
            if (NO && YTMGlassMasterEnabled() && !hasDownloadTab &&
                ![NSUserDefaults.standardUserDefaults boolForKey:@"YTMGlass.Preference.Tabs.Hidden.YTMGlassTab"]) {
                id downloadItem = YTMGlassMakePivotItem();
                if (downloadItem != nil) {
                    YTMGlassNoteStartupIdentifier(@"ytmglass", downloadItem);
                    [filtered addObject:downloadItem];
                }
            }

            if (YTMGlassMasterEnabled()) {
                for (id item in filtered) {
                    if (![YTMGlassCanonicalTabToken(YTMGlassTabToken(item)) isEqualToString:@"create"]) {
                        YTMGlassFillEmptyTabTitle(item);
                    }
                }
            }

            NSArray *order =
                [NSUserDefaults.standardUserDefaults arrayForKey:@"YTMGlass.Preference.Tabs.Order"];
            if (YTMGlassMasterEnabled() && order.count != 0) {
                [filtered sortUsingComparator:^NSComparisonResult(id left, id right) {
                    NSInteger leftIndex =
                        YTMGlassTabOrderIndex(YTMGlassTabToken(left), order);
                    NSInteger rightIndex =
                        YTMGlassTabOrderIndex(YTMGlassTabToken(right), order);
                    if (leftIndex == rightIndex) {
                        return NSOrderedSame;
                    }
                    return leftIndex < rightIndex
                        ? NSOrderedAscending
                        : NSOrderedDescending;
                }];
            }

            NSMutableArray<NSString *> *finalTokens = [NSMutableArray array];
            for (id item in filtered) {
                NSString *token = YTMGlassTabToken(item);
                [finalTokens addObject:[NSString stringWithFormat:@"%@=%ld", YTMGlassCanonicalTabToken(token),
                    (long)YTMGlassTabOrderIndex(token, order ?: @[])]];
            }
            YTMGlassDebugLog(@"tabbar", @"order %@ final %@", [order componentsJoinedByString:@","],
                           [finalTokens componentsJoinedByString:@","]);
            NSString *firstIdentifier = filtered.count != 0 ? YTMGlassRawTabIdentifier(filtered.firstObject, 0) : nil;
            if (firstIdentifier.length != 0) YTMGlassFirstVisiblePivot = [firstIdentifier copy];
            SEL setter = NSSelectorFromString(setterName);
            if ([items isKindOfClass:NSMutableArray.class]) {
                [(NSMutableArray *)items setArray:filtered];
            } else if ([renderer respondsToSelector:setter]) {
                ((void (*)(id, SEL, id))objc_msgSend)(renderer, setter, filtered);
            }
        }
    }

    static Class floatingClass;
    if (floatingClass == Nil) floatingClass = NSClassFromString(@"YTFloatingPivotBarView");
    BOOL floating = floatingClass != Nil && [receiver isKindOfClass:floatingClass];
    if (floating) {
        NSArray *tabs = renderer != nil ? YTMGlassTabItems(renderer, NULL) : nil;
        YTMGlassDebugLog(@"tabbar", @"floating bar renderer tabs=%lu", (unsigned long)tabs.count);
    }
    IMP original = floating ? OriginalSetFloatingPivotRenderer : OriginalSetPivotRenderer;
    if (original != NULL) {
        ((void (*)(id, SEL, id))original)(receiver, selector, renderer);
    }
}

static id YTMGlassItemRenderer(UIView *view);

static BOOL YTMGlassItemFlag(UIView *item, const char *name) {
    Ivar flag = class_getInstanceVariable(object_getClass(item), name);
    return flag != NULL && strcmp(ivar_getTypeEncoding(flag), @encode(BOOL)) == 0 &&
        *(BOOL *)((uint8_t *)(__bridge void *)item + ivar_getOffset(flag));
}

static IMP OriginalIsIconsOnly;

static BOOL YTMGlassIsIconsOnly(id receiver, SEL selector) {
    if (!YTMGlassFeatureEnabled(@"YTMGlass.Preference.Tabs.LabelsHidden")) return NO;
    return OriginalIsIconsOnly != NULL && ((BOOL (*)(id, SEL))OriginalIsIconsOnly)(receiver, selector);
}

static BOOL YTMGlassYouTubeDropsTabTitle(UIView *item) {
    if (!YTMGlassItemFlag(item, "_enableIconOnlyBottomNav") && !YTMGlassItemFlag(item, "_enableIconOnlyOfflinePivotBar")) {
        return NO;
    }
    id renderer = YTMGlassItemRenderer(item);
    if (renderer == nil) return NO;
    id title = YTMGlassValue(YTMGlassValue(renderer, @"title"), @"stringWithFormattingRemoved");
    return ![title isKindOfClass:NSString.class] || [title length] == 0;
}

static BOOL YTMGlassYouTubeHidesTabLabels(UIView *item) {
    if (YTMGlassYouTubeDropsTabTitle(item)) return YES;
    SEL getter = NSSelectorFromString(@"hideLabel");
    if ([item respondsToSelector:getter] && ((BOOL (*)(id, SEL))objc_msgSend)(item, getter)) return YES;
    SEL barGetter = NSSelectorFromString(@"hideItemLabels");
    for (UIView *bar = item.superview; bar != nil; bar = bar.superview) {
        if ([bar respondsToSelector:barGetter]) return ((BOOL (*)(id, SEL))objc_msgSend)(bar, barGetter);
    }
    return NO;
}

static BOOL YTMGlassTabLabelsHidden(UIView *item) {
    BOOL hidden = YTMGlassFeatureEnabled(@"YTMGlass.Preference.Tabs.LabelsHidden");
    static Class floatingClass;
    if (floatingClass == Nil) floatingClass = NSClassFromString(@"YTFloatingPivotBarView");
    SEL getter = NSSelectorFromString(@"hideLabel");
    SEL setter = NSSelectorFromString(@"setHideLabel:");
    if (floatingClass == Nil || ![item respondsToSelector:getter] || ![item respondsToSelector:setter]) {
        return hidden || YTMGlassYouTubeHidesTabLabels(item);
    }
    UIView *bar = item.superview;
    while (bar != nil && ![bar isKindOfClass:floatingClass]) bar = bar.superview;
    if (bar == nil) return hidden || YTMGlassYouTubeHidesTabLabels(item);
    if (((BOOL (*)(id, SEL))objc_msgSend)(item, getter) != hidden) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(item, setter, hidden);
        [item setNeedsLayout];
    }
    return hidden || YTMGlassYouTubeDropsTabTitle(item);
}

static void YTMGlassSetLabelsHidden(UIView *view, BOOL hidden) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:UILabel.class]) {
            subview.hidden = hidden;
            subview.alpha = hidden ? 0.0 : 1.0;
        }
        YTMGlassSetLabelsHidden(subview, hidden);
    }
}

static BOOL YTMGlassInsidePivotItem(UIView *view) {
    for (UIView *current = view.superview; current != nil; current = current.superview) {
        if ([NSStringFromClass(current.class) containsString:@"PivotBarItemView"]) {
            return YES;
        }
    }
    return NO;
}

static UIView *YTMGlassPivotItemAncestor(UIView *view) {
    for (UIView *current = view.superview; current != nil; current = current.superview) {
        if ([NSStringFromClass(current.class) containsString:@"PivotBarItemView"]) {
            return current;
        }
    }
    return nil;
}

static void YTMGlassPivotLabelSetHidden(UILabel *receiver,
                                      SEL selector,
                                      BOOL hidden) {
    if (YTMGlassFeatureEnabled(@"YTMGlass.Preference.Tabs.LabelsHidden") &&
        YTMGlassInsidePivotItem(receiver)) {
        hidden = YES;
    }
    if (OriginalPivotLabelSetHidden != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalPivotLabelSetHidden)(
            receiver, selector, hidden
        );
    }
}

static void YTMGlassPivotLabelSetAlpha(UILabel *receiver,
                                     SEL selector,
                                     CGFloat alpha) {
    if (YTMGlassFeatureEnabled(@"YTMGlass.Preference.Tabs.LabelsHidden") &&
        YTMGlassInsidePivotItem(receiver)) {
        alpha = 0.0;
    }
    if (OriginalPivotLabelSetAlpha != NULL) {
        ((void (*)(id, SEL, CGFloat))OriginalPivotLabelSetAlpha)(
            receiver, selector, alpha
        );
    }
}

static UIImageView *YTMGlassFindImageView(UIView *view);

static BOOL YTMGlassContainsLabel(UIView *view) {
    if ([view isKindOfClass:UILabel.class]) return YES;
    for (UIView *child in view.subviews) {
        if (YTMGlassContainsLabel(child)) return YES;
    }
    return NO;
}

static void YTMGlassCollectIconCandidates(UIView *view,
                                        UIView *root,
                                        NSMutableArray<UIView *> *candidates) {
    if (view != root && ![view isKindOfClass:UILabel.class]) {
        NSString *name = NSStringFromClass(view.class).lowercaseString;
        CGFloat width = CGRectGetWidth(view.bounds);
        CGFloat height = CGRectGetHeight(view.bounds);
        BOOL iconClass = [view isKindOfClass:UIImageView.class] ||
            [name containsString:@"icon"] || [name containsString:@"image"];
        BOOL iconSize = width >= 12.0 && height >= 12.0 &&
            width <= 64.0 && height <= 64.0;
        if ((view.tag == 0x59414345 || view.tag == YTMGlassExtraIconTag ||
             iconClass) && iconSize) {
            [candidates addObject:view];
        }
    }
    for (UIView *child in view.subviews) {
        YTMGlassCollectIconCandidates(child, root, candidates);
    }
}

static UIView *YTMGlassIconContainer(UIView *candidate, UIView *root) {
    UIView *container = candidate;
    while (container.superview != nil && container.superview != root) {
        UIView *parent = container.superview;
        if (YTMGlassContainsLabel(parent) ||
            CGRectGetWidth(parent.bounds) > 80.0 ||
            CGRectGetHeight(parent.bounds) > 80.0) {
            break;
        }
        container = parent;
    }
    return container;
}

static void YTMGlassCenterPivotIcon(UIView *view, BOOL centered) {
    if (!centered) return;
    NSMutableArray<UIView *> *candidates = [NSMutableArray array];
    YTMGlassCollectIconCandidates(view, view, candidates);
    UIView *candidate = nil;
    CGFloat bestScore = CGFLOAT_MAX;
    CGPoint rootCenter = CGPointMake(CGRectGetMidX(view.bounds),
                                     CGRectGetMidY(view.bounds));
    for (UIView *item in candidates) {
        CGPoint center = [item.superview convertPoint:item.center toView:view];
        CGFloat score = fabs(center.x - rootCenter.x) +
            fabs(CGRectGetWidth(item.bounds) - 24.0) * 0.25 +
            (item.hidden ? 100.0 : 0.0);
        if (item.tag == 0x59414345 || item.tag == YTMGlassExtraIconTag) {
            score -= 1000.0;
        }
        if (score < bestScore) {
            bestScore = score;
            candidate = item;
        }
    }
    UIView *iconView = candidate == nil ? nil : YTMGlassIconContainer(candidate, view);
    if (iconView == nil || iconView.superview == nil) return;
    CGPoint target = [view convertPoint:CGPointMake(CGRectGetMidX(view.bounds),
                                                     CGRectGetMidY(view.bounds))
                                toView:iconView.superview];
    iconView.center = target;
}

static UILabel *YTMGlassFindNativeLabel(UIView *view) {
    if ([view isKindOfClass:UILabel.class]) {
        return (view.tag == 0x59414347 || view.tag == YTMGlassExtraLabelTag)
            ? nil : (UILabel *)view;
    }
    for (UIView *subview in view.subviews) {
        UILabel *label = YTMGlassFindNativeLabel(subview);
        if (label != nil) {
            return label;
        }
    }
    return nil;
}

static UIColor *YTMGlassTabForegroundColor(UIView *view) {
    for (UIView *current = view.superview; current != nil; current = current.superview) {
        UIColor *color = [current.backgroundColor
            resolvedColorWithTraitCollection:view.traitCollection];
        CGFloat red = 0.0;
        CGFloat green = 0.0;
        CGFloat blue = 0.0;
        CGFloat alpha = 0.0;
        if ([color getRed:&red green:&green blue:&blue alpha:&alpha] &&
            alpha > 0.2) {
            CGFloat luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722;
            return luminance < 0.5 ? UIColor.whiteColor : UIColor.blackColor;
        }
    }
    return [UIColor.labelColor
        resolvedColorWithTraitCollection:view.traitCollection];
}

static UIImageView *YTMGlassFindImageView(UIView *view) {
    if ([view isKindOfClass:UIImageView.class]) {
        return (view.tag == 0x59414345 || view.tag == YTMGlassExtraIconTag)
            ? nil : (UIImageView *)view;
    }
    for (UIView *subview in view.subviews) {
        UIImageView *imageView = YTMGlassFindImageView(subview);
        if (imageView != nil) {
            return imageView;
        }
    }
    return nil;
}

static BOOL YTMGlassViewIsVisible(UIView *view) {
    if (view.window == nil) {
        return NO;
    }
    for (UIView *current = view; current != nil; current = current.superview) {
        if (current.hidden || current.alpha < 0.01) {
            return NO;
        }
    }
    return YES;
}

static UIView *YTMGlassFindDownloadsRoot(UIView *view) {
    if ([view.accessibilityIdentifier isEqualToString:@"YTMGlassDownloadsRoot"]) {
        return view;
    }
    for (UIView *subview in view.subviews) {
        UIView *result = YTMGlassFindDownloadsRoot(subview);
        if (result != nil) {
            return result;
        }
    }
    return nil;
}

static BOOL YTMGlassDownloadsAreVisible(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) {
            continue;
        }
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            UIView *root = YTMGlassFindDownloadsRoot(window);
            if (root != nil && YTMGlassViewIsVisible(root)) {
                return YES;
            }
        }
    }
    return NO;
}

static BOOL YTMGlassNativeTabRows(UIView *view, CGRect *iconFrame, CGRect *labelFrame) {
    for (UIView *sibling in view.superview.subviews) {
        if (sibling == view || ![NSStringFromClass(sibling.class) containsString:@"PivotBarItemView"]) {
            continue;
        }
        UIButton *button = YTMGlassValue(sibling, @"navigationButton");
        if (![button isKindOfClass:UIButton.class]) continue;
        UILabel *label = button.titleLabel;
        UIImageView *image = button.imageView;
        if (label.hidden || label.alpha < 0.01 || label.text.length == 0 || CGRectIsEmpty(label.frame) ||
            image == nil || image.hidden || CGRectIsEmpty(image.frame)) {
            continue;
        }
        // Measure the rows inside the sibling tab, not relative to this one:
        // tabs share a size, but on a vertical tab bar (iPhone Duo) they are
        // stacked, so converting to this tab would shift by the tab offset.
        *iconFrame = [button convertRect:image.frame toView:sibling];
        *labelFrame = [button convertRect:label.frame toView:sibling];
        return YES;
    }
    return NO;
}

static void YTMGlassLayoutTabIconAndLabel(UIView *view, UIView *icon, UILabel *label, BOOL hideLabel) {
    CGFloat width = CGRectGetWidth(view.bounds);
    CGFloat height = CGRectGetHeight(view.bounds);
    CGFloat size = 24.0;
    CGFloat labelHeight = ceil(label.font.lineHeight);
    CGFloat iconY = hideLabel ? (height - size) * 0.5 : (height - size - 2.0 - labelHeight) * 0.5;
    CGFloat labelY = iconY + size + 2.0;
    CGRect nativeIcon = CGRectZero;
    CGRect nativeLabel = CGRectZero;
    if (!hideLabel && YTMGlassNativeTabRows(view, &nativeIcon, &nativeLabel)) {
        iconY = CGRectGetMidY(nativeIcon) - size * 0.5;
        labelY = CGRectGetMinY(nativeLabel);
        labelHeight = CGRectGetHeight(nativeLabel);
    }
    icon.frame = CGRectMake((width - size) * 0.5, iconY, size, size);
    label.frame = CGRectMake(0.0, labelY, width, labelHeight);
}

static void YTMGlassRestorePivotItem(UIView *view,
                                   UILabel *nativeLabel,
                                   BOOL hideLabel) {
    [[view viewWithTag:0x59414347] removeFromSuperview];
    [[view viewWithTag:0x59414345] removeFromSuperview];
    objc_setAssociatedObject(view,
                             YTMGlassTabAssociation,
                             nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (nativeLabel != nil) {
        nativeLabel.hidden = hideLabel;
        nativeLabel.alpha = 1.0;
    }
    UIImageView *nativeImageView = YTMGlassFindImageView(view);
    if (nativeImageView != nil) {
        nativeImageView.hidden = NO;
    }
}

static void YTMGlassApplyDownloadIcon(UIView *view) {
    UILabel *nativeLabel = YTMGlassFindNativeLabel(view);
    NSString *token = YTMGlassTabToken(view);
    NSString *text = nativeLabel.text ?: @"";
    BOOL exactIdentifier = [token isEqualToString:@"feytmglass"];
    BOOL exactLabel = [text caseInsensitiveCompare:@"YTMGlass"] == NSOrderedSame;
    BOOL associated = [objc_getAssociatedObject(
        view,
        YTMGlassTabAssociation
    ) boolValue];
    BOOL definiteOther = (token.length != 0 && !exactIdentifier) ||
        (text.length != 0 && !exactLabel);
    BOOL hideLabel = YTMGlassTabLabelsHidden(view);
    if (definiteOther) {
        YTMGlassRestorePivotItem(view, nativeLabel, hideLabel);
        return;
    }
    BOOL recognized = exactIdentifier || exactLabel || associated;
    if (!recognized) {
        return;
    }
    objc_setAssociatedObject(view,
                             YTMGlassTabAssociation,
                             @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIImageView *nativeImageView = YTMGlassFindImageView(view);
    UIColor *tabColor = YTMGlassTabForegroundColor(view);
    UILabel *label = (UILabel *)[view viewWithTag:0x59414347];
    if (nativeLabel != nil) {
        nativeLabel.text = @"";
        nativeLabel.hidden = YES;
        nativeLabel.alpha = 0.0;
    }
    if (label == nil) {
        label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.tag = 0x59414347;
        label.text = @"YTMGlass";
        label.font = nativeLabel.font ?: [UIFont systemFontOfSize:10.0];
        label.textAlignment = NSTextAlignmentCenter;
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth |
            UIViewAutoresizingFlexibleTopMargin;
        [view addSubview:label];
    }
    label.textColor = tabColor;
    label.hidden = hideLabel;
    label.alpha = 1.0;
    BOOL selected = [objc_getAssociatedObject(
        view,
        YTMGlassTabSelectedAssociation
    ) boolValue];
    SEL selectedSelector = NSSelectorFromString(@"isSelected");
    if ([view respondsToSelector:selectedSelector]) {
        selected = selected ||
            ((BOOL (*)(id, SEL))objc_msgSend)(view, selectedSelector);
    }
    selected = selected ||
        ((view.accessibilityTraits & UIAccessibilityTraitSelected) != 0) ||
        YTMGlassDownloadsAreVisible();
    if ([objc_getAssociatedObject(view, YTMGlassTabDragOutAssociation) boolValue]) selected = NO;
    UIImage *image = YTMGlassDownloadTabImage(selected);
    UIImageView *imageView = (UIImageView *)[view viewWithTag:0x59414345];
    if (imageView == nil) {
        imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
        imageView.tag = 0x59414345;
        imageView.contentMode = UIViewContentModeScaleAspectFit;
        imageView.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
            UIViewAutoresizingFlexibleRightMargin |
            UIViewAutoresizingFlexibleBottomMargin;
        [view addSubview:imageView];
    }
    if (nativeImageView != nil && nativeImageView != imageView) {
        nativeImageView.hidden = YES;
    }
    imageView.image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    imageView.tintColor = tabColor;
    imageView.hidden = NO;
    YTMGlassLayoutTabIconAndLabel(view, imageView, label, hideLabel);
}

static NSDictionary *YTMGlassExtraTabIcon(NSString *token) {
    static NSDictionary *icons;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        icons = @{
            @"music": @[@"yt_outline_music_24pt_3x_Normal",
                         @"music_24pt_3x_Normal",
                         @"music.note", @"music.note"],
            @"live": @[@"live_24pt_3x_Normal", @"ic_youtube_live_3x_Normal",
                        @"dot.radiowaves.left.and.right",
                        @"dot.radiowaves.left.and.right"],
            @"gaming": @[@"gaming_24pt_3x_Normal",
                          @"gaming_24pt_3x_Normal_fill",
                          @"gamecontroller", @"gamecontroller.fill"],
            @"news": @[@"news_24pt_3x_Normal", @"news_24pt_3x_Normal",
                        @"newspaper", @"newspaper.fill"],
            @"sports": @[@"G_sport", @"G_sport_fill",
                          @"trophy", @"trophy.fill"],
            @"learning": @[@"G_Learning", @"G_Learning_fill",
                            @"graduationcap", @"graduationcap.fill"],
            @"fashion": @[@"fashion_24pt_3x_Normal",
                           @"fashion_24pt_3x_Normal",
                           @"tshirt", @"tshirt.fill"],
            @"playlists": @[@"playlist", @"playlist_fill",
                             @"music.note.list", @"music.note.list"],
            @"history": @[@"history", @"history_fill",
                           @"clock.arrow.circlepath",
                           @"clock.arrow.circlepath"],
            @"notifications": @[@"ic_notifications_none_3x_Normal",
                                 @"ic_notifications_3x_Normal",
                                 @"bell", @"bell.fill"],
            @"explore": @[@"", @"", @"safari", @"safari.fill"],
            @"customplaylist": @[@"playlist", @"playlist_fill",
                                  @"list.bullet.rectangle", @"list.bullet.rectangle.fill"],
            @"watchlater": @[@"clock_24pt_3x_Normal",
                              @"yt_fill_clock_24pt_3x_Normal",
                              @"clock", @"clock.fill"],
            @"posts": @[@"", @"",
                         @"bubble.left.and.bubble.right",
                         @"bubble.left.and.bubble.right.fill"],
            @"subscriptions": @[@"youtube_outline/subscriptions_cairo_24pt", @"youtube_fill/subscriptions_cairo_24pt",
                                 @"rectangle.stack", @"rectangle.stack.fill"]
        };
    });
    NSArray *values = icons[token];
    return values == nil ? nil : @{
        @"normalAsset": values[0],
        @"selectedAsset": values[1],
        @"normalSymbol": values[2],
        @"selectedSymbol": values[3]
    };
}

static BOOL YTMGlassPivotItemSelected(UIView *view) {
    if ([objc_getAssociatedObject(view, YTMGlassTabDragOutAssociation) boolValue]) return NO;
    BOOL selected = [objc_getAssociatedObject(
        view,
        YTMGlassTabSelectedAssociation
    ) boolValue];
    SEL selector = NSSelectorFromString(@"isSelected");
    if ([view respondsToSelector:selector]) {
        selected = selected ||
            ((BOOL (*)(id, SEL))objc_msgSend)(view, selector);
    }
    return selected ||
        ((view.accessibilityTraits & UIAccessibilityTraitSelected) != 0);
}

static id YTMGlassItemRenderer(UIView *view) {
    id renderer = nil;
    @try {
        renderer = [view valueForKey:@"renderer"];
    } @catch (__unused NSException *exception) {
    }
    return renderer;
}

static BOOL YTMGlassIsBuiltTab(id renderer) {
    if (renderer == nil) return NO;
    id nested = YTMGlassValue(renderer, @"pivotBarItemRenderer");
    return objc_getAssociatedObject(renderer, YTMGlassBuiltTabAssociation) != nil ||
        (nested != nil && objc_getAssociatedObject(nested, YTMGlassBuiltTabAssociation) != nil);
}

static void YTMGlassApplyExtraTabIcon(UIView *view) {
    NSString *token = YTMGlassCanonicalTabToken(YTMGlassTabToken(view));
    id renderer = token.length == 0 || [token isEqualToString:@"subscriptions"]
        ? YTMGlassItemRenderer(view) : nil;
    if (token.length == 0) token = YTMGlassCanonicalTabToken(YTMGlassTabToken(renderer));
    NSDictionary *config = YTMGlassExtraTabIcon(token);
    if (config == nil) {
        UILabel *nativeLabel = YTMGlassFindNativeLabel(view);
        NSString *hint = [[NSString stringWithFormat:@"%@ %@ %@ %@",
            nativeLabel.text ?: @"", view.accessibilityLabel ?: @"",
            view.accessibilityIdentifier ?: @"", view.description ?: @""] lowercaseString];
        NSDictionary *aliases = @{
            @"music": @[@"music"],
            @"live": @[@"live"],
            @"gaming": @[@"gaming"],
            @"news": @[@"news"],
            @"sports": @[@"sports"],
            @"learning": @[@"learning"],
            @"fashion": @[@"fashion"],
            @"playlists": @[@"playlists", @"playlist"],
            @"history": @[@"history"],
            @"notifications": @[@"notifs", @"notifications"],
            @"watchlater": @[@"wlater", @"watch later"],
            @"posts": @[@"posts", @"post"]
        };
        for (NSString *candidate in aliases) {
            for (NSString *alias in aliases[candidate]) {
                if ([hint containsString:alias]) {
                    token = candidate;
                    config = YTMGlassExtraTabIcon(token);
                    break;
                }
            }
            if (config != nil) break;
        }
    }
    if ([token isEqualToString:@"subscriptions"] &&
        (!YTMGlassIsBuiltTab(renderer) || YTMGlassSubscriptionsIconType() > 0)) {
        config = nil;
    }
    if (config == nil) {
        [[view viewWithTag:YTMGlassExtraIconTag] removeFromSuperview];
        [[view viewWithTag:YTMGlassExtraLabelTag] removeFromSuperview];
        return;
    }
    UIImageView *nativeImage = YTMGlassFindImageView(view);
    if (nativeImage != nil) {
        nativeImage.hidden = YES;
    }
    UIImageView *icon = (UIImageView *)[view viewWithTag:YTMGlassExtraIconTag];
    if (icon == nil) {
        icon = [[UIImageView alloc] initWithFrame:CGRectZero];
        icon.tag = YTMGlassExtraIconTag;
        icon.contentMode = UIViewContentModeScaleAspectFit;
        icon.userInteractionEnabled = NO;
        [view addSubview:icon];
    }
    BOOL selected = YTMGlassPivotItemSelected(view);
    NSString *asset = config[selected ? @"selectedAsset" : @"normalAsset"];
    NSString *symbol = config[selected ? @"selectedSymbol" : @"normalSymbol"];
    UIImage *image = YTMGlassAssetImage(asset, nil) ?:
        YTMGlassYouTubeImage(asset.length != 0 ? @[asset] : @[], symbol);
    if (image == nil) {
        image = [UIImage systemImageNamed:@"circle"];
    }
    icon.image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    icon.tintColor = YTMGlassTabForegroundColor(view);
    icon.hidden = NO;
    BOOL hideLabel = YTMGlassTabLabelsHidden(view);
    UILabel *nativeLabel = YTMGlassFindNativeLabel(view);
    UILabel *label = (UILabel *)[view viewWithTag:YTMGlassExtraLabelTag];
    NSString *title = nativeLabel.text.length != 0
        ? nativeLabel.text : label.text;
    UIFont *font = nativeLabel.font ?: label.font;
    if (nativeLabel != nil) {
        nativeLabel.text = @"";
        nativeLabel.hidden = YES;
        nativeLabel.alpha = 0.0;
    }
    if (label == nil) {
        label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.tag = YTMGlassExtraLabelTag;
        label.textAlignment = NSTextAlignmentCenter;
        label.userInteractionEnabled = NO;
        [view addSubview:label];
    }
    label.text = title;
    label.font = font ?: [UIFont systemFontOfSize:10.0];
    label.textColor = icon.tintColor;
    label.hidden = hideLabel;
    label.alpha = hideLabel ? 0.0 : 1.0;
    YTMGlassLayoutTabIconAndLabel(view, icon, label, hideLabel);
}

static NSString *const YTMGlassTintModeKey = @"YTMGlass.Preference.Tabs.SelectedTint";
static NSString *const YTMGlassTintColorKey = @"YTMGlass.Preference.Tabs.SelectedTintColor";
static const void *YTMGlassNativeTextColorAssociation = &YTMGlassNativeTextColorAssociation;
static const void *YTMGlassNativeIconAssociation = &YTMGlassNativeIconAssociation;
static IMP OriginalPivotLabelSetTextColor;
static NSInteger YTMGlassTintMode;
static UIColor *YTMGlassTintColor;

static NSString *YTMGlassPivotItemIdentifier(UIView *item);
static UIImageView *YTMGlassFindPhotoView(UIView *view);

static BOOL YTMGlassRefreshTabTint(void) {
    NSInteger mode = [YTMGlassPreferenceObject(YTMGlassTintModeKey) integerValue];
    id stored = YTMGlassPreferenceObject(YTMGlassTintColorKey);
    NSString *value = [[([stored isKindOfClass:NSString.class] ? stored : @"#0A84FF")
        stringByReplacingOccurrencesOfString:@"#" withString:@""] uppercaseString];
    unsigned int rgb = 0x0A84FF;
    if (value.length == 6) [[NSScanner scannerWithString:value] scanHexInt:&rgb];
    UIColor *color = [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                                     green:((rgb >> 8) & 0xFF) / 255.0
                                      blue:(rgb & 0xFF) / 255.0
                                     alpha:1.0];
    BOOL changed = mode != YTMGlassTintMode || ![color isEqual:YTMGlassTintColor];
    YTMGlassTintMode = mode;
    YTMGlassTintColor = color;
    return changed;
}

static void YTMGlassSetLabelColor(UILabel *label, UIColor *color) {
    if (color == nil || [label.textColor isEqual:color]) return;
    if (OriginalPivotLabelSetTextColor != NULL) {
        ((void (*)(id, SEL, id))OriginalPivotLabelSetTextColor)(label, @selector(setTextColor:), color);
    } else {
        label.textColor = color;
    }
}

static void YTMGlassPivotLabelSetTextColor(UILabel *receiver, SEL selector, UIColor *color) {
    // Light Theme turns Music's white text dark (this is the one UILabel hook).
    color = YTMGlassMusicLightText(receiver, color);
    if (YTMGlassTintMode != 0) {
        UIView *item = YTMGlassPivotItemAncestor(receiver);
        if (item != nil) {
            objc_setAssociatedObject(receiver, YTMGlassNativeTextColorAssociation, color,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (YTMGlassPivotItemSelected(item)) color = YTMGlassTintColor;
        }
    }
    if (OriginalPivotLabelSetTextColor != NULL) {
        ((void (*)(id, SEL, id))OriginalPivotLabelSetTextColor)(receiver, selector, color);
    }
}

static void YTMGlassCollectLabels(UIView *view, NSMutableArray<UILabel *> *labels) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:UILabel.class]) [labels addObject:(UILabel *)subview];
        YTMGlassCollectLabels(subview, labels);
    }
}

static void YTMGlassApplyTabTint(UIView *item) {
    BOOL tinted = YTMGlassTintMode != 0 && YTMGlassPivotItemSelected(item);
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    YTMGlassCollectLabels(item, labels);
    for (UILabel *label in labels) {
        UIColor *native = objc_getAssociatedObject(label, YTMGlassNativeTextColorAssociation);
        if (YTMGlassTintMode == 0) {
            if (native == nil) continue;
            objc_setAssociatedObject(label, YTMGlassNativeTextColorAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            YTMGlassSetLabelColor(label, native);
            continue;
        }
        if (native == nil && label.textColor != nil && ![label.textColor isEqual:YTMGlassTintColor]) {
            native = label.textColor;
            objc_setAssociatedObject(label, YTMGlassNativeTextColorAssociation, native,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        YTMGlassSetLabelColor(label, tinted ? YTMGlassTintColor : native);
    }
    BOOL avatar = [YTMGlassPivotItemIdentifier(item) isEqualToString:@"FElibrary"] &&
        YTMGlassFindPhotoView(item) != nil;
    BOOL tintIcon = tinted && YTMGlassTintMode == 2 && !avatar;
    for (NSNumber *tag in @[@0x59414345, @(YTMGlassExtraIconTag)]) {
        UIView *custom = [item viewWithTag:tag.integerValue];
        if (tintIcon && [custom isKindOfClass:UIImageView.class]) custom.tintColor = YTMGlassTintColor;
    }
    UIImageView *icon = YTMGlassFindImageView(item);
    NSArray *native = icon != nil ? objc_getAssociatedObject(icon, YTMGlassNativeIconAssociation) : nil;
    if (native == nil) return;
    objc_setAssociatedObject(icon, YTMGlassNativeIconAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (icon.image == native[1]) icon.image = native[0];
    icon.tintColor = native[2];
}

static IMP OriginalIconTintSelected;

static UIColor *YTMGlassIconTintSelected(UIView *receiver, SEL selector) {
    if (YTMGlassTintMode == 2 && ![YTMGlassPivotItemIdentifier(receiver) isEqualToString:@"FElibrary"]) {
        return YTMGlassTintColor;
    }
    return OriginalIconTintSelected == NULL ? nil
        : ((id (*)(id, SEL))OriginalIconTintSelected)(receiver, selector);
}

static void YTMGlassRestyleSelectedTab(UIView *item) {
    SEL setter = NSSelectorFromString(@"setSelected:");
    if (!YTMGlassPivotItemSelected(item) || ![item respondsToSelector:setter]) return;
    ((void (*)(id, SEL, BOOL))objc_msgSend)(item, setter, YES);
}

static void YTMGlassApplyPivotItemPresentation(UIView *view) {
    BOOL hideLabels = YTMGlassTabLabelsHidden(view);
    YTMGlassSetLabelsHidden(view, hideLabels);
    YTMGlassApplyDownloadIcon(view);
    YTMGlassApplyExtraTabIcon(view);
    YTMGlassCenterPivotIcon(view, hideLabels);
    YTMGlassApplyTabTint(view);
}

static void YTMGlassPivotButtonLayout(UIView *receiver, SEL selector) {
    if (OriginalPivotButtonLayout != NULL) {
        ((void (*)(id, SEL))OriginalPivotButtonLayout)(receiver, selector);
    }
    if (YTMGlassTintMode != 0) {
        UIView *tintItem = YTMGlassPivotItemAncestor(receiver);
        if (tintItem != nil) YTMGlassApplyTabTint(tintItem);
    }
    UIView *item = YTMGlassPivotItemAncestor(receiver);
    if (item == nil || CGRectIsEmpty(item.bounds) || !YTMGlassTabLabelsHidden(item)) return;
    YTMGlassSetLabelsHidden(receiver, YES);
    UIImageView *icon = nil;
    for (UIView *child in receiver.subviews) {
        if (![child isKindOfClass:UIImageView.class] || child.hidden ||
            CGRectGetWidth(child.bounds) < 12.0 ||
            CGRectGetHeight(child.bounds) < 12.0) {
            continue;
        }
        icon = (UIImageView *)child;
        break;
    }
    if (icon == nil) return;
    CGPoint target = [item convertPoint:CGPointMake(CGRectGetMidX(item.bounds),
                                                    CGRectGetMidY(item.bounds))
                                  toView:receiver];
    icon.center = target;
}

static BOOL YTMGlassContainsCreateText(NSString *value) {
    NSString *text = value.lowercaseString;
    return [text containsString:@"create"] ||
        [text containsString:@"upload"] ||
        [text containsString:@"add video"];
}

static void YTMGlassHideCreateViews(UIView *view) {
    BOOL hideCreate = [NSUserDefaults.standardUserDefaults boolForKey:@"YTMGlass.Preference.Tabs.Hidden.Create"];
    for (UIView *subview in view.subviews) {
        NSString *label = subview.accessibilityLabel;
        NSString *identifier = subview.accessibilityIdentifier;
        NSString *className = NSStringFromClass(subview.class);
        if (hideCreate &&
            (YTMGlassContainsCreateText(label) ||
             YTMGlassContainsCreateText(identifier) ||
             YTMGlassContainsCreateText(className))) {
            subview.hidden = YES;
            subview.userInteractionEnabled = NO;
        }
        YTMGlassHideCreateViews(subview);
    }
}

static NSString * const YTMGlassTabBarGlassModeKey = @"YTMGlass.Preference.Tabs.GlassMode";

// 0 Default, 1 YTMGlass, 3 Off, 4 YTMGlass Compact (reported as 1).
NSInteger YTMGlassTabBarGlassMode(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id value = [defaults objectForKey:YTMGlassTabBarGlassModeKey];
    if ([value respondsToSelector:@selector(integerValue)]) {
        NSInteger mode = [value integerValue];
        // 2 was Music's own glass bar, which is broken; it's no longer offered.
        if (mode == 2) return 0;
        return mode == 4 ? 1 : mode;
    }
    return [defaults boolForKey:@"YTMGlass.Preference.Tabs.Glass"] ? 1 : 0;
}

// The YTMGlass bar at about the height of YouTube's own glass bar.
static BOOL YTMGlassTabBarCompact(void) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:YTMGlassTabBarGlassModeKey];
    return [value respondsToSelector:@selector(integerValue)] && [value integerValue] == 4;
}

BOOL YTMGlassTabBarOwnGlass(void) {
    return YTMGlassTabBarGlassMode() == 1;
}

static IMP YTMGlassOrigYouTubeGlass;
static IMP YTMGlassOrigYouTubeGlassImpl;
static IMP YTMGlassOrigGlassAvailable;
static IMP YTMGlassOrigGlassCompute;
static IMP YTMGlassOrigPivotGlassEffect;
static IMP YTMGlassOrigPivotGlassEffectStyle;

static BOOL YTMGlassForcedYouTubeGlass(IMP original, id receiver, SEL selector) {
    NSInteger mode = YTMGlassTabBarGlassMode();
    BOOL value = original != NULL ? ((BOOL (*)(id, SEL))original)(receiver, selector) : NO;
    YTMGlassDebugLog(@"glass", @"%@ %@ original=%d mode=%ld", NSStringFromClass(object_getClass(receiver)),
                   NSStringFromSelector(selector), value, (long)mode);
    if (mode == 2) return YES;
    if (mode == 1 || mode == 3) return NO;
    return value;
}

static BOOL YTMGlassYouTubeGlass(id receiver, SEL selector) {
    return YTMGlassForcedYouTubeGlass(YTMGlassOrigYouTubeGlass, receiver, selector);
}

static BOOL YTMGlassYouTubeGlassImpl(id receiver, SEL selector) {
    return YTMGlassForcedYouTubeGlass(YTMGlassOrigYouTubeGlassImpl, receiver, selector);
}

static BOOL YTMGlassGlassAvailableValue(IMP original, id receiver, SEL selector) {
    BOOL value = original != NULL ? ((BOOL (*)(id, SEL))original)(receiver, selector) : NO;
    YTMGlassDebugLog(@"glass", @"M3CLiquidGlass %@ original=%d", NSStringFromSelector(selector), value);
    if (YTMGlassTabBarGlassMode() == 2 && NSClassFromString(@"UIGlassEffect") != Nil) return YES;
    return value;
}

static BOOL YTMGlassGlassAvailable(id receiver, SEL selector) {
    return YTMGlassGlassAvailableValue(YTMGlassOrigGlassAvailable, receiver, selector);
}

static BOOL YTMGlassGlassCompute(id receiver, SEL selector) {
    return YTMGlassGlassAvailableValue(YTMGlassOrigGlassCompute, receiver, selector);
}

static id YTMGlassPivotGlassValue(id value, SEL selector) {
    NSInteger mode = YTMGlassTabBarGlassMode();
    YTMGlassDebugLog(@"glass", @"YTPivotBarView %@ effect=%@ mode=%ld", NSStringFromSelector(selector),
                   value != nil ? NSStringFromClass([value class]) : @"nil", (long)mode);
    return mode == 1 || mode == 3 ? nil : value;
}

static id YTMGlassPivotGlassEffect(id receiver, SEL selector) {
    id value = ((id (*)(id, SEL))YTMGlassOrigPivotGlassEffect)(receiver, selector);
    return YTMGlassPivotGlassValue(value, selector);
}

static id YTMGlassPivotGlassEffectStyle(id receiver, SEL selector, NSInteger style) {
    id value = ((id (*)(id, SEL, NSInteger))YTMGlassOrigPivotGlassEffectStyle)(receiver, selector, style);
    return YTMGlassPivotGlassValue(value, selector);
}

static IMP YTMGlassOrigFloatyBars;
static IMP YTMGlassOrigFloatyBarsImpl;
static IMP YTMGlassOrigFloatingStyle;
static IMP YTMGlassOrigFloatingStyleImpl;
static IMP YTMGlassOrigPivotSetFloatingStyle;

static BOOL YTMGlassFloatyValue(IMP original, id receiver, SEL selector) {
    BOOL value = original != NULL ? ((BOOL (*)(id, SEL))original)(receiver, selector) : NO;
    NSInteger mode = YTMGlassTabBarGlassMode();
    YTMGlassDebugLog(@"glass", @"%@ %@ original=%d mode=%ld", NSStringFromClass(object_getClass(receiver)),
                   NSStringFromSelector(selector), value, (long)mode);
    if (mode == 2) return YES;
    if (mode == 1 || mode == 3) return NO;
    return value;
}

static BOOL YTMGlassFloatyBars(id receiver, SEL selector) {
    return YTMGlassFloatyValue(YTMGlassOrigFloatyBars, receiver, selector);
}

static BOOL YTMGlassFloatyBarsImpl(id receiver, SEL selector) {
    return YTMGlassFloatyValue(YTMGlassOrigFloatyBarsImpl, receiver, selector);
}

static long long YTMGlassFloatingStyleValue(IMP original, id receiver, SEL selector) {
    long long value = original != NULL ? ((long long (*)(id, SEL))original)(receiver, selector) : 0;
    NSInteger mode = YTMGlassTabBarGlassMode();
    YTMGlassDebugLog(@"glass", @"%@ %@ original=%lld mode=%ld", NSStringFromClass(object_getClass(receiver)),
                   NSStringFromSelector(selector), value, (long)mode);
    if (mode == 2) return 2;
    if (mode == 1 || mode == 3) return 0;
    return value;
}

static long long YTMGlassFloatingStyle(id receiver, SEL selector) {
    return YTMGlassFloatingStyleValue(YTMGlassOrigFloatingStyle, receiver, selector);
}

static long long YTMGlassFloatingStyleImpl(id receiver, SEL selector) {
    return YTMGlassFloatingStyleValue(YTMGlassOrigFloatingStyleImpl, receiver, selector);
}

static void YTMGlassPivotSetFloatingStyle(id receiver, SEL selector, long long style) {
    NSInteger mode = YTMGlassTabBarGlassMode();
    if ((mode == 1 || mode == 3) && style == 2) style = 0;
    ((void (*)(id, SEL, long long))YTMGlassOrigPivotSetFloatingStyle)(receiver, selector, style);
}

static BOOL YTMGlassMethodTypesMatch(Class cls, NSString *selector, BOOL meta, const char *prefix) {
    Method method = meta ? class_getClassMethod(cls, NSSelectorFromString(selector))
                         : class_getInstanceMethod(cls, NSSelectorFromString(selector));
    const char *types = method != NULL ? method_getTypeEncoding(method) : NULL;
    return types != NULL && strncmp(types, prefix, strlen(prefix)) == 0;
}

static IMP YTMGlassOrigInfoDictionary;
static IMP YTMGlassOrigInfoObject;
static NSString * const YTMGlassDesignCompatibilityKey = @"UIDesignRequiresCompatibility";

// Lets YouTube run above 60 Hz on ProMotion screens (iOS caps iPhone apps without this key).
static NSString * const YTMGlassFrameRateKey = @"CADisableMinimumFrameDurationOnPhone";
static BOOL YTMGlassStripDesignCompatibility;
static BOOL YTMGlassUnlockFrameRate;

static NSDictionary *YTMGlassInfoDictionary(NSBundle *self, SEL _cmd) {
    NSDictionary *info = ((id (*)(id, SEL))YTMGlassOrigInfoDictionary)(self, _cmd);
    if (self != NSBundle.mainBundle) return info;
    BOOL design = YTMGlassStripDesignCompatibility && info[YTMGlassDesignCompatibilityKey] != nil;
    BOOL frames = YTMGlassUnlockFrameRate && ![info[YTMGlassFrameRateKey] boolValue];
    if (!design && !frames) return info;
    NSMutableDictionary *copy = [info mutableCopy];
    if (design) [copy removeObjectForKey:YTMGlassDesignCompatibilityKey];
    if (frames) copy[YTMGlassFrameRateKey] = @YES;
    return copy;
}

static id YTMGlassInfoObject(NSBundle *self, SEL _cmd, NSString *key) {
    if (self == NSBundle.mainBundle) {
        if (YTMGlassStripDesignCompatibility && [key isEqualToString:YTMGlassDesignCompatibilityKey]) return nil;
        if (YTMGlassUnlockFrameRate && [key isEqualToString:YTMGlassFrameRateKey]) return @YES;
    }
    return ((id (*)(id, SEL, id))YTMGlassOrigInfoObject)(self, _cmd, key);
}

static void YTMGlassInstallInfoHooks(void) {
    static BOOL installed;
    if (installed) return;
    installed = YES;
    YTMGlassInstallInstanceHook(@"NSBundle", @"infoDictionary",
        (IMP)YTMGlassInfoDictionary, &YTMGlassOrigInfoDictionary);
    YTMGlassInstallInstanceHook(@"NSBundle", @"objectForInfoDictionaryKey:",
        (IMP)YTMGlassInfoObject, &YTMGlassOrigInfoObject);
}

// Before Core Animation first reads the key.
__attribute__((constructor)) static void YTMGlassInstallProMotion(void) {
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"YTMGlass.Preference.App.ProMotion"]) return;
    YTMGlassUnlockFrameRate = YES;
    id info = (__bridge id)CFBundleGetInfoDictionary(CFBundleGetMainBundle());
    BOOL set = NO;
    if ([info respondsToSelector:@selector(setObject:forKey:)]) {
        @try {
            [info setObject:@YES forKey:YTMGlassFrameRateKey];
            set = YES;
        } @catch (__unused NSException *exception) {
        }
    }
    YTMGlassInstallInfoHooks();
    YTMGlassDownloadLog(@"promotion", @"frame rate key set=%d", set);
}

__attribute__((constructor)) static void YTMGlassInstallLiquidGlassDesign(void) {
    BOOL config = YTMGlassMethodTypesMatch(NSClassFromString(@"YTColdConfig"),
        @"mainAppCoreClientIos27EnableLiquidGlass", NO, "B16") &&
        YTMGlassInstallInstanceHook(@"YTColdConfig", @"mainAppCoreClientIos27EnableLiquidGlass",
            (IMP)YTMGlassYouTubeGlass, &YTMGlassOrigYouTubeGlass);
    BOOL impl = YTMGlassMethodTypesMatch(NSClassFromString(@"YTColdConfigMainAppCoreClientImpl"),
        @"ios27EnableLiquidGlass", NO, "B16") &&
        YTMGlassInstallInstanceHook(@"YTColdConfigMainAppCoreClientImpl", @"ios27EnableLiquidGlass",
            (IMP)YTMGlassYouTubeGlassImpl, &YTMGlassOrigYouTubeGlassImpl);
    BOOL available = YTMGlassMethodTypesMatch(NSClassFromString(@"M3CLiquidGlass"),
        @"isLiquidGlassAvailable", YES, "B16") &&
        YTMGlassInstallClassHook(@"M3CLiquidGlass", @"isLiquidGlassAvailable",
            (IMP)YTMGlassGlassAvailable, &YTMGlassOrigGlassAvailable);
    BOOL compute = YTMGlassMethodTypesMatch(NSClassFromString(@"M3CLiquidGlass"),
        @"computeIsLiquidGlassAvailable", YES, "B16") &&
        YTMGlassInstallClassHook(@"M3CLiquidGlass", @"computeIsLiquidGlassAvailable",
            (IMP)YTMGlassGlassCompute, &YTMGlassOrigGlassCompute);
    BOOL effect = YTMGlassMethodTypesMatch(NSClassFromString(@"YTPivotBarView"), @"liquidGlassEffect", NO, "@16") &&
        YTMGlassInstallInstanceHook(@"YTPivotBarView", @"liquidGlassEffect",
            (IMP)YTMGlassPivotGlassEffect, &YTMGlassOrigPivotGlassEffect);
    BOOL effectStyle = YTMGlassMethodTypesMatch(NSClassFromString(@"YTPivotBarView"),
        @"liquidGlassEffectForPageStyle:", NO, "@24") &&
        YTMGlassInstallInstanceHook(@"YTPivotBarView", @"liquidGlassEffectForPageStyle:",
            (IMP)YTMGlassPivotGlassEffectStyle, &YTMGlassOrigPivotGlassEffectStyle);
    BOOL floaty = YTMGlassMethodTypesMatch(NSClassFromString(@"YTColdConfig"),
        @"mainAppCoreClientIosEnablePositionedFloatyBars", NO, "B16") &&
        YTMGlassInstallInstanceHook(@"YTColdConfig", @"mainAppCoreClientIosEnablePositionedFloatyBars",
            (IMP)YTMGlassFloatyBars, &YTMGlassOrigFloatyBars);
    BOOL floatyImpl = YTMGlassMethodTypesMatch(NSClassFromString(@"YTColdConfigMainAppCoreClientImpl"),
        @"iosEnablePositionedFloatyBars", NO, "B16") &&
        YTMGlassInstallInstanceHook(@"YTColdConfigMainAppCoreClientImpl", @"iosEnablePositionedFloatyBars",
            (IMP)YTMGlassFloatyBarsImpl, &YTMGlassOrigFloatyBarsImpl);
    BOOL floatStyle = YTMGlassMethodTypesMatch(NSClassFromString(@"YTColdConfig"),
        @"mainAppCoreClientIosFloatingBarStyle", NO, "q16") &&
        YTMGlassInstallInstanceHook(@"YTColdConfig", @"mainAppCoreClientIosFloatingBarStyle",
            (IMP)YTMGlassFloatingStyle, &YTMGlassOrigFloatingStyle);
    BOOL floatStyleImpl = YTMGlassMethodTypesMatch(NSClassFromString(@"YTColdConfigMainAppCoreClientImpl"),
        @"iosFloatingBarStyle", NO, "q16") &&
        YTMGlassInstallInstanceHook(@"YTColdConfigMainAppCoreClientImpl", @"iosFloatingBarStyle",
            (IMP)YTMGlassFloatingStyleImpl, &YTMGlassOrigFloatingStyleImpl);
    BOOL pivotStyle = YTMGlassMethodTypesMatch(NSClassFromString(@"YTPivotBarView"), @"setFloatingBarStyle:", NO, "v24") &&
        YTMGlassInstallInstanceHook(@"YTPivotBarView", @"setFloatingBarStyle:",
            (IMP)YTMGlassPivotSetFloatingStyle, &YTMGlassOrigPivotSetFloatingStyle);
    YTMGlassDownloadLog(@"glass", @"youtube glass hooks config=%d impl=%d available=%d compute=%d effect=%d style=%d "
                      "floaty=%d/%d floatStyle=%d/%d pivotStyle=%d mode=%ld",
                      config, impl, available, compute, effect, effectStyle, floaty, floatyImpl, floatStyle,
                      floatStyleImpl, pivotStyle, (long)YTMGlassTabBarGlassMode());
    if (NSClassFromString(@"UIGlassEffect") == Nil) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    BOOL any = YTMGlassTabBarGlassMode() == 1 || YTMGlassTabBarGlassMode() == 2;
    for (NSString *key in @[@"YTMGlass.Preference.Glass.TopBar",
                            @"YTMGlass.Preference.Glass.Menus", @"YTMGlass.Preference.Glass.Notices",
                            @"YTMGlass.Preference.Glass.Player"]) {
        if ([defaults boolForKey:key]) any = YES;
    }
    if (!any) return;
    id info = (__bridge id)CFBundleGetInfoDictionary(CFBundleGetMainBundle());
    if ([info respondsToSelector:@selector(removeObjectForKey:)]) {
        @try {
            [info removeObjectForKey:YTMGlassDesignCompatibilityKey];
        } @catch (__unused NSException *exception) {
        }
    }
    YTMGlassStripDesignCompatibility = YES;
    YTMGlassInstallInfoHooks();
}

static const void *YTMGlassPivotBarSolidAssociation = &YTMGlassPivotBarSolidAssociation;
static const void *YTMGlassPivotBarGlassAssociation = &YTMGlassPivotBarGlassAssociation;
static const void *YTMGlassPivotBarPillAssociation = &YTMGlassPivotBarPillAssociation;
static const void *YTMGlassPivotBarLensAssociation = &YTMGlassPivotBarLensAssociation;
static const void *YTMGlassPivotBarMagnifyAssociation = &YTMGlassPivotBarMagnifyAssociation;
static const void *YTMGlassPivotBarHoleAssociation = &YTMGlassPivotBarHoleAssociation;
static const void *YTMGlassPivotBarPressTimeAssociation = &YTMGlassPivotBarPressTimeAssociation;
static const void *YTMGlassPivotBarFadedAssociation = &YTMGlassPivotBarFadedAssociation;

// The stretch's touch glow takes the shape of the view it's on. On the bar (a plain rectangle,
// wider than the pill on iPad) that showed as a square slab around the pill, so skip it there.
static void (*OriginalFlexShowGlow)(id, SEL, CGPoint);
static void YTMGlassFlexShowGlow(id self, SEL _cmd, CGPoint point) {
    UIView *view = [(id<UIInteraction>)self view];
    if ([NSStringFromClass(view.class) isEqualToString:@"YTPivotBarView"]) return;
    OriginalFlexShowGlow(self, _cmd, point);
}
static void YTMGlassSkipBarFlexGlow(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class flex = NSClassFromString(@"_UIFlexInteraction");
        Method method = flex ? class_getInstanceMethod(flex, NSSelectorFromString(@"showGlowAt:")) : NULL;
        if (method == NULL) return;
        OriginalFlexShowGlow = (void (*)(id, SEL, CGPoint))method_getImplementation(method);
        method_setImplementation(method, (IMP)YTMGlassFlexShowGlow);
    });
}

static BOOL YTMGlassViewContainsPivotItem(UIView *view) {
    static Class itemClass;
    if (itemClass == Nil) itemClass = NSClassFromString(@"YTPivotBarItemView");
    if (itemClass != Nil && [view isKindOfClass:itemClass]) return YES;
    for (UIView *subview in view.subviews) {
        if (YTMGlassViewContainsPivotItem(subview)) return YES;
    }
    return NO;
}

static void YTMGlassCollectPivotItems(UIView *view, NSMutableArray<UIView *> *items) {
    static Class itemClass;
    if (itemClass == Nil) itemClass = NSClassFromString(@"YTPivotBarItemView");
    if (itemClass != Nil && [view isKindOfClass:itemClass]) {
        [items addObject:view];
        return;
    }
    for (UIView *subview in view.subviews) YTMGlassCollectPivotItems(subview, items);
}

static NSHashTable<UIView *> *YTMGlassPivotFadedViews(UIView *bar) {
    NSHashTable *faded = objc_getAssociatedObject(bar, YTMGlassPivotBarFadedAssociation);
    if (faded == nil) {
        faded = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(bar, YTMGlassPivotBarFadedAssociation, faded,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return faded;
}

static UIVisualEffect *YTMGlassMakeGlassEffect(BOOL interactive) {
    Class effectClass = NSClassFromString(@"UIGlassEffect");
    SEL styleSelector = NSSelectorFromString(@"effectWithStyle:");
    UIVisualEffect *effect = [effectClass respondsToSelector:styleSelector]
        ? ((id (*)(id, SEL, NSInteger))objc_msgSend)(effectClass, styleSelector, interactive ? 1 : 0)
        : [effectClass new];
    SEL interactiveSelector = NSSelectorFromString(@"setInteractive:");
    if (interactive && [effect respondsToSelector:interactiveSelector]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, interactiveSelector, YES);
    }
    return effect;
}


// The bar's own glass: the regular style, so it follows the user's Liquid Glass tint setting, made
// interactive for the squash-and-stretch (YTMGlassMakeGlassEffect(YES) would make it clear glass).
static UIVisualEffect *YTMGlassMakeBarGlassEffect(void) {
    UIVisualEffect *effect = YTMGlassMakeGlassEffect(NO);
    SEL interactiveSelector = NSSelectorFromString(@"setInteractive:");
    if ([effect respondsToSelector:interactiveSelector]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, interactiveSelector, YES);
    }
    return effect;
}

static UIView *YTMGlassSelectedPivotItem(UIView *bar) {
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    YTMGlassCollectPivotItems(bar, items);
    for (UIView *item in items) {
        if ([objc_getAssociatedObject(item, YTMGlassTabSelectedAssociation) boolValue]) return item;
    }
    return nil;
}

static id YTMGlassPivotControllerForView(UIView *view);

// The highlighted item, but only if it is the tab YouTube is really showing.
// With a tab hidden (like Shorts opened from a shelf), YouTube can be on that
// tab while the bar still highlights Home. A tap on Home must then switch
// tabs instead of being treated as a tap on the current tab (#231).
static UIView *YTMGlassCurrentPivotItem(UIView *bar) {
    UIView *selected = YTMGlassSelectedPivotItem(bar);
    if (selected == nil) return nil;
    id controller = YTMGlassPivotControllerForView(bar);
    SEL current = NSSelectorFromString(@"selectedPivotIdentifier");
    if (![controller respondsToSelector:current]) return selected;
    id identifier = ((id (*)(id, SEL))objc_msgSend)(controller, current);
    NSString *itemIdentifier = YTMGlassPivotItemIdentifier(selected);
    if (![identifier isKindOfClass:NSString.class] || [identifier length] == 0 || itemIdentifier == nil) return selected;
    if ([identifier caseInsensitiveCompare:itemIdentifier] == NSOrderedSame) return selected;
    YTMGlassDebugLog(@"tabbar", @"showing %@ but bar highlights %@", identifier, itemIdentifier);
    return nil;
}

static NSArray<UIView *> *YTMGlassSortedPivotItems(UIView *bar) {
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    YTMGlassCollectPivotItems(bar, items);
    NSMutableArray<UIView *> *visible = [NSMutableArray array];
    for (UIView *item in items) {
        if (!item.hidden && CGRectGetWidth(item.bounds) > 0.0) [visible addObject:item];
    }
    [visible sortUsingComparator:^NSComparisonResult(UIView *left, UIView *right) {
        CGFloat a = CGRectGetMinX([left convertRect:left.bounds toView:bar]);
        CGFloat b = CGRectGetMinX([right convertRect:right.bounds toView:bar]);
        return a < b ? NSOrderedAscending : (a > b ? NSOrderedDescending : NSOrderedSame);
    }];
    return visible;
}

// Matches UIKit's own Liquid Glass tab bar (measured on iOS 27): buttons are 94pt wide, one every
// 86pt (so neighbours overlap by 8pt), 4pt in from the pill's ends; the selection lens is exactly one
// button. When that doesn't fit the pill (5 tabs on a phone), the step shrinks and the button stays
// 1.12 steps wide, e.g. 77pt buttons every 68.75pt in a 360pt pill.
static void YTMGlassTabGeometry(CGRect glass, NSUInteger count, CGFloat *start, CGFloat *step, CGFloat *overlap) {
    const CGFloat room = CGRectGetWidth(glass) - 8.0;
    CGFloat pitch = 86.0, spill = 8.0;
    if (count > 1 && 86.0 * (CGFloat)(count - 1) + 94.0 > room + 0.5) {
        pitch = room / ((CGFloat)count - 1.0 + 1.12);
        spill = pitch * 0.12;
    } else if (count > 0 && 86.0 * (CGFloat)(count - 1) + 94.0 < room - 0.5) {
        // The pill is wider than the tabs need (e.g. iPad): spread them like before.
        pitch = (room - 8.0) / (CGFloat)count;
    }
    if (start) *start = CGRectGetMinX(glass) + 4.0;
    if (step) *step = pitch;
    if (overlap) *overlap = spill;
}

static CGRect YTMGlassPillFrameForItem(UIView *bar, UIVisualEffectView *glass, UIView *item) {
    NSArray<UIView *> *sorted = YTMGlassSortedPivotItems(bar);
    NSUInteger index = [sorted indexOfObject:item];
    CGRect itemFrame = [item convertRect:item.bounds toView:bar];
    CGFloat inset = 4.0;
    CGFloat left = CGRectGetMinX(itemFrame) + 2.0;
    CGFloat right = CGRectGetMaxX(itemFrame) - 2.0;
    if (index != NSNotFound) {
        CGFloat start = 0.0, step = 0.0, overlap = 0.0;
        YTMGlassTabGeometry(glass.frame, sorted.count, &start, &step, &overlap);
        left = start + step * (CGFloat)index;
        right = left + step + overlap;
    }
    left = MAX(left, CGRectGetMinX(glass.frame) + inset);
    right = MIN(right, CGRectGetMaxX(glass.frame) - inset);
    return CGRectMake(left, CGRectGetMinY(glass.frame) + inset,
                      MAX(right - left, 20.0), CGRectGetHeight(glass.frame) - inset * 2.0);
}

static void YTMGlassLayoutItemsInGlass(UIView *bar, CGRect glassFrame) {
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    YTMGlassCollectPivotItems(bar, items);
    NSMutableArray<UIView *> *visible = [NSMutableArray array];
    for (UIView *item in items) {
        if (!item.hidden && CGRectGetWidth(item.bounds) > 0.0) [visible addObject:item];
    }
    if (visible.count == 0) return;
    [visible sortUsingComparator:^NSComparisonResult(UIView *left, UIView *right) {
        CGFloat a = CGRectGetMinX([left convertRect:left.bounds toView:bar]);
        CGFloat b = CGRectGetMinX([right convertRect:right.bounds toView:bar]);
        return a < b ? NSOrderedAscending : (a > b ? NSOrderedDescending : NSOrderedSame);
    }];
    CGFloat start = 0.0, slot = 0.0, overlap = 0.0;
    YTMGlassTabGeometry(glassFrame, visible.count, &start, &slot, &overlap);
    for (NSUInteger index = 0; index < visible.count; index++) {
        UIView *item = visible[index];
        if (item.superview == nil) continue;
        CGRect current = [item convertRect:item.bounds toView:bar];
        CGRect target = CGRectMake(start + overlap * 0.5 + slot * index,
                                   CGRectGetMidY(glassFrame) - CGRectGetHeight(current) * 0.5,
                                   slot, CGRectGetHeight(current));
        CGRect local = [bar convertRect:target toView:item.superview];
        if (!CGRectEqualToRect(CGRectIntegral(item.frame), CGRectIntegral(local))) {
            item.frame = local;
        }
    }
}

// Icon-only tabs keep their renderer under iconOnlyItemRenderer.
static id YTMGlassPivotItemAnyRenderer(UIView *item) {
    id renderer = nil;
    @try {
        renderer = [item valueForKey:@"renderer"];
    } @catch (__unused NSException *exception) {
    }
    if (renderer != nil) return renderer;
    @try {
        renderer = [item valueForKey:@"iconOnlyItemRenderer"];
    } @catch (__unused NSException *exception) {
    }
    return renderer;
}

void YTMGlassSelectPivotItem(UIView *item) {
    id controller = nil;
    id renderer = nil;
    @try {
        controller = [item valueForKey:@"delegate"];
        renderer = [item valueForKey:@"renderer"];
    } @catch (__unused NSException *exception) {
    }
    NSString *identifier = nil;
    @try {
        identifier = [YTMGlassPivotItemAnyRenderer(item) valueForKey:@"pivotIdentifier"];
    } @catch (__unused NSException *exception) {
    }
    SEL tap = NSSelectorFromString(@"didTapItemWithRenderer:");
    if (renderer != nil && [controller respondsToSelector:tap]) {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, tap, renderer);
        return;
    }
    SEL select = NSSelectorFromString(@"selectItemWithPivotIdentifier:");
    if ([identifier isKindOfClass:NSString.class] && identifier.length != 0 &&
        [controller respondsToSelector:select]) {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, select, identifier);
        return;
    }
    SEL buttonSelector = NSSelectorFromString(@"navigationButton");
    UIControl *button = [item respondsToSelector:buttonSelector]
        ? ((id (*)(id, SEL))objc_msgSend)(item, buttonSelector) : nil;
    if ([button isKindOfClass:UIControl.class]) {
        [button sendActionsForControlEvents:UIControlEventTouchUpInside];
    }
}

static UIColor *YTMGlassPillColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:0.0 alpha:0.4]
            : [UIColor colorWithWhite:0.0 alpha:0.08];
    }];
}

static UIView *YTMGlassPivotItemsContainer(UIView *bar) {
    for (UIView *subview in bar.subviews) {
        if (YTMGlassViewContainsPivotItem(subview)) return subview;
    }
    return nil;
}

static void YTMGlassLensSetObject(id lens, NSString *name, id value) {
    SEL selector = NSSelectorFromString(name);
    if ([lens respondsToSelector:selector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(lens, selector, value);
    }
}

static void YTMGlassLensSetInteger(id lens, NSString *name, NSInteger value) {
    SEL selector = NSSelectorFromString(name);
    if ([lens respondsToSelector:selector]) {
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(lens, selector, value);
    }
}

static void YTMGlassLensSetBool(id lens, NSString *name, BOOL value) {
    SEL selector = NSSelectorFromString(name);
    if ([lens respondsToSelector:selector]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(lens, selector, value);
    }
}

static UIView *YTMGlassMakeSystemLens(UIView *bar) {
    Class lensClass = NSClassFromString(@"_UILiquidLensView");
    SEL initSelector = NSSelectorFromString(@"initWithRestingBackground:");
    if (lensClass == Nil || ![lensClass instancesRespondToSelector:initSelector]) return nil;
    Class selectionClass = NSClassFromString(@"_UITabSelectionView");
    BOOL native = selectionClass != Nil && [selectionClass isSubclassOfClass:UIView.class];
    UIView *resting = native ? [selectionClass new] : [UIView new];
    if (!native) resting.backgroundColor = YTMGlassPillColor();
    UIView *lens = ((id (*)(id, SEL, id))objc_msgSend)([lensClass alloc], initSelector, resting);
    if (![lens isKindOfClass:UIView.class]) return nil;
    YTMGlassLensSetObject(lens, @"setLiftedContainerView:", bar);
    YTMGlassLensSetInteger(lens, @"setLiftedContentMode:", 1);
    YTMGlassLensSetInteger(lens, @"setStyle:", 1);
    YTMGlassLensSetBool(lens, @"setWarpsContentBelow:", YES);
    if (!native) {
        @try {
            [lens setValue:YTMGlassPillColor() forKey:@"restingBackgroundColor"];
        } @catch (__unused NSException *exception) {
        }
    }
    lens.userInteractionEnabled = YES;
    return lens;
}

static BOOL YTMGlassIsSystemLens(UIView *view) {
    Class lensClass = NSClassFromString(@"_UILiquidLensView");
    return lensClass != Nil && [view isKindOfClass:lensClass];
}

static void YTMGlassTrackLens(UIView *lens, CFTimeInterval seconds);
static void YTMGlassLowerWhenArrived(UIView *lens, CGPoint target, id token, dispatch_block_t lower);

static void YTMGlassLensSpring(NSTimeInterval response, CGFloat bounce, CGFloat velocity, dispatch_block_t animations) {
    UIViewAnimationOptions options = UIViewAnimationOptionBeginFromCurrentState |
        UIViewAnimationOptionAllowUserInteraction;
    SEL spring = NSSelectorFromString(@"animateWithSpringDuration:bounce:initialSpringVelocity:delay:options:animations:completion:");
    if ([UIView respondsToSelector:spring]) {
        ((void (*)(id, SEL, NSTimeInterval, CGFloat, CGFloat, NSTimeInterval, UIViewAnimationOptions, id, id))objc_msgSend)(
            UIView.class, spring, response, bounce, velocity, 0.0, options, animations, nil);
    } else {
        [UIView animateWithDuration:response delay:0.0 usingSpringWithDamping:1.0 - bounce
              initialSpringVelocity:velocity options:options animations:animations completion:nil];
    }
}

static const void *YTMGlassPivotBarExpandedAssociation = &YTMGlassPivotBarExpandedAssociation;

static const void *YTMGlassPivotBarMinimizedAssociation = &YTMGlassPivotBarMinimizedAssociation;
static const void *YTMGlassPivotBarMiniAppliedAssociation = &YTMGlassPivotBarMiniAppliedAssociation;
static const void *YTMGlassPivotBarMiniMaskAssociation = &YTMGlassPivotBarMiniMaskAssociation;
static NSString *const YTMGlassMinimizeKey = @"YTMGlass.Preference.Tabs.GlassMinimize";
static __weak UIView *YTMGlassMinimizeBar;

BOOL YTMGlassHomeTabSelected(UIWindow *window) {
    UIView *bar = YTMGlassMinimizeBar;
    if (!window || bar.window != window) return NO;
    UIView *item = YTMGlassCurrentPivotItem(bar);
    NSString *token = item ? YTMGlassPivotItemIdentifier(item).lowercaseString : nil;
    return [YTMGlassMusicTabCanonical(token) isEqualToString:@"home"];
}
static __weak UIView *YTMGlassWatch;
static CGFloat YTMGlassRestWidth;

// Keep a resting target in watch coordinates. During expansion the pivot
// bar moves offscreen and can become hidden before Music requests its return frame.
static CGRect YTMGlassDock = CGRectZero;
static CGRect YTMGlassRestDock = CGRectZero;
static CGSize YTMGlassRestSize;
static __weak UIView *YTMGlassRestWatch;
CGRect YTMGlassPlayerDock(UIView *watch) {
    UIView *bar = YTMGlassMinimizeBar;
    if (!watch.window || watch.window != bar.window || CGRectIsEmpty(YTMGlassDock)) return CGRectZero;
    if (YTMGlassRestWatch != watch || !CGSizeEqualToSize(YTMGlassRestSize, watch.window.bounds.size)) {
        YTMGlassRestDock = CGRectZero;
        YTMGlassRestWatch = watch;
        YTMGlassRestSize = watch.window.bounds.size;
    }
    if (CGRectIsEmpty(YTMGlassRestDock)) {
        CGRect target = [bar convertRect:YTMGlassDock toView:watch.window];
        CGFloat bottom = CGRectGetMaxY(watch.window.bounds);
        if (bar.hidden || CGRectGetMaxY(target) > bottom || CGRectGetMinY(target) < bottom * 0.5)
            return CGRectZero;
        YTMGlassRestDock = [watch.window convertRect:target toView:watch];
    }
    return YTMGlassRestDock;
}

void YTMGlassRestoreBarAfterPan(UIView *mini) {
    UIView *bar = YTMGlassMinimizeBar;
    if (!bar.window || bar.window != mini.window || !YTMGlassTabBarOwnGlass()) return;
    [bar setNeedsLayout];
    [bar layoutIfNeeded];
    UIVisualEffectView *glass = objc_getAssociatedObject(bar, YTMGlassPivotBarGlassAssociation);
    if (glass.superview != bar) return;
    glass.hidden = NO;
    glass.alpha = 1.0;
    glass.effect = nil;
    glass.effect = YTMGlassMakeBarGlassEffect();
}

static void YTMGlassRelayoutMini(UIView *bar) {
    UIView *watch = YTMGlassWatch;
    if (!watch.window || watch.window != bar.window) return;
    SEL update = NSSelectorFromString(@"layoutMiniPlayerFramesForLayout:");
    if (![watch respondsToSelector:update] || ![watch respondsToSelector:@selector(currentLayout)]) {
        [watch setNeedsLayout];
        [watch layoutIfNeeded];
        return;
    }
    NSNumber *layout = [watch valueForKey:@"currentLayout"];
    if (layout.longLongValue != 1) return;
    ((void (*)(id, SEL, long long))objc_msgSend)(watch, update, 1);
    [watch layoutIfNeeded];
}

CGFloat YTMGlassBarWidth(UIView *watch) {
    YTMGlassWatch = watch;
    UIView *bar = YTMGlassMinimizeBar;
    if (!watch.window || watch.window != bar.window ||
        !YTMGlassTabBarOwnGlass() || !YTMGlassLiquidGlassAvailable() ||
        !YTMGlassFeatureEnabled(@"YTMGlass.Preference.Glass.MiniPlayer")) return 0;
    CGRect dock = YTMGlassPlayerDock(watch);
    return CGRectIsEmpty(dock) ? YTMGlassRestWidth : CGRectGetWidth(dock);
}
static BOOL YTMGlassMinimizeEnabled;
static CGFloat YTMGlassMinimizeProgress;

static BOOL YTMGlassBarMinimized(UIView *bar) {
    return bar != nil && [objc_getAssociatedObject(bar, YTMGlassPivotBarMinimizedAssociation) boolValue];
}


static NSString *YTMGlassPivotItemIdentifier(UIView *item);

// A Short opened from Home or a channel plays without the Shorts tab being
// selected; the bar should still look and behave as it does on that tab.
static __weak UIViewController *YTMGlassVisibleReelRoot;

static BOOL YTMGlassShortsOnScreen(UIView *bar) {
    UIViewController *reel = YTMGlassVisibleReelRoot;
    if (reel.isViewLoaded && reel.view.window != nil && reel.view.window == bar.window) return YES;
    UIView *selected = YTMGlassSelectedPivotItem(bar);
    return selected != nil && [YTMGlassPivotItemIdentifier(selected) isEqualToString:@"FEshorts"];
}

static void YTMGlassRefreshBarForShorts(void) {
    UIView *bar = YTMGlassMinimizeBar;
    [bar setNeedsLayout];
    [bar layoutIfNeeded];
}

static IMP OriginalReelRootWillAppear;
static void YTMGlassReelRootWillAppear(UIViewController *receiver, SEL selector, BOOL animated) {
    ((void (*)(id, SEL, BOOL))OriginalReelRootWillAppear)(receiver, selector, animated);
    YTMGlassVisibleReelRoot = receiver;
    YTMGlassRefreshBarForShorts();
}

static NSString *YTMGlassClearStuckBarAnimations(UIView *bar);

static UIView *YTMGlassFindPivotBar(UIView *root) {
    Class barClass = NSClassFromString(@"YTPivotBarView");
    if (barClass == Nil || root == nil) return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root];
    for (NSUInteger visited = 0; queue.count != 0 && visited < 4000; visited++) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([view isKindOfClass:barClass]) return view;
        [queue addObjectsFromArray:view.subviews];
    }
    return nil;
}

static IMP OriginalReelRootDidDisappear;
static void YTMGlassReelRootDidDisappear(UIViewController *receiver, SEL selector, BOOL animated) {
    ((void (*)(id, SEL, BOOL))OriginalReelRootDidDisappear)(receiver, selector, animated);
    if (YTMGlassVisibleReelRoot == receiver) YTMGlassVisibleReelRoot = nil;
    YTMGlassRefreshBarForShorts();
    // Swiping straight back out of a Short can leave the bar's switch to the
    // Shorts look running forever: it stays black, or its icons stay white in
    // Light Mode. Once the Short is gone, end whatever is still running.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *bar = YTMGlassMinimizeBar;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (bar != nil) break;
            if ([scene isKindOfClass:UIWindowScene.class]) bar = YTMGlassFindPivotBar(((UIWindowScene *)scene).keyWindow);
        }
        if (bar == nil || YTMGlassShortsOnScreen(bar)) return;
        NSString *cleared = YTMGlassClearStuckBarAnimations(bar);
        if (cleared == nil) return;
        [bar setNeedsLayout];
        YTMGlassDebugLog(@"tabbar", @"cleared bar animations after leaving a Short (%@)", cleared);
    });
}

static void YTMGlassBarSpring(NSTimeInterval response, CGFloat damping, NSTimeInterval delay,
                            dispatch_block_t animations, void (^completion)(BOOL)) {
    UIViewAnimationOptions options = UIViewAnimationOptionBeginFromCurrentState |
        UIViewAnimationOptionAllowUserInteraction;
    SEL spring = NSSelectorFromString(@"animateWithSpringDuration:bounce:initialSpringVelocity:delay:options:animations:completion:");
    if ([UIView respondsToSelector:spring]) {
        ((void (*)(id, SEL, NSTimeInterval, CGFloat, CGFloat, NSTimeInterval, UIViewAnimationOptions, id, id))objc_msgSend)(
            UIView.class, spring, response, 1.0 - damping, 0.0, delay, options, animations, completion);
    } else {
        [UIView animateWithDuration:response * 1.5 delay:delay usingSpringWithDamping:damping
              initialSpringVelocity:0.0 options:options animations:animations completion:completion];
    }
}

static void YTMGlassSetBarScale(UIView *bar, CGFloat scale, NSTimeInterval response, CGFloat damping) {
    UIView *glass = objc_getAssociatedObject(bar, YTMGlassPivotBarGlassAssociation);
    CATransform3D transform = CATransform3DIdentity;
    if (glass != nil && fabs(scale - 1.0) > 0.0001) {
        CGFloat dx = CGRectGetMidX(glass.frame) - CGRectGetMidX(bar.bounds);
        CGFloat dy = CGRectGetMidY(glass.frame) - CGRectGetMidY(bar.bounds);
        transform = CATransform3DTranslate(transform, dx, dy, 0.0);
        transform = CATransform3DScale(transform, scale, scale, 1.0);
        transform = CATransform3DTranslate(transform, -dx, -dy, 0.0);
    }
    CALayer *layer = bar.layer;
    if (CATransform3DEqualToTransform(layer.sublayerTransform, transform)) return;
    CALayer *shown = layer.presentationLayer ?: layer;
    CATransform3D from = shown.sublayerTransform;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.sublayerTransform = transform;
    [CATransaction commit];
    if (response <= 0.0) {
        [layer removeAnimationForKey:@"ytmglass.scale"];
        return;
    }
    CASpringAnimation *animation = [CASpringAnimation animationWithKeyPath:@"sublayerTransform"];
    animation.mass = 1.0;
    animation.stiffness = pow(2.0 * M_PI / response, 2.0);
    animation.damping = 4.0 * M_PI * damping / response;
    animation.fromValue = [NSValue valueWithCATransform3D:from];
    animation.toValue = [NSValue valueWithCATransform3D:transform];
    animation.duration = animation.settlingDuration;
    [layer addAnimation:animation forKey:@"ytmglass.scale"];
}

static const void *YTMGlassPivotBarMiniIconAssociation = &YTMGlassPivotBarMiniIconAssociation;
static const void *YTMGlassPivotBarMiniIconRectAssociation = &YTMGlassPivotBarMiniIconRectAssociation;
static NSTimeInterval YTMGlassMiniMaskResponse;
static CGFloat YTMGlassMiniMaskDamping;

static void YTMGlassSpringLayer(CALayer *layer, NSString *key, id from, id to, NSTimeInterval response, CGFloat damping) {
    CASpringAnimation *animation = [CASpringAnimation animationWithKeyPath:key];
    animation.mass = 1.0;
    animation.stiffness = pow(2.0 * M_PI / response, 2.0);
    animation.damping = 4.0 * M_PI * damping / response;
    animation.fromValue = from;
    animation.toValue = to;
    animation.duration = animation.settlingDuration;
    [layer addAnimation:animation forKey:[@"ytmglass." stringByAppendingString:key]];
}

static void YTMGlassInstallMiniMask(UIView *bar) {
    UIView *container = YTMGlassPivotItemsContainer(bar);
    UIView *glass = objc_getAssociatedObject(bar, YTMGlassPivotBarGlassAssociation);
    if (container == nil || glass == nil) return;
    CALayer *mask = objc_getAssociatedObject(bar, YTMGlassPivotBarMiniMaskAssociation);
    if (mask == nil) {
        mask = [CALayer layer];
        mask.backgroundColor = UIColor.blackColor.CGColor;
        mask.cornerCurve = kCACornerCurveContinuous;
        objc_setAssociatedObject(bar, YTMGlassPivotBarMiniMaskAssociation, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (container.layer.mask == mask) return;
    CGRect frame = [bar convertRect:glass.frame toView:container];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [mask removeAllAnimations];
    mask.bounds = CGRectMake(0, 0, CGRectGetWidth(frame), CGRectGetHeight(frame));
    mask.position = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    mask.cornerRadius = CGRectGetHeight(frame) * 0.5;
    container.layer.mask = mask;
    [CATransaction commit];
}

static void YTMGlassUpdateMiniMask(UIView *bar, CGRect glassFrame) {
    CALayer *mask = objc_getAssociatedObject(bar, YTMGlassPivotBarMiniMaskAssociation);
    UIView *container = YTMGlassPivotItemsContainer(bar);
    if (mask == nil || container == nil || container.layer.mask != mask) return;
    CGRect frame = [bar convertRect:glassFrame toView:container];
    CGRect bounds = CGRectMake(0, 0, CGRectGetWidth(frame), CGRectGetHeight(frame));
    CGPoint position = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    CGFloat radius = CGRectGetHeight(frame) * 0.5;
    if (CGRectEqualToRect(mask.bounds, bounds) && CGPointEqualToPoint(mask.position, position)) return;
    CALayer *shown = mask.presentationLayer ?: mask;
    CGRect fromBounds = shown.bounds;
    CGPoint fromPosition = shown.position;
    CGFloat fromRadius = shown.cornerRadius;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    mask.bounds = bounds;
    mask.position = position;
    mask.cornerRadius = radius;
    [CATransaction commit];
    if (YTMGlassMiniMaskResponse <= 0.0) return;
    YTMGlassSpringLayer(mask, @"bounds", [NSValue valueWithCGRect:fromBounds], [NSValue valueWithCGRect:bounds],
                      YTMGlassMiniMaskResponse, YTMGlassMiniMaskDamping);
    YTMGlassSpringLayer(mask, @"position", [NSValue valueWithCGPoint:fromPosition], [NSValue valueWithCGPoint:position],
                      YTMGlassMiniMaskResponse, YTMGlassMiniMaskDamping);
    YTMGlassSpringLayer(mask, @"cornerRadius", @(fromRadius), @(radius), YTMGlassMiniMaskResponse, YTMGlassMiniMaskDamping);
}

static void YTMGlassRemoveMiniMask(UIView *bar) {
    CALayer *mask = objc_getAssociatedObject(bar, YTMGlassPivotBarMiniMaskAssociation);
    UIView *container = YTMGlassPivotItemsContainer(bar);
    if (mask != nil && container.layer.mask == mask) container.layer.mask = nil;
}

static UIImage *YTMGlassRenderItemIcon(UIView *item, CGRect *iconRect) {
    CGSize size = item.bounds.size;
    CGFloat scale = item.window.screen.scale ?: 3.0;
    size_t width = (size_t)ceil(size.width * scale);
    size_t height = (size_t)ceil(size.height * scale);
    if (width == 0 || height == 0) return nil;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (context == NULL) return nil;
    CGContextTranslateCTM(context, 0.0, (CGFloat)height);
    CGContextScaleCTM(context, scale, -scale);
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    YTMGlassCollectLabels(item, labels);
    NSMutableArray<NSNumber *> *opacity = [NSMutableArray array];
    for (UILabel *label in labels) {
        [opacity addObject:@(label.layer.opacity)];
        label.layer.opacity = 0.0;
    }
    CGFloat alpha = item.alpha;
    item.layer.opacity = 1.0;
    [item.layer renderInContext:context];
    item.layer.opacity = (float)alpha;
    for (NSUInteger index = 0; index < labels.count; index++) {
        labels[index].layer.opacity = opacity[index].floatValue;
    }
    uint8_t *pixels = (uint8_t *)CGBitmapContextGetData(context);
    size_t minX = width, minY = height, maxX = 0, maxY = 0;
    for (size_t y = 0; y < height; y++) {
        for (size_t x = 0; x < width; x++) {
            if (pixels[(y * width + x) * 4 + 3] < 24) continue;
            minX = MIN(minX, x); maxX = MAX(maxX, x);
            minY = MIN(minY, y); maxY = MAX(maxY, y);
        }
    }
    CGImageRef full = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (full == NULL || maxX < minX || maxY < minY) {
        if (full != NULL) CGImageRelease(full);
        return nil;
    }
    CGRect pixelsRect = CGRectMake(minX, minY, maxX - minX + 1, maxY - minY + 1);
    CGImageRef cropped = CGImageCreateWithImageInRect(full, pixelsRect);
    CGImageRelease(full);
    if (cropped == NULL) return nil;
    UIImage *image = [UIImage imageWithCGImage:cropped scale:scale orientation:UIImageOrientationUp];
    CGImageRelease(cropped);
    if (iconRect != NULL) {
        *iconRect = CGRectMake(pixelsRect.origin.x / scale, pixelsRect.origin.y / scale,
                               pixelsRect.size.width / scale, pixelsRect.size.height / scale);
    }
    return image;
}

static UIImageView *YTMGlassMiniIcon(UIView *bar) {
    UIImageView *icon = objc_getAssociatedObject(bar, YTMGlassPivotBarMiniIconAssociation);
    if (icon == nil) {
        icon = [UIImageView new];
        icon.userInteractionEnabled = NO;
        icon.hidden = YES;
        objc_setAssociatedObject(bar, YTMGlassPivotBarMiniIconAssociation, icon, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return icon;
}

static CGPoint YTMGlassMiniIconHome(UIView *bar, UIView *glass, UIView *selected) {
    NSValue *stored = objc_getAssociatedObject(bar, YTMGlassPivotBarMiniIconRectAssociation);
    CGRect rect = stored != nil ? stored.CGRectValue : selected.bounds;
    CGRect inBar = [selected convertRect:rect toView:bar];
    return CGPointMake(CGRectGetMidX(inBar) - CGRectGetMinX(glass.frame),
                       CGRectGetMidY(inBar) - CGRectGetMinY(glass.frame));
}

static void YTMGlassApplyMiniAlpha(UIView *bar, BOOL minimized) {
    BOOL applied = [objc_getAssociatedObject(bar, YTMGlassPivotBarMiniAppliedAssociation) boolValue];
    if (applied == minimized) return;
    objc_setAssociatedObject(bar, YTMGlassPivotBarMiniAppliedAssociation, minimized ? @YES : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *selected = YTMGlassSelectedPivotItem(bar);
    UIView *pill = objc_getAssociatedObject(bar, YTMGlassPivotBarPillAssociation);
    pill.alpha = minimized ? 0.0 : 1.0;
    for (UIView *item in YTMGlassSortedPivotItems(bar)) {
        if (item != selected) item.alpha = minimized ? 0.0 : 1.0;
    }
}

static void YTMGlassRestoreMiniIcon(UIView *bar) {
    UIImageView *icon = objc_getAssociatedObject(bar, YTMGlassPivotBarMiniIconAssociation);
    if (icon != nil) icon.hidden = YES;
    for (UIView *item in YTMGlassSortedPivotItems(bar)) item.alpha = 1.0;
}

static void YTMGlassSetBarMinimized(UIView *bar, BOOL minimized) {
    if (bar == nil || YTMGlassBarMinimized(bar) == minimized) return;
    UIView *selected = YTMGlassSelectedPivotItem(bar);
    UIView *glass = objc_getAssociatedObject(bar, YTMGlassPivotBarGlassAssociation);
    if (minimized && (selected == nil || glass == nil || YTMGlassShortsOnScreen(bar))) return;
    if (minimized) {
        CGRect rect = CGRectZero;
        UIImage *image = YTMGlassRenderItemIcon(selected, &rect);
        if (image == nil) return;
        objc_setAssociatedObject(bar, YTMGlassPivotBarMiniIconRectAssociation, [NSValue valueWithCGRect:rect],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIImageView *icon = YTMGlassMiniIcon(bar);
        UIView *host = ((UIVisualEffectView *)glass).contentView;
        if (icon.superview != host) [host addSubview:icon];
        [host bringSubviewToFront:icon];
        [UIView performWithoutAnimation:^{
            icon.image = image;
            icon.bounds = CGRectMake(0, 0, CGRectGetWidth(rect), CGRectGetHeight(rect));
            icon.center = YTMGlassMiniIconHome(bar, glass, selected);
            icon.alpha = 1.0;
            icon.hidden = NO;
            selected.alpha = 0.0;
        }];
    }
    objc_setAssociatedObject(bar, YTMGlassPivotBarMinimizedAssociation, minimized ? @YES : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassMinimizeProgress = minimized ? 1.0 : 0.0;
    YTMGlassSetBarScale(bar, 1.0, 0.3, 0.8);
    YTMGlassInstallMiniMask(bar);
    __weak UIView *weakBar = bar;
    NSTimeInterval response = minimized ? 0.36 : 0.3;
    YTMGlassMiniMaskResponse = response;
    YTMGlassMiniMaskDamping = 0.72;
    YTMGlassBarSpring(response, 0.72, 0.0, ^{
        [bar setNeedsLayout];
        [bar layoutIfNeeded];
        // Both frames change inside the same interruptible UIKit spring.
        YTMGlassRelayoutMini(bar);
    }, ^(__unused BOOL finished) {
        UIView *strongBar = weakBar;
        if (strongBar != nil && !YTMGlassBarMinimized(strongBar)) YTMGlassRestoreMiniIcon(strongBar);
    });
    YTMGlassMiniMaskResponse = 0.0;
    UIImageView *miniIcon = objc_getAssociatedObject(bar, YTMGlassPivotBarMiniIconAssociation);
    YTMGlassBarSpring(minimized ? 0.42 : 0.36, minimized ? 0.76 : 0.72, 0.05, ^{
        YTMGlassApplyMiniAlpha(bar, minimized);
        if (!minimized) {
            selected.alpha = 1.0;
            miniIcon.alpha = 0.0;
        }
    }, ^(__unused BOOL finished) {
        UIView *strongBar = weakBar;
        if (strongBar != nil && !YTMGlassBarMinimized(strongBar)) YTMGlassRemoveMiniMask(strongBar);
    });
}

static void YTMGlassSetBarExpanded(UIView *bar, BOOL expanded) {
    if (bar == nil || [objc_getAssociatedObject(bar, YTMGlassPivotBarExpandedAssociation) boolValue] == expanded) return;
    objc_setAssociatedObject(bar, YTMGlassPivotBarExpandedAssociation, expanded ? @YES : nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *lens = objc_getAssociatedObject(bar, YTMGlassPivotBarPillAssociation);
    if (lens != nil) YTMGlassTrackLens(lens, 0.7);
    YTMGlassLensSpring(0.4, expanded ? 0.5 : 0.25, 0.0, ^{
        [bar setNeedsLayout];
        [bar layoutIfNeeded];
    });
}

static void YTMGlassSetSystemLensLifted(UIView *lens, BOOL lifted, BOOL animated,
                                      dispatch_block_t animations, dispatch_block_t done) {
    YTMGlassTrackLens(lens, 0.8);
    SEL selector = NSSelectorFromString(@"setLifted:animated:alongsideAnimations:completion:");
    if (![lens respondsToSelector:selector]) {
        [UIView animateWithDuration:0.3 animations:animations completion:^(__unused BOOL finished) {
            if (done != nil) done();
        }];
        return;
    }
    void (^completion)(BOOL) = ^(__unused BOOL finished) {
        if (done != nil) done();
    };
    ((void (*)(id, SEL, BOOL, BOOL, id, id))objc_msgSend)(lens, selector, lifted, animated,
        animations, completion);
}

static NSArray<UIView *> *YTMGlassSortedPivotItems(UIView *bar);

// The tab under a lens frame given in the lens's superview (the one it's leaving on a switch).
static UIView *YTMGlassPivotItemNearPillFrame(UIView *bar, UIView *pill, CGRect frame) {
    UIView *host = pill.superview ?: bar;
    CGFloat x = CGRectGetMidX([host convertRect:frame toView:bar]);
    UIView *best = nil;
    CGFloat bestDistance = CGFLOAT_MAX;
    for (UIView *item in YTMGlassSortedPivotItems(bar)) {
        CGFloat distance = fabs(CGRectGetMidX([item.superview convertRect:item.frame toView:bar]) - x);
        if (distance < bestDistance) {
            bestDistance = distance;
            best = item;
        }
    }
    return best;
}

// Lowers the lens to size and center, then runs done. animated: UIKit's own lowering (the lens
// melting back into the resting pill). Otherwise a quick shrink, then lowered without animation.
static void YTMGlassLowerLens(UIView *lens, CGSize size, CGPoint center, id token, BOOL animated,
                            dispatch_block_t extra, dispatch_block_t done) {
    dispatch_block_t place = ^{
        lens.bounds = CGRectMake(0, 0, size.width, size.height);
        lens.center = center;
        if (extra != nil) extra();
    };
    if (animated) {
        YTMGlassSetSystemLensLifted(lens, NO, YES, place, done);
        return;
    }
    YTMGlassLensSpring(0.25, 0.0, 0.0, place);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (objc_getAssociatedObject(lens, YTMGlassPivotBarFadedAssociation) != token) return;
        YTMGlassSetSystemLensLifted(lens, NO, NO, place, done);
    });
}

static void YTMGlassUpdateGlassPill(UIView *bar, UIVisualEffectView *glass) {
    UIView *pill = objc_getAssociatedObject(bar, YTMGlassPivotBarPillAssociation);
    if (pill == nil) {
        pill = YTMGlassMakeSystemLens(bar);
        if (pill == nil) {
            pill = [UIView new];
            pill.userInteractionEnabled = NO;
            pill.layer.cornerCurve = kCACornerCurveContinuous;
            pill.backgroundColor = YTMGlassPillColor();
        }
        objc_setAssociatedObject(bar, YTMGlassPivotBarPillAssociation, pill,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL dragging = objc_getAssociatedObject(pill, YTMGlassPivotBarFadedAssociation) != nil;
    if (dragging) return;
    if (YTMGlassIsSystemLens(pill)) {
        UIView *host = glass.contentView;
        if (pill.superview != host) {
            [pill removeFromSuperview];
            host.clipsToBounds = NO;
            [host addSubview:pill];
            YTMGlassLensSetObject(pill, @"setLiftedContainerView:", host);
            for (UIView *subview in bar.subviews.copy) {
                if ([NSStringFromClass(subview.class) containsString:@"DestOutView"]) [subview removeFromSuperview];
            }
        }
    } else if (pill.superview != bar) {
        [pill removeFromSuperview];
        [bar insertSubview:pill aboveSubview:glass];
    } else {
        [bar insertSubview:pill aboveSubview:glass];
    }
    UIView *selected = YTMGlassSelectedPivotItem(bar);
    if (selected == nil) {
        pill.hidden = YES;
        return;
    }
    CGRect target = YTMGlassPillFrameForItem(bar, glass, selected);
    BOOL systemLens = YTMGlassIsSystemLens(pill);
    if (systemLens) target = [bar convertRect:target toView:pill.superview];
    CGRect current = pill.frame;
    if (systemLens) {
        current = CGRectMake(pill.center.x - CGRectGetWidth(pill.bounds) * 0.5,
                             pill.center.y - CGRectGetHeight(pill.bounds) * 0.5,
                             CGRectGetWidth(pill.bounds), CGRectGetHeight(pill.bounds));
    }
    BOOL moved = fabs(CGRectGetMidX(current) - CGRectGetMidX(target)) > 1.0 ||
        fabs(CGRectGetMidY(current) - CGRectGetMidY(target)) > 1.0 ||
        fabs(CGRectGetWidth(current) - CGRectGetWidth(target)) > 1.0 ||
        fabs(CGRectGetHeight(current) - CGRectGetHeight(target)) > 1.0;
    BOOL animate = !pill.hidden && !CGRectIsEmpty(current) && moved;
    pill.hidden = NO;
    if (!systemLens) pill.layer.cornerRadius = CGRectGetHeight(target) * 0.5;
    if (systemLens && !moved) return;
    if (systemLens && (!animate || fabs(CGRectGetMidX(current) - CGRectGetMidX(target)) < 12.0)) {
        [UIView performWithoutAnimation:^{
            pill.bounds = CGRectMake(0, 0, CGRectGetWidth(target), CGRectGetHeight(target));
            pill.center = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
        }];
    } else if (animate && systemLens) {
        id token = [NSObject new];
        objc_setAssociatedObject(pill, YTMGlassPivotBarFadedAssociation, token,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGPoint center = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
        CGRect lifted = CGRectMake(0, 0, CGRectGetWidth(target) + 16.0, CGRectGetHeight(target) + 16.0);
        __weak UIView *weakPill = pill;
        __weak UIView *weakBar = bar;
        __weak UIVisualEffectView *weakGlass = glass;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *settled = weakPill;
            if (settled != nil && objc_getAssociatedObject(settled, YTMGlassPivotBarFadedAssociation) == token) {
                objc_setAssociatedObject(settled, YTMGlassPivotBarFadedAssociation, nil,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                UIView *strongBar = weakBar;
                UIVisualEffectView *strongGlass = weakGlass;
                if (strongBar != nil && strongGlass != nil) YTMGlassUpdateGlassPill(strongBar, strongGlass);
            }
        });
        CGPoint start = pill.center;
        UIView *previousItem = YTMGlassPivotItemNearPillFrame(bar, pill, current);
        BOOL shortsSwitch = [YTMGlassPivotItemIdentifier(selected) isEqualToString:@"FEshorts"] ||
            [YTMGlassPivotItemIdentifier(previousItem) isEqualToString:@"FEshorts"];
        YTMGlassSetSystemLensLifted(pill, YES, YES, ^{
            pill.bounds = lifted;
            pill.center = start;
        }, nil);
        YTMGlassLensSpring(0.4, 0.15, 0.0, ^{ pill.center = center; });
        YTMGlassLowerWhenArrived(pill, center, token, ^{
            UIView *strongPill = weakPill;
            if (strongPill == nil ||
                objc_getAssociatedObject(strongPill, YTMGlassPivotBarFadedAssociation) != token) return;
            // Switching into or out of Shorts turns the bar dark or light and recolors the tabs;
            // the raised lens shows its own image of them until it lowers, so lower quickly there.
            UIView *strongBar0 = weakBar;
            BOOL themeFlip = shortsSwitch || (strongBar0 != nil && YTMGlassShortsOnScreen(strongBar0));
            YTMGlassLowerLens(strongPill, target.size, center, token, !themeFlip, nil, ^{
                UIView *lens = weakPill;
                if (lens != nil && objc_getAssociatedObject(lens, YTMGlassPivotBarFadedAssociation) == token) {
                    objc_setAssociatedObject(lens, YTMGlassPivotBarFadedAssociation, nil,
                                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    UIView *strongBar = weakBar;
                    UIVisualEffectView *strongGlass = weakGlass;
                    if (strongBar != nil && strongGlass != nil) YTMGlassUpdateGlassPill(strongBar, strongGlass);
                }
            });
        });
    } else if (animate) {
        [UIView animateWithDuration:0.35 delay:0.0 usingSpringWithDamping:0.8
              initialSpringVelocity:0.3 options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{ pill.frame = target; } completion:nil];
    } else {
        pill.frame = target;
    }
}

@interface YTMGlassGlassSlideHandler : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, assign) BOOL dragging;
@property (nonatomic, assign) BOOL lifted;
@property (nonatomic, assign) CGPoint startPoint;
@property (nonatomic, assign) CGFloat restingWidth;
@property (nonatomic, assign) CFTimeInterval pressStart;
@property (nonatomic, assign) CFTimeInterval lastMove;
@property (nonatomic, assign) CGFloat lastX;
@property (nonatomic, assign) CGFloat velocityX;
@property (nonatomic, assign) CGFloat anchorX;
@property (nonatomic, weak) UIView *touchedItem;
@property (nonatomic, weak) UIControl *heldButton;
// While dragging: the tab that was selected when the drag began, and the one drawn selected now.
@property (nonatomic, weak) UIView *dragHomeItem;
@property (nonatomic, weak) UIView *dragShownItem;
@property (nonatomic, assign) NSUInteger pressID;
+ (instancetype)sharedHandler;
- (void)handlePress:(UILongPressGestureRecognizer *)gesture;
- (void)attachMagnifierToLens:(UIView *)lens bar:(UIView *)bar;
@end

static NSString *YTMGlassPivotItemIdentifier(UIView *item) {
    id renderer = YTMGlassPivotItemAnyRenderer(item);
    id identifier = nil;
    @try {
        identifier = [renderer valueForKey:@"pivotIdentifier"];
    } @catch (__unused NSException *exception) {
    }
    return [identifier isKindOfClass:NSString.class] && [identifier length] != 0 ? identifier : nil;
}

static UIImageView *YTMGlassFindPhotoView(UIView *view) {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:UIImageView.class] && !subview.hidden) {
            UIImage *image = ((UIImageView *)subview).image;
            if (image != nil && image.renderingMode != UIImageRenderingModeAlwaysTemplate &&
                CGRectGetWidth(subview.bounds) >= 12.0) {
                return (UIImageView *)subview;
            }
        }
        UIImageView *found = YTMGlassFindPhotoView(subview);
        if (found != nil) return found;
    }
    return nil;
}

static UIImageView *YTMGlassAvatarView(UIView *bar) {
    for (UIView *item in YTMGlassSortedPivotItems(bar)) {
        id renderer = nil;
        @try {
            renderer = [item valueForKey:@"renderer"];
        } @catch (__unused NSException *exception) {
        }
        id identifier = nil;
        @try {
            identifier = [renderer valueForKey:@"pivotIdentifier"];
        } @catch (__unused NSException *exception) {
        }
        if ([identifier isEqual:@"FElibrary"]) return YTMGlassFindPhotoView(item);
    }
    return nil;
}

static const void *YTMGlassStencilSlicesAssociation = &YTMGlassStencilSlicesAssociation;

static UIView *YTMGlassItemContaining(UIView *view, UIView *bar) {
    for (UIView *item in YTMGlassSortedPivotItems(bar)) {
        if ([view isDescendantOfView:item]) return item;
    }
    return nil;
}

static void YTMGlassSyncStencilSlices(UIView *copy) {
    NSMapTable<UIView *, UIView *> *slices = objc_getAssociatedObject(copy, YTMGlassStencilSlicesAssociation);
    if (slices.count == 0) return;
    [UIView performWithoutAnimation:^{
        for (UIView *item in slices) {
            UIView *slice = [slices objectForKey:item];
            if (item.superview == nil) continue;
            CALayer *shown = item.layer.presentationLayer ?: item.layer;
            CGRect frame = [item.superview convertRect:shown.frame toView:copy];
            slice.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
        }
    }];
}

static void YTMGlassSyncLensMask(UIView *lens) {
    UIView *copy = objc_getAssociatedObject(lens, YTMGlassPivotBarMagnifyAssociation);
    if (copy == nil || lens.superview == nil) return;
    YTMGlassSyncStencilSlices(copy);
    UIView *mask = copy.maskView;
    if (mask == nil) {
        mask = [UIView new];
        mask.backgroundColor = UIColor.blackColor;
        mask.layer.cornerCurve = kCACornerCurveContinuous;
        copy.maskView = mask;
    }
    CALayer *shown = lens.layer.presentationLayer ?: lens.layer;
    CGRect lensFrame = shown.frame;
    CGRect frame = [lens.superview convertRect:lensFrame toView:copy];
    mask.frame = frame;
    mask.layer.cornerRadius = CGRectGetHeight(frame) * 0.5;
    UIView *items = objc_getAssociatedObject(lens, YTMGlassPivotBarHoleAssociation);
    if (items == nil) return;
    CAShapeLayer *hole = [items.layer.mask isKindOfClass:CAShapeLayer.class] ? (CAShapeLayer *)items.layer.mask : nil;
    if (hole == nil) {
        hole = [CAShapeLayer layer];
        hole.fillRule = kCAFillRuleEvenOdd;
        items.layer.mask = hole;
    }
    CGRect lensRect = CGRectInset([lens.superview convertRect:lensFrame toView:items], 4.0, 4.0);
    UIBezierPath *path = [UIBezierPath bezierPathWithRect:CGRectInset(items.bounds, -200.0, -200.0)];
    [path appendPath:[UIBezierPath bezierPathWithRoundedRect:lensRect cornerRadius:CGRectGetHeight(lensRect) * 0.5]];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    hole.frame = items.bounds;
    hole.path = path.CGPath;
    [CATransaction commit];
}

@interface YTMGlassLensTracker : NSObject
@property(nonatomic, weak) UIView *lens;
@property(nonatomic, strong) CADisplayLink *link;
@property(nonatomic, assign) CFTimeInterval until;
@property(nonatomic, copy) dispatch_block_t pendingLower;
@property(nonatomic, assign) CGPoint lowerTarget;
@property(nonatomic, weak) id lowerToken;
@end

@implementation YTMGlassLensTracker

- (void)tick {
    UIView *lens = self.lens;
    if (lens == nil || CACurrentMediaTime() > self.until) {
        [self.link invalidate];
        self.link = nil;
        if (lens != nil) YTMGlassSyncLensMask(lens);
        return;
    }
    YTMGlassSyncLensMask(lens);
    [self checkArrival];
}

- (void)checkArrival {
    UIView *lens = self.lens;
    if (lens == nil || self.pendingLower == nil) return;
    CGPoint shown = (lens.layer.presentationLayer ?: lens.layer).position;
    if (fabs(shown.x - self.lowerTarget.x) >= 8.0) return;
    dispatch_block_t lower = self.pendingLower;
    self.pendingLower = nil;
    if (objc_getAssociatedObject(lens, YTMGlassPivotBarFadedAssociation) == self.lowerToken) lower();
}

@end

static const void *YTMGlassLensTrackerAssociation = &YTMGlassLensTrackerAssociation;

static void YTMGlassTrackLens(UIView *lens, CFTimeInterval seconds) {
    if (lens == nil) return;
    YTMGlassLensTracker *tracker = objc_getAssociatedObject(lens, YTMGlassLensTrackerAssociation);
    if (tracker == nil) {
        tracker = [YTMGlassLensTracker new];
        tracker.lens = lens;
        objc_setAssociatedObject(lens, YTMGlassLensTrackerAssociation, tracker, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    tracker.until = MAX(tracker.until, CACurrentMediaTime() + seconds);
    if (tracker.link == nil) {
        tracker.link = [CADisplayLink displayLinkWithTarget:tracker selector:@selector(tick)];
        [tracker.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
}

static void YTMGlassLowerWhenArrived(UIView *lens, CGPoint target, id token, dispatch_block_t lower) {
    if (lens == nil) return;
    YTMGlassTrackLens(lens, 1.0);
    YTMGlassLensTracker *tracker = objc_getAssociatedObject(lens, YTMGlassLensTrackerAssociation);
    tracker.pendingLower = lower;
    tracker.lowerTarget = target;
    tracker.lowerToken = token;
    __weak YTMGlassLensTracker *weakTracker = tracker;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        YTMGlassLensTracker *strongTracker = weakTracker;
        if (strongTracker.pendingLower == nil || strongTracker.pendingLower != lower) return;
        strongTracker.pendingLower = nil;
        UIView *strongLens = strongTracker.lens;
        if (strongLens != nil && objc_getAssociatedObject(strongLens, YTMGlassPivotBarFadedAssociation) == token) lower();
    });
}

static void YTMGlassClearLensHole(UIView *lens) {
    UIView *items = objc_getAssociatedObject(lens, YTMGlassPivotBarHoleAssociation);
    items.layer.mask = nil;
    objc_setAssociatedObject(lens, YTMGlassPivotBarHoleAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static UIView *YTMGlassScrubTarget(UIView *bar, CGPoint point, UIEvent *event);
static UIView *YTMGlassInlinePlayerBar(UIView *bar);

// Draws a tab as selected or not without selecting it: YouTube's own setter only, so our
// selection tracking, Duo and layout hooks don't see it. Like UIKit's bar, a drag shows the tab
// under the lens as selected (filled icon, avatar ring) and every other tab, the real one included,
// as not selected.
static void YTMGlassShowPivotItemSelected(UIView *item, BOOL selected) {
    if (item == nil || OriginalPivotItemSetSelected == NULL) return;
    ((void (*)(id, SEL, BOOL))OriginalPivotItemSetSelected)(item, NSSelectorFromString(@"setSelected:"), selected);
    objc_setAssociatedObject(item, YTMGlassTabDragOutAssociation, selected ? nil : @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassApplyPivotItemPresentation(item);
}

@implementation YTMGlassGlassSlideHandler

+ (instancetype)sharedHandler {
    static YTMGlassGlassSlideHandler *handler;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ handler = [YTMGlassGlassSlideHandler new]; });
    return handler;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    UIView *bar = gesture.view;
    UIView *glass = objc_getAssociatedObject(bar, YTMGlassPivotBarGlassAssociation);
    if (glass == nil) return NO;
    if (YTMGlassBarMinimized(bar)) {
        YTMGlassSetBarMinimized(bar, NO);
        return NO;
    }
    CGPoint point = [gesture locationInView:bar];
    if (!CGRectContainsPoint(glass.frame, point)) return NO;
    UIView *scrub = YTMGlassScrubTarget(bar, point, nil);
    if (scrub != nil && scrub != YTMGlassInlinePlayerBar(bar)) return NO;
    UIView *touched = [self pivotItemNearX:point.x inView:bar bar:bar];
    if (touched != nil && YTMGlassPivotItemIdentifier(touched) == nil) return NO;
    gesture.cancelsTouchesInView = touched == nil || touched != YTMGlassCurrentPivotItem(bar);
    return YES;
}



- (UIVisualEffectView *)lensForBar:(UIView *)bar {
    UIVisualEffectView *lens = objc_getAssociatedObject(bar, YTMGlassPivotBarLensAssociation);
    if (lens == nil) {
        lens = [[UIVisualEffectView alloc] initWithEffect:YTMGlassMakeGlassEffect(YES)];
        lens.userInteractionEnabled = NO;
        lens.layer.cornerCurve = kCACornerCurveContinuous;
        lens.clipsToBounds = YES;
        objc_setAssociatedObject(bar, YTMGlassPivotBarLensAssociation, lens,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (lens.superview != bar) [bar addSubview:lens];
    [bar bringSubviewToFront:lens];
    return lens;
}

- (UIView *)pivotItemNearX:(CGFloat)x inView:(UIView *)view bar:(UIView *)bar {
    NSArray<UIView *> *sorted = YTMGlassSortedPivotItems(bar);
    UIView *glass = objc_getAssociatedObject(bar, YTMGlassPivotBarGlassAssociation);
    if (sorted.count == 0 || glass == nil) return nil;
    CGFloat barX = [view convertPoint:CGPointMake(x, 0.0) toView:bar].x;
    CGFloat start = 0.0, slot = 0.0, overlap = 0.0;
    YTMGlassTabGeometry(glass.frame, sorted.count, &start, &slot, &overlap);
    NSInteger index = slot > 0.0 ? (NSInteger)floor((barX - start - overlap * 0.5) / slot) : 0;
    index = MAX(0, MIN((NSInteger)sorted.count - 1, index));
    return sorted[(NSUInteger)index];
}

- (UIControl *)buttonForItem:(UIView *)item {
    SEL buttonSelector = NSSelectorFromString(@"navigationButton");
    if (![item respondsToSelector:buttonSelector]) return nil;
    UIControl *button = ((id (*)(id, SEL))objc_msgSend)(item, buttonSelector);
    return [button isKindOfClass:UIControl.class] ? button : nil;
}

- (UIView *)stencilForItems:(UIView *)items {
    CGSize size = items.bounds.size;
    CGFloat scale = items.window.screen.scale ?: 3.0;
    size_t width = (size_t)ceil(size.width * scale);
    size_t height = (size_t)ceil(size.height * scale);
    if (width == 0 || height == 0) return nil;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (context == NULL) return nil;
    CGContextTranslateCTM(context, 0.0, (CGFloat)height);
    CGContextScaleCTM(context, scale, -scale);
    NSMutableArray<UIView *> *flipped = [NSMutableArray array];
    SEL setSelected = NSSelectorFromString(@"setSelected:");
    YTMGlassStencilRendering = YES;
    UIView *bar = items.superview;
    UIImageView *avatar = YTMGlassAvatarView(bar);
    BOOL avatarHidden = avatar.hidden;
    avatar.hidden = YES;
    NSMutableArray<UIView *> *draggedOut = [NSMutableArray array];
    for (UIView *item in YTMGlassSortedPivotItems(bar)) {
        if ([objc_getAssociatedObject(item, YTMGlassTabDragOutAssociation) boolValue]) {
            objc_setAssociatedObject(item, YTMGlassTabDragOutAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [draggedOut addObject:item];
        }
    }
    // Tabs a drag drew unselected are still selected underneath: fill them through YouTube's own
    // setter, which leaves our record of the real selection alone.
    NSMutableArray<UIView *> *redrawn = [NSMutableArray array];
    for (UIView *item in draggedOut) {
        if (OriginalPivotItemSetSelected == NULL || ![item respondsToSelector:setSelected]) continue;
        ((void (*)(id, SEL, BOOL))OriginalPivotItemSetSelected)(item, setSelected, YES);
        YTMGlassApplyPivotItemPresentation(item);
        [item layoutIfNeeded];
        [redrawn addObject:item];
    }
    for (UIView *item in YTMGlassSortedPivotItems(bar)) {
        if ([redrawn containsObject:item]) continue;
        if (YTMGlassPivotItemSelected(item) || ![item respondsToSelector:setSelected]) continue;
        ((void (*)(id, SEL, BOOL))objc_msgSend)(item, setSelected, YES);
        [item layoutIfNeeded];
        [flipped addObject:item];
    }
    CALayer *hole = items.layer.mask;
    items.layer.mask = nil;
    [items.layer renderInContext:context];
    items.layer.mask = hole;
    for (UIView *item in flipped) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(item, setSelected, NO);
        [item layoutIfNeeded];
    }
    for (UIView *item in draggedOut) {
        objc_setAssociatedObject(item, YTMGlassTabDragOutAssociation, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (UIView *item in redrawn) {
        ((void (*)(id, SEL, BOOL))OriginalPivotItemSetSelected)(item, setSelected, NO);
        YTMGlassApplyPivotItemPresentation(item);
        [item layoutIfNeeded];
    }
    avatar.hidden = avatarHidden;
    YTMGlassStencilRendering = NO;
    uint8_t *pixels = (uint8_t *)CGBitmapContextGetData(context);
    double total = 0.0;
    double weight = 0.0;
    for (size_t index = 0; index < width * height; index++) {
        uint8_t *pixel = pixels + index * 4;
        if (pixel[3] < 128) continue;
        uint8_t peak = MAX(pixel[0], MAX(pixel[1], pixel[2]));
        total += (double)peak / (double)pixel[3];
        weight += 1.0;
    }
    BOOL brightIcons = weight == 0.0 || total / weight > 0.5;
    BOOL keepColor = YTMGlassTintMode != 0;
    for (size_t index = 0; !keepColor && index < width * height; index++) {
        uint8_t *pixel = pixels + index * 4;
        uint8_t alpha = pixel[3];
        uint8_t level = 0;
        if (alpha > 0) {
            CGFloat color = (CGFloat)MAX(pixel[0], MAX(pixel[1], pixel[2])) / (CGFloat)alpha;
            CGFloat contrast = brightIcons ? color : 1.0 - color;
            CGFloat ratio = MAX(0.0, MIN(1.0, (contrast - 0.5) / 0.35));
            level = (uint8_t)(ratio * (CGFloat)alpha);
        }
        pixel[0] = level;
        pixel[1] = level;
        pixel[2] = level;
        pixel[3] = level;
    }
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (image == NULL) return nil;
    UIView *view = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, size.width, size.height)];
    UIColor *tint = brightIcons ? UIColor.whiteColor : UIColor.blackColor;
    NSMapTable<UIView *, UIView *> *slices = [NSMapTable weakToStrongObjectsMapTable];
    CGRect whole = CGRectMake(0.0, 0.0, size.width, size.height);
    for (UIView *item in YTMGlassSortedPivotItems(bar)) {
        CGRect frame = CGRectIntersection([item convertRect:item.bounds toView:items], whole);
        if (CGRectIsNull(frame) || CGRectIsEmpty(frame)) continue;
        CGRect pixels = CGRectMake(floor(frame.origin.x * scale), floor(frame.origin.y * scale),
                                   ceil(frame.size.width * scale), ceil(frame.size.height * scale));
        CGImageRef piece = CGImageCreateWithImageInRect(image, pixels);
        if (piece == NULL) continue;
        UIImageView *slice = [[UIImageView alloc] initWithImage:
            [[UIImage imageWithCGImage:piece scale:scale orientation:UIImageOrientationUp]
                imageWithRenderingMode:keepColor ? UIImageRenderingModeAlwaysOriginal
                                                 : UIImageRenderingModeAlwaysTemplate]];
        CGImageRelease(piece);
        slice.frame = CGRectMake(pixels.origin.x / scale, pixels.origin.y / scale,
                                 pixels.size.width / scale, pixels.size.height / scale);
        slice.tintColor = tint;
        [view addSubview:slice];
        [slices setObject:slice forKey:item];
    }
    CGImageRelease(image);
    if (avatar != nil && !avatarHidden && avatar.image != nil && avatar.window != nil) {
        CGRect face = [avatar convertRect:avatar.bounds toView:items];
        CGFloat radius = MIN(avatar.layer.cornerRadius, MIN(face.size.width, face.size.height) * 0.5);
        if (radius <= 0.0) radius = MIN(face.size.width, face.size.height) * 0.5;
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
        format.scale = scale;
        // The lens copy draws every tab selected, so the avatar gets YouTube's selected ring:
        // the photo a little smaller with a ring around it.
        UIColor *ringColor = brightIcons ? UIColor.whiteColor : UIColor.blackColor;
        UIImage *photo = [[[UIGraphicsImageRenderer alloc] initWithSize:face.size format:format]
            imageWithActions:^(__unused UIGraphicsImageRendererContext *context) {
            CGRect full = CGRectMake(0.0, 0.0, face.size.width, face.size.height);
            const CGFloat line = 1.5, gap = 1.5;
            [ringColor setStroke];
            UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(full, line * 0.5, line * 0.5)];
            ring.lineWidth = line;
            [ring stroke];
            CGRect bounds = CGRectInset(full, line + gap, line + gap);
            [[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:MAX(0.0, radius - line - gap)] addClip];
            CGSize source = avatar.image.size;
            CGFloat fill = source.width > 0.0 && source.height > 0.0
                ? MAX(bounds.size.width / source.width, bounds.size.height / source.height) : 1.0;
            CGSize drawn = CGSizeMake(source.width * fill, source.height * fill);
            [avatar.image drawInRect:CGRectMake(bounds.origin.x + (bounds.size.width - drawn.width) * 0.5,
                                                bounds.origin.y + (bounds.size.height - drawn.height) * 0.5,
                                                drawn.width, drawn.height)];
        }];
        UIImageView *photoSlice = [[UIImageView alloc] initWithImage:photo];
        photoSlice.frame = face;
        [view addSubview:photoSlice];
        UIView *owner = YTMGlassItemContaining(avatar, bar);
        if (owner != nil) {
            UIView *holder = [slices objectForKey:owner];
            if (holder != nil) {
                photoSlice.frame = [view convertRect:face toView:holder];
                [holder addSubview:photoSlice];
            }
        }
    }
    objc_setAssociatedObject(view, YTMGlassStencilSlicesAssociation, slices, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return view;
}

- (void)attachMagnifierToLens:(UIView *)lens bar:(UIView *)bar {
    UIView *old = objc_getAssociatedObject(lens, YTMGlassPivotBarMagnifyAssociation);
    [old removeFromSuperview];
    UIView *items = YTMGlassPivotItemsContainer(bar);
    UIView *copy = [self stencilForItems:items];
    if (copy == nil || lens.superview == nil) return;
    copy.userInteractionEnabled = NO;
    copy.frame = [items convertRect:items.bounds toView:lens.superview];
    [lens.superview insertSubview:copy atIndex:0];
    YTMGlassLensSetObject(lens, @"setLiftedContentView:", copy);
    objc_setAssociatedObject(lens, YTMGlassPivotBarMagnifyAssociation, copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(lens, YTMGlassPivotBarHoleAssociation, items, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassSyncLensMask(lens);
}

- (void)liftLens:(UIView *)lens bar:(UIView *)bar size:(CGSize)size center:(CGPoint)center {
    YTMGlassSetBarExpanded(bar, YES);
    NSUInteger pressID = self.pressID;
    __weak UIView *weakLens = lens;
    __weak UIView *weakBar = bar;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *strongLens = weakLens;
        if (strongLens == nil || weakBar == nil || !self.lifted || self.pressID != pressID) return;
        [self attachMagnifierToLens:strongLens bar:weakBar];
    });
    UIView *old = objc_getAssociatedObject(lens, YTMGlassPivotBarMagnifyAssociation);
    [old removeFromSuperview];
    UIView *items = YTMGlassPivotItemsContainer(bar);
    UIView *copy = [self stencilForItems:items];
    if (copy != nil && lens.superview != nil) {
        copy.userInteractionEnabled = NO;
        copy.frame = [items convertRect:items.bounds toView:lens.superview];
        [lens.superview insertSubview:copy atIndex:0];
        YTMGlassLensSetObject(lens, @"setLiftedContentView:", copy);
        objc_setAssociatedObject(lens, YTMGlassPivotBarMagnifyAssociation, copy,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(lens, YTMGlassPivotBarHoleAssociation, items,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTMGlassSyncLensMask(lens);
    }
    self.lifted = YES;
    YTMGlassSetSystemLensLifted(lens, YES, YES, ^{
        lens.bounds = CGRectMake(0, 0, size.width, size.height);
        YTMGlassSyncLensMask(lens);
    }, nil);
    YTMGlassLensSpring(0.4, 0.15, 0.0, ^{ lens.center = center; });
}

- (void)handleSystemLens:(UIView *)lens gesture:(UILongPressGestureRecognizer *)gesture
                     bar:(UIView *)bar glass:(UIView *)glass {
    UIView *host = lens.superview ?: bar;
    CGPoint point = [gesture locationInView:bar];
    // Mid-drag the real tab is drawn unselected, so go by the one noted when the drag began.
    UIView *selectedNow = (gesture.state != UIGestureRecognizerStateBegan ? self.dragHomeItem : nil)
        ?: YTMGlassSelectedPivotItem(bar);
    CGRect restingFrame = selectedNow != nil
        ? [bar convertRect:YTMGlassPillFrameForItem(bar, (UIVisualEffectView *)glass, selectedNow) toView:host]
        : lens.frame;
    CGFloat lensWidth = self.lifted ? self.restingWidth : CGRectGetWidth(restingFrame);
    CGFloat width = lensWidth + 16.0;
    CGFloat height = CGRectGetHeight(restingFrame) + 16.0;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        UIView *grabbed = [self pivotItemNearX:point.x inView:bar bar:bar];
        CGRect slot = grabbed != nil ? YTMGlassPillFrameForItem(bar, (UIVisualEffectView *)glass, grabbed) : CGRectNull;
        self.anchorX = CGRectIsNull(slot) || CGRectGetWidth(slot) <= 0.0
            ? 0.5 : MAX(0.0, MIN(1.0, (point.x - CGRectGetMinX(slot)) / CGRectGetWidth(slot)));
    }
    CGFloat anchor = self.anchorX;
    CGFloat clamped = MAX(CGRectGetMinX(glass.frame) + lensWidth * anchor,
                          MIN(point.x, CGRectGetMaxX(glass.frame) - lensWidth * (1.0 - anchor)));
    CGFloat centerX = clamped - lensWidth * anchor + lensWidth * 0.5;
    CGPoint center = [bar convertPoint:CGPointMake(centerX, CGRectGetMidY(glass.frame)) toView:host];
    CFTimeInterval now = CACurrentMediaTime();
    if (gesture.state == UIGestureRecognizerStateBegan) {
        objc_setAssociatedObject(lens, YTMGlassPivotBarFadedAssociation, [NSObject new],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        self.pressStart = now;
        self.lastMove = now;
        self.lastX = point.x;
        self.velocityX = 0.0;
        self.startPoint = point;
        self.dragging = NO;
        self.lifted = NO;
        self.restingWidth = CGRectGetWidth(restingFrame);
        self.dragHomeItem = selectedNow;
        self.dragShownItem = selectedNow;
        self.touchedItem = [self pivotItemNearX:point.x inView:bar bar:bar];
        self.heldButton = nil;
        self.pressID += 1;
        UIView *selected = YTMGlassSelectedPivotItem(bar);
        BOOL same = self.touchedItem == selected;
        for (UIView *subview in bar.subviews.copy) {
            if ([NSStringFromClass(subview.class) containsString:@"DestOutView"]) [subview removeFromSuperview];
        }
        (void)same;
        if (self.touchedItem != nil) {
            [self liftLens:lens bar:bar size:CGSizeMake(width, height) center:center];
        }
        return;
    }
    if (gesture.state == UIGestureRecognizerStateChanged) {
        CFTimeInterval step = now - self.lastMove;
        if (step > 0.001) {
            CGFloat instant = (point.x - self.lastX) / step;
            self.velocityX = instant * 0.6 + self.velocityX * 0.4;
            self.lastX = point.x;
            self.lastMove = now;
        }
        if (!self.dragging && fabs(point.x - self.startPoint.x) > 4.0) {
            self.dragging = YES;
            if (!gesture.cancelsTouchesInView) {
                self.heldButton = [self buttonForItem:self.touchedItem];
            }
            if (!self.lifted) {
                [self liftLens:lens bar:bar size:CGSizeMake(width, height) center:center];
                return;
            }
        }
        if (!self.lifted) return;
        YTMGlassLensSpring(0.2, 0.15, 0.0, ^{ lens.center = center; });
        YTMGlassTrackLens(lens, 0.4);
        if (self.dragging) {
            UIView *under = [self pivotItemNearX:centerX inView:bar bar:bar];
            if (under != nil && YTMGlassPivotItemIdentifier(under) == nil) under = nil;
            if (under != self.dragShownItem) {
                YTMGlassShowPivotItemSelected(self.dragShownItem, NO);
                YTMGlassShowPivotItemSelected(under, YES);
                self.dragShownItem = under;
            }
        }
        return;
    }
    if (gesture.state != UIGestureRecognizerStateEnded &&
        gesture.state != UIGestureRecognizerStateCancelled) {
        return;
    }
    BOOL dragging = self.dragging;
    self.pressID += 1;
    YTMGlassSetBarExpanded(bar, NO);
    UIView *homeItem = self.dragHomeItem;
    if (self.dragShownItem != homeItem) {
        // Put the drawn selection back; picking a new tab below then selects it the normal way.
        YTMGlassShowPivotItemSelected(self.dragShownItem, NO);
        objc_setAssociatedObject(self.dragShownItem, YTMGlassTabDragOutAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTMGlassShowPivotItemSelected(homeItem, YES);
    }
    self.dragShownItem = homeItem;
    UIView *draggedFrom = self.touchedItem;
    // Every tab the lens passed was drawn unselected; draw them as they really are again, the
    // one held mid-drag (YouTube selected it meanwhile) included. The tab the drag began on
    // waits a moment so it doesn't flash back before the lens lowers.
    for (UIView *item in YTMGlassSortedPivotItems(bar)) {
        if (item == draggedFrom) continue;
        if (![objc_getAssociatedObject(item, YTMGlassTabDragOutAssociation) boolValue]) continue;
        BOOL real = [objc_getAssociatedObject(item, YTMGlassTabSelectedAssociation) boolValue];
        YTMGlassShowPivotItemSelected(item, real);
        objc_setAssociatedObject(item, YTMGlassTabDragOutAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTMGlassApplyPivotItemPresentation(item);
    }
    if ([objc_getAssociatedObject(draggedFrom, YTMGlassTabDragOutAssociation) boolValue]) {
        // A drag begun before this runs takes over; its own end puts this tab right.
        NSUInteger endedPress = self.pressID;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self.pressID != endedPress) return;
            if (![objc_getAssociatedObject(draggedFrom, YTMGlassTabDragOutAssociation) boolValue]) return;
            BOOL real = [objc_getAssociatedObject(draggedFrom, YTMGlassTabSelectedAssociation) boolValue];
            YTMGlassShowPivotItemSelected(draggedFrom, real);
            objc_setAssociatedObject(draggedFrom, YTMGlassTabDragOutAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            YTMGlassApplyPivotItemPresentation(draggedFrom);
        });
    }
    UIControl *heldButton = self.heldButton;
    self.heldButton = nil;
    if (!self.lifted) {
        BOOL bump = !dragging && gesture.state == UIGestureRecognizerStateEnded &&
            self.touchedItem != nil && self.touchedItem == YTMGlassCurrentPivotItem(bar);
        if (!bump) {
            objc_setAssociatedObject(lens, YTMGlassPivotBarFadedAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            UIView *tapped = self.touchedItem;
            if (gesture.state == UIGestureRecognizerStateEnded && tapped != nil &&
                YTMGlassPivotItemIdentifier(tapped) != nil && tapped != YTMGlassCurrentPivotItem(bar)) {
                YTMGlassSelectPivotItem(tapped);
            }
            return;
        }
        id bumpToken = [NSObject new];
        objc_setAssociatedObject(lens, YTMGlassPivotBarFadedAssociation, bumpToken,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGRect resting = restingFrame;
        CGPoint middle = CGPointMake(CGRectGetMidX(resting), CGRectGetMidY(resting));
        __weak UIView *weakBump = lens;
        YTMGlassSetSystemLensLifted(lens, YES, YES, ^{
            lens.bounds = CGRectMake(0, 0, CGRectGetWidth(resting) + 14.0, CGRectGetHeight(resting) + 10.0);
            lens.center = middle;
        }, nil);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *bumped = weakBump;
            if (bumped == nil || objc_getAssociatedObject(bumped, YTMGlassPivotBarFadedAssociation) != bumpToken) return;
            YTMGlassSetSystemLensLifted(bumped, NO, YES, ^{
                bumped.bounds = CGRectMake(0, 0, CGRectGetWidth(resting), CGRectGetHeight(resting));
                bumped.center = middle;
            }, nil);
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *bumped = weakBump;
            if (bumped != nil && objc_getAssociatedObject(bumped, YTMGlassPivotBarFadedAssociation) == bumpToken) {
                objc_setAssociatedObject(bumped, YTMGlassPivotBarFadedAssociation, nil,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        });
        return;
    }
    self.lifted = NO;
    id token = [NSObject new];
    objc_setAssociatedObject(lens, YTMGlassPivotBarFadedAssociation, token,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *nearest = dragging ? [self pivotItemNearX:point.x inView:bar bar:bar] : self.touchedItem;
    if (gesture.state == UIGestureRecognizerStateCancelled) nearest = homeItem ?: YTMGlassSelectedPivotItem(bar);
    if (nearest != nil && YTMGlassPivotItemIdentifier(nearest) == nil) nearest = YTMGlassSelectedPivotItem(bar);
    CGRect target = nearest != nil
        ? [bar convertRect:YTMGlassPillFrameForItem(bar, (UIVisualEffectView *)glass, nearest) toView:host]
        : lens.frame;
    __weak UIView *weakLens = lens;
    CGPoint slide = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
    YTMGlassLensSpring(0.4, 0.15, 0.0, ^{
        lens.center = slide;
        YTMGlassSyncLensMask(lens);
    });
    // The copy this drag drew; a drag begun before this lens lowers draws its own.
    __weak UIView *endedCopy = objc_getAssociatedObject(lens, YTMGlassPivotBarMagnifyAssociation);
    YTMGlassLowerWhenArrived(lens, slide, token, ^{
        UIView *lowering = weakLens;
        if (lowering == nil || objc_getAssociatedObject(lowering, YTMGlassPivotBarFadedAssociation) != token) return;
        // Keep the magnified tabs in the lens while it lowers, as UIKit does; dropping them first
        // left only the lens's dark background, which squished visibly as the lens shrank.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *settled = weakLens;
            if (settled != nil && objc_getAssociatedObject(settled, YTMGlassPivotBarFadedAssociation) == token) {
                objc_setAssociatedObject(settled, YTMGlassPivotBarFadedAssociation, nil,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        });
        // Ending on or leaving Shorts flips the bar's colors (see the tap path): lower quickly.
        BOOL themeFlip = [YTMGlassPivotItemIdentifier(nearest) isEqualToString:@"FEshorts"] ||
            [YTMGlassPivotItemIdentifier(homeItem) isEqualToString:@"FEshorts"];
        YTMGlassLowerLens(lowering, target.size, slide, token, !themeFlip, ^{ YTMGlassSyncLensMask(lowering); }, ^{
                UIView *strongLens = weakLens;
                if (strongLens == nil) return;
                // A new drag that began while this lens lowered owns the copy and hole now:
                // hiding them here would leave that drag with whole tabs snapping selected.
                // A tap draws no copy, so this one still comes down then.
                id current = objc_getAssociatedObject(strongLens, YTMGlassPivotBarFadedAssociation);
                UIView *copy = objc_getAssociatedObject(strongLens, YTMGlassPivotBarMagnifyAssociation);
                if (copy != nil && copy != endedCopy) {
                    YTMGlassDebugLog(@"tabbar", @"lens lowered after a new drag began, kept its copy");
                    return;
                }
                copy.hidden = YES;
                YTMGlassClearLensHole(strongLens);
                if (current == token) {
                    objc_setAssociatedObject(strongLens, YTMGlassPivotBarFadedAssociation, nil,
                                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            });
    });
    if (gesture.state == UIGestureRecognizerStateEnded && nearest != nil &&
        nearest != YTMGlassCurrentPivotItem(bar)) {
        if (heldButton != nil) {
            __weak UIView *weakNearest = nearest;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                UIView *pick = weakNearest;
                if (pick != nil && pick != YTMGlassCurrentPivotItem(bar)) YTMGlassSelectPivotItem(pick);
            });
        } else {
            YTMGlassSelectPivotItem(nearest);
        }
    }
}

- (CGFloat)lensCenterForPoint:(CGPoint)point bar:(UIView *)bar glass:(UIView *)glass width:(CGFloat)width {
    return MAX(CGRectGetMinX(glass.frame) + width * 0.35,
               MIN(point.x, CGRectGetMaxX(glass.frame) - width * 0.35));
}

- (void)handlePress:(UILongPressGestureRecognizer *)gesture {
    UIView *bar = gesture.view;
    UIView *glass = objc_getAssociatedObject(bar, YTMGlassPivotBarGlassAssociation);
    UIView *pill = objc_getAssociatedObject(bar, YTMGlassPivotBarPillAssociation);
    if (glass == nil || pill == nil) return;
    if (YTMGlassIsSystemLens(pill)) {
        [self handleSystemLens:pill gesture:gesture bar:bar glass:glass];
        return;
    }
    UIVisualEffectView *lens = [self lensForBar:bar];
    CGPoint point = [gesture locationInView:bar];
    CGFloat width = MAX(CGRectGetWidth(pill.frame), 80.0) + 26.0;
    CGFloat height = CGRectGetHeight(glass.frame) + 18.0;
    CGFloat centerX = [self lensCenterForPoint:point bar:bar glass:glass width:width];
    CGPoint center = CGPointMake(centerX, CGRectGetMidY(glass.frame));
    if (gesture.state == UIGestureRecognizerStateBegan) {
        objc_setAssociatedObject(pill, YTMGlassPivotBarFadedAssociation, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        lens.bounds = pill.bounds.size.width > 0 ? pill.bounds : CGRectMake(0, 0, width, height);
        lens.center = pill.frame.size.width > 0
            ? CGPointMake(CGRectGetMidX(pill.frame), CGRectGetMidY(pill.frame)) : center;
        lens.layer.cornerRadius = CGRectGetHeight(lens.bounds) * 0.5;
        lens.alpha = 0.0;
        lens.hidden = NO;
        [UIView animateWithDuration:0.3 delay:0.0 usingSpringWithDamping:0.7
              initialSpringVelocity:0.5 options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            lens.alpha = 1.0;
            lens.bounds = CGRectMake(0, 0, width, height);
            lens.layer.cornerRadius = height * 0.5;
            lens.center = center;
            pill.alpha = 0.0;
        } completion:nil];
        return;
    }
    if (gesture.state == UIGestureRecognizerStateChanged) {
        [UIView animateWithDuration:0.12 delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState |
                                    UIViewAnimationOptionCurveEaseOut
                         animations:^{ lens.center = center; } completion:nil];
        return;
    }
    if (gesture.state != UIGestureRecognizerStateEnded &&
        gesture.state != UIGestureRecognizerStateCancelled) {
        return;
    }
    objc_setAssociatedObject(pill, YTMGlassPivotBarFadedAssociation, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    YTMGlassCollectPivotItems(bar, items);
    UIView *nearest = nil;
    CGFloat best = CGFLOAT_MAX;
    for (UIView *item in items) {
        if (item.hidden || CGRectGetWidth(item.bounds) <= 0.0) continue;
        CGFloat distance = fabs(CGRectGetMidX([item convertRect:item.bounds toView:bar]) - lens.center.x);
        if (distance < best) {
            best = distance;
            nearest = item;
        }
    }
    CGRect target = nearest != nil
        ? YTMGlassPillFrameForItem(bar, (UIVisualEffectView *)glass, nearest) : pill.frame;
    pill.frame = target;
    pill.layer.cornerRadius = CGRectGetHeight(target) * 0.5;
    [UIView animateWithDuration:0.32 delay:0.0 usingSpringWithDamping:0.8
          initialSpringVelocity:0.3 options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        lens.bounds = CGRectMake(0, 0, target.size.width, target.size.height);
        lens.layer.cornerRadius = target.size.height * 0.5;
        lens.center = CGPointMake(CGRectGetMidX(target), CGRectGetMidY(target));
        lens.alpha = 0.0;
        pill.alpha = 1.0;
    } completion:^(BOOL finished) {
        if (finished) lens.hidden = YES;
    }];
    if (gesture.state == UIGestureRecognizerStateEnded && nearest != nil &&
        nearest != YTMGlassSelectedPivotItem(bar)) {
        YTMGlassSelectPivotItem(nearest);
    }
}

@end

static void YTMGlassInstallGlassSlide(UIView *bar) {
    for (UIGestureRecognizer *recognizer in bar.gestureRecognizers) {
        if (recognizer.delegate == [YTMGlassGlassSlideHandler sharedHandler]) return;
    }
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc]
        initWithTarget:[YTMGlassGlassSlideHandler sharedHandler] action:@selector(handlePress:)];
    press.minimumPressDuration = 0.0;
    press.allowableMovement = CGFLOAT_MAX;
    press.cancelsTouchesInView = NO;
    press.delaysTouchesEnded = NO;
    press.delegate = [YTMGlassGlassSlideHandler sharedHandler];
    [bar addGestureRecognizer:press];
}

BOOL YTMGlassLiquidGlassAvailable(void) {
    return NSClassFromString(@"UIGlassEffect") != Nil;
}

static BOOL YTMGlassViewLooksLikeScrubber(UIView *view, NSUInteger depth) {
    NSString *name = NSStringFromClass(view.class).lowercaseString;
    for (NSString *word in @[@"scrub", @"progress", @"playerbar", @"slider", @"seek", @"timebar"]) {
        if ([name containsString:word]) return YES;
    }
    if (depth == 0) return NO;
    for (UIView *subview in view.subviews) {
        if (YTMGlassViewLooksLikeScrubber(subview, depth - 1)) return YES;
    }
    return NO;
}

static UIView *YTMGlassInlinePlayerBar(UIView *bar) {
    Class playerBarClass = NSClassFromString(@"YTInlinePlayerBarContainerView");
    if (playerBarClass == Nil || objc_getAssociatedObject(bar, YTMGlassPivotBarGlassAssociation) == nil) return nil;
    for (UIView *child in bar.subviews) {
        if ([child isKindOfClass:playerBarClass] && !child.hidden && child.alpha > 0.01 &&
            child.userInteractionEnabled && child.window != nil) {
            return child;
        }
    }
    return nil;
}

static UIView *YTMGlassScrubTarget(UIView *bar, CGPoint point, UIEvent *event) {
    UIView *playerBar = YTMGlassInlinePlayerBar(bar);
    if (playerBar == nil) return nil;
    CGPoint local = [bar convertPoint:point toView:playerBar];
    if (CGRectContainsPoint(playerBar.bounds, local)) return [playerBar hitTest:local withEvent:event];
    UIView *glass = objc_getAssociatedObject(bar, YTMGlassPivotBarGlassAssociation);
    if (point.y >= CGRectGetMinY(glass.frame) + 12.0) return nil;
    Class gestureClass = NSClassFromString(@"YTInlineScrubGestureView");
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:playerBar];
    while (queue.count != 0) {
        UIView *node = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (gestureClass != Nil && [node isKindOfClass:gestureClass] && !node.hidden && node.userInteractionEnabled) {
            CGPoint inside = [bar convertPoint:point toView:node];
            return CGRectContainsPoint(node.bounds, inside) ? node : nil;
        }
        [queue addObjectsFromArray:node.subviews];
    }
    return nil;
}

static IMP OriginalPivotBarPointInside;
static IMP OriginalPivotBarHitTest;

static BOOL YTMGlassPivotBarPointInside(UIView *receiver, SEL selector, CGPoint point, UIEvent *event) {
    BOOL inside = OriginalPivotBarPointInside != NULL &&
        ((BOOL (*)(id, SEL, CGPoint, id))OriginalPivotBarPointInside)(receiver, selector, point, event);
    if (YTMGlassBarMinimized(receiver)) {
        UIView *glass = objc_getAssociatedObject(receiver, YTMGlassPivotBarGlassAssociation);
        return glass != nil && CGRectContainsPoint(CGRectInset(glass.frame, -6.0, -6.0), point);
    }
    if (inside) return YES;
    UIView *playerBar = YTMGlassInlinePlayerBar(receiver);
    return playerBar != nil && CGRectContainsPoint(playerBar.frame, point);
}

// Any animation left on the bar or its tabs (four levels down) is removed,
// except the glass lens's own; which one gets stuck depends on the tab setup.
// Returns what was removed.
static NSString *YTMGlassClearStuckBarAnimations(UIView *bar) {
    NSMutableArray<NSString *> *removed = [NSMutableArray array];
    NSMutableArray<NSArray *> *queue = [NSMutableArray arrayWithObject:@[bar, @0]];
    while (queue.count != 0) {
        UIView *view = queue.firstObject[0];
        NSInteger depth = [queue.firstObject[1] integerValue];
        [queue removeObjectAtIndex:0];
        for (NSString *key in view.layer.animationKeys) {
            // The glass lens keeps its own animations running all the time.
            if ([key hasPrefix:@"_UI"] || [NSStringFromClass(view.class) containsString:@"LiquidLens"]) continue;
            [removed addObject:[NSString stringWithFormat:@"%@.%@", NSStringFromClass(view.class), key]];
            [view.layer removeAnimationForKey:key];
        }
        if (depth >= 4) continue;
        for (UIView *child in view.subviews) [queue addObject:@[child, @(depth + 1)]];
    }
    return removed.count != 0 ? [removed componentsJoinedByString:@", "] : nil;
}

static UIView *YTMGlassPivotBarHitTest(UIView *receiver, SEL selector, CGPoint point, UIEvent *event) {
    if (YTMGlassBarMinimized(receiver)) {
        UIView *glass = objc_getAssociatedObject(receiver, YTMGlassPivotBarGlassAssociation);
        return glass != nil && CGRectContainsPoint(CGRectInset(glass.frame, -6.0, -6.0), point) ? receiver : nil;
    }
    UIView *scrub = YTMGlassScrubTarget(receiver, point, event);
    if (scrub != nil && scrub != YTMGlassInlinePlayerBar(receiver)) return scrub;
    if (!CGRectContainsPoint(receiver.bounds, point)) return nil;
    UIView *hit = OriginalPivotBarHitTest == NULL ? nil
        : ((id (*)(id, SEL, CGPoint, id))OriginalPivotBarHitTest)(receiver, selector, point, event);
    // Swiping right out of a Short can leave an animation from that transition
    // running forever on the bar, and every tab tap then lands on the bar itself
    // and goes nowhere (until the app goes to the background, which ends it).
    // Clear the stale animations and look again.
    NSString *cleared = hit == receiver && event.type == UIEventTypeTouches
        ? YTMGlassClearStuckBarAnimations(receiver) : nil;
    if (cleared != nil) {
        hit = ((id (*)(id, SEL, CGPoint, id))OriginalPivotBarHitTest)(receiver, selector, point, event);
        YTMGlassDebugLog(@"tabbar", @"cleared stuck bar animations (%@), hit=%@", cleared, NSStringFromClass(hit.class));
    }
    return hit;
}

static CGFloat const YTMGlassMinimizeDistance = 64.0;
static BOOL YTMGlassMinimizeActive;
static __weak UIScrollView *YTMGlassMinimizeScroll;
static CGFloat YTMGlassMinimizeLastOffset;
static const void *YTMGlassMinimizePanAssociation = &YTMGlassMinimizePanAssociation;

static BOOL YTMGlassMinimizeEligible(UIScrollView *scrollView, UIView *bar) {
    UIWindow *window = bar.window;
    if (window == nil || scrollView.window != window || bar.hidden || bar.alpha < 0.01) return NO;
    if (CGRectGetHeight(scrollView.bounds) < CGRectGetHeight(window.bounds) * 0.4) return NO;
    CGFloat range = scrollView.contentSize.height + scrollView.adjustedContentInset.top +
        scrollView.adjustedContentInset.bottom - CGRectGetHeight(scrollView.bounds);
    if (range < YTMGlassMinimizeDistance * 1.5) return NO;
    if (!CGRectIntersectsRect([bar convertRect:bar.bounds toView:window], window.bounds)) return NO;
    UIView *selected = YTMGlassSelectedPivotItem(bar);
    return selected != nil && !YTMGlassShortsOnScreen(bar);
}

static void YTMGlassApplyMinimizeProgress(UIView *bar, CGFloat progress, BOOL tracking) {
    YTMGlassMinimizeProgress = progress;
    CGFloat scale = (progress <= 0.0 || progress >= 1.0) ? 1.0 : 1.0 - progress * 0.05;
    if (tracking) YTMGlassSetBarScale(bar, scale, 0.1, 0.8);
    else YTMGlassSetBarScale(bar, scale, 0.3, 0.8);
}

@interface YTMGlassMinimizePanTracker : NSObject
@end

@implementation YTMGlassMinimizePanTracker

- (void)pan:(UIPanGestureRecognizer *)pan {
    UIScrollView *scrollView = (UIScrollView *)pan.view;
    UIView *bar = YTMGlassMinimizeBar;
    if (!YTMGlassMinimizeEnabled || bar == nil || ![scrollView isKindOfClass:UIScrollView.class]) return;
    if (pan.state == UIGestureRecognizerStateBegan) {
        if (!YTMGlassMinimizeEligible(scrollView, bar)) return;
        YTMGlassMinimizeActive = YES;
        YTMGlassMinimizeScroll = scrollView;
        YTMGlassMinimizeLastOffset = scrollView.contentOffset.y;
        return;
    }
    if (pan.state != UIGestureRecognizerStateEnded && pan.state != UIGestureRecognizerStateCancelled &&
        pan.state != UIGestureRecognizerStateFailed) return;
    if (!YTMGlassMinimizeActive || YTMGlassMinimizeScroll != scrollView) return;
    YTMGlassMinimizeActive = NO;
    BOOL minimized = YTMGlassBarMinimized(bar);
    CGFloat progress = YTMGlassMinimizeProgress;
    CGFloat velocity = -[pan velocityInView:scrollView].y;
    if (pan.state == UIGestureRecognizerStateEnded && fabs(velocity) > 50.0) {
        CGFloat rate = scrollView.decelerationRate;
        CGFloat travel = velocity / 1000.0 * rate / MAX(0.0001, 1.0 - rate);
        CGFloat minY = -scrollView.adjustedContentInset.top;
        CGFloat maxY = MAX(minY, scrollView.contentSize.height + scrollView.adjustedContentInset.bottom -
                                 CGRectGetHeight(scrollView.bounds));
        CGFloat target = MAX(minY, MIN(maxY, scrollView.contentOffset.y + travel));
        progress += (target - scrollView.contentOffset.y) / YTMGlassMinimizeDistance;
        if (target <= minY + 0.5) progress = 0.0;
    }
    if (progress >= 1.0) {
        if (minimized) YTMGlassApplyMinimizeProgress(bar, 1.0, NO);
        else YTMGlassSetBarMinimized(bar, YES);
    } else if (minimized) {
        YTMGlassSetBarMinimized(bar, NO);
    } else {
        YTMGlassApplyMinimizeProgress(bar, 0.0, NO);
    }
}

@end

static IMP OriginalScrollSetContentOffset;

static NSUInteger YTMGlassShortsClipGeneration;

static NSArray<UIView *> *YTMGlassShortsClipViews(UIScrollView *pager) {
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:pager];
    for (UIView *view = pager.superview.superview.superview; view != nil && views.count < 3; view = view.superview) {
        if ([view isKindOfClass:NSClassFromString(@"YTAppView")]) break;
        if (view.clipsToBounds) [views addObject:view];
    }
    return views;
}

static const void *YTMGlassShortsClipViewsAssociation = &YTMGlassShortsClipViewsAssociation;
static const void *YTMGlassShortsCoverAssociation = &YTMGlassShortsCoverAssociation;

static UIView *YTMGlassShortsCover(UIScrollView *pager, NSArray<UIView *> *views, BOOL create) {
    UIView *cover = objc_getAssociatedObject(pager, YTMGlassShortsCoverAssociation);
    if (cover != nil || !create) return cover;
    UIView *outer = views.lastObject;
    if (outer == nil || outer.window == nil) return nil;
    CGRect frame = [outer convertRect:outer.bounds toView:nil];
    CGFloat below = CGRectGetHeight(outer.window.bounds) - CGRectGetMaxY(frame);
    if (below <= 0.5) return nil;
    cover = [[UIView alloc] initWithFrame:CGRectMake(0.0, CGRectGetHeight(outer.bounds), CGRectGetWidth(outer.bounds), below)];
    cover.backgroundColor = UIColor.blackColor;
    cover.userInteractionEnabled = NO;
    cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    [outer addSubview:cover];
    UIView *backing = [[UIView alloc] initWithFrame:[outer.superview convertRect:cover.frame fromView:outer]];
    backing.backgroundColor = UIColor.blackColor;
    backing.userInteractionEnabled = NO;
    backing.autoresizingMask = cover.autoresizingMask;
    [outer.superview insertSubview:backing belowSubview:outer];
    objc_setAssociatedObject(cover, YTMGlassShortsCoverAssociation, backing, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(pager, YTMGlassShortsCoverAssociation, cover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return cover;
}

static void YTMGlassFadeShortsCover(UIView *cover, CGFloat alpha, void (^completion)(BOOL finished)) {
    [UIView animateWithDuration:0.2 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ cover.alpha = alpha; }
                     completion:completion];
}

static void YTMGlassSetShortsClipping(UIScrollView *pager, BOOL clips) {
    NSArray<UIView *> *views = objc_getAssociatedObject(pager, YTMGlassShortsClipViewsAssociation);
    if (!clips) {
        if (views == nil) {
            views = YTMGlassShortsClipViews(pager);
            objc_setAssociatedObject(pager, YTMGlassShortsClipViewsAssociation, views, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        UIView *cover = YTMGlassShortsCover(pager, views, YES);
        cover.alpha = 1.0;
        for (UIView *view in views) view.clipsToBounds = NO;
        if (cover != nil) YTMGlassFadeShortsCover(cover, 0.0, nil);
        return;
    }
    UIView *cover = YTMGlassShortsCover(pager, views, NO);
    void (^reclip)(void) = ^{
        for (UIView *view in views) view.clipsToBounds = YES;
        [(UIView *)objc_getAssociatedObject(cover, YTMGlassShortsCoverAssociation) removeFromSuperview];
        [cover removeFromSuperview];
        objc_setAssociatedObject(pager, YTMGlassShortsCoverAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(pager, YTMGlassShortsClipViewsAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    };
    if (cover == nil) {
        reclip();
        return;
    }
    NSUInteger generation = YTMGlassShortsClipGeneration;
    __weak UIScrollView *weakPager = pager;
    YTMGlassFadeShortsCover(cover, 1.0, ^(__unused BOOL finished) {
        UIScrollView *strongPager = weakPager;
        if (strongPager == nil || generation != YTMGlassShortsClipGeneration ||
            strongPager.isDragging || strongPager.isDecelerating) return;
        reclip();
    });
}

static void YTMGlassScheduleShortsReclip(UIScrollView *pager, NSUInteger generation) {
    __weak UIScrollView *weakPager = pager;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIScrollView *strongPager = weakPager;
        if (strongPager == nil || generation != YTMGlassShortsClipGeneration) return;
        if (strongPager.isDragging || strongPager.isDecelerating) {
            YTMGlassScheduleShortsReclip(strongPager, generation);
            return;
        }
        YTMGlassSetShortsClipping(strongPager, YES);
    });
}

static void YTMGlassShortsSeeThrough(UIScrollView *receiver) {
    static Class pagerClass;
    static Class rootClass;
    if (pagerClass == Nil) {
        pagerClass = NSClassFromString(@"YTAsyncCollectionView");
        rootClass = NSClassFromString(@"YTReelWatchRootView");
    }
    if (pagerClass == Nil || rootClass == Nil || [receiver class] != pagerClass) return;
    if (![receiver.superview.superview isKindOfClass:rootClass]) return;
    if (!receiver.isDragging && !receiver.isDecelerating) return;
    UIView *cover = objc_getAssociatedObject(receiver, YTMGlassShortsCoverAssociation);
    if (cover != nil && cover.layer.presentationLayer.opacity > 0.01 && cover.alpha > 0.0) {
        YTMGlassFadeShortsCover(cover, 0.0, nil);
    }
    if (objc_getAssociatedObject(receiver, YTMGlassShortsClipViewsAssociation) == nil) {
        YTMGlassSetShortsClipping(receiver, NO);
        static BOOL logged;
        if (!logged) {
            logged = YES;
            NSMutableArray *names = [NSMutableArray array];
            for (UIView *view in objc_getAssociatedObject(receiver, YTMGlassShortsClipViewsAssociation))
                [names addObject:[NSString stringWithFormat:@"%@%@", NSStringFromClass(view.class),
                                  NSStringFromCGRect([view convertRect:view.bounds toView:nil])]];
            YTMGlassDownloadLog(@"glass", @"shorts unclip %@", [names componentsJoinedByString:@" < "]);
        }
    }
    YTMGlassScheduleShortsReclip(receiver, ++YTMGlassShortsClipGeneration);
}

// One UIKit interaction per visible tab bar. The bottom effect belongs to the
// feed, so restore its original appearance when switching pages.
@interface YTMGlassBottomBinding : NSObject
@property(nonatomic, weak) UIScrollView *feed;
@property(nonatomic, strong) id<UIInteraction> interaction;
@property(nonatomic, strong) id previousStyle;
@property(nonatomic, strong) id soft;
@property(nonatomic) BOOL wasHidden;
@end
@implementation YTMGlassBottomBinding
@end
static char YTMGlassBottomKey;
static __weak UIScrollView *YTMGlassLastFeed;

static void YTMGlassRemoveBottom(UIView *bar) {
    YTMGlassBottomBinding *binding = objc_getAssociatedObject(bar, &YTMGlassBottomKey);
    if (!binding) return;
    objc_setAssociatedObject(bar, &YTMGlassBottomKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (binding.interaction.view == bar) [bar removeInteraction:binding.interaction];
    id edge = YTMGlassValue(binding.feed, @"bottomEdgeEffect");
    if (binding.previousStyle) [edge setValue:binding.previousStyle forKey:@"style"];
    [edge setValue:@(binding.wasHidden) forKey:@"hidden"];
}

void YTMGlassBindBottomEdge(UIScrollView *feed) {
    if (!feed.window) return;
    UIView *bar = YTMGlassMinimizeBar;
    if (!bar.window) { YTMGlassLastFeed = feed; return; }
    if (bar.window != feed.window || bar.hidden || bar.alpha < 0.01 || feed.hidden ||
        feed.bounds.size.width < bar.window.bounds.size.width * 0.75 ||
        feed.bounds.size.height < bar.window.bounds.size.height * 0.4 ||
        [bar isDescendantOfView:feed] || [feed isDescendantOfView:bar]) return;
    YTMGlassBottomBinding *binding = objc_getAssociatedObject(bar, &YTMGlassBottomKey);
    if (binding.feed == feed && binding.interaction.view == bar) {
        id edge = YTMGlassValue(feed, @"bottomEdgeEffect");
        if ([[edge valueForKey:@"hidden"] boolValue]) [edge setValue:@NO forKey:@"hidden"];
        if (![YTMGlassValue(edge, @"style") isEqual:binding.soft]) [edge setValue:binding.soft forKey:@"style"];
        return;
    }
    if (!YTMGlassTabBarOwnGlass() || !YTMGlassLiquidGlassAvailable() || YTMGlassShortsOnScreen(bar)) return;
    UIView *common = bar.superview;
    while (common && ![feed isDescendantOfView:common]) common = common.superview;
    if (!common || common == bar.window) return;
    for (UIView *v = feed; v != common; v = v.superview)
        if (v.hidden || v.alpha < 0.01) return;
    CGRect frame = [feed convertRect:feed.bounds toView:bar.window];
    CGRect dock = [bar convertRect:bar.bounds toView:bar.window];
    if (CGRectGetWidth(CGRectIntersection(frame, dock)) < dock.size.width * 0.65) return;
    id edge = YTMGlassValue(feed, @"bottomEdgeEffect");
    id soft = YTMGlassValue(NSClassFromString(@"UIScrollEdgeEffectStyle"), @"softStyle");
    id interaction = [NSClassFromString(@"UIScrollEdgeElementContainerInteraction") new];
    if (!edge || !soft || !interaction) return;
    YTMGlassRemoveBottom(bar);
    binding = [YTMGlassBottomBinding new];
    binding.feed = feed;
    binding.soft = soft;
    binding.interaction = interaction;
    binding.previousStyle = YTMGlassValue(edge, @"style");
    binding.wasHidden = [[edge valueForKey:@"hidden"] boolValue];
    objc_setAssociatedObject(bar, &YTMGlassBottomKey, binding, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassLastFeed = feed;
    [interaction setValue:feed forKey:@"scrollView"];
    [interaction setValue:@(UIRectEdgeBottom) forKey:@"edge"];
    [edge setValue:soft forKey:@"style"];
    [edge setValue:@NO forKey:@"hidden"];
    [bar addInteraction:interaction];
}

extern BOOL YTMGlassIsMenuScroll(UIScrollView *scroll);
extern void YTMGlassMenuDidScroll(UIScrollView *list);
extern void YTMGlassTrackTopEdge(UIScrollView *feed);
static void YTMGlassScrollSetContentOffset(UIScrollView *receiver, SEL selector, CGPoint offset) {
    if (OriginalScrollSetContentOffset != NULL) {
        ((void (*)(id, SEL, CGPoint))OriginalScrollSetContentOffset)(receiver, selector, offset);
    }
    if (YTMGlassIsMenuScroll(receiver)) { YTMGlassMenuDidScroll(receiver); return; }
    // The account sheet owns its edges and never drives the feed or tab bar.
    if ([receiver isKindOfClass:NSClassFromString(@"YTMGlassAccountTable")]) return;
    YTMGlassShortsSeeThrough(receiver);
    YTMGlassTrackTopEdge(receiver);
    if (receiver.dragging && (receiver.alwaysBounceVertical || receiver.contentSize.height > receiver.bounds.size.height))
        YTMGlassBindBottomEdge(receiver);
    if (!YTMGlassMinimizeEnabled) return;
    UIView *bar = YTMGlassMinimizeBar;
    if (bar == nil) return;
    if (objc_getAssociatedObject(receiver, YTMGlassMinimizePanAssociation) == nil && receiver.isTracking) {
        static YTMGlassMinimizePanTracker *tracker;
        if (tracker == nil) tracker = [YTMGlassMinimizePanTracker new];
        objc_setAssociatedObject(receiver, YTMGlassMinimizePanAssociation, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [receiver.panGestureRecognizer addTarget:tracker action:@selector(pan:)];
        if (YTMGlassMinimizeEligible(receiver, bar)) {
            YTMGlassMinimizeActive = YES;
            YTMGlassMinimizeScroll = receiver;
            YTMGlassMinimizeLastOffset = receiver.contentOffset.y;
        }
        return;
    }
    if (receiver != YTMGlassMinimizeScroll) return;
    CGFloat y = receiver.contentOffset.y;
    BOOL minimized = YTMGlassBarMinimized(bar);
    if (y <= -receiver.adjustedContentInset.top + 0.5) {
        YTMGlassMinimizeLastOffset = y;
        if (minimized) YTMGlassSetBarMinimized(bar, NO);
        else if (YTMGlassMinimizeProgress > 0.0) YTMGlassApplyMinimizeProgress(bar, 0.0, receiver.isTracking);
        return;
    }
    if (!YTMGlassMinimizeActive || !receiver.isTracking) return;
    CGFloat delta = y - YTMGlassMinimizeLastOffset;
    YTMGlassMinimizeLastOffset = y;
    if (fabs(delta) < 0.01) return;
    CGFloat progress = YTMGlassMinimizeProgress + delta / YTMGlassMinimizeDistance;
    progress = MAX(minimized ? 0.01 : 0.0, MIN(1.0, progress));
    if (!minimized && progress >= 1.0) {
        YTMGlassMinimizeActive = NO;
        YTMGlassSetBarMinimized(bar, YES);
        return;
    }
    YTMGlassApplyMinimizeProgress(bar, progress, YES);
}

static IMP OriginalHidePivotBarOnScroll;
static IMP OriginalUpdatePivotBarVisibility;

static BOOL YTMGlassHidePivotBarOnScroll(id receiver, SEL selector) {
    if (YTMGlassMinimizeEnabled) return NO;
    return OriginalHidePivotBarOnScroll != NULL &&
        ((BOOL (*)(id, SEL))OriginalHidePivotBarOnScroll)(receiver, selector);
}

static void YTMGlassUpdatePivotBarVisibility(id receiver, SEL selector, UIScrollView *scrollView,
                                           CGFloat offsetY, BOOL atBottom) {
    if (YTMGlassMinimizeEnabled) return;
    if (OriginalUpdatePivotBarVisibility != NULL) {
        ((void (*)(id, SEL, id, CGFloat, BOOL))OriginalUpdatePivotBarVisibility)(
            receiver, selector, scrollView, offsetY, atBottom);
    }
}

static const void *YTMGlassShortsBackdropAssociation = &YTMGlassShortsBackdropAssociation;

static void YTMGlassApplyShortsBackdrop(UIView *bar, BOOL shorts) {
    UIView *host = bar.superview;
    if (host == nil) return;
    id saved = objc_getAssociatedObject(host, YTMGlassShortsBackdropAssociation);
    if (shorts) {
        if (saved == nil) {
            objc_setAssociatedObject(host, YTMGlassShortsBackdropAssociation, host.backgroundColor ?: (id)NSNull.null,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        host.backgroundColor = UIColor.blackColor;
    } else if (saved != nil) {
        host.backgroundColor = saved == NSNull.null ? nil : saved;
        objc_setAssociatedObject(host, YTMGlassShortsBackdropAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static BOOL YTMGlassApplyPivotBarGlass(UIView *receiver, UIView *blur) {
    UIVisualEffectView *glass = objc_getAssociatedObject(receiver, YTMGlassPivotBarGlassAssociation);
    BOOL wanted = YTMGlassTabBarOwnGlass() &&
        YTMGlassLiquidGlassAvailable();
    if (!wanted) {
        YTMGlassRemoveBottom(receiver);
        if (glass != nil) {
            [glass removeFromSuperview];
            [(UIView *)objc_getAssociatedObject(receiver, YTMGlassPivotBarPillAssociation) removeFromSuperview];
            [(UIView *)objc_getAssociatedObject(receiver, YTMGlassPivotBarLensAssociation) removeFromSuperview];
            objc_setAssociatedObject(receiver, YTMGlassPivotBarLensAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(receiver, YTMGlassPivotBarPillAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(receiver, YTMGlassPivotBarGlassAssociation, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            blur.hidden = NO;
            for (UIView *view in YTMGlassPivotFadedViews(receiver).allObjects) view.alpha = 1.0;
            [YTMGlassPivotFadedViews(receiver) removeAllObjects];
        }
        return NO;
    }
    if (glass == nil) {
        glass = [[UIVisualEffectView alloc] initWithEffect:YTMGlassMakeBarGlassEffect()];
        glass.userInteractionEnabled = NO;
        // Interactive glass squashes and stretches under the finger through a flex interaction.
        // Our tabs sit beside the glass, not in it, so move that interaction to the whole bar:
        // touches on any tab then stretch the bar (glass, icons and lens together) like UIKit's.
        __weak UIVisualEffectView *weakGlass = glass;
        dispatch_async(dispatch_get_main_queue(), ^{
            UIVisualEffectView *pillGlass = weakGlass;
            UIView *bar = pillGlass.superview;
            if (bar == nil) return;
            YTMGlassSkipBarFlexGlow();
            for (id<UIInteraction> interaction in pillGlass.interactions.copy) {
                if (![NSStringFromClass([(NSObject *)interaction class]) containsString:@"Flex"]) continue;
                [pillGlass removeInteraction:interaction];
                [bar addInteraction:interaction];
            }
        });
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        glass.clipsToBounds = NO;
        objc_setAssociatedObject(receiver, YTMGlassPivotBarGlassAssociation, glass,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    blur.hidden = YES;
    NSHashTable<UIView *> *faded = YTMGlassPivotFadedViews(receiver);
    UIView *ownPill = objc_getAssociatedObject(receiver, YTMGlassPivotBarPillAssociation);
    UIView *ownLens = objc_getAssociatedObject(receiver, YTMGlassPivotBarLensAssociation);
    for (UIView *sibling in receiver.subviews) {
        if (sibling == glass || sibling == ownPill || sibling == ownLens) continue;
        if (YTMGlassViewContainsPivotItem(sibling)) {
            sibling.opaque = NO;
            sibling.backgroundColor = UIColor.clearColor;
        } else if (sibling.alpha > 0.0 && !YTMGlassViewLooksLikeScrubber(sibling, 3) &&
                   (CGRectGetHeight(sibling.frame) >= CGRectGetHeight(receiver.bounds) * 0.6 ||
                    CGRectGetHeight(sibling.frame) <= 1.5)) {
            sibling.alpha = 0.0;
            [faded addObject:sibling];
        }
    }
    receiver.backgroundColor = UIColor.clearColor;
    receiver.layer.backgroundColor = UIColor.clearColor.CGColor;
    receiver.opaque = NO;
    if (glass.superview != receiver) {
        [glass removeFromSuperview];
        [receiver insertSubview:glass atIndex:0];
    } else {
        [receiver sendSubviewToBack:glass];
    }
    // YouTube's strip along the bottom ("You're Incognito", offline, back
    // online) sits over the bar's lower part; keep the glass above it.
    CGFloat covered = 0.0;
    for (UIView *sibling in receiver.superview.subviews) {
        if (sibling.hidden || sibling.alpha < 0.01 ||
            ![NSStringFromClass(sibling.class) isEqualToString:@"YTSlimStatusBarView"]) continue;
        CGRect strip = [sibling convertRect:sibling.bounds toView:receiver];
        // Only while the strip is on screen over the bar's lower part. With
        // the watch page open both slide off screen and the glass must too.
        UIWindow *window = receiver.window;
        CGRect onScreen = window != nil ? [sibling convertRect:sibling.bounds toView:nil] : CGRectNull;
        if (window == nil || CGRectGetMinY(onScreen) >= CGRectGetHeight(window.bounds) - 1.0) continue;
        if (CGRectGetHeight(strip) > 0.0 && CGRectGetMinY(strip) > 0.0 &&
            CGRectGetMinY(strip) < CGRectGetHeight(receiver.bounds)) {
            covered = MAX(covered, CGRectGetHeight(receiver.bounds) - CGRectGetMinY(strip));
        }
    }
    CGFloat itemHeight = CGRectGetHeight(receiver.bounds) - MAX(receiver.safeAreaInsets.bottom, covered);
    CGFloat extra = 7.0;
    CGFloat glassHeight = MAX(itemHeight, 44.0) + extra * 2.0;
    CGFloat glassTop = covered > 0.0
        ? CGRectGetHeight(receiver.bounds) - covered - glassHeight - 4.0
        : MIN(0.0, CGRectGetHeight(receiver.bounds) - glassHeight - 4.0);
    if (YTMGlassTabBarCompact()) {
        // Same bottom edge, about as tall as YouTube's own glass bar.
        glassTop += 10.0;
        glassHeight -= 10.0;
    }
    BOOL expanded = [objc_getAssociatedObject(receiver, YTMGlassPivotBarExpandedAssociation) boolValue];
    NSUInteger tabs = 0;
    for (UIView *item in YTMGlassSortedPivotItems(receiver)) {
        if (!item.hidden && CGRectGetWidth(item.bounds) > 0.0) tabs += 1;
    }
    CGFloat barWidth = CGRectGetWidth(receiver.bounds);
    CGFloat margin = expanded ? 14.0 : 21.0;
    CGFloat glassWidth = barWidth - margin * 2.0;
    CGRect screen = (receiver.window.screen ?: UIScreen.mainScreen).bounds;
    CGFloat shortSide = MIN(CGRectGetWidth(screen), CGRectGetHeight(screen));
    if (shortSide > 0.0) glassWidth = MIN(glassWidth, shortSide - margin * 2.0);
    if (tabs > 0 && tabs <= 4) {
        // Grow by the same amount as a full-width bar when pressed.
        CGFloat grow = expanded ? (21.0 - 14.0) * 2.0 : 0.0;
        glassWidth = MIN(glassWidth, 86.0 * (CGFloat)tabs + 16.0 + grow);
    }
    CGRect frame = CGRectMake((barWidth - glassWidth) * 0.5, glassTop, glassWidth, glassHeight);
    UIView *current = YTMGlassSelectedPivotItem(receiver);
    BOOL darkBar = current != nil && YTMGlassShortsOnScreen(receiver);
    YTMGlassMinimizeEnabled = YTMGlassFeatureEnabled(YTMGlassMinimizeKey);
    if (receiver != YTMGlassMinimizeBar) {
        YTMGlassRestWidth = 0;
        YTMGlassRestDock = CGRectZero;
    }
    if (receiver != YTMGlassMinimizeBar) YTMGlassRemoveBottom(YTMGlassMinimizeBar);
    YTMGlassMinimizeBar = receiver;
    if (darkBar) YTMGlassRemoveBottom(receiver);
    else if (YTMGlassLastFeed) YTMGlassBindBottomEdge(YTMGlassLastFeed);
    CGFloat restingWidth = glassWidth;
    if (!expanded && tabs > 0 && fabs(YTMGlassRestWidth - restingWidth) > 0.01) {
        YTMGlassRestWidth = restingWidth;
        [YTMGlassWatch setNeedsLayout];
    }
    BOOL minimized = YTMGlassBarMinimized(receiver);
    if (minimized && (!YTMGlassMinimizeEnabled || darkBar || current == nil)) {
        objc_setAssociatedObject(receiver, YTMGlassPivotBarMinimizedAssociation, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        minimized = NO;
        YTMGlassApplyMiniAlpha(receiver, NO);
        YTMGlassRestoreMiniIcon(receiver);
        YTMGlassRemoveMiniMask(receiver);
    }
    if (!YTMGlassMinimizeEnabled || darkBar) {
        YTMGlassMinimizeProgress = 0.0;
        YTMGlassSetBarScale(receiver, 1.0, 0.0, 1.0);
    }
    CGRect fullFrame = frame;
    CGFloat circle = MIN(48.0, glassHeight);
    if (minimized) {
        frame = CGRectMake(28.0, CGRectGetMidY(frame) - circle * 0.5, circle, circle);
    }
    CGRect dock = CGRectZero;
    if (minimized) {
        CGFloat left = CGRectGetMaxX(frame) + 8.0;
        CGFloat right = CGRectGetWidth(receiver.bounds) - MAX(CGRectGetMinX(frame), receiver.safeAreaInsets.right);
        if (right - left >= 200.0)
            dock = CGRectMake(left, CGRectGetMinY(frame), right - left, CGRectGetHeight(frame));
    }
    if (!CGRectEqualToRect(dock, YTMGlassDock)) {
        if (CGRectIsEmpty(dock) || CGRectIsEmpty(YTMGlassDock) ||
            CGRectGetWidth(dock) != CGRectGetWidth(YTMGlassDock)) YTMGlassRestDock = CGRectZero;
        YTMGlassDock = dock;
        [YTMGlassWatch setNeedsLayout];
    }
    receiver.clipsToBounds = NO;
    receiver.layer.masksToBounds = NO;
    glass.frame = frame;
    glass.layer.cornerRadius = CGRectGetHeight(frame) * 0.5;
    YTMGlassUpdateMiniMask(receiver, frame);
    YTMGlassApplyShortsBackdrop(receiver, darkBar);
    UIUserInterfaceStyle style = darkBar ? UIUserInterfaceStyleDark : UIUserInterfaceStyleUnspecified;
    if (glass.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified) {
        glass.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
    }
    if (!YTMGlassStencilRendering && current != nil && receiver.overrideUserInterfaceStyle != style) {
        receiver.overrideUserInterfaceStyle = style;
        for (UIView *item in YTMGlassSortedPivotItems(receiver)) YTMGlassApplyPivotItemPresentation(item);
    }
    glass.hidden = NO;
    glass.alpha = 1.0;
    YTMGlassLayoutItemsInGlass(receiver, fullFrame);
    UIImageView *miniIcon = objc_getAssociatedObject(receiver, YTMGlassPivotBarMiniIconAssociation);
    if (miniIcon != nil && !miniIcon.hidden && current != nil) {
        miniIcon.center = minimized ? CGPointMake(CGRectGetWidth(frame) * 0.5, CGRectGetHeight(frame) * 0.5)
                                    : YTMGlassMiniIconHome(receiver, glass, current);
    }
    if (!minimized) YTMGlassUpdateGlassPill(receiver, glass);
    YTMGlassInstallGlassSlide(receiver);
    return YES;
}

static IMP OriginalSearchOptOutFrostedPivot;

static BOOL YTMGlassSearchOptOutFrostedPivot(__unused id receiver, __unused SEL selector) {
    return NO;
}

NSInteger YTMGlassFrostedTabBarMode(void) {
    id stored = [NSUserDefaults.standardUserDefaults objectForKey:@"YTMGlass.Preference.Tabs.Frosted"];
    if ([stored respondsToSelector:@selector(integerValue)]) return MAX(0, MIN(2, [stored integerValue]));
    return YTMGlassFeatureEnabled(@"YTMGlass.Preference.Tabs.FrostedHidden") ? 2 : 0;
}

static IMP OriginalFrostedPermitted;

static BOOL YTMGlassFrostedPermitted(id receiver, SEL selector) {
    NSInteger mode = YTMGlassMasterEnabled() ? YTMGlassFrostedTabBarMode() : 0;
    if (YTMGlassLiquidGlassAvailable() && YTMGlassTabBarOwnGlass()) return YES;
    if (mode == 1) return YES;
    if (mode == 2) return NO;
    return OriginalFrostedPermitted != NULL && ((BOOL (*)(id, SEL))OriginalFrostedPermitted)(receiver, selector);
}

static NSString *YTMGlassColorText(UIColor *color) {
    if (color == nil) return @"nil";
    CGFloat red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha]) return @"?";
    return [NSString stringWithFormat:@"%.2f,%.2f,%.2f,%.2f", red, green, blue, alpha];
}

static NSString *YTMGlassPivotItemColors(UIView *item) {
    if (item == nil) return @"-";
    UIImageView *icon = YTMGlassFindImageView(item);
    UILabel *label = YTMGlassFindNativeLabel(item);
    return [NSString stringWithFormat:@"%@ icon=%@ label=%@", YTMGlassPivotItemIdentifier(item) ?: @"?",
            YTMGlassColorText(icon.tintColor), YTMGlassColorText(label.textColor)];
}

static void YTMGlassLogPivotState(UIView *receiver) {
    if (receiver.window == nil || !YTMGlassDebugLogsEnabled()) return;
    UIView *selected = YTMGlassSelectedPivotItem(receiver);
    UIView *other = nil;
    for (UIView *item in YTMGlassSortedPivotItems(receiver)) {
        if (item != selected && !item.hidden) {
            other = item;
            break;
        }
    }
    UIVisualEffectView *glass = objc_getAssociatedObject(receiver, YTMGlassPivotBarGlassAssociation);
    NSString *selectedID = YTMGlassPivotItemIdentifier(selected);
    NSString *state = [NSString stringWithFormat:
        @"tab=%@ shorts=%d glass=%d glassFrame=%@ minimized=%d alpha=%.2f hidden=%d bg=%@ style=%ld trait=%ld "
        @"backdrop=%@ pill=%@ selected[%@] other[%@]",
        selectedID ?: @"none", [selectedID isEqualToString:@"FEshorts"], glass.superview == receiver,
        glass.superview == receiver ? NSStringFromCGRect(glass.frame) : @"-", YTMGlassBarMinimized(receiver),
        receiver.alpha, receiver.hidden, YTMGlassColorText(receiver.backgroundColor),
        (long)receiver.overrideUserInterfaceStyle, (long)receiver.traitCollection.userInterfaceStyle,
        YTMGlassColorText(receiver.superview.backgroundColor), YTMGlassColorText(YTMGlassPillColor()),
        YTMGlassPivotItemColors(selected), YTMGlassPivotItemColors(other)];
    static NSString *lastState;
    if ([state isEqualToString:lastState]) return;
    lastState = state;
    YTMGlassDebugLog(@"tabbar", @"%@", state);
}

static void YTMGlassApplyPivotBarBackgroundInner(UIView *receiver);

static void YTMGlassApplyPivotBarBackground(UIView *receiver) {
    YTMGlassApplyPivotBarBackgroundInner(receiver);
    YTMGlassLogPivotState(receiver);
}

static void YTMGlassApplyPivotBarBackgroundInner(UIView *receiver) {
    if (YTMGlassRefreshTabTint()) {
        for (UIView *item in YTMGlassSortedPivotItems(receiver)) {
            YTMGlassRestyleSelectedTab(item);
            YTMGlassApplyPivotItemPresentation(item);
        }
    }
    SEL blurSelector = NSSelectorFromString(@"blurView");
    UIView *blur = [receiver respondsToSelector:blurSelector]
        ? ((id (*)(id, SEL))objc_msgSend)(receiver, blurSelector)
        : nil;
    if (YTMGlassApplyPivotBarGlass(receiver, blur)) return;
    BOOL applied = [objc_getAssociatedObject(
        receiver, YTMGlassPivotBarSolidAssociation) boolValue];
    if (!YTMGlassMasterEnabled() || YTMGlassFrostedTabBarMode() != 2) {
        if (!applied) return;
        blur.hidden = NO;
        receiver.backgroundColor = UIColor.clearColor;
        receiver.opaque = NO;
        objc_setAssociatedObject(receiver, YTMGlassPivotBarSolidAssociation,
                                 nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    UIUserInterfaceStyle style = receiver.traitCollection.userInterfaceStyle;
    if (style == UIUserInterfaceStyleUnspecified) {
        style = receiver.window.traitCollection.userInterfaceStyle;
    }
    UIColor *solid = style == UIUserInterfaceStyleDark
        ? UIColor.blackColor
        : UIColor.whiteColor;
    blur.hidden = YES;
    for (UIView *sibling in receiver.subviews) {
        if (sibling != blur && [sibling isKindOfClass:UIVisualEffectView.class]) {
            sibling.hidden = YES;
        }
    }
    receiver.backgroundColor = solid;
    receiver.opaque = YES;
    objc_setAssociatedObject(receiver, YTMGlassPivotBarSolidAssociation,
                             @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void YTMGlassRefreshPivotBarsInView(UIView *view) {
    if ([NSStringFromClass(view.class) isEqualToString:@"YTPivotBarView"]) {
        YTMGlassApplyPivotBarBackground(view);
        return;
    }
    for (UIView *subview in view.subviews) {
        YTMGlassRefreshPivotBarsInView(subview);
    }
}

void YTMGlassRefreshPivotBarBackground(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (!window.hidden) YTMGlassRefreshPivotBarsInView(window);
        }
    }
}

static void YTMGlassPivotBarStyleColors(UIView *receiver, SEL selector) {
    if (OriginalPivotBarStyleColors != NULL) {
        ((void (*)(id, SEL))OriginalPivotBarStyleColors)(receiver, selector);
    }
    YTMGlassApplyPivotBarBackground(receiver);
}

static void YTMGlassPivotBarSetBackgroundStyle(UIView *receiver, SEL selector,
                                             int style) {
    if (OriginalPivotBarSetBackgroundStyle != NULL) {
        ((void (*)(id, SEL, int))OriginalPivotBarSetBackgroundStyle)(
            receiver, selector, style);
    }
    YTMGlassApplyPivotBarBackground(receiver);
}

static NSString *YTMGlassStartupTabToken(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id stored = [defaults objectForKey:@"YTMGlass.Preference.Tabs.Startup"];
    if ([stored isKindOfClass:NSString.class]) return stored;
    NSArray<NSString *> *legacy = @[@"", @"explore", @"subscriptions",
                                    @"shorts", @"library"];
    NSInteger index = [stored respondsToSelector:@selector(integerValue)]
        ? [stored integerValue] : 0;
    NSString *token = (index > 0 && index < (NSInteger)legacy.count)
        ? legacy[(NSUInteger)index] : @"";
    [defaults setObject:token forKey:@"YTMGlass.Preference.Tabs.Startup"];
    return token;
}

static NSString *YTMGlassStartupPivotIdentifier(NSString *token) {
    if (token.length == 0) return nil;
    NSDictionary<NSString *, NSString *> *known = @{
        @"home": @"FEmusic_home",
        @"explore": @"FEmusic_explore",
        @"library": @"FEmusic_library_landing"
    };
    NSString *identifier = known[token];
    if (identifier.length != 0) return identifier;
    return YTMGlassStartupIdentifiers[token];
}

static NSString *YTMGlassWantedStartupPivot(void) {
    NSString *identifier = YTMGlassStartupPivotIdentifier(YTMGlassStartupTabToken());
    if (identifier.length != 0) return identifier;
    if (YTMGlassMasterEnabled() &&
        [NSUserDefaults.standardUserDefaults boolForKey:@"YTMGlass.Preference.Tabs.Hidden.Home"] &&
        YTMGlassFirstVisiblePivot.length != 0 && ![YTMGlassFirstVisiblePivot isEqualToString:@"FEmusic_home"]) {
        return YTMGlassFirstVisiblePivot;
    }
    return nil;
}

static __weak id YTMGlassPivotBarControllerRef;

static id YTMGlassPivotControllerForView(UIView *view) {
    if (YTMGlassPivotBarControllerRef != nil) return YTMGlassPivotBarControllerRef;
    SEL lookup = NSSelectorFromString(@"pivotBarItemForIdentifier:");
    UIResponder *responder = view;
    while (responder != nil) {
        if ([responder respondsToSelector:lookup]) {
            YTMGlassPivotBarControllerRef = responder;
            return responder;
        }
        responder = responder.nextResponder;
    }
    return nil;
}

static BOOL YTMGlassNavigateToPivot(id controller, NSString *identifier) {
    if (controller == nil || identifier.length == 0) return NO;
    SEL lookup = NSSelectorFromString(@"pivotBarItemForIdentifier:");
    SEL tap = NSSelectorFromString(@"didTapItemWithRenderer:");
    if (![controller respondsToSelector:lookup] ||
        ![controller respondsToSelector:tap]) {
        return NO;
    }
    id item = ((id (*)(id, SEL, id))objc_msgSend)(controller, lookup, identifier);
    if (item == nil) return NO;
    ((void (*)(id, SEL, id))objc_msgSend)(controller, tap, item);
    return YES;
}

static BOOL YTMGlassStartupNavigated;

static void YTMGlassApplyStartupTab(UIView *receiver) {
    if (YTMGlassStartupApplied) return;
    NSString *identifier = YTMGlassWantedStartupPivot();
    if (identifier.length == 0) {
        if (YTMGlassFirstVisiblePivot.length != 0) YTMGlassStartupApplied = YES;
        return;
    }
    static NSTimeInterval firstSeen = 0.0;
    const NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
    if (firstSeen == 0.0) firstSeen = now;
    if (now - firstSeen > 8.0) {
        YTMGlassStartupApplied = YES;
        return;
    }

    id controller = YTMGlassPivotControllerForView(receiver);

    id target = controller ?: receiver;
    SEL current = NSSelectorFromString(@"selectedPivotIdentifier");
    if ([target respondsToSelector:current]) {
        id selected = ((id (*)(id, SEL))objc_msgSend)(target, current);
        // Already switched to it by tapping it below: done. Running the Home
        // workaround after a real switch breaks tab switching for good.
        if (YTMGlassStartupNavigated && [selected isKindOfClass:NSString.class] &&
            [selected caseInsensitiveCompare:identifier] == NSOrderedSame) {
            YTMGlassStartupApplied = YES;
            return;
        }
        // Home hidden: YouTube files its launch Home page under whichever tab
        // it starts on. Point it at Home first, then switch, so that tab gets
        // its own page. Only before our first switch.
        if ([selected isKindOfClass:NSString.class] && !YTMGlassStartupNavigated &&
            [NSUserDefaults.standardUserDefaults boolForKey:@"YTMGlass.Preference.Tabs.Hidden.Home"]) {
            SEL selectItem = NSSelectorFromString(@"selectItemWithPivotIdentifier:");
            SEL setSelected = NSSelectorFromString(@"setSelectedPivotIdentifier:");
            if ([controller respondsToSelector:selectItem])
                ((void (*)(id, SEL, id))objc_msgSend)(controller, selectItem, @"FEwhat_to_watch");
            if ([controller respondsToSelector:setSelected])
                ((void (*)(id, SEL, id))objc_msgSend)(controller, setSelected, @"FEwhat_to_watch");
            @try {
                [controller setValue:@"FEwhat_to_watch" forKey:@"_pivotIdentifier"];
            } @catch (__unused NSException *exception) {
            }
            YTMGlassStartupNavigated = YTMGlassNavigateToPivot(controller, identifier);
            if ([selected caseInsensitiveCompare:identifier] == NSOrderedSame || !YTMGlassStartupNavigated) {
                YTMGlassStartupApplied = YES;
            }
            return;
        }
        if ([selected isKindOfClass:NSString.class] &&
            [selected caseInsensitiveCompare:identifier] == NSOrderedSame) {
            YTMGlassStartupApplied = YES;
            return;
        }
    }

    if (YTMGlassNavigateToPivot(controller, identifier)) {
        YTMGlassStartupNavigated = YES;
        return;
    }

    SEL select = NSSelectorFromString(@"selectItemWithPivotIdentifier:");
    if ([target respondsToSelector:select]) {
        ((void (*)(id, SEL, id))objc_msgSend)(target, select, identifier);
    }
}

static void YTMGlassSetDefaultSelectedPivot(id receiver, SEL selector, id identifier) {
    NSString *wanted = YTMGlassStartupPivotIdentifier(YTMGlassStartupTabToken());
    if (wanted.length != 0 && !YTMGlassStartupApplied) {
        YTMGlassStartupNative = YES;
        identifier = wanted;
    }
    if (OriginalSetDefaultSelectedPivot != NULL) {
        ((void (*)(id, SEL, id))OriginalSetDefaultSelectedPivot)(receiver, selector,
                                                                identifier);
    }
}

static void YTMGlassScheduleStartupTab(id controller) {
    if (YTMGlassStartupApplied) return;
    if (YTMGlassWantedStartupPivot().length == 0 && YTMGlassFirstVisiblePivot.length != 0) {
        YTMGlassStartupApplied = YES;
        return;
    }
    static BOOL scheduled = NO;
    if (scheduled) return;
    scheduled = YES;
    const double delay = YTMGlassStartupNative ? 0.0 : 0.35;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        scheduled = NO;
        SEL pivotView = NSSelectorFromString(@"pivotBarView");
        UIView *view = [controller respondsToSelector:pivotView]
            ? ((id (*)(id, SEL))objc_msgSend)(controller, pivotView)
            : nil;
        YTMGlassApplyStartupTab(view);
        if (!YTMGlassStartupApplied) YTMGlassScheduleStartupTab(controller);
    });
}

static void YTMGlassPivotControllerAppear(id receiver, SEL selector, BOOL animated) {
    if (OriginalPivotControllerAppear != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalPivotControllerAppear)(receiver, selector,
                                                                animated);
    }
    YTMGlassPivotBarControllerRef = receiver;
    YTMGlassScheduleStartupTab(receiver);
}

static void YTMGlassPivotBarLayout(UIView *receiver, SEL selector) {
    if (OriginalPivotBarLayout != NULL) {
        ((void (*)(id, SEL))OriginalPivotBarLayout)(receiver, selector);
    }
    YTMGlassHideCreateViews(receiver);
    YTMGlassApplyPivotBarBackground(receiver);
}

static void YTMGlassPivotItemLayout(UIView *receiver, SEL selector) {
    if (OriginalPivotItemLayout != NULL) {
        ((void (*)(id, SEL))OriginalPivotItemLayout)(receiver, selector);
    }
    YTMGlassApplyPivotItemPresentation(receiver);
}


void YTMGlassDuoTabsSelectionChanged(UIView *item);

static void YTMGlassPivotItemSetSelected(UIView *receiver,
                                       SEL selector,
                                       BOOL selected) {
    BOOL wasSelected = [objc_getAssociatedObject(receiver, YTMGlassTabSelectedAssociation) boolValue];
    // Mid-drag the lens draws every tab but the one under it unselected. YouTube re-selecting a
    // tab then (a page it switched to finishing its load) is noted but drawn once the drag ends.
    BOOL draggedOut = [objc_getAssociatedObject(receiver, YTMGlassTabDragOutAssociation) boolValue];
    BOOL drawn = selected && !(draggedOut && !YTMGlassStencilRendering);
    if (selected && !drawn) YTMGlassDebugLog(@"tabbar", @"held selection mid-drag");
    if (OriginalPivotItemSetSelected != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalPivotItemSetSelected)(
            receiver, selector, drawn
        );
    }
    objc_setAssociatedObject(receiver,
                             YTMGlassTabSelectedAssociation,
                             @(selected),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassApplyPivotItemPresentation(receiver);
    YTMGlassDuoTabsSelectionChanged(receiver);
    if (YTMGlassStencilRendering) return;
    if (selected) {
        UIView *bar = receiver.superview;
        while (bar != nil && ![NSStringFromClass(bar.class) isEqualToString:@"YTPivotBarView"]) {
            bar = bar.superview;
        }
        if (!wasSelected) YTMGlassSetBarMinimized(bar, NO);
        [bar setNeedsLayout];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMGlassApplyPivotItemPresentation(receiver);
    });
}

static void YTMGlassPivotItemTraitChanged(UIView *receiver,
                                        SEL selector,
                                        UITraitCollection *previous) {
    if (OriginalPivotItemTraitChanged != NULL) {
        ((void (*)(id, SEL, id))OriginalPivotItemTraitChanged)(
            receiver, selector, previous
        );
    }
    YTMGlassApplyPivotItemPresentation(receiver);
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMGlassApplyPivotItemPresentation(receiver);
    });
}

// The glass sits above YouTube's bottom strip (incognito, offline, sleep
// timer), so lay it out again when the strip comes or goes, or the bar moves.
static IMP OriginalSlimStatusLayout;
static IMP OriginalSlimStatusMoveToWindow;
static IMP OriginalPivotSetFrame;
static IMP OriginalPivotSetCenter;

static void YTMGlassRelayoutPivotBesideStrip(UIView *strip) {
    Class bar = NSClassFromString(@"YTPivotBarView");
    for (UIView *sibling in strip.superview.subviews) {
        if (bar != Nil && [sibling isKindOfClass:bar]) [sibling setNeedsLayout];
    }
}

static BOOL YTMGlassHasStripBeside(UIView *bar) {
    for (UIView *sibling in bar.superview.subviews) {
        if ([NSStringFromClass(sibling.class) isEqualToString:@"YTSlimStatusBarView"]) return YES;
    }
    return NO;
}

static void YTMGlassSlimStatusLayout(UIView *receiver, SEL selector) {
    if (OriginalSlimStatusLayout != NULL) ((void (*)(id, SEL))OriginalSlimStatusLayout)(receiver, selector);
    YTMGlassRelayoutPivotBesideStrip(receiver);
}

static void YTMGlassSlimStatusMoveToWindow(UIView *receiver, SEL selector) {
    if (OriginalSlimStatusMoveToWindow != NULL) ((void (*)(id, SEL))OriginalSlimStatusMoveToWindow)(receiver, selector);
    YTMGlassRelayoutPivotBesideStrip(receiver);
}

static void YTMGlassPivotSetFrame(UIView *receiver, SEL selector, CGRect frame) {
    BOOL moved = !CGRectEqualToRect(receiver.frame, frame);
    ((void (*)(id, SEL, CGRect))OriginalPivotSetFrame)(receiver, selector, frame);
    if (moved && YTMGlassHasStripBeside(receiver)) [receiver setNeedsLayout];
}

static void YTMGlassPivotSetCenter(UIView *receiver, SEL selector, CGPoint center) {
    BOOL moved = !CGPointEqualToPoint(receiver.center, center);
    ((void (*)(id, SEL, CGPoint))OriginalPivotSetCenter)(receiver, selector, center);
    if (moved && YTMGlassHasStripBeside(receiver)) [receiver setNeedsLayout];
}


// The red dot on tabs with new content (like Subscriptions).
static IMP OriginalTabDotLayout;
static IMP OriginalTabDotSetHidden;

static BOOL YTMGlassTabDotsHidden(void) {
    return YTMGlassFeatureEnabled(@"YTMGlass.Preference.Tabs.DotsHidden");
}

static void YTMGlassTabDotSetHidden(UIView *receiver, SEL selector, BOOL hidden) {
    if (OriginalTabDotSetHidden != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalTabDotSetHidden)(receiver, selector,
                                                           hidden || YTMGlassTabDotsHidden());
    }
}

static void YTMGlassTabDotLayout(UIView *receiver, SEL selector) {
    if (OriginalTabDotLayout != NULL) ((void (*)(id, SEL))OriginalTabDotLayout)(receiver, selector);
    if (YTMGlassTabDotsHidden() && !receiver.hidden) receiver.hidden = YES;
}

void YTMGlassInstallTabBarHooks(void) {
    YTMGlassInstallInstanceHook(@"YTAppReelWatchRootViewController", @"viewWillAppear:",
                              (IMP)YTMGlassReelRootWillAppear, &OriginalReelRootWillAppear);
    YTMGlassInstallInstanceHook(@"YTAppReelWatchRootViewController", @"viewDidDisappear:",
                              (IMP)YTMGlassReelRootDidDisappear, &OriginalReelRootDidDisappear);
    YTMGlassInstallInstanceHook(@"YTSlimStatusBarView", @"layoutSubviews",
                              (IMP)YTMGlassSlimStatusLayout, &OriginalSlimStatusLayout);
    YTMGlassInstallInstanceHook(@"YTSlimStatusBarView", @"didMoveToWindow",
                              (IMP)YTMGlassSlimStatusMoveToWindow, &OriginalSlimStatusMoveToWindow);
    YTMGlassInstallInstanceHook(@"YTPivotBarView", @"setFrame:",
                              (IMP)YTMGlassPivotSetFrame, &OriginalPivotSetFrame);
    YTMGlassInstallInstanceHook(@"YTPivotBarView", @"setCenter:",
                              (IMP)YTMGlassPivotSetCenter, &OriginalPivotSetCenter);
    YTMGlassRefreshTabTint();
    YTMGlassInstallClassHook(@"YTFloatingBarExperiment",
                           @"isIconsOnly",
                           (IMP)YTMGlassIsIconsOnly,
                           &OriginalIsIconsOnly);
    YTMGlassInstallInstanceHook(@"YTPivotBarItemView",
                              @"iconTintColorSelected",
                              (IMP)YTMGlassIconTintSelected,
                              &OriginalIconTintSelected);
    YTMGlassInstallInstanceHook(@"UILabel",
                              @"setTextColor:",
                              (IMP)YTMGlassPivotLabelSetTextColor,
                              &OriginalPivotLabelSetTextColor);
    YTMGlassInstallInstanceHook(@"UILabel",
                              @"setHidden:",
                              (IMP)YTMGlassPivotLabelSetHidden,
                              &OriginalPivotLabelSetHidden);
    YTMGlassInstallInstanceHook(@"UILabel",
                              @"setAlpha:",
                              (IMP)YTMGlassPivotLabelSetAlpha,
                              &OriginalPivotLabelSetAlpha);
    YTMGlassInstallInstanceHook(@"YTQTMButton",
                              @"layoutSubviews",
                              (IMP)YTMGlassPivotButtonLayout,
                              &OriginalPivotButtonLayout);
    YTMGlassInstallInstanceHook(@"YTPivotBarView",
                              @"setRenderer:",
                              (IMP)YTMGlassSetPivotRenderer,
                              &OriginalSetPivotRenderer);
    Method floatingSetter = class_getInstanceMethod(NSClassFromString(@"YTFloatingPivotBarView"),
                                                    @selector(setRenderer:));
    const char *floatingTypes = floatingSetter != NULL ? method_getTypeEncoding(floatingSetter) : NULL;
    BOOL floatingHooked = floatingTypes != NULL && strncmp(floatingTypes, "v24@0:8@16", 10) == 0 &&
        YTMGlassInstallInstanceHook(@"YTFloatingPivotBarView", @"setRenderer:",
                                  (IMP)YTMGlassSetPivotRenderer, &OriginalSetFloatingPivotRenderer);
    YTMGlassDownloadLog(@"tabbar", @"floating bar hook=%d types=%s", floatingHooked, floatingTypes ?: "-");
    YTMGlassInstallInstanceHook(@"YTPivotBarItemView",
                              @"layoutSubviews",
                              (IMP)YTMGlassPivotItemLayout,
                              &OriginalPivotItemLayout);
    YTMGlassInstallInstanceHook(@"YTPivotBarItemView",
                              @"setSelected:",
                              (IMP)YTMGlassPivotItemSetSelected,
                              &OriginalPivotItemSetSelected);
    YTMGlassInstallInstanceHook(@"YTPivotBarIndicatorView", @"layoutSubviews",
                              (IMP)YTMGlassTabDotLayout, &OriginalTabDotLayout);
    YTMGlassInstallInstanceHook(@"YTPivotBarIndicatorView", @"setHidden:",
                              (IMP)YTMGlassTabDotSetHidden, &OriginalTabDotSetHidden);
    YTMGlassInstallInstanceHook(@"YTPivotBarItemView",
                              @"traitCollectionDidChange:",
                              (IMP)YTMGlassPivotItemTraitChanged,
                              &OriginalPivotItemTraitChanged);
    YTMGlassInstallInstanceHook(@"YTPivotBarView",
                              @"layoutSubviews",
                              (IMP)YTMGlassPivotBarLayout,
                              &OriginalPivotBarLayout);
    YTMGlassInstallInstanceHook(@"YTPivotBarView",
                              @"pointInside:withEvent:",
                              (IMP)YTMGlassPivotBarPointInside,
                              &OriginalPivotBarPointInside);
    if (YTMGlassTabBarOwnGlass() && YTMGlassLiquidGlassAvailable()) {
        YTMGlassInstallInstanceHook(@"UIScrollView",
                                  @"setContentOffset:",
                                  (IMP)YTMGlassScrollSetContentOffset,
                                  &OriginalScrollSetContentOffset);
        YTMGlassInstallInstanceHook(@"YTScrollableNavigationController",
                                  @"hidePivotBarOnScroll",
                                  (IMP)YTMGlassHidePivotBarOnScroll,
                                  &OriginalHidePivotBarOnScroll);
        YTMGlassInstallInstanceHook(@"YTScrollableNavigationController",
                                  @"updatePivotBarVisibilityForScrollView:contentOffsetY:isAtBottom:",
                                  (IMP)YTMGlassUpdatePivotBarVisibility,
                                  &OriginalUpdatePivotBarVisibility);
        YTMGlassInstallInstanceHook(@"YTSearchResultsViewController",
                                  @"optOutOfFrostedPivotBar",
                                  (IMP)YTMGlassSearchOptOutFrostedPivot,
                                  &OriginalSearchOptOutFrostedPivot);
    }
    YTMGlassInstallInstanceHook(@"YTPivotBarViewController",
                              @"isFrostedPivotBarPermitted",
                              (IMP)YTMGlassFrostedPermitted,
                              &OriginalFrostedPermitted);
    YTMGlassInstallInstanceHook(@"YTPivotBarView",
                              @"hitTest:withEvent:",
                              (IMP)YTMGlassPivotBarHitTest,
                              &OriginalPivotBarHitTest);
    YTMGlassInstallInstanceHook(@"YTPivotBarViewController",
                              @"viewDidAppear:",
                              (IMP)YTMGlassPivotControllerAppear,
                              &OriginalPivotControllerAppear);
    YTMGlassInstallInstanceHook(@"YTAppPivotBarController",
                              @"setDefaultSelectedPivotIdentifier:",
                              (IMP)YTMGlassSetDefaultSelectedPivot,
                              &OriginalSetDefaultSelectedPivot);
    YTMGlassInstallInstanceHook(@"YTPivotBarView",
                              @"styleBackgroundColors",
                              (IMP)YTMGlassPivotBarStyleColors,
                              &OriginalPivotBarStyleColors);
    YTMGlassInstallInstanceHook(@"YTPivotBarView",
                              @"setBackgroundStyle:",
                              (IMP)YTMGlassPivotBarSetBackgroundStyle,
                              &OriginalPivotBarSetBackgroundStyle);
    YTMGlassInstallInstanceHook(@"YTAppViewController",
                              @"viewDidLoad",
                              (IMP)YTMGlassAppViewDidLoad,
                              &OriginalAppViewDidLoad);
    YTMGlassInstallInstanceHook(@"YTBrowseViewController",
                              @"viewDidLoad",
                              (IMP)YTMGlassBrowseViewDidLoad,
                              &OriginalBrowseViewDidLoad);
    YTMGlassInstallInstanceHook(@"YTBrowseResponseViewController",
                              @"viewDidLoad",
                              (IMP)YTMGlassBrowseResponseViewDidLoad,
                              &OriginalBrowseResponseViewDidLoad);
    YTMGlassInstallInstanceHook(@"YTWrapperFlatViewController",
                              @"viewDidLoad",
                              (IMP)YTMGlassWrapperViewDidLoad,
                              &OriginalWrapperViewDidLoad);
}
