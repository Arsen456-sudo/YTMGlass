#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../Runtime/Localization.h"
#import "../Downloads/DownloadLog.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <CommonCrypto/CommonDigest.h>

// Shows the dislike count from the Return YouTube Dislike API next to the
// watch page dislike button.

static NSString *const YTMGlassReturnDislikeKey = @"YTMGlass.Preference.ActionBar.ReturnDislike";
static const void *YTMGlassDislikeNumberAssociation = &YTMGlassDislikeNumberAssociation;
static const void *YTMGlassDislikeVideoAssociation = &YTMGlassDislikeVideoAssociation;
static const void *YTMGlassDislikeCountAssociation = &YTMGlassDislikeCountAssociation;
static const void *YTMGlassDislikeStyleAssociation = &YTMGlassDislikeStyleAssociation;
static IMP OriginalRollingUpdate;
static IMP OriginalRollingPrepare;
static IMP OriginalRollingSize;
static IMP OriginalRollingLayout;
static const CGFloat YTMGlassDislikeGap = 4.0;
static NSCache<NSString *, NSNumber *> *YTMGlassDislikeCounts;
static NSMutableDictionary<NSString *, NSHashTable<UIView *> *> *YTMGlassDislikeWaiting;

static id YTMGlassDislikeGet(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (object == nil || ![object respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static id YTMGlassDislikeIvar(id object, const char *name) {
    for (Class cls = [object class]; cls != Nil; cls = class_getSuperclass(cls)) {
        Ivar ivar = class_getInstanceVariable(cls, name);
        if (ivar != NULL) return object_getIvar(object, ivar);
    }
    return nil;
}

// ICU's short compact format ("1.5K", "1,5 mil", "1.5万"), so the count matches
// the language of YouTube's own like count next to it.
extern "C" {
void *unum_open(int style, const uint16_t *pattern, int32_t patternLength,
                const char *locale, void *parseError, int *status);
int32_t unum_formatDouble(const void *format, double number, uint16_t *result,
                          int32_t resultLength, void *position, int *status);
}

static NSString *YTMGlassCompactNumber(double value) {
    static void *format;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *language = NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en";
        NSString *locale = [NSLocale canonicalLocaleIdentifierFromString:language];
        int status = 0;
        void *opened = unum_open(14 /* UNUM_DECIMAL_COMPACT_SHORT */, NULL, 0,
                                 locale.UTF8String, NULL, &status);
        if (status <= 0) format = opened;
    });
    if (format == NULL) return nil;
    uint16_t buffer[64];
    int status = 0;
    int32_t length = unum_formatDouble(format, value, buffer, 64, NULL, &status);
    if (status > 0 || length <= 0 || length > 64) return nil;
    return [NSString stringWithCharacters:buffer length:(NSUInteger)length];
}

static NSString *YTMGlassDislikeText(long long count) {
    if (count < 1000) return [NSString stringWithFormat:@"%lld", count];
    // Round down like YouTube (1,565 shows as 1.5K), then let ICU write it.
    double scale = 1000.0;
    while ((double)count / scale >= 1000.0 && scale < 1e9) scale *= 1000.0;
    const double amount = (double)count / scale;
    const double rounded = amount < 10.0 ? floor(amount * 10.0) / 10.0 : floor(amount);
    NSString *compact = YTMGlassCompactNumber(rounded * scale);
    if (compact.length != 0) return compact;
    NSArray<NSString *> *units = @[@"K", @"M", @"B"];
    double value = (double)count;
    NSUInteger unit = 0;
    value /= 1000.0;
    while (value >= 1000.0 && unit + 1 < units.count) {
        value /= 1000.0;
        unit++;
    }
    NSString *number = value < 10.0
        ? [NSString stringWithFormat:@"%.1f", floor(value * 10.0) / 10.0]
        : [NSString stringWithFormat:@"%.0f", floor(value)];
    if ([number hasSuffix:@".0"]) number = [number substringToIndex:number.length - 2];
    return [number stringByAppendingString:units[unit]];
}

static NSString *YTMGlassDislikeVideoID(UIView *view) {
    for (UIResponder *responder = view; responder != nil; responder = responder.nextResponder) {
        id player = [NSStringFromClass(responder.class) isEqualToString:@"YTPlayerViewController"]
            ? responder : YTMGlassDislikeGet(responder, @"playerViewController");
        id video = YTMGlassDislikeGet(player, @"currentVideoID");
        if ([video isKindOfClass:NSString.class] && [video length] != 0) return video;
        if ([NSStringFromClass(responder.class) isEqualToString:@"YTReelContainerViewController"]) {
            id model = YTMGlassDislikeGet(responder, @"model");
            for (NSString *name in @[@"videoId", @"videoID", @"onesieVideoID", @"contentVideoID"]) {
                id value = YTMGlassDislikeGet(model, name);
                if ([value isKindOfClass:NSString.class] && [value length] == 11) return value;
            }
        }
    }
    return nil;
}

static id YTMGlassFindRollingNumber(id node, int depth) {
    if (node == nil || depth > 6) return nil;
    if ([NSStringFromClass([node class]) isEqualToString:@"YTRollingNumberNode"]) return node;
    for (id child in YTMGlassDislikeGet(node, @"yogaChildren")) {
        id found = YTMGlassFindRollingNumber(child, depth + 1);
        if (found != nil) return found;
    }
    return nil;
}

static id YTMGlassDislikeLikeNumber(UIView *dislikeView) {
    // YouTube Music: the like half has no id; take the count node from a sibling.
    if ([NSBundle.mainBundle.bundleIdentifier hasPrefix:@"com.google.ios.youtubemusic"]) {
        for (UIView *sibling in dislikeView.superview.subviews) {
            if (sibling == dislikeView) continue;
            id found = YTMGlassFindRollingNumber(YTMGlassDislikeGet(sibling, @"keepalive_node"), 0);
            if (found != nil) return found;
        }
        static int logged;
        if (logged++ < 2) {
            NSMutableString *tree = [NSMutableString string];
            for (UIView *sibling in dislikeView.superview.subviews) {
                id node = YTMGlassDislikeGet(sibling, @"keepalive_node");
                [tree appendFormat:@" [%@ label=%@ node=%@:", NSStringFromClass(sibling.class), sibling.accessibilityLabel,
                    NSStringFromClass([node class])];
                for (id child in YTMGlassDislikeGet(node, @"yogaChildren")) {
                    [tree appendFormat:@" %@(", NSStringFromClass([child class])];
                    for (id g in YTMGlassDislikeGet(child, @"yogaChildren")) [tree appendFormat:@"%@ ", NSStringFromClass([g class])];
                    [tree appendString:@")"];
                }
                [tree appendString:@"]"];
            }
            YTMGlassDebugLog(@"ryd", @"music like tree%@ superview=%@", tree, NSStringFromClass(dislikeView.superview.class));
        }
    }
    for (UIView *sibling in dislikeView.superview.subviews) {
        if (![sibling.accessibilityIdentifier isEqualToString:@"id.video.like.button"]) continue;
        id likeNode = YTMGlassDislikeGet(sibling, @"keepalive_node");
        for (id child in YTMGlassDislikeGet(likeNode, @"yogaChildren")) {
            if ([NSStringFromClass([child class]) isEqualToString:@"YTRollingNumberNode"]) return child;
        }
    }
    return nil;
}

static void YTMGlassDislikeRelayout(id node) {
    for (id current = node; current != nil; current = YTMGlassDislikeGet(current, @"supernode")) {
        SEL invalidate = NSSelectorFromString(@"invalidateCalculatedLayout");
        if ([current respondsToSelector:invalidate]) ((void (*)(id, SEL))objc_msgSend)(current, invalidate);
        SEL needs = NSSelectorFromString(@"setNeedsLayout");
        if ([current respondsToSelector:needs]) ((void (*)(id, SEL))objc_msgSend)(current, needs);
    }
}


// Puts our count on one of our number nodes; YouTube's own nodes are untouched.
static BOOL YTMGlassDislikeApplyCount(id number) {
    NSNumber *count = objc_getAssociatedObject(number, YTMGlassDislikeCountAssociation);
    if (count == nil) return NO;
    UIView *rolling = YTMGlassDislikeGet(number, @"rollingNumberView");
    // Match the like count's font and color as they are now; on a video that
    // is already disliked they aren't set yet the first time we get here.
    id likeNumber = [objc_getAssociatedObject(number, YTMGlassDislikeStyleAssociation) anyObject];
    UIView *likeRolling = YTMGlassDislikeGet(likeNumber, @"rollingNumberView");
    NSMutableDictionary *style = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"font", @"fontAttributes", @"color"]) {
        id value = YTMGlassDislikeGet(likeRolling, key);
        if (value != nil) style[key] = value;
    }
    if (style[@"font"] == nil) return YES;
    SEL set = NSSelectorFromString(@"setUpdatedCount:updatedCountNumber:font:fontAttributes:color:skipAnimation:");
    if (rolling == nil || ![rolling respondsToSelector:set]) return YES;
    NSString *text = YTMGlassDislikeText(count.longLongValue);
    if ([YTMGlassDislikeGet(rolling, @"updatedCount") isEqual:text]) return YES;
    ((void (*)(id, SEL, id, id, id, id, id, BOOL))objc_msgSend)(
        rolling, set, text, count, style[@"font"], style[@"fontAttributes"], style[@"color"], YES);
    return YES;
}

// The likes counter in the line under the title: our dislikes follow its own
// text ("15K likes  230 dislikes"), set again after each update from YouTube.
static const void *YTMGlassMetaLikesVideoAssociation = &YTMGlassMetaLikesVideoAssociation;

