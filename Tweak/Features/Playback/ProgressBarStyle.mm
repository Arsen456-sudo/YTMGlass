#import "../Downloads/DownloadLog.h"
#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString * const YTMGlassProgressStyleKey = @"YTMGlass.Preference.Progress.Style";
static NSString * const YTMGlassProgressMainColorKey = @"YTMGlass.Preference.Progress.MainColor";
static NSString * const YTMGlassProgressGradientColorKey = @"YTMGlass.Preference.Progress.HighlightColor";
static NSString * const YTMGlassProgressScrubberColorKey = @"YTMGlass.Preference.Progress.ScrubberColor";

static IMP OriginalDecorationViewColor;
static IMP OriginalDecorationControllerColor;
static IMP OriginalContainerQuietColor;
static IMP OriginalScrubberDotColorV1;
static IMP OriginalScrubberDotColorV2;
static IMP OriginalSetScrubberDotColor;
static IMP OriginalSetScrubberDotColorV1;
static IMP OriginalSetScrubberDotColorV2;

static UIColor *YTMGlassProgressColorFromHex(NSString *hex, UIColor *fallback) {
    if (![hex isKindOfClass:NSString.class]) return fallback;
    NSString *value = [[hex stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet]
        stringByReplacingOccurrencesOfString:@"#" withString:@""];
    if (value.length != 6) return fallback;
    unsigned int rgb = 0;
    if (![[NSScanner scannerWithString:value] scanHexInt:&rgb]) return fallback;
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:1.0];
}

static NSInteger YTMGlassStyleCache = -1;
static NSMutableDictionary<NSString *, UIColor *> *YTMGlassPatternCache = nil;
static NSMutableDictionary<NSString *, UIImage *> *YTMGlassStripCache = nil;
static NSMutableDictionary<NSString *, UIColor *> *YTMGlassColorCache = nil;
static NSUInteger YTMGlassProgressGeneration = 0;
static NSUInteger YTMGlassCachedGeneration = NSUIntegerMax;

static void YTMGlassRelayoutBars(UIView *view, NSUInteger depth) {
    if (view == nil || depth > 14) return;
    NSString *name = NSStringFromClass(view.class);
    if ([name containsString:@"PlayerBar"] ||
        [name containsString:@"MiniplayerProgressBar"] ||
        [name isEqualToString:@"YTBrandGradientView"] ||
        [name isEqualToString:@"YTGridVideoCell"]) {
        [view setNeedsLayout];
        [view setNeedsDisplay];
    }
    for (UIView *subview in view.subviews) {
        YTMGlassRelayoutBars(subview, depth + 1);
    }
}

static void YTMGlassProgressSyncGeneration(void) {
    static dispatch_once_t observerToken;
    dispatch_once(&observerToken, ^{
        [NSNotificationCenter.defaultCenter
            addObserverForName:YTMGlassPreferencesDidChangeNotification
                        object:nil
                         queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *note) {
            NSString *key = note.userInfo[@"key"];
            if (![key hasPrefix:@"YTMGlass.Preference.Progress."]) return;
            YTMGlassProgressGeneration++;
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if (![scene isKindOfClass:UIWindowScene.class]) continue;
                for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                    YTMGlassRelayoutBars(window, 0);
                }
            }
        }];
    });
    if (YTMGlassCachedGeneration == YTMGlassProgressGeneration) return;
    YTMGlassCachedGeneration = YTMGlassProgressGeneration;
    YTMGlassStyleCache = -1;
    YTMGlassColorCache = nil;
    YTMGlassPatternCache = nil;
    YTMGlassStripCache = nil;
}

static NSInteger YTMGlassProgressStyle(void) {
    YTMGlassProgressSyncGeneration();
    if (YTMGlassStyleCache >= 0) return YTMGlassStyleCache;
    id value = YTMGlassPreferenceObject(YTMGlassProgressStyleKey);
    YTMGlassStyleCache =
        [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : 0;
    return YTMGlassStyleCache;
}

static UIColor *YTMGlassStoredColor(NSString *key, UIColor *fallback) {
    YTMGlassProgressSyncGeneration();
    UIColor *hit = YTMGlassColorCache[key];
    if (hit != nil) return hit;
    UIColor *value = YTMGlassProgressColorFromHex(YTMGlassPreferenceObject(key), fallback);
    if (YTMGlassColorCache == nil) YTMGlassColorCache = [NSMutableDictionary dictionary];
    if (value != nil) YTMGlassColorCache[key] = value;
    return value;
}

static UIColor *YTMGlassMainColor(void) {
    return YTMGlassStoredColor(YTMGlassProgressMainColorKey, UIColor.systemRedColor);
}

static UIColor *YTMGlassPlayedColor(void) {
    UIColor *main = YTMGlassMainColor();
    if (YTMGlassProgressStyle() != 2) return main;
    UIColor *highlight = YTMGlassStoredColor(YTMGlassProgressGradientColorKey, main);
    static UIImage *cached = nil;
    static NSString *cachedKey = nil;
    NSString *key = [NSString stringWithFormat:@"%@|%@", main, highlight];
    if (cached == nil || ![key isEqualToString:cachedKey]) {
        CGSize size = CGSizeMake(CGRectGetWidth(UIScreen.mainScreen.bounds), 6.0);
        UIGraphicsImageRenderer *renderer =
            [[UIGraphicsImageRenderer alloc] initWithSize:size];
        cached = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            NSArray *colors = @[(id)main.CGColor, (id)highlight.CGColor];
            CGFloat locations[] = {0.0, 1.0};
            CGGradientRef gradient = CGGradientCreateWithColors(
                space, (__bridge CFArrayRef)colors, locations);
            CGContextDrawLinearGradient(context.CGContext, gradient,
                                        CGPointZero, CGPointMake(size.width, 0.0), 0);
            CGGradientRelease(gradient);
            CGColorSpaceRelease(space);
        }];
        cachedKey = key;
    }
    return [UIColor colorWithPatternImage:cached];
}

