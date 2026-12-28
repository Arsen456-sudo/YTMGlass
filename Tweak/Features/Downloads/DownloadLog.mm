#import "DownloadLog.h"



static const NSUInteger YTMGlassDownloadLogLimit = 512 * 1024;

static NSURL *YTMGlassDownloadLogURL(void) {
    static NSURL *cached = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSArray<NSNumber *> *candidates = @[@(NSDocumentDirectory),
                                            @(NSApplicationSupportDirectory),
                                            @(NSCachesDirectory)];
        for (NSNumber *candidate in candidates) {
            NSURL *base = [NSFileManager.defaultManager
                URLsForDirectory:(NSSearchPathDirectory)candidate.unsignedIntegerValue
                       inDomains:NSUserDomainMask].firstObject;
            if (base == nil) continue;
            NSURL *directory = [[base URLByAppendingPathComponent:@"YTMGlass" isDirectory:YES]
                URLByAppendingPathComponent:@"Logs" isDirectory:YES];
            NSError *error = nil;
            if (![NSFileManager.defaultManager createDirectoryAtURL:directory
                                       withIntermediateDirectories:YES
                                                        attributes:nil
                                                             error:&error]) {
                continue;
            }
            NSURL *probe = [directory URLByAppendingPathComponent:@"downloads.log"];
            if (![NSFileManager.defaultManager fileExistsAtPath:probe.path] &&
                ![[NSData data] writeToURL:probe atomically:YES]) {
                continue;
            }
            cached = probe;
            break;
        }
        if (cached == nil) {
            cached = [NSURL fileURLWithPath:
                [NSTemporaryDirectory() stringByAppendingPathComponent:@"ytmglass-downloads.log"]];
        }
        [NSUserDefaults.standardUserDefaults setObject:cached.path
                                                forKey:@"YTMGlassLogPath"];
    });
    return cached;
}

static dispatch_queue_t YTMGlassDownloadLogQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.ytmglass.download-log", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static NSString * const YTMGlassDebugLogsKey = @"YTMGlass.Preference.Developer.DebugLogs";

// -1 until read once; the settings toggle is the only thing that changes it.
static _Atomic int YTMGlassDebugLogsState = -1;

BOOL YTMGlassDebugLogsEnabled(void) {
    int state = YTMGlassDebugLogsState;
    if (state < 0) {
        state = [NSUserDefaults.standardUserDefaults boolForKey:YTMGlassDebugLogsKey] ? 1 : 0;
        YTMGlassDebugLogsState = state;
    }
    return state == 1;
}

void YTMGlassSetDebugLogsEnabled(BOOL enabled) {
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:YTMGlassDebugLogsKey];
    YTMGlassDebugLogsState = enabled ? 1 : 0;
}

static void YTMGlassWriteLogLine(NSString *identifier, NSString *message);

