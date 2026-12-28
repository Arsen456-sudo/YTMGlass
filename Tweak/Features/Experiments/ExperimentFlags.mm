#import "ExperimentFlags.h"
#import "../../Runtime/Hooking.h"
#import "../../Runtime/Preferences.h"
#import "../Downloads/DownloadLog.h"

#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>

// Experiment flags: YouTube Music reads its A/B tests through BOOL getters
// on three config objects. A flag the user changed gets a getter that returns
// their value; everything else is left alone. Flags YTMGlass already hooks are
// locked so an override can't undo a YTMGlass feature.

static NSString *const YTMGlassExperimentOverridesKey = @"YTMGlass.Preference.Experiments.Overrides";
static NSString *const YTMGlassExperimentPausedKey = @"YTMGlass.Experiments.Paused";
static NSString *const YTMGlassExperimentPendingKey = @"YTMGlass.Experiments.PendingLaunches";

static NSArray<NSString *> *YTMGlassExperimentClasses(void) {
    return @[@"YTColdConfig", @"YTHotConfig", @"YTGlobalConfig"];
}

// Getters YouTube had before an override replaced them, keyed like the flags.
static NSMutableDictionary<NSString *, NSValue *> *YTMGlassExperimentOriginals;

// The live config objects, caught as YouTube makes them, to read its values.
static __weak id YTMGlassExperimentInstances[3];
static IMP YTMGlassExperimentAllocOriginals[3];

#define YTMGlass_CONFIG_ALLOC(index) \
    static id YTMGlassConfigAlloc##index(id cls, SEL selector, struct _NSZone *zone) { \
        id object = ((id (*)(id, SEL, struct _NSZone *))YTMGlassExperimentAllocOriginals[index])(cls, selector, zone); \
        if (object != nil && [cls isEqual:NSClassFromString(YTMGlassExperimentClasses()[index])]) { \
            YTMGlassExperimentInstances[index] = object; \
        } \
        return object; \
    }
YTMGlass_CONFIG_ALLOC(0)
YTMGlass_CONFIG_ALLOC(1)
YTMGlass_CONFIG_ALLOC(2)

static BOOL YTMGlassIsOwnCode(IMP imp) {
    static const void *ownBase;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Dl_info info;
        if (dladdr((const void *)&YTMGlassInstallExperimentHooks, &info) != 0) ownBase = info.dli_fbase;
    });
    Dl_info info;
    return imp != NULL && ownBase != NULL && dladdr((const void *)imp, &info) != 0 && info.dli_fbase == ownBase;
}

static BOOL YTMGlassIsFlagMethod(Method method) {
    if (method_getNumberOfArguments(method) != 2) return NO;
    char type[8] = {0};
    method_getReturnType(method, type, sizeof(type));
    return type[0] == 'B' || type[0] == 'c';
}

static NSString *YTMGlassExperimentKey(NSString *className, NSString *name) {
    return [NSString stringWithFormat:@"%@.%@", className, name];
}

static BOOL YTMGlassSplitKey(NSString *key, Class *cls, SEL *selector, NSUInteger *index) {
    NSRange dot = [key rangeOfString:@"."];
    if (dot.location == NSNotFound) return NO;
    NSString *className = [key substringToIndex:dot.location];
    NSUInteger position = [YTMGlassExperimentClasses() indexOfObject:className];
    Class found = NSClassFromString(className);
    if (position == NSNotFound || found == Nil) return NO;
    if (cls) *cls = found;
    if (selector) *selector = NSSelectorFromString([key substringFromIndex:dot.location + 1]);
    if (index) *index = position;
    return YES;
}

NSDictionary<NSString *, NSNumber *> *YTMGlassExperimentOverrides(void) {
    id stored = YTMGlassPreferenceObject(YTMGlassExperimentOverridesKey);
    return [stored isKindOfClass:NSDictionary.class] ? stored : @{};
}

void YTMGlassSetExperimentOverride(NSString *key, NSNumber *value) {
    if (key.length == 0) return;
    NSMutableDictionary *overrides = [YTMGlassExperimentOverrides() mutableCopy];
    overrides[key] = value != nil ? @(value.boolValue) : nil;
    YTMGlassSetPreferenceObject(YTMGlassExperimentOverridesKey, overrides.count ? overrides : nil);
}

void YTMGlassResetExperimentOverrides(void) {
    YTMGlassSetPreferenceObject(YTMGlassExperimentOverridesKey, nil);
}

BOOL YTMGlassExperimentsPaused(void) {
    return [NSUserDefaults.standardUserDefaults boolForKey:YTMGlassExperimentPausedKey];
}

void YTMGlassResumeExperiments(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:YTMGlassExperimentPausedKey];
    [defaults removeObjectForKey:YTMGlassExperimentPendingKey];
}

