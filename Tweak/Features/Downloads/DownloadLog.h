#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT void YTMGlassDownloadLog(NSString *identifier,
                                         NSString *format, ...)
    NS_FORMAT_FUNCTION(2, 3);
FOUNDATION_EXPORT BOOL YTMGlassDebugLogsEnabled(void);
FOUNDATION_EXPORT void YTMGlassSetDebugLogsEnabled(BOOL enabled);
FOUNDATION_EXPORT void YTMGlassDebugLogWrite(NSString *identifier,
                                           NSString *format, ...)
    NS_FORMAT_FUNCTION(2, 3);
FOUNDATION_EXPORT NSString *YTMGlassDownloadLogContents(void);
FOUNDATION_EXPORT void YTMGlassClearDownloadLog(void);

NS_ASSUME_NONNULL_END

// Debug lines cost nothing while debug logging is off: the check comes first,
// so the message and its arguments are never built.
#define YTMGlassDebugLog(identifier, ...) \
    do { \
        if (YTMGlassDebugLogsEnabled()) YTMGlassDebugLogWrite(identifier, __VA_ARGS__); \
    } while (0)
