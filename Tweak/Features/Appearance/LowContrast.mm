#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Low Contrast: in dark mode, Music's bright text and icons are toned down,
// either dimmed toward gray or swapped for a color you pick. Covers the color
// palette (top bar, menus, player, settings), the feed's text and its icons.
// Pure white is left alone (text over thumbnails and video), except in Shorts:
// the Shorts player and the Shorts shelf are nearly all white text and icons.

static NSString * const YTMGlassLowContrastModeKey = @"YTMGlass.Preference.Appearance.LowContrastMode";
static NSString * const YTMGlassLowContrastLevelKey = @"YTMGlass.Preference.Appearance.LowContrastLevel";
static NSString * const YTMGlassLowContrastColorKey = @"YTMGlass.Preference.Appearance.LowContrastColor";

static NSMutableDictionary<NSString *, NSValue *> *YTMGlassLowContrastOriginals;
static IMP OriginalTextNodeSetAttributedText;
static IMP OriginalImageNodeSetTintColor;
static IMP OriginalPivotBarMoveToWindow;
static IMP OriginalTextNodeEnterVisible;
static IMP OriginalImageNodeEnterVisible;
static const void *YTMGlassShortsNodeKey = &YTMGlassShortsNodeKey;
// Whether the app is in dark mode, kept up to date from the palette colors as
// they resolve (on the main thread), for colors resolved without a trait.
static BOOL YTMGlassLowContrastDark;

// The tab bar keeps full contrast: dimmed tabs on glass over a bright thumbnail
// get hard to read. A custom trait (iOS 17) on the bar tells the colors inside it.
// Runtime calls throughout: the CI SDK predates the trait APIs.
@interface YTMGlassFullContrastTrait : NSObject
@end

@implementation YTMGlassFullContrastTrait
+ (id)defaultValue { return nil; }
+ (NSString *)name { return @"YTMGlassFullContrast"; }
+ (NSString *)identifier { return @"com.ytmglass.trait.fullContrast"; }
@end

static BOOL YTMGlassFullContrastTraitReady(void) {
    static BOOL ready;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Protocol *definition = objc_getProtocol("UIObjectTraitDefinition");
        if (definition == NULL) return;
        class_addProtocol(YTMGlassFullContrastTrait.class, definition);
        ready = [UITraitCollection instancesRespondToSelector:NSSelectorFromString(@"objectForTrait:")];
    });
    return ready;
}

static BOOL YTMGlassWantsFullContrast(UITraitCollection *traits) {
    if (!YTMGlassFullContrastTraitReady() || traits == nil) return NO;
    return ((id (*)(id, SEL, Class))objc_msgSend)(traits, NSSelectorFromString(@"objectForTrait:"),
                                                  YTMGlassFullContrastTrait.class) != nil;
}

static void YTMGlassPivotBarMoveToWindow(UIView *receiver, SEL selector) {
    ((void (*)(id, SEL))OriginalPivotBarMoveToWindow)(receiver, selector);
    SEL overridesGetter = NSSelectorFromString(@"traitOverrides");
    if (!YTMGlassFullContrastTraitReady() || ![receiver respondsToSelector:overridesGetter]) return;
    id overrides = ((id (*)(id, SEL))objc_msgSend)(receiver, overridesGetter);
    SEL setter = NSSelectorFromString(@"setObject:forTrait:");
    if ([overrides respondsToSelector:setter]) {
        ((void (*)(id, SEL, id, Class))objc_msgSend)(overrides, setter, @YES, YTMGlassFullContrastTrait.class);
    }
}

// 0 off, 1 gray, 2 custom color.
static NSInteger YTMGlassLowContrastMode(void) {
    if (!YTMGlassMasterEnabled()) return 0;
    NSInteger mode = [YTMGlassPreferenceObject(YTMGlassLowContrastModeKey) integerValue];
    return mode >= 0 && mode <= 2 ? mode : 0;
}

// The gray YouTube's primary text becomes, by intensity (the same levels as
// YTLowContrastMode): Default, Slightly Darker, Darker, Softer, Almost White.
static CGFloat YTMGlassLowContrastGray(void) {
    static const CGFloat levels[] = {0.68, 0.62, 0.56, 0.74, 0.80};
    NSInteger level = [YTMGlassPreferenceObject(YTMGlassLowContrastLevelKey) integerValue];
    return levels[level >= 0 && level <= 4 ? level : 0];
}

