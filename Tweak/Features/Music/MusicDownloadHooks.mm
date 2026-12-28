#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../Runtime/Localization.h"
#import "../Downloads/DownloadLog.h"
#import "../Downloads/DownloadCoordinator.h"
#import "../Downloads/SABRDownloader.h"
#import "../Downloads/StreamResolver.h"
#import "../../Settings/YTMGlassDownloadsController.h"
#import "../../UI/Notice.h"

#import <UIKit/UIKit.h>
#import <Photos/Photos.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <execinfo.h>
#import <mach-o/dyld.h>

// YouTube Music downloads: Music's own Download items (song ⋯ menu, the
// Download button under the player, album and playlist menus) start YTMGlass's
// downloader instead of the Premium offline flow.

static UIView *YTMGlassDownloadAnchor(id sender) {
    if ([sender isKindOfClass:UIView.class] && [(UIView *)sender window] != nil) return sender;
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.isKeyWindow) return window.rootViewController.view ?: window;
    }
    return UIApplication.sharedApplication.windows.firstObject;
}

// Without Premium the handler shows an upsell; as "Premium" it sends the
// offline command for the song or playlist ID, which is caught below.
static IMP OriginalUpsellPremium;
static BOOL YTMGlassUpsellPremium(id self, SEL _cmd) {
    if (YTMGlassDownloadsEnabled()) return YES;
    return OriginalUpsellPremium ? ((BOOL (*)(id, SEL))OriginalUpsellPremium)(self, _cmd) : NO;
}

static void YTMGlassMusicDownloadSong(NSString *videoID, UIView *anchor) {
    YTMGlassDownloadLog(@"musicdl", @"song %@", videoID);
    YTMGlassShowNotice(YTMGlassLocalized(@"Preparing download"));
    __weak UIView *weakAnchor = anchor;
    YTMGlassResolvePlayerResponse(videoID, ^(id response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (response == nil) {
                YTMGlassDownloadLog(@"musicdl", @"song %@ resolve failed: %@", videoID, error.localizedDescription);
                YTMGlassShowNotice(YTMGlassLocalized(@"Download unavailable"));
                return;
            }
            [YTMGlassDownloadCoordinator.sharedCoordinator showDownloadMenuForResponse:response
                                                                          sourceView:weakAnchor ?: YTMGlassDownloadAnchor(nil)];
        });
    });
}

static void YTMGlassMusicDownloadPlaylist(NSString *playlistID, __unused NSString *title, UIView *anchor) {
    YTMGlassDownloadLog(@"musicdl", @"playlist %@", playlistID);
    YTMGlassShowNotice(YTMGlassLocalized(@"Preparing download"));
    __weak UIView *weakAnchor = anchor;
    YTMGlassFetchPlaylistItems(playlistID, ^(NSArray<NSDictionary *> *items) {
        if (items.count == 0) {
            YTMGlassShowNotice(YTMGlassLocalized(@"Download unavailable"));
            return;
        }
        // The menu text is its first row, not the playlist name.
        NSString *name = YTMGlassFetchedPlaylistTitle();
        YTMGlassPresentPlaylistDownloadMenu(items, name, playlistID, weakAnchor ?: YTMGlassDownloadAnchor(nil));
    });
}

static IMP OriginalSendOfflineVideo, OriginalSendOfflinePlaylist;
static void YTMGlassSendOfflineVideo(id self, SEL _cmd, id entry, NSString *videoID, id sender) {
    if (YTMGlassDownloadsEnabled() && [videoID isKindOfClass:NSString.class] && videoID.length) {
        YTMGlassMusicDownloadSong(videoID, YTMGlassDownloadAnchor(sender));
        return;
    }
    if (OriginalSendOfflineVideo) ((void (*)(id, SEL, id, id, id))OriginalSendOfflineVideo)(self, _cmd, entry, videoID, sender);
}
static void YTMGlassSendOfflinePlaylist(id self, SEL _cmd, id entry, NSString *playlistID, id sender) {
    if (YTMGlassDownloadsEnabled() && [playlistID isKindOfClass:NSString.class] && playlistID.length) {
        YTMGlassMusicDownloadPlaylist(playlistID, nil, YTMGlassDownloadAnchor(sender));
        return;
    }
    if (OriginalSendOfflinePlaylist) ((void (*)(id, SEL, id, id, id))OriginalSendOfflinePlaylist)(self, _cmd, entry, playlistID, sender);
}

