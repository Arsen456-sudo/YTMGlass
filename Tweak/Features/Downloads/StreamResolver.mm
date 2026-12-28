#import "StreamResolver.h"
#import "DownloadLog.h"
#import "../../Runtime/Localization.h"

#import <UIKit/UIKit.h>
#import <VideoToolbox/VideoToolbox.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdlib.h>
#import <string.h>

@implementation YTMGlassStreamOption
@end

static id YTMGlassStreamObject(id receiver, NSArray<NSString *> *selectors) {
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

static NSInteger YTMGlassStreamInteger(id receiver, NSArray<NSString *> *selectors) {
    for (NSString *name in selectors) {
        SEL selector = NSSelectorFromString(name);
        if ([receiver respondsToSelector:selector]) {
            return ((NSInteger (*)(id, SEL))objc_msgSend)(receiver, selector);
        }
    }
    return 0;
}

static NSArray *YTMGlassArrayValue(id receiver, NSArray<NSString *> *selectors) {
    id value = YTMGlassStreamObject(receiver, selectors);
    return [value isKindOfClass:NSArray.class] ? value : @[];
}

static NSURL *YTMGlassURLValue(id value) {
    if ([value isKindOfClass:NSURL.class]) {
        return value;
    }
    if ([value isKindOfClass:NSString.class]) {
        return [NSURL URLWithString:value];
    }
    return nil;
}

static id YTMGlassFindNestedObject(id object,
                                 NSString *target,
                                 NSHashTable *visited,
                                 NSUInteger depth) {
    if (object == nil || depth > 8 || [visited containsObject:object]) {
        return nil;
    }
    [visited addObject:object];
    id value = YTMGlassStreamObject(object, @[target]);
    if (value != nil) {
        return value;
    }
    for (NSString *name in @[@"playerData", @"contentPlayerResponse",
                              @"playerResponse", @"playbackData", @"video",
                              @"response", @"shortsPlayerData"]) {
        id nested = YTMGlassStreamObject(object, @[name]);
        id found = YTMGlassFindNestedObject(nested, target, visited, depth + 1);
        if (found != nil) {
            return found;
        }
    }
    return nil;
}

static id YTMGlassNestedObject(id object, NSString *target) {
    NSHashTable *visited = [NSHashTable hashTableWithOptions:
        NSPointerFunctionsObjectPointerPersonality];
    return YTMGlassFindNestedObject(object, target, visited, 0);
}

static NSString *YTMGlassStringValue(id value) {
    if ([value isKindOfClass:NSString.class]) {
        return value;
    }
    for (NSString *name in @[@"text", @"string", @"simpleText"]) {
        id nested = YTMGlassStreamObject(value, @[name]);
        if ([nested isKindOfClass:NSString.class]) {
            return nested;
        }
    }
    return nil;
}

static NSInteger YTMGlassQualityHeight(NSString *label) {
    NSScanner *scanner = [NSScanner scannerWithString:label ?: @""];
    NSInteger height = 0;
    return [scanner scanInteger:&height] ? height : 0;
}

static NSInteger YTMGlassVideoPreference(YTMGlassStreamOption *option) {
    NSString *mime = option.mimeType.lowercaseString;
    if ([mime containsString:@"avc1"]) return 4;
    if ([mime containsString:@"av01"] || [mime containsString:@"av1"]) return 3;
    if ([mime containsString:@"vp09"] || [mime containsString:@"vp9"]) return 2;
    if ([mime containsString:@"video/mp4"]) return 1;
    return 0;
}

static BOOL YTMGlassHighResolutionSupported(YTMGlassStreamOption *option) {
    if (option.height <= 1080) return YES;
    NSString *mime = option.mimeType.lowercaseString;
    if ([mime containsString:@"av01"] || [mime containsString:@"av1"]) {
        return VTIsHardwareDecodeSupported('av01');
    }
    if ([mime containsString:@"vp09"] || [mime containsString:@"vp9"]) {
        return VTIsHardwareDecodeSupported('vp09');
    }
    if ([mime containsString:@"hvc1"] || [mime containsString:@"hev1"] ||
        [mime containsString:@"hevc"]) {
        return VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC);
    }
    if ([mime containsString:@"avc1"] || [mime containsString:@"h264"]) {
        return VTIsHardwareDecodeSupported(kCMVideoCodecType_H264);
    }
    return NO;
}

