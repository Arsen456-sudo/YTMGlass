#import "../../YTMGlass.h"
#import "../Downloads/DownloadLog.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"

#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <UIKit/UIKit.h>

static IMP OriginalMealbarPromo;
static IMP OriginalPromosheet;
static IMP OriginalUpgradeDialog;
static IMP OriginalOldUpgradeDialog;
static IMP OriginalShouldShowUpgrade;
static IMP OriginalShouldShowUpgradeDialog;
static IMP OriginalYouTherePrompt;
static IMP OriginalThrottleInterstitial;

static BOOL YTMGlassHidePromos(void) {
    return YTMGlassFeatureEnabled(@"YTMGlass.Preference.Ads.PremiumPromosHidden");
}

static void YTMGlassMealbarPromo(id receiver, SEL selector, id event) {
    if (!YTMGlassHidePromos() && OriginalMealbarPromo != NULL) {
        ((void (*)(id, SEL, id))OriginalMealbarPromo)(receiver, selector, event);
    }
}

static void YTMGlassPromosheet(id receiver, SEL selector, id event) {
    if (!YTMGlassHidePromos() && OriginalPromosheet != NULL) {
        ((void (*)(id, SEL, id))OriginalPromosheet)(receiver, selector, event);
    }
}

static void YTMGlassUpgradeDialog(id receiver, SEL selector) {
    if (!YTMGlassHidePromos() && OriginalUpgradeDialog != NULL) {
        ((void (*)(id, SEL))OriginalUpgradeDialog)(receiver, selector);
    }
}

static void YTMGlassOldUpgradeDialog(id receiver, SEL selector) {
    if (!YTMGlassHidePromos() && OriginalOldUpgradeDialog != NULL) {
        ((void (*)(id, SEL))OriginalOldUpgradeDialog)(receiver, selector);
    }
}

static BOOL YTMGlassShouldShowUpgrade(id receiver, SEL selector) {
    return YTMGlassHidePromos() ? NO :
        (OriginalShouldShowUpgrade != NULL &&
         ((BOOL (*)(id, SEL))OriginalShouldShowUpgrade)(receiver, selector));
}

static BOOL YTMGlassShouldShowUpgradeDialog(id receiver, SEL selector) {
    return YTMGlassHidePromos() ? NO :
        (OriginalShouldShowUpgradeDialog != NULL &&
         ((BOOL (*)(id, SEL))OriginalShouldShowUpgradeDialog)(receiver, selector));
}

// "Video paused. Continue watching?" YouTube can ask through the controller
// or a command from the server, so block every path.
static BOOL YTMGlassBlockYouThere(void) {
    return YTMGlassHidePromos() || YTMGlassFeatureEnabled(@"YTMGlass.Preference.Playback.YouThereDisabled");
}

static IMP OriginalShowYouThere;
static IMP OriginalLegacyShouldShowYouThere;
static IMP OriginalLegacyShowYouThere;
static IMP OriginalYouThereCommands;

static BOOL YTMGlassShouldShowYouThere(id receiver, SEL selector) {
    return YTMGlassBlockYouThere() ? NO :
        (OriginalYouTherePrompt != NULL &&
         ((BOOL (*)(id, SEL))OriginalYouTherePrompt)(receiver, selector));
}

static void YTMGlassShowYouThere(id receiver, SEL selector) {
    if (YTMGlassBlockYouThere()) {
        YTMGlassDebugLog(@"youthere", @"blocked prompt");
        return;
    }
    if (OriginalShowYouThere != NULL) ((void (*)(id, SEL))OriginalShowYouThere)(receiver, selector);
}

static BOOL YTMGlassLegacyShouldShowYouThere(id receiver, SEL selector) {
    return YTMGlassBlockYouThere() ? NO :
        (OriginalLegacyShouldShowYouThere != NULL &&
         ((BOOL (*)(id, SEL))OriginalLegacyShouldShowYouThere)(receiver, selector));
}

static void YTMGlassLegacyShowYouThere(id receiver, SEL selector) {
    if (YTMGlassBlockYouThere()) return;
    if (OriginalLegacyShowYouThere != NULL) ((void (*)(id, SEL))OriginalLegacyShowYouThere)(receiver, selector);
}

