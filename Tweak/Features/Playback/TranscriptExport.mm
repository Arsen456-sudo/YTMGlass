#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../Runtime/Localization.h"
#import "../../UI/Assets.h"
#import "../../UI/Notice.h"
#import "../../UI/OverlayButtonHost.h"
#import "../Downloads/DownloadLog.h"

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *const YTMGlassTranscriptKey =
    @"YTMGlass.Preference.Playback.Transcript";

static id YTMGlassTranscriptSend(id receiver, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    if (receiver == nil || ![receiver respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(receiver, selector);
}

static id YTMGlassTranscriptPlayer(UIView *view) {
    UIResponder *responder = view;
    while (responder != nil) {
        if ([responder respondsToSelector:NSSelectorFromString(@"activeVideo")]) {
            return responder;
        }
        responder = responder.nextResponder;
    }
    return nil;
}

static NSArray *YTMGlassTranscriptTracks(id player) {
    id video = YTMGlassTranscriptSend(player, @"activeVideo");
    id tracks = YTMGlassTranscriptSend(video, @"availableCaptionTracks")
        ?: YTMGlassTranscriptSend(player, @"availableCaptionTracks");
    return [tracks isKindOfClass:NSArray.class] ? tracks : nil;
}

static NSString *YTMGlassTrackLabel(id track) {
    NSString *name = YTMGlassTranscriptSend(track, @"displayName");
    if ([name isKindOfClass:NSString.class] && name.length != 0) return name;
    NSString *language = YTMGlassTranscriptSend(track, @"languageCode");
    if ([language isKindOfClass:NSString.class] && language.length != 0) {
        return language;
    }
    return YTMGlassLocalized(@"Captions");
}

static NSURL *YTMGlassTrackJSONURL(id track) {
    id value = YTMGlassTranscriptSend(track, @"URL");
    NSURL *URL = [value isKindOfClass:NSURL.class] ? value
        : ([value isKindOfClass:NSString.class]
            ? [NSURL URLWithString:value] : nil);
    if (URL == nil) return nil;
    NSURLComponents *components =
        [NSURLComponents componentsWithURL:URL resolvingAgainstBaseURL:NO];
    if (components == nil) return URL;
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"fmt"]) continue;
        [items addObject:item];
    }
    [items addObject:[NSURLQueryItem queryItemWithName:@"fmt" value:@"json3"]];
    components.queryItems = items;
    return components.URL ?: URL;
}

static NSString *YTMGlassTimestamp(double seconds) {
    if (seconds < 0.0) seconds = 0.0;
    const NSInteger total = (NSInteger)seconds;
    const NSInteger hours = total / 3600;
    const NSInteger minutes = (total % 3600) / 60;
    const NSInteger remainder = total % 60;
    if (hours > 0) {
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld",
                (long)hours, (long)minutes, (long)remainder];
    }
    return [NSString stringWithFormat:@"%ld:%02ld",
            (long)minutes, (long)remainder];
}

static NSString *YTMGlassParseTranscript(NSData *data, BOOL timestamps) {
    if (data.length == 0) return nil;
    NSDictionary *root = [NSJSONSerialization JSONObjectWithData:data
                                                         options:0
                                                           error:NULL];
    if (![root isKindOfClass:NSDictionary.class]) return nil;
    NSArray *events = root[@"events"];
    if (![events isKindOfClass:NSArray.class]) return nil;

    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSDictionary *event in events) {
        if (![event isKindOfClass:NSDictionary.class]) continue;
        NSArray *segments = event[@"segs"];
        if (![segments isKindOfClass:NSArray.class]) continue;
        NSMutableString *line = [NSMutableString string];
        for (NSDictionary *segment in segments) {
            if (![segment isKindOfClass:NSDictionary.class]) continue;
            NSString *text = segment[@"utf8"];
            if ([text isKindOfClass:NSString.class]) [line appendString:text];
        }
        NSString *trimmed = [line stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (trimmed.length == 0) continue;
        if (timestamps) {
            NSNumber *start = event[@"tStartMs"];
            const double seconds = [start isKindOfClass:NSNumber.class]
                ? start.doubleValue / 1000.0 : 0.0;
            [lines addObject:[NSString stringWithFormat:@"[%@] %@",
                              YTMGlassTimestamp(seconds), trimmed]];
        } else {
            [lines addObject:trimmed];
        }
    }
    if (lines.count == 0) return nil;
    return [lines componentsJoinedByString:timestamps ? @"\n" : @" "];
}


