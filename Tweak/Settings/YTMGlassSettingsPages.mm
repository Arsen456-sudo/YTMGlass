#import "YTMGlassSettingsPages.h"
#import "../UI/OverlayButtonHost.h"
#import "../Features/Downloads/DownloadLog.h"
#import "YTMGlassSettingsSearch.h"
#import "../Features/Downloads/SABRDownloader.h"
#import "YTMGlassRootOptionsController.h"
#import "YTMGlassTabEditorController.h"
#import "YTMGlassExperimentsController.h"
#import "YTMGlassAppIconController.h"
#import "YTMGlassActionBarLayoutView.h"
#import "YTMGlassButtonLayoutView.h"
#import "../Runtime/Preferences.h"
#import "../YTMGlass.h"
#import "DuoKit.h"
#import "../Runtime/Localization.h"
#import "../UI/Assets.h"
#import "../UI/Notice.h"
#import "../Features/Downloads/YTMGlassBackupManager.h"
#import "../Features/Downloads/YTMGlassMediaImporter.h"
#import "../Features/SponsorBlock/SponsorPreferences.h"

#import <objc/runtime.h>
#import <objc/message.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <math.h>

typedef UIViewController * _Nonnull (^YTMGlassControllerBuilder)(void);
typedef void (^YTMGlassAction)(UIViewController *controller);

static const void *YTMGlassItemAssociation = &YTMGlassItemAssociation;
static const void *YTMGlassValueLabelAssociation = &YTMGlassValueLabelAssociation;

static NSArray<NSString *> *YTMGlassLocalizedList(NSArray<NSString *> *titles) {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:titles.count];
    for (NSString *title in titles) {
        [out addObject:YTMGlassLocalized(title)];
    }
    return out;
}

static NSDictionary *YTMGlassToggle(NSString *title,
                                   NSString *key,
                                   NSString *asset,
                                   NSString *symbol) {
    return @{
        @"type": @"toggle",
        @"title": YTMGlassLocalized(title),
        @"en": title,
        @"key": key,
        @"asset": asset ?: @"",
        @"symbol": symbol ?: @""
    };
}

static NSDictionary *YTMGlassWithFooter(NSDictionary *item, NSString *footer) {
    NSMutableDictionary *copy = [item mutableCopy];
    copy[@"footer"] = YTMGlassLocalized(footer);
    return copy;
}

static NSDictionary *YTMGlassInput(NSString *title, NSString *subtitle, NSString *key, NSString *placeholder) {
    return @{
        @"type": @"input",
        @"title": YTMGlassLocalized(title),
        @"en": title,
        @"subtitle": YTMGlassLocalized(subtitle ?: @""),
        @"key": key,
        @"placeholder": YTMGlassLocalized(placeholder ?: @""),
        @"asset": @"",
        @"symbol": @""
    };
}

static NSDictionary *YTMGlassToggleDetail(NSString *title,
                                         NSString *subtitle,
                                         NSString *key) {
    return @{
        @"type": @"toggle",
        @"title": YTMGlassLocalized(title),
        @"en": title,
        @"subtitle": YTMGlassLocalized(subtitle ?: @""),
        @"key": key,
        @"asset": @"",
        @"symbol": @""
    };
}

extern NSString *YTMGlassEdgeStatus(void);

static NSDictionary *YTMGlassPickerDetail(NSString *title,
                                        NSString *subtitle,
                                        NSString *key,
                                        NSArray<NSString *> *titles,
                                        NSArray *values,
                                        NSUInteger defaultIndex) {
    return @{
        @"type": @"picker",
        @"title": YTMGlassLocalized(title),
        @"en": title,
        @"subtitle": YTMGlassLocalized(subtitle ?: @""),
        @"key": key,
        @"titles": YTMGlassLocalizedList(titles),
        @"values": values,
        @"default": @(defaultIndex),
        @"asset": @"",
        @"symbol": @""
    };
}

static NSDictionary *YTMGlassPicker(NSString *title,
                                   NSString *key,
                                   NSArray<NSString *> *titles,
                                   NSArray *values,
                                   NSUInteger defaultIndex,
                                   NSString *asset,
                                   NSString *symbol) {
    return @{
        @"type": @"picker",
        @"title": YTMGlassLocalized(title),
        @"en": title,
        @"key": key,
        @"titles": YTMGlassLocalizedList(titles),
        @"values": values,
        @"default": @(defaultIndex),
        @"asset": asset ?: @"",
        @"symbol": symbol ?: @""
    };
}

static NSString *YTMGlassStepperText(NSDictionary *item, double value) {
    NSString *number = [NSString stringWithFormat:@"%.0f", value];
    if ([item[@"unit"] isEqualToString:@"count"]) {
        return [NSString stringWithFormat:@"%@: %@",
                item[@"title"] ?: YTMGlassLocalized(@"Limit"), number];
    }
    return [NSString stringWithFormat:YTMGlassLocalized(@"Seconds: %@"), number];
}

static NSDictionary *YTMGlassStepper(NSString *title,
                                    NSString *key,
                                    double minimum,
                                    double maximum,
                                    double step,
                                    double fallback) {
    return @{
        @"type": @"stepper",
        @"title": YTMGlassLocalized(title),
        @"en": title,
        @"key": key,
        @"minimum": @(minimum),
        @"maximum": @(maximum),
        @"step": @(step),
        @"fallback": @(fallback)
    };
}

static NSDictionary *YTMGlassCountStepper(NSString *title,
                                        NSString *key,
                                        double minimum,
                                        double maximum,
                                        double step,
                                        double fallback) {
    NSMutableDictionary *row =
        [YTMGlassStepper(title, key, minimum, maximum, step, fallback) mutableCopy];
    row[@"unit"] = @"count";
    return row;
}

static NSDictionary *YTMGlassSegmentedStacked(NSString *title,
                                            NSString *key,
                                            NSArray<NSString *> *titles,
                                            NSArray *values,
                                            NSUInteger defaultIndex) {
    return @{
        @"type": @"segmented",
        @"stacked": @YES,
        @"title": YTMGlassLocalized(title),
        @"en": title,
        @"key": key,
        @"titles": YTMGlassLocalizedList(titles),
        @"values": values,
        @"default": @(defaultIndex)
    };
}

static NSDictionary *YTMGlassSlider(NSString *title,
                                   NSString *key,
                                   double minimum,
                                   double maximum,
                                   double step,
                                   double fallback) {
    return @{
        @"type": @"slider",
        @"title": YTMGlassLocalized(title),
        @"en": title,
        @"key": key,
        @"minimum": @(minimum),
        @"maximum": @(maximum),
        @"step": @(step),
        @"fallback": @(fallback)
    };
}

static const void *YTMGlassStepTargetAssociation = &YTMGlassStepTargetAssociation;

static NSDictionary *YTMGlassStackedSlider(NSString *title,
                                         NSString *key,
                                         double minimum,
                                         double maximum,
                                         double step,
                                         double fallback,
                                         NSString *unit) {
    NSMutableDictionary *row =
        [YTMGlassSlider(title, key, minimum, maximum, step, fallback) mutableCopy];
    row[@"unit"] = unit ?: @"";
    row[@"stacked"] = @YES;
    return row;
}

static NSDictionary *YTMGlassPercentSlider(NSString *title,
                                         NSString *key,
                                         double minimum,
                                         double maximum,
                                         double step,
                                         double fallback) {
    NSMutableDictionary *item =
        [YTMGlassSlider(title, key, minimum, maximum, step, fallback) mutableCopy];
    item[@"unit"] = @"percent";
    item[@"stacked"] = @YES;
    return item;
}

static UIButton *YTMGlassStepControl(BOOL increment,
                                   UISlider *slider,
                                   id target,
                                   SEL action) {
    UIImageSymbolConfiguration *glyph =
        [UIImageSymbolConfiguration configurationWithPointSize:14.0
                                                        weight:UIImageSymbolWeightSemibold];
    UIButton *control = [UIButton buttonWithType:UIButtonTypeSystem];
    control.tag = increment ? 1 : -1;
    control.tintColor = YTMGlassAccentColor();
    [control setImage:[UIImage systemImageNamed:increment ? @"plus" : @"minus"
                              withConfiguration:glyph]
             forState:UIControlStateNormal];
    [control.widthAnchor constraintEqualToConstant:30.0].active = YES;
    objc_setAssociatedObject(control, YTMGlassStepTargetAssociation, slider,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [control addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return control;
}

static NSString *YTMGlassTrimmedNumber(double value) {
    NSString *text = [NSString stringWithFormat:@"%.2f", value];
    while ([text containsString:@"."] && [text hasSuffix:@"0"]) {
        text = [text substringToIndex:text.length - 1];
    }
    if ([text hasSuffix:@"."]) text = [text substringToIndex:text.length - 1];
    return text;
}

static NSString *YTMGlassSliderValueText(NSDictionary *item, double value) {
    NSString *unit = item[@"unit"];
    if ([unit isEqualToString:@"percent"]) {
        return [NSString stringWithFormat:@"%.0f%%", value];
    }
    if ([unit isEqualToString:@"speed"]) {
        return [YTMGlassTrimmedNumber(value) stringByAppendingString:@"x"];
    }
    return [NSString stringWithFormat:YTMGlassLocalized(@"%@ seconds"),
            [NSString stringWithFormat:@"%.0f", value]];
}

static NSDictionary *YTMGlassColor(NSString *title,
                                 NSString *key,
                                 NSString *fallback) {
    return @{
        @"type": @"color",
        @"title": YTMGlassLocalized(title),
        @"en": title,
        @"key": key,
        @"fallback": fallback
    };
}

static NSDictionary *YTMGlassColorDetail(NSString *title, NSString *subtitle, NSString *key, NSString *fallback) {
    NSMutableDictionary *item = [YTMGlassColor(title, key, fallback) mutableCopy];
    item[@"subtitle"] = YTMGlassLocalized(subtitle ?: @"");
    return item;
}

static NSString *YTMGlassHexFromColor(UIColor *color) {
    CGFloat red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha]) return @"#00D400";
    return [NSString stringWithFormat:@"#%02X%02X%02X",
            (int)lround(red * 255.0), (int)lround(green * 255.0),
            (int)lround(blue * 255.0)];
}

static UIColor *YTMGlassColorFromHex(NSString *hex) {
    NSString *value = [[hex ?: @"" stringByReplacingOccurrencesOfString:@"#"
                                                                withString:@""] uppercaseString];
    if (value.length != 6) return UIColor.systemGreenColor;
    unsigned int rgb = 0;
    [[NSScanner scannerWithString:value] scanHexInt:&rgb];
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:1.0];
}

static NSDictionary *YTMGlassActionDetail(NSString *title,
                                         NSString *subtitle,
                                         YTMGlassAction action) {
    return @{
        @"type": @"action",
        @"title": YTMGlassLocalized(title),
        @"en": title,
        @"subtitle": YTMGlassLocalized(subtitle ?: @""),
        @"asset": @"",
        @"symbol": @"",
        @"action": [action copy]
    };
}

typedef NSString *_Nonnull (^YTMGlassInfoProvider)(void);

// A read-only row: title with a value under it that's worked out each time
// the page shows.
static NSDictionary *YTMGlassInfo(NSString *title, YTMGlassInfoProvider provider) {
    return @{
        @"type": @"info",
        @"title": YTMGlassLocalized(title),
        @"en": title,
        @"subtitle": @" ",
        @"asset": @"",
        @"symbol": @"",
        @"provider": [provider copy]
    };
}

static NSString *const YTMGlassLastBackupDateKey = @"YTMGlass.Backup.LastDate";
static NSString *const YTMGlassLastBackupSizeKey = @"YTMGlass.Backup.LastSize";

static UIColor *YTMGlassSettingsBackground(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return YTMGlassInterfaceBackgroundColor(traits);
    }];
}

static UIColor *YTMGlassSettingsCellBackground(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return YTMGlassInterfaceBackgroundColor(traits);
    }];
}

BOOL YTMGlassPreferenceNeedsRestart(NSString *key) {
    return [@[
        YTMGlassOLEDKey,
        @"YTMGlass.Preference.Music.Theme",
        @"YTMGlass.Preference.Music.PiP",
        @"YTMGlass.Preference.Navigation.PremiumLogo",
        @"YTMGlass.Preference.Navigation.LogoHidden",
        @"YTMGlass.Preference.App.LayoutIdiom",
        @"YTMGlass.Preference.App.RTLDisabled",
        @"YTMGlass.Preference.App.ProMotion",
        @"YTMGlass.Preference.Playback.LegacyQualityMenu",
        @"YTMGlass.Preference.Navigation.StatusBarHidden",
        @"YTMGlass.Preference.Tabs.Glass",
        @"YTMGlass.Preference.Tabs.GlassMode",
        @"YTMGlass.Preference.Glass.TopBar",
        @"YTMGlass.Preference.Glass.Menus",
        @"YTMGlass.Preference.Glass.Notices",
        @"YTMGlass.Preference.Glass.Player",
        @"YTMGlass.Preference.Glass.MiniPlayer",
        @"YTMGlass.Preference.Glass.ArtworkCurve",
        @"YTMGlass.Preference.Tabs.Startup",
        @"YTMGlass.Preference.Playback.CaptionsAlwaysOn",
        @"YTMGlass.Preference.Playback.CaptionsMode",
        @"YTMGlass.Preference.Feed.HomeTabsHidden",
        @"YTMGlass.Preference.Shorts.LiveHidden",
        @"YTMGlass.Preference.Shorts.PostsHidden",
        @"YTMGlass.Preference.Language",
        @"YTMGlass.Preference.Navigation.NotificationsHidden"
    ] containsObject:key];
}

void YTMGlassShowRestartNotice(UIViewController *controller) {
    UIView *host = controller.navigationController.view ?: controller.view;
    UIView *old = [host viewWithTag:0x594B524E];
    [old removeFromSuperview];
    UIView *notice = [UIView new];
    notice.tag = 0x594B524E;
    notice.backgroundColor = [UIColor colorWithWhite:0.72 alpha:0.96];
    notice.layer.cornerRadius = 8.0;
    notice.layer.masksToBounds = YES;
    notice.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *label = [UILabel new];
    label.text = YTMGlassLocalized(@"Your changes take effect once YouTube Music restarts.");
    label.textColor = UIColor.labelColor;
    label.font = [UIFont systemFontOfSize:13.0];
    label.numberOfLines = 2;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [notice addSubview:label];
    if (YTMGlassApplyGlassBackground(notice, NO)) notice.layer.cornerRadius = 16.0;
    [host addSubview:notice];
    UILayoutGuide *safe = host.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [notice.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:8.0],
        [notice.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-8.0],
        [notice.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8.0],
        [notice.heightAnchor constraintEqualToConstant:48.0],
        [label.leadingAnchor constraintEqualToAnchor:notice.leadingAnchor constant:14.0],
        [label.trailingAnchor constraintEqualToAnchor:notice.trailingAnchor constant:-14.0],
        [label.centerYAnchor constraintEqualToAnchor:notice.centerYAnchor]
    ]];
    notice.alpha = 0.0;
    [UIView animateWithDuration:0.2 animations:^{ notice.alpha = 1.0; }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.2 animations:^{ notice.alpha = 0.0; }
                         completion:^(__unused BOOL finished) { [notice removeFromSuperview]; }];
    });
}

static void YTMGlassStorePickerValue(NSString *key, id value,
                                   __unused NSUInteger index) {
    YTMGlassSetPreferenceObject(key, value);
}

static UIImage *YTMGlassBlankChoiceIcon(void) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(24.0, 24.0), NO, 0.0);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

void YTMGlassPresentSelectionMenu(UIViewController *presenter,
                                UIView *sourceView,
                                NSString *title,
                                NSArray<NSString *> *titles,
                                NSUInteger selectedIndex,
                                YTMGlassChoiceHandler handler) {
    (void)title;
    (void)sourceView;
    if (titles.count == 0) {
        return;
    }
    selectedIndex = MIN(selectedIndex, titles.count - 1);
    Class actionClass = NSClassFromString(@"YTActionSheetAction");
    SEL makeAction = NSSelectorFromString(@"actionWithTitle:iconImage:style:handler:");
    id sheet = [actionClass respondsToSelector:makeAction] ? YTMGlassMakeSheet(nil, nil) : nil;
    if (sheet != nil) {
        UIImage *check = [[UIImage systemImageNamed:@"checkmark"]
            imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        UIImage *blank = YTMGlassBlankChoiceIcon();
        [titles enumerateObjectsUsingBlock:^(NSString *choice, NSUInteger index, BOOL *stop) {
            (void)stop;
            dispatch_block_t selection = ^{
                if (handler != nil) {
                    handler(index);
                }
            };
            id action = ((id (*)(id, SEL, id, id, NSInteger, id))objc_msgSend)(
                actionClass, makeAction, choice,
                index == selectedIndex ? check : blank, 0, selection);
            SEL addAction = NSSelectorFromString(@"addAction:");
            if ([sheet respondsToSelector:addAction]) {
                ((void (*)(id, SEL, id))objc_msgSend)(sheet, addAction, action);
            }
        }];
        YTMGlassShowSheet(sheet, presenter);
        return;
    }
    YTMGlassShowNotice(YTMGlassLocalized(@"YouTube menu unavailable"));
}

void YTMGlassPresentChoiceMenu(UIViewController *presenter,
                             UIView *sourceView,
                             NSString *title,
                             NSArray<NSString *> *titles,
                             NSArray *values,
                             NSString *key,
                             NSUInteger defaultIndex,
                             YTMGlassChoiceHandler handler) {
    id selected = YTMGlassPreferenceObject(key);
    NSUInteger selectedIndex = [values indexOfObject:selected];
    if (selectedIndex == NSNotFound) {
        selectedIndex = MIN(defaultIndex, values.count - 1);
    }
    YTMGlassPresentSelectionMenu(presenter, sourceView, title, titles, selectedIndex,
        ^(NSUInteger index) {
            YTMGlassStorePickerValue(key, values[index], index);
            if (([key isEqualToString:@"YTMGlass.Preference.Gestures.BrightnessSide"] ||
                 [key isEqualToString:@"YTMGlass.Preference.Gestures.VolumeSide"]) && index < 2) {
                NSString *otherKey = [key isEqualToString:@"YTMGlass.Preference.Gestures.BrightnessSide"]
                    ? @"YTMGlass.Preference.Gestures.VolumeSide" : @"YTMGlass.Preference.Gestures.BrightnessSide";
                id otherValue = YTMGlassPreferenceObject(otherKey);
                NSInteger otherSide = otherValue == nil
                    ? ([otherKey isEqualToString:@"YTMGlass.Preference.Gestures.BrightnessSide"] ? 1 : 0)
                    : [otherValue integerValue];
                if (otherSide == [values[index] integerValue] || otherSide == 3) {
                    YTMGlassStorePickerValue(otherKey, @([values[index] integerValue] == 0),
                                           [values[index] integerValue] == 0 ? 1 : 0);
                }
            }
            if ([key isEqualToString:@"YTMGlass.Preference.Gestures.VolumeSide"] &&
                [values[index] integerValue] == 3) {
                YTMGlassStorePickerValue(@"YTMGlass.Preference.Gestures.BrightnessSide", @2, 2);
            }
            if (handler != nil) handler(index);
        });
}

NSString *YTMGlassPickerSummary(NSString *key,
                              NSArray<NSString *> *titles,
                              NSArray *values,
                              NSUInteger defaultIndex) {
    if ([key isEqualToString:YTMGlassAppIconKey]) return YTMGlassCurrentAppIconTitle();
    id selected = YTMGlassPreferenceObject(key);
    NSUInteger index = [values indexOfObject:selected];
    if (index == NSNotFound || index >= titles.count) {
        index = MIN(defaultIndex, titles.count - 1);
    }
    return titles.count == 0 ? @"" : titles[index];
}

@interface YTMGlassPickerController : UITableViewController
- (instancetype)initWithTitle:(NSString *)title
                           key:(NSString *)key
                        titles:(NSArray<NSString *> *)titles
                        values:(NSArray *)values
                  defaultIndex:(NSUInteger)defaultIndex;
@end

@implementation YTMGlassPickerController {
    NSString *_preferenceKey;
    NSArray<NSString *> *_titles;
    NSArray *_values;
    NSUInteger _defaultIndex;
}

- (instancetype)initWithTitle:(NSString *)title
                           key:(NSString *)key
                        titles:(NSArray<NSString *> *)titles
                        values:(NSArray *)values
                  defaultIndex:(NSUInteger)defaultIndex {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self != nil) {
        self.title = title;
        _preferenceKey = [key copy];
        _titles = [titles copy];
        _values = [values copy];
        _defaultIndex = defaultIndex;
    }
    return self;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (YTMGlassOwnsNavigationController(self.navigationController)) {
        [self.navigationController setNavigationBarHidden:NO animated:NO];
    }
    YTMGlassApplyAppearance(self);
    self.tableView.backgroundColor = YTMGlassSettingsBackground();
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return (NSInteger)_titles.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"YTMGlassPickerCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];
    }
    id selected = YTMGlassPreferenceObject(_preferenceKey);
    NSUInteger selectedIndex = [_values indexOfObject:selected];
    if (selectedIndex == NSNotFound) {
        selectedIndex = MIN(_defaultIndex, _values.count - 1);
    }
    cell.textLabel.text = _titles[(NSUInteger)indexPath.row];
    cell.textLabel.font = [UIFont systemFontOfSize:17.0];
    cell.textLabel.textColor = UIColor.labelColor;
    cell.backgroundColor = YTMGlassSettingsCellBackground();
    cell.accessoryType = (NSUInteger)indexPath.row == selectedIndex
        ? UITableViewCellAccessoryCheckmark
        : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    id value = _values[(NSUInteger)indexPath.row];
    YTMGlassStorePickerValue(_preferenceKey, value, (NSUInteger)indexPath.row);
    [tableView reloadData];
    if (YTMGlassPreferenceNeedsRestart(_preferenceKey)) YTMGlassShowRestartNotice(self);
}

