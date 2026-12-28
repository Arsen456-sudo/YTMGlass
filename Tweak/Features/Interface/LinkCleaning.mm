#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"

#import <objc/message.h>
#import <objc/runtime.h>

static NSString * const YTMGlassCleanLinksKey = @"YTMGlass.Preference.Sharing.CleanLinks";
static NSString * const YTMGlassDirectLinksKey = @"YTMGlass.Preference.Sharing.DirectLinks";
static const NSUInteger YTMGlassCopyTextField = 90198251;

static IMP OriginalCopyShareObject;
static IMP OriginalCopyShare;
static IMP OriginalTextShareObject;
static IMP OriginalMailShareObject;
static IMP OriginalSystemShareObject;
static IMP OriginalSystemShareText;
static IMP OriginalSystemItem;
static IMP OriginalSystemPlaceholder;
static IMP OriginalMessageSetBody;
static IMP OriginalMailSetBody;
static IMP OriginalOpenURL;

static BOOL YTMGlassCleanLinksEnabled(void) {
    return YTMGlassFeatureEnabled(YTMGlassCleanLinksKey);
}

static BOOL YTMGlassIsYouTubeHost(NSString *host) {
    host = host.lowercaseString;
    return [host isEqualToString:@"youtu.be"] || [host isEqualToString:@"youtube.com"] ||
        [host hasSuffix:@".youtube.com"];
}

static BOOL YTMGlassIsTrackingParameter(NSString *name) {
    NSString *lower = name.lowercaseString;
    static NSSet<NSString *> *names;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        names = [NSSet setWithArray:@[@"si", @"is", @"pp", @"feature", @"gclid", @"kw", @"ab_channel"]];
    });
    return [names containsObject:lower] || [lower hasPrefix:@"utm_"];
}

NSString *YTMGlassCleanYouTubeLink(NSString *link) {
    if (![link isKindOfClass:NSString.class] || link.length == 0 || link.length > 8192) return link;
    NSURLComponents *components = [NSURLComponents componentsWithString:link];
    if (components == nil || !YTMGlassIsYouTubeHost(components.host)) return link;
    NSArray<NSURLQueryItem *> *items = components.queryItems;
    if (items.count == 0) return link;
    NSMutableArray<NSURLQueryItem *> *kept = [NSMutableArray array];
    for (NSURLQueryItem *item in items) {
        if (!YTMGlassIsTrackingParameter(item.name)) [kept addObject:item];
    }
    if (kept.count == items.count) return link;
    components.queryItems = kept.count != 0 ? kept : nil;
    return components.string ?: link;
}

static BOOL YTMGlassIsWebScheme(NSString *scheme) {
    scheme = scheme.lowercaseString;
    return [scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"];
}

static NSURL *YTMGlassDirectLinkURL(NSURL *URL) {
    if (![URL isKindOfClass:NSURL.class] || !YTMGlassIsWebScheme(URL.scheme)) return URL;
    NSString *host = URL.host.lowercaseString;
    NSURLComponents *components = [NSURLComponents componentsWithURL:URL resolvingAgainstBaseURL:NO];
    if (!([host isEqualToString:@"youtube.com"] || [host hasSuffix:@".youtube.com"]) ||
        ![components.path isEqualToString:@"/redirect"]) {
        return URL;
    }
    for (NSURLQueryItem *item in components.queryItems) {
        if (![item.name isEqualToString:@"q"]) continue;
        NSURL *target = item.value.length != 0 ? [NSURL URLWithString:item.value] : nil;
        return target.host.length != 0 && YTMGlassIsWebScheme(target.scheme) ? target : URL;
    }
    return URL;
}

static NSString *YTMGlassCleanLinksInText(NSString *text) {
    if (![text isKindOfClass:NSString.class] || text.length == 0 || [text rangeOfString:@"http"].location == NSNotFound) {
        return text;
    }
    static NSRegularExpression *expression;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        expression = [NSRegularExpression regularExpressionWithPattern:@"https?://[^\\s\"'<>]+" options:0 error:NULL];
    });
    NSMutableString *result = [text mutableCopy];
    NSArray<NSTextCheckingResult *> *matches = [expression matchesInString:text options:0
                                                                     range:NSMakeRange(0, text.length)];
    for (NSTextCheckingResult *match in matches.reverseObjectEnumerator) {
        NSString *link = [text substringWithRange:match.range];
        NSString *cleaned = YTMGlassCleanYouTubeLink(link);
        if (![cleaned isEqualToString:link]) [result replaceCharactersInRange:match.range withString:cleaned];
    }
    return result;
}

