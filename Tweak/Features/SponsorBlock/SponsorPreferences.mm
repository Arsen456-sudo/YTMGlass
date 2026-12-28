#import "SponsorPreferences.h"
#import "../../Runtime/Preferences.h"
#import "../../Runtime/Localization.h"

NSArray<NSDictionary<NSString *, NSString *> *> *YTMGlassSponsorCategoryDefinitions(void) {
    static NSArray *definitions;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        definitions = @[
            @{@"id": @"sponsor", @"title": YTMGlassLocalized(@"Sponsor"), @"color": @"#00D400"},
            @{@"id": @"selfpromo", @"title": YTMGlassLocalized(@"Self Promotion"), @"color": @"#FFFF00"},
            @{@"id": @"interaction", @"title": YTMGlassLocalized(@"Interaction Reminder"), @"color": @"#CC00FF"},
            @{@"id": @"intro", @"title": YTMGlassLocalized(@"Intermission / Intro"), @"color": @"#00FFFF"},
            @{@"id": @"outro", @"title": YTMGlassLocalized(@"Endcards / Credits"), @"color": @"#0202ED"},
            @{@"id": @"preview", @"title": YTMGlassLocalized(@"Preview / Recap"), @"color": @"#008FD6"},
            @{@"id": @"music_offtopic", @"title": YTMGlassLocalized(@"Non-Music Section"), @"color": @"#FF9900"},
            @{@"id": @"filler", @"title": YTMGlassLocalized(@"Filler"), @"color": @"#7300FF"},
            @{@"id": @"poi_highlight", @"title": YTMGlassLocalized(@"Highlight"), @"color": @"#FF1684"}
        ];
    });
    return definitions;
}

NSString *YTMGlassSponsorBehaviorKey(NSString *category) {
    return [@"YTMGlass.Preference.SponsorBlock.Behavior."
        stringByAppendingString:category ?: @""];
}

NSString *YTMGlassSponsorColorKey(NSString *category) {
    return [@"YTMGlass.Preference.SponsorBlock.Color."
        stringByAppendingString:category ?: @""];
}

static NSDictionary<NSString *, NSString *> *YTMGlassSponsorDefinition(NSString *category) {
    for (NSDictionary *definition in YTMGlassSponsorCategoryDefinitions()) {
        if ([definition[@"id"] isEqualToString:category]) return definition;
    }
    return nil;
}

NSInteger YTMGlassSponsorCategoryBehavior(NSString *category) {
    id stored = YTMGlassPreferenceObject(YTMGlassSponsorBehaviorKey(category));
    if ([stored respondsToSelector:@selector(integerValue)]) {
        return MAX(0, MIN([stored integerValue], 3));
    }
    if ([category isEqualToString:@"sponsor"]) {
        id legacy = YTMGlassPreferenceObject(@"YTMGlass.Preference.SponsorBlock.Mode");
        return [legacy respondsToSelector:@selector(integerValue)] &&
            [legacy integerValue] == 1 ? 1 : 0;
    }
    // In Music, skipping the talking and skits in music videos is the point.
    if ([category isEqualToString:@"music_offtopic"]) return 0;
    return 2;
}

NSArray<NSString *> *YTMGlassSponsorEnabledCategories(void) {
    NSMutableArray *categories = [NSMutableArray array];
    for (NSDictionary *definition in YTMGlassSponsorCategoryDefinitions()) {
        NSString *category = definition[@"id"];
        if (YTMGlassSponsorCategoryBehavior(category) != 2) {
            [categories addObject:category];
        }
    }
    return categories;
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

UIColor *YTMGlassSponsorCategoryColor(NSString *category) {
    NSDictionary *definition = YTMGlassSponsorDefinition(category);
    NSString *stored = YTMGlassPreferenceObject(YTMGlassSponsorColorKey(category));
    NSString *hex = [stored isKindOfClass:NSString.class] && stored.length != 0
        ? stored : definition[@"color"];
    return YTMGlassColorFromHex(hex);
}

NSInteger YTMGlassSponsorNotificationMode(void) {
    id stored = YTMGlassPreferenceObject(@"YTMGlass.Preference.SponsorBlock.NotificationMode");
    return [stored respondsToSelector:@selector(integerValue)]
        ? MAX(0, MIN([stored integerValue], 2)) : 0;
}

static NSTimeInterval YTMGlassSponsorDuration(NSString *key) {
    id stored = YTMGlassPreferenceObject(key);
    double value = [stored respondsToSelector:@selector(doubleValue)]
        ? [stored doubleValue] : 4.0;
    return MAX(1.0, MIN(value, 10.0));
}

NSTimeInterval YTMGlassSponsorSkipAlertDuration(void) {
    return YTMGlassSponsorDuration(@"YTMGlass.Preference.SponsorBlock.SkipAlertSeconds");
}

NSTimeInterval YTMGlassSponsorUnskipAlertDuration(void) {
    return YTMGlassSponsorDuration(@"YTMGlass.Preference.SponsorBlock.UnskipAlertSeconds");
}

NSTimeInterval YTMGlassSponsorMinimumSegmentLength(void) {
    id stored = YTMGlassPreferenceObject(@"YTMGlass.Preference.SponsorBlock.MinimumSeconds");
    double value = [stored respondsToSelector:@selector(doubleValue)]
        ? [stored doubleValue] : 0.0;
    return MAX(0.0, MIN(value, 20.0));
}
