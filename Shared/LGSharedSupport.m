#import "LGPreferenceStorage.h"
#import "LGSharedSupport.h"
#import "LGHostRegistry.h"
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdlib.h>
#import <sys/sysctl.h>
#import <unistd.h>
#import <fcntl.h>
#import <sys/file.h>
#import <errno.h>

BOOL LGViewIsCarPlay(UIView *view) {
    if (!view) return NO;
    if (view.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomCarPlay) return YES;
    UIWindow *window = view.window;
    if (window) {
        if (window.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomCarPlay) return YES;
        if (window.screen.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomCarPlay) return YES;
        NSString *windowClass = NSStringFromClass(window.class);
        if ([windowClass containsString:@"CarPlay"] || [windowClass hasPrefix:@"CP"]) return YES;
        if (@available(iOS 13.0, *)) {
            UIScene *scene = window.windowScene;
            if ([scene.session.role containsString:@"CarPlay"] ||
                [NSStringFromClass(scene.class) containsString:@"CarPlay"]) return YES;
        }
    }
    return NO;
}

BOOL LGViewIsRTL(UIView *view) {
    if (@available(iOS 9.0, *)) {
        if (view && view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft)
            return YES;
        if ([UIView userInterfaceLayoutDirectionForSemanticContentAttribute:
                view ? view.semanticContentAttribute : UISemanticContentAttributeUnspecified] == UIUserInterfaceLayoutDirectionRightToLeft)
            return YES;
    }
    return UIApplication.sharedApplication.userInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

BOOL LGViewIsInLiquidAssPrefs(UIView *view) {
    for (UIResponder *responder = view; responder; responder = responder.nextResponder) {
        if (![responder isKindOfClass:UIViewController.class]) continue;
        NSBundle *bundle = [NSBundle bundleForClass:responder.class];
        if ([bundle.bundleIdentifier isEqualToString:@"dylv.liquidassprefs"] ||
            [NSStringFromClass(responder.class) hasPrefix:@"LG"]) return YES;
    }
    return NO;
}

BOOL LGColorLooksTooDarkForAccent(UIColor *color) {
    if (!color) return YES;
    CGFloat red = 0.0, green = 0.0, blue = 0.0, alpha = 0.0;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha]) {
        CGFloat white = 0.0;
        if (![color getWhite:&white alpha:&alpha]) return NO;
        red = green = blue = white;
    }
    return alpha > 0.01 && red < 0.12 && green < 0.12 && blue < 0.12;
}

UIColor *LGColorFromRGBAHex(NSString *hex) {
    float components[4];
    if (![hex isKindOfClass:NSString.class] || !LGDecodeRGBAHex(hex.UTF8String, components)) return nil;
    return [UIColor colorWithRed:components[0] green:components[1]
                            blue:components[2] alpha:components[3]];
}

BOOL LGPerformPreferencesTransaction(BOOL (^operation)(NSError **error), NSError **error) {
    if (error) *error = nil;
    NSString *path = [[LGPreferencesPath() stringByDeletingPathExtension] stringByAppendingPathExtension:@"lock"];
#if TARGET_OS_SIMULATOR
    if (![NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
        withIntermediateDirectories:YES attributes:nil error:error]) return NO;
#endif
    int descriptor = open(path.fileSystemRepresentation, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (descriptor < 0) {
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
        return NO;
    }
    int status;
    do { status = flock(descriptor, LOCK_EX); } while (status < 0 && errno == EINTR);
    if (status < 0) {
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
        close(descriptor);
        return NO;
    }
    @try {
#if !TARGET_OS_SIMULATOR
        if (!CFPreferencesAppSynchronize((__bridge CFStringRef)LGPrefsDomain)) {
            if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain
                code:NSFileReadUnknownError userInfo:nil];
            return NO;
        }
#endif
        return operation(error);
    } @catch (NSException *exception) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPropertyListWriteInvalidError
            userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"Invalid preferences"}];
        return NO;
    } @finally {
        flock(descriptor, LOCK_UN);
        close(descriptor);
    }
}