static UIImage *YTMGlassGradientStrip(CGFloat width, CGFloat height) {
    UIColor *main = YTMGlassMainColor();
    UIColor *highlight = YTMGlassStoredColor(YTMGlassProgressGradientColorKey, main);
    NSString *stripKey = [NSString stringWithFormat:@"%.0f|%.0f|%@|%@",
                          width, height, main, highlight];
    UIImage *cachedStrip = YTMGlassStripCache[stripKey];
    if (cachedStrip != nil) return cachedStrip;
    CGSize size = CGSizeMake(MAX(width, 1.0), MAX(height, 1.0));
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *strip = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        NSArray *colors = @[(id)main.CGColor, (id)highlight.CGColor];
        CGFloat locations[] = {0.0, 1.0};
        CGGradientRef gradient = CGGradientCreateWithColors(
            space, (__bridge CFArrayRef)colors, locations);
        CGContextDrawLinearGradient(context.CGContext, gradient,
                                    CGPointZero, CGPointMake(size.width, 0.0), 0);
        CGGradientRelease(gradient);
        CGColorSpaceRelease(space);
    }];
    if (YTMGlassStripCache == nil) YTMGlassStripCache = [NSMutableDictionary dictionary];
    if (YTMGlassStripCache.count > 24) [YTMGlassStripCache removeAllObjects];
    YTMGlassStripCache[stripKey] = strip;
    return strip;
}

UIImage *YTMGlassProgressFillImage(CGFloat width, CGFloat height) {
    if (!isfinite(width) || width <= 0.0) width = 1.0;
    if (!isfinite(height) || height <= 0.0) height = 1.0;
    CGSize size = CGSizeMake(MAX(width, 1.0), MAX(height, 1.0));
    NSInteger style = YTMGlassProgressStyle();
    UIColor *start = nil;
    UIColor *end = nil;
    if (style == 1) {
        start = YTMGlassMainColor();
        end = start;
    } else if (style == 2) {
        start = YTMGlassMainColor();
        end = YTMGlassStoredColor(YTMGlassProgressGradientColorKey, start);
    } else {
        start = [UIColor colorWithRed:1.0 green:0.0 blue:0.0 alpha:1.0];
        end = [UIColor colorWithRed:1.0 green:0.29 blue:0.16 alpha:1.0];
    }
    NSString *key = [NSString stringWithFormat:@"fill|%.0f|%.0f|%ld|%@|%@",
                     size.width, size.height, (long)style, start, end];
    UIImage *cached = YTMGlassStripCache[key];
    if (cached != nil) return cached;
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *image = [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *context) {
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        NSArray *colors = @[(id)start.CGColor, (id)end.CGColor];
        CGFloat locations[] = {0.0, 1.0};
        CGGradientRef gradient = CGGradientCreateWithColors(
            space, (__bridge CFArrayRef)colors, locations);
        CGContextDrawLinearGradient(context.CGContext, gradient, CGPointZero,
                                    CGPointMake(size.width, 0.0), 0);
        CGGradientRelease(gradient);
        CGColorSpaceRelease(space);
    }];
    if (YTMGlassStripCache == nil) YTMGlassStripCache = [NSMutableDictionary dictionary];
    if (YTMGlassStripCache.count > 40) [YTMGlassStripCache removeAllObjects];
    YTMGlassStripCache[key] = image;
    return image;
}

static UIView *YTMGlassBarAncestor(UIView *view) {
    UIView *node = view;
    while (node != nil) {
        NSString *name = NSStringFromClass(node.class);
        if ([name isEqualToString:@"YTModularPlayerBarView"] ||
            [name isEqualToString:@"YTInlinePlayerBarContainerView"]) {
            return node;
        }
        node = node.superview;
    }
    return view.superview ?: view;
}

static UIColor *YTMGlassPlayedColorForView(id receiver) {
    if (YTMGlassProgressStyle() != 2) return YTMGlassMainColor();
    if (![receiver isKindOfClass:UIView.class]) return YTMGlassPlayedColor();
    UIView *view = (UIView *)receiver;
    UIView *bar = YTMGlassBarAncestor(view);
    CGFloat barWidth = CGRectGetWidth(bar.bounds);
    CGFloat viewWidth = CGRectGetWidth(view.bounds);
    CGFloat height = MAX(CGRectGetHeight(view.bounds), 2.0);
    if (barWidth < 2.0 || viewWidth < 1.0) return YTMGlassPlayedColor();
    CGRect inBar = [view convertRect:view.bounds toView:bar];
    CGFloat offset = CGRectGetMinX(inBar);
    if (offset < 0.0) offset = 0.0;
    if (barWidth - offset < viewWidth) barWidth = offset + viewWidth;

    NSString *patternKey = [NSString stringWithFormat:@"%.0f|%.0f|%.0f|%.0f",
                            offset, viewWidth, height, barWidth];
    UIColor *cachedPattern = YTMGlassPatternCache[patternKey];
    if (cachedPattern != nil) return cachedPattern;
    CGFloat scale = UIScreen.mainScreen.scale;
    UIImage *full = YTMGlassGradientStrip(barWidth, height);
    CGRect crop = CGRectMake(offset * scale, 0.0,
                             viewWidth * scale, height * scale);
    CGImageRef slice = CGImageCreateWithImageInRect(full.CGImage, crop);
    if (slice == NULL) return YTMGlassPlayedColor();
    UIImage *tile = [UIImage imageWithCGImage:slice
                                        scale:scale
                                  orientation:UIImageOrientationUp];
    CGImageRelease(slice);
    UIColor *pattern = [UIColor colorWithPatternImage:tile];
    if (YTMGlassPatternCache == nil) YTMGlassPatternCache = [NSMutableDictionary dictionary];
    if (YTMGlassPatternCache.count > 96) [YTMGlassPatternCache removeAllObjects];
    YTMGlassPatternCache[patternKey] = pattern;
    return pattern;
}

static UIColor *YTMGlassScrubberColor(void) {
    return YTMGlassStoredColor(YTMGlassProgressScrubberColorKey, YTMGlassMainColor());
}

UIColor *YTMGlassProgressScrubberTint(void) {
    UIColor *tint = YTMGlassProgressStyle() != 0 ? YTMGlassScrubberColor()
        : [UIColor colorWithRed:1.0 green:0.0 blue:0.0 alpha:1.0];
    static NSString *logged;
    NSString *state = [NSString stringWithFormat:@"style=%ld main=%@ highlight=%@ scrubber=%@",
                       (long)YTMGlassProgressStyle(), YTMGlassPreferenceObject(YTMGlassProgressMainColorKey),
                       YTMGlassPreferenceObject(YTMGlassProgressGradientColorKey),
                       YTMGlassPreferenceObject(YTMGlassProgressScrubberColorKey)];
    if (![state isEqualToString:logged]) {
        logged = state;
    }
    return tint;
}


