#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Where our player buttons sit: in YouTube's top row, in our row under it,
// or next to the fullscreen button. Hidden buttons are the ones switched off.
FOUNDATION_EXPORT NSString *const YTMGlassOverlayZoneTop;
FOUNDATION_EXPORT NSString *const YTMGlassOverlayZoneBelow;
FOUNDATION_EXPORT NSString *const YTMGlassOverlayZoneBottom;
// In fullscreen, after the pill of buttons under the progress bar.
FOUNDATION_EXPORT NSString *const YTMGlassOverlayZoneFullscreen;
// A column down the left edge of the player.
FOUNDATION_EXPORT NSString *const YTMGlassOverlayZoneLeft;
// Rows in the fullscreen bar's ⋯ menu instead of buttons on the player.
FOUNDATION_EXPORT NSString *const YTMGlassOverlayZoneMenu;

// Each entry: id (the overlay configurator id), title, symbol, optional text.
FOUNDATION_EXPORT NSArray<NSDictionary *> *YTMGlassOverlayButtonCatalog(void);

FOUNDATION_EXPORT NSArray<NSString *> *YTMGlassOverlayZones(void);
FOUNDATION_EXPORT NSString *YTMGlassOverlayButtonZone(NSString *identifier);
// Button ids in a zone, left to right, including switched-off ones.
FOUNDATION_EXPORT NSArray<NSString *> *YTMGlassOverlayZoneOrder(NSString *zone);
FOUNDATION_EXPORT void YTMGlassSetOverlayLayout(NSDictionary<NSString *, NSArray<NSString *> *> *_Nullable layout);

FOUNDATION_EXPORT BOOL YTMGlassOverlayButtonEnabled(NSString *identifier);
FOUNDATION_EXPORT void YTMGlassSetOverlayButtonEnabled(NSString *identifier, BOOL enabled);

// YouTube's own top-right buttons (autoplay, cast, captions, gear), left to
// right. Nil order means YouTube's.
FOUNDATION_EXPORT NSArray<NSString *> *YTMGlassNativeTopDefaultOrder(void);
FOUNDATION_EXPORT NSArray<NSString *> *YTMGlassNativeTopOrder(void);
FOUNDATION_EXPORT void YTMGlassSetNativeTopOrder(NSArray<NSString *> *_Nullable order);
FOUNDATION_EXPORT NSDictionary<NSString *, NSString *> *YTMGlassNativeTopIdentifiers(void);
// The saved top row as stored: YouTube's names and YTMGlass's ids, left to right.
FOUNDATION_EXPORT NSArray<NSString *> *YTMGlassTopRowOrder(void);

NS_ASSUME_NONNULL_END