static id YTMGlassCleanLinkObject(id value) {
    if (!YTMGlassCleanLinksEnabled()) return value;
    if ([value isKindOfClass:NSURL.class]) {
        NSString *cleaned = YTMGlassCleanYouTubeLink([value absoluteString]);
        return [NSURL URLWithString:cleaned] ?: value;
    }
    if ([value isKindOfClass:NSString.class]) return YTMGlassCleanLinksInText(value);
    return value;
}

static void YTMGlassCleanCopyEndpoint(id sharer) {
    id endpoint = nil;
    @try {
        endpoint = [sharer valueForKey:@"_navigationEndpoint"];
    } @catch (__unused NSException *exception) {
        return;
    }
    SEL extension = NSSelectorFromString(@"messageForFieldNumber:");
    if (![endpoint respondsToSelector:extension]) return;
    id copyText = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(endpoint, extension, YTMGlassCopyTextField);
    SEL getText = NSSelectorFromString(@"text");
    SEL setText = NSSelectorFromString(@"setText:");
    if (![copyText respondsToSelector:getText] || ![copyText respondsToSelector:setText]) return;
    NSString *text = ((id (*)(id, SEL))objc_msgSend)(copyText, getText);
    NSString *cleaned = YTMGlassCleanLinksInText(text);
    YTMGlassDebugLog(@"links", @"copy text %@ -> %@", text ?: @"-", cleaned ?: @"-");
    if (cleaned != nil && ![cleaned isEqualToString:text]) {
        ((void (*)(id, SEL, id))objc_msgSend)(copyText, setText, cleaned);
    }
}

#define YTMGlass_SHARE_OBJECT_HOOK(name, original) \
static void name(id receiver, SEL selector, id objectID, long long type, id URL, id title, id success, id failure) { \
    id cleaned = YTMGlassCleanLinkObject(URL); \
    YTMGlassDebugLog(@"links", @"%@ url %@ -> %@", NSStringFromClass([receiver class]), URL, cleaned); \
    ((void (*)(id, SEL, id, long long, id, id, id, id))original)(receiver, selector, objectID, type, cleaned, title, \
                                                                  success, failure); \
}

YTMGlass_SHARE_OBJECT_HOOK(YTMGlassCopyShareObject, OriginalCopyShareObject)
YTMGlass_SHARE_OBJECT_HOOK(YTMGlassTextShareObject, OriginalTextShareObject)
YTMGlass_SHARE_OBJECT_HOOK(YTMGlassMailShareObject, OriginalMailShareObject)
YTMGlass_SHARE_OBJECT_HOOK(YTMGlassSystemShareObject, OriginalSystemShareObject)

static void YTMGlassCopyShare(id receiver, SEL selector, id success, id failure) {
    if (YTMGlassCleanLinksEnabled()) YTMGlassCleanCopyEndpoint(receiver);
    ((void (*)(id, SEL, id, id))OriginalCopyShare)(receiver, selector, success, failure);
}

static void YTMGlassSystemShareText(id receiver, SEL selector, id text, id URL, id subject, id entity,
                                  id success, id failure) {
    id cleanedText = YTMGlassCleanLinkObject(text);
    id cleanedURL = YTMGlassCleanLinkObject(URL);
    YTMGlassDebugLog(@"links", @"system text %@ url %@ -> %@", text, URL, cleanedURL);
    ((void (*)(id, SEL, id, id, id, id, id, id))OriginalSystemShareText)(receiver, selector, cleanedText, cleanedURL,
                                                                         subject, entity, success, failure);
}

static id YTMGlassSystemItem(id receiver, SEL selector, id controller, id activityType) {
    id item = ((id (*)(id, SEL, id, id))OriginalSystemItem)(receiver, selector, controller, activityType);
    id cleaned = YTMGlassCleanLinkObject(item);
    YTMGlassDebugLog(@"links", @"system item %@ %@ -> %@", activityType, item, cleaned);
    return cleaned;
}

static id YTMGlassSystemPlaceholder(id receiver, SEL selector, id controller) {
    id item = ((id (*)(id, SEL, id))OriginalSystemPlaceholder)(receiver, selector, controller);
    return YTMGlassCleanLinkObject(item);
}

static void YTMGlassMessageSetBody(id receiver, SEL selector, id body) {
    ((void (*)(id, SEL, id))OriginalMessageSetBody)(receiver, selector, YTMGlassCleanLinkObject(body));
}

static void YTMGlassMailSetBody(id receiver, SEL selector, id body, BOOL html) {
    ((void (*)(id, SEL, id, BOOL))OriginalMailSetBody)(receiver, selector, YTMGlassCleanLinkObject(body), html);
}