@end

// Quick Setup's More Options switch, which adds its second set of rows.
static NSString * const YTMGlassSetupMoreKey = @"YTMGlass.Preference.Setup.MoreOptions";
static NSDictionary *YTMGlassSetupDefinition(void);

static const void *YTMGlassClearPageKey = &YTMGlassClearPageKey;

void YTMGlassSetSettingsPageClear(UIViewController *controller) {
    objc_setAssociatedObject(controller, YTMGlassClearPageKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL YTMGlassSettingsPageIsClear(UIViewController *controller) {
    return [objc_getAssociatedObject(controller, YTMGlassClearPageKey) boolValue];
}

@interface YTMGlassOptionsController : UITableViewController
    <UIDocumentPickerDelegate, UIColorPickerViewControllerDelegate>
- (instancetype)initWithTitle:(NSString *)title
                      sections:(NSArray<NSArray<NSDictionary *> *> *)sections
                sectionTitles:(NSArray<NSString *> *)sectionTitles;
- (void)replaceSections:(NSArray<NSArray<NSDictionary *> *> *)sections
          sectionTitles:(NSArray<NSString *> *)sectionTitles;
// A paragraph shown above the first row.
@property(nonatomic, copy) NSString *intro;
@end

@implementation YTMGlassOptionsController {
    NSArray<NSArray<NSDictionary *> *> *_sections;
    NSArray<NSString *> *_sectionTitles;
    NSInteger _pickerMode;
    NSString *_importCategory;
    NSString *_colorKey;
    NSIndexPath *_colorPath;
    UIView *_backupOverlay;
    UILabel *_backupOverlayLabel;
    NSURL *_pendingBackupURL;
    BOOL _backupRunning;
    BOOL _restoreRunning;
    YTMGlassButtonLayoutView *_layoutView;
    YTMGlassActionBarLayoutView *_actionLayoutView;
    UIView *_introView;
    UILabel *_introLabel;
}

- (instancetype)initWithTitle:(NSString *)title
                      sections:(NSArray<NSArray<NSDictionary *> *> *)sections
                sectionTitles:(NSArray<NSString *> *)sectionTitles {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self != nil) {
        self.title = title;
        _sections = [sections copy];
        _sectionTitles = [sectionTitles copy];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.cellLayoutMarginsFollowReadableWidth = NO;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 50.0;
    if (@available(iOS 15.0, *)) {
        self.tableView.sectionHeaderTopPadding = 0.0;
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (YTMGlassOwnsNavigationController(self.navigationController)) {
        [self.navigationController setNavigationBarHidden:NO animated:NO];
    }
    YTMGlassApplyAppearance(self);
    self.tableView.backgroundColor = YTMGlassSettingsPageIsClear(self) ?
        UIColor.clearColor : YTMGlassSettingsBackground();
    [self.tableView reloadData];
}

// Quick Setup on first launch sits over the welcome glow.
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell
    forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)indexPath;
    if (YTMGlassSettingsPageIsClear(self)) cell.backgroundColor = UIColor.clearColor;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutIntro];
}

// A table header keeps the height it was given, so it's measured again
// whenever the width changes.
- (void)layoutIntro {
    if (self.intro.length == 0) return;
    const CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (width <= 0.0) return;
    if (_introView == nil) {
        _introLabel = [UILabel new];
        _introLabel.text = self.intro;
        _introLabel.font = [UIFont systemFontOfSize:15.0];
        _introLabel.textColor = UIColor.secondaryLabelColor;
        _introLabel.numberOfLines = 0;
        _introView = [UIView new];
        [_introView addSubview:_introLabel];
    }
    const UIEdgeInsets margins = self.tableView.layoutMargins;
    const CGFloat textWidth = MAX(0.0, width - margins.left - margins.right);
    const CGFloat textHeight = ceil([_introLabel sizeThatFits:
        CGSizeMake(textWidth, CGFLOAT_MAX)].height);
    _introLabel.frame = CGRectMake(margins.left, 12.0, textWidth, textHeight);
    const CGRect frame = CGRectMake(0.0, 0.0, width, textHeight + 16.0);
    if (self.tableView.tableHeaderView == _introView &&
        CGRectEqualToRect(_introView.frame, frame)) return;
    _introView.frame = frame;
    self.tableView.tableHeaderView = _introView;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    return (NSInteger)_sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    return (NSInteger)_sections[(NSUInteger)section].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    (void)tableView;
    if ((NSUInteger)section >= _sectionTitles.count) {
        return nil;
    }
    NSString *title = _sectionTitles[(NSUInteger)section];
    return title.length == 0 ? nil : title;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    (void)tableView;
    id footer = _sections[(NSUInteger)section].lastObject[@"footer"];
    return [footer isKindOfClass:NSString.class] ? footer : nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    id footer = _sections[(NSUInteger)section].lastObject[@"footer"];
    return [footer isKindOfClass:NSString.class] ? UITableViewAutomaticDimension : tableView.sectionFooterHeight;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    (void)tableView;
    NSString *title = (NSUInteger)section < _sectionTitles.count
        ? _sectionTitles[(NSUInteger)section]
        : @"";
    return title.length == 0 ? 18.0 : 38.0;
}

- (YTMGlassButtonLayoutView *)layoutView {
    if (_layoutView != nil) return _layoutView;
    _layoutView = [YTMGlassButtonLayoutView new];
    __weak YTMGlassOptionsController *weakSelf = self;
    _layoutView.changeHandler = ^{
        YTMGlassOptionsController *strongSelf = weakSelf;
        if (strongSelf == nil) return;
        // the hidden tray can grow a line, and the button toggles follow along
        UITableView *table = strongSelf.tableView;
        NSMutableArray *paths = [NSMutableArray array];
        for (NSIndexPath *path in table.indexPathsForVisibleRows) {
            if (![strongSelf->_sections[(NSUInteger)path.section][(NSUInteger)path.row][@"type"] isEqualToString:@"layout"]) {
                [paths addObject:path];
            }
        }
        [UIView performWithoutAnimation:^{
            [table reloadRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
        }];
        [table beginUpdates];
        [table endUpdates];
    };
    _layoutView.heightHandler = ^{
        UITableView *table = weakSelf.tableView;
        [table beginUpdates];
        [table endUpdates];
    };
    return _layoutView;
}

- (YTMGlassActionBarLayoutView *)actionLayoutView {
    if (_actionLayoutView != nil) return _actionLayoutView;
    _actionLayoutView = [YTMGlassActionBarLayoutView new];
    __weak YTMGlassOptionsController *weakSelf = self;
    // the Remove toggles below follow along
    _actionLayoutView.changeHandler = ^{
        YTMGlassOptionsController *strongSelf = weakSelf;
        if (strongSelf == nil) return;
        UITableView *table = strongSelf.tableView;
        NSMutableArray *paths = [NSMutableArray array];
        for (NSIndexPath *path in table.indexPathsForVisibleRows) {
            if (![strongSelf->_sections[(NSUInteger)path.section][(NSUInteger)path.row][@"type"] isEqualToString:@"actionlayout"]) {
                [paths addObject:path];
            }
        }
        [UIView performWithoutAnimation:^{
            [table reloadRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
        }];
        [table beginUpdates];
        [table endUpdates];
    };
    _actionLayoutView.heightHandler = ^{
        UITableView *table = weakSelf.tableView;
        [UIView performWithoutAnimation:^{
            [table beginUpdates];
            [table endUpdates];
        }];
    };
    return _actionLayoutView;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *item = _sections[(NSUInteger)indexPath.section][(NSUInteger)indexPath.row];
    NSString *type = item[@"type"];
    if ([type isEqualToString:@"layout"]) {
        return [[self layoutView] heightForWidth:CGRectGetWidth(tableView.bounds)];
    }
    if ([type isEqualToString:@"actionlayout"]) {
        return [[self actionLayoutView] heightForWidth:CGRectGetWidth(tableView.bounds)];
    }
    if ([type isEqualToString:@"text"]) {
        return 92.0;
    }
    if ([type isEqualToString:@"slider"]) {
        return [item[@"stacked"] boolValue] ? 78.0 : 58.0;
    }
    if ([type isEqualToString:@"segmented"] && [item[@"stacked"] boolValue]) {
        return 74.0;
    }
    return [item[@"subtitle"] length] == 0 ? 40.0 : 56.0;
}

- (void)tableView:(UITableView *)tableView
willDisplayHeaderView:(UIView *)view
        forSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    if ([view isKindOfClass:UITableViewHeaderFooterView.class]) {
        UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
        header.textLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightRegular];
        header.textLabel.textColor = UIColor.secondaryLabelColor;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *item = _sections[(NSUInteger)indexPath.section][(NSUInteger)indexPath.row];
    NSString *type = item[@"type"];
    if ([type isEqualToString:@"layout"]) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"YTMGlassLayout"];
        if (cell == nil) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"YTMGlassLayout"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        cell.backgroundColor = YTMGlassSettingsCellBackground();
        YTMGlassButtonLayoutView *view = [self layoutView];
        view.frame = cell.contentView.bounds;
        view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [cell.contentView addSubview:view];
        return cell;
    }
    if ([type isEqualToString:@"actionlayout"]) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"YTMGlassActionLayout"];
        if (cell == nil) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"YTMGlassActionLayout"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        cell.backgroundColor = YTMGlassSettingsCellBackground();
        YTMGlassActionBarLayoutView *view = [self actionLayoutView];
        view.frame = cell.contentView.bounds;
        view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [cell.contentView addSubview:view];
        return cell;
    }
    UITableViewCellStyle style;
    if ([type isEqualToString:@"picker"]) {
        style = [item[@"subtitle"] length] == 0
            ? UITableViewCellStyleValue1
            : UITableViewCellStyleSubtitle;
    } else {
        style = [item[@"subtitle"] length] == 0
            ? UITableViewCellStyleDefault
            : UITableViewCellStyleSubtitle;
    }
    NSString *identifier = [NSString stringWithFormat:@"YTMGlassOption-%ld", (long)style];
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:style reuseIdentifier:identifier];
    }

    [[cell.contentView viewWithTag:8801] removeFromSuperview];
    [[cell.contentView viewWithTag:8802] removeFromSuperview];
    [[cell.contentView viewWithTag:4271] removeFromSuperview];

    cell.textLabel.text = item[@"title"];
    cell.detailTextLabel.text = item[@"subtitle"];
    cell.textLabel.font = [UIFont systemFontOfSize:17.0];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
    cell.textLabel.numberOfLines = 1;
    cell.detailTextLabel.numberOfLines = 2;
    cell.textLabel.textColor = UIColor.labelColor;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.backgroundColor = YTMGlassSettingsCellBackground();
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.imageView.image = nil;

    if ([type isEqualToString:@"toggle"]) {
        UISwitch *toggle = [UISwitch new];
        toggle.transform = CGAffineTransformMakeScale(0.95, 0.95);
        toggle.onTintColor = YTMGlassAccentColor();
        id stored = YTMGlassPreferenceObject(item[@"key"]);
        toggle.on = [stored respondsToSelector:@selector(boolValue)] && [stored boolValue];
        objc_setAssociatedObject(toggle,
                                 YTMGlassItemAssociation,
                                 item,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [toggle addTarget:self
                   action:@selector(toggleChanged:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"segmented"]) {
        UISegmentedControl *control = [[UISegmentedControl alloc] initWithItems:item[@"titles"]];
        id selected = YTMGlassPreferenceObject(item[@"key"]);
        NSUInteger selectedIndex = [item[@"values"] indexOfObject:selected];
        control.selectedSegmentIndex = selectedIndex == NSNotFound
            ? [item[@"default"] unsignedIntegerValue]
            : selectedIndex;
        objc_setAssociatedObject(control,
                                 YTMGlassItemAssociation,
                                 item,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [control addTarget:self
                    action:@selector(segmentChanged:)
          forControlEvents:UIControlEventValueChanged];
        if ([item[@"stacked"] boolValue]) {
            UILabel *caption = [UILabel new];
            caption.tag = 8802;
            caption.text = item[@"title"];
            caption.font = [UIFont systemFontOfSize:16.0];
            caption.textColor = UIColor.labelColor;
            caption.translatesAutoresizingMaskIntoConstraints = NO;
            [cell.contentView addSubview:caption];
            control.tag = 8801;
            control.translatesAutoresizingMaskIntoConstraints = NO;
            [cell.contentView addSubview:control];
            UILayoutGuide *guide = cell.contentView.layoutMarginsGuide;
            [NSLayoutConstraint activateConstraints:@[
                [caption.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor],
                [caption.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor],
                [caption.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor
                                                  constant:8.0],
                [control.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor],
                [control.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor],
                [control.topAnchor constraintEqualToAnchor:caption.bottomAnchor
                                                  constant:8.0],
                [control.heightAnchor constraintEqualToConstant:30.0]
            ]];
            cell.textLabel.text = nil;
            cell.accessoryView = nil;
        } else {
            CGFloat width = MAX(128.0, [item[@"titles"] count] * 68.0);
            control.frame = CGRectMake(0.0, 0.0, width, 30.0);
            cell.accessoryView = control;
        }
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"stepper"]) {
        double stored = [YTMGlassPreferenceObject(item[@"key"]) doubleValue];
        double value = stored > 0.0 ? stored : [item[@"fallback"] doubleValue];
        cell.textLabel.text = YTMGlassStepperText(item, value);
        UIStepper *stepper = [UIStepper new];
        stepper.tintColor = YTMGlassAccentColor();
        stepper.minimumValue = [item[@"minimum"] doubleValue];
        stepper.maximumValue = [item[@"maximum"] doubleValue];
        stepper.stepValue = [item[@"step"] doubleValue];
        stepper.value = value;
        objc_setAssociatedObject(stepper,
                                 YTMGlassItemAssociation,
                                 item,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(stepper,
                                 YTMGlassValueLabelAssociation,
                                 cell,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [stepper addTarget:self
                    action:@selector(stepperChanged:)
          forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = stepper;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"slider"] && [item[@"stacked"] boolValue]) {
        double stored = [YTMGlassPreferenceObject(item[@"key"]) doubleValue];
        double value = stored > 0.0 ? stored : [item[@"fallback"] doubleValue];

        UILabel *caption = [UILabel new];
        caption.text = item[@"title"];
        caption.font = [UIFont systemFontOfSize:16.0];
        caption.textColor = UIColor.labelColor;

        UILabel *readout = [UILabel new];
        readout.font = [UIFont monospacedDigitSystemFontOfSize:15.0
                                                        weight:UIFontWeightSemibold];
        readout.textColor = YTMGlassAccentColor();
        readout.textAlignment = NSTextAlignmentRight;
        readout.text = YTMGlassSliderValueText(item, value);
        [readout setContentCompressionResistancePriority:UILayoutPriorityRequired
                                                 forAxis:UILayoutConstraintAxisHorizontal];

        UISlider *slider = [UISlider new];
        slider.minimumTrackTintColor = YTMGlassAccentColor();
        slider.minimumValue = [item[@"minimum"] floatValue];
        slider.maximumValue = [item[@"maximum"] floatValue];
        slider.value = (float)value;
        objc_setAssociatedObject(slider, YTMGlassItemAssociation, item,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(slider, YTMGlassValueLabelAssociation, readout,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [slider addTarget:self
                   action:@selector(sliderChanged:)
         forControlEvents:UIControlEventValueChanged];

        UIStackView *heading = [[UIStackView alloc] initWithArrangedSubviews:@[caption, readout]];
        heading.axis = UILayoutConstraintAxisHorizontal;
        heading.spacing = 8.0;

        UIStackView *track = [[UIStackView alloc] initWithArrangedSubviews:@[
            YTMGlassStepControl(NO, slider, self, @selector(sliderStepped:)),
            slider,
            YTMGlassStepControl(YES, slider, self, @selector(sliderStepped:))
        ]];
        track.axis = UILayoutConstraintAxisHorizontal;
        track.alignment = UIStackViewAlignmentCenter;
        track.spacing = 10.0;

        UIStackView *container = [[UIStackView alloc] initWithArrangedSubviews:@[heading, track]];
        container.tag = 4271;
        container.axis = UILayoutConstraintAxisVertical;
        container.spacing = 6.0;
        container.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:container];

        UILayoutGuide *guide = cell.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [container.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor],
            [container.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor],
            [container.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor
                                                constant:8.0],
            [container.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor
                                                   constant:-8.0]
        ]];
        cell.textLabel.text = nil;
        cell.accessoryView = nil;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"slider"]) {
        double stored = [YTMGlassPreferenceObject(item[@"key"]) doubleValue];
        double value = stored > 0.0 ? stored : [item[@"fallback"] doubleValue];
        UIView *accessory = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 158.0, 46.0)];
        UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0.0, 0.0, 158.0, 30.0)];
        slider.minimumTrackTintColor = YTMGlassAccentColor();
        slider.minimumValue = [item[@"minimum"] floatValue];
        slider.maximumValue = [item[@"maximum"] floatValue];
        slider.value = (float)value;
        UILabel *valueLabel = [[UILabel alloc] initWithFrame:CGRectMake(0.0, 28.0, 158.0, 14.0)];
        valueLabel.font = [UIFont systemFontOfSize:10.0];
        valueLabel.textColor = UIColor.tertiaryLabelColor;
        valueLabel.textAlignment = NSTextAlignmentRight;
        valueLabel.text = YTMGlassSliderValueText(item, value);
        objc_setAssociatedObject(slider, YTMGlassItemAssociation, item, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(slider, YTMGlassValueLabelAssociation, valueLabel, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
        [accessory addSubview:slider];
        [accessory addSubview:valueLabel];
        cell.accessoryView = accessory;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"picker"]) {
        NSString *summary = YTMGlassPickerSummary(
            item[@"key"],
            item[@"titles"],
            item[@"values"],
            [item[@"default"] unsignedIntegerValue]
        );
        if ([item[@"subtitle"] length] == 0) {
            cell.detailTextLabel.text = summary;
            cell.detailTextLabel.textColor = YTMGlassAccentColor();
        } else {
            UILabel *value = [UILabel new];
            value.text = summary;
            value.font = [UIFont systemFontOfSize:15.0];
            value.textColor = YTMGlassAccentColor();
            value.textAlignment = NSTextAlignmentRight;
            [value sizeToFit];
            cell.accessoryView = value;
        }
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else if ([type isEqualToString:@"input"]) {
        id stored = YTMGlassPreferenceObject(item[@"key"]);
        UILabel *value = [UILabel new];
        value.text = [stored isKindOfClass:NSString.class] && [stored length] != 0 ? stored : item[@"placeholder"];
        value.font = [UIFont systemFontOfSize:15.0];
        value.textColor = YTMGlassAccentColor();
        value.textAlignment = NSTextAlignmentRight;
        [value sizeToFit];
        if (CGRectGetWidth(value.frame) > 160.0) value.frame = CGRectMake(0.0, 0.0, 160.0, CGRectGetHeight(value.frame));
        value.lineBreakMode = NSLineBreakByTruncatingTail;
        cell.accessoryView = value;
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else if ([type isEqualToString:@"color"]) {
        NSString *stored = YTMGlassPreferenceObject(item[@"key"]);
        UIColor *color = YTMGlassColorFromHex(
            [stored isKindOfClass:NSString.class] ? stored : item[@"fallback"]);
        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 28.0, 28.0)];
        dot.backgroundColor = color;
        dot.layer.cornerRadius = 14.0;
        dot.layer.borderWidth = 2.0;
        dot.layer.borderColor = UIColor.secondaryLabelColor.CGColor;
        cell.accessoryView = dot;
    } else if ([type isEqualToString:@"info"]) {
        YTMGlassInfoProvider provider = item[@"provider"];
        cell.detailTextLabel.text = provider != nil ? provider() : @"";
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([type isEqualToString:@"text"]) {
        cell.textLabel.font = [UIFont systemFontOfSize:10.0];
        cell.textLabel.textColor = UIColor.secondaryLabelColor;
        cell.textLabel.numberOfLines = 0;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        // Action rows can show a live subtitle, read again on every reload.
        YTMGlassInfoProvider provider = item[@"provider"];
        if (provider != nil) cell.detailTextLabel.text = provider();
    }
    return cell;
}