BOOL LGCommitPreferencesLocked(NSDictionary *values, NSArray<NSString *> *removals, NSError **error) {
    NSString *path = LGPreferencesPath();
    NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:path];
    if (!disk && [NSFileManager.defaultManager fileExistsAtPath:path]) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain
            code:NSFileReadCorruptFileError userInfo:@{NSFilePathErrorKey: path}];
        return NO;
    }
#if TARGET_OS_SIMULATOR
    NSDictionary *before = disk ?: @{};
#else
    CFStringRef domain = (__bridge CFStringRef)LGPrefsDomain;
    NSDictionary *before = CFBridgingRelease(CFPreferencesCopyMultiple(NULL, domain,
        kCFPreferencesCurrentUser, kCFPreferencesAnyHost)) ?: @{};
#endif
    NSMutableDictionary *updates = values.mutableCopy;
    NSMutableDictionary *merged = [before mutableCopy];
    [merged addEntriesFromDictionary:disk ?: @{}];
    if ([updates[@"CustomViews.RuleIDs"] isKindOfClass:NSArray.class]) {
        NSMutableOrderedSet *ids = [NSMutableOrderedSet orderedSetWithArray:updates[@"CustomViews.RuleIDs"]];
        id currentIDs = merged[@"CustomViews.RuleIDs"];
        for (id identifier in [currentIDs isKindOfClass:NSArray.class] ? currentIDs : @[]) {
            if (![identifier isKindOfClass:NSString.class]) continue;
            NSString *managed = [NSString stringWithFormat:@"CustomViews.Rule.%@.APIManaged", identifier];
            id flag = merged[managed];
            if ([flag isKindOfClass:NSNumber.class] && [flag boolValue] &&
                ![removals containsObject:managed]) [ids addObject:identifier];
        }
        updates[@"CustomViews.RuleIDs"] = ids.array;
    }
    [merged addEntriesFromDictionary:updates];
    [merged removeObjectsForKeys:removals ?: @[]];
    if (![NSPropertyListSerialization propertyList:merged isValidForFormat:NSPropertyListBinaryFormat_v1_0]) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain
            code:NSPropertyListWriteInvalidError userInfo:nil];
        return NO;
    }
#if TARGET_OS_SIMULATOR
    BOOL synchronized = YES;
#else
    CFPreferencesSetMultiple((__bridge CFDictionaryRef)updates,
        (__bridge CFArrayRef)removals, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    BOOL synchronized = CFPreferencesAppSynchronize(domain);
#endif
    BOOL written = synchronized && [merged writeToFile:path atomically:YES];
    if (written) return YES;
#if !TARGET_OS_SIMULATOR
    NSMutableDictionary *rollback = [NSMutableDictionary dictionary];
    NSMutableArray *unset = [NSMutableArray array];
    NSMutableSet *touched = [NSMutableSet setWithArray:updates.allKeys];
    [touched addObjectsFromArray:removals ?: @[]];
    for (NSString *key in touched) {
        if (before[key]) rollback[key] = before[key];
        else [unset addObject:key];
    }
    CFPreferencesSetMultiple((__bridge CFDictionaryRef)rollback, (__bridge CFArrayRef)unset,
        domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesAppSynchronize(domain);
#endif
    if (disk) [disk writeToFile:path atomically:YES];
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError
        userInfo:@{NSFilePathErrorKey: path,
            NSLocalizedDescriptionKey: @"Could not save preferences. Your pending changes have been kept."}];
    return NO;
}

static const char *kLGBackboardSafeModeStatePath =
    "/var/mobile/Library/Accessibility/liquidass-backboardd-guard.bin";
static const char *kLGBackboardSafeModePendingPath =
    "/var/mobile/Library/Accessibility/liquidass-backboardd-alert";

typedef struct {
    uint32_t magic;
    uint32_t version;
    int64_t bootTime;
    uint64_t lastStartMilliseconds;
    uint32_t rapidStarts;
    uint32_t disabled;
} LGBackboardSafeModeState;