static BOOL YTMGlassMetaLikesApply(id number) {
    NSString *videoID = objc_getAssociatedObject(number, YTMGlassMetaLikesVideoAssociation);
    if (videoID == nil) return NO;
    NSNumber *count = [YTMGlassDislikeCounts objectForKey:videoID];
    UIView *rolling = YTMGlassDislikeGet(number, @"rollingNumberView");
    NSString *current = YTMGlassDislikeGet(rolling, @"updatedCount");
    SEL set = NSSelectorFromString(@"setUpdatedCount:updatedCountNumber:font:fontAttributes:color:skipAnimation:");
    if (count == nil || !YTMGlassFeatureEnabled(YTMGlassReturnDislikeKey) || ![current isKindOfClass:NSString.class] ||
        ![rolling respondsToSelector:set]) {
        return NO;
    }
    NSString *suffix = [NSString stringWithFormat:@"  %@", [NSString stringWithFormat:YTMGlassLocalized(@"%@ dislikes"),
                                                             YTMGlassDislikeText(count.longLongValue)]];
    if ([current hasSuffix:suffix]) return YES;
    NSRange old = [current rangeOfString:@"  " options:NSBackwardsSearch];
    if (old.location != NSNotFound && old.location > 0) current = [current substringToIndex:old.location];
    ((void (*)(id, SEL, id, id, id, id, id, BOOL))objc_msgSend)(rolling, set, [current stringByAppendingString:suffix],
        YTMGlassDislikeGet(rolling, @"updatedCountNumber"), YTMGlassDislikeGet(rolling, @"font"),
        YTMGlassDislikeGet(rolling, @"fontAttributes"), YTMGlassDislikeGet(rolling, @"color"), YES);
    return YES;
}

// On our node YouTube's update would put the like count back and fight with
// ours, leaving half-rolled digits, so only ours is applied there.
// Description panel ("more"): a Dislikes column after Likes in the stats row
// (number over label, three equal columns). Found by layout, not by text, so
// it works in every language. An empty node holds the space in YouTube's
// layout and our view sits over it, since the row drops subnodes it didn't make.
static NSString *YTMGlassCurrentWatchVideo;
static NSHashTable<UIView *> *YTMGlassStatViews;
static const void *YTMGlassStatNodeAssociation = &YTMGlassStatNodeAssociation;
static const void *YTMGlassStatViewAssociation = &YTMGlassStatViewAssociation;
static const void *YTMGlassStatVideoAssociation = &YTMGlassStatVideoAssociation;
static const NSInteger YTMGlassStatValueTag = 0x52595356;
static const NSInteger YTMGlassStatLabelTag = 0x5259534c;

static CGSize YTMGlassStatSize(id receiver, __unused SEL selector, __unused CGSize constrained) {
    NSValue *size = objc_getAssociatedObject(receiver, YTMGlassStatNodeAssociation);
    return size ? size.CGSizeValue : CGSizeMake(60, 38);
}

static Class YTMGlassStatNodeClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class base = NSClassFromString(@"ASDisplayNode");
        if (base == Nil) return;
        cls = objc_allocateClassPair(base, "YTMGlassDislikeStatNode", 0);
        if (cls == Nil) { cls = NSClassFromString(@"YTMGlassDislikeStatNode"); return; }
        class_addMethod(cls, NSSelectorFromString(@"calculateSizeThatFits:"),
                        (IMP)YTMGlassStatSize, "{CGSize=dd}32@0:8{CGSize=dd}16");
        objc_registerClassPair(cls);
    });
    return cls;
}

static CGRect YTMGlassNodeFrame(id node) {
    return node ? ((CGRect (*)(id, SEL))objc_msgSend)(node, @selector(frame)) : CGRectZero;
}

static const void *YTMGlassStatFullAssociation = &YTMGlassStatFullAssociation;

static void YTMGlassStatSetCount(UIView *view) {
    NSNumber *count = [YTMGlassDislikeCounts objectForKey:objc_getAssociatedObject(view, YTMGlassStatVideoAssociation) ?: @""];
    UILabel *value = [view viewWithTag:YTMGlassStatValueTag];
    if (count == nil) {
        value.text = @"-";
    } else if ([objc_getAssociatedObject(view, YTMGlassStatFullAssociation) boolValue]) {
        // Likes are written out in full (105,735), so match that.
        value.text = [NSNumberFormatter localizedStringFromNumber:count numberStyle:NSNumberFormatterDecimalStyle];
    } else {
        value.text = YTMGlassDislikeText(count.longLongValue);
    }
}

// Puts our view over the space the empty node holds, lined up with Likes.
static void YTMGlassStatPlace(id row, id stat, id holder, id labelNode) {
    UIView *view = objc_getAssociatedObject(row, YTMGlassStatViewAssociation);
    id node = objc_getAssociatedObject(row, YTMGlassStatNodeAssociation);
    UIView *rowView = YTMGlassDislikeIvar(row, "_view");
    if (view == nil || node == nil || rowView == nil) return;
    if (view.superview != rowView) [rowView addSubview:view];
    CGRect slot = YTMGlassNodeFrame(node);
    CGRect statFrame = YTMGlassNodeFrame(stat);
    if (slot.size.width <= 0) return;
    view.frame = CGRectMake(slot.origin.x, statFrame.origin.y, slot.size.width, statFrame.size.height);
    UILabel *value = [view viewWithTag:YTMGlassStatValueTag];
    UILabel *label = [view viewWithTag:YTMGlassStatLabelTag];
    CGRect holderFrame = YTMGlassNodeFrame(holder);
    CGRect labelFrame = YTMGlassNodeFrame(labelNode);
    value.frame = CGRectMake(0, holderFrame.origin.y, slot.size.width, holderFrame.size.height);
    label.frame = CGRectMake(0, labelFrame.origin.y, slot.size.width, labelFrame.size.height);
}

// The likes stat: a column whose first child holds this number and whose
// second is the label, first of a row of three or more such columns.
static void YTMGlassDislikeFetch(NSString *videoID);
static NSString *const YTMGlassShortsDislikeKey = @"YTMGlass.Preference.Shorts.DislikeCount";

static const void *YTMGlassShortsViewVideoAssociation = &YTMGlassShortsViewVideoAssociation;
static NSHashTable<UIView *> *YTMGlassShortsDislikeViews;

// The Short on screen: the one whose dislike button is nearest the middle.
static NSString *YTMGlassVisibleShortVideo(void) {
    NSString *best = nil;
    CGFloat bestDistance = CGFLOAT_MAX;
    for (UIView *view in YTMGlassShortsDislikeViews.allObjects) {
        UIWindow *window = view.window;
        if (window == nil || view.hidden) continue;
        CGRect frame = [view convertRect:view.bounds toView:window];
        if (!CGRectIntersectsRect(frame, window.bounds)) continue;
        CGFloat distance = fabs(CGRectGetMidY(frame) - CGRectGetMidY(window.bounds));
        NSString *videoID = objc_getAssociatedObject(view, YTMGlassShortsViewVideoAssociation);
        if (videoID.length != 0 && distance < bestDistance) {
            bestDistance = distance;
            best = videoID;
        }
    }
    return best;
}

// The same stats row is in a Short's description. A regular video's
// description panel sits in the watch page; a Short's sits at app level, so
// it belongs to the Short on screen, not the last watched video. A Short's
// row follows the Shorts setting.
static NSString *YTMGlassStatVideo(id number) {
    UIView *view = YTMGlassDislikeGet(number, @"view");
    BOOL panel = NO;
    for (UIResponder *responder = view; responder != nil; responder = responder.nextResponder) {
        NSString *name = NSStringFromClass(responder.class);
        if ([name hasPrefix:@"YTEngagementPanel"]) panel = YES;
        if ([name isEqualToString:@"YTWatchViewController"]) break;
        if (panel && [name isEqualToString:@"YTAppViewControllerImpl"]) {
            return YTMGlassFeatureEnabled(YTMGlassShortsDislikeKey) ? YTMGlassVisibleShortVideo() : nil;
        }
    }
    if (!YTMGlassFeatureEnabled(YTMGlassReturnDislikeKey)) return nil;
    return (view != nil ? YTMGlassDislikeVideoID(view) : nil) ?: YTMGlassCurrentWatchVideo;
}