static UIColor *YTMGlassLowContrastCustomColor(void) {
    static NSString *cachedValue;
    static UIColor *cachedColor;
    id stored = YTMGlassPreferenceObject(YTMGlassLowContrastColorKey);
    NSString *value = [stored isKindOfClass:NSString.class] ? stored : @"#8F8F8F";
    if ([value isEqualToString:cachedValue]) return cachedColor;
    NSString *hex = [[value stringByReplacingOccurrencesOfString:@"#" withString:@""] uppercaseString];
    unsigned int rgb = 0x8F8F8F;
    if (hex.length == 6) [[NSScanner scannerWithString:hex] scanHexInt:&rgb];
    cachedValue = value;
    cachedColor = [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0 green:((rgb >> 8) & 0xFF) / 255.0
                                   blue:(rgb & 0xFF) / 255.0 alpha:1.0];
    return cachedColor;
}

// Bright, unsaturated colors: light gray up to YouTube's off-white, and pure
// white only where asked (the palette's own text colors).
static BOOL YTMGlassIsSoftenable(CGFloat red, CGFloat green, CGFloat blue, BOOL allowWhite) {
    CGFloat high = MAX(red, MAX(green, blue)), low = MIN(red, MIN(green, blue));
    if (high < 0.55 || high - low > 0.12) return NO;
    return allowWhite || high <= 0.99;
}

// The toned-down version of a resolved color, or nil to keep it.
static UIColor *YTMGlassSoftened(UIColor *resolved, UITraitCollection *traits, BOOL allowWhite) {
    NSInteger mode = YTMGlassLowContrastMode();
    if (mode == 0 || YTMGlassWantsFullContrast(traits)) return nil;
    BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleUnspecified
        ? YTMGlassLowContrastDark : traits.userInterfaceStyle == UIUserInterfaceStyleDark;
    if (!dark) return nil;
    CGFloat red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0;
    if (![resolved getRed:&red green:&green blue:&blue alpha:&alpha] ||
        !YTMGlassIsSoftenable(red, green, blue, allowWhite)) return nil;
    if (mode == 2) {
        // The picked color for primary text; dimmer grays get a matching shade of it.
        CGFloat scale = MIN(1.0, MAX(red, MAX(green, blue)) / 0.94);
        CGFloat r = 0.0, g = 0.0, b = 0.0, a = 0.0;
        [YTMGlassLowContrastCustomColor() getRed:&r green:&g blue:&b alpha:&a];
        return [UIColor colorWithRed:r * scale green:g * scale blue:b * scale alpha:alpha];
    }
    // Primary text (YouTube's off-white) lands on the chosen gray; dimmer text keeps its ratio.
    CGFloat keep = MIN(1.0, YTMGlassLowContrastGray() / 0.94);
    return [UIColor colorWithRed:red * keep green:green * keep blue:blue * keep alpha:alpha];
}

// A color that tones itself down only while dark and enabled, so a theme or
// setting change doesn't leave anything stuck.
static UIColor *YTMGlassSoftenable(UIColor *base, BOOL allowWhite) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        if (traits.userInterfaceStyle != UIUserInterfaceStyleUnspecified) {
            YTMGlassLowContrastDark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        }
        UIColor *resolved = [base resolvedColorWithTraitCollection:traits];
        return YTMGlassSoftened(resolved, traits, allowWhite) ?: resolved;
    }];
}

static UIColor *YTMGlassLowContrastColor(id receiver, SEL selector) {
    // Originals are kept per class; look up the receiver's class or the nearest hooked superclass.
    NSValue *stored = nil;
    BOOL classMethod = object_isClass(receiver);
    for (Class cls = classMethod ? (Class)receiver : object_getClass(receiver); cls != Nil && stored == nil;
         cls = class_getSuperclass(cls)) {
        stored = YTMGlassLowContrastOriginals[[NSString stringWithFormat:@"%@%@.%@", classMethod ? @"+" : @"-",
                                             NSStringFromClass(cls), NSStringFromSelector(selector)]];
    }
    IMP original = NULL;
    [stored getValue:&original];
    UIColor *base = original == NULL ? nil : ((id (*)(id, SEL))original)(receiver, selector);
    if (base == nil || YTMGlassLowContrastMode() == 0) return base;
    return YTMGlassSoftenable(base, YES);
}

