#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSArray<NSDictionary<NSString *, NSString *> *> *YTMGlassSponsorCategoryDefinitions(void);
FOUNDATION_EXPORT NSString *YTMGlassSponsorBehaviorKey(NSString *category);
FOUNDATION_EXPORT NSString *YTMGlassSponsorColorKey(NSString *category);
FOUNDATION_EXPORT NSInteger YTMGlassSponsorCategoryBehavior(NSString *category);
FOUNDATION_EXPORT NSArray<NSString *> *YTMGlassSponsorEnabledCategories(void);
FOUNDATION_EXPORT UIColor *YTMGlassSponsorCategoryColor(NSString *category);
FOUNDATION_EXPORT NSInteger YTMGlassSponsorNotificationMode(void);
FOUNDATION_EXPORT NSTimeInterval YTMGlassSponsorSkipAlertDuration(void);
FOUNDATION_EXPORT NSTimeInterval YTMGlassSponsorUnskipAlertDuration(void);
FOUNDATION_EXPORT NSTimeInterval YTMGlassSponsorMinimumSegmentLength(void);

NS_ASSUME_NONNULL_END