static void YTMGlassStatConsider(id number) {
    NSString *videoID = YTMGlassStatVideo(number);
    if (videoID.length == 0) return;
    id holder = YTMGlassDislikeGet(number, @"supernode");
    id stat = YTMGlassDislikeGet(holder, @"supernode");
    id row = YTMGlassDislikeGet(stat, @"supernode");
    NSArray *statKids = YTMGlassDislikeGet(stat, @"yogaChildren");
    NSArray *rowKids = YTMGlassDislikeGet(row, @"yogaChildren");
    if (statKids.count != 2 || statKids[0] != holder || rowKids.count < 3 || rowKids.firstObject != stat) return;
    id labelNode = statKids[1];
    if (![NSStringFromClass([labelNode class]) isEqualToString:@"ELMTextNode"]) return;
    if (objc_getAssociatedObject(row, YTMGlassStatNodeAssociation) != nil) {
        YTMGlassStatPlace(row, stat, holder, labelNode);
        return;
    }
    for (id other in rowKids) {
        if (other == stat) continue;
        NSArray *kids = YTMGlassDislikeGet(other, @"yogaChildren");
        if (kids.count != 2 || ![NSStringFromClass([kids[1] class]) isEqualToString:@"ELMTextNode"]) return;
    }

    // The digits are labels inside the number's view; copy the first one's style.
    UILabel *digit = nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray array];
    UIView *numberView = YTMGlassDislikeGet(number, @"rollingNumberView");
    if (numberView != nil) [queue addObject:numberView];
    while (queue.count != 0 && digit == nil) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([view isKindOfClass:UILabel.class]) digit = (UILabel *)view;
        [queue addObjectsFromArray:view.subviews];
    }
    NSAttributedString *likesLabel = YTMGlassDislikeGet(labelNode, @"attributedText");
    if (digit.font == nil || ![likesLabel isKindOfClass:NSAttributedString.class] || likesLabel.length == 0) return;

    UIView *view = [UIView new];
    view.userInteractionEnabled = NO;
    UILabel *value = [UILabel new];
    value.tag = YTMGlassStatValueTag;
    value.font = digit.font;
    value.textColor = digit.textColor ?: UIColor.labelColor;
    value.textAlignment = NSTextAlignmentCenter;
    UILabel *label = [UILabel new];
    label.tag = YTMGlassStatLabelTag;
    NSMutableDictionary *labelAttributes = [[likesLabel attributesAtIndex:0 effectiveRange:NULL] mutableCopy];
    [labelAttributes removeObjectForKey:NSParagraphStyleAttributeName];
    [labelAttributes removeObjectForKey:NSBaselineOffsetAttributeName];
    label.attributedText = [[NSAttributedString alloc] initWithString:YTMGlassLocalized(@"Dislikes")
                                                           attributes:labelAttributes];
    label.textAlignment = NSTextAlignmentCenter;
    [view addSubview:value];
    [view addSubview:label];
    objc_setAssociatedObject(view, YTMGlassStatVideoAssociation, videoID, OBJC_ASSOCIATION_COPY_NONATOMIC);
    if ([YTMGlassDislikeCounts objectForKey:videoID] == nil && YTMGlassDislikeWaiting != nil) {
        BOOL first;
        @synchronized (YTMGlassDislikeWaiting) {
            first = YTMGlassDislikeWaiting[videoID] == nil;
            if (first) YTMGlassDislikeWaiting[videoID] = [NSHashTable weakObjectsHashTable];
        }
        if (first) YTMGlassDislikeFetch(videoID);
    }
    id likesText = YTMGlassDislikeGet(numberView, @"updatedCount");
    BOOL full = [likesText isKindOfClass:NSString.class] && [likesText length] != 0 &&
        [likesText rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location == NSNotFound;
    objc_setAssociatedObject(view, YTMGlassStatFullAssociation, @(full), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (YTMGlassStatViews == nil) YTMGlassStatViews = [NSHashTable weakObjectsHashTable];
    [YTMGlassStatViews addObject:view];
    YTMGlassStatSetCount(view);

    id node = [YTMGlassStatNodeClass() new];
    if (node == nil) return;
    CGRect statFrame = YTMGlassNodeFrame(stat);
    CGFloat width = ceil(MAX([value sizeThatFits:CGSizeZero].width, [label sizeThatFits:CGSizeZero].width));
    objc_setAssociatedObject(node, YTMGlassStatNodeAssociation,
        [NSValue valueWithCGSize:CGSizeMake(MAX(width, 40.0), statFrame.size.height > 0 ? statFrame.size.height : 38.0)],
        OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void (*)(id, SEL))objc_msgSend)(node, NSSelectorFromString(@"enableYoga"));
    // Same flex as the likes column, so the row stays evenly spaced.
    id style = YTMGlassDislikeGet(node, @"style");
    id statStyle = YTMGlassDislikeGet(stat, @"style");
    SEL grow = NSSelectorFromString(@"flexGrow"), shrink = NSSelectorFromString(@"flexShrink");
    if ([statStyle respondsToSelector:grow] && [style respondsToSelector:NSSelectorFromString(@"setFlexGrow:")]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(style, NSSelectorFromString(@"setFlexGrow:"),
            ((CGFloat (*)(id, SEL))objc_msgSend)(statStyle, grow));
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(style, NSSelectorFromString(@"setFlexShrink:"),
            ((CGFloat (*)(id, SEL))objc_msgSend)(statStyle, shrink));
    }
    @try {
        ((void (*)(id, SEL, id, NSUInteger))objc_msgSend)(row, NSSelectorFromString(@"insertYogaChild:atIndex:"), node, 1);
    } @catch (NSException *exception) {
        YTMGlassDebugLog(@"ryd", @"stat insert threw %@", exception.reason);
        return;
    }
    objc_setAssociatedObject(row, YTMGlassStatNodeAssociation, node, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(row, YTMGlassStatViewAssociation, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassDislikeRelayout(row);
    YTMGlassDebugLog(@"ryd", @"stat column added for %@ (watch video %@)", videoID, YTMGlassCurrentWatchVideo);
}

static void YTMGlassRollingUpdate(id receiver, SEL selector) {
    if (YTMGlassDislikeApplyCount(receiver)) return;
    if (OriginalRollingUpdate != NULL) ((void (*)(id, SEL))OriginalRollingUpdate)(receiver, selector);
    if (YTMGlassMetaLikesApply(receiver)) YTMGlassDislikeRelayout(receiver);
}

static void YTMGlassRollingPrepare(id receiver, SEL selector) {
    if (OriginalRollingPrepare != NULL) ((void (*)(id, SEL))OriginalRollingPrepare)(receiver, selector);
    YTMGlassDislikeApplyCount(receiver);
    YTMGlassMetaLikesApply(receiver);
}

static CGSize YTMGlassRollingSize(id receiver, SEL selector, CGSize constrained) {
    CGSize size = OriginalRollingSize != NULL
        ? ((CGSize (*)(id, SEL, CGSize))OriginalRollingSize)(receiver, selector, constrained) : CGSizeZero;
    if (YTMGlassMetaLikesApply(receiver)) {
        UIView *likes = YTMGlassDislikeGet(receiver, @"rollingNumberView");
        CGSize fit = [likes sizeThatFits:constrained];
        return CGSizeMake(MAX(size.width, ceil(fit.width)), MAX(size.height, ceil(fit.height)));
    }
    if (!YTMGlassDislikeApplyCount(receiver)) return size;
    UIView *rolling = YTMGlassDislikeGet(receiver, @"rollingNumberView");
    if (rolling == nil) return size;
    CGSize fit = [rolling sizeThatFits:constrained];
    return CGSizeMake(ceil(fit.width) + YTMGlassDislikeGap, MAX(size.height, ceil(fit.height)));
}

// Same gap between the icon and the number as the like side.
static void YTMGlassRollingLayout(id receiver, SEL selector) {
    if (OriginalRollingLayout != NULL) ((void (*)(id, SEL))OriginalRollingLayout)(receiver, selector);
    if (objc_getAssociatedObject(receiver, YTMGlassDislikeCountAssociation) == nil) {
        __weak id weakNumber = receiver;
        dispatch_async(dispatch_get_main_queue(), ^{ YTMGlassStatConsider(weakNumber); });
        return;
    }
    UIView *rolling = YTMGlassDislikeGet(receiver, @"rollingNumberView");
    UIView *host = YTMGlassDislikeGet(receiver, @"view");
    if (rolling == nil || host == nil) return;
    CGRect frame = rolling.frame;
    frame.origin.x = YTMGlassDislikeGap;
    frame.size.width = MAX(0.0, host.bounds.size.width - YTMGlassDislikeGap);
    frame.origin.y = round((host.bounds.size.height - frame.size.height) / 2.0);
    rolling.frame = frame;
    rolling.userInteractionEnabled = NO;
}

static NSHashTable<UIView *> *YTMGlassWatchDislikeViews;

// iPhone watch layout: the like count isn't on the button but in the line
// under the title ("1.4M likes  149M views  8y ago"), so the dislike count
// goes in that line after the likes.
static const void *YTMGlassMetaVideoAssociation = &YTMGlassMetaVideoAssociation;
static const void *YTMGlassMetaOriginalAssociation = &YTMGlassMetaOriginalAssociation;
static const void *YTMGlassMetaViewsAssociation = &YTMGlassMetaViewsAssociation;

static NSString *const YTMGlassMetaGap = @"  ";

// The likes part is the first one with a number that isn't the @handle.
static NSInteger YTMGlassMetaLikesIndex(NSArray<NSString *> *parts) {
    for (NSUInteger index = 0; index + 2 < parts.count; index++) {
        NSString *part = parts[index];
        if ([part hasPrefix:@"@"]) continue;
        if ([part rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location != NSNotFound) return index;
        return -1;
    }
    return -1;
}

static void YTMGlassMetaForget(id node) {
    objc_setAssociatedObject(node, YTMGlassMetaVideoAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(node, YTMGlassMetaOriginalAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(node, YTMGlassMetaViewsAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Called from the ELMTextNode setAttributedText: hook for every text node.
NSAttributedString *YTMGlassDislikeMetaText(id node, NSAttributedString *value) {
    NSString *videoID = objc_getAssociatedObject(node, YTMGlassMetaVideoAssociation);
    if (videoID == nil || ![value isKindOfClass:NSAttributedString.class] || value.length == 0) return value;
    NSArray<NSString *> *parts = [value.string componentsSeparatedByString:YTMGlassMetaGap];
    const NSInteger likes = YTMGlassMetaLikesIndex(parts);
    // A different views count means the node now shows another video.
    if (likes < 0 || ![parts[likes + 1] isEqualToString:objc_getAssociatedObject(node, YTMGlassMetaViewsAssociation)]) {
        YTMGlassMetaForget(node);
        return value;
    }
    objc_setAssociatedObject(node, YTMGlassMetaOriginalAssociation, value, OBJC_ASSOCIATION_COPY_NONATOMIC);
    NSNumber *count = [YTMGlassDislikeCounts objectForKey:videoID];
    if (count == nil || !YTMGlassFeatureEnabled(YTMGlassReturnDislikeKey)) return value;
    NSString *label = [NSString stringWithFormat:YTMGlassLocalized(@"%@ dislikes"),
                       YTMGlassDislikeText(count.longLongValue)];
    NSDictionary *attributes = [value attributesAtIndex:0 effectiveRange:NULL];
    NSMutableAttributedString *text = [value mutableCopy];
    [text insertAttributedString:[[NSAttributedString alloc]
        initWithString:[YTMGlassMetaGap stringByAppendingString:label] attributes:attributes]
                         atIndex:NSMaxRange([value.string rangeOfString:parts[likes]
                                                 options:0
                                                   range:NSMakeRange(0, value.length)])];
    return text;
}

// Newer videos show likes and views as live counters before the rest of the
// line ("  14h ago  more"); the likes counter is the first of the two.
static id YTMGlassMetaLikesCounter(UIView *textView) {
    UIView *line = textView.superview.superview;
    NSMutableArray *counters = [NSMutableArray array];
    NSMutableArray<UIView *> *walk = line != nil ? [NSMutableArray arrayWithObject:line] : [NSMutableArray array];
    for (NSUInteger visited = 0; walk.count != 0 && visited < 40; visited++) {
        UIView *each = walk.firstObject;
        [walk removeObjectAtIndex:0];
        id node = YTMGlassDislikeGet(each, @"keepalive_node");
        if ([NSStringFromClass([node class]) isEqualToString:@"YTRollingNumberNode"]) {
            [counters addObject:@[@([each convertPoint:CGPointZero toView:line].x), node]];
        }
        [walk addObjectsFromArray:each.subviews];
    }
    if (counters.count < 2) return nil;
    [counters sortUsingComparator:^NSComparisonResult(NSArray *one, NSArray *two) { return [one[0] compare:two[0]]; }];
    return counters.firstObject[1];
}

static void YTMGlassDislikeMetaShow(UIView *dislikeView, NSString *videoID) {
    UIView *list = dislikeView.superview;
    while (list != nil && ![list isKindOfClass:UICollectionView.class]) list = list.superview;
    if (list == nil) {
        YTMGlassDebugLog(@"ryd", @"meta no list");
        return;
    }
    const CGFloat barY = [dislikeView convertPoint:CGPointZero toView:list].y;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:list];
    NSUInteger visited = 0;
    while (stack.count != 0 && visited++ < 4000) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        id node = YTMGlassDislikeGet(view, @"keepalive_node");
        if ([NSStringFromClass([node class]) isEqualToString:@"ELMTextNode"] &&
            [view convertPoint:CGPointZero toView:list].y < barY) {
            NSAttributedString *current = objc_getAssociatedObject(node, YTMGlassMetaOriginalAssociation)
                ?: YTMGlassDislikeGet(node, @"attributedText");
            NSArray<NSString *> *parts = [current isKindOfClass:NSAttributedString.class]
                ? [current.string componentsSeparatedByString:YTMGlassMetaGap] : nil;
            const NSInteger likes = YTMGlassMetaLikesIndex(parts);
            id likesCounter = likes < 0 && [current.string hasPrefix:YTMGlassMetaGap] ? YTMGlassMetaLikesCounter(view) : nil;
            if (likesCounter != nil) {
                objc_setAssociatedObject(likesCounter, YTMGlassMetaLikesVideoAssociation, videoID, OBJC_ASSOCIATION_COPY_NONATOMIC);
                YTMGlassMetaLikesApply(likesCounter);
                YTMGlassDislikeRelayout(likesCounter);
                YTMGlassDebugLog(@"ryd", @"meta likes counter set for %@", videoID);
                return;
            }
            if (likes >= 0) {
                objc_setAssociatedObject(node, YTMGlassMetaVideoAssociation, videoID, OBJC_ASSOCIATION_COPY_NONATOMIC);
                objc_setAssociatedObject(node, YTMGlassMetaViewsAssociation, parts[likes + 1], OBJC_ASSOCIATION_COPY_NONATOMIC);
                SEL set = NSSelectorFromString(@"setAttributedText:");
                if ([node respondsToSelector:set]) ((void (*)(id, SEL, id))objc_msgSend)(node, set, current);
                YTMGlassDebugLog(@"ryd", @"meta line set for %@", videoID);
                return;
            }
        }
        for (UIView *sub in view.subviews) [stack addObject:sub];
    }
    YTMGlassDebugLog(@"ryd", @"meta line not found");
}

// YouTube Music: the like count is a plain text node, so the dislike count is
// a text node styled like it, added to the dislike half's layout.
typedef struct { NSInteger unit; CGFloat value; } YTMGlassRYDDimension;
typedef struct { YTMGlassRYDDimension top, left, bottom, right; } YTMGlassRYDInsets;
static const void *YTMGlassMusicDislikeTextAssociation = &YTMGlassMusicDislikeTextAssociation;

static id YTMGlassFindTextNode(id node, int depth) {
    if (node == nil || depth > 6) return nil;
    if ([NSStringFromClass([node class]) containsString:@"TextNode"] &&
        [node respondsToSelector:@selector(attributedText)]) return node;
    for (id child in YTMGlassDislikeGet(node, @"yogaChildren")) {
        id found = YTMGlassFindTextNode(child, depth + 1);
        if (found != nil) return found;
    }
    return nil;
}

__attribute__((unused)) static BOOL YTMGlassMusicDislikeTextShow(UIView *dislikeView, NSNumber *count) {
    id dislikeNode = YTMGlassDislikeGet(dislikeView, @"keepalive_node");
    id likeText = nil;
    for (UIView *sibling in dislikeView.superview.subviews) {
        if (sibling == dislikeView) continue;
        likeText = YTMGlassFindTextNode(YTMGlassDislikeGet(sibling, @"keepalive_node"), 0);
        if (likeText != nil) break;
    }
    if (dislikeNode == nil || likeText == nil) {
        YTMGlassDebugLog(@"ryd", @"music text missing node=%d like=%d", dislikeNode != nil, likeText != nil);
        return NO;
    }
    NSAttributedString *likeString = ((id (*)(id, SEL))objc_msgSend)(likeText, @selector(attributedText));
    YTMGlassDebugLog(@"ryd", @"music like text class=%@ string=%@ value=%@ formatted=%@", NSStringFromClass([likeText class]),
                   NSStringFromClass([likeString class]), [likeString description], YTMGlassDislikeText(count.longLongValue));
    if (![likeString isKindOfClass:NSAttributedString.class] || likeString.length == 0) return NO;
    NSMutableAttributedString *text = [likeString mutableCopy];
    [text replaceCharactersInRange:NSMakeRange(0, text.length) withString:YTMGlassDislikeText(count.longLongValue)];
    id node = objc_getAssociatedObject(dislikeNode, YTMGlassMusicDislikeTextAssociation);
    if (node == nil) {
        Class textClass = NSClassFromString(@"ASTextNode");
        if (textClass == Nil) return NO;
        node = [textClass new];
        SEL enable = NSSelectorFromString(@"enableYoga");
        if ([node respondsToSelector:enable]) ((void (*)(id, SEL))objc_msgSend)(node, enable);
        // Same spacing as the like count has from its icon.
        id likeStyle = YTMGlassDislikeGet(likeText, @"style");
        id style = YTMGlassDislikeGet(node, @"style");
        SEL marginGetter = NSSelectorFromString(@"margin");
        SEL marginSetter = NSSelectorFromString(@"setMargin:");
        if ([likeStyle respondsToSelector:marginGetter] && [style respondsToSelector:marginSetter]) {
            YTMGlassRYDInsets margin = ((YTMGlassRYDInsets (*)(id, SEL))objc_msgSend)(likeStyle, marginGetter);
            ((void (*)(id, SEL, YTMGlassRYDInsets))objc_msgSend)(style, marginSetter, margin);
        }
        SEL add = NSSelectorFromString(@"addYogaChild:");
        @try {
            if ([dislikeNode respondsToSelector:add]) ((void (*)(id, SEL, id))objc_msgSend)(dislikeNode, add, node);
        } @catch (NSException *exception) {
            YTMGlassDebugLog(@"ryd", @"music add threw %@", exception.reason);
            return NO;
        }
        objc_setAssociatedObject(dislikeNode, YTMGlassMusicDislikeTextAssociation, node, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIView *view = YTMGlassDislikeGet(node, @"view");
        view.userInteractionEnabled = NO;
        if (view != nil && view.superview == nil) [dislikeView addSubview:view];
    }
    ((void (*)(id, SEL, id))objc_msgSend)(node, @selector(setAttributedText:), text);
    YTMGlassDislikeRelayout(node);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *view = YTMGlassDislikeGet(node, @"view");
        YTMGlassDebugLog(@"ryd", @"music show %@ nodeFrame=%@ superview=%@ dislikeFrame=%@ children=%lu",
                       [[node attributedText] string], NSStringFromCGRect(view.frame), NSStringFromClass(view.superview.class),
                       NSStringFromCGRect(dislikeView.frame), (unsigned long)[YTMGlassDislikeGet(dislikeNode, @"yogaChildren") count]);
    });
    return YES;
}

static void YTMGlassDislikeShow(UIView *dislikeView, NSNumber *count) {
    if ([NSBundle.mainBundle.bundleIdentifier hasPrefix:@"com.google.ios.youtubemusic"]) return;
    if (YTMGlassWatchDislikeViews == nil) YTMGlassWatchDislikeViews = [NSHashTable weakObjectsHashTable];
    [YTMGlassWatchDislikeViews addObject:dislikeView];
    id dislikeNode = YTMGlassDislikeGet(dislikeView, @"keepalive_node");
    id likeNumber = YTMGlassDislikeLikeNumber(dislikeView);
    if (dislikeNode == nil || likeNumber == nil) {
        if (dislikeNode != nil && likeNumber == nil) {
            YTMGlassDislikeMetaShow(dislikeView, objc_getAssociatedObject(dislikeView, YTMGlassDislikeVideoAssociation));
            return;
        }
        YTMGlassDebugLog(@"ryd", @"show missing node=%d like=%d", dislikeNode != nil, likeNumber != nil);
        return;
    }
    id number = objc_getAssociatedObject(dislikeNode, YTMGlassDislikeNumberAssociation);
    if (number == nil) {
        id element = YTMGlassDislikeGet(likeNumber, @"element");
        id context = YTMGlassDislikeIvar(likeNumber, "_context");
        Class numberClass = NSClassFromString(@"YTRollingNumberNode");
        SEL init = NSSelectorFromString(@"initWithElement:context:");
        if (element == nil || numberClass == Nil) {
            YTMGlassDebugLog(@"ryd", @"no element=%d context=%d", element != nil, context != nil);
            return;
        }
        @try {
            number = ((id (*)(id, SEL, id, id))objc_msgSend)([numberClass alloc], init, element, context);
        } @catch (__unused NSException *exception) {
            return;
        }
        if (number == nil) return;
        objc_setAssociatedObject(dislikeNode, YTMGlassDislikeNumberAssociation, number,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        // A node made outside YouTube's build has no yoga node until this.
        SEL enable = NSSelectorFromString(@"enableYoga");
        if ([number respondsToSelector:enable]) ((void (*)(id, SEL))objc_msgSend)(number, enable);
        SEL add = NSSelectorFromString(@"addYogaChild:");
        @try {
            if ([dislikeNode respondsToSelector:add]) ((void (*)(id, SEL, id))objc_msgSend)(dislikeNode, add, number);
        } @catch (NSException *exception) {
            YTMGlassDebugLog(@"ryd", @"add threw %@ %@", exception.name, exception.reason);
            objc_setAssociatedObject(dislikeNode, YTMGlassDislikeNumberAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        // Taps on the number go to the dislike button, like on the like side.
        SEL interaction = @selector(setUserInteractionEnabled:);
        if ([number respondsToSelector:interaction]) ((void (*)(id, SEL, BOOL))objc_msgSend)(number, interaction, NO);
        UIView *numberView = YTMGlassDislikeGet(number, @"view");
        numberView.userInteractionEnabled = NO;
        if (numberView != nil) [dislikeView addSubview:numberView];
    }
    NSHashTable *likeRef = [NSHashTable weakObjectsHashTable];
    [likeRef addObject:likeNumber];
    objc_setAssociatedObject(number, YTMGlassDislikeStyleAssociation, likeRef, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(number, YTMGlassDislikeCountAssociation, count, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    YTMGlassDislikeApplyCount(number);
    SEL invalidate = NSSelectorFromString(@"invalidateCachedCalculatedSize");
    if ([number respondsToSelector:invalidate]) ((void (*)(id, SEL))objc_msgSend)(number, invalidate);
    UIView *rolling = YTMGlassDislikeGet(number, @"rollingNumberView");
    YTMGlassDislikeRelayout(number);
    YTMGlassDebugLog(@"ryd", @"show %@ rolling=%d frame=%@", YTMGlassDislikeText(count.longLongValue),
                   rolling != nil, NSStringFromCGRect(dislikeView.frame));
}


// Shorts: YouTube dropped the dislike button, so a node with the count goes in
// the button column right after Like, as part of YouTube's own layout.
static const void *YTMGlassShortsDislikeNodeAssociation = &YTMGlassShortsDislikeNodeAssociation;
static const NSInteger YTMGlassShortsDislikeLabelTag = 0x52594444;

static const NSInteger YTMGlassShortsDislikeIconTag = 0x52594449;
static NSMutableSet<NSString *> *YTMGlassDislikedVideos;
static void YTMGlassShortsDislikeTapped(UIView *view);

@interface YTMGlassShortsDislikeTarget : NSObject
@end

@implementation YTMGlassShortsDislikeTarget
- (void)tapped:(UITapGestureRecognizer *)recognizer {
    YTMGlassShortsDislikeTapped(recognizer.view);
}
@end

static UIImage *YTMGlassShortsDislikeIcon(BOOL filled) {
    return [UIImage systemImageNamed:filled ? @"hand.thumbsdown.fill" : @"hand.thumbsdown"
                   withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20.0
                                                                                     weight:UIImageSymbolWeightRegular]];
}

static UIView *YTMGlassShortsDislikeMakeView(void) {
    static YTMGlassShortsDislikeTarget *target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ target = [YTMGlassShortsDislikeTarget new]; });
    UIView *view = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 64, 60)];
    view.userInteractionEnabled = YES;
    view.accessibilityTraits = UIAccessibilityTraitButton;
    [view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:target action:@selector(tapped:)]];
    view.isAccessibilityElement = YES;
    view.accessibilityIdentifier = @"id.ytmglass_dislike_button";
    UIImageView *icon = [[UIImageView alloc] initWithFrame:CGRectMake(20, 9, 24, 24)];
    icon.tag = YTMGlassShortsDislikeIconTag;
    icon.image = YTMGlassShortsDislikeIcon(NO);
    icon.contentMode = UIViewContentModeCenter;
    icon.tintColor = UIColor.whiteColor;
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 36, 64, 16)];
    label.tag = YTMGlassShortsDislikeLabelTag;
    label.textAlignment = NSTextAlignmentCenter;
    label.textColor = UIColor.whiteColor;
    label.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium];
    for (UIView *part in @[icon, label]) {
        part.layer.shadowColor = UIColor.blackColor.CGColor;
        part.layer.shadowOpacity = 0.4;
        part.layer.shadowRadius = 2.0;
        part.layer.shadowOffset = CGSizeZero;
        [view addSubview:part];
    }
    return view;
}

