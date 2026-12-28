#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#include <string>
#include <vector>
#include <string.h>
#include <algorithm>

// The row under the song (Like, Lyrics, Comments, Save, Share, Download,
// Radio, Ask Music). Music sends it in the watch response as a list of
// buttons; hiding and reordering edits that list before Music reads it.

namespace {
struct PBField {
    uint64_t number;
    int type;
    uint64_t value;
    std::string bytes;
};

bool ReadVarint(const std::string &data, size_t &index, uint64_t &out) {
    out = 0;
    for (int shift = 0; shift < 64 && index < data.size(); shift += 7) {
        const uint8_t byte = (uint8_t)data[index++];
        out |= (uint64_t)(byte & 0x7f) << shift;
        if ((byte & 0x80) == 0) return true;
    }
    return false;
}

void WriteVarint(std::string &out, uint64_t value) {
    while (value >= 0x80) {
        out.push_back((char)((value & 0x7f) | 0x80));
        value >>= 7;
    }
    out.push_back((char)value);
}

bool PBParse(const std::string &data, std::vector<PBField> &fields) {
    size_t index = 0;
    while (index < data.size()) {
        uint64_t key;
        if (!ReadVarint(data, index, key)) return false;
        PBField field{key >> 3, (int)(key & 7), 0, std::string()};
        if (field.number == 0) return false;
        if (field.type == 0) {
            if (!ReadVarint(data, index, field.value)) return false;
        } else if (field.type == 2) {
            uint64_t length;
            if (!ReadVarint(data, index, length) || length > data.size() - index) return false;
            field.bytes = data.substr(index, (size_t)length);
            index += (size_t)length;
        } else if (field.type == 1 || field.type == 5) {
            const size_t size = field.type == 1 ? 8 : 4;
            if (size > data.size() - index) return false;
            field.bytes = data.substr(index, size);
            index += size;
        } else {
            return false;
        }
        fields.push_back(field);
    }
    return true;
}

std::string PBSerialize(const std::vector<PBField> &fields) {
    std::string out;
    for (const PBField &field : fields) {
        WriteVarint(out, (field.number << 3) | (uint64_t)field.type);
        if (field.type == 0) {
            WriteVarint(out, field.value);
        } else if (field.type == 2) {
            WriteVarint(out, field.bytes.size());
            out += field.bytes;
        } else {
            out += field.bytes;
        }
    }
    return out;
}
}  // namespace

static const uint64_t YTMGlassMusicBarButtonsField = 389155117;  // holds the repeated buttons (field 4)
static const uint64_t YTMGlassMusicAskField = 72;                 // "Ask Music", beside the bar
static const char YTMGlassMusicBarGuide[] = "youtube_outline_experimental/";

static bool YTMGlassHas(const std::string &data, const char *needle) {
    return memmem(data.data(), data.size(), needle, strlen(needle)) != NULL;
}

static bool YTMGlassHasDislikeIcon(const std::string &data) {
    return YTMGlassHas(data, "/thumb_down") || YTMGlassHas(data, "yt_outline_thumb_down_");
}

static NSString *YTMGlassMusicButtonName(const std::string &button) {
    // 9.x icons are "youtube_outline_experimental/<name>_", 8.x are "yt_outline_<name>_".
    if (YTMGlassHas(button, "/thumb_up_") || YTMGlassHas(button, "yt_outline_thumb_up_")) return @"Like";
    if (YTMGlassHas(button, "/quote_")) return @"Lyrics";
    if (YTMGlassHas(button, "/text_bubble_") || YTMGlassHas(button, "yt_outline_message_bubble_")) return @"Comments";
    if (YTMGlassHas(button, "/playlist_add_") || YTMGlassHas(button, "yt_outline_list_add_")) return @"Save";
    if (YTMGlassHas(button, "/share_") || YTMGlassHas(button, "yt_outline_share_")) return @"Share";
    if (YTMGlassHas(button, "/mix_") || YTMGlassHas(button, "yt_outline_youtube_mix_")) return @"Radio";
    if (YTMGlassHas(button, "Download")) return @"Download";
    return nil;
}

static bool YTMGlassHidden(NSString *name) {
    return name != nil &&
        YTMGlassFeatureEnabled([NSString stringWithFormat:@"YTMGlass.Preference.ActionBar.%@Hidden", name]);
}