static NSString *YTMGlassVideoRejectReason(YTMGlassStreamOption *option) {
    if (![option.mimeType hasPrefix:@"video/"]) return @"not video";
    if (option.itag <= 0) return @"no itag";
    if (![option.mimeType containsString:@"video/mp4"] &&
        ![option.mimeType containsString:@"video/webm"]) {
        return @"container unsupported";
    }
    if (option.height <= 0) return @"no height";
    if (!YTMGlassHighResolutionSupported(option)) return @"no hardware decode";
    return nil;
}

static id YTMGlassPlayerData(id playerResponse) {
    return YTMGlassNestedObject(playerResponse, @"playerData") ?: playerResponse;
}

static id YTMGlassVideoDetails(id playerResponse) {
    return YTMGlassNestedObject(playerResponse, @"videoDetails") ?:
        YTMGlassPlayerData(playerResponse);
}

static id YTMGlassStreamingData(id playerResponse) {
    id direct = YTMGlassStreamObject(playerResponse, @[@"streamingData"]);
    return direct ?: YTMGlassStreamObject(YTMGlassPlayerData(playerResponse),
                                         @[@"streamingData"]);
}


static YTMGlassStreamOption *YTMGlassOptionFromFormat(id format, BOOL adaptive) {
    NSURL *url = YTMGlassURLValue(YTMGlassStreamObject(format, @[@"URL", @"url"]));
    if (url != nil && ![url.scheme.lowercaseString hasPrefix:@"http"]) {
        url = nil;
    }

    NSString *mime = YTMGlassStreamObject(format, @[@"mimeType"]);
    if (![mime isKindOfClass:NSString.class]) {
        mime = @"application/octet-stream";
    }

    YTMGlassStreamOption *option = [YTMGlassStreamOption new];
    option.URL = url;
    option.mimeType = mime;
    option.qualityLabel = YTMGlassStreamObject(format, @[@"qualityLabel", @"audioQuality"]) ?: @"";
    option.xtags = YTMGlassStreamObject(format, @[@"xtags"]) ?: @"";
    option.bitrate = YTMGlassStreamInteger(format, @[@"bitrate"]);
    option.itag = YTMGlassStreamInteger(format, @[@"itag"]);
    option.contentLength = YTMGlassStreamInteger(format, @[@"contentLength"]);
    option.lastModified = YTMGlassStreamInteger(format, @[@"lastModified"]);
    option.width = YTMGlassStreamInteger(format, @[@"width"]);
    option.height = YTMGlassStreamInteger(format, @[@"height"]);
    option.audioOnly = [mime hasPrefix:@"audio/"] ||
        (adaptive && ![mime hasPrefix:@"video/"]);
    option.adaptive = adaptive;
    option.rawFormat = format;
    id audioTrack = YTMGlassStreamObject(format, @[@"audioTrack"]);
    NSString *language = YTMGlassStringValue(YTMGlassStreamObject(
        audioTrack, @[@"displayName", @"display_name", @"name"]));
    if (language.length == 0) {
        NSString *description = [audioTrack description];
        NSRange marker = [description rangeOfString:@"display_name: \""];
        if (marker.location != NSNotFound) {
            NSUInteger start = NSMaxRange(marker);
            NSRange rest = NSMakeRange(start, description.length - start);
            NSRange end = [description rangeOfString:@"\"" options:0 range:rest];
            if (end.location != NSNotFound) {
                language = [description substringWithRange:
                    NSMakeRange(start, end.location - start)];
            }
        }
    }
    option.languageLabel = language.length != 0 ? language : YTMGlassLocalized(@"Original audio");
    NSString *trackID = YTMGlassStringValue(YTMGlassStreamObject(
        audioTrack, @[@"id_p", @"audioTrackId", @"audioTrackID"]));
    if (trackID.length == 0) {
        NSString *description = [audioTrack description];
        NSRange marker = [description rangeOfString:@"id: \""];
        if (marker.location != NSNotFound) {
            NSUInteger start = NSMaxRange(marker);
            NSRange rest = NSMakeRange(start, description.length - start);
            NSRange end = [description rangeOfString:@"\"" options:0 range:rest];
            if (end.location != NSNotFound) {
                trackID = [description substringWithRange:
                    NSMakeRange(start, end.location - start)];
            }
        }
    }
    option.audioTrackID = trackID ?: @"";
    option.defaultAudio = YTMGlassStreamInteger(
        audioTrack, @[@"audioIsDefault", @"isDefault", @"defaultAudio"]) != 0;
    return option;
}

@implementation YTMGlassStreamResolver