BOOL LGBackboardSafeModeActive(void) {
    NSData *data = [NSData dataWithContentsOfFile:
        [NSString stringWithUTF8String:kLGBackboardSafeModeStatePath]];
    if (data.length != sizeof(LGBackboardSafeModeState)) return NO;

    LGBackboardSafeModeState state = {};
    [data getBytes:&state length:sizeof(state)];
    if (state.magic != 0x4c47534d || state.version != 1 || !state.disabled) return NO;

    struct timeval bootTime = {};
    size_t size = sizeof(bootTime);
    int mib[2] = { CTL_KERN, KERN_BOOTTIME };
    if (sysctl(mib, 2, &bootTime, &size, NULL, 0) != 0) return NO;
    return state.bootTime == (int64_t)bootTime.tv_sec;
}

void LGClearBackboardSafeMode(void) {
    unlink(kLGBackboardSafeModeStatePath);
    unlink(kLGBackboardSafeModePendingPath);
}

__attribute__((weak)) int __isOSVersionAtLeast(int major, int minor, int patch) {
    NSOperatingSystemVersion version = NSProcessInfo.processInfo.operatingSystemVersion;
    if (version.majorVersion != major) return version.majorVersion > major;
    if (version.minorVersion != minor) return version.minorVersion > minor;
    return version.patchVersion >= patch;
}

NSString * const LGPrefsDomain = @"dylv.liquidassprefs";
CFStringRef const LGPrefsChangedNotification = CFSTR("dylv.liquidassprefs/Reload");
CFStringRef const LGPrefsRespringNotification = CFSTR("dylv.liquidassprefs/Respring");
const char * const LGPrefsChangedNotificationCString = "dylv.liquidassprefs/Reload";
const char * const LGPrefsRespringNotificationCString = "dylv.liquidassprefs/Respring";
const CGFloat LGKeyboardDefaultCornerRadius = 28.0;
const CGFloat LGKeyboardDefaultOverhang = 20.0;
const CGFloat LGKeyboardDefaultKeyRadius = 10.0;
const CGFloat LGBannerDefaultCornerRadius = 18.5;
const CGFloat LGBannerDefaultBezelWidth = 18.0;
const CGFloat LGBannerDefaultBlur = 40.0;
const CGFloat LGBannerDefaultDarkTintAlpha = 0.5;
const CGFloat LGBannerDefaultGlassThickness = 150.0;
const CGFloat LGBannerDefaultLightTintAlpha = 0.8;
const CGFloat LGBannerDefaultRefractionScale = 1.5;
const CGFloat LGBannerDefaultRefractiveIndex = 4.0;
const CGFloat LGBannerDefaultSpecularOpacity = 0.6;
const CGFloat LGBannerDefaultWallpaperScale = 1.0;
NSString * const LGBannerWindowClassName = @"SBBannerWindow";
NSString * const LGBannerContentViewClassName = @"BNContentViewControllerView";
NSString * const LGBannerControllerClassName = @"BNContentViewController";
NSString * const LGBannerPresentableControllerClassName = @"SBNotificationPresentableViewController";
NSString * const LGAppLibrarySidebarMarkerClassName = @"_SBHLibraryFrozenSafeAreaInsetsView";
NSString * const LGTintOverrideSystem = @"system";
NSString * const LGTintOverrideLight = @"light";
NSString * const LGTintOverrideDark = @"dark";
static NSString * const LGPrefsDidReloadInProcessNotification = @"dylv.liquidassprefs.InProcessReload";

static NSDictionary<NSString *, id> *sLGCachedPreferences = nil;
static os_unfair_lock sLGPrefsLock = OS_UNFAIR_LOCK_INIT;
static dispatch_once_t sLGPrefsSetupOnce;
static dispatch_queue_t sLGLogQueue;
static NSFileHandle *sLGLogHandle;
static void *kLGImageStableCacheKeyAssociation = &kLGImageStableCacheKeyAssociation;

static NSDictionary<NSString *, id> *LGCopyPreferencesDictionary(void);