static BOOL YTMGlassYouThereCommands(id receiver, SEL selector) {
    return YTMGlassBlockYouThere() ? NO :
        (OriginalYouThereCommands != NULL &&
         ((BOOL (*)(id, SEL))OriginalYouThereCommands)(receiver, selector));
}

static BOOL YTMGlassInterstitialIsPromo(id command, NSString **outMatch) {
    if (command == nil) return NO;
    NSString *text = [[command description] lowercaseString];
    if (text.length == 0) return NO;
    if ([text containsString:@"post"] || [text containsString:@"image"] ||
        [text containsString:@"lightbox"] || [text containsString:@"attachment"]) {
        if (outMatch != NULL) *outMatch = @"post content";
        return NO;
    }
    for (NSString *marker in @[@"premium", @"upsell", @"mealbar",
                               @"promo_sheet", @"promosheet"]) {
        if ([text containsString:marker]) {
            if (outMatch != NULL) *outMatch = marker;
            return YES;
        }
    }
    return NO;
}

static BOOL YTMGlassShouldThrottleInterstitial(id receiver, SEL selector) {
    if (YTMGlassHidePromos()) {
        NSString *match = nil;
        BOOL promo = YTMGlassInterstitialIsPromo(receiver, &match);
        if (promo) {
            YTMGlassDebugLog(@"promo", @"throttled interstitial (%@)", match);
            return YES;
        }
        // Modals with client throttling rules only show
        // once per time window.
        SEL hasRules = NSSelectorFromString(@"hasModalClientThrottlingRules");
        SEL rules = NSSelectorFromString(@"modalClientThrottlingRules");
        SEL setOnce = NSSelectorFromString(@"setOncePerTimeWindow:");
        if ([receiver respondsToSelector:hasRules] && [receiver respondsToSelector:rules] &&
            ((BOOL (*)(id, SEL))objc_msgSend)(receiver, hasRules)) {
            id value = ((id (*)(id, SEL))objc_msgSend)(receiver, rules);
            if ([value respondsToSelector:setOnce]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(value, setOnce, YES);
                YTMGlassDebugLog(@"promo", @"interstitial set once per window");
            }
        }
    }
    return OriginalThrottleInterstitial != NULL &&
        ((BOOL (*)(id, SEL))OriginalThrottleInterstitial)(receiver, selector);
}

// Event handlers for commerce alerts (like "renew Premium"), promo
// interstitials and promo sheets. YouTube registers them once at setup, so
// the setting applies from the next launch.
static IMP OriginalCommerceHandlers;
static IMP OriginalInterstitialHandlers;
static IMP OriginalPromosheetHandlers;

static void YTMGlassCommerceHandlers(id receiver, SEL selector) {
    if (YTMGlassHidePromos()) {
        YTMGlassDebugLog(@"promo", @"blocked commerce handlers");
        return;
    }
    if (OriginalCommerceHandlers != NULL) ((void (*)(id, SEL))OriginalCommerceHandlers)(receiver, selector);
}

static void YTMGlassInterstitialHandlers(id receiver, SEL selector) {
    if (YTMGlassHidePromos()) {
        YTMGlassDebugLog(@"promo", @"blocked interstitial handlers");
        return;
    }
    if (OriginalInterstitialHandlers != NULL) ((void (*)(id, SEL))OriginalInterstitialHandlers)(receiver, selector);
}

static void YTMGlassPromosheetHandlers(id receiver, SEL selector) {
    if (YTMGlassHidePromos()) {
        YTMGlassDebugLog(@"promo", @"blocked promo sheet handlers");
        return;
    }
    if (OriginalPromosheetHandlers != NULL) ((void (*)(id, SEL))OriginalPromosheetHandlers)(receiver, selector);
}

static IMP OriginalCanShowPromo[2];
static IMP OriginalCanShowPromoCap[2];
static IMP OriginalCanShowPromoCaps[2];