// Return YouTube Dislike: the dislike button has the like button's layout
// (icon in field 2, text in field 3) but no text, so the count goes in field 3
// and Music draws it.
void YTMGlassMusicDislikeSetState(NSSet<NSString *> *labels, NSString *countText);
static NSMutableDictionary<NSString *, NSNumber *> *YTMGlassMusicDislikes;
static NSMutableDictionary<NSString *, dispatch_group_t> *YTMGlassMusicDislikePending;

static BOOL YTMGlassMusicDislikeEnabled(void) {
    return YTMGlassFeatureEnabled(@"YTMGlass.Preference.ActionBar.ReturnDislike");
}

void YTMGlassMusicDislikePrefetch(NSString *videoID) {
    if (videoID.length != 11 || !YTMGlassMusicDislikeEnabled()) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        YTMGlassMusicDislikes = [NSMutableDictionary dictionary];
        YTMGlassMusicDislikePending = [NSMutableDictionary dictionary];
    });
    dispatch_group_t group;
    @synchronized (YTMGlassMusicDislikes) {
        if (YTMGlassMusicDislikes[videoID] != nil || YTMGlassMusicDislikePending[videoID] != nil) return;
        group = dispatch_group_create();
        dispatch_group_enter(group);
        YTMGlassMusicDislikePending[videoID] = group;
        if (YTMGlassMusicDislikes.count > 300) [YTMGlassMusicDislikes removeAllObjects];
    }
    NSURL *url = [NSURL URLWithString:[@"https://returnyoutubedislikeapi.com/votes?videoId=" stringByAppendingString:videoID]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 6.0;
    [[NSURLSession.sharedSession dataTaskWithRequest:request
                                   completionHandler:^(NSData *data, __unused NSURLResponse *response, __unused NSError *error) {
        NSDictionary *json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        id dislikes = [json isKindOfClass:NSDictionary.class] ? json[@"dislikes"] : nil;
        @synchronized (YTMGlassMusicDislikes) {
            if ([dislikes respondsToSelector:@selector(longLongValue)]) YTMGlassMusicDislikes[videoID] = @([dislikes longLongValue]);
            [YTMGlassMusicDislikePending removeObjectForKey:videoID];
        }
        dispatch_group_leave(group);
    }] resume];
}

static NSNumber *YTMGlassMusicDislikeCount(NSString *videoID) {
    YTMGlassMusicDislikePrefetch(videoID);
    dispatch_group_t group;
    @synchronized (YTMGlassMusicDislikes) {
        NSNumber *cached = YTMGlassMusicDislikes[videoID];
        if (cached != nil) return cached;
        group = YTMGlassMusicDislikePending[videoID];
    }
    if (group == nil || NSThread.isMainThread) return nil;
    dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)));
    @synchronized (YTMGlassMusicDislikes) { return YTMGlassMusicDislikes[videoID]; }
}

// Same rounding as YouTube's counts: 1,565 -> 1.5K, 12,345 -> 12K.
static NSString *YTMGlassMusicCountText(long long count) {
    if (count < 1000) return [NSString stringWithFormat:@"%lld", count];
    NSArray *units = @[@"K", @"M", @"B"];
    double value = (double)count;
    NSUInteger unit = 0;
    value /= 1000.0;
    while (value >= 1000.0 && unit + 1 < units.count) { value /= 1000.0; unit++; }
    double rounded = value < 10.0 ? floor(value * 10.0) / 10.0 : floor(value);
    NSString *number = rounded == floor(rounded) ? [NSString stringWithFormat:@"%.0f", rounded]
                                                 : [NSString stringWithFormat:@"%.1f", rounded];
    return [number stringByAppendingString:units[unit]];
}

static std::string YTMGlassMusicVideoIDIn(const std::string &data) {
    // A field 1 string of 11 characters: the video id.
    for (size_t i = 0; i + 13 <= data.size(); i++) {
        if (data[i] != '\x0a' || data[i + 1] != '\x0b') continue;
        bool ok = true;
        for (size_t j = i + 2; j < i + 13 && ok; j++) {
            const char c = data[j];
            ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_';
        }
        if (ok) return data.substr(i + 2, 11);
    }
    return std::string();
}