static void LGCloseLogHandle(void) {
    if (!sLGLogHandle) return;
    if (@available(iOS 13.0, *)) {
        [sLGLogHandle closeAndReturnError:nil];
    } else {
        [sLGLogHandle closeFile];
    }
    sLGLogHandle = nil;
}

static void LGCloseLogHandleAtExit(void) {
    if (!sLGLogQueue) {
        LGCloseLogHandle();
        return;
    }
    dispatch_sync(sLGLogQueue, ^{
        LGCloseLogHandle();
    });
}

static NSString *LGLogFilePath(void) {
    static NSString *sPath = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
#if TARGET_OS_SIMULATOR
        sPath = @"/tmp/lg-springboard.log";
#else

        if ([NSHomeDirectory() containsString:@"/Containers/Data/Application/"] ||
            [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobilesafari"]) {
            NSString *temporaryDirectory = NSTemporaryDirectory();
            sPath = [temporaryDirectory
                stringByAppendingPathComponent:@"lg-springboard.log"];
        } else {
            sPath = @"/var/mobile/Library/Accessibility/lg-springboard.log";
        }
#endif
    });
    return sPath;
}

static void LGAppendLogLine(NSString *line) {
    NSString *path = LGLogFilePath();
    if (!path.length || !line.length) return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sLGLogQueue = dispatch_queue_create("dylv.liquidass.logfile", DISPATCH_QUEUE_SERIAL);
        atexit(LGCloseLogHandleAtExit);
    });

    dispatch_async(sLGLogQueue, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:path]) {
            NSError *createError = nil;
            [NSData.data writeToFile:path options:NSDataWritingAtomic error:&createError];
            if (createError) {
                NSLog(@"[LiquidAss] log file create failed %@", createError.localizedDescription ?: @"unknown");
                return;
            }
        }

        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        if (!data.length) {
            return;
        }
        if (!sLGLogHandle) {
            sLGLogHandle = [NSFileHandle fileHandleForWritingAtPath:path];
        }
        if (!sLGLogHandle) {
            NSLog(@"[LiquidAss] log file open failed %@", path);
            return;
        }

        NSError *handleError = nil;
        if (@available(iOS 13.0, *)) {
            [sLGLogHandle seekToEndReturningOffset:nil error:&handleError];
            if (!handleError) {
                [sLGLogHandle writeData:data error:&handleError];
            }
        } else {
            @try {
                [sLGLogHandle seekToEndOfFile];
                [sLGLogHandle writeData:data];
            } @catch (NSException *exception) {
                handleError = [NSError errorWithDomain:@"dylv.liquidass.logfile"
                                                  code:1
                                              userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"NSFileHandle exception"}];
            }
        }

        if (handleError) {
            LGCloseLogHandle();
            NSLog(@"[LiquidAss] log file append failed %@", handleError.localizedDescription ?: @"unknown");
        }
    });
}

static NSDictionary<NSString *, id> *LGCopyPreferencesDictionary(void) {
#if TARGET_OS_SIMULATOR
    return [NSDictionary dictionaryWithContentsOfFile:LGPreferencesPath()] ?: @{};
#else
    CFPreferencesAppSynchronize((__bridge CFStringRef)LGPrefsDomain);
    CFDictionaryRef values = CFPreferencesCopyMultiple(NULL,
                                                       (__bridge CFStringRef)LGPrefsDomain,
                                                       kCFPreferencesCurrentUser,
                                                       kCFPreferencesAnyHost);
    NSMutableDictionary *dictionary = [CFBridgingRelease(values) mutableCopy] ?: [NSMutableDictionary dictionary];
    NSString *plistPath = LGPreferencesPath();
    NSDictionary *diskDict = [NSDictionary dictionaryWithContentsOfFile:plistPath];
    if (diskDict.count) {
        [dictionary addEntriesFromDictionary:diskDict];
    }
    return [dictionary copy];
#endif
}

