#import "../../YTMGlass.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../../UI/Assets.h"
#import "../../UI/OverlayButtonHost.h"
#import "../Downloads/DownloadLog.h"

#import <AVFoundation/AVFoundation.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdlib.h>
#import <string.h>

static NSMutableDictionary<NSString *, NSNumber *> *YTMGlassMaximumRateOriginals;

static NSString * const YTMGlassLastRateKey = @"YTMGlass.Preference.Player.SavedRate";
static NSString * const YTMGlassStartRateKey = @"YTMGlass.Preference.Player.StartRate";
static NSString * const YTMGlassLegacyRateKey = @"YTMGlass.Preference.Player.DefaultRate";
static NSString * const YTMGlassLegacyModeKey =
    @"YTMGlass.Preference.Player.DefaultRateMode";

static NSString * const YTMGlassCustomRateKey = @"YTMGlass.Preference.Player.CustomRate";
static NSString * const YTMGlassShortsRateKey = @"YTMGlass.Preference.Shorts.PlaybackRate";

static const double YTMGlassRateFollowApp = 0.0;
static const double YTMGlassRateReuseLast = -1.0;
static const double YTMGlassRateUseCustom = -2.0;
static const double YTMGlassRateFloor = 0.25;
static const double YTMGlassRateCeiling = 5.0;

static BOOL YTMGlassRateIsUsable(double rate) {
    return isfinite(rate) && rate >= YTMGlassRateFloor && rate <= YTMGlassRateCeiling;
}

static double YTMGlassLastPlayedRate(void) {
    double rate = [NSUserDefaults.standardUserDefaults doubleForKey:YTMGlassLastRateKey];
    return YTMGlassRateIsUsable(rate) ? rate : 0.0;
}

static NSString * const YTMGlassRateMigratedKey =
    @"YTMGlass.Preference.Player.StartRateMigrated";

static double YTMGlassConfiguredStartRate(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults boolForKey:YTMGlassRateMigratedKey]) {
        return [defaults doubleForKey:YTMGlassStartRateKey];
    }
    [defaults setBool:YES forKey:YTMGlassRateMigratedKey];
    double migrated = YTMGlassRateFollowApp;
    switch ([defaults integerForKey:YTMGlassLegacyModeKey]) {
        case 1:
            migrated = YTMGlassRateReuseLast;
            break;
        case 2: {
            double legacy = [defaults doubleForKey:YTMGlassLegacyRateKey];
            if (YTMGlassRateIsUsable(legacy)) {
                [defaults setDouble:legacy forKey:YTMGlassCustomRateKey];
                migrated = YTMGlassRateUseCustom;
            }
            break;
        }
        default:
            break;
    }
    [defaults setDouble:migrated forKey:YTMGlassStartRateKey];
    return migrated;
}

static double YTMGlassShortsRate(void) {
    const double rate =
        [NSUserDefaults.standardUserDefaults doubleForKey:YTMGlassShortsRateKey];
    return YTMGlassRateIsUsable(rate) ? rate : 0.0;
}

static BOOL YTMGlassSourceUsesShortsRate(id source) {
    return YTMGlassShortsRate() > 0.0 && source != nil && YTMGlassPlayerIsShorts(source);
}

double YTMGlassStartPlaybackRate(void) {
    const double configured = YTMGlassConfiguredStartRate();
    if (configured == YTMGlassRateReuseLast) {
        const double last = YTMGlassLastPlayedRate();
        return last > 0.0 ? last : 1.0;
    }
    if (configured == YTMGlassRateUseCustom) {
        const double custom =
            [NSUserDefaults.standardUserDefaults doubleForKey:YTMGlassCustomRateKey];
        return YTMGlassRateIsUsable(custom) ? custom : 1.0;
    }
    return YTMGlassRateIsUsable(configured) ? configured : 1.0;
}

static BOOL YTMGlassSpeedMenuStyle(void) {
    return [YTMGlassPreferenceObject(@"YTMGlass.Preference.Player.SpeedButtonStyle") integerValue] == 1;
}