static CGSize YTMGlassShortsDislikeNodeSize(__unused id receiver, __unused SEL selector, __unused CGSize constrained) {
    return CGSizeMake(64.0, 60.0);
}

// ASDisplayNode subclass sized like the other Shorts buttons.
static Class YTMGlassShortsDislikeNodeClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class base = NSClassFromString(@"ASDisplayNode");
        if (base == Nil) return;
        cls = objc_allocateClassPair(base, "YTMGlassShortsDislikeNode", 0);
        if (cls == Nil) { cls = NSClassFromString(@"YTMGlassShortsDislikeNode"); return; }
        class_addMethod(cls, NSSelectorFromString(@"calculateSizeThatFits:"),
                        (IMP)YTMGlassShortsDislikeNodeSize, "{CGSize=dd}32@0:8{CGSize=dd}16");
        objc_registerClassPair(cls);
    });
    return cls;
}

static BOOL YTMGlassIsReelLike(id node) {
    return [node respondsToSelector:@selector(accessibilityIdentifier)] &&
        [[node accessibilityIdentifier] isEqualToString:@"id.reel_like_button"];
}

// Puts our node right after Like. Only called once the column is built.
static NSUInteger YTMGlassShortsLikeIndex(NSArray *children) {
    for (NSUInteger i = 0; i < children.count; i++) {
        if (YTMGlassIsReelLike(children[i])) return i;
    }
    return NSNotFound;
}