- (void)segmentChanged:(UISegmentedControl *)sender {
    NSDictionary *item = objc_getAssociatedObject(sender, YTMGlassItemAssociation);
    NSArray *values = item[@"values"];
    if ((NSUInteger)sender.selectedSegmentIndex < values.count) {
        YTMGlassSetPreferenceObject(item[@"key"], values[(NSUInteger)sender.selectedSegmentIndex]);
        if (YTMGlassPreferenceNeedsRestart(item[@"key"])) {
            YTMGlassShowRestartNotice(self);
        }
    }
}

- (void)toggleChanged:(UISwitch *)sender {
    NSDictionary *item = objc_getAssociatedObject(sender, YTMGlassItemAssociation);
    NSString *key = item[@"key"];
    YTMGlassSetPreference(key, sender.isOn);
    if ([key isEqualToString:YTMGlassOLEDKey]) {
        YTMGlassApplyAppearance(self);
        self.tableView.backgroundColor = YTMGlassSettingsBackground();
        [self.tableView reloadData];
    }
    if ([key isEqualToString:YTMGlassSetupMoreKey]) {
        [self reloadSetupSections];
    }
    if (YTMGlassPreferenceNeedsRestart(key)) {
        YTMGlassShowRestartNotice(self);
    }
}

// More Options only adds or removes sections at the end, so the rows above
// stay put and the switch finishes its animation.
- (void)reloadSetupSections {
    NSDictionary *definition = YTMGlassSetupDefinition();
    const NSUInteger before = _sections.count;
    _sections = [definition[@"sections"] copy];
    _sectionTitles = [YTMGlassLocalizedList(definition[@"headers"]) copy];
    const NSUInteger after = _sections.count;
    if (after > before) {
        [self.tableView insertSections:[NSIndexSet indexSetWithIndexesInRange:
                                           NSMakeRange(before, after - before)]
                      withRowAnimation:UITableViewRowAnimationFade];
    } else if (after < before) {
        [self.tableView deleteSections:[NSIndexSet indexSetWithIndexesInRange:
                                           NSMakeRange(after, before - after)]
                      withRowAnimation:UITableViewRowAnimationFade];
    }
    // On first launch the page is a sheet sized to its rows: measure them again.
    UISheetPresentationController *sheet = self.navigationController.sheetPresentationController;
    if (sheet == nil) return;
    [self.tableView layoutIfNeeded];
    [sheet animateChanges:^{
        if (@available(iOS 16.0, *)) {
            [sheet invalidateDetents];
            sheet.selectedDetentIdentifier = @"ytmglass.setup";
        } else {
            sheet.selectedDetentIdentifier = after > before ?
                UISheetPresentationControllerDetentIdentifierLarge :
                UISheetPresentationControllerDetentIdentifierMedium;
        }
    }];
}

- (void)stepperChanged:(UIStepper *)sender {
    NSDictionary *item = objc_getAssociatedObject(sender, YTMGlassItemAssociation);
    UITableViewCell *cell = objc_getAssociatedObject(sender, YTMGlassValueLabelAssociation);
    YTMGlassSetPreferenceObject(item[@"key"], @(sender.value));
    cell.textLabel.text = YTMGlassStepperText(item, sender.value);
}

- (void)sliderStepped:(UIButton *)sender {
    UISlider *slider = objc_getAssociatedObject(sender, YTMGlassStepTargetAssociation);
    NSDictionary *item = objc_getAssociatedObject(slider, YTMGlassItemAssociation);
    if (slider == nil || item == nil) return;
    const double step = MAX(0.01, [item[@"step"] doubleValue]);
    const double lower = [item[@"minimum"] doubleValue];
    const double upper = [item[@"maximum"] doubleValue];
    double shifted = slider.value + step * (double)sender.tag;
    shifted = MIN(upper, MAX(lower, shifted));
    slider.value = (float)shifted;
    [self sliderChanged:slider];
}

- (void)sliderChanged:(UISlider *)sender {
    NSDictionary *item = objc_getAssociatedObject(sender, YTMGlassItemAssociation);
    UILabel *label = objc_getAssociatedObject(sender, YTMGlassValueLabelAssociation);
    double step = MAX(0.01, [item[@"step"] doubleValue]);
    double value = round(round(sender.value / step) * step * 100.0) / 100.0;
    YTMGlassSetPreferenceObject(item[@"key"], @(value));
    label.text = YTMGlassSliderValueText(item, value);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *item = _sections[(NSUInteger)indexPath.section][(NSUInteger)indexPath.row];
    NSString *type = item[@"type"];
    UIViewController *controller = nil;
    if ([type isEqualToString:@"controller"]) {
        YTMGlassControllerBuilder builder = item[@"builder"];
        controller = builder();
    } else if ([type isEqualToString:@"picker"] && [item[@"key"] isEqualToString:YTMGlassAppIconKey]) {
        YTMGlassPresentAppIconMenu(self, ^{
            [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        });
    } else if ([type isEqualToString:@"picker"]) {
        UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
        YTMGlassPresentChoiceMenu(self, cell, item[@"title"], item[@"titles"],
            item[@"values"], item[@"key"],
            [item[@"default"] unsignedIntegerValue], ^(__unused NSUInteger index) {
                NSString *key = item[@"key"];
                if ([key isEqualToString:@"YTMGlass.Preference.Gestures.BrightnessSide"] ||
                    [key isEqualToString:@"YTMGlass.Preference.Gestures.VolumeSide"]) {
                    [self.tableView reloadData];
                } else {
                    [self.tableView reloadRowsAtIndexPaths:@[indexPath]
                                          withRowAnimation:UITableViewRowAnimationNone];
                }
                if (YTMGlassPreferenceNeedsRestart(item[@"key"])) {
                    YTMGlassShowRestartNotice(self);
                }
            });
    } else if ([type isEqualToString:@"action"]) {
        YTMGlassAction action = item[@"action"];
        action(self);
    } else if ([type isEqualToString:@"input"]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:item[@"title"]
                                                                       message:item[@"subtitle"]
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            id stored = YTMGlassPreferenceObject(item[@"key"]);
            field.text = [stored isKindOfClass:NSString.class] ? stored : @"";
            field.placeholder = item[@"placeholder"];
            field.autocorrectionType = UITextAutocorrectionTypeNo;
            field.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [alert addAction:[UIAlertAction actionWithTitle:YTMGlassLocalized(@"Cancel")
                                                  style:UIAlertActionStyleCancel handler:nil]];
        __weak UIAlertController *weakAlert = alert;
        [alert addAction:[UIAlertAction actionWithTitle:YTMGlassLocalized(@"Save") style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *action) {
            NSString *text = [weakAlert.textFields.firstObject.text
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            YTMGlassSetPreferenceObject(item[@"key"], text ?: @"");
            [self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    } else if ([type isEqualToString:@"color"]) {
        NSString *stored = YTMGlassPreferenceObject(item[@"key"]);
        UIColorPickerViewController *picker = [UIColorPickerViewController new];
        picker.title = item[@"title"];
        picker.supportsAlpha = NO;
        picker.selectedColor = YTMGlassColorFromHex(
            [stored isKindOfClass:NSString.class] ? stored : item[@"fallback"]);
        picker.delegate = self;
        _colorKey = [item[@"key"] copy];
        _colorPath = indexPath;
        [self presentViewController:picker animated:YES completion:nil];
    }
    if (controller != nil) {
        [self.navigationController pushViewController:controller animated:YES];
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    (void)controller;
    if (_pickerMode == 3) {
        if (_pendingBackupURL != nil) {
            NSNumber *size = nil;
            [_pendingBackupURL getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            [defaults setObject:NSDate.date forKey:YTMGlassLastBackupDateKey];
            [defaults setObject:size ?: @0 forKey:YTMGlassLastBackupSizeKey];
            [NSFileManager.defaultManager removeItemAtURL:_pendingBackupURL error:nil];
            [self.tableView reloadData];
        }
        _pendingBackupURL = nil;
        _pickerMode = 0;
        return;
    }
    if (urls.count == 0) return;
    NSMutableArray<NSURL *> *scoped = [NSMutableArray array];
    for (NSURL *URL in urls) {
        if ([URL startAccessingSecurityScopedResource]) [scoped addObject:URL];
    }
    if (_pickerMode == 1) {
        _restoreRunning = YES;
        [self setBackupProgressVisible:YES message:YTMGlassLocalized(@"Restoring Backup...")];
        [YTMGlassBackupManager restoreBackupFromURL:urls.firstObject
            completion:^(NSError *error) {
                for (NSURL *URL in scoped) [URL stopAccessingSecurityScopedResource];
                self->_restoreRunning = NO;
                [self setBackupProgressVisible:NO message:nil];
                [self showResult:error == nil ? YTMGlassLocalized(@"Backup Restored") : YTMGlassLocalized(@"Restore Failed")
                          message:error.localizedDescription];
            }];
        _pickerMode = 0;
        return;
    }
    NSString *category = _importCategory ?: YTMGlassLocalized(@"Video");
    [YTMGlassMediaImporter importURLs:urls category:category
        completion:^(NSUInteger count, NSError *error) {
            for (NSURL *URL in scoped) [URL stopAccessingSecurityScopedResource];
            NSString *shown = YTMGlassLocalized(category);
            NSString *message = error.localizedDescription ?: (count == 1
                ? [NSString stringWithFormat:YTMGlassLocalized(@"1 item added to %@."), shown]
                : [NSString stringWithFormat:YTMGlassLocalized(@"%lu items added to %@."), (unsigned long)count, shown]);
            [self showResult:error == nil ? YTMGlassLocalized(@"Import Complete") : YTMGlassLocalized(@"Import Failed")
                      message:message];
        }];
}

- (void)colorPickerViewController:(UIColorPickerViewController *)viewController
                   didSelectColor:(UIColor *)color
                     continuously:(BOOL)continuously {
    (void)continuously;
    if (_colorKey.length == 0 || color == nil) return;
    YTMGlassSetPreferenceObject(_colorKey, YTMGlassHexFromColor(color));
    if (_colorPath != nil) {
        [self.tableView reloadRowsAtIndexPaths:@[_colorPath]
                              withRowAnimation:UITableViewRowAnimationNone];
    }
}

- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)viewController {
    if (_colorKey.length != 0) {
        YTMGlassSetPreferenceObject(_colorKey, YTMGlassHexFromColor(viewController.selectedColor));
        if (_colorPath != nil) {
            [self.tableView reloadRowsAtIndexPaths:@[_colorPath]
                                  withRowAnimation:UITableViewRowAnimationNone];
        }
    }
    _colorKey = nil;
    _colorPath = nil;
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    (void)controller;
    NSInteger mode = _pickerMode;
    _pickerMode = 0;
    if (mode == 3) {
        if (_pendingBackupURL != nil) {
            [NSFileManager.defaultManager removeItemAtURL:_pendingBackupURL error:nil];
        }
        _pendingBackupURL = nil;
        NSString *message = YTMGlassLocalized(@"The backup was not saved to the Files app.");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
                if (!YTMGlassShowYouTubeDialog(YTMGlassLocalized(@"Backup Not Saved"), message)) {
                    YTMGlassShowNotice(YTMGlassLocalized(@"Warning: Backup was not saved to Files app."));
                }
            });
    }
}

- (void)setBackupProgressVisible:(BOOL)visible message:(NSString *)message {
    if (!visible) {
        UIView *overlay = _backupOverlay;
        _backupOverlay = nil;
        _backupOverlayLabel = nil;
        [UIView animateWithDuration:0.18 animations:^{
            overlay.alpha = 0.0;
        } completion:^(__unused BOOL finished) {
            [overlay removeFromSuperview];
        }];
        return;
    }
    if (_backupOverlay != nil) {
        _backupOverlayLabel.text = message.length == 0 ? YTMGlassLocalized(@"Please Wait...") : message;
        return;
    }
    UIView *host = self.navigationController.view ?: self.view;
    UIView *overlay = [UIView new];
    overlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.18];
    overlay.translatesAutoresizingMaskIntoConstraints = NO;
    overlay.alpha = 0.0;

    UIView *card = [UIView new];
    card.backgroundColor = YTMGlassInterfaceSurfaceColor(self.traitCollection);
    card.layer.cornerRadius = 12.0;
    card.layer.masksToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;

    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spinner.color = UIColor.labelColor;
    spinner.translatesAutoresizingMaskIntoConstraints = NO;
    [spinner startAnimating];

    UILabel *label = [UILabel new];
    label.text = message.length == 0 ? YTMGlassLocalized(@"Please Wait...") : message;
    label.textColor = UIColor.labelColor;
    label.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    label.textAlignment = NSTextAlignmentCenter;
    label.translatesAutoresizingMaskIntoConstraints = NO;

    [card addSubview:spinner];
    [card addSubview:label];
    [overlay addSubview:card];
    [host addSubview:overlay];
    [NSLayoutConstraint activateConstraints:@[
        [overlay.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
        [overlay.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
        [overlay.topAnchor constraintEqualToAnchor:host.topAnchor],
        [overlay.bottomAnchor constraintEqualToAnchor:host.bottomAnchor],
        [card.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:overlay.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:190.0],
        [card.heightAnchor constraintEqualToConstant:94.0],
        [spinner.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [spinner.topAnchor constraintEqualToAnchor:card.topAnchor constant:17.0],
        [label.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12.0],
        [label.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12.0],
        [label.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-17.0]
    ]];
    _backupOverlay = overlay;
    _backupOverlayLabel = label;
    [UIView animateWithDuration:0.18 animations:^{ overlay.alpha = 1.0; }];
}

- (void)performBackupIncludingDownloads:(BOOL)includeDownloads {
    if (_backupRunning) return;
    _backupRunning = YES;
    [self setBackupProgressVisible:YES message:YTMGlassLocalized(@"Preparing Backup...")];
    __weak YTMGlassOptionsController *weakSelf = self;
    [YTMGlassBackupManager createBackupIncludingDownloads:includeDownloads completion:^(NSURL *URL, NSError *error) {
        YTMGlassOptionsController *controller = weakSelf;
        if (controller == nil) return;
        controller->_backupRunning = NO;
        [controller setBackupProgressVisible:NO message:nil];
        if (URL == nil || error != nil) {
            NSString *message = error.localizedDescription ?: YTMGlassLocalized(@"The backup could not be created.");
            if (!YTMGlassShowYouTubeDialog(YTMGlassLocalized(@"Backup Failed"), message)) {
                [controller showResult:YTMGlassLocalized(@"Backup Failed") message:message];
            }
            return;
        }
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
            initForExportingURLs:@[URL] asCopy:YES];
        controller->_pickerMode = 3;
        controller->_pendingBackupURL = URL;
        picker.delegate = controller;
        [controller presentViewController:picker animated:YES completion:nil];
    }];
}

- (void)beginBackup {
    if (_backupRunning) return;
    __weak YTMGlassOptionsController *weakSelf = self;
    YTMGlassPresentChoiceMenu(self, self.view, YTMGlassLocalized(@"Create Backup"),
        @[YTMGlassLocalized(@"Everything"), YTMGlassLocalized(@"Settings Only")],
        @[@"Everything", @"Settings"],
        @"YTMGlassBackupType", 0, ^(NSUInteger index) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf performBackupIncludingDownloads:index == 0];
            });
        });
}

- (void)beginRestore {
    if (_restoreRunning) return;
    _pickerMode = 1;
    UTType *zip = [UTType typeWithFilenameExtension:@"zip"] ?: UTTypeData;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[zip] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)beginImportForCategory:(NSString *)category {
    _pickerMode = 2;
    _importCategory = [category copy];
    NSMutableArray<UTType *> *types = [NSMutableArray arrayWithObjects:
        UTTypeMovie, UTTypeAudio, UTTypeImage, nil];
    UTType *srt = [UTType typeWithFilenameExtension:@"srt"];
    UTType *vtt = [UTType typeWithFilenameExtension:@"vtt"];
    if (srt != nil) [types addObject:srt];
    if (vtt != nil) [types addObject:vtt];
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = YES;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)chooseImportCategory {
    // YouTube Music: songs first, and no Shorts.
    BOOL music = [NSBundle.mainBundle.bundleIdentifier containsString:@"youtubemusic"];
    NSArray *categories = music ? @[@"Audio", @"Video"] : @[@"Video", @"Audio", @"Shorts"];
    NSMutableArray *titles = [NSMutableArray array];
    for (NSString *category in categories) [titles addObject:YTMGlassLocalized(category)];
    YTMGlassPresentChoiceMenu(self, self.view, YTMGlassLocalized(@"Import Media"), titles, categories,
        music ? @"YTMGlassImportMediaTypeMusic" : @"YTMGlassImportMediaType", 0, ^(NSUInteger index) {
            [self beginImportForCategory:categories[index]];
        });
}

- (void)showResult:(NSString *)title message:(NSString *)message {
    NSString *notice = message.length != 0
        ? [NSString stringWithFormat:@"%@\n%@", title, message] : title;
    YTMGlassShowNotice(notice);
}

- (void)replaceSections:(NSArray<NSArray<NSDictionary *> *> *)sections
          sectionTitles:(NSArray<NSString *> *)sectionTitles {
    _sections = [sections copy];
    _sectionTitles = [sectionTitles copy];
    [self.tableView reloadData];
}

@end

UIViewController *YTMGlassMakeSettingsResultsController(
        NSArray<NSArray<NSDictionary *> *> *sections,
        NSArray<NSString *> *sectionTitles) {
    return [[YTMGlassOptionsController alloc] initWithTitle:@""
                                                 sections:sections
                                            sectionTitles:sectionTitles];
}

void YTMGlassUpdateSettingsResultsController(UIViewController *controller,
        NSArray<NSArray<NSDictionary *> *> *sections,
        NSArray<NSString *> *sectionTitles) {
    if (![controller isKindOfClass:YTMGlassOptionsController.class]) return;
    [(YTMGlassOptionsController *)controller replaceSections:sections
                                            sectionTitles:sectionTitles];
}

static YTMGlassOptionsController *YTMGlassPage(NSString *title,
                                           NSArray *sections,
                                           NSArray *sectionTitles) {
    return [[YTMGlassOptionsController alloc] initWithTitle:YTMGlassLocalized(title)
                                                 sections:sections
                                           sectionTitles:YTMGlassLocalizedList(sectionTitles)];
}

static NSArray<NSString *> *YTMGlassQualityTitles(void) {
    return @[YTMGlassLocalized(@"Auto"), @"2160p60", @"2160p", @"1440p60", @"1440p", @"1080p60",
             @"1080p", @"720p60", @"720p", @"480p", @"360p", @"240p", @"144p"];
}

static NSArray *YTMGlassQualityValues(void) {
    return @[@0, @1, @2, @3, @4, @5, @6, @7, @8, @9, @10, @11, @12];
}

static NSArray *YTMGlassFilterDeviceRows(NSArray *sections) {
    NSMutableSet<NSString *> *hiddenKeys = [NSMutableSet set];
    if (!DUOIsDuo()) {
        [hiddenKeys addObjectsFromArray:@[
            @"YTMGlass.Preference.Tabs.DuoNativeBar",
            @"YTMGlass.Preference.Music.DuoLayout",
            @"YTMGlass.Preference.Player.DuoDeskSplit",
            @"YTMGlass.Preference.Player.DuoStatusBarHidden",
            @"YTMGlass.Preference.Player.AutoFullscreenDuoOpenOnly",
            @"YTMGlass.Preference.Player.FullscreenOnUnfold",
            @"YTMGlass.Preference.Player.DuoAvoidCameraHole"
        ]];
    }
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) {
        [hiddenKeys addObject:YTMGlassFullscreenOrientationKey];
        [hiddenKeys addObject:@"YTMGlass.Preference.Player.NotchSafeVideo"];
    }
    if (hiddenKeys.count == 0) return sections;
    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:sections.count];
    for (id section in sections) {
        if (![section isKindOfClass:NSArray.class]) {
            [filtered addObject:section];
            continue;
        }
        NSMutableArray *rows = [NSMutableArray array];
        for (id row in (NSArray *)section) {
            if ([row isKindOfClass:NSDictionary.class] &&
                [hiddenKeys containsObject:((NSDictionary *)row)[@"key"] ?: @""]) {
                continue;
            }
            [rows addObject:row];
        }
        [filtered addObject:rows];
    }
    return filtered;
}