static BOOL YTMGlassDeliverRate(id target, NSString *name, double rate) {
    SEL selector = NSSelectorFromString(name);
    if (![target respondsToSelector:selector]) return NO;
    NSMethodSignature *signature = [target methodSignatureForSelector:selector];
    if (signature == nil || signature.numberOfArguments != 3) return NO;

    NSInvocation *call = [NSInvocation invocationWithMethodSignature:signature];
    call.target = target;
    call.selector = selector;

    const long long scaled = llround(rate * 100.0);
    switch ([signature getArgumentTypeAtIndex:2][0]) {
        case 'd': {
            double value = rate;
            [call setArgument:&value atIndex:2];
            break;
        }
        case 'f': {
            float value = (float)rate;
            [call setArgument:&value atIndex:2];
            break;
        }
        case '@': {
            id value = @(rate);
            [call setArgument:&value atIndex:2];
            break;
        }
        case 'c': case 'C': {
            char value = (char)scaled;
            [call setArgument:&value atIndex:2];
            break;
        }
        case 's': case 'S': {
            short value = (short)scaled;
            [call setArgument:&value atIndex:2];
            break;
        }
        case 'i': case 'I': {
            int value = (int)scaled;
            [call setArgument:&value atIndex:2];
            break;
        }
        case 'l': case 'L': case 'q': case 'Q': {
            long long value = scaled;
            [call setArgument:&value atIndex:2];
            break;
        }
        default:
            return NO;
    }
    [call invoke];
    return YES;
}

static NSString *YTMGlassSpeedText(double rate) {
    if (fabs(rate - round(rate)) < 0.001) {
        return [NSString stringWithFormat:@"%.0fx", rate];
    }
    if (fabs(rate * 2.0 - round(rate * 2.0)) < 0.001) {
        return [NSString stringWithFormat:@"%.1fx", rate];
    }
    return [NSString stringWithFormat:@"%.2fx", rate];
}

UIImage *YTMGlassSpeedButtonImage(BOOL plus) {
    CGSize size = CGSizeMake(22.0, 22.0);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSetStrokeColorWithColor(context, UIColor.whiteColor.CGColor);
    CGContextSetLineWidth(context, 2.0);
    CGContextAddEllipseInRect(context, CGRectInset((CGRect){CGPointZero, size}, 1.5, 1.5));
    CGContextMoveToPoint(context, 6.5, 11.0);
    CGContextAddLineToPoint(context, 15.5, 11.0);
    if (plus) {
        CGContextMoveToPoint(context, 11.0, 6.5);
        CGContextAddLineToPoint(context, 11.0, 15.5);
    }
    CGContextStrokePath(context);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

// System buttons crossfade title changes, which made fast +/- taps feel laggy.
static void YTMGlassSetSpeedTitle(UIButton *button, NSString *title) {
    if (button == nil || [title isEqualToString:[button titleForState:UIControlStateNormal]]) return;
    [UIView performWithoutAnimation:^{
        [button setTitle:title forState:UIControlStateNormal];
        [button layoutIfNeeded];
    }];
    YTMGlassOverlayButtonResized(button);
}

@interface YTMGlassSpeedCoordinator : NSObject
+ (instancetype)sharedCoordinator;
@property(nonatomic, weak) UIView *overlay;
@property(nonatomic, weak) UIButton *valueButton;
@property(nonatomic, weak) id rateSource;
@property(nonatomic, copy) NSString *primedVideo;
@property(nonatomic, assign) double observedRate;
@property(nonatomic, readonly) double currentRate;
- (void)decrease;
- (void)increase;
- (void)reset;
- (void)valueTapped:(UIButton *)sender;
- (void)valueHeld:(UILongPressGestureRecognizer *)recognizer;
- (BOOL)openSpeedMenuFrom:(UIButton *)sender;
@end

@implementation YTMGlassSpeedCoordinator

+ (instancetype)sharedCoordinator {
    static YTMGlassSpeedCoordinator *coordinator;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        coordinator = [YTMGlassSpeedCoordinator new];
    });
    return coordinator;
}