// The dislike button's accessibility labels (both states), in the app's
// language, so the view can be found without an id.
static NSMutableSet<NSString *> *YTMGlassMusicDislikeLabels;
static NSString *YTMGlassMusicDislikeVideo;
static NSNumber *YTMGlassMusicDislikeValue;

static void YTMGlassCollectDislikeLabels(const std::string &message, int depth) {
    if (depth > 20 || !YTMGlassHasDislikeIcon(message)) return;
    std::vector<PBField> fields;
    if (!PBParse(message, fields)) return;
    bool isButton = false;
    for (PBField &field : fields) {
        if (field.number == 2 && field.type == 2 && field.bytes.size() < 80 && YTMGlassHasDislikeIcon(field.bytes)) isButton = true;
    }
    if (isButton) {
        for (PBField &field : fields) {
            if (field.number != 5 || field.type != 2 || field.bytes.empty() || field.bytes.size() > 200) continue;
            NSString *label = [[NSString alloc] initWithBytes:field.bytes.data() length:field.bytes.size()
                                                     encoding:NSUTF8StringEncoding];
            if (label.length) {
                @synchronized (YTMGlassMusicDislikeLabels) { [YTMGlassMusicDislikeLabels addObject:label]; }
            }
        }
        return;
    }
    for (PBField &field : fields) {
        if (field.type == 2) YTMGlassCollectDislikeLabels(field.bytes, depth + 1);
    }
}

__attribute__((unused)) static bool YTMGlassAddDislikeText(std::string &message, const std::string &text, int depth) {
    if (depth > 20 || !YTMGlassHasDislikeIcon(message)) return false;
    std::vector<PBField> fields;
    if (!PBParse(message, fields)) return false;
    size_t iconIndex = SIZE_MAX;
    bool hasText = false;
    for (size_t i = 0; i < fields.size(); i++) {
        if (fields[i].number == 2 && fields[i].type == 2 && YTMGlassHasDislikeIcon(fields[i].bytes)) iconIndex = i;
        if (fields[i].number == 3 && fields[i].type == 2) hasText = true;
    }
    if (iconIndex != SIZE_MAX && fields[iconIndex].bytes.size() < 80) {
        if (hasText) return false;
        fields.insert(fields.begin() + iconIndex + 1, PBField{3, 2, 0, text});
        message = PBSerialize(fields);
        return true;
    }
    bool changed = false;
    for (PBField &field : fields) {
        if (field.type == 2 && YTMGlassAddDislikeText(field.bytes, text, depth + 1)) changed = true;
    }
    if (changed) message = PBSerialize(fields);
    return changed;
}

static void YTMGlassApplyDislikes(PBField &likeButton) {
    if (!YTMGlassMusicDislikeEnabled()) return;
    const std::string videoID = YTMGlassMusicVideoIDIn(likeButton.bytes);
    if (videoID.empty()) return;
    NSNumber *count = YTMGlassMusicDislikeCount([NSString stringWithUTF8String:videoID.c_str()]);
    if (count == nil) {
        YTMGlassDebugLog(@"ryd", @"music no count yet for %s", videoID.c_str());
        return;
    }
    static dispatch_once_t once;
    dispatch_once(&once, ^{ YTMGlassMusicDislikeLabels = [NSMutableSet set]; });
    YTMGlassCollectDislikeLabels(likeButton.bytes, 0);
    NSString *video = [NSString stringWithUTF8String:videoID.c_str()];
    NSSet *labels;
    @synchronized (YTMGlassMusicDislikeLabels) { labels = [YTMGlassMusicDislikeLabels copy]; }
    YTMGlassMusicDislikeSetState(labels, YTMGlassMusicCountText(count.longLongValue));
    dispatch_async(dispatch_get_main_queue(), ^{
        YTMGlassMusicDislikeVideo = video;
        YTMGlassMusicDislikeValue = count;
    });
    YTMGlassDebugLog(@"ryd", @"music dislikes %s = %@ labels=%@", videoID.c_str(),
                   YTMGlassMusicCountText(count.longLongValue), YTMGlassMusicDislikeLabels);
}

