#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"

#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString * const YTMGlassYouTubeIdentifier = @"com.google.ios.youtubemusic";
static NSString * const YTMGlassYouTubeName = @"YouTube Music";

static IMP OriginalBundleWithIdentifier;
static IMP OriginalBundleIdentifier;
static IMP OriginalInfoDictionary;
static IMP OriginalInfoValue;
static IMP OriginalSSOSetTemporary;
static IMP OriginalSSOConfigurationInit;
static IMP OriginalGroupContainerURL;
static IMP OriginalApplicationSetDelegate;

static BOOL YTMGlassIsSideloaded(void) {
    NSURL *receiptURL = NSBundle.mainBundle.appStoreReceiptURL;
    NSString *path = receiptURL.path;
    return path.length == 0 ||
        ![NSFileManager.defaultManager fileExistsAtPath:path];
}

static NSString *YTMGlassCurrentAccessGroup(void) {
    static NSString *accessGroup;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSDictionary *query = @{
            (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecAttrAccount: @"YTMGlassDummyItem",
            (__bridge id)kSecAttrService: @"YTMGlassDummyService",
            (__bridge id)kSecReturnAttributes: @YES
        };
        CFTypeRef result = NULL;
        OSStatus status = SecItemCopyMatching(
            (__bridge CFDictionaryRef)query,
            &result
        );
        if (status == errSecItemNotFound) {
            status = SecItemAdd((__bridge CFDictionaryRef)query, &result);
        }
        if (status == errSecDuplicateItem) {
            status = SecItemCopyMatching(
                (__bridge CFDictionaryRef)query,
                &result
            );
        }
        if (status == errSecSuccess && result != NULL) {
            NSDictionary *attributes = CFBridgingRelease(result);
            id value = attributes[(__bridge id)kSecAttrAccessGroup];
            if ([value isKindOfClass:NSString.class]) {
                accessGroup = [value copy];
            }
        } else if (result != NULL) {
            CFRelease(result);
        }
    });
    return accessGroup;
}

static NSString *YTMGlassAccessGroup(id receiver, SEL selector) {
    (void)receiver;
    (void)selector;
    return YTMGlassCurrentAccessGroup();
}

static NSBundle *YTMGlassBundleWithIdentifier(id receiver,
                                            SEL selector,
                                            NSString *identifier) {
    if ([identifier isEqualToString:YTMGlassYouTubeIdentifier]) {
        return NSBundle.mainBundle;
    }
    return OriginalBundleWithIdentifier == NULL
        ? nil
        : ((id (*)(id, SEL, id))OriginalBundleWithIdentifier)(
            receiver, selector, identifier
        );
}

static NSString *YTMGlassBundleIdentifier(NSBundle *receiver, SEL selector) {
    if (receiver == NSBundle.mainBundle) {
        return YTMGlassYouTubeIdentifier;
    }
    return OriginalBundleIdentifier == NULL
        ? nil
        : ((id (*)(id, SEL))OriginalBundleIdentifier)(receiver, selector);
}

static NSDictionary *YTMGlassInfoDictionary(NSBundle *receiver, SEL selector) {
    NSDictionary *info = OriginalInfoDictionary == NULL
        ? nil
        : ((id (*)(id, SEL))OriginalInfoDictionary)(receiver, selector);
    if (receiver != NSBundle.mainBundle || info == nil) {
        return info;
    }
    NSMutableDictionary *updated = [info mutableCopy];
    updated[@"CFBundleIdentifier"] = YTMGlassYouTubeIdentifier;
    updated[@"CFBundleDisplayName"] = YTMGlassYouTubeName;
    updated[@"CFBundleName"] = YTMGlassYouTubeName;
    return [updated copy];
}

static id YTMGlassInfoValue(NSBundle *receiver,
                          SEL selector,
                          NSString *key) {
    if (receiver == NSBundle.mainBundle) {
        if ([key isEqualToString:@"CFBundleIdentifier"]) {
            return YTMGlassYouTubeIdentifier;
        }
        if ([key isEqualToString:@"CFBundleDisplayName"] ||
            [key isEqualToString:@"CFBundleName"]) {
            return YTMGlassYouTubeName;
        }
    }
    return OriginalInfoValue == NULL
        ? nil
        : ((id (*)(id, SEL, id))OriginalInfoValue)(receiver, selector, key);
}