static id YTMGlassProbe(id object, NSArray<NSString *> *names) {
    for (NSString *name in names) {
        SEL selector = NSSelectorFromString(name);
        if (object != nil && [object respondsToSelector:selector]) {
            id value = ((id (*)(id, SEL))objc_msgSend)(object, selector);
            if (value != nil) return value;
        }
    }
    return nil;
}

static NSString *YTMGlassFormattedText(id value);

static NSURL *YTMGlassURLFromValue(id value) {
    if ([value isKindOfClass:NSURL.class]) return value;
    if ([value isKindOfClass:NSString.class]) return [NSURL URLWithString:value];
    id nested = YTMGlassProbe(value, @[@"baseUrl", @"URL", @"url", @"privateDoNotAccessOrElseSafeUrlStringValue"]);
    if (nested != nil && nested != value) return YTMGlassURLFromValue(nested);
    return nil;
}

NSArray<NSDictionary *> *YTMGlassParseCaptionCues(NSData *data) {
    if (data.length == 0) return nil;
    NSDictionary *root = [NSJSONSerialization JSONObjectWithData:data
                                                         options:0 error:NULL];
    if (![root isKindOfClass:NSDictionary.class]) return nil;
    NSArray *events = root[@"events"];
    if (![events isKindOfClass:NSArray.class]) return nil;
    NSMutableArray<NSDictionary *> *cues = [NSMutableArray array];
    for (NSDictionary *event in events) {
        if (![event isKindOfClass:NSDictionary.class]) continue;
        NSArray *segments = event[@"segs"];
        if (![segments isKindOfClass:NSArray.class]) continue;
        NSMutableString *line = [NSMutableString string];
        for (NSDictionary *segment in segments) {
            if (![segment isKindOfClass:NSDictionary.class]) continue;
            NSString *piece = segment[@"utf8"];
            if ([piece isKindOfClass:NSString.class]) [line appendString:piece];
        }
        NSString *trimmed = [line stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (trimmed.length == 0) continue;
        NSNumber *startMs = event[@"tStartMs"];
        NSNumber *durationMs = event[@"dDurationMs"];
        if (![startMs isKindOfClass:NSNumber.class]) continue;
        const double start = startMs.doubleValue / 1000.0;
        const double duration = [durationMs isKindOfClass:NSNumber.class]
            ? durationMs.doubleValue / 1000.0 : 2.0;
        [cues addObject:@{ @"start": @(start),
                           @"end": @(start + MAX(duration, 0.4)),
                           @"text": trimmed }];
    }
    return cues.count != 0 ? cues : nil;
}

static BOOL YTMGlassSkipObject(id object) {
    return object == nil ||
        [object isKindOfClass:NSString.class] ||
        [object isKindOfClass:NSNumber.class] ||
        [object isKindOfClass:NSData.class] ||
        [object isKindOfClass:NSDate.class] ||
        [object isKindOfClass:NSURL.class] ||
        [object isKindOfClass:NSValue.class];
}

static id YTMGlassDeepCaptionTracks(id root, int depth, NSMutableSet *seen) {
    if (root == nil || depth < 0 || YTMGlassSkipObject(root)) return nil;
    NSValue *identity = [NSValue valueWithNonretainedObject:root];
    if ([seen containsObject:identity]) return nil;
    [seen addObject:identity];
    if (seen.count > 400) return nil;

    id direct = YTMGlassProbe(root, @[@"captionTracksArray", @"captionTracks"]);
    if ([direct isKindOfClass:NSArray.class] && [direct count] != 0) {
        YTMGlassDownloadLog(@"subs", @"tracks on %@",
                          NSStringFromClass(object_getClass(root)));
        return direct;
    }
    if ([root isKindOfClass:NSArray.class]) {
        for (id child in (NSArray *)root) {
            id found = YTMGlassDeepCaptionTracks(child, depth - 1, seen);
            if (found != nil) return found;
        }
        return nil;
    }
    for (Class cls = object_getClass(root); cls != Nil;
         cls = class_getSuperclass(cls)) {
        const char *name = class_getName(cls);
        if (strncmp(name, "NS", 2) == 0) break;
        unsigned int count = 0;
        objc_property_t *properties = class_copyPropertyList(cls, &count);
        if (properties == NULL) continue;
        for (unsigned int index = 0; index < count; index++) {
            const char *attributes = property_getAttributes(properties[index]);
            if (attributes == NULL || attributes[1] != '@') continue;
            NSString *key = [NSString stringWithUTF8String:
                property_getName(properties[index])];
            if (key.length == 0) continue;
            if ([key hasPrefix:@"thumbnail"] || [key hasPrefix:@"streaming"] ||
                [key hasPrefix:@"adPlacement"] || [key hasPrefix:@"contents"]) {
                continue;
            }
            SEL getter = NSSelectorFromString(key);
            if (![root respondsToSelector:getter]) continue;
            id value = ((id (*)(id, SEL))objc_msgSend)(root, getter);
            id found = YTMGlassDeepCaptionTracks(value, depth - 1, seen);
            if (found != nil) {
                free(properties);
                return found;
            }
        }
        free(properties);
    }
    return nil;
}


NSArray *YTMGlassCaptionTracksForResponse(id playerResponse) {
    id data = YTMGlassProbe(playerResponse, @[@"playerData"]) ?: playerResponse;
    id captionsRoot = YTMGlassProbe(data, @[@"captions"]);
    if (captionsRoot != nil) {
        NSMutableSet *budget = [NSMutableSet set];
        id found = YTMGlassDeepCaptionTracks(captionsRoot, 6, budget);
        if ([found isKindOfClass:NSArray.class] && [found count] != 0) {
            YTMGlassDownloadLog(@"subs", @"tracks via captions -> %lu",
                              (unsigned long)[found count]);
            return found;
        }
        YTMGlassDownloadLog(@"subs", @"captions node %@ had no tracks",
                          NSStringFromClass(object_getClass(captionsRoot)));
    }
    id captions = YTMGlassProbe(playerResponse, @[@"captions"]);
    id renderer = YTMGlassProbe(captions, @[@"playerCaptionsTracklistRenderer",
                                          @"playerCaptionsTrackListRenderer"]);
    id tracks = YTMGlassProbe(renderer, @[@"captionTracksArray", @"captionTracks"]);
    if (![tracks isKindOfClass:NSArray.class] || [tracks count] == 0) {
        NSMutableSet *seen = [NSMutableSet set];
        tracks = YTMGlassDeepCaptionTracks(playerResponse, 6, seen);
    }
    if (![tracks isKindOfClass:NSArray.class] || [tracks count] == 0) {
        id data = YTMGlassProbe(playerResponse, @[@"playerData", @"playerResponse"]);
        if (data != nil) {
            NSMutableSet *other = [NSMutableSet set];
            tracks = YTMGlassDeepCaptionTracks(data, 6, other);
        }
    }
    YTMGlassDownloadLog(@"subs", @"tracks for %@ -> %lu",
                      NSStringFromClass(object_getClass(playerResponse)),
                      (unsigned long)([tracks isKindOfClass:NSArray.class]
                                          ? [tracks count] : 0));
    return [tracks isKindOfClass:NSArray.class] ? tracks : nil;
}


NSArray<NSDictionary *> *YTMGlassCaptionChoicesForResponse(id playerResponse) {
    NSArray *tracks = YTMGlassCaptionTracksForResponse(playerResponse);
    if (tracks.count == 0) return nil;
    NSMutableArray<NSDictionary *> *choices = [NSMutableArray array];
    for (id track in tracks) {
        NSURL *URL = YTMGlassCaptionTrackURL(track);
        if (URL == nil) continue;
        [choices addObject:@{
            @"label": YTMGlassCaptionTrackLabel(track),
            @"url": URL,
            @"language": YTMGlassCaptionTrackLanguage(track) ?: @""
        }];
    }

    id data = YTMGlassProbe(playerResponse, @[@"playerData"]) ?: playerResponse;
    id captions = YTMGlassProbe(data, @[@"captions"]);
    id renderer = YTMGlassProbe(captions, @[@"playerCaptionsTracklistRenderer",
                                          @"playerCaptionsTrackListRenderer"]);
    if (renderer == nil && captions != nil) {
        NSMutableSet *seen = [NSMutableSet set];
        renderer = YTMGlassDeepCaptionTracks(captions, 4, seen) != nil
            ? captions : nil;
    }
    id languages = YTMGlassProbe(renderer, @[@"translationLanguagesArray",
                                           @"translationLanguages"]);
    YTMGlassDownloadLog(@"subs", @"translations=%lu",
                      (unsigned long)([languages isKindOfClass:NSArray.class]
                                          ? [languages count] : 0));
    NSMutableSet<NSString *> *seenCodes = [NSMutableSet set];
    for (NSDictionary *choice in choices) {
        NSString *code = choice[@"language"];
        if (code.length != 0) [seenCodes addObject:code];
    }
    NSURL *base = choices.firstObject[@"url"];
    if ([languages isKindOfClass:NSArray.class] && base != nil) {
        for (id language in (NSArray *)languages) {
            id codeValue = YTMGlassProbe(language, @[@"languageCode"]);
            if (![codeValue isKindOfClass:NSString.class] ||
                [codeValue length] == 0) {
                continue;
            }
            if ([seenCodes containsObject:codeValue]) continue;
            [seenCodes addObject:codeValue];
            NSString *label = YTMGlassFormattedText(
                YTMGlassProbe(language, @[@"languageName"]));
            if (label.length == 0) {
                label = [NSLocale.currentLocale
                    localizedStringForLanguageCode:codeValue];
            }
            if (label.length == 0) label = [codeValue uppercaseString];
            NSURLComponents *components =
                [NSURLComponents componentsWithURL:base
                           resolvingAgainstBaseURL:NO];
            if (components == nil) continue;
            NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
            for (NSURLQueryItem *item in components.queryItems) {
                if ([item.name isEqualToString:@"tlang"]) continue;
                [items addObject:item];
            }
            [items addObject:[NSURLQueryItem queryItemWithName:@"tlang"
                                                         value:codeValue]];
            components.queryItems = items;
            if (components.URL == nil) continue;
            [choices addObject:@{
                @"label": [NSString stringWithFormat:@"%@ (auto)", label],
                @"url": components.URL,
                @"language": codeValue
            }];
        }
    }
    YTMGlassDownloadLog(@"subs", @"choices=%lu", (unsigned long)choices.count);
    return choices.count != 0 ? choices : nil;
}

static NSString *YTMGlassFormattedText(id value) {
    if ([value isKindOfClass:NSString.class]) {
        return [value length] != 0 ? value : nil;
    }
    id simple = YTMGlassProbe(value, @[@"simpleText", @"stringValue"]);
    if ([simple isKindOfClass:NSString.class] && [simple length] != 0) {
        return simple;
    }
    id runs = YTMGlassProbe(value, @[@"runsArray", @"runs"]);
    if ([runs isKindOfClass:NSArray.class]) {
        NSMutableString *joined = [NSMutableString string];
        for (id run in (NSArray *)runs) {
            id text = YTMGlassProbe(run, @[@"text"]);
            if ([text isKindOfClass:NSString.class]) [joined appendString:text];
        }
        if (joined.length != 0) return joined;
    }
    return nil;
}

NSString *YTMGlassCaptionTrackLabel(id track) {
    NSString *text = YTMGlassFormattedText(
        YTMGlassProbe(track, @[@"name", @"displayName", @"trackName"]));
    if (text.length != 0) return text;
    id language = YTMGlassProbe(track, @[@"languageCode"]);
    if ([language isKindOfClass:NSString.class] && [language length] != 0) {
        NSString *display = [NSLocale.currentLocale
            localizedStringForLanguageCode:language];
        return display.length != 0 ? display : [language uppercaseString];
    }
    return YTMGlassLocalized(@"Captions");
}

NSString *YTMGlassCaptionTrackLanguage(id track) {
    id language = YTMGlassProbe(track, @[@"languageCode"]);
    return [language isKindOfClass:NSString.class] ? language : nil;
}

NSURL *YTMGlassCaptionTrackURL(id track) {
    NSURL *URL = YTMGlassURLFromValue(YTMGlassProbe(track, @[@"baseUrl", @"baseURL"]));
    if (URL == nil) return nil;
    NSURLComponents *components =
        [NSURLComponents componentsWithURL:URL resolvingAgainstBaseURL:NO];
    if (components == nil) return URL;
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"fmt"]) continue;
        [items addObject:item];
    }
    [items addObject:[NSURLQueryItem queryItemWithName:@"fmt" value:@"json3"]];
    components.queryItems = items;
    return components.URL ?: URL;
}