static bool YTMGlassRewriteButtons(std::string &holder, NSArray *order, NSMutableArray *seen) {
    std::vector<PBField> fields;
    if (!PBParse(holder, fields)) return false;
    std::vector<PBField> buttons, rest;
    std::vector<NSString *> names;
    size_t firstButton = SIZE_MAX;
    for (size_t i = 0; i < fields.size(); i++) {
        if (fields[i].number == 4 && fields[i].type == 2) {
            if (firstButton == SIZE_MAX) firstButton = rest.size();
            buttons.push_back(fields[i]);
        } else {
            rest.push_back(fields[i]);
        }
    }
    if (buttons.size() < 2) return false;
    std::vector<std::pair<NSInteger, PBField>> kept;
    for (size_t i = 0; i < buttons.size(); i++) {
        NSString *name = YTMGlassMusicButtonName(buttons[i].bytes);
        [seen addObject:name ?: @"?"];
        if ([name isEqualToString:@"Download"] && YTMGlassDebugLogsEnabled()) {
            // Readable parts of the button, to see which command it carries.
            std::string text;
            for (char c : buttons[i].bytes) {
                if (c >= 32 && c < 127) text.push_back(c);
                else if (!text.empty() && text.back() != '|') text.push_back('|');
            }
            YTMGlassDebugLog(@"actionbar", @"download button %s", text.substr(0, 1500).c_str());
        }
        if ([name isEqualToString:@"Like"]) YTMGlassApplyDislikes(buttons[i]);
        if (YTMGlassHidden(name)) continue;
        NSUInteger index = name != nil ? [order indexOfObject:name] : NSNotFound;
        // Unknown buttons and ones missing from the order keep their place after the known ones.
        kept.push_back({index == NSNotFound ? (NSInteger)(1000 + i) : (NSInteger)index, buttons[i]});
    }
    std::stable_sort(kept.begin(), kept.end(), [](const auto &a, const auto &b) { return a.first < b.first; });
    std::vector<PBField> out(rest.begin(), rest.begin() + (firstButton == SIZE_MAX ? rest.size() : firstButton));
    for (auto &entry : kept) out.push_back(entry.second);
    out.insert(out.end(), rest.begin() + (firstButton == SIZE_MAX ? rest.size() : firstButton), rest.end());
    holder = PBSerialize(out);
    return true;
}

static bool YTMGlassRewriteMusicBar(std::string &message, int depth, NSArray *order, NSMutableArray *seen) {
    if (depth > 24 || (!YTMGlassHas(message, YTMGlassMusicBarGuide) && !YTMGlassHas(message, "yt_outline_"))) return false;
    std::vector<PBField> fields;
    if (!PBParse(message, fields)) return false;
    bool changed = false, holdsBar = false;
    for (PBField &field : fields) {
        if (field.type != 2 || field.bytes.size() < 16) continue;
        if (field.number == YTMGlassMusicBarButtonsField) {
            if (YTMGlassRewriteButtons(field.bytes, order, seen)) changed = true;
            continue;
        }
        if (YTMGlassRewriteMusicBar(field.bytes, depth + 1, order, seen)) {
            changed = true;
            if (YTMGlassHas(field.bytes, "video_action_bar.eml")) holdsBar = true;
        }
    }
    // Ask Music sits beside the bar, in the message that also holds the bar.
    if (holdsBar && YTMGlassHidden(@"Ask")) {
        std::vector<PBField> kept;
        for (PBField &field : fields) {
            if (field.number == YTMGlassMusicAskField && field.type == 2 && YTMGlassHas(field.bytes, "Ask")) continue;
            kept.push_back(field);
        }
        fields.swap(kept);
    }
    if (changed) message = PBSerialize(fields);
    return changed;
}

static NSData *YTMGlassMusicBarResponse(NSData *data) {
    if (data.length == 0 || memmem(data.bytes, data.length, "video_action_bar.eml", 20) == NULL) return data;
    NSArray *order = YTMGlassPreferenceObject(@"YTMGlass.Preference.ActionBar.Order");
    if (![order isKindOfClass:NSArray.class]) order = @[];
    NSMutableArray *seen = [NSMutableArray array];
    std::string message((const char *)data.bytes, data.length);
    if (!YTMGlassRewriteMusicBar(message, 0, order, seen)) return data;
    YTMGlassDebugLog(@"actionbar", @"music bar %@ order=%@", [seen componentsJoinedByString:@","],
                   [order componentsJoinedByString:@","]);
    return [NSData dataWithBytes:message.data() length:message.size()];
}