- (instancetype)init {
    self = [super init];
    if (self != nil) {
        _observedRate = 0.0;
        [NSNotificationCenter.defaultCenter
            addObserver:self
               selector:@selector(playbackTimeChanged:)
                   name:@"YTMGlassPlaybackTimeDidChange"
                 object:nil];
        [NSNotificationCenter.defaultCenter
            addObserver:self
               selector:@selector(preferencesChanged:)
                   name:YTMGlassPreferencesDidChangeNotification
                 object:nil];
    }
    return self;
}

- (double)rateFromObject:(id)object depth:(NSUInteger)depth {
    if (object == nil || depth > 2) {
        return 0.0;
    }
    for (NSString *name in @[@"playbackRate", @"currentPlaybackRate", @"rate"]) {
        SEL selector = NSSelectorFromString(name);
        NSMethodSignature *signature = [object methodSignatureForSelector:selector];
        if (![object respondsToSelector:selector] || signature == nil) {
            continue;
        }
        const char *type = signature.methodReturnType;
        double rate = 0.0;
        if (type[0] == 'd') {
            rate = ((double (*)(id, SEL))objc_msgSend)(object, selector);
        } else if (type[0] == 'f') {
            rate = ((float (*)(id, SEL))objc_msgSend)(object, selector);
        } else if (strchr("cislqCISLQ", type[0]) != NULL) {
            rate = ((NSInteger (*)(id, SEL))objc_msgSend)(object, selector);
        } else if (type[0] == '@') {
            id value = ((id (*)(id, SEL))objc_msgSend)(object, selector);
            if ([value respondsToSelector:@selector(doubleValue)]) {
                rate = [value doubleValue];
            }
        }
        if (isfinite(rate) && rate >= 0.25 && rate <= 5.0) {
            return rate;
        }
    }
    for (NSString *name in @[@"eventsDelegate", @"playbackController",
                              @"playerController", @"player"]) {
        SEL selector = NSSelectorFromString(name);
        if (![object respondsToSelector:selector]) {
            continue;
        }
        id child = ((id (*)(id, SEL))objc_msgSend)(object, selector);
        if (child == object) {
            continue;
        }
        double rate = [self rateFromObject:child depth:depth + 1];
        if (rate >= 0.25) {
            return rate;
        }
    }
    return 0.0;
}

- (NSString *)identifierForSource:(id)source {
    NSString *resolved = nil;
    for (NSString *probe in @[@"currentVideoID", @"videoID", @"videoId"]) {
        SEL selector = NSSelectorFromString(probe);
        if (![source respondsToSelector:selector]) continue;
        id candidate = ((id (*)(id, SEL))objc_msgSend)(source, selector);
        if (![candidate isKindOfClass:NSString.class]) continue;
        if ([candidate length] == 0) continue;
        resolved = candidate;
        break;
    }
    return resolved.length != 0 ? resolved : YTMGlassLastVideoID();
}

- (BOOL)primeStartRateForSource:(id)source {
    NSString *identifier = [self identifierForSource:source];
    if (identifier.length == 0) return NO;
    if ([self.primedVideo isEqualToString:identifier]) return NO;
    self.primedVideo = identifier;

    const double target = YTMGlassSourceUsesShortsRate(source)
        ? YTMGlassShortsRate() : YTMGlassStartPlaybackRate();
    if (!YTMGlassRateIsUsable(target)) return NO;
    const double playing = [self rateFromObject:source depth:0];
    if (fabs(playing - target) < 0.01) return NO;

    [self setRate:target];
    return YES;
}

- (void)preferencesChanged:(NSNotification *)notification {
    NSString *key = notification.userInfo[@"key"];
    if (![key isEqualToString:YTMGlassStartRateKey] &&
        ![key isEqualToString:YTMGlassLegacyRateKey] &&
        ![key isEqualToString:YTMGlassLegacyModeKey] &&
        ![key isEqualToString:YTMGlassShortsRateKey]) {
        return;
    }
    self.primedVideo = nil;
    id source = self.rateSource;
    if ([self rateFromObject:source depth:0] >= 0.25) {
        [self primeStartRateForSource:source];
    }
}