@interface YTMGlassDownloadsCloseTarget : NSObject
+ (instancetype)shared;
- (void)close:(UIBarButtonItem *)item;
@end
@implementation YTMGlassDownloadsCloseTarget
+ (instancetype)shared {
    static YTMGlassDownloadsCloseTarget *target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ target = [self new]; });
    return target;
}
- (void)close:(UIBarButtonItem *)item {
    UIViewController *top = UIApplication.sharedApplication.windows.firstObject.rootViewController;
    for (UIWindow *window in UIApplication.sharedApplication.windows) if (window.isKeyWindow) top = window.rootViewController;
    while (top.presentedViewController != nil) top = top.presentedViewController;
    // The downloads screen is a nav controller with the library at its root.
    UIViewController *nav = top;
    while (nav != nil && !([nav isKindOfClass:UINavigationController.class] &&
           [((UINavigationController *)nav).viewControllers.firstObject isKindOfClass:YTMGlassDownloadsController.class])) {
        nav = nav.presentingViewController;
    }
    [(nav ?: top) dismissViewControllerAnimated:YES completion:nil];
}
@end

#pragma mark - Library Downloads chip

// When Music's Downloads chip is selected (it adds its "Downloads settings"
// button to the top bar then), YTMGlass's downloads list is shown in place of
// Music's own (Premium-only, empty) downloads, below the chips.
static const void *YTMGlassEmbeddedDownloadsAssociation = &YTMGlassEmbeddedDownloadsAssociation;

// The page under the bar: the first controller up the chain whose view
// fills the screen (the bar itself sits in a header-sized controller).
static UIViewController *YTMGlassOwningController(UIView *view) {
    CGFloat screen = CGRectGetHeight(view.window ? view.window.bounds : UIScreen.mainScreen.bounds);
    for (UIResponder *r = view; r != nil; r = r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class]) continue;
        UIViewController *vc = (UIViewController *)r;
        if (CGRectGetHeight(vc.view.bounds) >= screen * 0.8) return vc;
    }
    return nil;
}

__attribute__((unused)) static UICollectionView *YTMGlassPageCollection(UIView *root) {
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    UICollectionView *best = nil;
    while (stack.count) {
        UIView *v = stack.firstObject;
        [stack removeObjectAtIndex:0];
        if ([v isKindOfClass:UICollectionView.class] && !v.hidden && CGRectGetHeight(v.bounds) > 200.0) {
            if (best == nil || CGRectGetHeight(v.bounds) > CGRectGetHeight(best.bounds)) best = (UICollectionView *)v;
            continue;
        }
        [stack addObjectsFromArray:v.subviews];
    }
    return best;
}

// The page's header (title and chips) is a flexible header controller; the
// list goes right below it.
static UIView *YTMGlassFlexibleHeaderView(UIViewController *page) {
    Class header = NSClassFromString(@"GOOFlexibleHeaderViewController");
    NSMutableArray<UIViewController *> *stack = [NSMutableArray arrayWithObject:page];
    while (stack.count) {
        UIViewController *vc = stack.firstObject;
        [stack removeObjectAtIndex:0];
        if (header != Nil && [vc isKindOfClass:header] && vc.viewIfLoaded.window != nil) return vc.view;
        [stack addObjectsFromArray:vc.childViewControllers];
    }
    return nil;
}

static void YTMGlassLayoutEmbeddedDownloads(UIViewController *page) {
    UIViewController *downloads = objc_getAssociatedObject(page, YTMGlassEmbeddedDownloadsAssociation);
    if (downloads == nil) return;
    UIView *header = YTMGlassFlexibleHeaderView(page);
    CGFloat top = header != nil ? CGRectGetMaxY([header convertRect:header.bounds toView:page.view])
                                : page.view.safeAreaInsets.top + 120.0;
    downloads.view.frame = CGRectMake(0, top, CGRectGetWidth(page.view.bounds), MAX(0.0, CGRectGetHeight(page.view.bounds) - top));
    // Above the page's list, below its header.
    if (header != nil && header.superview == page.view) [page.view insertSubview:downloads.view belowSubview:header];
    else [page.view bringSubviewToFront:downloads.view];
    YTMGlassDebugLog(@"musicdl", @"library downloads frame %@ header=%d", NSStringFromCGRect(downloads.view.frame), header != nil);
}