void YTMGlassFetchCuesForURL(NSURL *url,
                           void (^completion)(NSArray<NSDictionary *> *cues)) {
    if (url == nil) {
        completion(nil);
        return;
    }
    [[NSURLSession.sharedSession dataTaskWithURL:url
        completionHandler:^(NSData *data, NSURLResponse *response,
                            NSError *error) {
        (void)response;
        NSArray<NSDictionary *> *cues =
            error != nil ? nil : YTMGlassParseCaptionCues(data);
        YTMGlassDownloadLog(@"subs", @"fetched %lu cues",
                          (unsigned long)cues.count);
        dispatch_async(dispatch_get_main_queue(), ^{ completion(cues); });
    }] resume];
}

void YTMGlassResolveCaptionTrack(id playerResponse,
                               void (^completion)(NSURL *url,
                                                  NSString *language)) {
    id captions = YTMGlassProbe(playerResponse, @[@"captions"]);
    id renderer = YTMGlassProbe(captions, @[@"playerCaptionsTracklistRenderer",
                                          @"playerCaptionsTrackListRenderer"]);
    id tracks = YTMGlassProbe(renderer, @[@"captionTracksArray", @"captionTracks"]);
    if (![tracks isKindOfClass:NSArray.class] || [tracks count] == 0) {
        NSMutableSet *seen = [NSMutableSet set];
        tracks = YTMGlassDeepCaptionTracks(playerResponse, 6, seen);
        if (tracks == nil) {
            id data = YTMGlassProbe(playerResponse, @[@"playerData", @"playerResponse"]);
            if (data != nil) {
                NSMutableSet *other = [NSMutableSet set];
                tracks = YTMGlassDeepCaptionTracks(data, 6, other);
            }
        }
    }
    YTMGlassDownloadLog(@"subs", @"resolve root=%@ captions=%d renderer=%d tracks=%lu",
                      NSStringFromClass(object_getClass(playerResponse)),
                      captions != nil, renderer != nil,
                      (unsigned long)([tracks isKindOfClass:NSArray.class]
                                          ? [tracks count] : 0));
    if (![tracks isKindOfClass:NSArray.class] || [tracks count] == 0) {
        completion(nil, nil);
        return;
    }
    id track = [tracks firstObject];
    NSURL *URL = YTMGlassURLFromValue(YTMGlassProbe(track, @[@"baseUrl", @"baseURL"]));
    id languageValue = YTMGlassProbe(track, @[@"languageCode"]);
    NSString *language = [languageValue isKindOfClass:NSString.class]
        ? languageValue : nil;
    if (URL == nil) {
        completion(nil, nil);
        return;
    }
    NSURLComponents *components =
        [NSURLComponents componentsWithURL:URL resolvingAgainstBaseURL:NO];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"fmt"]) continue;
        [items addObject:item];
    }
    [items addObject:[NSURLQueryItem queryItemWithName:@"fmt" value:@"json3"]];
    components.queryItems = items;
    completion(components.URL ?: URL, language);
}