+ (NSArray<YTMGlassStreamOption *> *)optionsFromPlayerResponse:(id)playerResponse {
    id streamingData = YTMGlassStreamingData(playerResponse);
    if (streamingData == nil) {
        return @[];
    }
    NSMutableArray<YTMGlassStreamOption *> *result = [NSMutableArray array];
    for (id format in YTMGlassArrayValue(streamingData, @[@"formatsArray", @"formats"])) {
        YTMGlassStreamOption *option = YTMGlassOptionFromFormat(format, NO);
        if (option != nil) {
            [result addObject:option];
        }
    }
    for (id format in YTMGlassArrayValue(
             streamingData,
             @[@"adaptiveFormatsArray", @"adaptiveFormats"])) {
        YTMGlassStreamOption *option = YTMGlassOptionFromFormat(format, YES);
        if (option != nil) {
            [result addObject:option];
        }
    }
    return result;
}

+ (NSArray<YTMGlassStreamOption *> *)videoOptionsFromPlayerResponse:(id)playerResponse {
    NSArray *options = [self optionsFromPlayerResponse:playerResponse];
    NSMutableDictionary<NSString *, YTMGlassStreamOption *> *byQuality =
        [NSMutableDictionary dictionary];
    YTMGlassDownloadLog(@"quality", @"formats=%lu video=%@ decode avc1=%d hevc=%d vp9=%d av1=%d",
        (unsigned long)options.count,
        [self videoIDFromPlayerResponse:playerResponse] ?: @"?",
        VTIsHardwareDecodeSupported(kCMVideoCodecType_H264),
        VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC),
        VTIsHardwareDecodeSupported('vp09'),
        VTIsHardwareDecodeSupported('av01'));
    for (YTMGlassStreamOption *option in options) {
        if (option.height <= 0) {
            option.height = YTMGlassQualityHeight(option.qualityLabel);
        }
        NSString *reason = YTMGlassVideoRejectReason(option);
        if (reason != nil) {
            if (option.height >= 1080) {
                YTMGlassDownloadLog(@"quality", @"dropped itag=%ld %@ %@ -> %@",
                    (long)option.itag,
                    option.qualityLabel.length != 0 ? option.qualityLabel : @"-",
                    option.mimeType, reason);
            }
            continue;
        }
        NSString *key = option.qualityLabel.length != 0
            ? option.qualityLabel : [NSString stringWithFormat:@"%ldp", (long)option.height];
        YTMGlassStreamOption *current = byQuality[key];
        NSInteger preference = YTMGlassVideoPreference(option);
        NSInteger currentPreference = YTMGlassVideoPreference(current);
        if (current == nil || preference > currentPreference ||
            (preference == currentPreference && option.bitrate > current.bitrate)) {
            byQuality[key] = option;
        }
    }
    YTMGlassDownloadLog(@"quality", @"offering %@",
        [[byQuality.allKeys sortedArrayUsingSelector:@selector(compare:)]
            componentsJoinedByString:@", "]);
    return [byQuality.allValues sortedArrayUsingComparator:
        ^NSComparisonResult(YTMGlassStreamOption *left, YTMGlassStreamOption *right) {
            if (left.height == right.height) {
                return left.bitrate > right.bitrate ? NSOrderedAscending : NSOrderedDescending;
            }
            return left.height > right.height ? NSOrderedAscending : NSOrderedDescending;
        }];
}