void YTMGlassSetLibraryDownloadsShown(id bar, BOOL shown) {
    UIViewController *page = YTMGlassOwningController(bar);
    if (page == nil) return;
    UIViewController *existing = objc_getAssociatedObject(page, YTMGlassEmbeddedDownloadsAssociation);
    if (!shown || !YTMGlassDownloadsEnabled()) {
        if (existing != nil) {
            [existing willMoveToParentViewController:nil];
            [existing.view removeFromSuperview];
            [existing removeFromParentViewController];
            objc_setAssociatedObject(page, YTMGlassEmbeddedDownloadsAssociation, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (existing == nil) {
        YTMGlassDownloadsController *downloads = [YTMGlassDownloadsController new];
        downloads.hidesSettingsButton = YES;
        downloads.embedded = YES;
        downloads.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        // Room for the mini player and tab bar at the bottom.
        downloads.additionalSafeAreaInsets = UIEdgeInsetsMake(0, 0, 150.0, 0);
        downloads.view.backgroundColor = UIColor.blackColor;
        [page addChildViewController:downloads];
        [page.view addSubview:downloads.view];
        [downloads didMoveToParentViewController:page];
        objc_setAssociatedObject(page, YTMGlassEmbeddedDownloadsAssociation, downloads, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // The chip row settles after the bar, so lay out again shortly after.
    YTMGlassLayoutEmbeddedDownloads(page);
    __weak UIViewController *weakPage = page;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (weakPage) YTMGlassLayoutEmbeddedDownloads(weakPage);
    });
}

// The downloads library, from YTMGlass settings.
void YTMGlassPresentMusicDownloads(id from) {
    YTMGlassDownloadsController *downloads = [YTMGlassDownloadsController new];
    downloads.hidesSettingsButton = YES;
    downloads.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
        target:YTMGlassDownloadsCloseTarget.shared action:@selector(close:)];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:downloads];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    UIViewController *top = from ?: UIApplication.sharedApplication.windows.firstObject.rootViewController;
    while (top.presentedViewController != nil) top = top.presentedViewController;
    [top presentViewController:nav animated:YES completion:nil];
}

// The Download button and menu items send an offline upsell command to this
// handler on free accounts; its description carries the song or playlist ID.
static NSString *YTMGlassCommandField(NSString *text, NSString *field) {
    NSString *pattern = [NSString stringWithFormat:@"%@: \"([^\"]+)\"", field];
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    return match ? [text substringWithRange:[match rangeAtIndex:1]] : nil;
}

// Some accounts get a ypcGetOfflineUpsellEndpoint instead, with the song or
// playlist ID only inside its base64 protobuf params.
static void YTMGlassUpsellParamsTarget(NSString *text, NSString **videoID, NSString **playlistID) {
    // Match the endpoint's own params, not click_tracking_params before it.
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:
        @"ypcGetOfflineUpsellEndpoint[^\"]*?params: \"([^\"]+)\"" options:0 error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    NSString *params = match ? [text substringWithRange:[match rangeAtIndex:1]] : nil;
    if (params.length == 0) return;
    params = [params stringByRemovingPercentEncoding] ?: params;
    params = [[params stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (params.length % 4) params = [params stringByAppendingString:@"="];
    NSData *data = [[NSData alloc] initWithBase64EncodedString:params options:NSDataBase64DecodingIgnoreUnknownCharacters];
    const uint8_t *b = (const uint8_t *)data.bytes; NSUInteger n = data.length, i = 0;
    NSCharacterSet *bad = [[NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-"] invertedSet];
    while (i < n) {
        uint64_t key = 0; int shift = 0;
        while (i < n && shift < 64) { key |= (uint64_t)(b[i] & 0x7f) << shift; shift += 7; if (!(b[i++] & 0x80)) break; }
        uint32_t type = key & 7;
        if (type == 0) { while (i < n && (b[i++] & 0x80)) {} continue; }
        if (type == 1) { i += 8; continue; }
        if (type == 5) { i += 4; continue; }
        if (type != 2) return;
        uint64_t len = 0; shift = 0;
        while (i < n && shift < 64) { len |= (uint64_t)(b[i] & 0x7f) << shift; shift += 7; if (!(b[i++] & 0x80)) break; }
        if (len > n - i) return;
        NSString *value = [[NSString alloc] initWithBytes:b + i length:(NSUInteger)len encoding:NSUTF8StringEncoding];
        i += len;
        if (value.length < 11 || [value rangeOfCharacterFromSet:bad].location != NSNotFound) continue;
        if (value.length == 11) { if (*videoID == nil) *videoID = value; }
        else if (*playlistID == nil) *playlistID = [value hasPrefix:@"VL"] ? [value substringFromIndex:2] : value;
    }
}

static IMP OriginalOfflineUpsellExecute;
static void YTMGlassOfflineUpsellExecute(id self, SEL _cmd, id command, id entry, UIView *view, id sender) {
    if (YTMGlassDownloadsEnabled()) {
        NSString *text = [command description] ?: @"";
        NSString *videoID = YTMGlassCommandField(text, @"video_id") ?: YTMGlassCommandField(text, @"videoId");
        NSString *playlistID = YTMGlassCommandField(text, @"playlist_id") ?: YTMGlassCommandField(text, @"playlistId");
        if (videoID.length == 0 && playlistID.length == 0) YTMGlassUpsellParamsTarget(text, &videoID, &playlistID);
        YTMGlassDownloadLog(@"musicdl", @"upsell handler video=%@ playlist=%@", videoID ?: @"-", playlistID ?: @"-");
        UIView *anchor = YTMGlassDownloadAnchor([view isKindOfClass:UIView.class] ? view : sender);
        if (videoID.length) {
            YTMGlassMusicDownloadSong(videoID, anchor);
            return;
        }
        if (playlistID.length) {
            YTMGlassMusicDownloadPlaylist(playlistID, nil, anchor);
            return;
        }
    }
    ((void (*)(id, SEL, id, id, id, id))OriginalOfflineUpsellExecute)(self, _cmd, command, entry, view, sender);
}

extern NSString *YTMGlassSponsorActiveVideoID(void);
extern id YTMGlassSponsorActiveController(void);

// The queue knows the restored song before it starts playing.
static __weak id YTMGlassQueueController;
static IMP OriginalNowPlayingVideo;
static id YTMGlassNowPlayingVideo(id self, SEL _cmd) {
    YTMGlassQueueController = self;
    return ((id (*)(id, SEL))OriginalNowPlayingVideo)(self, _cmd);
}

static NSString *YTMGlassQueueVideoID(void) {
    id queue = YTMGlassQueueController;
    SEL nowPlaying = NSSelectorFromString(@"nowPlayingVideo");
    if (![queue respondsToSelector:nowPlaying]) return nil;
    id video = ((id (*)(id, SEL))objc_msgSend)(queue, nowPlaying);
    SEL videoId = NSSelectorFromString(@"videoId");
    if (![video respondsToSelector:videoId]) return nil;
    id value = ((id (*)(id, SEL))objc_msgSend)(video, videoId);
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}

static NSString *YTMGlassPlayingVideoID(void) {
    id player = YTMGlassSponsorActiveController();
    for (NSString *name in @[@"currentVideoID", @"contentVideoID", @"activeVideoID", @"videoID"]) {
        SEL selector = NSSelectorFromString(name);
        if (![player respondsToSelector:selector]) continue;
        id value = ((id (*)(id, SEL))objc_msgSend)(player, selector);
        if ([value isKindOfClass:NSString.class] && [value length]) return value;
    }
    NSString *active = YTMGlassSponsorActiveVideoID();
    // Right after launch the restored song hasn't started, but its player
    // response has already been seen.
    if (active.length) return active;
    NSString *queued = YTMGlassQueueVideoID();
    return queued ?: YTMGlassSABRCurrentVideoIDValue();
}

// The last ⋯ menu shown: the song or playlist it's for, read from its items,
// and its title.
static NSString *YTMGlassMenuVideoID, *YTMGlassMenuPlaylistID, *YTMGlassMenuTitle;
static CFAbsoluteTime YTMGlassMenuShownAt;

static IMP OriginalShowMenu;
static void YTMGlassShowMenuForDownloads(id self, SEL _cmd, id renderer, id view, id entry, id responder) {
    NSString *text = [renderer description] ?: @"";
    YTMGlassMenuVideoID = YTMGlassCommandField(text, @"video_id");
    YTMGlassMenuPlaylistID = YTMGlassCommandField(text, @"playlist_id");
    YTMGlassMenuTitle = YTMGlassCommandField(text, @"text");
    YTMGlassMenuShownAt = CFAbsoluteTimeGetCurrent();
    ((void (*)(id, SEL, id, id, id, id))OriginalShowMenu)(self, _cmd, renderer, view, entry, responder);
}

// The album or playlist of the last page opened: its tracks all carry the
// same playlist ID, so the most common one is the page's own.
static NSString *YTMGlassPagePlaylistID;

static NSString *YTMGlassMostCommonPlaylistID(NSData *data) {
    if (data.length == 0) return nil;
    const char *bytes = (const char *)data.bytes;
    NSUInteger length = data.length;
    NSCountedSet<NSString *> *found = [NSCountedSet set];
    for (NSString *prefix in @[@"OLAK5uy_", @"PL", @"RDCLAK"]) {
        const char *needle = prefix.UTF8String;
        size_t needleLength = strlen(needle);
        const char *cursor = bytes;
        while (cursor < bytes + length) {
            const char *hit = (const char *)memmem(cursor, (size_t)(bytes + length - cursor), needle, needleLength);
            if (hit == NULL) break;
            const char *end = hit + needleLength;
            while (end < bytes + length && (isalnum((unsigned char)*end) || *end == '_' || *end == '-')) end++;
            // Playlist IDs are 18 or 34 characters of mixed case; skip enum
            // names like PLAYLIST_... that also start with PL.
            NSUInteger idLength = (NSUInteger)(end - hit);
            // Must start a token (a browse ID's "VL" prefix is fine).
            BOOL starts = hit == bytes || !(isalnum((unsigned char)hit[-1]) || hit[-1] == '_' || hit[-1] == '-') ||
                (hit - bytes >= 2 && hit[-2] == 'V' && hit[-1] == 'L' &&
                 (hit - bytes == 2 || !isalnum((unsigned char)hit[-3])));
            if (!starts) { cursor = end; continue; }
            if (idLength == 18 || idLength == 34 || ([prefix isEqualToString:@"OLAK5uy_"] && idLength >= 30) ||
                ([prefix isEqualToString:@"RDCLAK"] && idLength >= 30)) {
                NSString *ID = [[NSString alloc] initWithBytes:hit length:idLength encoding:NSASCIIStringEncoding];
                BOOL mixed = [ID rangeOfCharacterFromSet:NSCharacterSet.lowercaseLetterCharacterSet].location != NSNotFound;
                if (ID.length && mixed) [found addObject:ID];
            }
            cursor = end;
        }
    }
    NSString *best = nil;
    NSUInteger bestCount = 0;
    for (NSString *ID in found) {
        NSUInteger count = [found countForObject:ID];
        if (count > bestCount) { best = ID; bestCount = count; }
    }
    return best;
}

// Called from the one YTIBrowseResponse hook (in ActionBarModel; the hook
// helper keeps a single hook per method): the page's playlist or album ID,
// for header Download buttons that don't carry it.
extern "C" void YTMGlassMusicNoteBrowseResponse(NSData *data) {
    if (YTMGlassDownloadsEnabled() && [data isKindOfClass:NSData.class]) {
        NSString *ID = YTMGlassMostCommonPlaylistID(data);
        if (ID.length) YTMGlassPagePlaylistID = ID;
    }
}

// A playlist page's header controller keeps its renderer, which names the
// playlist; album headers don't, so those fall back to the page's data.
static NSString *YTMGlassHeaderPlaylistID(UIView *view) {
    SEL rendererSelector = NSSelectorFromString(@"renderer");
    for (UIResponder *r = view; r != nil; r = r.nextResponder) {
        if (![r isKindOfClass:UIViewController.class] || ![r respondsToSelector:rendererSelector]) continue;
        id renderer = ((id (*)(id, SEL))objc_msgSend)(r, rendererSelector);
        NSString *text = [renderer description];
        NSString *ID = YTMGlassCommandField(text, @"playlist_id") ?: YTMGlassMostCommonPlaylistID([text dataUsingEncoding:NSUTF8StringEncoding]);
        if (ID.length) return ID;
    }
    return nil;
}

static BOOL YTMGlassViewIsInPageHeader(UIView *view) {
    Class header = NSClassFromString(@"YTMMusicElementHeaderView");
    for (UIView *v = view; v != nil; v = v.superview) if (header != Nil && [v isKindOfClass:header]) return YES;
    return NO;
}

static BOOL YTMGlassViewIsInPlayer(UIView *view) {
    Class watch = NSClassFromString(@"YTMWatchView");
    for (UIView *v = view; v != nil; v = v.superview) if (watch != Nil && [v isKindOfClass:watch]) return YES;
    return NO;
}

// Free accounts get Music's Download buttons as a plain Premium upsell
// (panel PApremium_upsell, params igkCCA4=) with no ID in it, so the target
// comes from where it was tapped: the player's song, or the ⋯ menu's song or
// playlist.
static IMP OriginalRouteCommand;
static BOOL YTMGlassRouteCommand(id self, SEL _cmd, id command, id entry, id view, id sender, id block) {
    if (YTMGlassDebugLogsEnabled()) {
        NSString *all = [command description] ?: @"";
        UIView *from = [view isKindOfClass:UIView.class] ? view : ([sender isKindOfClass:UIView.class] ? sender : nil);
        YTMGlassDebugLog(@"musicdl", @"command downloads=%d player=%d view=%@ label=%@ sender=%@ length=%lu %@",
                       YTMGlassDownloadsEnabled(), YTMGlassViewIsInPlayer(from), NSStringFromClass([view class]),
                       from.accessibilityLabel ?: @"-", NSStringFromClass([sender class]), (unsigned long)all.length,
                       [all substringToIndex:MIN(all.length, (NSUInteger)2500)]);
    }
    if (YTMGlassDownloadsEnabled()) {
        NSString *text = [command description] ?: @"";
        // The Download upsell carries params "igkCCA4=" (its reason code);
        // other Premium upsells carry different ones.
        // Playlists Music lets free accounts save offline (Liked Music) skip
        // the upsell and send Music's own offline command instead.
        BOOL isMenu = [text containsString:@"menuEndpoint"] || [text containsString:@"menu_renderer"];
        if (!isMenu && [text rangeOfString:@"offline" options:NSCaseInsensitiveSearch].location != NSNotFound)
            YTMGlassDebugLog(@"musicdl", @"offline command %@", [text substringToIndex:MIN(text.length, (NSUInteger)600)]);
        // Premium accounts get Music's real offline command for a song instead
        // of the upsell; it carries the song's ID.
        if (!isMenu && [text containsString:@"offlineVideoEndpoint"] && ![text containsString:@"ACTION_REMOVE"]) {
            NSString *offlineID = YTMGlassCommandField(text, @"video_id") ?: YTMGlassCommandField(text, @"videoId");
            YTMGlassDownloadLog(@"musicdl", @"offline video command %@", offlineID ?: @"-");
            if (offlineID.length) {
                UIView *source = [view isKindOfClass:UIView.class] ? view : ([sender isKindOfClass:UIView.class] ? sender : nil);
                UIViewController *top = nil;
                for (UIWindow *window in UIApplication.sharedApplication.windows) if (window.isKeyWindow) top = window.rootViewController;
                while (top.presentedViewController != nil) top = top.presentedViewController;
                NSString *topName = NSStringFromClass(top.class);
                BOOL closeMenu = top.presentingViewController != nil &&
                    ([topName containsString:@"Menu"] || [topName containsString:@"Sheet"] || [topName containsString:@"Popover"]);
                void (^start)(void) = ^{ YTMGlassMusicDownloadSong(offlineID, YTMGlassDownloadAnchor(closeMenu ? nil : source)); };
                if (closeMenu) [top dismissViewControllerAnimated:YES completion:start];
                else start();
                return YES;
            }
        }
        if (!isMenu && [text containsString:@"offlinePlaylistEndpoint"] && ![text containsString:@"ACTION_REMOVE"]) {
            NSString *offlineID = YTMGlassCommandField(text, @"playlist_id");
            YTMGlassDownloadLog(@"musicdl", @"offline playlist command %@", offlineID ?: @"-");
            if (offlineID.length) {
                UIView *source = [view isKindOfClass:UIView.class] ? view : ([sender isKindOfClass:UIView.class] ? sender : nil);
                UIViewController *top = nil;
                for (UIWindow *window in UIApplication.sharedApplication.windows) if (window.isKeyWindow) top = window.rootViewController;
                while (top.presentedViewController != nil) top = top.presentedViewController;
                NSString *topName = NSStringFromClass(top.class);
                BOOL closeMenu = top.presentingViewController != nil &&
                    ([topName containsString:@"Menu"] || [topName containsString:@"Sheet"] || [topName containsString:@"Popover"]);
                void (^start)(void) = ^{
                    YTMGlassMusicDownloadPlaylist(offlineID, nil, YTMGlassDownloadAnchor(closeMenu ? nil : source));
                };
                if (closeMenu) [top dismissViewControllerAnimated:YES completion:start];
                else start();
                return YES;
            }
        }
        if (!isMenu && [text containsString:@"ypcGetOfflineUpsellEndpoint"]) {
            NSString *upsellVideo = nil, *upsellPlaylist = nil;
            YTMGlassUpsellParamsTarget(text, &upsellVideo, &upsellPlaylist);
            YTMGlassDownloadLog(@"musicdl", @"offline upsell command video=%@ playlist=%@", upsellVideo ?: @"-", upsellPlaylist ?: @"-");
            if (upsellVideo.length || upsellPlaylist.length) {
                UIView *source = [view isKindOfClass:UIView.class] ? view : ([sender isKindOfClass:UIView.class] ? sender : nil);
                UIViewController *top = nil;
                for (UIWindow *window in UIApplication.sharedApplication.windows) if (window.isKeyWindow) top = window.rootViewController;
                while (top.presentedViewController != nil) top = top.presentedViewController;
                NSString *topName = NSStringFromClass(top.class);
                BOOL closeMenu = top.presentingViewController != nil &&
                    ([topName containsString:@"Menu"] || [topName containsString:@"Sheet"] || [topName containsString:@"Popover"]);
                void (^start)(void) = ^{
                    UIView *anchor = YTMGlassDownloadAnchor(closeMenu ? nil : source);
                    if (upsellVideo.length) YTMGlassMusicDownloadSong(upsellVideo, anchor);
                    else YTMGlassMusicDownloadPlaylist(upsellPlaylist, nil, anchor);
                };
                if (closeMenu) [top dismissViewControllerAnimated:YES completion:start];
                else start();
                return YES;
            }
        }
        BOOL upsell = [text containsString:@"PApremium_upsell"] &&
            ([text containsString:@"igkCCA4"] || [text containsString:@"offlinelist"]);
        // Made-for-kids songs get a "can't be downloaded" toast from the same
        // button instead of the upsell.
        if (!upsell && [text containsString:@"offlinelist"] && [text containsString:@"addToToastAction"]) upsell = YES;
        // Opening a ⋯ menu sends the whole menu, Download item included.
        if (upsell && ([text containsString:@"menuEndpoint"] || [text containsString:@"menu_renderer"])) upsell = NO;
        if (upsell) {
            UIView *source = [view isKindOfClass:UIView.class] ? view : ([sender isKindOfClass:UIView.class] ? sender : nil);
            // A ⋯ menu opened just before (even one in the player, for a queue
            // item) is what was tapped; otherwise the Download button under
            // the player means the song that's playing.
            CFAbsoluteTime menuAge = CFAbsoluteTimeGetCurrent() - YTMGlassMenuShownAt;
            BOOL menuHasTarget = YTMGlassMenuVideoID.length || YTMGlassMenuPlaylistID.length;
            // The Download button at the top of an album or playlist page.
            NSString *headerPlaylistID = YTMGlassViewIsInPageHeader(source)
                ? (YTMGlassHeaderPlaylistID(source) ?: YTMGlassPagePlaylistID) : nil;
            BOOL fromHeader = headerPlaylistID.length != 0;
            BOOL fromMenu = !fromHeader && menuHasTarget && (menuAge < 15.0 || (menuAge < 120.0 && !YTMGlassViewIsInPlayer(source)));
            NSString *videoID = fromHeader ? nil : (fromMenu ? YTMGlassMenuVideoID : YTMGlassPlayingVideoID());
            NSString *playlistID = fromHeader ? headerPlaylistID : (fromMenu ? YTMGlassMenuPlaylistID : nil);
            NSString *menuTitle = fromMenu ? YTMGlassMenuTitle : nil;
            YTMGlassDownloadLog(@"musicdl", @"download button menu=%d header=%d video=%@ playlist=%@", fromMenu, fromHeader, videoID, playlistID);
            if (fromMenu) YTMGlassMenuShownAt = 0;
            if (videoID.length == 0 && playlistID.length == 0) {
                YTMGlassShowNotice(YTMGlassLocalized(@"Download unavailable"));
                return YES;
            }
            if (videoID.length || playlistID.length) {
                // Close the ⋯ menu first, or the download sheet can't show over it.
                UIViewController *top = UIApplication.sharedApplication.windows.firstObject.rootViewController;
                for (UIWindow *window in UIApplication.sharedApplication.windows) if (window.isKeyWindow) top = window.rootViewController;
                while (top.presentedViewController != nil) top = top.presentedViewController;
                NSString *topName = NSStringFromClass(top.class);
                BOOL closeMenu = fromMenu && top.presentingViewController != nil &&
                    ([topName containsString:@"Menu"] || [topName containsString:@"Sheet"] || [topName containsString:@"Popover"]);
                void (^start)(void) = ^{
                    UIView *anchor = YTMGlassDownloadAnchor(closeMenu ? nil : source);
                    // A menu for a playlist or album has no single song.
                    if ((fromMenu || fromHeader) && playlistID.length && videoID.length == 0) YTMGlassMusicDownloadPlaylist(playlistID, menuTitle, anchor);
                    else YTMGlassMusicDownloadSong(videoID, anchor);
                };
                if (closeMenu) [top dismissViewControllerAnimated:YES completion:start];
                else start();
                return YES;
            }
        }
    }
    return ((BOOL (*)(id, SEL, id, id, id, id, id))OriginalRouteCommand)(self, _cmd, command, entry, view, sender, block);
}


// Save Cover: the playing song's artwork, full size, into Photos.
static NSURL *YTMGlassLargeArtworkURL(NSURL *url) {
    NSString *text = url.absoluteString;
    // Music's square art (lh3/yt3 googleusercontent) takes its size after "=".
    if ([text containsString:@"googleusercontent.com"]) {
        NSRange eq = [text rangeOfString:@"=" options:NSBackwardsSearch];
        NSString *base = eq.location == NSNotFound ? text : [text substringToIndex:eq.location];
        return [NSURL URLWithString:[base stringByAppendingString:@"=w2048-h2048-l100-rj"]] ?: url;
    }
    // Video thumbnails: the full-size one, when the video has it.
    NSArray<NSString *> *parts = url.pathComponents;
    if ([url.host hasSuffix:@"ytimg.com"] && parts.count >= 3 && [parts[1] hasPrefix:@"vi"]) {
        return [NSURL URLWithString:[NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/maxresdefault.jpg", parts[2]]] ?: url;
    }
    return url;
}

static void YTMGlassSaveImageDataToPhotos(NSData *data) {
    void (^save)(void) = ^{
        [PHPhotoLibrary.sharedPhotoLibrary performChanges:^{
            PHAssetCreationRequest *request = [PHAssetCreationRequest creationRequestForAsset];
            [request addResourceWithType:PHAssetResourceTypePhoto data:data options:nil];
        } completionHandler:^(BOOL success, NSError *error) {
            YTMGlassDebugLog(@"cover", @"photos save ok=%d error=%@", success, error.localizedDescription ?: @"none");
            dispatch_async(dispatch_get_main_queue(), ^{
                YTMGlassShowNotice(YTMGlassLocalized(success ? @"Saved to Photos" : @"Couldn't save the cover"));
            });
        }];
    };
    [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus status) {
        if (status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited) { save(); return; }
        dispatch_async(dispatch_get_main_queue(), ^{
            YTMGlassShowNotice(YTMGlassLocalized(@"YouTube needs permission to add to Photos."));
        });
    }];
}

void YTMGlassMusicSaveCover(void) {
    NSString *videoID = YTMGlassPlayingVideoID();
    YTMGlassDebugLog(@"cover", @"save cover video=%@", videoID ?: @"-");
    if (videoID.length == 0) {
        YTMGlassShowNotice(YTMGlassLocalized(@"Couldn't save the cover"));
        return;
    }
    YTMGlassShowNotice(YTMGlassLocalized(@"Saving cover"));
    YTMGlassResolvePlayerResponse(videoID, ^(id response, NSError *error) {
        NSURL *thumbnail = response ? [YTMGlassStreamResolver thumbnailURLFromPlayerResponse:response] : nil;
        NSURL *url = thumbnail ? YTMGlassLargeArtworkURL(thumbnail) : nil;
        YTMGlassDebugLog(@"cover", @"thumbnail %@ -> %@ error=%@", thumbnail.absoluteString ?: @"-",
                       url.absoluteString ?: @"-", error.localizedDescription ?: @"none");
        if (url == nil) {
            dispatch_async(dispatch_get_main_queue(), ^{ YTMGlassShowNotice(YTMGlassLocalized(@"Couldn't save the cover")); });
            return;
        }
        void (^fetch)(NSURL *, NSURL *) = ^(NSURL *first, NSURL *fallback) {
            [[NSURLSession.sharedSession dataTaskWithURL:first completionHandler:^(NSData *data, NSURLResponse *reply, NSError *fetchError) {
                NSInteger status = [reply isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)reply).statusCode : 0;
                BOOL ok = fetchError == nil && status == 200 && data.length != 0 && [UIImage imageWithData:data] != nil;
                YTMGlassDebugLog(@"cover", @"fetch %@ status=%ld bytes=%lu", first.absoluteString, (long)status, (unsigned long)data.length);
                if (ok) { YTMGlassSaveImageDataToPhotos(data); return; }
                if (fallback != nil && ![fallback isEqual:first]) {
                    [[NSURLSession.sharedSession dataTaskWithURL:fallback completionHandler:^(NSData *data2, __unused NSURLResponse *r2, NSError *e2) {
                        if (e2 == nil && data2.length && [UIImage imageWithData:data2] != nil) YTMGlassSaveImageDataToPhotos(data2);
                        else dispatch_async(dispatch_get_main_queue(), ^{ YTMGlassShowNotice(YTMGlassLocalized(@"Couldn't save the cover")); });
                    }] resume];
                    return;
                }
                dispatch_async(dispatch_get_main_queue(), ^{ YTMGlassShowNotice(YTMGlassLocalized(@"Couldn't save the cover")); });
            }] resume];
        };
        fetch(url, thumbnail);
    });
}

void YTMGlassInstallMusicDownloadHooks(void) {
    YTMGlassInstallInstanceHook(@"YTQueueController", @"nowPlayingVideo", (IMP)YTMGlassNowPlayingVideo, &OriginalNowPlayingVideo);
    YTMGlassInstallPlaylistAuthHooks();
    // Older Music builds (9.39 and earlier) name the router without "Impl".
    NSString *router = NSClassFromString(@"YTAccountScopedCommandRouterImpl") != Nil
        ? @"YTAccountScopedCommandRouterImpl" : @"YTAccountScopedCommandRouter";
    BOOL routed = YTMGlassInstallInstanceHook(router, @"handleCommand:entry:fromView:sender:completionBlock:",
                                            (IMP)YTMGlassRouteCommand, &OriginalRouteCommand);
    YTMGlassDownloadLog(@"music", @"command router %@ hooked=%d", router, routed);
    YTMGlassInstallInstanceHook(@"YTMMenuController", @"showMenuWithMenuRenderer:fromView:entry:firstResponder:",
                              (IMP)YTMGlassShowMenuForDownloads, &OriginalShowMenu);
    YTMGlassInstallInstanceHook(@"YTYPCGetOfflineUpsellEndpointCommandHandlerImpl", @"executeWithCommand:entry:fromView:sender:",
                              (IMP)YTMGlassOfflineUpsellExecute, &OriginalOfflineUpsellExecute);
    NSString *handler = @"YTMYPCGetOfflineUpsellEndpointCommandHandlerImpl";
    YTMGlassInstallInstanceHook(handler, @"isPremiumSubscriber", (IMP)YTMGlassUpsellPremium, &OriginalUpsellPremium);
    YTMGlassInstallInstanceHook(handler, @"sendOfflineVideoCommandForEntry:videoID:sender:",
                              (IMP)YTMGlassSendOfflineVideo, &OriginalSendOfflineVideo);
    YTMGlassInstallInstanceHook(handler, @"sendOfflinePlaylistCommandForEntry:playlistID:sender:",
                              (IMP)YTMGlassSendOfflinePlaylist, &OriginalSendOfflinePlaylist);
}