- (void)playbackTimeChanged:(NSNotification *)notification {
    self.rateSource = notification.object;
    if ([self primeStartRateForSource:notification.object]) {
        return;
    }
    double rate = [self rateFromObject:notification.object depth:0];
    if (rate < 0.25) {
        AVPlayer *player = self.activePlayer;
        if (player.rate >= 0.25f) {
            rate = player.rate;
        }
    }
    if (rate < 0.25 || rate > 5.0) {
        return;
    }
    self.observedRate = rate;
    if (!YTMGlassSourceUsesShortsRate(notification.object)) {
        [NSUserDefaults.standardUserDefaults setFloat:(float)rate
                                               forKey:YTMGlassLastRateKey];
    }
    YTMGlassSetSpeedTitle(self.valueButton, YTMGlassSpeedText(rate));
}

- (id)eventsDelegate {
    SEL selector = NSSelectorFromString(@"eventsDelegate");
    if ([self.overlay respondsToSelector:selector]) {
        return ((id (*)(id, SEL))objc_msgSend)(self.overlay, selector);
    }
    return nil;
}

- (double)currentRate {
    if (isfinite(self.observedRate) && self.observedRate >= 0.25 &&
        self.observedRate <= 5.0) {
        return self.observedRate;
    }
    double saved = YTMGlassLastPlayedRate();
    return saved >= 0.25 ? saved : 1.0;
}

- (AVPlayer *)activePlayerInLayer:(CALayer *)layer {
    if ([layer isKindOfClass:AVPlayerLayer.class]) {
        AVPlayer *player = ((AVPlayerLayer *)layer).player;
        if (player != nil) {
            return player;
        }
    }
    for (CALayer *child in layer.sublayers) {
        AVPlayer *player = [self activePlayerInLayer:child];
        if (player != nil) {
            return player;
        }
    }
    return nil;
}

- (AVPlayer *)activePlayer {
    UIView *root = self.overlay;
    while (root.superview != nil) {
        root = root.superview;
    }
    return [self activePlayerInLayer:root.layer];
}

- (BOOL)applyRate:(double)rate toObject:(id)object depth:(NSUInteger)depth {
    if (object == nil || depth > 2) {
        return NO;
    }
    if (YTMGlassDeliverRate(object, @"setPlaybackRate:", rate)) {
        return YES;
    }
    if (depth == 0 && YTMGlassDeliverRate(object, @"setRate:", rate)) {
        return YES;
    }
    for (NSString *name in @[@"eventsDelegate", @"playbackController",
                              @"playerController"]) {
        SEL selector = NSSelectorFromString(name);
        if (![object respondsToSelector:selector]) {
            continue;
        }
        id child = ((id (*)(id, SEL))objc_msgSend)(object, selector);
        if (child == object) {
            continue;
        }
        if ([self applyRate:rate toObject:child depth:depth + 1]) {
            return YES;
        }
    }
    return NO;
}

- (void)setRate:(double)rate {
    rate = MIN(5.0, MAX(0.25, rate));
    if (![self applyRate:rate toObject:self.eventsDelegate depth:0]) {
        [self applyRate:rate toObject:self.rateSource depth:0];
    }
    if (!YTMGlassSourceUsesShortsRate(self.rateSource)) {
        [NSUserDefaults.standardUserDefaults setFloat:(float)rate
                                               forKey:YTMGlassLastRateKey];
    }
    self.observedRate = rate;
    YTMGlassSetSpeedTitle(self.valueButton, YTMGlassSpeedText(rate));
}

- (void)decrease {
    [self setRate:(ceil(self.currentRate * 4.0 - 0.001) - 1.0) / 4.0];
}

- (void)increase {
    [self setRate:(floor(self.currentRate * 4.0 + 0.001) + 1.0) / 4.0];
}