static id YTMGlassShortsDislikeInsert(id rail) {
    NSArray *children = YTMGlassDislikeGet(rail, @"yogaChildren");
    NSUInteger index = YTMGlassShortsLikeIndex(children);
    if (index == NSNotFound) return nil;
    id node = objc_getAssociatedObject(rail, YTMGlassShortsDislikeNodeAssociation);
    if (node != nil) {
        if ([children indexOfObjectIdenticalTo:node] == NSNotFound)
            ((void (*)(id, SEL, id, NSUInteger))objc_msgSend)(rail, NSSelectorFromString(@"insertYogaChild:atIndex:"),
                                                             node, index + 1);
        return node;
    }
    UIView *(^block)(void) = ^UIView *{ return YTMGlassShortsDislikeMakeView(); };
    node = ((id (*)(id, SEL, id))objc_msgSend)([YTMGlassShortsDislikeNodeClass() alloc],
                                               NSSelectorFromString(@"initWithViewBlock:"), block);
    if (node == nil) return nil;
    ((void (*)(id, SEL))objc_msgSend)(node, NSSelectorFromString(@"enableYoga"));
    objc_setAssociatedObject(rail, YTMGlassShortsDislikeNodeAssociation, node, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void (*)(id, SEL, id, NSUInteger))objc_msgSend)(rail, NSSelectorFromString(@"insertYogaChild:atIndex:"),
                                                     node, index + 1);
    // The column adds subnodes from its layout; adding ours by hand drops the
    // buttons after it.
    SEL managesSelector = NSSelectorFromString(@"automaticallyManagesSubnodes");
    BOOL managed = [rail respondsToSelector:managesSelector] &&
        ((BOOL (*)(id, SEL))objc_msgSend)(rail, managesSelector);
    if (!managed) ((void (*)(id, SEL, id))objc_msgSend)(rail, NSSelectorFromString(@"addSubnode:"), node);
    return node;
}

static IMP OriginalNodeAddYogaChild;
static IMP OriginalNodeInsertYogaChild;
static IMP OriginalNodeSetYogaChildren;

// These hooks see every node YouTube adds, so they check a cached flag first.
static volatile BOOL YTMGlassShortsDislikeOn;

static void YTMGlassShortsRefreshFlag(void) {
    YTMGlassShortsDislikeOn = YTMGlassFeatureEnabled(YTMGlassShortsDislikeKey);
}

static NSUInteger YTMGlassShortsOurIndex(id rail) {
    id node = objc_getAssociatedObject(rail, YTMGlassShortsDislikeNodeAssociation);
    return node == nil ? NSNotFound : [YTMGlassDislikeGet(rail, @"yogaChildren") indexOfObjectIdenticalTo:node];
}

// Our node goes in while YouTube builds the column, right after Like, so the
// first layout already has it. YouTube's later inserts use its own indexes,
// which are shifted past our node so its order is kept.
static void YTMGlassShortsAfterChange(id rail) {
    if (!YTMGlassShortsDislikeOn) return;
    if (YTMGlassShortsDislikeInsert(rail) != nil) YTMGlassDebugLog(@"ryd", @"shorts inserted at build");
}

// YouTube Music: a count node goes after the thumbs-down while Music builds
// the dislike button, so its own layout makes the pill wide enough.
static volatile BOOL YTMGlassMusicDislikeOn;
static NSSet<NSString *> *YTMGlassMusicDislikeLabelSet;
static NSString *YTMGlassMusicDislikeCountText;
static const void *YTMGlassMusicDislikeNodeAssociation = &YTMGlassMusicDislikeNodeAssociation;
static const NSInteger YTMGlassMusicDislikeLabelTag = 0x52594434;