static void LGPreferencesChanged(CFNotificationCenterRef center,
                                 void *observer,
                                 CFStringRef name,
                                 const void *object,
                                 CFDictionaryRef userInfo) {
    (void)center;
    (void)observer;
    (void)name;
    (void)object;
    (void)userInfo;
    dispatch_async(dispatch_get_main_queue(), ^{
        LGReloadPreferences();
        [[NSNotificationCenter defaultCenter] postNotificationName:LGPrefsDidReloadInProcessNotification object:nil];
    });
}

static void LGEnsurePreferenceCacheInitialized(void) {
    dispatch_once(&sLGPrefsSetupOnce, ^{
        LGReloadPreferences();
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL,
                                        LGPreferencesChanged,
                                        LGPrefsChangedNotification,
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    });
}

NSString *LGMainBundleIdentifier(void) {
    static NSString *bundleID = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        bundleID = [NSBundle.mainBundle.bundleIdentifier copy] ?: @"";
    });
    return bundleID;
}

BOOL LGIsSpringBoardProcess(void) {
    return [LGMainBundleIdentifier() isEqualToString:@"com.apple.springboard"];
}

BOOL LGIsPreferencesProcess(void) {
    return [LGMainBundleIdentifier() isEqualToString:@"com.apple.Preferences"];
}

BOOL LGIsExcludedSystemProcess(void) {
    static BOOL excluded;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *bundleID = (LGMainBundleIdentifier() ?: @"").lowercaseString;
        NSString *executable = (NSBundle.mainBundle.executablePath ?: @"").lastPathComponent.lowercaseString;
        NSString *process = (NSProcessInfo.processInfo.processName ?: @"").lowercaseString;
        if ([bundleID isEqualToString:@"com.apple.springboard"] ||
            [bundleID isEqualToString:@"com.apple.preferences"] ||
            [bundleID isEqualToString:@"com.apple.mobilesafari"]) return;
        if (!bundleID.length) {
            excluded = YES;
            return;
        }
        for (NSString *name in @[@"assistivetouchd", @"posterboard", @"posterextension",
                                  @"wallpaper", @"widgetrenderer", @"chronod", @"backboardd",
                                  @"sharingd", @"bluetoothd", @"wifid", @"powerlog", @"coreauthui"]) {
            if ([bundleID containsString:name] || [executable containsString:name] ||
                [process containsString:name]) {
                excluded = YES;
                return;
            }
        }
    });
    return excluded;
}

BOOL LGIsAtLeastiOS16(void) {
    static BOOL cached;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cached = [[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){16, 0, 0}];
    });
    return cached;
}

NSString *LGRWBDefaultWidgetBundleIDsText(void) {
    static NSString *text;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        text = [@[
            @"com.apple.mobiletimer.WorldClockWidget",
            @"com.apple.mobilecal.CalendarWidgetExtension",
            @"com.apple.mobilemail.MailWidgetExtension",
            @"com.apple.ScreenTimeWidgetApplication.ScreenTimeWidgetExtension",
            @"com.apple.reminders.WidgetExtension",
            @"com.apple.weather.widget",
            @"com.apple.Fitness.FitnessWidget",
            @"com.apple.Passbook.PassbookWidgets",
            @"com.apple.Health.Sleep.SleepWidgetExtension",
            @"com.apple.tips.TipsSwift",
            @"com.apple.Music.MusicWidgets",
            @"com.apple.gamecenter.widgets.extension",
            @"com.apple.tv.TVWidgetExtension",
            @"com.apple.news.widget",
            @"com.apple.Maps.GeneralMapsWidget",
            @"com.apple.stocks.widget",
            @"com.apple.Batteries.BatteriesAvocadoWidgetExtension",
        ] componentsJoinedByString:@"\n"];
    });
    return text;
}

CGFloat LGEffectiveBannerBlur(CGFloat configuredBlur) {
    return fmin(80.0, fmax(0.0, configuredBlur) * 2.2);
}

void LGReloadPreferences(void) {
    NSDictionary<NSString *, id> *dictionary = LGCopyPreferencesDictionary();
    os_unfair_lock_lock(&sLGPrefsLock);
    sLGCachedPreferences = dictionary;
    os_unfair_lock_unlock(&sLGPrefsLock);
}