static id YTMGlassDecorationViewColor(id receiver, SEL selector) {
    if (YTMGlassProgressStyle() != 0) return YTMGlassPlayedColorForView(receiver);
    return OriginalDecorationViewColor == NULL ? nil :
        ((id (*)(id, SEL))OriginalDecorationViewColor)(receiver, selector);
}

static id YTMGlassDecorationControllerColor(id receiver, SEL selector) {
    if (YTMGlassProgressStyle() != 0) return YTMGlassPlayedColor();
    return OriginalDecorationControllerColor == NULL ? nil :
        ((id (*)(id, SEL))OriginalDecorationControllerColor)(receiver, selector);
}

static id YTMGlassContainerQuietColor(id receiver, SEL selector) {
    if (YTMGlassProgressStyle() != 0) return YTMGlassPlayedColor();
    return OriginalContainerQuietColor == NULL ? nil :
        ((id (*)(id, SEL))OriginalContainerQuietColor)(receiver, selector);
}


static id YTMGlassDotColorV1(id receiver, SEL selector) {
    if (YTMGlassProgressStyle() != 0) return YTMGlassScrubberColor();
    return OriginalScrubberDotColorV1 == NULL ? nil :
        ((id (*)(id, SEL))OriginalScrubberDotColorV1)(receiver, selector);
}

static id YTMGlassDotColorV2(id receiver, SEL selector) {
    if (YTMGlassProgressStyle() != 0) return YTMGlassScrubberColor();
    return OriginalScrubberDotColorV2 == NULL ? nil :
        ((id (*)(id, SEL))OriginalScrubberDotColorV2)(receiver, selector);
}

static void YTMGlassSetDotColor(id receiver, SEL selector, id color) {
    id replacement = YTMGlassProgressStyle() != 0 ? YTMGlassScrubberColor() : color;
    if (OriginalSetScrubberDotColor != NULL) {
        ((void (*)(id, SEL, id))OriginalSetScrubberDotColor)(receiver, selector, replacement);
    }
}

static void YTMGlassSetDotColorV1(id receiver, SEL selector, id color) {
    id replacement = YTMGlassProgressStyle() != 0 ? YTMGlassScrubberColor() : color;
    if (OriginalSetScrubberDotColorV1 != NULL) {
        ((void (*)(id, SEL, id))OriginalSetScrubberDotColorV1)(receiver, selector, replacement);
    }
}

static void YTMGlassSetDotColorV2(id receiver, SEL selector, id color) {
    id replacement = YTMGlassProgressStyle() != 0 ? YTMGlassScrubberColor() : color;
    if (OriginalSetScrubberDotColorV2 != NULL) {
        ((void (*)(id, SEL, id))OriginalSetScrubberDotColorV2)(receiver, selector, replacement);
    }
}

static IMP OriginalModularBarLayout;
static IMP OriginalDrawProgressRectWithColor;
static IMP OriginalDecorationDrawRect;
static IMP OriginalDrawProgressRect;
static IMP OriginalDrawRectDecorationProgress;
static IMP OriginalDrawRectDecoration;
static IMP OriginalSegmentedLayout;

static UIImage *YTMGlassThumbBarImage(CGFloat width, CGFloat height,
                                    CGFloat trackWidth);

static BOOL YTMGlassColorIsYouTubeRed(CGColorRef color) {
    if (color == NULL) return NO;
    const CGFloat *components = CGColorGetComponents(color);
    if (components == NULL || CGColorGetNumberOfComponents(color) < 3) return NO;
    return components[0] > 0.6 && components[1] < 0.4 && components[2] < 0.4;
}

static void YTMGlassApplyLayerFill(CALayer *layer, UIColor *colour,
                                 CGFloat width, CGFloat height) {
    if (colour == nil) return;
    CGColorRef reference = colour.CGColor;
    if (CGColorGetPattern(reference) == NULL) {
        layer.backgroundColor = reference;
        return;
    }
    CGFloat track = CGRectGetWidth(layer.superlayer.bounds);
    if (track < width) track = width;
    UIImage *fill = YTMGlassThumbBarImage(width, height, track);
    layer.backgroundColor = YTMGlassMainColor().CGColor;
    if (fill.CGImage != NULL) {
        layer.contents = (__bridge id)fill.CGImage;
        layer.contentsScale = fill.scale;
        layer.contentsGravity = kCAGravityResize;
    }
}

static void YTMGlassPaintLayers(CALayer *layer, UIColor *played, UIColor *dot,
                              NSUInteger depth) {
    if (layer == nil || depth > 7) return;
    CGRect bounds = layer.bounds;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    if (width > 0.0 && height > 0.0 && YTMGlassColorIsYouTubeRed(layer.backgroundColor)) {
        YTMGlassApplyLayerFill(layer, (width <= height + 2.0) ? dot : played,
                             width, height);
    }
    for (CALayer *sublayer in layer.sublayers) {
        YTMGlassPaintLayers(sublayer, played, dot, depth + 1);
    }
}

static void YTMGlassModularBarLayout(UIView *receiver, SEL selector) {
    if (OriginalModularBarLayout != NULL) {
        ((void (*)(id, SEL))OriginalModularBarLayout)(receiver, selector);
    }
    if (YTMGlassProgressStyle() == 0) return;
    YTMGlassPaintLayers(receiver.layer, YTMGlassPlayedColor(), YTMGlassScrubberColor(), 0);
    UIView *node = receiver;
    while (node != nil) {
        if ([NSStringFromClass(node.class)
                isEqualToString:@"YTInlinePlayerBarContainerView"]) {
            SEL setter = NSSelectorFromString(@"setPlayedProgressBarColor:");
            if ([node respondsToSelector:setter]) {
                ((void (*)(id, SEL, id))objc_msgSend)(node, setter, YTMGlassPlayedColor());
            }
            YTMGlassPaintLayers(node.layer, YTMGlassPlayedColor(), YTMGlassScrubberColor(), 0);
            break;
        }
        node = node.superview;
    }
}