NSArray<NSDictionary *> *YTMGlassExperimentFlags(void) {
    static NSArray *cached;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableArray *flags = [NSMutableArray array];
        NSArray *sources = @[@"Cold", @"Hot", @"Global"];
        [YTMGlassExperimentClasses() enumerateObjectsUsingBlock:^(NSString *className, NSUInteger index, BOOL *stop) {
            (void)stop;
            Class top = NSClassFromString(className);
            NSMutableSet *seen = [NSMutableSet set];
            for (Class cls = top; cls != Nil && cls != NSObject.class; cls = class_getSuperclass(cls)) {
                unsigned int count = 0;
                Method *methods = class_copyMethodList(cls, &count);
                for (unsigned int i = 0; i < count; i++) {
                    if (!YTMGlassIsFlagMethod(methods[i])) continue;
                    NSString *name = NSStringFromSelector(method_getName(methods[i]));
                    if ([name hasPrefix:@"_"] || [name hasPrefix:@"."] || [seen containsObject:name]) continue;
                    [seen addObject:name];
                    [flags addObject:@{@"key": YTMGlassExperimentKey(className, name), @"name": name,
                                       @"source": sources[index]}];
                }
                free(methods);
            }
        }];
        [flags sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"name"] caseInsensitiveCompare:b[@"name"]];
        }];
        cached = [flags copy];
    });
    // Locked is worked out each time: YTMGlass installs some hooks late.
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:cached.count];
    for (NSDictionary *flag in cached) {
        Class cls = Nil;
        SEL selector = NULL;
        YTMGlassSplitKey(flag[@"key"], &cls, &selector, NULL);
        BOOL overridden = YTMGlassExperimentOriginals[flag[@"key"]] != nil;
        BOOL locked = !overridden && YTMGlassIsOwnCode(class_getMethodImplementation(cls, selector));
        NSMutableDictionary *entry = [flag mutableCopy];
        entry[@"locked"] = @(locked);
        [result addObject:entry];
    }
    return result;
}

NSNumber *YTMGlassExperimentYouTubeValue(NSString *key) {
    Class cls = Nil;
    SEL selector = NULL;
    NSUInteger index = 0;
    if (!YTMGlassSplitKey(key, &cls, &selector, &index)) return nil;
    id instance = YTMGlassExperimentInstances[index];
    if (instance == nil) return nil;
    IMP imp = (IMP)YTMGlassExperimentOriginals[key].pointerValue ?: class_getMethodImplementation(cls, selector);
    if (imp == NULL) return nil;
    @try {
        return @(((BOOL (*)(id, SEL))imp)(instance, selector));
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static void YTMGlassInstallOverride(NSString *key, BOOL value) {
    Class cls = Nil;
    SEL selector = NULL;
    if (!YTMGlassSplitKey(key, &cls, &selector, NULL)) return;
    Method method = class_getInstanceMethod(cls, selector);
    if (method == NULL || !YTMGlassIsFlagMethod(method)) return;
    // YTMGlass already uses this flag; leave it to that feature.
    if (YTMGlassIsOwnCode(method_getImplementation(method))) {
        YTMGlassDownloadLog(@"experiments", @"skipped %@: used by YTMGlass", key);
        return;
    }
    char type[8] = {0};
    method_getReturnType(method, type, sizeof(type));
    IMP replacement = type[0] == 'B'
        ? imp_implementationWithBlock(^BOOL(__unused id receiver) { return value; })
        : imp_implementationWithBlock(^signed char(__unused id receiver) { return value ? 1 : 0; });
    IMP original = NULL;
    if (YTMGlassInstallInstanceHook(NSStringFromClass(cls), NSStringFromSelector(selector), replacement, &original) &&
        original != NULL) {
        YTMGlassExperimentOriginals[key] = [NSValue valueWithPointer:(const void *)original];
    }
}

void YTMGlassInstallExperimentHooks(void) {
    YTMGlassExperimentOriginals = [NSMutableDictionary dictionary];
    IMP allocs[3] = {(IMP)YTMGlassConfigAlloc0, (IMP)YTMGlassConfigAlloc1, (IMP)YTMGlassConfigAlloc2};
    NSArray<NSString *> *classes = YTMGlassExperimentClasses();
    for (NSUInteger index = 0; index < classes.count; index++) {
        YTMGlassInstallClassHook(classes[index], @"allocWithZone:", allocs[index], &YTMGlassExperimentAllocOriginals[index]);
    }

    NSDictionary *overrides = YTMGlassExperimentOverrides();
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (overrides.count == 0) {
        [defaults removeObjectForKey:YTMGlassExperimentPendingKey];
        return;
    }
    if (YTMGlassExperimentsPaused()) {
        YTMGlassDownloadLog(@"experiments", @"paused, %lu overrides not applied", (unsigned long)overrides.count);
        return;
    }
    // Two launches in a row that never got going: an override may be the
    // cause, so they stay off until the user turns them back on.
    NSInteger pending = [defaults integerForKey:YTMGlassExperimentPendingKey];
    if (pending >= 2) {
        [defaults setBool:YES forKey:YTMGlassExperimentPausedKey];
        [defaults removeObjectForKey:YTMGlassExperimentPendingKey];
        YTMGlassDownloadLog(@"experiments", @"paused after %ld failed launches", (long)pending);
        return;
    }
    [defaults setInteger:pending + 1 forKey:YTMGlassExperimentPendingKey];
    [overrides enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSNumber *value, BOOL *stop) {
        (void)stop;
        if ([key isKindOfClass:NSString.class] && [value respondsToSelector:@selector(boolValue)]) {
            YTMGlassInstallOverride(key, value.boolValue);
        }
    }];
    YTMGlassDownloadLog(@"experiments", @"applied %lu of %lu overrides",
                      (unsigned long)YTMGlassExperimentOriginals.count, (unsigned long)overrides.count);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [NSUserDefaults.standardUserDefaults removeObjectForKey:YTMGlassExperimentPendingKey];
    });
}