static void YTMGlassOpenURL(id receiver, SEL selector, id URL, id options, id completion) {
    id target = URL;
    if (YTMGlassFeatureEnabled(YTMGlassDirectLinksKey)) {
        target = YTMGlassDirectLinkURL(URL);
        if (target != URL) YTMGlassDebugLog(@"links", @"open redirect %@ -> %@", ((NSURL *)URL).host ?: @"-", ((NSURL *)target).host ?: @"-");
    }
    ((void (*)(id, SEL, id, id, id))OriginalOpenURL)(receiver, selector, target, options, completion);
}

static BOOL YTMGlassLinkMethodTypes(NSString *className, NSString *selector, const char *prefix) {
    Method method = class_getInstanceMethod(NSClassFromString(className), NSSelectorFromString(selector));
    const char *types = method != NULL ? method_getTypeEncoding(method) : NULL;
    return types != NULL && strncmp(types, prefix, strlen(prefix)) == 0;
}

static BOOL YTMGlassInstallLinkHook(NSString *className, NSString *selector, const char *prefix, IMP replacement,
                                  IMP *original) {
    return YTMGlassLinkMethodTypes(className, selector, prefix) &&
        YTMGlassInstallInstanceHook(className, selector, replacement, original);
}

void YTMGlassInstallLinkCleaningHooks(void) {
    NSString *shareObject = @"shareObjectWithID:shareType:URL:title:successBlock:errorBlock:";
    const char *shareObjectTypes = "v64@0:8@16q24@32@40";
    BOOL copyObject = YTMGlassInstallLinkHook(@"YTCopyLinkSharer", shareObject, shareObjectTypes,
                                            (IMP)YTMGlassCopyShareObject, &OriginalCopyShareObject);
    BOOL copyPlain = YTMGlassInstallLinkHook(@"YTCopyLinkSharer", @"shareWithSuccessBlock:errorBlock:", "v32@0:8",
                                           (IMP)YTMGlassCopyShare, &OriginalCopyShare);
    BOOL textObject = YTMGlassInstallLinkHook(@"YTTextMessageSharer", shareObject, shareObjectTypes,
                                            (IMP)YTMGlassTextShareObject, &OriginalTextShareObject);
    BOOL mailObject = YTMGlassInstallLinkHook(@"YTEmailSharer", shareObject, shareObjectTypes,
                                            (IMP)YTMGlassMailShareObject, &OriginalMailShareObject);
    BOOL systemObject = YTMGlassInstallLinkHook(@"YTSystemActivityDialogSharer", shareObject, shareObjectTypes,
                                              (IMP)YTMGlassSystemShareObject, &OriginalSystemShareObject);
    BOOL systemText = YTMGlassInstallLinkHook(@"YTSystemActivityDialogSharer",
        @"shareWithText:url:subject:serializedShareEntity:successBlock:errorBlock:", "v64@0:8@16@24@32@40",
        (IMP)YTMGlassSystemShareText, &OriginalSystemShareText);
    BOOL systemItem = YTMGlassInstallLinkHook(@"YTSystemActivityDialogSharer",
        @"activityViewController:itemForActivityType:", "@32@0:8@16@24",
        (IMP)YTMGlassSystemItem, &OriginalSystemItem);
    BOOL systemPlaceholder = YTMGlassInstallLinkHook(@"YTSystemActivityDialogSharer",
        @"activityViewControllerPlaceholderItem:", "@24@0:8@16",
        (IMP)YTMGlassSystemPlaceholder, &OriginalSystemPlaceholder);
    BOOL messageBody = YTMGlassInstallLinkHook(@"MFMessageComposeViewController", @"setBody:", "v24@0:8@16",
                                             (IMP)YTMGlassMessageSetBody, &OriginalMessageSetBody);
    BOOL mailBody = YTMGlassInstallLinkHook(@"MFMailComposeViewController", @"setMessageBody:isHTML:", "v28@0:8@16B24",
                                          (IMP)YTMGlassMailSetBody, &OriginalMailSetBody);
    BOOL openURL = YTMGlassInstallLinkHook(@"UIApplication", @"openURL:options:completionHandler:", "v40@0:8@16@24",
                                         (IMP)YTMGlassOpenURL, &OriginalOpenURL);
    YTMGlassDownloadLog(@"links", @"hooks copy=%d/%d text=%d mail=%d system=%d/%d/%d/%d compose=%d/%d open=%d",
                      copyObject, copyPlain, textObject, mailObject, systemObject, systemText, systemItem,
                      systemPlaceholder, messageBody, mailBody, openURL);
}