static UIFont *YTMGlassMusicDislikeFont(id container) {
    // The like count's font, from the like half next to this one.
    id row = YTMGlassDislikeGet(container, @"supernode");
    for (int up = 0; up < 3 && row != nil; up++, row = YTMGlassDislikeGet(row, @"supernode")) {
        id text = YTMGlassFindTextNode(row, 0);
        if (text != nil && text != container) {
            NSAttributedString *string = ((id (*)(id, SEL))objc_msgSend)(text, @selector(attributedText));
            if ([string isKindOfClass:NSAttributedString.class] && string.length) {
                UIFont *font = [string attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
                if ([font isKindOfClass:UIFont.class]) return font;
            }
        }
    }
    return [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
}

static void YTMGlassMusicDislikeSize(id node, UILabel *label) {
    // The gap after the icon lives inside the node; yoga's margin order here
    // doesn't put it on the leading side.
    static const CGFloat lead = 8.0;
    [label sizeToFit];
    id style = YTMGlassDislikeGet(node, @"style");
    YTMGlassRYDDimension width = {1, lead + ceil(CGRectGetWidth(label.bounds))};
    YTMGlassRYDDimension height = {1, ceil(CGRectGetHeight(label.bounds))};
    YTMGlassRYDDimension zero = {1, 0.0};
    YTMGlassRYDDimension gap = {1, 0.0};
    YTMGlassRYDDimension end = {1, 10.0};
    SEL setWidth = NSSelectorFromString(@"setWidth:"), setHeight = NSSelectorFromString(@"setHeight:");
    SEL setMargin = NSSelectorFromString(@"setMargin:");
    if ([style respondsToSelector:setWidth]) ((void (*)(id, SEL, YTMGlassRYDDimension))objc_msgSend)(style, setWidth, width);
    if ([style respondsToSelector:setHeight]) ((void (*)(id, SEL, YTMGlassRYDDimension))objc_msgSend)(style, setHeight, height);
    if ([style respondsToSelector:setMargin]) {
        YTMGlassRYDInsets margin = {zero, gap, zero, end};
        ((void (*)(id, SEL, YTMGlassRYDInsets))objc_msgSend)(style, setMargin, margin);
    }
}

static void YTMGlassMusicDislikeInsert(id container) {
    NSArray *children = YTMGlassDislikeGet(container, @"yogaChildren");
    id node = objc_getAssociatedObject(container, YTMGlassMusicDislikeNodeAssociation);
    if (node != nil) {
        if ([children indexOfObjectIdenticalTo:node] == NSNotFound) {
            ((void (*)(id, SEL, id, NSUInteger))objc_msgSend)(container, NSSelectorFromString(@"insertYogaChild:atIndex:"),
                                                             node, children.count);
        }
        return;
    }
    NSString *text = YTMGlassMusicDislikeCountText;
    if (text.length == 0) return;
    UIFont *font = YTMGlassMusicDislikeFont(container);
    UILabel *sizing = [UILabel new];
    sizing.font = font;
    sizing.text = text;
    UIView *(^block)(void) = ^UIView *{
        UILabel *label = [UILabel new];
        label.tag = YTMGlassMusicDislikeLabelTag;
        label.font = font;
        label.text = text;
        label.textColor = UIColor.whiteColor;
        label.textAlignment = NSTextAlignmentRight;
        label.userInteractionEnabled = NO;
        return label;
    };
    Class nodeClass = NSClassFromString(@"ASDisplayNode");
    node = ((id (*)(id, SEL, id))objc_msgSend)([nodeClass alloc], NSSelectorFromString(@"initWithViewBlock:"), block);
    if (node == nil) return;
    ((void (*)(id, SEL))objc_msgSend)(node, NSSelectorFromString(@"enableYoga"));
    YTMGlassMusicDislikeSize(node, sizing);
    objc_setAssociatedObject(container, YTMGlassMusicDislikeNodeAssociation, node, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void (*)(id, SEL, id, NSUInteger))objc_msgSend)(container, NSSelectorFromString(@"insertYogaChild:atIndex:"),
                                                     node, children.count);
    SEL managesSelector = NSSelectorFromString(@"automaticallyManagesSubnodes");
    BOOL managed = [container respondsToSelector:managesSelector] &&
        ((BOOL (*)(id, SEL))objc_msgSend)(container, managesSelector);
    if (!managed) ((void (*)(id, SEL, id))objc_msgSend)(container, NSSelectorFromString(@"addSubnode:"), node);
    YTMGlassDebugLog(@"ryd", @"music inserted %@ into %@", text, NSStringFromClass([container class]));
}

// At build time Music hasn't set the button's accessibility label yet, so the
// label is looked for in the element's data instead (only for containers that
// hold a single icon, and cached per node).
static const void *YTMGlassMusicDislikeMatchAssociation = &YTMGlassMusicDislikeMatchAssociation;

static BOOL YTMGlassIsMusicDislikeContainer(id node) {
    if (!YTMGlassMusicDislikeOn || ![NSStringFromClass([node class]) isEqualToString:@"ELMContainerNode"]) return NO;
    NSNumber *cached = objc_getAssociatedObject(node, YTMGlassMusicDislikeMatchAssociation);
    if (cached != nil) return cached.boolValue;
    NSString *label = [node respondsToSelector:@selector(accessibilityLabel)]
        ? ((NSString *(*)(id, SEL))objc_msgSend)(node, @selector(accessibilityLabel)) : nil;
    BOOL match = NO;
    if (label.length) {
        match = [YTMGlassMusicDislikeLabelSet containsObject:label];
    } else {
        NSArray *kids = YTMGlassDislikeGet(node, @"yogaChildren");
        id first = kids.firstObject;
        if (first != nil && [NSStringFromClass([first class]) isEqualToString:@"ELMImageNode"]) {
            id element = YTMGlassDislikeGet(node, @"element");
            NSString *text = [element respondsToSelector:NSSelectorFromString(@"protoText")]
                ? ((id (*)(id, SEL))objc_msgSend)(element, NSSelectorFromString(@"protoText")) : nil;
            if ([text isKindOfClass:NSString.class]) {
                for (NSString *candidate in YTMGlassMusicDislikeLabelSet) {
                    if ([text containsString:candidate]) { match = YES; break; }
                }
                static int logged;
                if (logged++ < 3) {
                    id childElement = YTMGlassDislikeGet(first, @"element");
                    NSString *childText = [childElement respondsToSelector:NSSelectorFromString(@"protoText")]
                        ? ((id (*)(id, SEL))objc_msgSend)(childElement, NSSelectorFromString(@"protoText")) : nil;
                    id image = [first respondsToSelector:@selector(image)] ? [first image] : nil;
                    YTMGlassDebugLog(@"ryd", @"build proto match=%d len=%lu child=%@ image=%@ acc=%@", match, (unsigned long)text.length,
                        [[childText substringToIndex:MIN((NSUInteger)400, childText.length)] stringByReplacingOccurrencesOfString:@"\n" withString:@" "],
                        image, [first respondsToSelector:@selector(accessibilityIdentifier)] ? [first accessibilityIdentifier] : @"-");
                }
            } else {
                return NO;
            }
        } else {
            return NO;
        }
    }
    objc_setAssociatedObject(node, YTMGlassMusicDislikeMatchAssociation, @(match), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return match;
}

// Music sets the button's label when it applies the element's properties,
// before the first layout; the count node goes in right then.
static IMP OriginalMusicApplyProperties;
static void YTMGlassMusicApplyProperties(id self, SEL _cmd) {
    if (OriginalMusicApplyProperties != NULL) ((void (*)(id, SEL))OriginalMusicApplyProperties)(self, _cmd);
    if (!YTMGlassMusicDislikeOn) return;
    objc_setAssociatedObject(self, YTMGlassMusicDislikeMatchAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!YTMGlassIsMusicDislikeContainer(self)) return;
    YTMGlassMusicDislikeInsert(self);
    YTMGlassDislikeRelayout(self);
}

void YTMGlassMusicDislikeSetState(NSSet<NSString *> *labels, NSString *countText) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        YTMGlassInstallInstanceHook(@"ELMContainerNode", @"controllerDidApplyProperties",
                                  (IMP)YTMGlassMusicApplyProperties, &OriginalMusicApplyProperties);
    });
    YTMGlassMusicDislikeLabelSet = [labels copy];
    YTMGlassMusicDislikeCountText = [countText copy];
    YTMGlassMusicDislikeOn = labels.count > 0 && countText.length > 0;
}

static void YTMGlassNodeAddYogaChild(id receiver, SEL selector, id child) {
    if (OriginalNodeAddYogaChild != NULL) ((void (*)(id, SEL, id))OriginalNodeAddYogaChild)(receiver, selector, child);
    if (YTMGlassShortsDislikeOn && YTMGlassIsReelLike(child)) YTMGlassShortsAfterChange(receiver);
    if (YTMGlassMusicDislikeOn && child != objc_getAssociatedObject(receiver, YTMGlassMusicDislikeNodeAssociation) &&
        YTMGlassIsMusicDislikeContainer(receiver)) YTMGlassMusicDislikeInsert(receiver);
}

static void YTMGlassNodeInsertYogaChild(id receiver, SEL selector, id child, NSUInteger index) {
    id ours = YTMGlassShortsDislikeOn ? objc_getAssociatedObject(receiver, YTMGlassShortsDislikeNodeAssociation) : nil;
    if (ours != nil && child != ours) {
        NSUInteger position = YTMGlassShortsOurIndex(receiver);
        if (position != NSNotFound && index >= position) index++;
    }
    if (OriginalNodeInsertYogaChild != NULL)
        ((void (*)(id, SEL, id, NSUInteger))OriginalNodeInsertYogaChild)(receiver, selector, child, index);
    if (YTMGlassShortsDislikeOn && child != ours && YTMGlassIsReelLike(child)) YTMGlassShortsAfterChange(receiver);
    if (YTMGlassMusicDislikeOn && child != objc_getAssociatedObject(receiver, YTMGlassMusicDislikeNodeAssociation) &&
        YTMGlassIsMusicDislikeContainer(receiver)) YTMGlassMusicDislikeInsert(receiver);
}

static void YTMGlassNodeSetYogaChildren(id receiver, SEL selector, NSArray *children) {
    if (OriginalNodeSetYogaChildren != NULL) ((void (*)(id, SEL, id))OriginalNodeSetYogaChildren)(receiver, selector, children);
    if (YTMGlassMusicDislikeOn && YTMGlassIsMusicDislikeContainer(receiver)) YTMGlassMusicDislikeInsert(receiver);
    if (!YTMGlassShortsDislikeOn) return;
    for (id child in children) {
        if (YTMGlassIsReelLike(child)) {
            YTMGlassShortsAfterChange(receiver);
            return;
        }
    }
}