void YTMGlassDownloadLog(NSString *identifier, NSString *format, ...) {
    if (format.length == 0) return;
    va_list arguments;
    va_start(arguments, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    YTMGlassWriteLogLine(identifier, message);
}

void YTMGlassDebugLogWrite(NSString *identifier, NSString *format, ...) {
    if (format.length == 0 || !YTMGlassDebugLogsEnabled()) return;
    va_list arguments;
    va_start(arguments, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    YTMGlassWriteLogLine(identifier, message);
}

// Lines are collected on the log queue and written in batches about every
// half second, so logging never waits on the disk. A line that repeats the
// last one within a second is counted instead of written again.
static NSMutableData *YTMGlassLogBuffer;
static BOOL YTMGlassLogFlushScheduled;
static NSString *YTMGlassLastLogLine;
static CFAbsoluteTime YTMGlassLastLogTime;
static NSUInteger YTMGlassLogRepeats;
static const NSUInteger YTMGlassLogBufferLimit = 32 * 1024;

static NSString *YTMGlassLogStamp(CFAbsoluteTime time) {
    static NSDateFormatter *formatter;
    if (formatter == nil) {
        formatter = [NSDateFormatter new];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss '+0000'";
    }
    return [formatter stringFromDate:[NSDate dateWithTimeIntervalSinceReferenceDate:time]];
}

static void YTMGlassBufferLogLine(NSString *line) {
    if (YTMGlassLogBuffer == nil) YTMGlassLogBuffer = [NSMutableData data];
    [YTMGlassLogBuffer appendData:[line dataUsingEncoding:NSUTF8StringEncoding]];
}

static void YTMGlassNoteLogRepeats(void) {
    if (YTMGlassLogRepeats == 0) return;
    YTMGlassBufferLogLine([NSString stringWithFormat:@"%@ [log] last line repeated %lu more times\n",
                         YTMGlassLogStamp(YTMGlassLastLogTime), (unsigned long)YTMGlassLogRepeats]);
    YTMGlassLogRepeats = 0;
}

// Runs on the log queue.
static void YTMGlassFlushLog(void) {
    YTMGlassLogFlushScheduled = NO;
    YTMGlassNoteLogRepeats();
    NSData *bytes = YTMGlassLogBuffer;
    if (bytes.length == 0) return;
    YTMGlassLogBuffer = nil;
    NSURL *URL = YTMGlassDownloadLogURL();
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingToURL:URL error:nil];
    unsigned long long size = 0;
    if (handle == nil ||
        ![handle seekToEndReturningOffset:&size error:nil] ||
        ![handle writeData:bytes error:nil]) {
        [handle closeAndReturnError:nil];
        NSMutableData *data = [([NSData dataWithContentsOfURL:URL] ?: NSData.data) mutableCopy];
        [data appendData:bytes];
        [data writeToURL:URL atomically:YES];
        return;
    }
    [handle closeAndReturnError:nil];
    if (size + bytes.length <= YTMGlassDownloadLogLimit) return;
    NSData *data = [NSData dataWithContentsOfURL:URL];
    NSUInteger keep = YTMGlassDownloadLogLimit * 3 / 4;
    if (data.length > keep) {
        [[data subdataWithRange:NSMakeRange(data.length - keep, keep)] writeToURL:URL atomically:YES];
    }
}

static void YTMGlassWriteLogLine(NSString *identifier, NSString *message) {
    CFAbsoluteTime time = CFAbsoluteTimeGetCurrent();
    if (message.length > 4096) message = [message substringToIndex:4096];
    dispatch_async(YTMGlassDownloadLogQueue(), ^{
        NSString *body = [NSString stringWithFormat:@"[%@] %@",
                          identifier.length == 0 ? @"download" : identifier, message];
        if (YTMGlassLastLogLine != nil && [body isEqualToString:YTMGlassLastLogLine] &&
            time - YTMGlassLastLogTime < 1.0) {
            YTMGlassLogRepeats++;
            YTMGlassLastLogTime = time;
            return;
        }
        YTMGlassNoteLogRepeats();
        YTMGlassLastLogLine = body;
        YTMGlassLastLogTime = time;
        YTMGlassBufferLogLine([NSString stringWithFormat:@"%@ %@\n", YTMGlassLogStamp(time), body]);
        if (YTMGlassLogBuffer.length >= YTMGlassLogBufferLimit) {
            YTMGlassFlushLog();
        } else if (!YTMGlassLogFlushScheduled) {
            YTMGlassLogFlushScheduled = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                           YTMGlassDownloadLogQueue(), ^{ YTMGlassFlushLog(); });
        }
    });
}

NSString *YTMGlassDownloadLogContents(void) {
    __block NSString *contents = @"No download activity yet.";
    dispatch_sync(YTMGlassDownloadLogQueue(), ^{
        YTMGlassFlushLog();
        NSString *value = [NSString stringWithContentsOfURL:YTMGlassDownloadLogURL()
            encoding:NSUTF8StringEncoding error:nil];
        if (value.length != 0) contents = value;
    });
    return contents;
}

void YTMGlassClearDownloadLog(void) {
    dispatch_sync(YTMGlassDownloadLogQueue(), ^{
        YTMGlassLogBuffer = nil;
        YTMGlassLogRepeats = 0;
        YTMGlassLastLogLine = nil;
        [NSFileManager.defaultManager removeItemAtURL:YTMGlassDownloadLogURL() error:nil];
    });
}