static BOOL YTMGlassTrue(id receiver, SEL selector) {
    (void)receiver;
    (void)selector;
    return YES;
}

static BOOL YTMGlassFalse(id receiver, SEL selector) {
    (void)receiver;
    (void)selector;
    return NO;
}

static NSString *YTMGlassAppName(id receiver, SEL selector) {
    (void)receiver;
    (void)selector;
    return YTMGlassYouTubeName;
}

static NSString *YTMGlassAppIdentifier(id receiver, SEL selector) {
    (void)receiver;
    (void)selector;
    return YTMGlassYouTubeIdentifier;
}

static void YTMGlassSetTemporaryDisabled(id receiver,
                                       SEL selector,
                                       BOOL disabled) {
    (void)disabled;
    if (OriginalSSOSetTemporary != NULL) {
        ((void (*)(id, SEL, BOOL))OriginalSSOSetTemporary)(
            receiver, selector, NO
        );
    }
}

static id YTMGlassConfigurationInit(id receiver,
                                  SEL selector,
                                  id clientID,
                                  id services) {
    id value = OriginalSSOConfigurationInit == NULL
        ? receiver
        : ((id (*)(id, SEL, id, id))OriginalSSOConfigurationInit)(
            receiver, selector, clientID, services
        );
    if (value != nil) {
        @try {
            [value setValue:YTMGlassYouTubeName forKey:@"_shortAppName"];
            [value setValue:YTMGlassYouTubeIdentifier
                     forKey:@"_applicationIdentifier"];
        } @catch (__unused NSException *exception) {
        }
    }
    return value;
}

static NSURL *YTMGlassGroupContainerURL(NSFileManager *receiver,
                                      SEL selector,
                                      NSString *identifier) {
    NSURL *original = OriginalGroupContainerURL == NULL
        ? nil
        : ((id (*)(id, SEL, id))OriginalGroupContainerURL)(
            receiver, selector, identifier
        );
    if (original != nil || ![identifier containsString:@"group."]) {
        return original;
    }
    NSURL *support = [[receiver URLsForDirectory:NSApplicationSupportDirectory
                                        inDomains:NSUserDomainMask] lastObject];
    if (support == nil) {
        return nil;
    }
    NSURL *fallback = [support URLByAppendingPathComponent:@"AppGroup"
                                               isDirectory:YES];
    [receiver createDirectoryAtURL:fallback
       withIntermediateDirectories:YES
                        attributes:nil
                             error:nil];
    return fallback;
}

static BOOL YTMGlassApplicationOpenURL(id receiver,
                                     SEL selector,
                                     UIApplication *application,
                                     NSURL *URL,
                                     NSDictionary *options) {
    (void)selector;
    SEL legacy = NSSelectorFromString(
        @"application:openURL:sourceApplication:annotation:"
    );
    if ([receiver respondsToSelector:legacy]) {
        id source = options[UIApplicationOpenURLOptionsSourceApplicationKey];
        id annotation = options[UIApplicationOpenURLOptionsAnnotationKey];
        return ((BOOL (*)(id, SEL, id, id, id, id))objc_msgSend)(
            receiver,
            legacy,
            application,
            URL,
            source,
            annotation
        );
    }
    SEL older = NSSelectorFromString(@"application:handleOpenURL:");
    if ([receiver respondsToSelector:older]) {
        return ((BOOL (*)(id, SEL, id, id))objc_msgSend)(
            receiver,
            older,
            application,
            URL
        );
    }
    return NO;
}

static void YTMGlassApplicationSetDelegate(UIApplication *receiver,
                                         SEL selector,
                                         id delegate) {
    if (delegate != nil &&
        [NSBundle.mainBundle objectForInfoDictionaryKey:
            @"LSSupportsOpeningDocumentsInPlace"] != nil) {
        SEL openSelector = NSSelectorFromString(@"application:openURL:options:");
        Class delegateClass = object_getClass(delegate);
        if (class_getInstanceMethod(delegateClass, openSelector) == NULL) {
            class_addMethod(delegateClass,
                            openSelector,
                            (IMP)YTMGlassApplicationOpenURL,
                            "B@:@@@");
        }
    }
    if (OriginalApplicationSetDelegate != NULL) {
        ((void (*)(id, SEL, id))OriginalApplicationSetDelegate)(
            receiver,
            selector,
            delegate
        );
    }
}