static void YTMGlassShortsDislikeShow(UIView *likeView, NSNumber *count) {
    id likeNode = YTMGlassDislikeGet(likeView, @"keepalive_node");
    id rail = YTMGlassDislikeGet(likeNode, @"supernode");
    BOOL late = objc_getAssociatedObject(rail, YTMGlassShortsDislikeNodeAssociation) == nil;
    id node = YTMGlassShortsDislikeInsert(rail);
    if (node == nil) return;
    UIView *view = YTMGlassDislikeGet(node, @"view");
    UILabel *label = [view viewWithTag:YTMGlassShortsDislikeLabelTag];
    label.text = count != nil ? YTMGlassDislikeText(count.longLongValue) : YTMGlassLocalized(@"Dislike");
    view.accessibilityLabel = count != nil ? [NSString stringWithFormat:@"%@ dislikes", label.text] : label.text;
    NSString *videoID = objc_getAssociatedObject(likeView, YTMGlassDislikeVideoAssociation);
    objc_setAssociatedObject(view, YTMGlassShortsViewVideoAssociation, videoID, OBJC_ASSOCIATION_COPY_NONATOMIC);
    ((UIImageView *)[view viewWithTag:YTMGlassShortsDislikeIconTag]).image =
        YTMGlassShortsDislikeIcon(videoID != nil && [YTMGlassDislikedVideos containsObject:videoID]);
    if (YTMGlassShortsDislikeViews == nil) YTMGlassShortsDislikeViews = [NSHashTable weakObjectsHashTable];
    [YTMGlassShortsDislikeViews addObject:view];
    if (!late) return;
    // Fallback if the column got past layout without us.
    YTMGlassDebugLog(@"ryd", @"shorts inserted late rail=%p", rail);
    YTMGlassDislikeRelayout(node);
    for (id current = rail; current != nil; current = YTMGlassDislikeGet(current, @"supernode")) {
        [(UIView *)YTMGlassDislikeGet(current, @"view") setNeedsLayout];
        SEL layoutIfNeeded = NSSelectorFromString(@"layoutIfNeeded");
        if ([current respondsToSelector:layoutIfNeeded]) ((void (*)(id, SEL))objc_msgSend)(current, layoutIfNeeded);
    }
}

static void YTMGlassDislikeFetch(NSString *videoID) {
    NSString *address = [@"https://returnyoutubedislikeapi.com/votes?videoId="
        stringByAppendingString:[videoID stringByAddingPercentEncodingWithAllowedCharacters:
                                 NSCharacterSet.URLQueryAllowedCharacterSet]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:address]];
    request.timeoutInterval = 10.0;
    [[NSURLSession.sharedSession dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        id dislikes = [json isKindOfClass:NSDictionary.class] ? json[@"dislikes"] : nil;
        YTMGlassDebugLog(@"ryd", @"fetch video=%@ status=%ld dislikes=%@ error=%@", videoID,
                       (long)[(NSHTTPURLResponse *)response statusCode], dislikes, error.localizedDescription ?: @"-");
        if (![dislikes isKindOfClass:NSNumber.class]) return;
        [YTMGlassDislikeCounts setObject:dislikes forKey:videoID];
        dispatch_async(dispatch_get_main_queue(), ^{
            for (UIView *stat in YTMGlassStatViews.allObjects) YTMGlassStatSetCount(stat);
            NSArray<UIView *> *views;
            @synchronized (YTMGlassDislikeWaiting) {
                views = YTMGlassDislikeWaiting[videoID].allObjects;
                [YTMGlassDislikeWaiting removeObjectForKey:videoID];
            }
            for (UIView *view in views) {
                if (view.window != nil &&
                    [objc_getAssociatedObject(view, YTMGlassDislikeVideoAssociation) isEqualToString:videoID]) {
                    if ([view.accessibilityIdentifier isEqualToString:@"id.reel_like_button"]) {
                        YTMGlassShortsDislikeShow(view, dislikes);
                    } else {
                        YTMGlassDislikeShow(view, dislikes);
                    }
                }
            }
        });
    }] resume];
}

// The iPhone bar puts the count in the line under the title, not on a
// button. The dislike button can be moved into ⋯ there, so the like button
// can start it too.
static BOOL YTMGlassInFixedActionBar(UIView *view) {
    for (UIView *ancestor = view.superview; ancestor != nil; ancestor = ancestor.superview) {
        if ([ancestor.accessibilityIdentifier containsString:@"non_scrollable_action_bar"]) return YES;
    }
    return NO;
}

void YTMGlassReturnDislikeConsiderView(UIView *view) {
    if (view.window == nil) return;
    NSString *identifier = view.accessibilityIdentifier;
    BOOL shorts = [identifier isEqualToString:@"id.reel_like_button"];
    const BOOL fixedLike = [identifier isEqualToString:@"id.video.like.button"] && YTMGlassInFixedActionBar(view);
    if (shorts) {
        if (!YTMGlassFeatureEnabled(YTMGlassShortsDislikeKey)) return;
    } else if ((![identifier isEqualToString:@"id.video.dislike.button"] && !fixedLike) ||
               !YTMGlassFeatureEnabled(YTMGlassReturnDislikeKey) ||
               YTMGlassFeatureEnabled(@"YTMGlass.Preference.ActionBar.DislikeHidden")) {
        return;
    }
    NSString *videoID = YTMGlassDislikeVideoID(view);
    if (videoID.length == 0) return;
    if (!shorts) YTMGlassCurrentWatchVideo = [videoID copy];
    objc_setAssociatedObject(view, YTMGlassDislikeVideoAssociation, videoID, OBJC_ASSOCIATION_COPY_NONATOMIC);
    // Shorts: make room right away so the button doesn't pop in after the fetch.
    if (shorts) YTMGlassShortsDislikeShow(view, nil);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        YTMGlassDislikeCounts = [NSCache new];
        YTMGlassDislikeCounts.countLimit = 200;
        YTMGlassDislikeWaiting = [NSMutableDictionary dictionary];
    });
    NSNumber *cached = [YTMGlassDislikeCounts objectForKey:videoID];
    if (cached != nil) {
        if (shorts) YTMGlassShortsDislikeShow(view, cached);
        else YTMGlassDislikeShow(view, cached);
        return;
    }
    BOOL first;
    @synchronized (YTMGlassDislikeWaiting) {
        NSHashTable *views = YTMGlassDislikeWaiting[videoID];
        first = views == nil;
        if (first) views = YTMGlassDislikeWaiting[videoID] = [NSHashTable weakObjectsHashTable];
        [views addObject:view];
    }
    if (first) YTMGlassDislikeFetch(videoID);
}

// Every like, dislike and removal goes through YouTube's like service, from
// the watch page, fullscreen and Shorts.
static __weak id YTMGlassLikeService;
static IMP OriginalLikeRequest;
static IMP OriginalLikeRequestDispatch;
static IMP OriginalLikeServiceInit;

static id YTMGlassLikeServiceInit(id receiver, SEL selector, id account) {
    id service = ((id (*)(id, SEL, id))OriginalLikeServiceInit)(receiver, selector, account);
    YTMGlassLikeService = service;
    return service;
}

static NSString *YTMGlassLikeTargetVideoID(id target) {
    for (NSString *name in @[@"videoId", @"videoID"]) {
        id value = YTMGlassDislikeGet(target, name);
        if ([value isKindOfClass:NSString.class] && [value length] != 0) return value;
    }
    return nil;
}

// ---- Vote submission (off by default). Only a random ID, the video ID and the
// vote are sent. The API asks for a small proof of work before it takes votes.
static NSString *const YTMGlassVotesKey = @"YTMGlass.Preference.ActionBar.ReturnDislikeVotes";
static NSString *const YTMGlassRYDUserKey = @"YTMGlass.Cache.RYDUserID";
static NSString *const YTMGlassRYDRegisteredKey = @"YTMGlass.Cache.RYDRegistered";

static dispatch_queue_t YTMGlassVoteQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("com.ytmglass.ryd-votes", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

static NSString *YTMGlassRYDUserID(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *user = [defaults stringForKey:YTMGlassRYDUserKey];
    if (user.length == 36) return user;
    static const char letters[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
    char buffer[37] = {0};
    for (int i = 0; i < 36; i++) buffer[i] = letters[arc4random_uniform((uint32_t)(sizeof letters - 1))];
    user = @(buffer);
    [defaults setObject:user forKey:YTMGlassRYDUserKey];
    [defaults setBool:NO forKey:YTMGlassRYDRegisteredKey];
    return user;
}

static id YTMGlassRYDRequest(NSString *method, NSString *path, NSDictionary *body, NSInteger *status) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:[@"https://returnyoutubedislikeapi.com" stringByAppendingString:path]]];
    request.HTTPMethod = method;
    request.timeoutInterval = 15.0;
    if (body != nil) {
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    }
    __block id result = nil;
    __block NSInteger code = 0;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [[NSURLSession.sharedSession dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, __unused NSError *error) {
        code = [(NSHTTPURLResponse *)response statusCode];
        if (data.length != 0) result = [NSJSONSerialization JSONObjectWithData:data
                                                                       options:NSJSONReadingFragmentsAllowed error:nil];
        dispatch_semaphore_signal(done);
    }] resume];
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)));
    if (status != NULL) *status = code;
    return result;
}

// Finds a 4-byte prefix whose SHA-512 with the challenge starts with enough zero bits.
static NSString *YTMGlassRYDSolve(NSDictionary *puzzle) {
    if (![puzzle isKindOfClass:NSDictionary.class]) return nil;
    NSData *challenge = [[NSData alloc] initWithBase64EncodedString:puzzle[@"challenge"] ?: @"" options:0];
    NSInteger difficulty = [puzzle[@"difficulty"] integerValue];
    if (challenge.length == 0 || difficulty <= 0 || difficulty > 30) return nil;
    uint8_t buffer[20] = {0};
    memcpy(buffer + 4, challenge.bytes, MIN((NSUInteger)16, challenge.length));
    uint64_t limit = ((uint64_t)1 << difficulty) * 5;
    uint8_t hash[CC_SHA512_DIGEST_LENGTH];
    for (uint64_t attempt = 0; attempt < limit && attempt <= UINT32_MAX; attempt++) {
        uint32_t value = (uint32_t)attempt;
        buffer[0] = value & 0xff; buffer[1] = (value >> 8) & 0xff;
        buffer[2] = (value >> 16) & 0xff; buffer[3] = (value >> 24) & 0xff;
        CC_SHA512(buffer, sizeof buffer, hash);
        NSInteger zeros = 0;
        for (int i = 0; i < CC_SHA512_DIGEST_LENGTH; i++) {
            if (hash[i] == 0) { zeros += 8; continue; }
            zeros += __builtin_clz((unsigned int)hash[i]) - 24;
            break;
        }
        if (zeros >= difficulty) return [[NSData dataWithBytes:buffer length:4] base64EncodedStringWithOptions:0];
    }
    return nil;
}

static BOOL YTMGlassRYDRegister(NSString *user) {
    NSString *path = [@"/puzzle/registration?userId=" stringByAppendingString:user];
    NSString *solution = YTMGlassRYDSolve(YTMGlassRYDRequest(@"GET", path, nil, NULL));
    if (solution == nil) return NO;
    id result = YTMGlassRYDRequest(@"POST", path, @{@"solution": solution}, NULL);
    BOOL ok = [result isKindOfClass:NSNumber.class] && [result boolValue];
    [NSUserDefaults.standardUserDefaults setBool:ok forKey:YTMGlassRYDRegisteredKey];
    YTMGlassDebugLog(@"ryd", @"vote register ok=%d", ok);
    return ok;
}