static BOOL YTMGlassDrawGradientInRect(id receiver, CGRect rect) {
    if (YTMGlassProgressStyle() != 2) return NO;
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (context == NULL || ![receiver isKindOfClass:UIView.class]) return NO;
    CGFloat height = CGRectGetHeight(rect);
    if (height < 0.5 || CGRectGetWidth(rect) < 0.5) return NO;

    UIView *view = (UIView *)receiver;
    UIView *bar = YTMGlassBarAncestor(view);
    CGFloat track = CGRectGetWidth(bar.bounds);
    CGFloat own = CGRectGetWidth(view.bounds);
    if (track < own) track = own;
    if (track < 2.0) return NO;

    CGRect inBar = [view convertRect:view.bounds toView:bar];
    CGFloat offset = CGRectGetMinX(inBar);
    if (offset < 0.0 || offset > track) offset = 0.0;

    UIImage *strip = YTMGlassGradientStrip(track, height);
    if (strip == nil) return NO;

    CGContextSaveGState(context);
    CGContextClipToRect(context, rect);
    [strip drawInRect:CGRectMake(-offset, CGRectGetMinY(rect), track, height)];
    CGContextRestoreGState(context);
    return YES;
}

static void YTMGlassDrawProgressRectWithColor(id receiver, SEL selector,
                                            CGRect rect, id color) {
    if (YTMGlassDrawGradientInRect(receiver, rect)) return;
    id replacement = YTMGlassProgressStyle() != 0 ? YTMGlassMainColor() : color;
    if (OriginalDrawProgressRectWithColor != NULL) {
        ((void (*)(id, SEL, CGRect, id))OriginalDrawProgressRectWithColor)(
            receiver, selector, rect, replacement);
    }
}

static void YTMGlassForceBarColor(id receiver) {
    if (YTMGlassProgressStyle() == 0) return;
    SEL setter = NSSelectorFromString(@"setPlayedProgressBarColor:");
    if (![receiver respondsToSelector:setter]) return;
    UIColor *colour = YTMGlassPlayedColorForView(receiver);
    if (CGColorGetPattern(colour.CGColor) != NULL) {
        colour = YTMGlassMainColor();
    }
    ((void (*)(id, SEL, id))objc_msgSend)(receiver, setter, colour);
}

static void YTMGlassDecorationDrawRect(id receiver, SEL selector, CGRect rect) {
    YTMGlassForceBarColor(receiver);
    if (OriginalDecorationDrawRect != NULL) {
        ((void (*)(id, SEL, CGRect))OriginalDecorationDrawRect)(receiver, selector, rect);
    }
}

static void YTMGlassRecolorSegments(id receiver) {
    if (YTMGlassProgressStyle() == 0) return;
    if (![receiver isKindOfClass:UIView.class]) return;
    YTMGlassPaintLayers(((UIView *)receiver).layer,
                      YTMGlassPlayedColor(), YTMGlassScrubberColor(), 0);
    SEL segments = NSSelectorFromString(@"segmentViews");
    if (![receiver respondsToSelector:segments]) return;
    NSArray *views = ((id (*)(id, SEL))objc_msgSend)(receiver, segments);
    if (![views isKindOfClass:NSArray.class]) return;
    for (id view in views) {
        if ([view isKindOfClass:UIView.class]) {
            YTMGlassPaintLayers(((UIView *)view).layer,
                              YTMGlassPlayedColor(), YTMGlassScrubberColor(), 0);
        }
    }
}


static void YTMGlassSegmentedLayout(id receiver, SEL selector) {
    if (OriginalSegmentedLayout != NULL) {
        ((void (*)(id, SEL))OriginalSegmentedLayout)(receiver, selector);
    }
    YTMGlassRecolorSegments(receiver);
}


static void YTMGlassDrawProgressRect(id receiver, SEL selector, CGRect rect) {
    if (YTMGlassDrawGradientInRect(receiver, rect)) return;
    YTMGlassForceBarColor(receiver);
    if (OriginalDrawProgressRect != NULL) {
        ((void (*)(id, SEL, CGRect))OriginalDrawProgressRect)(receiver, selector, rect);
    }
}

static void YTMGlassDrawRectDecorationProgress(id receiver, SEL selector, CGRect rect) {
    YTMGlassForceBarColor(receiver);
    if (OriginalDrawRectDecorationProgress != NULL) {
        ((void (*)(id, SEL, CGRect))OriginalDrawRectDecorationProgress)(
            receiver, selector, rect);
    }
}

static void YTMGlassDrawRectDecoration(id receiver, SEL selector, CGRect rect) {
    YTMGlassForceBarColor(receiver);
    if (OriginalDrawRectDecoration != NULL) {
        ((void (*)(id, SEL, CGRect))OriginalDrawRectDecoration)(receiver, selector, rect);
    }
}

static UIView *YTMGlassFindProgressView(UIView *view, NSUInteger depth) {
    if (view == nil || depth > 4) return nil;
    if ([NSStringFromClass(view.class) isEqualToString:@"YTProgressView"]) return view;
    for (UIView *subview in view.subviews) {
        UIView *found = YTMGlassFindProgressView(subview, depth + 1);
        if (found != nil) return found;
    }
    return nil;
}

void YTMGlassStyleProgressLayer(CALayer *layer, CGFloat trackWidth) {
    if (layer == nil) return;
    if (YTMGlassProgressStyle() == 0) return;
    CGFloat width = CGRectGetWidth(layer.bounds);
    CGFloat height = CGRectGetHeight(layer.bounds);
    if (width < 1.0 || height < 1.0) return;
    if (trackWidth < width) trackWidth = width;
    if (YTMGlassProgressStyle() == 2) {
        UIImage *fill = YTMGlassThumbBarImage(width, height, trackWidth);
        layer.backgroundColor = YTMGlassMainColor().CGColor;
        if (fill.CGImage != NULL) {
            layer.contents = (__bridge id)fill.CGImage;
            layer.contentsScale = fill.scale;
            layer.contentsGravity = kCAGravityResize;
        }
    } else {
        layer.contents = nil;
        layer.backgroundColor = YTMGlassMainColor().CGColor;
    }
}