void LGObservePreferenceChanges(dispatch_block_t block) {
    if (!block) return;
    [[NSNotificationCenter defaultCenter] addObserverForName:LGPrefsDidReloadInProcessNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(__unused NSNotification *note) {
        block();
    }];
}

static id LGPreferenceValue(NSString *key) {
    if (!key.length) return nil;
    LGEnsurePreferenceCacheInitialized();
    NSDictionary<NSString *, id> *preferences = nil;
    os_unfair_lock_lock(&sLGPrefsLock);
    preferences = sLGCachedPreferences;
    os_unfair_lock_unlock(&sLGPrefsLock);
    return preferences[key];
}

BOOL LGHasExplicitPreferenceValue(NSString *key) {
    if (!key.length) return NO;
    LGEnsurePreferenceCacheInitialized();
    NSDictionary<NSString *, id> *preferences = nil;
    os_unfair_lock_lock(&sLGPrefsLock);
    preferences = sLGCachedPreferences;
    os_unfair_lock_unlock(&sLGPrefsLock);
    return preferences[key] != nil;
}

BOOL LG_prefBool(NSString *key, BOOL fallback) {
    id value = LGPreferenceValue(key);
    if ([value isKindOfClass:[NSNumber class]]) return [value boolValue];
    return fallback;
}

CGFloat LG_prefFloat(NSString *key, CGFloat fallback) {
    id value = LGPreferenceValue(key);
    if ([value isKindOfClass:[NSNumber class]]) return (CGFloat)[value doubleValue];
    return fallback;
}

NSInteger LG_prefInteger(NSString *key, NSInteger fallback) {
    id value = LGPreferenceValue(key);
    if ([value isKindOfClass:[NSNumber class]]) return [value integerValue];
    return fallback;
}

NSString *LG_prefString(NSString *key, NSString *fallback) {
    id value = LGPreferenceValue(key);
    if ([value isKindOfClass:[NSString class]] && [value length] > 0) return value;
    return fallback;
}

BOOL LG_globalEnabled(void) {
    return LG_prefBool(@"Global.Enabled", NO);
}

BOOL LGDebugLoggingEnabled(void) {
    return LG_prefBool(@"Debug.Logging.Enabled", NO);
}

void LGLog(NSString *format, ...) {
    if (!LGDebugLoggingEnabled()) return;
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[LiquidAss] %@", message);
    LGAppendLogLine([NSString stringWithFormat:@"[LiquidAss] %@\n", message]);
}

CGColorSpaceRef LGSharedRGBColorSpace(void) {
    static CGColorSpaceRef sColorSpace = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sColorSpace = CGColorSpaceCreateDeviceRGB();
    });
    return sColorSpace;
}

UIImage *LGNormalizedImageForUpload(UIImage *image) {
    if (!image) return nil;
    if (image.imageOrientation == UIImageOrientationUp) return image;
    UIGraphicsBeginImageContextWithOptions(image.size, NO, image.scale);
    [image drawInRect:CGRectMake(0, 0, image.size.width, image.size.height)];
    UIImage *normalized = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return normalized ?: image;
}

NSNumber *LGTextureScaleKey(CGFloat scale) {
    NSInteger milli = (NSInteger)lrint(scale * 1000.0);
    return @(MAX(milli, 1));
}

NSNumber *LGBlurSettingKey(CGFloat blur) {
    NSInteger milli = (NSInteger)lrint(fmax(0.0, blur) * 1000.0);
    return @(MAX(milli, 0));
}

NSString *LGImageStableCacheKey(UIImage *image) {
    if (!image) return nil;
    return objc_getAssociatedObject(image, kLGImageStableCacheKeyAssociation);
}

void LGSetImageStableCacheKey(UIImage *image, NSString *cacheKey) {
    if (!image) return;
    objc_setAssociatedObject(image,
                             kLGImageStableCacheKeyAssociation,
                             [cacheKey copy],
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
}