// YouTube's feed and most pages draw text with Texture text nodes, whose colors
// come in the attributed string.
static NSAttributedString *YTMGlassLowContrastText(NSAttributedString *text, BOOL allowWhite) {
    if (text.length == 0 || YTMGlassLowContrastMode() == 0) return text;
    __block NSMutableAttributedString *copy = nil;
    [text enumerateAttribute:NSForegroundColorAttributeName inRange:NSMakeRange(0, text.length) options:0
                  usingBlock:^(UIColor *color, NSRange range, __unused BOOL *stop) {
        CGFloat red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0;
        if (![color isKindOfClass:UIColor.class] || ![color getRed:&red green:&green blue:&blue alpha:&alpha] ||
            !YTMGlassIsSoftenable(red, green, blue, allowWhite)) return;
        if (copy == nil) copy = [text mutableCopy];
        [copy addAttribute:NSForegroundColorAttributeName value:YTMGlassSoftenable(color, allowWhite) range:range];
    }];
    return copy ?: text;
}

static BOOL YTMGlassIsShortsNode(id node) {
    return [objc_getAssociatedObject(node, YTMGlassShortsNodeKey) boolValue];
}

// Whether a node on screen sits in the Shorts player or a Shorts shelf item. Most of
// Shorts' nodes are layer-backed, so walk up to the first node with a view, then up the views.
static BOOL YTMGlassNodeInShorts(id node) {
    SEL supernodeSelector = NSSelectorFromString(@"supernode");
    SEL loadedSelector = NSSelectorFromString(@"isNodeLoaded");
    SEL layerBackedSelector = NSSelectorFromString(@"isLayerBacked");
    UIView *view = nil;
    for (id current = node; current != nil && view == nil;
         current = [current respondsToSelector:supernodeSelector] ? ((id (*)(id, SEL))objc_msgSend)(current, supernodeSelector) : nil) {
        if ([current respondsToSelector:loadedSelector] && ((BOOL (*)(id, SEL))objc_msgSend)(current, loadedSelector) &&
            [current respondsToSelector:layerBackedSelector] && !((BOOL (*)(id, SEL))objc_msgSend)(current, layerBackedSelector)) {
            view = [current valueForKey:@"view"];
        }
    }
    for (; view != nil; view = view.superview) {
        NSString *name = NSStringFromClass(view.class);
        if ([name hasPrefix:@"YTReel"] || [name hasPrefix:@"YTShorts"] ||
            [view.accessibilityIdentifier hasPrefix:@"short-item"]) return YES;
    }
    return NO;
}

static void YTMGlassTextNodeSetAttributedText(id receiver, SEL selector, NSAttributedString *text) {
    ((void (*)(id, SEL, id))OriginalTextNodeSetAttributedText)(receiver, selector,
        YTMGlassLowContrastText(text, YTMGlassIsShortsNode(receiver)));
}