static NSDictionary *YTMGlassPageDefinition(NSString *pageID,
                                          NSString *title,
                                          NSArray *sections,
                                          NSArray *headers) {
    sections = YTMGlassFilterDeviceRows(sections);
    return @{
        @"id": pageID,
        @"title": title,
        @"sections": sections,
        @"headers": headers
    };
}

static YTMGlassOptionsController *YTMGlassPageFromDefinition(NSDictionary *definition) {
    return YTMGlassPage(definition[@"title"],
                      definition[@"sections"],
                      definition[@"headers"]);
}

void YTMGlassStartupDestinations(NSArray<NSString *> * _Nullable * _Nullable outTitles,
                               NSArray<NSString *> * _Nullable * _Nullable outValues) {
    NSArray<NSArray<NSString *> *> *destinations = @[
        @[@"", YTMGlassLocalized(@"Default"), @""],
        @[@"home", YTMGlassLocalized(@"Home"), @"YTMGlass.Preference.Tabs.Hidden.Home"],
        @[@"explore", YTMGlassLocalized(@"Explore"), @""],
        @[@"subscriptions", YTMGlassLocalized(@"Subscriptions"), @"YTMGlass.Preference.Tabs.Hidden.Subscriptions"],
        @[@"shorts", YTMGlassLocalized(@"Shorts"), @"YTMGlass.Preference.Tabs.Hidden.Shorts"],
        @[@"library", YTMGlassLocalized(@"You"), @"YTMGlass.Preference.Tabs.Hidden.Library"],
        @[@"ytmglass", @"YTMGlass", @"YTMGlass.Preference.Tabs.Hidden.YTMGlassTab"],
        @[@"create", YTMGlassLocalized(@"Create"), @"YTMGlass.Preference.Tabs.Hidden.Create"],
        @[@"music", YTMGlassLocalized(@"Music"), @"YTMGlass.Preference.Tabs.Hidden.Music"],
        @[@"live", YTMGlassLocalized(@"Live"), @"YTMGlass.Preference.Tabs.Hidden.Live"],
        @[@"gaming", YTMGlassLocalized(@"Gaming"), @"YTMGlass.Preference.Tabs.Hidden.Gaming"],
        @[@"news", YTMGlassLocalized(@"News"), @"YTMGlass.Preference.Tabs.Hidden.News"],
        @[@"posts", YTMGlassLocalized(@"Posts"), @"YTMGlass.Preference.Tabs.Hidden.Posts"],
        @[@"sports", YTMGlassLocalized(@"Sports"), @"YTMGlass.Preference.Tabs.Hidden.Sports"],
        @[@"learning", YTMGlassLocalized(@"Learning"), @"YTMGlass.Preference.Tabs.Hidden.Learning"],
        @[@"fashion", YTMGlassLocalized(@"Fashion"), @"YTMGlass.Preference.Tabs.Hidden.Fashion"],
        @[@"playlists", YTMGlassLocalized(@"Playlists"), @"YTMGlass.Preference.Tabs.Hidden.Playlists"],
        @[@"history", YTMGlassLocalized(@"History"), @"YTMGlass.Preference.Tabs.Hidden.History"],
        @[@"notifications", YTMGlassLocalized(@"Notifs"), @"YTMGlass.Preference.Tabs.Hidden.Notifs"],
        @[@"watchlater", YTMGlassLocalized(@"WLater"), @"YTMGlass.Preference.Tabs.Hidden.WatchLater"],
        @[@"customplaylist", YTMGlassLocalized(@"Playlist"), @"YTMGlass.Preference.Tabs.Hidden.CustomPlaylist"]
    ];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *selected = [defaults stringForKey:@"YTMGlass.Preference.Tabs.Startup"];
    NSArray<NSString *> *known = [defaults arrayForKey:@"YTMGlass.Preference.Tabs.Known"];
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray<NSString *> *values = [NSMutableArray array];
    for (NSArray<NSString *> *entry in destinations) {
        NSString *token = entry[0];
        NSString *hideKey = entry[2];
        BOOL hidden = hideKey.length != 0 && [defaults boolForKey:hideKey];
        NSString *canonical =
            [token isEqualToString:@"library"] ? @"you" : token;
        if (token.length != 0 && known.count != 0 &&
            ![known containsObject:canonical] && ![token isEqualToString:selected]) {
            continue;
        }
        if (hidden && ![token isEqualToString:selected]) continue;
        [titles addObject:entry[1]];
        [values addObject:token];
    }
    if (outTitles != NULL) *outTitles = titles;
    if (outValues != NULL) *outValues = values;
}

UIViewController *YTMGlassMakeStartupPickerController(void) {
    NSArray<NSString *> *titles = nil;
    NSArray<NSString *> *values = nil;
    YTMGlassStartupDestinations(&titles, &values);
    return [[YTMGlassPickerController alloc]
        initWithTitle:YTMGlassLocalized(@"Startup Page")
                   key:@"YTMGlass.Preference.Tabs.Startup"
                titles:titles
                values:values
          defaultIndex:0];
}

UIViewController *YTMGlassMakeWiFiQualityController(void) {
    return [[YTMGlassPickerController alloc] initWithTitle:YTMGlassLocalized(@"Wi-Fi Quality")
                                                    key:@"YTMGlass.Preference.Playback.WiFiQuality"
                                                 titles:YTMGlassQualityTitles()
                                                 values:YTMGlassQualityValues()
                                           defaultIndex:0];
}

UIViewController *YTMGlassMakeCellularQualityController(void) {
    return [[YTMGlassPickerController alloc] initWithTitle:YTMGlassLocalized(@"Cellular Quality")
                                                    key:@"YTMGlass.Preference.Playback.CellularQuality"
                                                 titles:YTMGlassQualityTitles()
                                                 values:YTMGlassQualityValues()
                                           defaultIndex:0];
}

// Channels whitelisted from the SponsorBlock player menu. Swipe to remove.
@interface YTMGlassSponsorWhitelistController : UITableViewController
@end

@implementation YTMGlassSponsorWhitelistController {
    NSMutableArray<NSString *> *_handles;
}

static NSString * const YTMGlassSponsorWhitelistListKey = @"YTMGlass.Preference.SponsorBlock.Whitelist";

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self != nil) self.title = YTMGlassLocalized(@"Whitelisted Channels");
    return self;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (YTMGlassOwnsNavigationController(self.navigationController)) {
        [self.navigationController setNavigationBarHidden:NO animated:NO];
    }
    YTMGlassApplyAppearance(self);
    self.tableView.backgroundColor = YTMGlassSettingsBackground();
    NSArray *stored = [NSUserDefaults.standardUserDefaults arrayForKey:YTMGlassSponsorWhitelistListKey];
    _handles = [NSMutableArray array];
    for (id handle in stored) {
        if ([handle isKindOfClass:NSString.class]) [_handles addObject:handle];
    }
    [_handles sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return (NSInteger)MAX(_handles.count, 1);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    (void)tableView;
    (void)section;
    return _handles.count == 0
        ? YTMGlassLocalized(@"Whitelist a channel from the shield button in the player.")
        : YTMGlassLocalized(@"Swipe left to remove a channel.");
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"YTMGlassWhitelistCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    cell.backgroundColor = YTMGlassSettingsCellBackground();
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.font = [UIFont systemFontOfSize:17.0];
    if (_handles.count == 0) {
        cell.textLabel.text = YTMGlassLocalized(@"No channels");
        cell.textLabel.textColor = UIColor.secondaryLabelColor;
    } else {
        cell.textLabel.text = _handles[(NSUInteger)indexPath.row];
        cell.textLabel.textColor = UIColor.labelColor;
    }
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)indexPath;
    return _handles.count != 0;
}

- (void)tableView:(UITableView *)tableView
    commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
     forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete || _handles.count == 0) return;
    [_handles removeObjectAtIndex:(NSUInteger)indexPath.row];
    [NSUserDefaults.standardUserDefaults setObject:[_handles copy] forKey:YTMGlassSponsorWhitelistListKey];
    if (_handles.count == 0) {
        [tableView reloadData];
    } else {
        [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
    }
}

@end

static NSDictionary *YTMGlassSponsorBlockDefinition(void) {
    NSMutableArray *sections = [NSMutableArray arrayWithObject:@[
        YTMGlassToggleDetail(@"SponsorBlock",
                           @"Skip or mark video segments. Set each category below.",
                           YTMGlassSponsorBlockKey),
        YTMGlassToggleDetail(@"Player Button",
                           @"Adds a shield to the player to whitelist channels, vote on segments and submit new ones.",
                           @"YTMGlass.Preference.SponsorBlock.OverlayButton"),
        YTMGlassPickerDetail(@"Skip Notice", @"Shown after a segment is skipped.",
                     @"YTMGlass.Preference.SponsorBlock.NotificationMode",
                     @[@"With Unskip", @"Text Only", @"Off"],
                     @[@0, @1, @2], 0),
        YTMGlassToggleDetail(@"Skip Sound", @"Play a sound and vibrate when a segment is skipped.",
                           @"YTMGlass.Preference.SponsorBlock.AudioFeedback"),
        YTMGlassSlider(@"Notice Duration", @"YTMGlass.Preference.SponsorBlock.SkipAlertSeconds",
                     1.0, 10.0, 1.0, 4.0),
        YTMGlassSlider(@"Unskip Duration", @"YTMGlass.Preference.SponsorBlock.UnskipAlertSeconds",
                     1.0, 10.0, 1.0, 4.0),
        YTMGlassSlider(@"Minimum Segment Length", @"YTMGlass.Preference.SponsorBlock.MinimumSeconds",
                     0.0, 20.0, 1.0, 0.0),
        YTMGlassActionDetail(@"Whitelisted Channels", @"Channels where segments aren't skipped.",
                           ^(UIViewController *controller) {
            [controller.navigationController pushViewController:[YTMGlassSponsorWhitelistController new]
                                                       animated:YES];
        })
    ]];
    NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithObject:YTMGlassLocalized(@"MAIN")];


    for (NSDictionary<NSString *, NSString *> *definition in
         YTMGlassSponsorCategoryDefinitions()) {
        NSString *category = definition[@"id"];
        BOOL highlight = [category isEqualToString:@"poi_highlight"];
        [sections addObject:@[
            highlight
                ? YTMGlassPicker(@"Behavior", YTMGlassSponsorBehaviorKey(category),
                               @[@"Show Marker", @"Disabled"], @[@3, @2], 1, @"", @"")
                : YTMGlassPicker(@"Behavior", YTMGlassSponsorBehaviorKey(category),
                               @[@"Auto-skip", @"Ask", @"Show Marker", @"Disabled"],
                               @[@0, @1, @3, @2],
                               [category isEqualToString:@"sponsor"] ||
                                   [category isEqualToString:@"music_offtopic"] ? 0 : 3,
                               @"", @""),
            YTMGlassColor(@"Segment Color", YTMGlassSponsorColorKey(category),
                        definition[@"color"])
        ]];
        [titles addObject:YTMGlassLocalized([definition[@"title"] uppercaseString])];
    }
    return YTMGlassPageDefinition(@"sponsorblock", @"SponsorBlock", sections, titles);
}

