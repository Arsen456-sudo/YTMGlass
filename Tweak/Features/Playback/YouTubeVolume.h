#import <Foundation/Foundation.h>

// YouTube Music's own volume, 1.0 = 100%. Doesn't touch the phone's volume.
double YTMGlassYouTubeVolume(void);
double YTMGlassYouTubeVolumeMax(void);
void YTMGlassSetYouTubeVolume(double level);
void YTMGlassInstallYouTubeVolumeHooks(void);
BOOL YTMGlassVolumeBoostOn(void);
