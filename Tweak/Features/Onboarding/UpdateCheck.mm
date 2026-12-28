#import "../../YTMGlass.h"
#import "../../Runtime/Localization.h"
#import "../../Runtime/Preferences.h"
#import "../../UI/Notice.h"
#import "../Downloads/DownloadLog.h"

#import <UIKit/UIKit.h>

// Update Alerts: once a day, ask GitHub which release is the latest and say so
// when it's newer than this build. github.com/<repo>/releases/latest redirects
// to the newest tag, which avoids the API and its 60 requests an hour limit.

static NSString * const YTMGlassUpdateAlertsKey = @"YTMGlass.Preference.App.UpdateAlerts";
static NSString * const YTMGlassUpdateLastCheckKey = @"YTMGlass.State.UpdateLastCheck";
static NSString * const YTMGlassUpdateShownVersionKey = @"YTMGlass.State.UpdateShownVersion";
static NSString * const YTMGlassLatestReleaseURL = @"https://github.com/Arsen456-sudo/YTMGlass/releases/latest";
static const NSTimeInterval YTMGlassUpdateCheckInterval = 24.0 * 60.0 * 60.0;

static BOOL YTMGlassUpdateCheckRunning;

static void YTMGlassShowUpdateAlert(NSString *latest, NSURL *page, NSInteger attempt) {
    NSString *title = YTMGlassLocalized(@"Update Available");
    NSString *message = [NSString stringWithFormat:YTMGlassLocalized(@"YTMGlass %@ is out. You have %@."),
                         latest, YTMGlassVersion];
    BOOL shown = YTMGlassShowYouTubeConfirmation(title, message, YTMGlassLocalized(@"View"), ^{
        [UIApplication.sharedApplication openURL:page options:@{} completionHandler:nil];
    });
    if (shown) {
        [NSUserDefaults.standardUserDefaults setObject:latest forKey:YTMGlassUpdateShownVersionKey];
        YTMGlassDebugLog(@"update", @"showed alert for %@", latest);
        return;
    }
    // YouTube's dialog isn't ready yet right after launch; try a few more times.
    if (attempt >= 5) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        YTMGlassShowUpdateAlert(latest, page, attempt + 1);
    });
}

static void YTMGlassCheckForUpdate(void) {
    if (!YTMGlassMasterEnabled() || !YTMGlassFeatureEnabled(YTMGlassUpdateAlertsKey) || YTMGlassUpdateCheckRunning) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSDate *last = [defaults objectForKey:YTMGlassUpdateLastCheckKey];
    if ([last isKindOfClass:NSDate.class] && -last.timeIntervalSinceNow < YTMGlassUpdateCheckInterval) return;
    YTMGlassUpdateCheckRunning = YES;

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:YTMGlassLatestReleaseURL]];
    request.HTTPMethod = @"HEAD";
    request.timeoutInterval = 15.0;
    [[NSURLSession.sharedSession dataTaskWithRequest:request
                                   completionHandler:^(__unused NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            YTMGlassUpdateCheckRunning = NO;
            // The redirect lands on .../releases/tag/v1.2.3.
            NSURL *page = response.URL;
            NSString *tag = page.lastPathComponent;
            if (error != nil || ![page.path containsString:@"/releases/tag/"] || tag.length == 0) {
                YTMGlassDebugLog(@"update", @"check failed: %@", error.localizedDescription ?: page.absoluteString);
                return;
            }
            [defaults setObject:NSDate.date forKey:YTMGlassUpdateLastCheckKey];
            NSString *latest = [tag hasPrefix:@"v"] ? [tag substringFromIndex:1] : tag;
            BOOL newer = [latest compare:YTMGlassVersion options:NSNumericSearch] == NSOrderedDescending;
            BOOL alreadyShown = [[defaults stringForKey:YTMGlassUpdateShownVersionKey] isEqualToString:latest];
            YTMGlassDebugLog(@"update", @"latest=%@ current=%@ newer=%d shown=%d", latest, YTMGlassVersion, newer, alreadyShown);
            if (newer && !alreadyShown) YTMGlassShowUpdateAlert(latest, page, 0);
        });
    }] resume];
}

void YTMGlassInstallUpdateCheck(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
            // Give the home screen a moment before any alert.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ YTMGlassCheckForUpdate(); });
        }];
    });
}