static NSDictionary *YTMGlassPlayerDefinition(void) {
    return YTMGlassPageDefinition(@"player", @"Player", @[
        @[
            @{@"type": @"layout", @"title": YTMGlassLocalized(@"Button Layout"), @"en": @"Button Layout", @"subtitle": @""},
            YTMGlassToggleDetail(@"PiP Button", @"Add a button that opens the video in picture in picture.", YTMGlassPiPKey),
            YTMGlassToggleDetail(@"PiP Only With Button", @"PiP never opens on its own when you close a video or leave the app, only with the PiP button.", YTMGlassPiPButtonOnlyKey),
            YTMGlassToggleDetail(@"iPhone Duo Laptop Layout", @"Half open like a laptop, full-screen video plays above the crease with the controls below.", @"YTMGlass.Preference.Player.DuoDeskSplit"),
            YTMGlassToggleDetail(@"iPhone Duo Status Bar Over Video", @"Hide the clock and status icons while the watch page's video is under them.", @"YTMGlass.Preference.Player.DuoStatusBarHidden"),
            YTMGlassToggle(@"Loop Button", YTMGlassLoopKey, @"", @""),
            YTMGlassToggleDetail(@"Quality Button", @"Add a button that opens the quality menu.", @"YTMGlass.Preference.Player.QualityButton"),
            YTMGlassPicker(@"Quality Button Style", @"YTMGlass.Preference.Player.QualityButtonStyle",
                         @[@"Standard", @"Compact"], @[@0, @1], 0, @"", @""),
            YTMGlassToggle(@"Sleep Timer Button", YTMGlassSleepTimerKey, @"", @""),
            YTMGlassToggle(@"Speed Button", YTMGlassSpeedKey, @"", @""),
            YTMGlassPickerDetail(@"Speed Button Style",
                @"Speed Menu shows the current speed and opens YouTube's speed menu with speeds up to 5x.",
                @"YTMGlass.Preference.Player.SpeedButtonStyle",
                @[@"− / +", @"Speed Menu"], @[@0, @1], 0)
        ],
        @[
            YTMGlassPicker(@"Default Playback Speed",
                         @"YTMGlass.Preference.Player.StartRate",
                         @[@"Follow YouTube", @"Match last used", @"Custom"],
                         @[@0, @(-1), @(-2)], 0, @"", @""),
            YTMGlassStackedSlider(@"Custom speed",
                                @"YTMGlass.Preference.Player.CustomRate",
                                0.25, 5.0, 0.05, 1.0, @"speed"),
            YTMGlassToggleDetail(@"Custom Hold Speed",
                               @"Change the speed used when you hold to speed up. "
                               @"Restart YouTube after changing.",
                               @"YTMGlass.Preference.Player.HoldSpeedEnabled"),
            YTMGlassStackedSlider(@"Hold speed",
                                @"YTMGlass.Preference.Player.HoldSpeedRate",
                                0.25, 5.0, 0.25, 2.0, @"speed"),
            YTMGlassToggleDetail(@"Swipe to Change Speed",
                               @"While holding, swipe up or down to change the speed.",
                               @"YTMGlass.Preference.Player.HoldSpeedSwipe")
        ],
        @[
            YTMGlassToggleDetail(@"Background Audio",
                               @"Keep playing when you leave the app or lock the screen.",
                               YTMGlassBackgroundPlaybackKey),
            YTMGlassToggleDetail(@"Disable PiP for Miniplayer",
                               @"Don't open picture in picture when you leave the app from the miniplayer.",
                               @"YTMGlass.Preference.Playback.MiniplayerPiPDisabled"),
            YTMGlassToggleDetail(@"Stop Autoplay Next",
                               @"Do not roll into the next video when one ends.",
                               @"YTMGlass.Preference.Playback.AutoplayDisabled"),
            YTMGlassToggleDetail(@"Open Videos Paused",
                               @"Videos load without starting playback.",
                               @"YTMGlass.Preference.Playback.OpenPaused"),
            YTMGlassToggleDetail(@"Keep Playing",
                               @"Don't stop to ask if you're still watching.",
                               @"YTMGlass.Preference.Playback.YouThereDisabled"),
            YTMGlassToggleDetail(@"Bypass Premium Device Limit",
                               @"Stop YouTube counting this device toward your plan's stream limit.",
                               @"YTMGlass.Preference.Playback.BlockHeartbeat"),
            YTMGlassToggleDetail(@"Auto Fullscreen",
                               @"Videos open in fullscreen.",
                               @"YTMGlass.Preference.Player.AutoFullscreen"),
            YTMGlassToggleDetail(@"Auto Fullscreen Only When Open",
                               @"On the iPhone Duo, keep videos upright while it's closed.",
                               @"YTMGlass.Preference.Player.AutoFullscreenDuoOpenOnly"),
            YTMGlassToggleDetail(@"Fullscreen When Unfolded",
                               @"On the iPhone Duo, go fullscreen when it's opened.",
                               @"YTMGlass.Preference.Player.FullscreenOnUnfold"),
            YTMGlassPickerDetail(@"Charging Port in Fullscreen",
                               @"Keep landscape fullscreen on one side.",
                               YTMGlassFullscreenOrientationKey,
                               @[@"Off", @"Left", @"Right"],
                               @[@(YTMGlassFullscreenOrientationNeither), @(YTMGlassFullscreenOrientationLeft),
                                 @(YTMGlassFullscreenOrientationRight)], 0),
            YTMGlassToggleDetail(@"Avoid Notch Cutoff",
                               @"Don't let the notch or Dynamic Island cover wide videos in fullscreen.",
                               @"YTMGlass.Preference.Player.NotchSafeVideo"),
            YTMGlassToggleDetail(@"Avoid Camera Hole",
                               @"Move fullscreen video out from under the camera.",
                               @"YTMGlass.Preference.Player.DuoAvoidCameraHole"),
            YTMGlassToggleDetail(@"Disable Ambient Mode",
                               @"Remove the colored glow around videos.",
                               @"YTMGlass.Preference.Player.AmbientDisabled"),
            YTMGlassToggleDetail(@"Exit Fullscreen at End",
                               @"Leave fullscreen when a video ends.",
                               @"YTMGlass.Preference.Player.ExitFullscreenAtEnd"),
            YTMGlassToggleDetail(@"Local Queue",
                               @"Play next and play last without Premium.",
                               @"YTMGlass.Preference.Playback.LocalQueue"),
            YTMGlassPickerDetail(@"Lock Screen Skip",
                @"Replace next and previous on the lock screen and in Control Center with skip buttons.",
                @"YTMGlass.Preference.Playback.RemoteSkip",
                @[@"Off", @"10 seconds", @"15 seconds", @"30 seconds"], @[@0, @10, @15, @30], 0),
            YTMGlassToggleDetail(@"Disable Lock Screen Scrubbing",
                               @"Stops the progress bar on the lock screen and in Control Center from seeking.",
                               @"YTMGlass.Preference.Playback.NowPlayingScrubDisabled"),
            YTMGlassToggle(@"Remove Ads", YTMGlassNoAdsKey, @"", @""),
            YTMGlassPickerDetail(@"Playback Fix",
                @"Try this if videos won't load or keep buffering. Restart YouTube after changing.",
                @"YTMGlass.Preference.Playback.FixMode",
                @[@"Off", @"Reload", @"HLS Streams", @"TV Streams"],
                @[@0, @1, @2, @3], (NSUInteger)YTMGlassPlaybackFixMode())
        ],
        @[
            YTMGlassToggleDetail(@"Keep Controls Visible", @"Player controls never fade out.",
                               @"YTMGlass.Preference.Overlay.AlwaysShowControls"),
            YTMGlassToggle(@"Keep Play Button Visible", @"YTMGlass.Preference.Overlay.AlwaysShowPlayPause", @"", @""),
            YTMGlassToggle(@"Keep Progress Bar Visible", @"YTMGlass.Preference.Overlay.ProgressAlwaysVisible", @"", @""),
            YTMGlassToggleDetail(@"Show End Time", @"Show when the video will end next to its length.",
                               @"YTMGlass.Preference.Overlay.EndTimeShown"),
            YTMGlassToggleDetail(@"Remove Player Dimming",
                               @"Stop the video from darkening when the controls show.",
                               @"YTMGlass.Preference.Overlay.DimmingRemoved"),
            YTMGlassToggle(@"Show Status Bar in Fullscreen", @"YTMGlass.Preference.Overlay.StatusBarVisible", @"", @""),
            YTMGlassPickerDetail(@"Video Zoom",
                @"Stop pinch zoom at fill, or zoom past YouTube's 8x limit.",
                @"YTMGlass.Preference.Playback.VideoZoom",
                @[@"Original", @"Cap to Fill", @"Unlimited"],
                @[@0, @1, @2], 0)
        ],
        @[
            YTMGlassPickerDetail(@"Previous/Next Skip",
                @"Previous and next skip back and forward in the video instead.",
                @"YTMGlass.Preference.Overlay.PreviousNextSeek",
                @[@"Off", @"5 seconds", @"10 seconds", @"15 seconds", @"30 seconds"], @[@0, @5, @10, @15, @30], 0),
            YTMGlassToggleDetail(@"Disable Previous/Next", @"Grey out previous and next so they can't be tapped.",
                               @"YTMGlass.Preference.Overlay.PreviousNextDisabled"),
            YTMGlassToggle(@"Smaller Previous/Next", @"YTMGlass.Preference.Overlay.CompactPreviousNext", @"", @""),
            YTMGlassToggle(@"Remove Previous/Next", @"YTMGlass.Preference.Overlay.PreviousNextHidden", @"", @"")
        ],
        @[
            YTMGlassToggle(@"Remove Play Button", @"YTMGlass.Preference.Overlay.PlayPauseHidden", @"", @""),
            YTMGlassToggle(@"Remove Settings Button", @"YTMGlass.Preference.Overlay.MoreButtonHidden", @"", @""),
            YTMGlassToggle(@"Remove Captions Button", @"YTMGlass.Preference.Overlay.CaptionsButtonHidden", @"", @""),
            YTMGlassToggle(@"Remove Cast Button", @"YTMGlass.Preference.Overlay.CastHidden", @"", @""),
            YTMGlassToggle(@"Remove Autoplay Switch", @"YTMGlass.Preference.Overlay.AutoplayHidden", @"", @""),
            YTMGlassToggle(@"Remove Info Cards", @"YTMGlass.Preference.Overlay.InfoCardsHidden", @"", @""),
            YTMGlassToggle(@"Remove Channel Watermark", @"YTMGlass.Preference.Overlay.WatermarkHidden", @"", @""),
            YTMGlassToggle(@"Remove End Screen", @"YTMGlass.Preference.Overlay.EndScreenHidden", @"", @""),
            YTMGlassToggleDetail(@"Remove Autoplay Prompt",
                               @"Hides the Suggested video and Suggested music prompts at the end of a video.",
                               @"YTMGlass.Preference.Overlay.AutoplayPromptHidden"),
            YTMGlassToggle(@"Remove Quick Actions", @"YTMGlass.Preference.Overlay.QuickActionsHidden", @"", @""),
            YTMGlassToggle(@"Remove Continue Watching", @"YTMGlass.Preference.Overlay.ContinueWatchingDisabled", @"", @"")
        ],
        @[
            YTMGlassToggleDetail(@"Remove Fullscreen Actions",
                               @"Hide the whole row under the progress bar in fullscreen.",
                               @"YTMGlass.Preference.Overlay.FullscreenActionsHidden"),
            YTMGlassToggleDetail(@"Remove More Videos",
                               @"Hide the More videos button and the swipe up that opens it.",
                               @"YTMGlass.Preference.Overlay.MoreVideosHidden"),
            YTMGlassToggle(@"Remove Like", @"YTMGlass.Preference.Fullscreen.LikeHidden", @"", @""),
            YTMGlassToggle(@"Remove Dislike", @"YTMGlass.Preference.Fullscreen.DislikeHidden", @"", @""),
            YTMGlassToggle(@"Remove Comments", @"YTMGlass.Preference.Fullscreen.CommentsHidden", @"", @""),
            YTMGlassToggle(@"Remove Save", @"YTMGlass.Preference.Fullscreen.SaveHidden", @"", @""),
            YTMGlassToggle(@"Remove Share", @"YTMGlass.Preference.Fullscreen.ShareHidden", @"", @""),
            YTMGlassToggle(@"Remove Ask Button", @"YTMGlass.Preference.Fullscreen.AskHidden", @"", @""),
            YTMGlassToggle(@"Remove ⋯ Button", @"YTMGlass.Preference.Fullscreen.OverflowHidden", @"", @"")
        ],
        @[
            YTMGlassSegmentedStacked(@"Progress bar style", @"YTMGlass.Preference.Progress.Style",
                                   @[@"Default", @"Solid color", @"Gradient"], @[@0, @1, @2], 0),
            YTMGlassColor(@"Main color", @"YTMGlass.Preference.Progress.MainColor", @"#FF0000"),
            YTMGlassColorDetail(@"Gradient highlight", @"Used only with Gradient.",
                              @"YTMGlass.Preference.Progress.HighlightColor", @"#8E8EFF"),
            YTMGlassColorDetail(@"Scrubber color", @"Not used with the Default style.",
                              @"YTMGlass.Preference.Progress.ScrubberColor", @"#FF0000")
        ]
    ], @[YTMGlassLocalized(@"BUTTONS"), YTMGlassLocalized(@"SPEED"), YTMGlassLocalized(@"PLAYBACK"),
         YTMGlassLocalized(@"CONTROLS"), YTMGlassLocalized(@"PREVIOUS & NEXT"),
         YTMGlassLocalized(@"HIDE FROM PLAYER"), YTMGlassLocalized(@"FULLSCREEN BAR"),
         YTMGlassLocalized(@"PROGRESS BAR")]);
}

static NSDictionary *YTMGlassQualityDefinition(void) {
    NSArray *qualities = @[@"Auto", @"2160p60", @"2160p", @"1440p60", @"1440p",
                           @"1080p60", @"1080p", @"720p60", @"720p", @"480p",
                           @"360p", @"240p", @"144p"];
    NSArray *values = @[@0, @1, @2, @3, @4, @5, @6, @7, @8, @9, @10, @11, @12];
    // Off uses the Wi-Fi or Mobile Data quality.
    NSArray *overrideQualities = [@[@"Off"] arrayByAddingObjectsFromArray:qualities];
    NSArray *overrideValues = [@[@(-1)] arrayByAddingObjectsFromArray:values];
    return YTMGlassPageDefinition(@"quality", @"Video Quality", @[
        @[
            YTMGlassPicker(@"Wi-Fi Quality", @"YTMGlass.Preference.Playback.WiFiQuality",
                         qualities, values, 0, @"", @""),
            YTMGlassPicker(@"Mobile Data Quality", @"YTMGlass.Preference.Playback.CellularQuality",
                         qualities, values, 0, @"", @""),
            YTMGlassToggleDetail(@"HD on Mobile Data", @"Remove YouTube's quality limit on mobile data.",
                               @"YTMGlass.Preference.Playback.HDOnCellular")
        ],
        @[
            YTMGlassPicker(@"AirPlay on Wi-Fi", @"YTMGlass.Preference.Playback.AirPlayWiFiQuality",
                         overrideQualities, overrideValues, 0, @"", @""),
            YTMGlassPicker(@"AirPlay on Mobile Data", @"YTMGlass.Preference.Playback.AirPlayCellularQuality",
                         overrideQualities, overrideValues, 0, @"", @""),
            YTMGlassPicker(@"Low Power Mode", @"YTMGlass.Preference.Playback.LowPowerQuality",
                         overrideQualities, overrideValues, 0, @"", @""),
            YTMGlassToggleDetail(@"Fix AirPlay on Roku", @"Fixes AirPlay stuck loading on Roku.",
                               @"YTMGlass.Preference.Playback.AirPlayRokuFix")
        ],
        @[
            YTMGlassToggleDetail(@"Classic Quality Menu", @"Show the full resolution list instead of YouTube's simple menu.",
                               @"YTMGlass.Preference.Playback.LegacyQualityMenu"),
            YTMGlassToggleDetail(@"Hide Premium Quality",
                               @"Removes 1080p Premium from the quality menu.",
                               @"YTMGlass.Preference.Playback.PremiumQualityHidden"),
            YTMGlassToggleDetail(@"Disable HDR",
                               @"Play videos in standard dynamic range.",
                               @"YTMGlass.Preference.Playback.HDRDisabled")
        ]
    ], @[YTMGlassLocalized(@"DEFAULT QUALITY"), YTMGlassLocalized(@"AIRPLAY & LOW POWER"), YTMGlassLocalized(@"QUALITY MENU")]);
}

static NSDictionary *YTMGlassCaptionsDefinition(void) {
    return YTMGlassPageDefinition(@"captions", @"Captions", @[
        @[
            YTMGlassPickerDetail(@"Captions",
                @"Default follows YouTube. Restart YouTube after changing.",
                @"YTMGlass.Preference.Playback.CaptionsMode",
                @[@"Default", @"Always On", @"Always Off"], @[@0, @1, @2], 0),
            YTMGlassPickerDetail(@"Caption Language",
                         @"Turns captions on in this language when a video has them.",
                         @"YTMGlass.Preference.Playback.CaptionLanguage",
                         @[@"Default", @"English", @"Spanish", @"Portuguese",
                           @"French", @"German", @"Italian", @"Dutch",
                           @"Polish", @"Turkish", @"Russian", @"Arabic",
                           @"Hindi", @"Indonesian", @"Vietnamese", @"Thai",
                           @"Japanese", @"Korean", @"Chinese"],
                         @[@"", @"en", @"es", @"pt", @"fr", @"de", @"it",
                           @"nl", @"pl", @"tr", @"ru", @"ar", @"hi", @"id",
                           @"vi", @"th", @"ja", @"ko", @"zh"],
                         0),
            YTMGlassToggleDetail(@"Captions on AirPlay",
                               @"Show captions on the TV during AirPlay.",
                               @"YTMGlass.Preference.Playback.AirPlayCaptions"),
            YTMGlassPickerDetail(@"AirPlay Caption Position",
                               @"Where captions sit on the TV. Applies to the next video.",
                               @"YTMGlass.Preference.Playback.AirPlayCaptionPosition",
                               @[@"Bottom", @"Raised", @"Top"], @[@0, @1, @2], 0),
            YTMGlassToggleDetail(@"Hide Speaker Markers on AirPlay",
                               @"Removes the >> that auto captions put where the speaker changes.",
                               @"YTMGlass.Preference.Playback.AirPlayHideSpeakerMarkers")
        ],
        @[
            YTMGlassToggleDetail(@"Transcript Button",
                               @"Copy or share a video's captions from the player.",
                               @"YTMGlass.Preference.Playback.Transcript")
        ]
    ], @[YTMGlassLocalized(@"CAPTIONS"), YTMGlassLocalized(@"TRANSCRIPT")]);
}

static NSDictionary *YTMGlassWatchPageDefinition(void) {
    return YTMGlassPageDefinition(@"watch", @"Watch Page", @[
        @[
            YTMGlassToggle(@"Remove Suggested Videos", @"YTMGlass.Preference.Overlay.SuggestedVideosHidden", @"", @""),
            YTMGlassToggleDetail(@"Remove Comments", @"Hide the comments box under the video.",
                               @"YTMGlass.Preference.Overlay.CommentsHidden"),
            YTMGlassToggle(@"Remove Comment Preview", @"YTMGlass.Preference.Overlay.CommentPreviewsHidden", @"", @""),
            YTMGlassToggle(@"Remove Comment Guidelines", @"YTMGlass.Preference.Overlay.CommentGuidelinesHidden", @"", @""),
            YTMGlassToggle(@"Remove Comment GIFs", @"YTMGlass.Preference.Overlay.CommentGIFsHidden", @"", @""),
            YTMGlassToggle(@"Remove Paid Promotion Label", @"YTMGlass.Preference.Overlay.PaidPromotionHidden", @"", @""),
            YTMGlassToggleDetail(@"Remove Products", @"Hide shopping and product tags in videos, Shorts and feeds.",
                               @"YTMGlass.Preference.Overlay.ProductsHidden")
        ],
        @[
            @{@"type": @"actionlayout", @"title": YTMGlassLocalized(@"Action Bar"), @"en": @"Action Bar", @"subtitle": @""},
            YTMGlassToggleDetail(@"Return YouTube Dislike", @"Show dislike counts from returnyoutubedislike.com.",
                               @"YTMGlass.Preference.ActionBar.ReturnDislike"),
            YTMGlassToggleDetail(@"Submit Votes", @"Send your likes and dislikes to Return YouTube Dislike with an anonymous ID.",
                               @"YTMGlass.Preference.ActionBar.ReturnDislikeVotes")
        ]
    ], @[YTMGlassLocalized(@"UNDER THE VIDEO"), YTMGlassLocalized(@"ACTION BAR")]);
}

static NSDictionary *YTMGlassFeedDefinition(void) {
    return YTMGlassPageDefinition(@"feed", @"Home & Feed", @[
        @[
            YTMGlassToggleDetail(@"Normal Home Layout",
                               @"Switches the tabbed Home redesign some accounts get back to the normal layout.",
                               @"YTMGlass.Preference.Feed.HomeTabsHidden"),
            YTMGlassToggleDetail(@"Remove Filter Chips", @"Hide the filter chips at the top of Home and Subscriptions.",
                               @"YTMGlass.Preference.Navigation.TopicsHidden"),
            YTMGlassToggleDetail(@"Stop Feed Previews", @"Don't play videos in the feed when you scroll or rest a finger on them.",
                               @"YTMGlass.Preference.Feed.InlinePlaybackDisabled")
        ],
        @[
            YTMGlassToggle(@"Remove Shorts Shelves", @"YTMGlass.Preference.Shorts.FeedHidden", @"", @""),
            YTMGlassToggleDetail(@"Keep Shorts in Home",
                @"Still show Shorts on the Home feed when shelves are removed.",
                @"YTMGlass.Preference.Shorts.HomeKept"),
            YTMGlassToggleDetail(@"Keep Shorts in Subscriptions",
                @"Still show Shorts in the Subscriptions feed when shelves are removed.",
                @"YTMGlass.Preference.Shorts.SubscriptionsKept"),
            YTMGlassToggleDetail(@"Keep Shorts in Search",
                @"Still show Shorts in search results when shelves are removed.",
                @"YTMGlass.Preference.Shorts.SearchKept"),
            YTMGlassToggleDetail(@"Keep Shorts on Channels",
                @"Still show Shorts on channel pages when shelves are removed.",
                @"YTMGlass.Preference.Shorts.ChannelsKept"),
            YTMGlassToggleDetail(@"Remove Horizontal Shelves",
                               @"Removes horizontal shelves like Watch again from the feed.",
                               @"YTMGlass.Preference.Feed.HorizontalShelvesHidden"),
            YTMGlassToggleDetail(@"Remove Community Posts",
                               @"Removes community posts from the feed.",
                               @"YTMGlass.Preference.Feed.CommunityPostsHidden"),
            YTMGlassToggleDetail(@"Keep Posts on Channels",
                @"Still show posts on channel pages when posts are removed.",
                @"YTMGlass.Preference.Feed.ChannelPostsKept"),
            YTMGlassToggleDetail(@"Remove AI Summaries",
                               @"Hide the AI summary under videos in Home, search and suggestions.",
                               @"YTMGlass.Preference.Feed.AISummariesHidden"),
            YTMGlassToggleDetail(@"Remove Live Videos from Home",
                               @"Removes live streams from the Home feed. Subscriptions, search and channels keep them.",
                               @"YTMGlass.Preference.Feed.HomeLiveHidden"),
            YTMGlassToggleDetail(@"Remove Mixes",
                               @"Removes YouTube Mix playlists from the feed.",
                               @"YTMGlass.Preference.Feed.MixesHidden"),
            YTMGlassToggleDetail(@"Remove Playables",
                               @"Removes playable games from the feed.",
                               @"YTMGlass.Preference.Feed.PlayablesHidden")
        ],
        @[
            YTMGlassToggle(@"Remove Play on Different Device", @"YTMGlass.Preference.Menu.CastHidden", @"", @""),
            YTMGlassToggle(@"Remove Play Next in Queue", @"YTMGlass.Preference.Menu.PlayNextHidden", @"", @""),
            YTMGlassToggle(@"Remove Play Last in Queue", @"YTMGlass.Preference.Menu.PlayLastHidden", @"", @""),
            YTMGlassToggle(@"Remove Save to Watch Later", @"YTMGlass.Preference.Menu.WatchLaterHidden", @"", @""),
            YTMGlassToggle(@"Remove Save to Playlist", @"YTMGlass.Preference.Menu.SaveHidden", @"", @""),
            YTMGlassToggleDetail(@"Remove Download", @"Also removes YTMGlass's download from this menu.",
                               @"YTMGlass.Preference.Menu.DownloadHidden"),
            YTMGlassToggle(@"Remove Share", @"YTMGlass.Preference.Menu.ShareHidden", @"", @""),
            YTMGlassToggle(@"Remove Not Interested", @"YTMGlass.Preference.Menu.NotInterestedHidden", @"", @""),
            YTMGlassToggle(@"Remove Don't Recommend Channel", @"YTMGlass.Preference.Menu.DontRecommendHidden", @"", @""),
            YTMGlassToggle(@"Remove Report", @"YTMGlass.Preference.Menu.ReportHidden", @"", @""),
            YTMGlassToggle(@"Remove Listen with YouTube Music", @"YTMGlass.Preference.Menu.YouTubeMusicHidden", @"", @"")
        ],
        @[
            YTMGlassToggleDetail(@"Hide AI Channels",
                               @"Hides videos from channels on the AiSList blocklist.",
                               @"YTMGlass.Preference.Feed.AIChannelsHidden"),
            YTMGlassToggleDetail(@"Hide Suspected AI Channels",
                               @"Also hides channels on the AiSList warnlist.",
                               @"YTMGlass.Preference.Feed.SuspectedAIChannelsHidden"),
            YTMGlassToggleDetail(@"Report AI Channels",
                               @"Adds Report AI Channel to the ⋯ menu of videos.",
                               @"YTMGlass.Preference.Feed.AIChannelReporting"),
            YTMGlassWithFooter(YTMGlassInput(@"Report Name", @"Sent with your reports to AiSList.",
                                         @"YTMGlass.Preference.Feed.AIReportName", @"YTMGlass"),
                             @"List from aisloplist.com, updates automatically.")
        ]
    ], @[YTMGlassLocalized(@"HOME"), YTMGlassLocalized(@"FEED"), YTMGlassLocalized(@"VIDEO MENU"),
          YTMGlassLocalized(@"AI CHANNELS")]);
}