// Audio Quality setting: 0 ask (best where nothing can ask, like playlists),
// -1 best, 1 medium (128 kbps), 2 low (48 kbps).
static BOOL YTMGlassAudioIsStableVolume(YTMGlassStreamOption *option) {
    if (option.xtags.length == 0) return NO;
    NSString *padded = [[option.xtags stringByReplacingOccurrencesOfString:@"-" withString:@"+"]
        stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (padded.length % 4 != 0) padded = [padded stringByAppendingString:@"="];
    NSData *data = [[NSData alloc] initWithBase64EncodedString:padded options:0];
    NSString *text = data == nil ? nil : [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding];
    return [text containsString:@"drc"];
}

static BOOL YTMGlassAudioFitsBetter(YTMGlassStreamOption *option, YTMGlassStreamOption *current, NSInteger quality) {
    if (option.isDefaultAudio != current.isDefaultAudio) return option.isDefaultAudio;
    const BOOL stable = YTMGlassAudioIsStableVolume(option), currentStable = YTMGlassAudioIsStableVolume(current);
    if (stable != currentStable) return !stable;
    if (quality <= 0) return option.bitrate > current.bitrate;
    // The best one under the limit, or the smallest when none is under it.
    const NSInteger limit = quality == 1 ? 192000 : 96000;
    const BOOL fits = option.bitrate <= limit, currentFits = current.bitrate <= limit;
    if (fits != currentFits) return fits;
    return fits ? option.bitrate > current.bitrate : option.bitrate < current.bitrate;
}

+ (NSArray<YTMGlassStreamOption *> *)allAudioOptionsFromPlayerResponse:(id)playerResponse {
    NSMutableDictionary<NSString *, YTMGlassStreamOption *> *byFormat = [NSMutableDictionary dictionary];
    for (YTMGlassStreamOption *option in [self optionsFromPlayerResponse:playerResponse]) {
        if (![option.mimeType hasPrefix:@"audio/mp4"]) continue;
        // Stable volume repeats every format; keep the normal one.
        NSString *key = [NSString stringWithFormat:@"%@|%ld", option.languageLabel ?: @"", (long)option.itag];
        YTMGlassStreamOption *current = byFormat[key];
        if (current == nil || (YTMGlassAudioIsStableVolume(current) && !YTMGlassAudioIsStableVolume(option))) {
            byFormat[key] = option;
        }
    }
    return [byFormat.allValues sortedArrayUsingComparator:
        ^NSComparisonResult(YTMGlassStreamOption *left, YTMGlassStreamOption *right) {
            if (left.isDefaultAudio != right.isDefaultAudio) {
                return left.isDefaultAudio ? NSOrderedAscending : NSOrderedDescending;
            }
            NSComparisonResult language = [left.languageLabel localizedCaseInsensitiveCompare:right.languageLabel];
            if (language != NSOrderedSame || left.bitrate == right.bitrate) return language;
            return left.bitrate > right.bitrate ? NSOrderedAscending : NSOrderedDescending;
        }];
}

+ (YTMGlassStreamOption *)audioForQualitySettingInOptions:(NSArray<YTMGlassStreamOption *> *)options {
    const NSInteger quality = [NSUserDefaults.standardUserDefaults
        integerForKey:@"YTMGlass.Preference.Downloads.AudioQuality"];
    if (quality == 0) return nil;
    YTMGlassStreamOption *best = nil;
    for (YTMGlassStreamOption *option in options) {
        if (![option.mimeType hasPrefix:@"audio/mp4"]) continue;
        if (best == nil || YTMGlassAudioFitsBetter(option, best, quality)) best = option;
    }
    return best;
}

+ (NSArray<YTMGlassStreamOption *> *)audioOptionsFromPlayerResponse:(id)playerResponse {
    const NSInteger quality = [NSUserDefaults.standardUserDefaults
        integerForKey:@"YTMGlass.Preference.Downloads.AudioQuality"];
    NSArray *options = [self optionsFromPlayerResponse:playerResponse];
    NSMutableDictionary<NSString *, YTMGlassStreamOption *> *byLanguage =
        [NSMutableDictionary dictionary];
    for (YTMGlassStreamOption *option in options) {
        if (![option.mimeType hasPrefix:@"audio/mp4"]) {
            continue;
        }
        NSString *key = option.languageLabel.length != 0
            ? option.languageLabel : YTMGlassLocalized(@"Original audio");
        YTMGlassStreamOption *current = byLanguage[key];
        if (current == nil || YTMGlassAudioFitsBetter(option, current, quality)) {
            byLanguage[key] = option;
        }
    }
    return [byLanguage.allValues sortedArrayUsingComparator:
        ^NSComparisonResult(YTMGlassStreamOption *left, YTMGlassStreamOption *right) {
            if (left.isDefaultAudio != right.isDefaultAudio) {
                return left.isDefaultAudio ? NSOrderedAscending : NSOrderedDescending;
            }
            return [left.languageLabel localizedCaseInsensitiveCompare:right.languageLabel];
        }];
}

+ (YTMGlassStreamOption *)bestPiPVideoFromPlayerResponse:(id)playerResponse {
    id streamingData = YTMGlassStreamingData(playerResponse);
    NSURL *hls = YTMGlassURLValue(YTMGlassStreamObject(
        streamingData,
        @[@"hlsManifestURL", @"hlsManifestUrl"]
    ));
    if (hls != nil) {
        YTMGlassStreamOption *option = [YTMGlassStreamOption new];
        option.URL = hls;
        option.mimeType = @"application/x-mpegURL";
        option.qualityLabel = @"HLS";
        return option;
    }
    return [self bestVideoFromPlayerResponse:playerResponse];
}

+ (YTMGlassStreamOption *)bestVideoFromPlayerResponse:(id)playerResponse {
    NSArray<YTMGlassStreamOption *> *options = [self optionsFromPlayerResponse:playerResponse];
    NSPredicate *video = [NSPredicate predicateWithBlock:
        ^BOOL(YTMGlassStreamOption *option, NSDictionary *bindings) {
            (void)bindings;
            return !option.isAdaptive &&
                !option.isAudioOnly &&
                [option.mimeType hasPrefix:@"video/"];
        }];
    return [[options filteredArrayUsingPredicate:video]
        sortedArrayUsingComparator:^NSComparisonResult(YTMGlassStreamOption *left,
                                                        YTMGlassStreamOption *right) {
            if (left.bitrate == right.bitrate) {
                return NSOrderedSame;
            }
            return left.bitrate > right.bitrate ? NSOrderedAscending : NSOrderedDescending;
        }].firstObject;
}

+ (YTMGlassStreamOption *)bestAudioFromPlayerResponse:(id)playerResponse {
    NSArray<YTMGlassStreamOption *> *options = [self optionsFromPlayerResponse:playerResponse];
    NSPredicate *audio = [NSPredicate predicateWithBlock:
        ^BOOL(YTMGlassStreamOption *option, NSDictionary *bindings) {
            (void)bindings;
            return option.isAudioOnly || [option.mimeType hasPrefix:@"audio/"];
        }];
    return [[options filteredArrayUsingPredicate:audio]
        sortedArrayUsingComparator:^NSComparisonResult(YTMGlassStreamOption *left,
                                                        YTMGlassStreamOption *right) {
            if (left.bitrate == right.bitrate) {
                return NSOrderedSame;
            }
            return left.bitrate > right.bitrate ? NSOrderedAscending : NSOrderedDescending;
        }].firstObject;
}

// A title and author from where the download started (a playlist row), for
// responses that come back without them (the TV client's).
static const void *YTMGlassFallbackTitleKey = &YTMGlassFallbackTitleKey;
static const void *YTMGlassFallbackAuthorKey = &YTMGlassFallbackAuthorKey;

+ (void)setFallbackTitle:(NSString *)title author:(NSString *)author forResponse:(id)playerResponse {
    if (playerResponse == nil) return;
    objc_setAssociatedObject(playerResponse, YTMGlassFallbackTitleKey, title, OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(playerResponse, YTMGlassFallbackAuthorKey, author, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

+ (NSString *)titleFromPlayerResponse:(id)playerResponse {
    id details = YTMGlassVideoDetails(playerResponse);
    NSString *title = YTMGlassStringValue(YTMGlassStreamObject(
        details, @[@"title", @"videoTitle", @"headline"]));
    if (title.length != 0) return title;
    NSString *fallback = playerResponse ? objc_getAssociatedObject(playerResponse, YTMGlassFallbackTitleKey) : nil;
    return fallback.length != 0 ? fallback : @"YouTube Video";
}

+ (NSString *)authorFromPlayerResponse:(id)playerResponse {
    id details = YTMGlassVideoDetails(playerResponse);
    NSString *author = YTMGlassStringValue(YTMGlassStreamObject(
        details, @[@"author", @"channelTitle", @"ownerChannelName"]));
    if (author.length != 0) return author;
    NSString *fallback = playerResponse ? objc_getAssociatedObject(playerResponse, YTMGlassFallbackAuthorKey) : nil;
    return fallback.length != 0 ? fallback : @"YouTube";
}

+ (NSString *)descriptionFromPlayerResponse:(id)playerResponse {
    id details = YTMGlassVideoDetails(playerResponse);
    id description = YTMGlassStreamObject(details,
        @[@"shortDescription", @"videoDescription", @"descriptionText"]);
    return [description isKindOfClass:NSString.class]
        ? description : @"";
}

+ (NSString *)videoIDFromPlayerResponse:(id)playerResponse {
    id details = YTMGlassVideoDetails(playerResponse);
    id videoID = YTMGlassStreamObject(details, @[@"videoId", @"videoID"]);
    if (![videoID isKindOfClass:NSString.class] || [videoID length] == 0) {
        videoID = YTMGlassStreamObject(playerResponse, @[@"videoId", @"videoID"]);
    }
    return [videoID isKindOfClass:NSString.class] ? videoID : nil;
}

+ (NSURL *)thumbnailURLFromPlayerResponse:(id)playerResponse {
    id details = YTMGlassVideoDetails(playerResponse);
    id thumbnail = YTMGlassStreamObject(details, @[@"thumbnail"]);
    NSArray *items = YTMGlassArrayValue(thumbnail, @[@"thumbnailsArray", @"thumbnails"]);
    id candidate = items.lastObject;
    return YTMGlassURLValue(YTMGlassStreamObject(candidate, @[@"URL", @"url"]));
}

@end