void YTMGlassApplyProgressStyleToBar(UIView *bar) {
    if (YTMGlassProgressStyle() == 0 || ![bar isKindOfClass:UIView.class]) return;
    UIView *progress = YTMGlassFindProgressView(bar, 0);
    if (progress == nil) return;

    SEL brand = NSSelectorFromString(@"setBrandGradientEnabled:");
    if ([progress respondsToSelector:brand]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(progress, brand, NO);
    }

    UIColor *color = YTMGlassMainColor();
    CGFloat width = CGRectGetWidth(bar.bounds);
    CGFloat height = MAX(CGRectGetHeight(progress.bounds), 2.0);
    if (YTMGlassProgressStyle() == 2 && width > 2.0) {
        color = [UIColor colorWithPatternImage:YTMGlassGradientStrip(width, height)];
    }
    SEL setter = NSSelectorFromString(@"setProgressBarColor:");
    if ([progress respondsToSelector:setter]) {
        ((void (*)(id, SEL, id))objc_msgSend)(progress, setter, color);
    }
    YTMGlassPaintLayers(progress.layer, color, YTMGlassScrubberColor(), 0);
}

static IMP OriginalThumbBarLayout;
static IMP OriginalThumbContainerLayout;
static const void *YTMGlassThumbBarFillAssociation = &YTMGlassThumbBarFillAssociation;
static const void *YTMGlassThumbBarGenerationAssociation =
    &YTMGlassThumbBarGenerationAssociation;

static const void *YTMGlassThumbGeneratedAssociation =
    &YTMGlassThumbGeneratedAssociation;
static const void *YTMGlassBarTouchedAssociation = &YTMGlassBarTouchedAssociation;

static CGFloat YTMGlassThumbTrackWidth(id node, CGFloat fillWidth,
                                     CGFloat fillHeight) {
    CGFloat track = fillWidth;
    SEL supernode = NSSelectorFromString(@"supernode");
    id parent = node;
    for (NSUInteger depth = 0; depth < 4; depth++) {
        if (![parent respondsToSelector:supernode]) break;
        parent = ((id (*)(id, SEL))objc_msgSend)(parent, supernode);
        if (parent == nil) break;
        CGRect bounds = ((CGRect (*)(id, SEL))objc_msgSend)(
            parent, NSSelectorFromString(@"bounds"));
        if (fabs(CGRectGetHeight(bounds) - fillHeight) > 1.5) continue;
        if (CGRectGetWidth(bounds) > track) track = CGRectGetWidth(bounds);
    }
    return track;
}