void YTMGlassFetchCaptionCues(id playerResponse,
                            void (^completion)(NSArray<NSDictionary *> *cues,
                                               NSString *language)) {
    YTMGlassResolveCaptionTrack(playerResponse, ^(NSURL *url, NSString *language) {
        if (url == nil) {
            completion(nil, nil);
            return;
        }
        [[NSURLSession.sharedSession dataTaskWithURL:url
            completionHandler:^(NSData *data, NSURLResponse *response,
                                NSError *error) {
            (void)response;
            NSArray<NSDictionary *> *cues =
                error != nil ? nil : YTMGlassParseCaptionCues(data);
            YTMGlassDownloadLog(@"subs", @"fetched %lu cues lang=%@",
                              (unsigned long)cues.count, language ?: @"?");
            completion(cues, language);
        }] resume];
    });
}

static UIViewController *YTMGlassTranscriptPresenter(void) {
    UIWindow *key = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) key = window;
        }
    }
    UIViewController *controller = key.rootViewController;
    while (controller.presentedViewController != nil) {
        controller = controller.presentedViewController;
    }
    return controller;
}

static void YTMGlassShareTranscript(NSString *text, UIView *sourceView) {
    UIViewController *presenter = YTMGlassTranscriptPresenter();
    if (presenter == nil) return;
    UIActivityViewController *sheet =
        [[UIActivityViewController alloc] initWithActivityItems:@[text]
                                          applicationActivities:nil];
    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    if (popover != nil) {
        popover.sourceView = sourceView ?: presenter.view;
        popover.sourceRect = CGRectMake(
            CGRectGetMidX((sourceView ?: presenter.view).bounds),
            CGRectGetMidY((sourceView ?: presenter.view).bounds), 1.0, 1.0);
        popover.permittedArrowDirections = 0;
    }
    [presenter presentViewController:sheet animated:YES completion:nil];
}