static void YTMGlassRYDSubmitVote(NSString *videoID, NSInteger value) {
    dispatch_async(YTMGlassVoteQueue(), ^{
        NSString *user = YTMGlassRYDUserID();
        if (![NSUserDefaults.standardUserDefaults boolForKey:YTMGlassRYDRegisteredKey] && !YTMGlassRYDRegister(user)) return;
        for (int attempt = 0; attempt < 2; attempt++) {
            NSInteger code = 0;
            id puzzle = YTMGlassRYDRequest(@"POST", @"/interact/vote",
                                         @{@"userId": user, @"videoId": videoID, @"value": @(value)}, &code);
            if (code == 401 && attempt == 0 && YTMGlassRYDRegister(user)) continue;
            NSString *solution = YTMGlassRYDSolve(puzzle);
            if (solution == nil) {
                YTMGlassDebugLog(@"ryd", @"vote video=%@ value=%ld status=%ld no puzzle", videoID, (long)value, (long)code);
                return;
            }
            id result = YTMGlassRYDRequest(@"POST", @"/interact/confirmVote",
                                         @{@"userId": user, @"videoId": videoID, @"solution": solution}, &code);
            YTMGlassDebugLog(@"ryd", @"vote video=%@ value=%ld confirmed=%@ status=%ld", videoID, (long)value,
                           result, (long)code);
            return;
        }
    });
}

// ---- Count and Shorts state follow the user's own like, dislike or removal.
static NSMutableDictionary<NSString *, NSNumber *> *YTMGlassLastLikeStatus;

static void YTMGlassDislikeAdjust(NSString *videoID, NSInteger delta) {
    NSNumber *cached = [YTMGlassDislikeCounts objectForKey:videoID];
    if (cached == nil || delta == 0) return;
    NSNumber *updated = @(MAX(0LL, cached.longLongValue + delta));
    [YTMGlassDislikeCounts setObject:updated forKey:videoID];
    for (UIView *stat in YTMGlassStatViews.allObjects) YTMGlassStatSetCount(stat);
    for (UIView *view in YTMGlassWatchDislikeViews.allObjects) {
        if (view.window != nil && [objc_getAssociatedObject(view, YTMGlassDislikeVideoAssociation) isEqualToString:videoID]) {
            YTMGlassDislikeShow(view, updated);
        }
    }
    for (UIView *view in YTMGlassShortsDislikeViews.allObjects) {
        if (![objc_getAssociatedObject(view, YTMGlassShortsViewVideoAssociation) isEqualToString:videoID]) continue;
        UILabel *label = [view viewWithTag:YTMGlassShortsDislikeLabelTag];
        label.text = YTMGlassDislikeText(updated.longLongValue);
    }
}

static void YTMGlassLikeRequested(id service, int status, id target) {
    YTMGlassLikeService = service;
    NSString *videoID = YTMGlassLikeTargetVideoID(target);
    YTMGlassDebugLog(@"ryd", @"like request status=%d video=%@", status, videoID ?: @"-");
    if (videoID.length == 0 || status < 0 || status > 2) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (YTMGlassLastLikeStatus == nil) YTMGlassLastLikeStatus = [NSMutableDictionary dictionary];
        if (YTMGlassDislikedVideos == nil) YTMGlassDislikedVideos = [NSMutableSet set];
        BOOL wasDisliked = [YTMGlassDislikedVideos containsObject:videoID] ||
            [YTMGlassLastLikeStatus[videoID] intValue] == 1;
        if (YTMGlassLastLikeStatus[videoID] != nil && [YTMGlassLastLikeStatus[videoID] intValue] == status) return;
        YTMGlassLastLikeStatus[videoID] = @(status);
        BOOL disliked = status == 1;
        if (disliked) [YTMGlassDislikedVideos addObject:videoID];
        else [YTMGlassDislikedVideos removeObject:videoID];
        YTMGlassDislikeAdjust(videoID, disliked && !wasDisliked ? 1 : (!disliked && wasDisliked ? -1 : 0));
        for (UIView *view in YTMGlassShortsDislikeViews.allObjects) {
            if ([objc_getAssociatedObject(view, YTMGlassShortsViewVideoAssociation) isEqualToString:videoID])
                ((UIImageView *)[view viewWithTag:YTMGlassShortsDislikeIconTag]).image = YTMGlassShortsDislikeIcon(disliked);
        }
        if (YTMGlassFeatureEnabled(YTMGlassVotesKey)) YTMGlassRYDSubmitVote(videoID, status == 0 ? 1 : (status == 1 ? -1 : 0));
    });
}

// Tapping the Shorts count dislikes the Short through YouTube's like service.
static void YTMGlassShortsDislikeTapped(UIView *view) {
    NSString *videoID = objc_getAssociatedObject(view, YTMGlassShortsViewVideoAssociation);
    id service = YTMGlassLikeService;
    Class targetClass = NSClassFromString(@"YTILikeTarget");
    if (videoID.length == 0 || service == nil || targetClass == Nil) {
        YTMGlassDebugLog(@"ryd", @"shorts tap video=%@ service=%d", videoID ?: @"-", service != nil);
        return;
    }
    [[UIImpactFeedbackGenerator.alloc initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    id target = [targetClass new];
    ((void (*)(id, SEL, id))objc_msgSend)(target, NSSelectorFromString(@"setVideoId:"), videoID);
    int status = [YTMGlassDislikedVideos containsObject:videoID] ? 2 : 1;
    void (^response)(id) = ^(__unused id result) {};
    void (^failure)(id) = ^(id error) { YTMGlassDebugLog(@"ryd", @"shorts dislike failed %@", error); };
    SEL request = NSSelectorFromString(
        @"makeRequestWithStatus:target:clickTrackingParams:queueContextParams:requestParams:responseBlock:errorBlock:");
    ((void (*)(id, SEL, int, id, id, id, id, id, id))objc_msgSend)(service, request, status, target, nil, nil, nil,
                                                                  response, failure);
}

static void YTMGlassLikeRequest(id receiver, SEL selector, int status, id target, id tracking, id queue, id params,
                              id response, id error) {
    YTMGlassLikeService = receiver;
    ((void (*)(id, SEL, int, id, id, id, id, id, id))OriginalLikeRequest)(receiver, selector, status, target, tracking,
                                                                         queue, params, response, error);
}

static void YTMGlassLikeRequestDispatch(id receiver, SEL selector, int status, id target, id tracking, id queue,
                                      id params, int dispatch, id response, id error) {
    YTMGlassLikeRequested(receiver, status, target);
    ((void (*)(id, SEL, int, id, id, id, id, int, id, id))OriginalLikeRequestDispatch)(
        receiver, selector, status, target, tracking, queue, params, dispatch, response, error);
}

void YTMGlassInstallReturnDislikeHooks(void) {
    YTMGlassShortsRefreshFlag();
    [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:nil
                                                     queue:nil usingBlock:^(__unused NSNotification *note) {
        YTMGlassShortsRefreshFlag();
    }];
    YTMGlassInstallInstanceHook(@"YTLikeServiceImpl", @"initWithAccountID:",
                              (IMP)YTMGlassLikeServiceInit, &OriginalLikeServiceInit);
    YTMGlassInstallInstanceHook(@"YTLikeServiceImpl",
        @"makeRequestWithStatus:target:clickTrackingParams:queueContextParams:requestParams:responseBlock:errorBlock:",
        (IMP)YTMGlassLikeRequest, &OriginalLikeRequest);
    YTMGlassInstallInstanceHook(@"YTLikeServiceImpl",
        @"makeRequestWithStatus:target:clickTrackingParams:queueContextParams:requestParams:requestDispatchType:responseBlock:errorBlock:",
        (IMP)YTMGlassLikeRequestDispatch, &OriginalLikeRequestDispatch);
    YTMGlassInstallInstanceHook(@"YTRollingNumberNode", @"updateRollingNumberView",
                              (IMP)YTMGlassRollingUpdate, &OriginalRollingUpdate);
    YTMGlassInstallInstanceHook(@"YTRollingNumberNode", @"prepareInitialRollingNumberView",
                              (IMP)YTMGlassRollingPrepare, &OriginalRollingPrepare);
    YTMGlassInstallInstanceHook(@"YTRollingNumberNode", @"layout",
                              (IMP)YTMGlassRollingLayout, &OriginalRollingLayout);
    YTMGlassInstallInstanceHook(@"YTRollingNumberNode", @"calculateSizeThatFits:",
                              (IMP)YTMGlassRollingSize, &OriginalRollingSize);
    YTMGlassInstallInstanceHook(@"ASDisplayNode", @"addYogaChild:",
                              (IMP)YTMGlassNodeAddYogaChild, &OriginalNodeAddYogaChild);
    YTMGlassInstallInstanceHook(@"ASDisplayNode", @"insertYogaChild:atIndex:",
                              (IMP)YTMGlassNodeInsertYogaChild, &OriginalNodeInsertYogaChild);
    YTMGlassInstallInstanceHook(@"ASDisplayNode", @"setYogaChildren:",
                              (IMP)YTMGlassNodeSetYogaChildren, &OriginalNodeSetYogaChildren);
}

// YouTube Music: the dislike half has no id, so MusicActionBar finds it by its
// accessibility label and passes the count it fetched.
void YTMGlassMusicDislikeShow(UIView *dislikeView, NSString *videoID, NSNumber *count) {
    if (dislikeView == nil || videoID.length == 0 || count == nil) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (YTMGlassDislikeCounts == nil) {
            YTMGlassDislikeCounts = [NSCache new];
            YTMGlassDislikeCounts.countLimit = 200;
        }
    });
    [YTMGlassDislikeCounts setObject:count forKey:videoID];
    objc_setAssociatedObject(dislikeView, YTMGlassDislikeVideoAssociation, videoID, OBJC_ASSOCIATION_COPY_NONATOMIC);
    YTMGlassDislikeShow(dislikeView, count);
}