static BOOL YTMGlassCanShowPromo0(id r, SEL s) {
    if (YTMGlassHidePromos()) return NO;
    return OriginalCanShowPromo[0] != NULL && ((BOOL (*)(id, SEL))OriginalCanShowPromo[0])(r, s);
}
static BOOL YTMGlassCanShowPromo1(id r, SEL s) {
    if (YTMGlassHidePromos()) return NO;
    return OriginalCanShowPromo[1] != NULL && ((BOOL (*)(id, SEL))OriginalCanShowPromo[1])(r, s);
}
static BOOL YTMGlassCanShowPromoCap0(id r, SEL s, id cap) {
    if (YTMGlassHidePromos()) return NO;
    return OriginalCanShowPromoCap[0] != NULL && ((BOOL (*)(id, SEL, id))OriginalCanShowPromoCap[0])(r, s, cap);
}
static BOOL YTMGlassCanShowPromoCap1(id r, SEL s, id cap) {
    if (YTMGlassHidePromos()) return NO;
    return OriginalCanShowPromoCap[1] != NULL && ((BOOL (*)(id, SEL, id))OriginalCanShowPromoCap[1])(r, s, cap);
}
static BOOL YTMGlassCanShowPromoCaps0(id r, SEL s, id caps) {
    if (YTMGlassHidePromos()) return NO;
    return OriginalCanShowPromoCaps[0] != NULL && ((BOOL (*)(id, SEL, id))OriginalCanShowPromoCaps[0])(r, s, caps);
}
static BOOL YTMGlassCanShowPromoCaps1(id r, SEL s, id caps) {
    if (YTMGlassHidePromos()) return NO;
    return OriginalCanShowPromoCaps[1] != NULL && ((BOOL (*)(id, SEL, id))OriginalCanShowPromoCaps[1])(r, s, caps);
}

static IMP OriginalShowSurvey;

static void YTMGlassShowSurvey(id receiver, SEL selector, id renderer, id responder) {
    if (YTMGlassHidePromos()) return;
    if (OriginalShowSurvey != NULL) ((void (*)(id, SEL, id, id))OriginalShowSurvey)(receiver, selector, renderer, responder);
}

// Music's Home banner for a Premium preview ("Keep listening to ad-free
// music") is an Elements compact banner linking to the Premium page. It's
// taken out of its section's items before Music builds the page.
static BOOL YTMGlassIsPremiumBanner(id item) {
    SEL getter = NSSelectorFromString(@"elementRenderer");
    if (![item respondsToSelector:getter]) return NO;
    id renderer = ((id (*)(id, SEL))objc_msgSend)(item, getter);
    NSData *data = [renderer respondsToSelector:@selector(elementData)] ? ((id (*)(id, SEL))objc_msgSend)(renderer, @selector(elementData)) : nil;
    if (![data isKindOfClass:NSData.class] || data.length == 0) return NO;
    static const char banner[] = "music_compact_banner.eml";
    static const char premium[] = "SPunlimited";
    return memmem(data.bytes, data.length, banner, sizeof(banner) - 1) != NULL &&
           memmem(data.bytes, data.length, premium, sizeof(premium) - 1) != NULL;
}

static IMP OriginalItemSectionContents;
static NSMutableArray *YTMGlassItemSectionContents(id self, SEL _cmd) {
    NSMutableArray *items = ((id (*)(id, SEL))OriginalItemSectionContents)(self, _cmd);
    if (!YTMGlassHidePromos() || ![items isKindOfClass:NSMutableArray.class] || items.count == 0) return items;
    NSIndexSet *drop = [items indexesOfObjectsPassingTest:^BOOL(id item, __unused NSUInteger index, __unused BOOL *stop) {
        return YTMGlassIsPremiumBanner(item);
    }];
    if (drop.count) {
        [items removeObjectsAtIndexes:drop];
        YTMGlassDebugLog(@"promo", @"removed Premium banner");
    }
    return items;
}