void YTMGlassInstallSideloadCompatibilityHooks(void) {
    if (!YTMGlassIsSideloaded()) {
        return;
    }
    YTMGlassCurrentAccessGroup();

    YTMGlassInstallInstanceHook(@"UIApplication", @"setDelegate:",
                              (IMP)YTMGlassApplicationSetDelegate,
                              &OriginalApplicationSetDelegate);

    NSString *realIdentifier = NSBundle.mainBundle.bundleIdentifier;
    if (![realIdentifier isEqualToString:YTMGlassYouTubeIdentifier]) {
        YTMGlassInstallClassHook(@"NSBundle", @"bundleWithIdentifier:",
                               (IMP)YTMGlassBundleWithIdentifier,
                               &OriginalBundleWithIdentifier);
        YTMGlassInstallInstanceHook(@"NSBundle", @"bundleIdentifier",
                                  (IMP)YTMGlassBundleIdentifier,
                                  &OriginalBundleIdentifier);
        YTMGlassInstallInstanceHook(@"NSBundle", @"infoDictionary",
                                  (IMP)YTMGlassInfoDictionary,
                                  &OriginalInfoDictionary);
        YTMGlassInstallInstanceHook(@"NSBundle", @"objectForInfoDictionaryKey:",
                                  (IMP)YTMGlassInfoValue,
                                  &OriginalInfoValue);
    }

    YTMGlassInstallClassHook(@"YTVersionUtils", @"appName",
                           (IMP)YTMGlassAppName, NULL);
    YTMGlassInstallClassHook(@"YTVersionUtils", @"appID",
                           (IMP)YTMGlassAppIdentifier, NULL);
    YTMGlassInstallInstanceHook(@"SSOConfiguration", @"shouldEnableSafariSignIn",
                              (IMP)YTMGlassTrue, NULL);
    YTMGlassInstallInstanceHook(@"SSOConfiguration", @"temporarilyDisableSafariSignIn",
                              (IMP)YTMGlassFalse, NULL);
    YTMGlassInstallInstanceHook(@"SSOConfiguration", @"setTemporarilyDisableSafariSignIn:",
                              (IMP)YTMGlassSetTemporaryDisabled,
                              &OriginalSSOSetTemporary);
    YTMGlassInstallInstanceHook(@"SSOConfiguration",
                              @"initWithClientID:supportedAccountServices:",
                              (IMP)YTMGlassConfigurationInit,
                              &OriginalSSOConfigurationInit);

    YTMGlassInstallClassHook(@"SSOKeychainHelper", @"accessGroup",
                           (IMP)YTMGlassAccessGroup, NULL);
    YTMGlassInstallClassHook(@"SSOKeychainHelper", @"sharedAccessGroup",
                           (IMP)YTMGlassAccessGroup, NULL);
    YTMGlassInstallClassHook(@"SSOKeychainCore", @"accessGroup",
                           (IMP)YTMGlassAccessGroup, NULL);
    YTMGlassInstallClassHook(@"SSOKeychainCore", @"sharedAccessGroup",
                           (IMP)YTMGlassAccessGroup, NULL);
    YTMGlassInstallInstanceHook(@"UICKeyChainStore", @"accessGroup",
                              (IMP)YTMGlassAccessGroup, NULL);

    YTMGlassInstallInstanceHook(@"NSFileManager",
                              @"containerURLForSecurityApplicationGroupIdentifier:",
                              (IMP)YTMGlassGroupContainerURL,
                              &OriginalGroupContainerURL);
    YTMGlassInstallClassHook(@"GULAppEnvironmentUtil", @"isFromAppStore",
                           (IMP)YTMGlassTrue, NULL);
    YTMGlassInstallClassHook(@"APMAEU", @"isFAS",
                           (IMP)YTMGlassTrue, NULL);
    YTMGlassInstallClassHook(@"SSOClientLogin", @"defaultSourceString",
                           (IMP)YTMGlassAppIdentifier, NULL);
}
