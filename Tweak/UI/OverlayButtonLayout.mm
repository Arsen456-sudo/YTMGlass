#import "OverlayButtonLayout.h"
#import "../Runtime/Preferences.h"

NSString *const YTMGlassOverlayZoneTop = @"top";
NSString *const YTMGlassOverlayZoneBelow = @"below";
NSString *const YTMGlassOverlayZoneBottom = @"bottom";
NSString *const YTMGlassOverlayZoneFullscreen = @"fullscreen";
NSString *const YTMGlassOverlayZoneLeft = @"left";
NSString *const YTMGlassOverlayZoneMenu = @"menu";

static NSString *const YTMGlassOverlayLayoutKey = @"YTMGlass.Preference.Player.ButtonLayout";
static NSString *const YTMGlassDownloadPlacementKey = @"YTMGlass.Preference.Downloads.Placement";

NSArray<NSDictionary *> *YTMGlassOverlayButtonCatalog(void) {
    return @[
        @{@"id": @"loop", @"title": @"Loop", @"symbol": @"repeat", @"key": YTMGlassLoopKey},
        @{@"id": @"quality", @"title": @"Quality", @"symbol": @"slider.horizontal.3", @"text": @"720p",
          @"key": @"YTMGlass.Preference.Player.QualityButton"},
        @{@"id": @"speed", @"title": @"Speed", @"symbol": @"speedometer", @"key": YTMGlassSpeedKey},
        @{@"id": @"sponsorblock", @"title": @"SponsorBlock", @"symbol": @"shield.lefthalf.filled",
          @"key": @"YTMGlass.Preference.SponsorBlock.OverlayButton"},
        @{@"id": @"sleeptimer", @"title": @"Sleep Timer", @"symbol": @"moon.zzz", @"key": YTMGlassSleepTimerKey},
        @{@"id": @"pip", @"title": @"Picture in Picture", @"symbol": @"pip", @"key": YTMGlassPiPKey},
        @{@"id": @"transcript", @"title": @"Transcript", @"symbol": @"doc.plaintext",
          @"key": @"YTMGlass.Preference.Playback.Transcript"},
        @{@"id": @"downloads", @"title": @"Download", @"symbol": @"arrow.down.circle"}
    ];
}

NSArray<NSString *> *YTMGlassOverlayZones(void) {
    return @[YTMGlassOverlayZoneTop, YTMGlassOverlayZoneBelow, YTMGlassOverlayZoneBottom, YTMGlassOverlayZoneFullscreen,
             YTMGlassOverlayZoneLeft, YTMGlassOverlayZoneMenu];
}

// Saved layout with every catalog button in exactly one zone; new or
// unknown buttons go in the row under YouTube's, like before.
static NSDictionary<NSString *, NSArray<NSString *> *> *YTMGlassOverlayLayout(void) {
    static NSDictionary *cachedStored;
    static NSDictionary *cachedLayout;
    id stored = YTMGlassPreferenceObject(YTMGlassOverlayLayoutKey);
    if (![stored isKindOfClass:NSDictionary.class]) stored = @{};
    if (cachedLayout != nil && [cachedStored isEqualToDictionary:stored]) return cachedLayout;

    NSMutableSet<NSString *> *known = [NSMutableSet set];
    for (NSDictionary *button in YTMGlassOverlayButtonCatalog()) [known addObject:button[@"id"]];
    NSMutableSet<NSString *> *placed = [NSMutableSet set];
    NSMutableDictionary *layout = [NSMutableDictionary dictionary];
    for (NSString *zone in YTMGlassOverlayZones()) {
        NSMutableArray *ids = [NSMutableArray array];
        id list = stored[zone];
        for (id identifier in [list isKindOfClass:NSArray.class] ? list : @[]) {
            if (![identifier isKindOfClass:NSString.class] || ![known containsObject:identifier] ||
                [placed containsObject:identifier]) continue;
            [ids addObject:identifier];
            [placed addObject:identifier];
        }
        layout[zone] = ids;
    }
    for (NSDictionary *button in YTMGlassOverlayButtonCatalog()) {
        if (![placed containsObject:button[@"id"]]) [layout[YTMGlassOverlayZoneBelow] addObject:button[@"id"]];
    }
    cachedStored = [stored copy];
    cachedLayout = [layout copy];
    return cachedLayout;
}