static UIImage *YTMGlassThumbBarImage(CGFloat width, CGFloat height,
                                    CGFloat trackWidth) {
    if (YTMGlassProgressStyle() == 2) {
        if (trackWidth <= width + 1.0) return YTMGlassGradientStrip(width, height);
        NSString *sliceKey = [NSString stringWithFormat:@"thumb|%.0f|%.0f|%.0f|%@|%@",
                              width, height, trackWidth, YTMGlassMainColor(),
                              YTMGlassStoredColor(YTMGlassProgressGradientColorKey,
                                                YTMGlassMainColor())];
        UIImage *cachedSlice = YTMGlassStripCache[sliceKey];
        if (cachedSlice != nil) return cachedSlice;
        UIImage *full = YTMGlassGradientStrip(trackWidth, height);
        CGFloat scale = full.scale;
        CGImageRef cropped = CGImageCreateWithImageInRect(
            full.CGImage, CGRectMake(0.0, 0.0, width * scale, height * scale));
        if (cropped == NULL) return YTMGlassGradientStrip(width, height);
        UIImage *slice = [UIImage imageWithCGImage:cropped
                                             scale:scale
                                       orientation:UIImageOrientationUp];
        CGImageRelease(cropped);
        if (YTMGlassStripCache == nil) YTMGlassStripCache = [NSMutableDictionary dictionary];
        if (YTMGlassStripCache.count > 24) [YTMGlassStripCache removeAllObjects];
        objc_setAssociatedObject(slice, YTMGlassThumbGeneratedAssociation, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        YTMGlassStripCache[sliceKey] = slice;
        return slice;
    }
    UIColor *main = YTMGlassMainColor();
    NSString *key = [NSString stringWithFormat:@"solid|%.0f|%.0f|%@",
                     width, height, main];
    UIImage *cached = YTMGlassStripCache[key];
    if (cached != nil) return cached;
    CGSize size = CGSizeMake(MAX(width, 1.0), MAX(height, 1.0));
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *image = [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *context) {
        [main setFill];
        CGRect rect = CGRectMake(0.0, 0.0, size.width, size.height);
        [[UIBezierPath bezierPathWithRoundedRect:rect
                                    cornerRadius:size.height / 2.0] fill];
        (void)context;
    }];
    if (YTMGlassStripCache == nil) YTMGlassStripCache = [NSMutableDictionary dictionary];
    if (YTMGlassStripCache.count > 24) [YTMGlassStripCache removeAllObjects];
    objc_setAssociatedObject(image, YTMGlassThumbGeneratedAssociation, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassStripCache[key] = image;
    return image;
}

static void YTMGlassThumbBarApply(id node) {
    if (YTMGlassProgressStyle() == 0) return;

    CGRect bounds = ((CGRect (*)(id, SEL))objc_msgSend)(
        node, NSSelectorFromString(@"bounds"));
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);

    NSString *name = NSStringFromClass([node class]);
    SEL imageGetter = NSSelectorFromString(@"image");
    SEL imageSetter = NSSelectorFromString(@"setImage:");
    UIImage *current = [node respondsToSelector:imageGetter]
        ? ((id (*)(id, SEL))objc_msgSend)(node, imageGetter) : nil;

    if (height < 1.0 || height > 4.0 || width < 8.0) return;
    if (![name isEqualToString:@"ELMImageNode"]) return;
    if (![node respondsToSelector:imageSetter]) return;
    if (current == nil) return;

    BOOL ours = objc_getAssociatedObject(
        current, YTMGlassThumbGeneratedAssociation) != nil;
    NSNumber *appliedWidth = objc_getAssociatedObject(
        node, YTMGlassThumbBarFillAssociation);
    NSNumber *applied = objc_getAssociatedObject(
        node, YTMGlassThumbBarGenerationAssociation);
    if (ours && applied != nil &&
        applied.unsignedIntegerValue == YTMGlassProgressGeneration &&
        appliedWidth != nil &&
        fabs(appliedWidth.doubleValue - width) < 1.0) return;

    UIImage *replacement = YTMGlassThumbBarImage(
        width, height, YTMGlassThumbTrackWidth(node, width, height));
    if (current == replacement) return;

    SEL modifier = NSSelectorFromString(@"imageModificationBlock");
    SEL setModifier = NSSelectorFromString(@"setImageModificationBlock:");
    BOOL hadModifier = NO;
    if ([node respondsToSelector:modifier]) {
        hadModifier = ((id (*)(id, SEL))objc_msgSend)(node, modifier) != nil;
    }
    if (hadModifier && [node respondsToSelector:setModifier]) {
        ((void (*)(id, SEL, id))objc_msgSend)(node, setModifier, nil);
    }
    SEL setTint = NSSelectorFromString(@"setTintColor:");
    if ([node respondsToSelector:NSSelectorFromString(@"tintColor")] &&
        [node respondsToSelector:setTint]) {
        ((void (*)(id, SEL, id))objc_msgSend)(
            node, setTint, YTMGlassProgressStyle() == 2
                ? YTMGlassStoredColor(YTMGlassProgressGradientColorKey,
                                    YTMGlassMainColor())
                : YTMGlassMainColor());
    }

    ((void (*)(id, SEL, id))objc_msgSend)(node, imageSetter, replacement);
    SEL redisplay = NSSelectorFromString(@"setNeedsDisplay");
    if ([node respondsToSelector:redisplay]) {
        __weak id weakNode = node;
        dispatch_async(dispatch_get_main_queue(), ^{
            id strongNode = weakNode;
            if (strongNode == nil) return;
            UIImage *shown = ((id (*)(id, SEL))objc_msgSend)(
                strongNode, NSSelectorFromString(@"image"));
            if (objc_getAssociatedObject(
                    shown, YTMGlassThumbGeneratedAssociation) == nil) return;
            ((void (*)(id, SEL))objc_msgSend)(strongNode, redisplay);
        });
    }
    objc_setAssociatedObject(node, YTMGlassThumbBarFillAssociation, @(width),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(node, YTMGlassThumbBarGenerationAssociation,
                             @(YTMGlassProgressGeneration),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);

}

static void YTMGlassThumbBarLayout(id node, SEL selector) {
    if (OriginalThumbBarLayout != NULL) {
        ((void (*)(id, SEL))OriginalThumbBarLayout)(node, selector);
    }
    YTMGlassThumbBarApply(node);
}

static IMP OriginalThumbVisible;
static IMP OriginalThumbDisplayWillStart;

static void YTMGlassThumbDisplayWillStart(id node, SEL selector) {
    if (OriginalThumbDisplayWillStart != NULL) {
        ((void (*)(id, SEL))OriginalThumbDisplayWillStart)(node, selector);
    }
    YTMGlassThumbBarApply(node);
}

static void YTMGlassThumbDidEnterVisible(id node, SEL selector) {
    if (OriginalThumbVisible != NULL) {
        ((void (*)(id, SEL))OriginalThumbVisible)(node, selector);
    }
    YTMGlassThumbBarApply(node);
}

static void YTMGlassThumbContainerLayout(id node, SEL selector) {
    if (OriginalThumbContainerLayout != NULL) {
        ((void (*)(id, SEL))OriginalThumbContainerLayout)(node, selector);
    }
    YTMGlassThumbBarApply(node);
}

static IMP OriginalInlineScrubberLayout;
static IMP OriginalInlinePostScrubberLayout;

static void YTMGlassTintInlineSliders(UIView *view, NSUInteger depth) {
    if (view == nil || depth > 4) return;
    if ([view isKindOfClass:UISlider.class]) {
        UISlider *slider = (UISlider *)view;
        UIColor *dot = YTMGlassScrubberColor();
        UIImage *thumb = [slider thumbImageForState:UIControlStateNormal];
        if (thumb == nil) {
            if (CGColorGetPattern(dot.CGColor) == NULL) slider.thumbTintColor = dot;
        } else {
            if (thumb.renderingMode != UIImageRenderingModeAlwaysTemplate) {
                [slider setThumbImage:
                    [thumb imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]
                             forState:UIControlStateNormal];
            }
            slider.tintColor = dot;
        }
        UIColor *played = YTMGlassMainColor();
        if (CGColorGetPattern(played.CGColor) == NULL) {
            slider.minimumTrackTintColor = played;
        }
    }
    for (UIView *subview in view.subviews) {
        YTMGlassTintInlineSliders(subview, depth + 1);
    }
}

static void YTMGlassInlineScrubberLayout(UIView *receiver, SEL selector) {
    if (OriginalInlineScrubberLayout != NULL) {
        ((void (*)(id, SEL))OriginalInlineScrubberLayout)(receiver, selector);
    }
    if (YTMGlassProgressStyle() == 0) return;
    YTMGlassTintInlineSliders(receiver, 0);
}

static void YTMGlassInlinePostScrubberLayout(UIView *receiver, SEL selector) {
    if (OriginalInlinePostScrubberLayout != NULL) {
        ((void (*)(id, SEL))OriginalInlinePostScrubberLayout)(receiver, selector);
    }
    if (YTMGlassProgressStyle() == 0) return;
    YTMGlassTintInlineSliders(receiver, 0);
}

static NSUInteger YTMGlassInstallProgressHookSet(void) {
    NSUInteger landed = 0;
    struct { const char *cls; const char *sel; IMP replacement; IMP *storage; } entries[] = {
        {"YTPlayerBarProgressDecorationView", "playedProgressBarColor",
         (IMP)YTMGlassDecorationViewColor, &OriginalDecorationViewColor},
        {"YTPlayerBarProgressDecorationController", "playedProgressBarColor",
         (IMP)YTMGlassDecorationControllerColor, &OriginalDecorationControllerColor},
        {"YTInlinePlayerBarContainerView", "quietProgressBarColor",
         (IMP)YTMGlassContainerQuietColor, &OriginalContainerQuietColor},
        {"YTPlayerBarScrubberDotDecorationViewV1", "scrubberDotColor",
         (IMP)YTMGlassDotColorV1, &OriginalScrubberDotColorV1},
        {"YTPlayerBarScrubberDotDecorationViewV2", "scrubberDotColor",
         (IMP)YTMGlassDotColorV2, &OriginalScrubberDotColorV2},
        {"YTPlayerBarScrubberDotDecorationView", "setScrubberDotColor:",
         (IMP)YTMGlassSetDotColor, &OriginalSetScrubberDotColor},
        {"YTPlayerBarScrubberDotDecorationViewV1", "setScrubberDotColor:",
         (IMP)YTMGlassSetDotColorV1, &OriginalSetScrubberDotColorV1},
        {"YTPlayerBarScrubberDotDecorationViewV2", "setScrubberDotColor:",
         (IMP)YTMGlassSetDotColorV2, &OriginalSetScrubberDotColorV2},
        {"YTModularPlayerBarView", "layoutSubviews",
         (IMP)YTMGlassModularBarLayout, &OriginalModularBarLayout},
        {"YTPlayerBarProgressDecorationView", "drawProgressRect:withColor:",
         (IMP)YTMGlassDrawProgressRectWithColor, &OriginalDrawProgressRectWithColor},
        {"YTPlayerBarProgressDecorationView", "drawRect:",
         (IMP)YTMGlassDecorationDrawRect, &OriginalDecorationDrawRect},
        {"YTPlayerBarScrubberDotDecorationViewV1", "layoutSubviews",
         (IMP)YTMGlassSegmentedLayout, &OriginalSegmentedLayout},
        {"YTPlayerBarProgressDecorationView", "drawProgressRect:",
         (IMP)YTMGlassDrawProgressRect, &OriginalDrawProgressRect},
        {"YTPlayerBarProgressDecorationView", "drawRectangleDecorationWithProgress:",
         (IMP)YTMGlassDrawRectDecorationProgress, &OriginalDrawRectDecorationProgress},
        {"YTPlayerBarProgressDecorationView", "drawRectangleDecoration:",
         (IMP)YTMGlassDrawRectDecoration, &OriginalDrawRectDecoration},
        {"YTInlineMutedPlaybackScrubberView", "layoutSubviews",
         (IMP)YTMGlassInlineScrubberLayout, &OriginalInlineScrubberLayout},
        {"YTInlineMutedPlaybackPostVideoScrubberView", "layoutSubviews",
         (IMP)YTMGlassInlinePostScrubberLayout, &OriginalInlinePostScrubberLayout}
    };
    for (size_t i = 0; i < sizeof(entries) / sizeof(entries[0]); i++) {
        NSString *cls = @(entries[i].cls);
        NSString *sel = @(entries[i].sel);
        BOOL ok = YTMGlassInstallInstanceHook(cls, sel, entries[i].replacement,
                                            entries[i].storage);
        if (ok) landed++;
    }
    return landed;
}

static BOOL YTMGlassCGImageIsRed(CGImageRef bitmap) {
    if (bitmap == NULL) return NO;
    size_t pixelWidth = CGImageGetWidth(bitmap);
    size_t pixelHeight = CGImageGetHeight(bitmap);
    if (pixelWidth == 0 || pixelHeight == 0) return NO;
    unsigned char pixel[4] = {0, 0, 0, 0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(
        pixel, 1, 1, 8, 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (context == NULL) return NO;
    CGContextDrawImage(context,
                       CGRectMake(-(CGFloat)(pixelWidth / 2),
                                  -(CGFloat)(pixelHeight / 2),
                                  (CGFloat)pixelWidth, (CGFloat)pixelHeight),
                       bitmap);
    CGContextRelease(context);
    return pixel[3] > 100 && pixel[0] > 120 &&
           pixel[1] < 100 && pixel[2] < 100;
}

static BOOL YTMGlassColourIsRed(CGColorRef colour) {
    if (colour == NULL) return NO;
    size_t count = CGColorGetNumberOfComponents(colour);
    const CGFloat *parts = CGColorGetComponents(colour);
    if (parts == NULL || count < 4) return NO;
    return parts[3] > 0.4 && parts[0] > 0.5 && parts[1] < 0.4 && parts[2] < 0.4;
}

static void YTMGlassRecolourRedBars(CALayer *layer, NSUInteger depth,
                                  UIView *host, NSString *trail) {
    if (layer == nil || depth > 8) return;
    CGFloat width = CGRectGetWidth(layer.bounds);
    CGFloat height = CGRectGetHeight(layer.bounds);
    if (height >= 1.0 && height <= 6.0 && width >= 6.0) {
        BOOL redBackground = YTMGlassColourIsRed(layer.backgroundColor);
        CGImageRef drawn = (__bridge CGImageRef)layer.contents;
        BOOL redContents = drawn != NULL &&
            CFGetTypeID(drawn) == CGImageGetTypeID() &&
            YTMGlassCGImageIsRed(drawn);
        NSNumber *touched = objc_getAssociatedObject(
            layer, YTMGlassBarTouchedAssociation);
        BOOL stale = touched != nil &&
            touched.unsignedIntegerValue != YTMGlassProgressGeneration;
        if (redBackground || redContents || stale) {
            CGFloat track = CGRectGetWidth(layer.superlayer.bounds);
            if (track < width) track = width;
            UIImage *fill = YTMGlassThumbBarImage(width, height, track);
            layer.backgroundColor = YTMGlassMainColor().CGColor;
            layer.cornerRadius = height / 2.0;
            if (YTMGlassProgressStyle() == 2 && fill.CGImage != NULL) {
                layer.contents = (__bridge id)fill.CGImage;
                layer.contentsScale = fill.scale;
                layer.contentsGravity = kCAGravityResize;
            } else if (fill.CGImage != NULL && layer.contents != NULL) {
                layer.contents = (__bridge id)fill.CGImage;
                layer.contentsScale = fill.scale;
            }
            if (host != nil && host.layer == layer) {
                host.backgroundColor = YTMGlassMainColor();
            }
            objc_setAssociatedObject(layer, YTMGlassBarTouchedAssociation,
                                     @(YTMGlassProgressGeneration),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    for (CALayer *sublayer in layer.sublayers) {
        YTMGlassRecolourRedBars(sublayer, depth + 1, host, trail);
    }
}

static IMP OriginalThumbSetImage;

static void YTMGlassThumbSetImage(id node, SEL selector, UIImage *image) {
    UIImage *use = image;
    if (image != nil && YTMGlassProgressStyle() != 0 &&
        objc_getAssociatedObject(image, YTMGlassThumbGeneratedAssociation) == nil) {
        CGRect bounds = ((CGRect (*)(id, SEL))objc_msgSend)(
            node, NSSelectorFromString(@"bounds"));
        CGFloat width = CGRectGetWidth(bounds);
        CGFloat height = CGRectGetHeight(bounds);
        if (width < 1.0 || height < 1.0) {
            CGFloat scale = image.scale > 0.0 ? image.scale : 1.0;
            width = image.size.width / (scale > 1.0 ? 1.0 : 2.0);
            height = image.size.height / (scale > 1.0 ? 1.0 : 2.0);
        }
        if (height >= 1.0 && height <= 4.0 && width >= 8.0) {
            use = YTMGlassThumbBarImage(
                width, height, YTMGlassThumbTrackWidth(node, width, height));
        }
    }
    if (OriginalThumbSetImage != NULL) {
        ((void (*)(id, SEL, id))OriginalThumbSetImage)(node, selector, use);
    }
}

static IMP OriginalGridCellLayout;
static IMP OriginalBrandGradientDraw;

static void YTMGlassBrandGradientDraw(UIView *receiver, SEL selector, CGRect rect) {
    CGRect bounds = receiver.bounds;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    CGContextRef context = UIGraphicsGetCurrentContext();
    BOOL eligible = YTMGlassProgressStyle() != 0 && context != NULL &&
                    height >= 1.0 && height <= 6.0 && width >= 4.0;

    if (!eligible) {
        if (OriginalBrandGradientDraw != NULL) {
            ((void (*)(id, SEL, CGRect))OriginalBrandGradientDraw)(
                receiver, selector, rect);
        }
        return;
    }
    CGFloat track = width;
    UIView *ancestor = receiver.superview;
    for (NSUInteger level = 0; ancestor != nil && level < 5; level++) {
        CGFloat ancestorHeight = CGRectGetHeight(ancestor.bounds);
        CGFloat ancestorWidth = CGRectGetWidth(ancestor.bounds);
        if (ancestorHeight <= 10.0 && ancestorWidth > track) {
            track = ancestorWidth;
        }
        ancestor = ancestor.superview;
    }
    UIImage *fill = YTMGlassThumbBarImage(width, height, track);
    [fill drawInRect:bounds];
}

static void YTMGlassRefreshBrandGradients(UIView *view, NSUInteger depth) {
    if (view == nil || depth > 10) return;
    if ([NSStringFromClass(view.class) isEqualToString:@"YTBrandGradientView"]) {
        NSNumber *drawn = objc_getAssociatedObject(
            view, YTMGlassBarTouchedAssociation);
        if (drawn == nil ||
            drawn.unsignedIntegerValue != YTMGlassProgressGeneration) {
            objc_setAssociatedObject(view, YTMGlassBarTouchedAssociation,
                                     @(YTMGlassProgressGeneration),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [view setNeedsDisplay];
        }
        return;
    }
    for (UIView *subview in view.subviews) {
        YTMGlassRefreshBrandGradients(subview, depth + 1);
    }
}

static BOOL YTMGlassHasBrandGradient(UIView *view, NSUInteger depth) {
    if (view == nil || depth > 10) return NO;
    if ([NSStringFromClass(view.class) isEqualToString:@"YTBrandGradientView"]) {
        return YES;
    }
    for (UIView *subview in view.subviews) {
        if (YTMGlassHasBrandGradient(subview, depth + 1)) return YES;
    }
    return NO;
}

static void YTMGlassGridCellLayout(UIView *receiver, SEL selector) {
    if (OriginalGridCellLayout != NULL) {
        ((void (*)(id, SEL))OriginalGridCellLayout)(receiver, selector);
    }
    if (YTMGlassProgressStyle() == 0) return;
    BOOL brand = YTMGlassHasBrandGradient(receiver, 0);
    if (brand) {
        YTMGlassRefreshBrandGradients(receiver, 0);
        return;
    }
    YTMGlassRecolourRedBars(receiver.layer, 0, receiver,
                          NSStringFromClass(receiver.class));
}

void YTMGlassInstallProgressBarHooks(void) {
    static dispatch_once_t sweepToken;
    dispatch_once(&sweepToken, ^{
        BOOL grid = YTMGlassInstallInstanceHook(@"YTGridVideoCell", @"layoutSubviews",
                                              (IMP)YTMGlassGridCellLayout,
                                              &OriginalGridCellLayout);
        BOOL brand = YTMGlassInstallInstanceHook(@"YTBrandGradientView", @"drawRect:",
                                               (IMP)YTMGlassBrandGradientDraw,
                                               &OriginalBrandGradientDraw);
        (void)grid;
        (void)brand;
    });
    static dispatch_once_t thumbToken;
    dispatch_once(&thumbToken, ^{
        BOOL image = YTMGlassInstallInstanceHook(@"ELMImageNode", @"layoutDidFinish",
                                               (IMP)YTMGlassThumbBarLayout,
                                               &OriginalThumbBarLayout);
        BOOL container = YTMGlassInstallInstanceHook(@"ELMContainerNode",
                                                   @"layoutDidFinish",
                                                   (IMP)YTMGlassThumbContainerLayout,
                                                   &OriginalThumbContainerLayout);
        YTMGlassInstallInstanceHook(@"ELMImageNode", @"displayWillStart",
                                  (IMP)YTMGlassThumbDisplayWillStart,
                                  &OriginalThumbDisplayWillStart);
        YTMGlassInstallInstanceHook(@"ELMImageNode", @"didEnterVisibleState",
                                  (IMP)YTMGlassThumbDidEnterVisible,
                                  &OriginalThumbVisible);
        YTMGlassInstallInstanceHook(@"ELMImageNode", @"setImage:",
                                  (IMP)YTMGlassThumbSetImage,
                                  &OriginalThumbSetImage);
        (void)image;
        (void)container;
    });
    static NSUInteger attempt = 0;
    NSUInteger landed = YTMGlassInstallProgressHookSet();
    attempt++;
    if (landed >= 15 || attempt >= 20) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        YTMGlassInstallProgressBarHooks();
    });
}