static NSDictionary *YTMGlassShortsOptionsDefinition(void) {
    return YTMGlassPageDefinition(@"shorts", @"Shorts", @[
        @[
            YTMGlassToggleDetail(@"Shorts Progress Bar", @"Show a thin progress line at the bottom of Shorts.", @"shortsProgress"),
            YTMGlassToggle(@"Auto-Scroll to Next Short", @"autoSkipShorts", @"", @""),
            YTMGlassPicker(@"Auto-Scroll Delay", @"YTMGlass.Preference.Shorts.AutoScrollDelay",
                         @[@"Off", @"0.5s", @"1s", @"2s", @"3s"],
                         @[@0, @0.5, @1, @2, @3], 0, @"", @""),
            YTMGlassToggleDetail(@"Wait While Reading Comments",
                               @"Don't auto-scroll while comments are open.",
                               @"YTMGlass.Preference.Shorts.AutoScrollWaitForComments"),
            YTMGlassToggleDetail(@"Shorts Dislike Count",
                               @"Show dislikes from returnyoutubedislike.com under Like.",
                               @"YTMGlass.Preference.Shorts.DislikeCount"),
            YTMGlassToggleDetail(@"Play Shorts Once",
                               @"Pause at the end instead of replaying.",
                               @"YTMGlass.Preference.Shorts.LoopDisabled"),
            YTMGlassPicker(@"Shorts Speed", @"YTMGlass.Preference.Shorts.PlaybackRate",
                         @[@"Same as videos", @"0.5x", @"0.75x", @"1x", @"1.25x",
                           @"1.5x", @"1.75x", @"2x"],
                         @[@0, @0.5, @0.75, @1, @1.25, @1.5, @1.75, @2], 0, @"", @""),
            YTMGlassToggleDetail(@"Pinch to Fullscreen",
                               @"Pinch out in Shorts to hide the overlay and tab bar.",
                               @"YTMGlass.Preference.Shorts.PinchFullscreen"),
            YTMGlassToggle(@"Disable PiP for Shorts", @"YTMGlass.Preference.Shorts.PiPDisabled", @"", @""),
            YTMGlassPickerDetail(@"Download Button Position", @"Needs Download Button turned on in Downloads.",
                         @"YTMGlass.Preference.Shorts.DownloadPosition",
                         @[@"Top Corner", @"Action Buttons"], @[@0, @1], 0)
        ],
        @[
            YTMGlassToggleDetail(@"Limit Shorts",
                @"Stop scrolling after a set number of Shorts. Resets when YouTube restarts.",
                @"YTMGlass.Preference.Shorts.LimitEnabled"),
            YTMGlassCountStepper(@"Shorts limit", @"YTMGlass.Preference.Shorts.LimitCount",
                               5.0, 200.0, 5.0, 20.0)
        ],
        @[
            YTMGlassToggleDetail(@"Remove Live Shorts",
                               @"Hide live broadcasts from the Shorts feed.",
                               @"YTMGlass.Preference.Shorts.LiveHidden"),
            YTMGlassToggleDetail(@"Remove Posts from Shorts",
                               @"Hide community posts shown in the Shorts feed.",
                               @"YTMGlass.Preference.Shorts.PostsHidden"),
            YTMGlassToggleDetail(@"Remove Pause Suggestions", @"Hide the videos shown when you pause a Short.",
                               @"YTMGlass.Preference.Shorts.PauseCardHidden"),
            YTMGlassToggle(@"Remove Sticker Ads", @"YTMGlass.Preference.Shorts.StickerAdsHidden", @"", @""),
            YTMGlassToggleDetail(@"Remove Suggestion Pill",
                               @"Hide the suggestion pill above a Short's title.",
                               @"YTMGlass.Preference.Shorts.SuggestionPillHidden"),
            YTMGlassToggle(@"Remove Like", @"YTMGlass.Preference.Shorts.LikeHidden", @"", @""),
            YTMGlassToggle(@"Remove Comments", @"YTMGlass.Preference.Shorts.CommentsHidden", @"", @""),
            YTMGlassToggle(@"Remove Share", @"YTMGlass.Preference.Shorts.ShareHidden", @"", @""),
            YTMGlassToggle(@"Remove Save", @"YTMGlass.Preference.Shorts.SaveHidden", @"", @""),
            YTMGlassToggle(@"Remove Remix", @"YTMGlass.Preference.Shorts.RemixHidden", @"", @""),
            YTMGlassToggle(@"Remove Sound Button", @"YTMGlass.Preference.Shorts.SoundHidden", @"", @""),
            YTMGlassToggle(@"Remove Ask", @"YTMGlass.Preference.Shorts.AskHidden", @"", @""),
            YTMGlassToggleDetail(@"Remove Lens", @"Hide the Lens button that shows when you pause a Short.",
                               @"YTMGlass.Preference.Shorts.LensHidden")
        ]
    ], @[YTMGlassLocalized(@"PLAYBACK"), YTMGlassLocalized(@"SCREEN TIME"), YTMGlassLocalized(@"HIDE FROM SHORTS")]);
}

static NSDictionary *YTMGlassTopBarDefinition(void) {
    return YTMGlassPageDefinition(@"topbar", @"Top Bar", @[
        @[
            YTMGlassToggle(@"Premium Logo", @"YTMGlass.Preference.Navigation.PremiumLogo", @"", @""),
            YTMGlassToggle(@"Remove YouTube Logo", @"YTMGlass.Preference.Navigation.LogoHidden", @"", @"")
        ],
        @[
            YTMGlassToggle(@"Remove Notifications Button", @"YTMGlass.Preference.Navigation.NotificationsHidden", @"", @""),
            YTMGlassToggle(@"Remove Messages Button", @"YTMGlass.Preference.Navigation.MessagesHidden", @"", @""),
            YTMGlassToggle(@"Remove Search Button", @"YTMGlass.Preference.Navigation.SearchHidden", @"", @""),
            YTMGlassToggleDetail(@"Hold Search to Open Link", @"Hold the search button to open a copied YouTube link.",
                               @"YTMGlass.Preference.Navigation.HoldSearchOpenLink"),
            YTMGlassToggle(@"Remove Account Button", @"YTMGlass.Preference.Navigation.AccountHidden", @"", @""),
            YTMGlassToggle(@"Remove Cast Button", @"YTMGlass.Preference.Navigation.CastHidden", @"", @""),
            YTMGlassToggleDetail(@"Confirm Before Casting", @"Ask before opening the Cast menu.",
                               @"YTMGlass.Preference.Navigation.CastConfirmation")
        ],
        @[
            YTMGlassToggle(@"Hide Status Bar", @"YTMGlass.Preference.Navigation.StatusBarHidden", @"", @"")
        ]
    ], @[YTMGlassLocalized(@"LOGO"), YTMGlassLocalized(@"BUTTONS"), YTMGlassLocalized(@"STATUS BAR")]);
}

// Preserve the first snapshot across repeated applications and manual edits.
static void YTMGlassApply(UIViewController *controller, BOOL restore) {
    NSString *backupKey = @"YTMGlass.AppearanceSnapshot.v1";
    NSDictionary *style = @{
        @"YTMGlass.Preference.Tabs.GlassMode": @4,
        @"YTMGlass.Preference.Glass.TopBar": @1,
        @"YTMGlass.Preference.Glass.Menus": @YES,
        @"YTMGlass.Preference.Glass.Notices": @YES,
        @"YTMGlass.Preference.Glass.Player": @YES,
        @"YTMGlass.Preference.Glass.MiniPlayer": @YES,
        @"YTMGlass.Preference.Glass.ArtworkCurve": @YES,
        @"YTMGlass.Preference.Tabs.GlassMinimize": @YES,
        @"YTMGlass.Preference.Tabs.SelectedTint": @2,
        @"YTMGlass.Preference.Tabs.SelectedTintColor": @"#FF375F"
    };
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSDictionary *saved = [defaults dictionaryForKey:backupKey];
    if (restore && !saved) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"YTMGlass"
            message:YTMGlassLocalized(@"No saved appearance to restore.")
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:YTMGlassLocalized(@"OK")
            style:UIAlertActionStyleDefault handler:nil]];
        [controller presentViewController:alert animated:YES completion:nil];
        return;
    }
    if (!saved) {
        NSMutableDictionary *snapshot = [NSMutableDictionary dictionary];
        for (NSString *key in style) {
            id value = YTMGlassPreferenceObject(key);
            if (value) snapshot[key] = value;
        }
        [defaults setObject:snapshot forKey:backupKey];
    }
    for (NSString *key in style) {
        YTMGlassSetPreferenceObject(key, restore ? saved[key] : style[key]);
    }
    if (restore) [defaults removeObjectForKey:backupKey];
    if ([controller isKindOfClass:UITableViewController.class]) {
        [((UITableViewController *)controller).tableView reloadData];
    }
    YTMGlassShowRestartNotice(controller);
}

static NSDictionary *YTMGlassGlassOptionsDefinition(void) {
    return YTMGlassPageDefinition(@"glass", @"Liquid Glass", @[
        @[
            YTMGlassActionDetail(@"Apply YTMGlass", @"Compact tabs, grouped controls and a raspberry accent.",
                ^(UIViewController *controller) { YTMGlassApply(controller, NO); }),
            YTMGlassActionDetail(@"Restore previous appearance", @"Undo the preset and subsequent glass edits.",
                ^(UIViewController *controller) { YTMGlassApply(controller, YES); })
        ],
        @[
            YTMGlassPickerDetail(@"Tab Bar", @"Default leaves YouTube Music's own tab bar as is.",
                               @"YTMGlass.Preference.Tabs.GlassMode",
                               @[@"Default", @"YTMGlass", @"YTMGlass Compact", @"Off"],
                               @[@0, @1, @4, @3],
                               YTMGlassTabBarOwnGlass() ? 1 : 0),
            YTMGlassPickerDetail(@"Top Bar Buttons", YTMGlassEdgeStatus(), @"YTMGlass.Preference.Glass.TopBar",
                         @[@"Off", @"Grouped", @"Individual"], @[@0, @1, @2], 0),
            YTMGlassToggle(@"Menus and Sheets", @"YTMGlass.Preference.Glass.Menus", @"", @""),
            YTMGlassToggle(@"YTMGlass Toasts and Popups", @"YTMGlass.Preference.Glass.Notices", @"", @""),
            YTMGlassToggle(@"Player Buttons", @"YTMGlass.Preference.Glass.Player", @"", @""),
            YTMGlassToggle(@"Mini Player", @"YTMGlass.Preference.Glass.MiniPlayer", @"", @""),
            YTMGlassToggle(@"Soft artwork corners", @"YTMGlass.Preference.Glass.ArtworkCurve", @"", @"")
        ],
        @[
            YTMGlassToggleDetail(@"Shrink Tab Bar When Scrolling", @"Needs the Liquid Glass tab bar.",
                               @"YTMGlass.Preference.Tabs.GlassMinimize"),
            YTMGlassPicker(@"Selected Tab Color", @"YTMGlass.Preference.Tabs.SelectedTint",
                         @[@"Off", @"Text Only", @"Text and Icon"],
                         @[@0, @1, @2], 0, @"", @""),
            YTMGlassColor(@"Color", @"YTMGlass.Preference.Tabs.SelectedTintColor", @"#0A84FF")
        ]
    ], @[@"YTMGlass", YTMGlassLocalized(@"GLASS"), YTMGlassLocalized(@"EXTRAS")]);
}

static NSDictionary *YTMGlassGeneralDefinition(void) {
    NSMutableArray *languageTitles = [NSMutableArray array];
    for (NSString *code in YTMGlassAvailableLanguages()) {
        [languageTitles addObject:[code isEqualToString:@"system"]
            ? @"System" : YTMGlassLanguageDisplayName(code)];
    }
    return YTMGlassPageDefinition(@"general", @"General", @[
        @[
            YTMGlassPickerDetail(@"Language",
                @"Language for YTMGlass menus. System follows your iPhone.",
                YTMGlassLanguageKey, languageTitles, YTMGlassAvailableLanguages(), 0)
        ],
        [@[
            YTMGlassToggleDetail(@"OLED Black", @"Pure black background in dark mode.", YTMGlassOLEDKey),
            YTMGlassPercentSlider(@"Extra Dim",
                                @"YTMGlass.Preference.Appearance.ExtraDim",
                                0.0, 80.0, 5.0, 0.0),
            YTMGlassToggleDetail(@"Skip Launch Animation", @"Starts YouTube faster.",
                               @"YTMGlass.Preference.Appearance.LaunchAnimationDisabled"),
            YTMGlassToggleDetail(@"Classic Font", @"Turns off YouTube's new title font.",
                               @"YTMGlass.Preference.Appearance.ClassicFont"),
            YTMGlassPickerDetail(@"Device Layout",
                @"Force the iPhone or iPad layout instead of following the device.",
                @"YTMGlass.Preference.App.LayoutIdiom",
                @[@"Default", @"iPhone", @"iPad"],
                @[@0, @1, @2], 0),
            YTMGlassToggleDetail(@"Force Left-to-Right Layout", @"Keep a left-to-right layout in right-to-left languages.",
                               @"YTMGlass.Preference.App.RTLDisabled"),
            YTMGlassToggleDetail(@"Block Drag and Drop", @"Stop thumbnails and text from being dragged.",
                               @"YTMGlass.Preference.App.DragDropDisabled"),
            YTMGlassToggleDetail(@"Turn Off Haptics", @"Stops vibration feedback in YouTube, including YTMGlass's own.",
                               @"YTMGlass.Preference.App.HapticsDisabled"),
            YTMGlassToggleDetail(@"120 Hz", @"Smoother scrolling on ProMotion screens.",
                               @"YTMGlass.Preference.App.ProMotion")
        ] arrayByAddingObjectsFromArray:UIApplication.sharedApplication.supportsAlternateIcons ? @[
            // Hidden where iOS can't switch icons (e.g. the jailbreak build on iPad).
            YTMGlassPickerDetail(@"App Icon", @"YouTube's Premium app icons.", YTMGlassAppIconKey, @[], @[], 0)
        ] : @[]],
        @[
            YTMGlassToggleDetail(@"Use iOS Share Sheet", @"Use the iOS share sheet instead of YouTube's.",
                               @"YTMGlass.Preference.Sharing.NativeSheet"),
            YTMGlassToggleDetail(@"Share at Current Time",
                               @"Links shared from the iOS share sheet start where you are in the video.",
                               @"YTMGlass.Preference.Sharing.Timestamp"),
            YTMGlassToggleDetail(@"Clean Copied Links",
                               @"Removes tracking like si= from links you copy or share.",
                               @"YTMGlass.Preference.Sharing.CleanLinks"),
            YTMGlassToggleDetail(@"Open Links Directly",
                               @"Skips YouTube's redirect page when you open a link from a description or comment.",
                               @"YTMGlass.Preference.Sharing.DirectLinks"),
            YTMGlassToggle(@"Hold Avatar to Enlarge", @"YTMGlass.Preference.Profiles.Preview", @"", @""),
            YTMGlassToggleDetail(@"Save Post Images",
                @"Adds a save button when you open an image from a community post.",
                @"YTMGlass.Preference.Posts.SaveImage"),
            YTMGlassToggleDetail(@"Hold to Copy Text", @"Hold a post or comment to copy its text.",
                               @"YTMGlass.Preference.Posts.CopyText"),
            YTMGlassToggleDetail(@"Mini Player for Kids Videos",
                @"Allow the mini player on made-for-kids videos.",
                @"YTMGlass.Preference.Playback.KidsMiniPlayer")
        ],
        @[
            YTMGlassToggleDetail(@"Remove Search History", @"Hides past searches. Searches are still saved.",
                               @"YTMGlass.Preference.Privacy.SearchHistoryDisabled"),
            YTMGlassToggle(@"Hide Voice Search", @"YTMGlass.Preference.Search.VoiceButtonHidden", @"", @""),
            YTMGlassToggleDetail(@"Block Premium Prompts", @"Also hides \"Are you still watching?\" and upgrade dialogs.",
                               @"YTMGlass.Preference.Ads.PremiumPromosHidden"),
            YTMGlassToggleDetail(@"Hide YouTube Pop-up Messages",
                @"Hides the small messages YouTube shows at the bottom, like Saved to Watch later.",
                @"YTMGlass.Preference.App.HUDAlertsHidden"),
            YTMGlassToggleDetail(@"Skip Age Gate", @"Skip the age check screen. Some videos may still be blocked.",
                               @"YTMGlass.Preference.Content.AgeGateBypass")
        ]
    ], @[YTMGlassLocalized(@"LANGUAGE"), YTMGlassLocalized(@"APPEARANCE"), YTMGlassLocalized(@"SHARING & EXTRAS"),
         YTMGlassLocalized(@"PRIVACY & PROMPTS")]);
}