static IMP OriginalMusicWatchNextInit, OriginalMusicGetWatchInit;
static IMP OriginalMusicWatchNextMerge, OriginalMusicGetWatchMerge;
static id YTMGlassMusicWatchNextInit(id self, SEL _cmd, NSData *data, id registry, NSError **error) {
    return ((id (*)(id, SEL, NSData *, id, NSError **))OriginalMusicWatchNextInit)(
        self, _cmd, YTMGlassMusicBarResponse(data), registry, error);
}
// Songs opened from a link or the mini player come in a get_watch response
// (player + watch next together), and later updates are merged in.
static id YTMGlassMusicGetWatchInit(id self, SEL _cmd, NSData *data, id registry, NSError **error) {
    return ((id (*)(id, SEL, NSData *, id, NSError **))OriginalMusicGetWatchInit)(
        self, _cmd, YTMGlassMusicBarResponse(data), registry, error);
}
static void YTMGlassMusicWatchNextMerge(id self, SEL _cmd, NSData *data, id registry) {
    ((void (*)(id, SEL, NSData *, id))OriginalMusicWatchNextMerge)(self, _cmd, YTMGlassMusicBarResponse(data), registry);
}
static void YTMGlassMusicGetWatchMerge(id self, SEL _cmd, NSData *data, id registry) {
    ((void (*)(id, SEL, NSData *, id))OriginalMusicGetWatchMerge)(self, _cmd, YTMGlassMusicBarResponse(data), registry);
}


__attribute__((unused)) static UIView *YTMGlassFindLabeled(UIView *root, NSSet<NSString *> *labels, int depth) {
    if (depth > 14) return nil;
    for (UIView *child in root.subviews) {
        if (child.accessibilityLabel != nil && [labels containsObject:child.accessibilityLabel]) return child;
        UIView *found = YTMGlassFindLabeled(child, labels, depth + 1);
        if (found != nil) return found;
    }
    return nil;
}

// Dislike count after the thumbs-down. Music's element layout won't take a
// new child, so the count is a label in the pill, the pill is widened and the
// chips after it move over. Everything is worked out from the sizes Music
// gave, so running it on every layout pass never adds up.
static const void *YTMGlassBaseFrameKey = &YTMGlassBaseFrameKey;
static const void *YTMGlassSetFrameKey = &YTMGlassSetFrameKey;
static const NSInteger YTMGlassDislikeLabelTag = 0x52594431;

