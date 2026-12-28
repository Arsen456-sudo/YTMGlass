#import "../YTMGlass.h"
#import "../Runtime/Hooking.h"
#import "../UI/Assets.h"
#import "../Features/Downloads/DownloadLog.h"
#import "YTMGlassRootOptionsController.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>

// Adds a YTMGlass row to the account menu (tap your avatar).

static IMP OriginalSetAccountButtons;

static UIViewController *YTMGlassOwningController(UIView *view) {
    for (UIResponder *responder = view; responder != nil; responder = responder.nextResponder) {
        if ([responder isKindOfClass:[UIViewController class]]) return (UIViewController *)responder;
    }
    return nil;
}

static void YTMGlassPresentSettings(UIView *source) {
    UIViewController *presenter = YTMGlassOwningController(source);
    while (presenter.presentedViewController != nil) presenter = presenter.presentedViewController;
    if (presenter == nil) return;
    [presenter presentViewController:YTMGlassMakeSettingsNavigationController() animated:YES completion:nil];
}

static void YTMGlassSetAccountButtons(UIView *self, SEL _cmd, NSArray *upper, NSArray *lower) {
    NSMutableArray *buttons = [NSMutableArray arrayWithArray:upper ?: @[]];
    Class buttonClass = NSClassFromString(@"YTMAccountButton");
    SEL init = NSSelectorFromString(@"initWithTitle:identifier:icon:actionBlock:");
    if (buttonClass != Nil && [buttonClass instancesRespondToSelector:init]) {
        __weak UIView *weakSelf = self;
        void (^action)(BOOL) = ^(__unused BOOL finished) {
            UIView *strongSelf = weakSelf;
            if (strongSelf != nil) YTMGlassPresentSettings(strongSelf);
        };
        // Pre-colored so the menu's blue default tint can't recolor it.
        UIImage *icon = [YTMGlassGearImage() imageWithTintColor:UIColor.whiteColor
                                                 renderingMode:UIImageRenderingModeAlwaysOriginal];
        id button = ((id (*)(id, SEL, id, id, id, id))objc_msgSend)(
            [buttonClass alloc], init, @"YTMGlass", @"ytmglass", icon, action);
        if (button != nil) {
            // Match Music's own rows instead of the default blue tint.
            UIView *sample = [upper.firstObject isKindOfClass:UIView.class] ? upper.firstObject : nil;
            ((UIView *)button).tintColor = sample.tintColor ?: UIColor.labelColor;
            [buttons insertObject:button atIndex:0];
        }
    }
    ((void (*)(id, SEL, NSArray *, NSArray *))OriginalSetAccountButtons)(self, _cmd, buttons, lower);
}

void YTMGlassInstallMusicSettingsEntryHooks(void) {
    BOOL ok = YTMGlassInstallInstanceHook(@"YTMAvatarAccountView",
                                        @"setAccountMenuUpperButtons:lowerButtons:",
                                        (IMP)YTMGlassSetAccountButtons,
                                        &OriginalSetAccountButtons);
    YTMGlassDownloadLog(@"music", @"settings entry hook=%d", ok);
}