void YTMGlassInstallPromoHooks(void) {
    YTMGlassInstallInstanceHook(@"YTIItemSectionRenderer", @"contentsArray", (IMP)YTMGlassItemSectionContents, &OriginalItemSectionContents);
    YTMGlassInstallInstanceHook(@"YTCommerceEventGroupHandler", @"addEventHandlers",
                              (IMP)YTMGlassCommerceHandlers, &OriginalCommerceHandlers);
    YTMGlassInstallInstanceHook(@"YTInterstitialPromoEventGroupHandler", @"addEventHandlers",
                              (IMP)YTMGlassInterstitialHandlers, &OriginalInterstitialHandlers);
    YTMGlassInstallInstanceHook(@"YTPromosheetEventGroupHandler", @"addEventHandlers",
                              (IMP)YTMGlassPromosheetHandlers, &OriginalPromosheetHandlers);
    NSArray<NSString *> *throttles = @[@"YTPromoThrottleController", @"YTPromoThrottleControllerImpl"];
    IMP canShow[2] = {(IMP)YTMGlassCanShowPromo0, (IMP)YTMGlassCanShowPromo1};
    IMP canShowCap[2] = {(IMP)YTMGlassCanShowPromoCap0, (IMP)YTMGlassCanShowPromoCap1};
    IMP canShowCaps[2] = {(IMP)YTMGlassCanShowPromoCaps0, (IMP)YTMGlassCanShowPromoCaps1};
    for (NSUInteger i = 0; i < 2; i++) {
        YTMGlassInstallInstanceHook(throttles[i], @"canShowThrottledPromo",
                                  canShow[i], &OriginalCanShowPromo[i]);
        YTMGlassInstallInstanceHook(throttles[i], @"canShowThrottledPromoWithFrequencyCap:",
                                  canShowCap[i], &OriginalCanShowPromoCap[i]);
        YTMGlassInstallInstanceHook(throttles[i], @"canShowThrottledPromoWithFrequencyCaps:",
                                  canShowCaps[i], &OriginalCanShowPromoCaps[i]);
    }
    YTMGlassInstallInstanceHook(@"YTSurveyController", @"showSurveyWithRenderer:surveyParentResponder:",
                              (IMP)YTMGlassShowSurvey, &OriginalShowSurvey);
    YTMGlassInstallInstanceHook(@"YTMealbarPromoController",
                              @"showMealbarPromoWithEvent:",
                              (IMP)YTMGlassMealbarPromo,
                              &OriginalMealbarPromo);
    YTMGlassInstallInstanceHook(@"YTPromosheetController",
                              @"presentPromosheetWithEvent:",
                              (IMP)YTMGlassPromosheet,
                              &OriginalPromosheet);
    YTMGlassInstallInstanceHook(@"YTUpgradeController", @"showUpgradeDialog",
                              (IMP)YTMGlassUpgradeDialog,
                              &OriginalUpgradeDialog);
    YTMGlassInstallInstanceHook(@"YTUpgradeController", @"showOldUpgradeDialog",
                              (IMP)YTMGlassOldUpgradeDialog,
                              &OriginalOldUpgradeDialog);
    YTMGlassInstallInstanceHook(@"YTGlobalConfig", @"shouldShowUpgrade",
                              (IMP)YTMGlassShouldShowUpgrade,
                              &OriginalShouldShowUpgrade);
    YTMGlassInstallInstanceHook(@"YTGlobalConfig", @"shouldShowUpgradeDialog",
                              (IMP)YTMGlassShouldShowUpgradeDialog,
                              &OriginalShouldShowUpgradeDialog);
    YTMGlassInstallInstanceHook(@"YTYouThereControllerImpl",
                              @"shouldShowYouTherePrompt",
                              (IMP)YTMGlassShouldShowYouThere,
                              &OriginalYouTherePrompt);
    YTMGlassInstallInstanceHook(@"YTYouThereControllerImpl", @"showYouTherePrompt",
                              (IMP)YTMGlassShowYouThere, &OriginalShowYouThere);
    YTMGlassInstallInstanceHook(@"YTYouThereController", @"shouldShowYouTherePrompt",
                              (IMP)YTMGlassLegacyShouldShowYouThere, &OriginalLegacyShouldShowYouThere);
    YTMGlassInstallInstanceHook(@"YTYouThereController", @"showYouTherePrompt",
                              (IMP)YTMGlassLegacyShowYouThere, &OriginalLegacyShowYouThere);
    YTMGlassInstallInstanceHook(@"YTColdConfig", @"enableYouthereCommandsOnIos",
                              (IMP)YTMGlassYouThereCommands, &OriginalYouThereCommands);
    YTMGlassInstallInstanceHook(@"YTIShowFullscreenInterstitialCommand",
                              @"shouldThrottleInterstitial",
                              (IMP)YTMGlassShouldThrottleInterstitial,
                              &OriginalThrottleInterstitial);
}