- (void)reset {
    [self setRate:1.0];
}

- (void)valueTapped:(UIButton *)sender {
    if (!YTMGlassSpeedMenuStyle() || ![self openSpeedMenuFrom:sender]) {
        [self reset];
    }
}

// Holding the number opens YouTube's speed menu in either style.
- (void)valueHeld:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan) return;
    UIButton *button = [recognizer.view isKindOfClass:UIButton.class] ? (UIButton *)recognizer.view : nil;
    button.highlighted = NO;
    [button cancelTrackingWithEvent:nil];
    [[UIImpactFeedbackGenerator.alloc initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [self openSpeedMenuFrom:button];
}

- (BOOL)openSpeedMenuFrom:(UIButton *)sender {
    SEL open = NSSelectorFromString(@"didPressVarispeed:");
    // start from the tapped button: the last laid out overlay can be another player's
    for (UIResponder *responder = sender.window != nil ? (UIResponder *)sender : self.overlay; responder != nil;
         responder = responder.nextResponder) {
        if ([responder respondsToSelector:open]) {
            ((void (*)(id, SEL, id))objc_msgSend)(responder, open, sender);
            return YES;
        }
    }
    return NO;
}

@end

double YTMGlassCurrentPlaybackRate(void) {
    return [YTMGlassSpeedCoordinator sharedCoordinator].currentRate;
}

static NSString *const YTMGlassHoldSpeedKey =
    @"YTMGlass.Preference.Player.HoldSpeedEnabled";
static NSString *const YTMGlassHoldSpeedRateKey =
    @"YTMGlass.Preference.Player.HoldSpeedRate";


static BOOL YTMGlassHoldPillActive;

// Holding for speed: other player gestures (swipe to seek) stay off.
BOOL YTMGlassHoldSpeedActive(void) {
    return YTMGlassHoldPillActive;
}
static __weak id YTMGlassHoldPillNode;
static NSDictionary *YTMGlassHoldPillAttributes;
static NSString *YTMGlassHoldPillOriginalText;


static id YTMGlassSpeedValue(id object, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    return [object respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(object, selector) : nil;
}

void YTMGlassRouteSpeedMenuItem(id renderers, id actions, UIView *view, id responder) {
    SEL open = NSSelectorFromString(@"didPressVarispeed:");
    SEL extensionSelector = NSSelectorFromString(@"messageForFieldNumber:");
    if (![renderers isKindOfClass:NSArray.class] || ![actions isKindOfClass:NSArray.class] ||
        ![responder respondsToSelector:open]) {
        return;
    }
    NSArray *items = renderers;
    NSArray *built = actions;
    for (NSUInteger index = 0; index < items.count && index < built.count; index++) {
        id options = YTMGlassSpeedValue(YTMGlassSpeedValue(items[index], @"elementRenderer"), @"compatibilityOptions");
        if (![options respondsToSelector:extensionSelector]) continue;
        id extension = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(options, extensionSelector, 396644439);
        id identifier = YTMGlassSpeedValue(extension, @"menuItemIdentifier");
        if (![identifier isKindOfClass:NSString.class] ||
            ![identifier isEqualToString:@"menu_item_playback_speed"]) {
            continue;
        }
        id action = built[index];
        SEL setHandler = NSSelectorFromString(@"setHandler:");
        if (![action respondsToSelector:setHandler]) return;
        __weak id weakResponder = responder;
        __weak UIView *weakView = view;
        dispatch_block_t handler = ^{
            id target = weakResponder;
            if ([target respondsToSelector:open]) {
                ((void (*)(id, SEL, id))objc_msgSend)(target, open, weakView);
            }
        };
        ((void (*)(id, SEL, id))objc_msgSend)(action, setHandler, handler);
        @try {
            UIView *elementView = [YTMGlassSpeedValue(action, @"button") valueForKey:@"_elementView"];
            if ([elementView isKindOfClass:UIView.class]) elementView.userInteractionEnabled = NO;
        } @catch (__unused NSException *exception) {
        }
        return;
    }
}