// The frame Music last set, from before our change.
__attribute__((unused)) static CGRect YTMGlassBaseFrame(UIView *view) {
    NSValue *base = objc_getAssociatedObject(view, YTMGlassBaseFrameKey);
    NSValue *mine = objc_getAssociatedObject(view, YTMGlassSetFrameKey);
    if (base == nil || mine == nil || !CGRectEqualToRect(view.frame, mine.CGRectValue)) {
        objc_setAssociatedObject(view, YTMGlassBaseFrameKey, [NSValue valueWithCGRect:view.frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return view.frame;
    }
    return base.CGRectValue;
}

__attribute__((unused)) static void YTMGlassSetFrame(UIView *view, CGRect frame) {
    if (!CGRectEqualToRect(view.frame, frame)) view.frame = frame;
    objc_setAssociatedObject(view, YTMGlassSetFrameKey, [NSValue valueWithCGRect:frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Keep the pill's rounded ends from stretching when it gets wider.
__attribute__((unused)) static void YTMGlassStretchMiddle(UIView *view) {
    if (view.layer.contents != nil) view.layer.contentsCenter = CGRectMake(0.45, 0.0, 0.1, 1.0);
    for (CALayer *sub in view.layer.sublayers) {
        if (sub.contents != nil && CGRectGetWidth(sub.frame) >= CGRectGetWidth(view.bounds) - 2.0) {
            sub.contentsCenter = CGRectMake(0.45, 0.0, 0.1, 1.0);
        }
    }
}

__attribute__((unused)) static UIView *YTMGlassLikeTextView(UIView *dislike) {
    for (UIView *sibling in dislike.superview.subviews) {
        if (sibling == dislike) continue;
        NSMutableArray *queue = [NSMutableArray arrayWithObject:sibling];
        while (queue.count) {
            UIView *v = queue.firstObject;
            [queue removeObjectAtIndex:0];
            id node = [v respondsToSelector:NSSelectorFromString(@"keepalive_node")] ? [v valueForKey:@"keepalive_node"] : nil;
            if ([NSStringFromClass([node class]) containsString:@"TextNode"]) return v;
            [queue addObjectsFromArray:v.subviews];
        }
    }
    return nil;
}

static const NSInteger YTMGlassDislikeExtensionTag = 0x52594432;

__attribute__((unused)) static void YTMGlassApplyDislikeLabel(UIView *bar, UIView *dislike, NSString *text) {
    UIView *cell = nil, *pillBackground = nil;
    for (UIView *v = dislike.superview; v != nil && v != bar; v = v.superview) {
        if (pillBackground == nil && v.layer.cornerRadius > 4.0) pillBackground = v;
        if ([NSStringFromClass(v.class) containsString:@"CollectionViewCell"]) { cell = v; break; }
    }
    UIView *content = cell.subviews.firstObject;
    if (cell == nil || pillBackground == nil || content == nil) return;
    UIView *extension = [content viewWithTag:YTMGlassDislikeExtensionTag];
    UILabel *label = [content viewWithTag:YTMGlassDislikeLabelTag];
    if (extension == nil) {
        extension = [UIView new];
        extension.tag = YTMGlassDislikeExtensionTag;
        extension.userInteractionEnabled = NO;
        [content insertSubview:extension atIndex:0];
        label = [UILabel new];
        label.tag = YTMGlassDislikeLabelTag;
        label.userInteractionEnabled = NO;
        [content addSubview:label];
    }
    // Match Music's "32M": same font and color as the like count.
    UIView *likeText = YTMGlassLikeTextView(dislike);
    id likeNode = likeText ? [likeText valueForKey:@"keepalive_node"] : nil;
    NSAttributedString *likeString = [likeNode respondsToSelector:@selector(attributedText)] ? [likeNode attributedText] : nil;
    UIFont *font = likeString.length ? [likeString attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] : nil;
    UIColor *color = likeString.length ? [likeString attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL] : nil;
    label.font = [font isKindOfClass:UIFont.class] ? font : [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    label.textColor = [color isKindOfClass:UIColor.class] ? color : UIColor.whiteColor;
    label.text = text;
    [label sizeToFit];
    const CGFloat delta = ceil(CGRectGetWidth(label.bounds)) + 10.0;

    // A piece of pill in the same color, joined to its right end.
    CGRect pill = [pillBackground convertRect:pillBackground.bounds toView:content];
    const CGFloat radius = pillBackground.layer.cornerRadius;
    // The pill's fill is a material only the screen draws, so copy its real
    // pixels: a thin empty slice just before the divider, stretched across.
    static const NSInteger sliceTag = 0x52594433;
    UIView *slice = [extension viewWithTag:sliceTag];
    if (slice == nil) {
        CGRect dislikeInPill = [dislike convertRect:dislike.bounds toView:pillBackground];
        CGRect sliceRect = CGRectMake(CGRectGetMinX(dislikeInPill) - 6.0, 0.0, 2.0, CGRectGetHeight(pillBackground.bounds));
        slice = [pillBackground resizableSnapshotViewFromRect:sliceRect afterScreenUpdates:NO withCapInsets:UIEdgeInsetsZero];
        if (slice != nil) {
            slice.tag = sliceTag;
            slice.userInteractionEnabled = NO;
            [extension addSubview:slice];
        }
    }
    extension.backgroundColor = slice != nil ? UIColor.clearColor : [UIColor colorWithWhite:1.0 alpha:0.1];
    extension.layer.cornerRadius = radius;
    extension.layer.cornerCurve = pillBackground.layer.cornerCurve;
    extension.frame = CGRectMake(CGRectGetMaxX(pill) - radius * 2.0, CGRectGetMinY(pill), radius * 2.0 + delta, CGRectGetHeight(pill));
    slice.frame = extension.bounds;
    // The pill's color is see-through, so cut its round end out of the
    // extension instead of drawing over it twice.
    CAShapeLayer *mask = [CAShapeLayer layer];
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:extension.bounds cornerRadius:radius];
    // The pill's end: square on the left, round on the right.
    [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.0, 0.0, radius * 2.0, CGRectGetHeight(pill))
                                           byRoundingCorners:UIRectCornerTopRight | UIRectCornerBottomRight
                                                 cornerRadii:CGSizeMake(radius, radius)]];
    mask.path = path.CGPath;
    mask.fillRule = kCAFillRuleEvenOdd;
    extension.layer.mask = mask;
    extension.layer.cornerRadius = 0.0;
    CGRect icon = [dislike convertRect:dislike.bounds toView:content];
    label.frame = CGRectMake(CGRectGetMaxX(icon) - 8.0, CGRectGetMidY(icon) - CGRectGetHeight(label.bounds) / 2.0,
                             CGRectGetWidth(label.bounds), CGRectGetHeight(label.bounds));

    // Make room: move the chips after this one over.
    if (![bar isKindOfClass:UIScrollView.class]) return;
    CGRect cellBase = YTMGlassBaseFrame(cell);
    for (UIView *other in bar.subviews) {
        if (other == cell || ![NSStringFromClass(other.class) containsString:@"CollectionViewCell"]) continue;
        CGRect base = YTMGlassBaseFrame(other);
        if (CGRectGetMinX(base) <= CGRectGetMinX(cellBase)) continue;
        base.origin.x += delta;
        YTMGlassSetFrame(other, base);
    }
    UIScrollView *scroll = (UIScrollView *)bar;
    static const void *contentKey = &contentKey;
    NSValue *seen = objc_getAssociatedObject(scroll, contentKey);
    CGSize size = scroll.contentSize;
    if (seen == nil || size.width != seen.CGSizeValue.width + delta) {
        objc_setAssociatedObject(scroll, contentKey, [NSValue valueWithCGSize:size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        size.width += delta;
        scroll.contentSize = size;
    }
}

__attribute__((unused)) static IMP OriginalActionBarLayout;
__attribute__((unused)) static void YTMGlassActionBarLayout(UIView *self, SEL _cmd) {
    if (OriginalActionBarLayout != NULL) ((void (*)(id, SEL))OriginalActionBarLayout)(self, _cmd);
    if (YTMGlassMusicDislikeVideo == nil || YTMGlassMusicDislikeValue == nil || !YTMGlassMusicDislikeEnabled() ||
        ![self.accessibilityIdentifier isEqualToString:@"id.video.scrollable_action_bar"]) return;
    NSSet *labels;
    @synchronized (YTMGlassMusicDislikeLabels) { labels = [YTMGlassMusicDislikeLabels copy]; }
    UIView *dislike = labels.count ? YTMGlassFindLabeled(self, labels, 0) : nil;
    if (dislike == nil) return;
    YTMGlassApplyDislikeLabel(self, dislike, YTMGlassMusicCountText(YTMGlassMusicDislikeValue.longLongValue));
}

void YTMGlassInstallMusicActionBarHooks(void) {
    BOOL ok = YTMGlassInstallInstanceHook(@"YTIWatchNextResponse", @"initWithData:extensionRegistry:error:",
                                        (IMP)YTMGlassMusicWatchNextInit, &OriginalMusicWatchNextInit);
    BOOL get = YTMGlassInstallInstanceHook(@"YTIGetWatchResponse", @"initWithData:extensionRegistry:error:",
                                         (IMP)YTMGlassMusicGetWatchInit, &OriginalMusicGetWatchInit);
    YTMGlassInstallInstanceHook(@"YTIWatchNextResponse", @"mergeFromData:extensionRegistry:",
                              (IMP)YTMGlassMusicWatchNextMerge, &OriginalMusicWatchNextMerge);
    YTMGlassInstallInstanceHook(@"YTIGetWatchResponse", @"mergeFromData:extensionRegistry:",
                              (IMP)YTMGlassMusicGetWatchMerge, &OriginalMusicGetWatchMerge);
    YTMGlassDownloadLog(@"music", @"get watch hook=%d", get);
    YTMGlassDownloadLog(@"music", @"action bar hook=%d", ok);
}