NSString *YTMGlassOverlayButtonZone(NSString *identifier) {
    NSDictionary *layout = YTMGlassOverlayLayout();
    for (NSString *zone in YTMGlassOverlayZones()) {
        if ([layout[zone] containsObject:identifier]) return zone;
    }
    return YTMGlassOverlayZoneBelow;
}

NSArray<NSString *> *YTMGlassOverlayZoneOrder(NSString *zone) {
    return YTMGlassOverlayLayout()[zone] ?: @[];
}

void YTMGlassSetOverlayLayout(NSDictionary<NSString *, NSArray<NSString *> *> *layout) {
    YTMGlassSetPreferenceObject(YTMGlassOverlayLayoutKey, layout.count != 0 ? layout : nil);
}

static NSString *YTMGlassOverlayButtonKey(NSString *identifier) {
    for (NSDictionary *button in YTMGlassOverlayButtonCatalog()) {
        if ([button[@"id"] isEqualToString:identifier]) return button[@"key"];
    }
    return nil;
}

// The download button's placement also covers YouTube's own download button.
BOOL YTMGlassOverlayButtonEnabled(NSString *identifier) {
    if ([identifier isEqualToString:@"downloads"]) {
        const NSInteger placement = YTMGlassDownloadPlacement();
        return placement == 1 || placement == 3;
    }
    NSString *key = YTMGlassOverlayButtonKey(identifier);
    return key != nil && [NSUserDefaults.standardUserDefaults boolForKey:key];
}

void YTMGlassSetOverlayButtonEnabled(NSString *identifier, BOOL enabled) {
    if (YTMGlassOverlayButtonEnabled(identifier) == enabled) return;
    if ([identifier isEqualToString:@"downloads"]) {
        // hiding our button keeps downloads on through YouTube's button
        const NSInteger placement = YTMGlassDownloadPlacement();
        YTMGlassSetPreferenceObject(YTMGlassDownloadPlacementKey,
                                  @(enabled ? (placement == 2 ? 3 : 1) : 2));
        return;
    }
    NSString *key = YTMGlassOverlayButtonKey(identifier);
    if (key != nil) YTMGlassSetPreference(key, enabled);
}

static NSString *const YTMGlassNativeTopOrderKey = @"YTMGlass.Preference.Player.TopOrder";

NSArray<NSString *> *YTMGlassNativeTopDefaultOrder(void) {
    return @[@"autoplay", @"cast", @"captions", @"gear"];
}

NSDictionary<NSString *, NSString *> *YTMGlassNativeTopIdentifiers(void) {
    return @{@"autoplay": @"id.autoplay.toggle.button", @"cast": @"id.mdx.playbackroute.button",
             @"captions": @"id.player.watch.captions.button", @"gear": @"id.player.overflow.button"};
}

NSArray<NSString *> *YTMGlassNativeTopOrder(void) {
    NSMutableArray *order = [NSMutableArray array];
    id stored = YTMGlassPreferenceObject(YTMGlassNativeTopOrderKey);
    for (id name in [stored isKindOfClass:NSArray.class] ? stored : @[]) {
        if ([YTMGlassNativeTopDefaultOrder() containsObject:name] && ![order containsObject:name]) [order addObject:name];
    }
    for (NSString *name in YTMGlassNativeTopDefaultOrder()) {
        if (![order containsObject:name]) [order addObject:name];
    }
    return order;
}

NSArray<NSString *> *YTMGlassTopRowOrder(void) {
    NSMutableArray *order = [NSMutableArray array];
    id stored = YTMGlassPreferenceObject(YTMGlassNativeTopOrderKey);
    for (id name in [stored isKindOfClass:NSArray.class] ? stored : @[]) {
        if ([name isKindOfClass:NSString.class] && ![order containsObject:name]) [order addObject:name];
    }
    return order;
}

void YTMGlassSetNativeTopOrder(NSArray<NSString *> *order) {
    const BOOL standard = order == nil || [order isEqualToArray:YTMGlassNativeTopDefaultOrder()];
    YTMGlassSetPreferenceObject(YTMGlassNativeTopOrderKey, standard ? nil : [order copy]);
}