static void YTMGlassFetchTranscript(id track,
                                  BOOL timestamps,
                                  void (^completion)(NSString *)) {
    NSURL *URL = YTMGlassTrackJSONURL(track);
    if (URL == nil) {
        completion(nil);
        return;
    }
    NSURLSessionDataTask *task = [NSURLSession.sharedSession
        dataTaskWithURL:URL
      completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        (void)response;
        NSString *text = error != nil
            ? nil : YTMGlassParseTranscript(data, timestamps);
        dispatch_async(dispatch_get_main_queue(), ^{ completion(text); });
    }];
    [task resume];
}

@interface YTMGlassTranscriptCoordinator : NSObject
@property(nonatomic, weak) UIView *overlay;
@property(nonatomic, weak) UIButton *button;
+ (instancetype)sharedCoordinator;
- (void)presentTranscript;
@end

@implementation YTMGlassTranscriptCoordinator

+ (instancetype)sharedCoordinator {
    static YTMGlassTranscriptCoordinator *shared;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ shared = [self new]; });
    return shared;
}

- (void)deliver:(id)track timestamps:(BOOL)timestamps share:(BOOL)share {
    __weak YTMGlassTranscriptCoordinator *weakSelf = self;
    YTMGlassShowNotice(YTMGlassLocalized(@"Loading transcript…"));
    YTMGlassFetchTranscript(track, timestamps, ^(NSString *text) {
        if (text.length == 0) {
            YTMGlassShowNotice(YTMGlassLocalized(@"No transcript available"));
            return;
        }
        if (share) {
            YTMGlassShareTranscript(text, weakSelf.button);
            return;
        }
        UIPasteboard.generalPasteboard.string = text;
        YTMGlassShowNotice(YTMGlassLocalized(@"Transcript copied"));
    });
}