static NSDictionary *YTMGlassBackupDefinition(void) {
    YTMGlassAction backup = ^(UIViewController *controller) {
        [(YTMGlassOptionsController *)controller beginBackup];
    };
    YTMGlassAction restore = ^(UIViewController *controller) {
        [(YTMGlassOptionsController *)controller beginRestore];
    };
    YTMGlassInfoProvider last = ^NSString *{
        NSDate *date = [NSUserDefaults.standardUserDefaults objectForKey:YTMGlassLastBackupDateKey];
        if (![date isKindOfClass:NSDate.class]) return YTMGlassLocalized(@"Never");
        NSString *when = [NSDateFormatter localizedStringFromDate:date
                                                        dateStyle:NSDateFormatterMediumStyle
                                                        timeStyle:NSDateFormatterShortStyle];
        long long size = [[NSUserDefaults.standardUserDefaults objectForKey:YTMGlassLastBackupSizeKey] longLongValue];
        if (size <= 0) return when;
        return [NSString stringWithFormat:@"%@ · %@", when,
            [NSByteCountFormatter stringFromByteCount:size countStyle:NSByteCountFormatterCountStyleFile]];
    };
    YTMGlassInfoProvider settings = ^NSString *{
        // Only values that differ from YTMGlass's defaults.
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSDictionary *values = defaults.dictionaryRepresentation;
        NSDictionary *registered = [defaults volatileDomainForName:NSRegistrationDomain];
        NSUInteger count = 0;
        for (NSString *key in values) {
            if (![key hasPrefix:@"YTMGlass.Preference."]) continue;
            if (![values[key] isEqual:registered[key]]) count++;
        }
        return [NSString stringWithFormat:YTMGlassLocalized(@"%lu changed"), (unsigned long)count];
    };
    YTMGlassInfoProvider downloads = ^NSString *{
        NSURL *folder = [YTMGlassApplicationSupportDirectory() URLByAppendingPathComponent:@"Downloads"
                                                                             isDirectory:YES];
        NSDirectoryEnumerator<NSURL *> *items = [NSFileManager.defaultManager enumeratorAtURL:folder
            includingPropertiesForKeys:@[NSURLIsRegularFileKey, NSURLFileSizeKey]
                               options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil];
        unsigned long long bytes = 0;
        NSUInteger files = 0;
        for (NSURL *URL in items) {
            NSNumber *regular = nil, *size = nil;
            [URL getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil];
            if (!regular.boolValue) continue;
            [URL getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
            bytes += size.unsignedLongLongValue;
            files++;
        }
        NSString *total = [NSByteCountFormatter stringFromByteCount:(long long)bytes
                                                         countStyle:NSByteCountFormatterCountStyleFile];
        if (files == 1) return [NSString stringWithFormat:YTMGlassLocalized(@"1 file · %@"), total];
        return [NSString stringWithFormat:YTMGlassLocalized(@"%lu files · %@"), (unsigned long)files, total];
    };
    return YTMGlassPageDefinition(@"backup", @"Backup", @[
        @[
            YTMGlassActionDetail(@"Back Up", @"Save settings and media to a ZIP file.", backup),
            YTMGlassActionDetail(@"Restore", @"Open a YTMGlass backup from Files.", restore)
        ],
        @[
            YTMGlassInfo(@"Last Backup", last),
            YTMGlassInfo(@"Settings", settings),
            YTMGlassInfo(@"Downloads", downloads)
        ]
    ], @[YTMGlassLocalized(@"BACKUP"), YTMGlassLocalized(@"INCLUDED")]);
}

static NSDictionary *YTMGlassDownloadsDefinition(void) {
    YTMGlassAction importMedia = ^(UIViewController *controller) {
        [(YTMGlassOptionsController *)controller chooseImportCategory];
    };
    YTMGlassAction clearCache = ^(UIViewController *controller) {
        NSFileManager *manager = NSFileManager.defaultManager;
        NSURL *cache = [YTMGlassApplicationSupportDirectory()
            URLByAppendingPathComponent:@"Cache"
                            isDirectory:YES];
        NSUInteger freed = 0;
        NSDirectoryEnumerator *walker = [manager enumeratorAtURL:cache
            includingPropertiesForKeys:@[NSURLTotalFileAllocatedSizeKey]
                               options:0 errorHandler:nil];
        for (NSURL *child in walker) {
            NSNumber *size = nil;
            [child getResourceValue:&size forKey:NSURLTotalFileAllocatedSizeKey
                              error:nil];
            freed += size.unsignedIntegerValue;
        }
        [manager removeItemAtURL:cache error:nil];
        freed += YTMGlassPurgeDownloadScratch(YES);
        freed += YTMGlassPurgeSystemCaches();
        NSString *summary = freed == 0
            ? YTMGlassLocalized(@"Nothing to clear.")
            : [NSString stringWithFormat:YTMGlassLocalized(@"Freed %@."),
               [NSByteCountFormatter stringFromByteCount:(long long)freed
                   countStyle:NSByteCountFormatterCountStyleFile]];
        [(YTMGlassOptionsController *)controller
            showResult:YTMGlassLocalized(@"Cache Cleared") message:summary];
    };
    return YTMGlassPageDefinition(@"downloads", @"Downloads", @[
        @[
            YTMGlassPickerDetail(@"Download Button",
                         @"Off turns off all downloads, including Shorts and playlists.",
                         @"YTMGlass.Preference.Downloads.Placement",
                         @[@"Off", @"Player overlay", @"YouTube's button", @"Both"],
                         @[@0, @1, @2, @3], 0),
            YTMGlassToggle(@"Playlist Download Button",
                         @"YTMGlass.Preference.Downloads.PlaylistEnabled", @"", @""),
            YTMGlassPicker(@"Save Videos To",
                         @"YTMGlass.Preference.Downloads.SaveLocation",
                         @[@"YTMGlass Library", @"Photos", @"Ask", @"Share Sheet"],
                         @[@0, @1, @2, @3], 0, @"", @""),
            YTMGlassPicker(@"Save Audio To",
                         @"YTMGlass.Preference.Downloads.AudioSaveLocation",
                         @[@"YTMGlass Library", @"Photos", @"Ask", @"Share Sheet"],
                         @[@0, @1, @2, @3], 0, @"", @""),
            YTMGlassPickerDetail(@"Video Quality",
                @"Skip the quality list and use the best at or below this.",
                @"YTMGlass.Preference.Downloads.DefaultQuality",
                @[@"Ask", @"Best", @"2160p", @"1440p", @"1080p", @"720p", @"480p", @"360p"],
                @[@0, @(-1), @2160, @1440, @1080, @720, @480, @360], 0),
            YTMGlassPickerDetail(@"Audio Language",
                @"Skip the language list and use the video's default audio.",
                @"YTMGlass.Preference.Downloads.DefaultAudio",
                @[@"Ask", @"Default Track"], @[@0, @1], 0),
            YTMGlassToggleDetail(@"Start From Beginning",
                               @"Play downloads from the start instead of where you left off.",
                               @"YTMGlass.Preference.Downloads.StartFromBeginning"),
            YTMGlassToggleDetail(@"Include Subtitles",
                               @"Embed captions into downloaded videos.",
                               @"YTMGlass.Preference.Downloads.Subtitles"),
            YTMGlassPickerDetail(@"Download Method",
                @"SABR is the default. Use TV Client or Direct if downloads fail.",
                @"YTMGlass.Preference.Downloads.Method",
                @[@"SABR", @"TV Client", @"Direct"], @[@0, @2, @1], 0),
            YTMGlassActionDetail(@"Import", @"Add video, audio, Shorts, artwork, or subtitles.", importMedia)
        ],
        @[
            YTMGlassToggleDetail(@"Clear Cache at Launch", @"Clear cache when YouTube opens, at most once a day.",
                               @"YTMGlass.Preference.Downloads.ClearOnStartup"),
            YTMGlassActionDetail(@"Clear Cache Now", @"Delete temporary files and YouTube's cache.", clearCache)
        ]
    ], @[YTMGlassLocalized(@"DOWNLOADS"), YTMGlassLocalized(@"STORAGE")]);
}

static NSDictionary *YTMGlassGestureOptionsDefinition(void) {
    NSArray *actionTitles = @[@"None", @"Brightness", @"Volume", @"Brightness + Volume", @"YouTube Volume Boost"];
    NSArray *actionValues = @[@0, @1, @2, @3, @5];
    return YTMGlassPageDefinition(@"gestures", @"Gestures", @[
        @[
            YTMGlassPicker(@"Left Side", @"YTMGlass.Preference.Gestures.LeftAction",
                         actionTitles, actionValues, 0, @"", @""),
            YTMGlassPicker(@"Right Side", @"YTMGlass.Preference.Gestures.RightAction",
                         actionTitles, actionValues, 0, @"", @""),
            YTMGlassPickerDetail(@"YouTube Volume Boost Max",
                               @"YouTube Volume Boost only changes YouTube, not the phone.",
                               @"YTMGlass.Preference.Gestures.YouTubeVolumeMax",
                               @[@"100%", @"200%", @"400%", @"800%"], @[@1, @2, @4, @8], 2),
            YTMGlassPercentSlider(@"Edge Width",
                                @"YTMGlass.Preference.Gestures.ActivationArea",
                                10.0, 50.0, 5.0, 20.0),
            YTMGlassToggleDetail(@"Landscape Only",
                               @"Disable gestures while the player is in portrait.",
                               @"YTMGlass.Preference.Gestures.LandscapeOnly")
        ],
        @[
            YTMGlassToggleDetail(@"Level Indicator",
                               @"Show the current brightness or volume level.",
                               @"YTMGlass.Preference.Gestures.HUDEnabled"),
            YTMGlassPicker(@"Indicator Size", @"YTMGlass.Preference.Gestures.HUDSize",
                         @[@"Compact", @"Standard", @"Large"], @[@0, @1, @2],
                         1, @"", @""),
            YTMGlassPicker(@"Indicator Position", @"YTMGlass.Preference.Gestures.HUDPosition",
                         @[@"Top", @"Center", @"Bottom"], @[@0, @1, @2],
                         0, @"", @"")
        ],
        @[
            YTMGlassToggleDetail(@"Turn Off Double Tap", @"Double tapping the video does nothing.",
                               @"YTMGlass.Preference.Overlay.DoubleTapDisabled"),
            YTMGlassToggle(@"Custom Double-Tap Skip", @"YTMGlass.Preference.Playback.CustomDoubleTap", @"", @""),
            YTMGlassStepper(@"Seconds", @"YTMGlass.Preference.Playback.DoubleTapSeconds", 5.0, 60.0, 5.0, 10.0)
        ],
        @[
            YTMGlassToggleDetail(@"Hold to Seek", @"Hold the left or right side to rewind or fast-forward.",
                               @"YTMGlass.Preference.Gestures.HoldToSeek"),
            YTMGlassSlider(@"Seek Step", @"YTMGlass.Preference.Gestures.HoldSeekSeconds", 1.0, 60.0, 1.0, 10.0),
            YTMGlassToggleDetail(@"Tap to Seek", @"Tap the progress bar to jump to that point.",
                               @"YTMGlass.Preference.Playback.TapToSeek"),
            YTMGlassToggleDetail(@"Swipe to Seek", @"Swipe left or right on the video to rewind or fast-forward.",
                               @"YTMGlass.Preference.Gestures.SwipeToSeek"),
            YTMGlassPickerDetail(@"Swipe Range", @"How far a swipe across the video seeks.",
                @"YTMGlass.Preference.Gestures.SwipeSeekRange",
                @[@"30 Seconds", @"1 Minute", @"90 Seconds", @"3 Minutes", @"5 Minutes", @"Whole Video"],
                @[@30, @60, @90, @180, @300, @0], 2),
            YTMGlassPickerDetail(@"Whole Video Limit", @"With Whole Video, long videos seek at most this far per swipe.",
                @"YTMGlass.Preference.Gestures.SwipeSeekWholeLimit",
                @[@"Off", @"3 Minutes", @"5 Minutes", @"10 Minutes", @"20 Minutes"],
                @[@0, @180, @300, @600, @1200], 0),
            YTMGlassToggleDetail(@"Two-Finger Tap to Pause",
                               @"Tap the video with two fingers to pause or play.",
                               @"YTMGlass.Preference.Gestures.TwoFingerTap")
        ]
    ], @[YTMGlassLocalized(@"SWIPE ON EDGES"), YTMGlassLocalized(@"LEVEL INDICATOR"),
         YTMGlassLocalized(@"DOUBLE TAP"), YTMGlassLocalized(@"SEEK")]);
}

// Rows of a page, picked by key, so Quick Setup shows each setting exactly as
// its own page does. A row the device doesn't get is left out.
static NSArray<NSDictionary *> *YTMGlassSetupRows(NSDictionary *page, NSArray<NSString *> *keys) {
    NSMutableArray<NSDictionary *> *rows = [NSMutableArray array];
    for (NSString *key in keys) {
        for (NSArray<NSDictionary *> *section in page[@"sections"]) {
            for (NSDictionary *row in section) {
                if ([row[@"key"] isEqual:key]) [rows addObject:row];
            }
        }
    }
    return rows;
}

static NSString *YTMGlassSetupHeader(NSDictionary *page) {
    return YTMGlassLocalized(page[@"title"]).localizedUppercaseString;
}

// The features people most often look for, on one page: switches only, so it
// reads at a glance. More Options adds a second set, which may have choices,
// grouped under the page each one lives on.
static NSDictionary *YTMGlassSetupDefinition(void) {
    NSDictionary *player = YTMGlassPlayerDefinition();
    NSMutableArray *first = [NSMutableArray arrayWithObject:
        // SponsorBlock's own row points at the categories below it.
        YTMGlassToggleDetail(@"SponsorBlock", @"Skip sponsored segments in videos.",
                           YTMGlassSponsorBlockKey)];
    [first addObjectsFromArray:YTMGlassSetupRows(YTMGlassWatchPageDefinition(),
        @[@"YTMGlass.Preference.ActionBar.ReturnDislike"])];
    NSDictionary *downloads = YTMGlassDownloadsDefinition();
    [first addObjectsFromArray:YTMGlassSetupRows(downloads,
        @[@"YTMGlass.Preference.Downloads.Placement"])];
    NSMutableArray *sections = [NSMutableArray arrayWithArray:@[
        first,
        @[YTMGlassToggleDetail(@"More Options", @"Show more settings that are often changed.",
                             YTMGlassSetupMoreKey)]
    ]];
    NSMutableArray<NSString *> *headers = [NSMutableArray arrayWithArray:@[@"", @""]];
    id more = YTMGlassPreferenceObject(YTMGlassSetupMoreKey);
    if ([more respondsToSelector:@selector(boolValue)] && [more boolValue]) {
        NSDictionary *quality = YTMGlassQualityDefinition();
        NSDictionary *gestures = YTMGlassGestureOptionsDefinition();
        NSDictionary *feed = YTMGlassFeedDefinition();
        NSDictionary *general = YTMGlassGeneralDefinition();
        NSArray<NSArray *> *groups = @[
            @[YTMGlassSetupHeader(player), YTMGlassSetupRows(player, @[
                YTMGlassPiPKey, YTMGlassSpeedKey,
                @"YTMGlass.Preference.Playback.AutoplayDisabled",
                @"YTMGlass.Preference.Playback.YouThereDisabled",
                @"YTMGlass.Preference.Playback.LocalQueue"])],
            @[YTMGlassSetupHeader(quality), YTMGlassSetupRows(quality, @[
                @"YTMGlass.Preference.Playback.WiFiQuality",
                @"YTMGlass.Preference.Playback.CellularQuality",
                @"YTMGlass.Preference.Playback.HDOnCellular"])],
            // Left Side and Right Side need the section's name, not the page's.
            @[YTMGlassLocalized(@"SWIPE ON EDGES"), YTMGlassSetupRows(gestures, @[
                @"YTMGlass.Preference.Gestures.LeftAction",
                @"YTMGlass.Preference.Gestures.RightAction"])],
            @[YTMGlassSetupHeader(feed), YTMGlassSetupRows(feed, @[
                @"YTMGlass.Preference.Shorts.FeedHidden",
                @"YTMGlass.Preference.Feed.InlinePlaybackDisabled"])],
            @[YTMGlassSetupHeader(general), YTMGlassSetupRows(general, @[YTMGlassOLEDKey])]
        ];
        for (NSArray *group in groups) {
            if ([group[1] count] == 0) continue;
            [headers addObject:group[0]];
            [sections addObject:group[1]];
        }
    }
    return YTMGlassPageDefinition(@"setup", @"Quick Setup", sections, headers);
}

UIViewController *YTMGlassMakeTabBarOptionsController(void) {
    return [YTMGlassTabEditorController new];
}

static NSDictionary *YTMGlassMusicPremiumDefinition(void) {
    return YTMGlassPageDefinition(@"premium", @"Playback & Ads", @[
        @[
            YTMGlassToggleDetail(@"Background Play", @"Keep music playing when the app is closed or the screen is locked.",
                               YTMGlassBackgroundPlaybackKey),
            YTMGlassToggleDetail(@"Kids Songs in Mini Player", @"Keep made for kids songs playing when you minimize the player.",
                               @"YTMGlass.Preference.Music.KidsMiniPlayer"),
            YTMGlassToggleDetail(@"No Ads", @"Removes ads between songs and in feeds.", YTMGlassNoAdsKey),
            YTMGlassToggleDetail(@"Block Premium Prompts", @"Hides upgrade dialogs and Premium banners.",
                               @"YTMGlass.Preference.Ads.PremiumPromosHidden"),
            YTMGlassToggleDetail(@"Audio and Video Switch", @"Switch between song and video without Premium.",
                               @"YTMGlass.Preference.Music.AVSwitch"),
            YTMGlassPickerDetail(@"Playback Fix",
                @"Try this if songs won't load or keep buffering. Restart YouTube Music after changing.",
                @"YTMGlass.Preference.Playback.FixMode",
                @[@"Off", @"Reload", @"HLS Streams", @"TV Streams"],
                @[@0, @1, @2, @3], (NSUInteger)YTMGlassPlaybackFixMode())
        ]
    ], @[YTMGlassLocalized(@"PLAYBACK & ADS")]);
}

static NSDictionary *YTMGlassMusicPlayerDefinition(void) {
    return YTMGlassPageDefinition(@"musicplayer", @"Player", @[
        @[
            YTMGlassToggleDetail(@"Speed Button", @"Adds a playback speed button to the top of the player.", YTMGlassSpeedKey),
            YTMGlassToggleDetail(@"Sleep Timer", @"Adds a sleep timer button to the top of the player.", YTMGlassSleepTimerKey),
            YTMGlassPickerDetail(@"Seek Buttons", @"Previous and next skip back or forward. Hold them to change song.",
                               @"YTMGlass.Preference.Music.SeekButtonSeconds",
                               @[@"Off", @"5 seconds", @"10 seconds", @"15 seconds", @"30 seconds"],
                               @[@0, @5, @10, @15, @30], 0),
            YTMGlassPickerDetail(@"Hold to Seek", @"Hold previous or next to skip back or forward.",
                               @"YTMGlass.Preference.Music.HoldSeekSeconds",
                               @[@"Off", @"5 seconds", @"10 seconds", @"15 seconds", @"30 seconds"],
                               @[@0, @5, @10, @15, @30], 0)
        ],
        @[
            YTMGlassToggleDetail(@"Volume Bar", @"Adds a volume slider to the player.",
                               @"YTMGlass.Preference.Music.VolumeBar"),
            YTMGlassToggleDetail(@"Volume Boost", @"Lets the volume bar go past 100%. A Volume Boost swipe works without this.",
                               @"YTMGlass.Preference.Music.VolumeBoost"),
            YTMGlassPickerDetail(@"Volume Boost Max", @"How loud Volume Boost can go.",
                               @"YTMGlass.Preference.Music.VolumeBoostMax",
                               @[@"150%", @"200%", @"300%", @"400%"], @[@1.5, @2, @3, @4], 1)
        ],
        @[
            YTMGlassPickerDetail(@"Left Side Swipe", @"Swipe up or down on the left half of the artwork.",
                               @"YTMGlass.Preference.Music.GestureLeft",
                               @[@"None", @"Brightness", @"Volume", @"Volume Boost"], @[@0, @1, @2, @3], 0),
            YTMGlassPickerDetail(@"Right Side Swipe", @"Swipe up or down on the right half of the artwork.",
                               @"YTMGlass.Preference.Music.GestureRight",
                               @[@"None", @"Brightness", @"Volume", @"Volume Boost"], @[@0, @1, @2, @3], 0)
        ],
        @[
            YTMGlassToggleDetail(@"Picture in Picture", @"Keep videos playing in a small window when you leave the app.",
                               @"YTMGlass.Preference.Music.PiP"),
            YTMGlassPickerDetail(@"Start Songs In", @"Open every song as audio or as the music video.",
                               @"YTMGlass.Preference.Music.StartMode",
                               @[@"Default", @"Audio", @"Video"], @[@0, @1, @2], 0),
            YTMGlassToggleDetail(@"Stop Autoplay", @"Stops when your queue ends instead of starting a radio.",
                               @"YTMGlass.Preference.Music.NoAutoRadio"),
            YTMGlassToggleDetail(@"Skip Content Warnings", @"Plays songs marked explicit or sensitive without asking.",
                               @"YTMGlass.Preference.Music.SkipContentWarning"),
            YTMGlassToggleDetail(@"Selectable Lyrics", @"Select and copy lines in the Lyrics tab.",
                               @"YTMGlass.Preference.Music.SelectableLyrics"),
            YTMGlassToggleDetail(@"Translate Lyrics", @"The Translate button in Lyrics shows a translation under each line, using Google Translate.",
                               @"YTMGlass.Preference.Music.TranslateLyrics"),
            YTMGlassToggleDetail(@"Save Cover", @"Hold the artwork to save it to Photos.",
                               @"YTMGlass.Preference.Music.SaveCover")
        ],
        @[
            @{@"type": @"actionlayout", @"title": YTMGlassLocalized(@"Action Bar"), @"en": @"Action Bar", @"subtitle": @""},
            YTMGlassToggleDetail(@"Return YouTube Dislike", @"Show dislike counts from returnyoutubedislike.com.",
                               @"YTMGlass.Preference.ActionBar.ReturnDislike"),
            YTMGlassToggleDetail(@"Submit Votes", @"Send your likes and dislikes to Return YouTube Dislike with an anonymous ID.",
                               @"YTMGlass.Preference.ActionBar.ReturnDislikeVotes")
        ]
    ], @[YTMGlassLocalized(@"BUTTONS"), YTMGlassLocalized(@"VOLUME"), YTMGlassLocalized(@"GESTURES"), YTMGlassLocalized(@"PLAYBACK"),
         YTMGlassLocalized(@"ACTION BAR")]);
}

static NSDictionary *YTMGlassMusicAppearanceDefinition(void) {
    return YTMGlassPageDefinition(@"appearance", @"Appearance", @[
        @[
            YTMGlassPickerDetail(@"Theme", @"Follow System matches your iPhone when Music opens.",
                               @"YTMGlass.Preference.Music.Theme", @[@"Dark", @"Light", @"Follow System"], @[@0, @1, @2], 0),
            YTMGlassToggleDetail(@"OLED Black", @"Pure black backgrounds, including the player.",
                               @"YTMGlass.Preference.Music.OLED"),
            YTMGlassPickerDetail(@"Low Contrast", @"Softer text and icons in dark mode.",
                               @"YTMGlass.Preference.Appearance.LowContrastMode",
                               @[@"Off", @"Gray", @"Custom Color"], @[@0, @1, @2], 0),
            YTMGlassPickerDetail(@"Low Contrast Intensity", @"Used only with Gray.",
                               @"YTMGlass.Preference.Appearance.LowContrastLevel",
                               @[@"Default", @"Slightly Darker", @"Darker", @"Softer", @"Almost White"],
                               @[@0, @1, @2, @3, @4], 0),
            YTMGlassColorDetail(@"Low Contrast Color", @"Used only with Custom Color.",
                              @"YTMGlass.Preference.Appearance.LowContrastColor", @"#8F8F8F")
        ],
        @[
            YTMGlassToggleDetail(@"iPhone Duo Layout", @"Fix the layout on iPhone Duo.",
                               @"YTMGlass.Preference.Music.DuoLayout"),
            YTMGlassToggleDetail(@"iPhone Duo System Tab Bar", @"Show the tabs in the side bar next to the clock.",
                               @"YTMGlass.Preference.Tabs.DuoNativeBar"),
            YTMGlassToggleDetail(@"Unpin Section Headers", @"Headers scroll away instead of sticking to the top.",
                               @"YTMGlass.Preference.Music.NoStickyHeaders"),
            YTMGlassToggle(@"Hide Cast Button", @"YTMGlass.Preference.Music.CastButtonHidden", @"", @""),
            YTMGlassToggle(@"Hide History Button", @"YTMGlass.Preference.Music.HistoryButtonHidden", @"", @""),
            YTMGlassToggle(@"Hide Notifications Button", @"YTMGlass.Preference.Music.NotificationsButtonHidden", @"", @""),
            YTMGlassToggle(@"Hide Ask Music Button", @"YTMGlass.Preference.Music.AskMusicButtonHidden", @"", @""),
            // YTMGlassToggleDetail(@"Hide Mood Chips", @"Hides the Relax, Workout and other chips at the top of Home.",
            //                    @"YTMGlass.Preference.Music.FilterChipsHidden"),
            YTMGlassToggle(@"Remove Comment GIFs", @"YTMGlass.Preference.Overlay.CommentGIFsHidden", @"", @"")
        ]
    ], @[YTMGlassLocalized(@"THEME"), YTMGlassLocalized(@"INTERFACE")]);
}

static NSDictionary *YTMGlassMusicDownloadsDefinition(void) {
    return YTMGlassPageDefinition(@"musicdownloads", @"Downloads", @[
        @[
            YTMGlassPickerDetail(@"Downloads", @"Download songs, albums and playlists from Music's Download buttons.",
                               @"YTMGlass.Preference.Downloads.Placement",
                               @[@"Off", @"On"], @[@0, @2], 1),
            YTMGlassActionDetail(@"Downloaded", @"Songs and videos you've downloaded.", ^(UIViewController *controller) {
                YTMGlassPresentMusicDownloads(controller);
            }),
            YTMGlassPicker(@"Save Audio To",
                         @"YTMGlass.Preference.Downloads.AudioSaveLocation",
                         @[@"YTMGlass Library", @"Photos", @"Ask", @"Share Sheet"],
                         @[@0, @1, @2, @3], 0, @"", @""),
            YTMGlassPicker(@"Save Videos To",
                         @"YTMGlass.Preference.Downloads.SaveLocation",
                         @[@"YTMGlass Library", @"Photos", @"Ask", @"Share Sheet"],
                         @[@0, @1, @2, @3], 0, @"", @""),
            YTMGlassPickerDetail(@"Video Quality",
                @"Skip the quality list and use the best at or below this.",
                @"YTMGlass.Preference.Downloads.DefaultQuality",
                @[@"Ask", @"Best", @"2160p", @"1440p", @"1080p", @"720p", @"480p", @"360p"],
                @[@0, @(-1), @2160, @1440, @1080, @720, @480, @360], 0),
            YTMGlassPickerDetail(@"Audio Quality", @"Lower quality makes smaller files.",
                @"YTMGlass.Preference.Downloads.AudioQuality",
                @[@"Ask", @"Best", @"Medium", @"Low"], @[@0, @(-1), @1, @2], 0),
            YTMGlassPickerDetail(@"Audio Language",
                @"Skip the language list and use the video's default audio.",
                @"YTMGlass.Preference.Downloads.DefaultAudio",
                @[@"Ask", @"Default Track"], @[@0, @1], 0),
            YTMGlassToggleDetail(@"Start From Beginning",
                               @"Play downloads from the start instead of where you left off.",
                               @"YTMGlass.Preference.Downloads.StartFromBeginning"),
            YTMGlassPickerDetail(@"Download Method",
                @"SABR is the default. Use TV Client or Direct if downloads fail.",
                @"YTMGlass.Preference.Downloads.Method",
                @[@"SABR", @"TV Client", @"Direct"], @[@0, @2, @1], 0),
            YTMGlassActionDetail(@"Import", @"Add audio, video, artwork, or subtitles.", ^(UIViewController *controller) {
                [(YTMGlassOptionsController *)controller chooseImportCategory];
            })
        ]
    ], @[YTMGlassLocalized(@"DOWNLOADS")]);
}
static NSDictionary *YTMGlassMusicMenuDefinition(void) {
    NSArray *items = @[
        @[@"TopButtons", @"Play Next, Save and Share Buttons"],
        @[@"PlayNext", @"Play Next"],
        @[@"SaveToPlaylist", @"Save to Playlist"],
        @[@"Share", @"Share"],
        @[@"StartMix", @"Start Mix"],
        @[@"AddToQueue", @"Add to Queue"],
        @[@"SaveToLibrary", @"Save to Library"],
        @[@"Download", @"Download"],
        @[@"GoToAlbum", @"Go to Album"],
        @[@"GoToArtist", @"Go to Artist"],
        @[@"Credits", @"View Song Credits"],
        @[@"SpeedDial", @"Pin to Speed Dial"],
        @[@"NotInterested", @"Not Interested"],
        @[@"HideArtist", @"Hide Artist Recommendations"],
        @[@"Report", @"Report"]
    ];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSArray *item in items) {
        [rows addObject:YTMGlassToggle([@"Remove " stringByAppendingString:item[1]],
            [NSString stringWithFormat:@"YTMGlass.Preference.Menu.%@Hidden", item[0]], @"", @"")];
    }
    return YTMGlassPageDefinition(@"menus", @"⋯ Menu", @[rows], @[YTMGlassLocalized(@"MENU ITEMS")]);
}