// Text is usually set before the node is on screen, so Shorts is only known here.
static void YTMGlassTextNodeEnterVisible(id receiver, SEL selector) {
    ((void (*)(id, SEL))OriginalTextNodeEnterVisible)(receiver, selector);
    if (YTMGlassLowContrastMode() == 0 || YTMGlassIsShortsNode(receiver) || !YTMGlassNodeInShorts(receiver)) return;
    objc_setAssociatedObject(receiver, YTMGlassShortsNodeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SEL getter = NSSelectorFromString(@"attributedText");
    NSAttributedString *text = [receiver respondsToSelector:getter] ? ((id (*)(id, SEL))objc_msgSend)(receiver, getter) : nil;
    if (text.length != 0) YTMGlassTextNodeSetAttributedText(receiver, NSSelectorFromString(@"setAttributedText:"), text);
}

// The feed's icons (like, comment, save, more) are tinted image nodes.
static void YTMGlassImageNodeSetTintColor(id receiver, SEL selector, UIColor *color) {
    CGFloat red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0;
    if (YTMGlassLowContrastMode() != 0 && [color isKindOfClass:UIColor.class] &&
        [color getRed:&red green:&green blue:&blue alpha:&alpha] &&
        YTMGlassIsSoftenable(red, green, blue, YTMGlassIsShortsNode(receiver))) {
        color = YTMGlassSoftenable(color, YTMGlassIsShortsNode(receiver));
    }
    ((void (*)(id, SEL, id))OriginalImageNodeSetTintColor)(receiver, selector, color);
}

static void YTMGlassImageNodeEnterVisible(id receiver, SEL selector) {
    ((void (*)(id, SEL))OriginalImageNodeEnterVisible)(receiver, selector);
    if (YTMGlassLowContrastMode() == 0 || YTMGlassIsShortsNode(receiver) || !YTMGlassNodeInShorts(receiver)) return;
    objc_setAssociatedObject(receiver, YTMGlassShortsNodeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SEL getter = NSSelectorFromString(@"tintColor");
    UIColor *tint = [receiver respondsToSelector:getter] ? ((id (*)(id, SEL))objc_msgSend)(receiver, getter) : nil;
    if (tint != nil) YTMGlassImageNodeSetTintColor(receiver, NSSelectorFromString(@"setTintColor:"), tint);
}

void YTMGlassInstallLowContrastHooks(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        YTMGlassLowContrastOriginals = [NSMutableDictionary dictionary];
        YTMGlassLowContrastDark = UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
        YTMGlassInstallInstanceHook(@"YTPivotBarView", @"didMoveToWindow",
                                  (IMP)YTMGlassPivotBarMoveToWindow, &OriginalPivotBarMoveToWindow);
        YTMGlassInstallInstanceHook(@"ASTextNode", @"setAttributedText:",
                                  (IMP)YTMGlassTextNodeSetAttributedText, &OriginalTextNodeSetAttributedText);
        YTMGlassInstallInstanceHook(@"ASImageNode", @"setTintColor:",
                                  (IMP)YTMGlassImageNodeSetTintColor, &OriginalImageNodeSetTintColor);
        YTMGlassInstallInstanceHook(@"ASTextNode", @"didEnterVisibleState",
                                  (IMP)YTMGlassTextNodeEnterVisible, &OriginalTextNodeEnterVisible);
        YTMGlassInstallInstanceHook(@"ASImageNode", @"didEnterVisibleState",
                                  (IMP)YTMGlassImageNodeEnterVisible, &OriginalImageNodeEnterVisible);
        void (^hook)(NSString *, NSString *, BOOL) = ^(NSString *className, NSString *name, BOOL classMethod) {
            IMP original = NULL;
            BOOL installed = classMethod
                ? YTMGlassInstallClassHook(className, name, (IMP)YTMGlassLowContrastColor, &original)
                : YTMGlassInstallInstanceHook(className, name, (IMP)YTMGlassLowContrastColor, &original);
            if (!installed || original == NULL) return;
            YTMGlassLowContrastOriginals[[NSString stringWithFormat:@"%@%@.%@", classMethod ? @"+" : @"-", className, name]] =
                [NSValue value:&original withObjCType:@encode(IMP)];
        };
        for (NSString *name in @[@"textPrimary", @"textSecondary",
                                 @"iconActive", @"iconActiveOther", @"iconInactive",
                                 @"overlayTextPrimary", @"overlayTextSecondary",
                                 @"overlayIconActiveOther", @"overlayIconInactive"]) {
            hook(@"YTCommonColorPalette", name, NO);
        }
        // The newer token palette, used by YouTube's newer UI (the feed's buttons among it).
        for (NSString *name in @[@"textPrimary", @"textSecondary", @"overlayTextPrimary", @"overlayTextSecondary"]) {
            hook(@"YTTokensColorPalette", name, NO);
        }
        // YouTube's fixed white and light gray colors, used by many icons.
        for (NSString *name in @[@"white1", @"white2", @"white3", @"white4", @"white5", @"grey1", @"grey2"]) {
            hook(@"YTColor", name, YES);
        }
    });
}