- (void)presentOptionsForTrack:(id)track {
    __weak YTMGlassTranscriptCoordinator *weakSelf = self;
    YTMGlassPresentNativeSheet(YTMGlassLocalized(@"Transcript"),
                             YTMGlassTrackLabel(track),
                             self.button, @[
        @{ @"title": YTMGlassLocalized(@"Copy Text"),
           @"handler": ^{ [weakSelf deliver:track timestamps:NO share:NO]; } },
        @{ @"title": YTMGlassLocalized(@"Copy With Timestamps"),
           @"handler": ^{ [weakSelf deliver:track timestamps:YES share:NO]; } },
        @{ @"title": YTMGlassLocalized(@"Share…"),
           @"handler": ^{ [weakSelf deliver:track timestamps:YES share:YES]; } }
    ]);
}

- (void)presentTranscript {
    id player = YTMGlassTranscriptPlayer(self.overlay);
    NSArray *tracks = YTMGlassTranscriptTracks(player);
    if (tracks.count == 0) {
        YTMGlassShowNotice(YTMGlassLocalized(@"No captions for this video"));
        return;
    }
    if (tracks.count == 1) {
        [self presentOptionsForTrack:tracks.firstObject];
        return;
    }
    __weak YTMGlassTranscriptCoordinator *weakSelf = self;
    NSMutableArray<NSDictionary *> *actions = [NSMutableArray array];
    for (id track in tracks) {
        [actions addObject:@{
            @"title": YTMGlassTrackLabel(track),
            @"handler": ^{ [weakSelf presentOptionsForTrack:track]; }
        }];
    }
    YTMGlassPresentNativeSheet(YTMGlassLocalized(@"Transcript"),
                             YTMGlassLocalized(@"Choose a caption track"),
                             self.button, actions);
}

@end