// Music's own caches (images, video, responses), not downloads or settings.
static unsigned long long YTMGlassMusicCacheBytes(void) {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    unsigned long long total = 0;
    NSDirectoryEnumerator *walker = [NSFileManager.defaultManager enumeratorAtURL:[NSURL fileURLWithPath:caches]
        includingPropertiesForKeys:@[NSURLFileSizeKey] options:0 errorHandler:nil];
    for (NSURL *url in walker) {
        NSNumber *size = nil;
        [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        total += size.unsignedLongLongValue;
    }
    return total;
}

static NSString *YTMGlassMusicCacheSizeText(void) {
    return [NSByteCountFormatter stringFromByteCount:(long long)YTMGlassMusicCacheBytes() countStyle:NSByteCountFormatterCountStyleFile];
}

static NSDictionary *YTMGlassWithProvider(NSDictionary *item, YTMGlassInfoProvider provider) {
    NSMutableDictionary *copy = [item mutableCopy];
    copy[@"provider"] = [provider copy];
    return copy;
}

static void YTMGlassClearMusicCache(UIViewController *controller) {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    unsigned long long before = YTMGlassMusicCacheBytes();
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:caches error:nil]) {
        [NSFileManager.defaultManager removeItemAtPath:[caches stringByAppendingPathComponent:name] error:nil];
    }
    unsigned long long freed = before > YTMGlassMusicCacheBytes() ? before - YTMGlassMusicCacheBytes() : 0;
    YTMGlassShowNotice([NSString stringWithFormat:YTMGlassLocalized(@"Cleared %@"),
        [NSByteCountFormatter stringFromByteCount:(long long)freed countStyle:NSByteCountFormatterCountStyleFile]]);
    if ([controller respondsToSelector:@selector(tableView)]) [[controller performSelector:@selector(tableView)] reloadData];
}

// First-launch Quick Setup for YouTube Music: the settings most people change.
static NSDictionary *YTMGlassMusicSetupDefinition(void) {
    return YTMGlassPageDefinition(@"setup", @"Quick Setup", @[
        @[
            YTMGlassToggleDetail(@"Background Play", @"Keep music playing when the app is closed or the screen is locked.",
                               YTMGlassBackgroundPlaybackKey),
            YTMGlassToggleDetail(@"No Ads", @"Removes ads between songs and in feeds.", YTMGlassNoAdsKey),
            YTMGlassToggleDetail(@"Block Premium Prompts", @"Hides upgrade dialogs and Premium banners.",
                               @"YTMGlass.Preference.Ads.PremiumPromosHidden"),
            YTMGlassPickerDetail(@"Downloads", @"Download songs, albums and playlists from Music's Download buttons.",
                               @"YTMGlass.Preference.Downloads.Placement", @[@"Off", @"On"], @[@0, @2], 1),
            YTMGlassToggleDetail(@"SponsorBlock", @"Skip the non-music parts of music videos.", YTMGlassSponsorBlockKey),
            YTMGlassToggleDetail(@"Return YouTube Dislike", @"Show dislike counts from returnyoutubedislike.com.",
                               @"YTMGlass.Preference.ActionBar.ReturnDislike"),
            YTMGlassToggleDetail(@"Speed Button", @"Adds a playback speed button to the top of the player.", YTMGlassSpeedKey),
            YTMGlassToggleDetail(@"Sleep Timer", @"Adds a sleep timer button to the top of the player.", YTMGlassSleepTimerKey),
            YTMGlassToggleDetail(@"Picture in Picture", @"Keep videos playing in a small window when you leave the app.",
                               @"YTMGlass.Preference.Music.PiP"),
            YTMGlassPickerDetail(@"Start Songs In", @"Open every song as audio or as the music video.",
                               @"YTMGlass.Preference.Music.StartMode", @[@"Default", @"Audio", @"Video"], @[@0, @1, @2], 0)
        ]
    ], @[@""]);
}

static NSDictionary *YTMGlassMusicGeneralDefinition(void) {
    NSMutableArray *languageTitles = [NSMutableArray array];
    for (NSString *code in YTMGlassAvailableLanguages()) {
        [languageTitles addObject:[code isEqualToString:@"system"]
            ? @"System" : YTMGlassLanguageDisplayName(code)];
    }
    return YTMGlassPageDefinition(@"general", @"General", @[
        @[
            YTMGlassPickerDetail(@"Language",
                @"Language for YTMGlass menus. System follows your iPhone.",
                YTMGlassLanguageKey, languageTitles, YTMGlassAvailableLanguages(), 0)
        ],
        @[
            YTMGlassToggleDetail(@"Clean Copied Links",
                               @"Removes tracking like si= from links you copy or share.",
                               @"YTMGlass.Preference.Sharing.CleanLinks"),
            YTMGlassToggleDetail(@"Open Links Directly",
                               @"Skips YouTube's redirect page when you open a link from a description or comment.",
                               @"YTMGlass.Preference.Sharing.DirectLinks"),
            YTMGlassWithProvider(YTMGlassActionDetail(@"Clear Cache", @" ", ^(UIViewController *controller) {
                YTMGlassClearMusicCache(controller);
            }), ^NSString *{ return YTMGlassMusicCacheSizeText(); }),
            YTMGlassToggleDetail(@"Update Alerts", @"Checks GitHub once a day for a new YTMGlass version.",
                               @"YTMGlass.Preference.App.UpdateAlerts")
        ]
    ], @[YTMGlassLocalized(@"LANGUAGE"), YTMGlassLocalized(@"SHARING & EXTRAS")]);
}

NSArray<NSDictionary *> *YTMGlassSettingsMenu(void) {
    NSMutableArray *look = [NSMutableArray arrayWithArray:@[
        @{@"id": @"appearance", @"title": @"Appearance", @"detail": @"Theme, OLED, and hidden buttons", @"symbol": @"paintbrush"},
        @{@"id": @"tabs", @"title": @"Tabs", @"detail": @"Hide, reorder, and rename tabs", @"symbol": @"rectangle.bottomthird.inset.filled"},
        @{@"id": @"menus", @"title": @"⋯ Menu", @"detail": @"Remove items from song and album menus", @"symbol": @"ellipsis.circle"}
    ]];
    if (YTMGlassLiquidGlassAvailable()) {
        [look addObject:@{@"id": @"glass", @"title": @"Liquid Glass", @"detail": @"Tab bar, menus, toasts, and player", @"symbol": @"drop"}];
    }
    return @[
        @{@"header": @"MUSIC", @"rows": @[
            @{@"id": @"premium", @"title": @"Playback & Ads", @"detail": @"Background play, no ads, and playback fix", @"symbol": @"music.note"},
            @{@"id": @"musicplayer", @"title": @"Player", @"detail": @"Buttons, gestures, and action bar", @"symbol": @"play.circle"},
            @{@"id": @"musicdownloads", @"title": @"Downloads", @"detail": @"Download songs, albums, and playlists", @"symbol": @"arrow.down.circle"},
            @{@"id": @"sponsorblock", @"title": @"SponsorBlock", @"detail": @"Skip the non-music parts of music videos", @"symbol": @"sponsor"}
        ]},
        @{@"header": @"LOOK & LAYOUT", @"rows": look},
        @{@"header": @"APP", @"rows": @[
            @{@"id": @"general", @"title": @"General", @"detail": @"Language, links, and cache", @"symbol": @"gearshape"},
            @{@"id": @"backup", @"title": @"Backup", @"detail": @"Save or restore settings and downloads", @"symbol": @"externaldrive"},
            @{@"id": @"experiments", @"title": @"Experiments", @"detail": @"Turn YouTube Music's test features on or off", @"symbol": @"flask"}
        ]}
    ];
}

static NSDictionary *YTMGlassDefinitionForPage(NSString *pageID) {
    if ([pageID isEqualToString:@"sponsorblock"]) return YTMGlassSponsorBlockDefinition();
    if ([pageID isEqualToString:@"player"]) return YTMGlassPlayerDefinition();
    if ([pageID isEqualToString:@"quality"]) return YTMGlassQualityDefinition();
    if ([pageID isEqualToString:@"captions"]) return YTMGlassCaptionsDefinition();
    if ([pageID isEqualToString:@"gestures"]) return YTMGlassGestureOptionsDefinition();
    if ([pageID isEqualToString:@"watch"]) return YTMGlassWatchPageDefinition();
    if ([pageID isEqualToString:@"feed"]) return YTMGlassFeedDefinition();
    if ([pageID isEqualToString:@"shorts"]) return YTMGlassShortsOptionsDefinition();
    if ([pageID isEqualToString:@"topbar"]) return YTMGlassTopBarDefinition();
    if ([pageID isEqualToString:@"glass"]) return YTMGlassGlassOptionsDefinition();
    if ([pageID isEqualToString:@"premium"]) return YTMGlassMusicPremiumDefinition();
    if ([pageID isEqualToString:@"musicplayer"]) return YTMGlassMusicPlayerDefinition();
    if ([pageID isEqualToString:@"appearance"]) return YTMGlassMusicAppearanceDefinition();
    if ([pageID isEqualToString:@"musicdownloads"]) return YTMGlassMusicDownloadsDefinition();
    if ([pageID isEqualToString:@"menus"]) return YTMGlassMusicMenuDefinition();
    if ([pageID isEqualToString:@"general"]) return YTMGlassMusicGeneralDefinition();
    if ([pageID isEqualToString:@"downloads"]) return YTMGlassDownloadsDefinition();
    if ([pageID isEqualToString:@"backup"]) return YTMGlassBackupDefinition();
    return nil;
}

UIViewController *YTMGlassMakeSettingsPage(NSString *pageID) {
    if ([pageID isEqualToString:@"tabs"]) return YTMGlassMakeTabBarOptionsController();
    if ([pageID isEqualToString:@"experiments"]) return [YTMGlassExperimentsController new];
    // Only shown on first launch (not listed in settings or search).
    if ([pageID isEqualToString:@"setup"]) {
        YTMGlassOptionsController *setup = YTMGlassPageFromDefinition(YTMGlassMusicSetupDefinition());
        setup.intro = YTMGlassLocalized(@"Most features start off. Turn on what you want.");
        return setup;
    }
    NSDictionary *definition = YTMGlassDefinitionForPage(pageID);
    return definition != nil ? YTMGlassPageFromDefinition(definition) : nil;
}

UIViewController *YTMGlassMakeSponsorBlockController(void) { return YTMGlassMakeSettingsPage(@"sponsorblock"); }
UIViewController *YTMGlassMakePlayerControlsController(void) { return YTMGlassMakeSettingsPage(@"player"); }
UIViewController *YTMGlassMakeOverlayOptionsController(void) { return YTMGlassMakeSettingsPage(@"watch"); }
UIViewController *YTMGlassMakeStreamingOptionsController(void) { return YTMGlassMakeSettingsPage(@"quality"); }
UIViewController *YTMGlassMakeNavigationOptionsController(void) { return YTMGlassMakeSettingsPage(@"topbar"); }
UIViewController *YTMGlassMakeGlassOptionsController(void) { return YTMGlassMakeSettingsPage(@"glass"); }
UIViewController *YTMGlassMakeShortsOptionsController(void) { return YTMGlassMakeSettingsPage(@"shorts"); }
UIViewController *YTMGlassMakeMiscOptionsController(void) { return YTMGlassMakeSettingsPage(@"general"); }
UIViewController *YTMGlassMakeGestureOptionsController(void) { return YTMGlassMakeSettingsPage(@"gestures"); }

NSArray<NSDictionary *> *YTMGlassAllPageDefinitions(void) {
    NSMutableArray *pages = [NSMutableArray array];
    for (NSDictionary *section in YTMGlassSettingsMenu()) {
        for (NSDictionary *row in section[@"rows"]) {
            NSDictionary *definition = YTMGlassDefinitionForPage(row[@"id"]);
            if (definition != nil) [pages addObject:definition];
        }
    }
    return pages;
}

UIViewController *YTMGlassMakeCreditsController(void) {
    UILabel *label = [UILabel new];
    label.text = YTMGlassLocalized(@"YTMGlass\nClean-room implementation\nMIT licensed code\nBuilt by Epic");
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.textColor = UIColor.secondaryLabelColor;
    UIViewController *controller = [UIViewController new];
    controller.title = YTMGlassLocalized(@"Credits");
    controller.view.backgroundColor = YTMGlassSettingsBackground();
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [controller.view addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.centerXAnchor constraintEqualToAnchor:controller.view.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:controller.view.centerYAnchor],
        [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:controller.view.leadingAnchor constant:24.0],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:controller.view.trailingAnchor constant:-24.0]
    ]];
    return controller;
}
