#include <sys/stat.h>
#import "LGSharedDefs.h"
#import "LGSharedUI.h"
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdlib.h>
#import <sys/sysctl.h>
#import <unistd.h>
#import <fcntl.h>
#import <sys/file.h>
#import <errno.h>
#import <signal.h>

extern int proc_listpids(uint32_t type, uint32_t typeinfo, void *buffer, int buffersize);
extern int proc_name(int pid, void *buffer, uint32_t buffersize);

id LGAncestorOfClass(UIView *view, Class cls) {
    for (view = view.superview; view && cls; view = view.superview)
        if ([view isKindOfClass:cls]) return view;
    return nil;
}

UIView *LGFindDescendant(UIView *root, BOOL (^match)(UIView *view)) {
    for (UIView *view in root.subviews) {
        UIView *found = match(view) ? view : LGFindDescendant(view, match);
        if (found) return found;
    }
    return nil;
}

UIView *LGFindDescendantNamed(UIView *root, NSString *className) {
    return LGFindDescendant(root, ^BOOL(UIView *view) {
        return [NSStringFromClass(view.class) isEqualToString:className];
    });
}

CAShapeLayer *LGUpdateOutline(UIView *view, CGFloat cornerRadius) {
    static char key;
    CAShapeLayer *outline = objc_getAssociatedObject(view, &key);
    if (!outline) {
        outline = [CAShapeLayer layer];
        outline.fillColor = UIColor.clearColor.CGColor;
        outline.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.42].CGColor;
        objc_setAssociatedObject(view, &key, outline, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (view.layer.sublayers.lastObject != outline) [view.layer addSublayer:outline];
    CGFloat scale = view.window.screen.scale ?: LGMainScreen().scale;
    CGFloat lineWidth = 1.0 / scale;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    outline.frame = view.bounds;
    outline.contentsScale = scale;
    outline.lineWidth = lineWidth;
    outline.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(view.bounds, lineWidth * 0.5, lineWidth * 0.5)
                                              cornerRadius:MAX(0.0, cornerRadius - lineWidth * 0.5)].CGPath;
    [CATransaction commit];
    return outline;
}

BOOL LGViewIsCarPlay(UIView *view) {
    UIWindow *window = view.window;
    if (view.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomCarPlay) return YES;
    if (!window) return NO;
    NSString *windowClass = NSStringFromClass(window.class);
    return window.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomCarPlay ||
        window.screen.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomCarPlay ||
        [windowClass containsString:@"CarPlay"] || [windowClass hasPrefix:@"CP"] ||
        [window.windowScene.session.role containsString:@"CarPlay"] ||
        [NSStringFromClass(window.windowScene.class) containsString:@"CarPlay"];
}

BOOL LGViewIsRTL(UIView *view) {
    return view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ||
        [UIView userInterfaceLayoutDirectionForSemanticContentAttribute:view.semanticContentAttribute] ==
            UIUserInterfaceLayoutDirectionRightToLeft ||
        UIApplication.sharedApplication.userInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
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

static BOOL LGFail(NSError **error, NSErrorDomain domain, NSInteger code, NSDictionary *info) {
    if (error) *error = [NSError errorWithDomain:domain code:code userInfo:info];
    return NO;
}

BOOL LGPerformPreferencesTransaction(BOOL (^operation)(NSError **error), NSError **error) {
    if (error) *error = nil;
    NSString *path = [[LGPreferencesPath() stringByDeletingPathExtension] stringByAppendingPathExtension:@"lock"];
#if TARGET_OS_SIMULATOR
    if (![NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
        withIntermediateDirectories:YES attributes:nil error:error]) return NO;
#endif
    int descriptor = open(path.fileSystemRepresentation, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (descriptor < 0) return LGFail(error, NSPOSIXErrorDomain, errno, nil);
    int status;
    do { status = flock(descriptor, LOCK_EX); } while (status < 0 && errno == EINTR);
    if (status < 0) {
        LGFail(error, NSPOSIXErrorDomain, errno, nil);
        close(descriptor);
        return NO;
    }
    @try {
#if !TARGET_OS_SIMULATOR
        if (!CFPreferencesAppSynchronize((__bridge CFStringRef)LGPrefsDomain))
            return LGFail(error, NSCocoaErrorDomain, NSFileReadUnknownError, nil);
#endif
        return operation(error);
    } @catch (NSException *exception) {
        return LGFail(error, NSCocoaErrorDomain, NSPropertyListWriteInvalidError,
                      @{NSLocalizedDescriptionKey: exception.reason ?: @"Invalid preferences"});
    } @finally {
        flock(descriptor, LOCK_UN);
        close(descriptor);
    }
}

BOOL LGCommitPreferencesLocked(NSDictionary *values, NSArray<NSString *> *removals, NSError **error) {
    NSString *path = LGPreferencesPath();
    NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:path];
    if (!disk && [NSFileManager.defaultManager fileExistsAtPath:path])
        return LGFail(error, NSCocoaErrorDomain, NSFileReadCorruptFileError, @{NSFilePathErrorKey: path});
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
    if (![NSPropertyListSerialization propertyList:merged isValidForFormat:NSPropertyListBinaryFormat_v1_0])
        return LGFail(error, NSCocoaErrorDomain, NSPropertyListWriteInvalidError, nil);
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
    return LGFail(error, NSCocoaErrorDomain, NSFileWriteUnknownError, @{NSFilePathErrorKey: path,
        NSLocalizedDescriptionKey: @"Could not save preferences. Your pending changes have been kept."});
}

static const char *kLGBackboardSafeModeStatePath =
    LG_ACCESSIBILITY_ROOT "/liquidass-backboardd-guard.bin";
static const char *kLGBackboardSafeModePendingPath =
    LG_ACCESSIBILITY_ROOT "/liquidass-backboardd-alert";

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
const char * const LGPrefsChangedNotificationCString = "dylv.liquidassprefs/Reload";
const char * const LGPrefsRespringNotificationCString = "dylv.liquidassprefs/Respring";
const CGFloat LGKeyboardDefaultCornerRadius = 28.0;
const CGFloat LGKeyboardDefaultOverhang = 20.0;
const CGFloat LGKeyboardDefaultKeyRadius = 10.0;
static NSString * const LGPrefsDidReloadInProcessNotification = @"dylv.liquidassprefs.InProcessReload";

static NSDictionary<NSString *, id> *sLGCachedPreferences = nil;
static os_unfair_lock sLGPrefsLock = OS_UNFAIR_LOCK_INIT;
static dispatch_once_t sLGPrefsSetupOnce;
static dispatch_queue_t sLGLogQueue;
static NSFileHandle *sLGLogHandle;

static void LGCloseLogHandle(void) {
    [sLGLogHandle closeAndReturnError:nil];
    sLGLogHandle = nil;
}

static void LGCloseLogHandleAtExit(void) {
    dispatch_sync(sLGLogQueue, ^{ LGCloseLogHandle(); });
}

static NSString *LGLogFilePath(void) {
#if TARGET_OS_SIMULATOR
    return @"/tmp/lg-springboard.log";
#else
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // sandboxed apps can only write to their own tmp
        BOOL sandboxed = [NSHomeDirectory() containsString:@"/Containers/Data/Application/"] ||
            [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobilesafari"];
        path = sandboxed ? [NSTemporaryDirectory() stringByAppendingPathComponent:@"lg-springboard.log"]
                         : @LG_ACCESSIBILITY_ROOT "/lg-springboard.log";
    });
    return path;
#endif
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

        if (!sLGLogHandle) sLGLogHandle = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!sLGLogHandle) {
            NSLog(@"[LiquidAss] log file open failed %@", path);
            return;
        }
        struct stat st;
        if (fstat(sLGLogHandle.fileDescriptor, &st) == 0 && st.st_size > 2 * 1024 * 1024) return;

        NSError *handleError = nil;
        [sLGLogHandle seekToEndReturningOffset:nil error:&handleError];
        if (!handleError) [sLGLogHandle writeData:[line dataUsingEncoding:NSUTF8StringEncoding] error:&handleError];

        if (handleError) {
            LGCloseLogHandle();
            NSLog(@"[LiquidAss] log file append failed %@", handleError.localizedDescription ?: @"unknown");
        }
    });
}

static NSDictionary<NSString *, id> *LGCopyPreferencesDictionary(void) {
    NSDictionary *disk = [NSDictionary dictionaryWithContentsOfFile:LGPreferencesPath()] ?: @{};
#if TARGET_OS_SIMULATOR
    return disk;
#else
    CFStringRef domain = (__bridge CFStringRef)LGPrefsDomain;
    CFPreferencesAppSynchronize(domain);
    NSMutableDictionary *merged = [CFBridgingRelease(CFPreferencesCopyMultiple(NULL, domain, kCFPreferencesCurrentUser,
                                                                              kCFPreferencesAnyHost)) mutableCopy] ?: [NSMutableDictionary dictionary];
    [merged addEntriesFromDictionary:disk];
    return merged;
#endif
}

static void LGDarwinNotificationPosted(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                       const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), (__bridge dispatch_block_t)observer);
}

void LGTerminateProcesses(NSArray<NSString *> *names) {
    int size = proc_listpids(1, 0, NULL, 0); // 1 = all processes
    if (size <= 0) return;
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)size];
    const pid_t *pids = data.mutableBytes;
    int count = proc_listpids(1, 0, data.mutableBytes, size) / (int)sizeof(pid_t);
    for (int i = 0; i < count; i++) {
        char name[4096] = {0};
        if (pids[i] <= 0 || pids[i] == getpid() || proc_name(pids[i], name, sizeof(name)) <= 0 || ![names containsObject:@(name)]) continue;
        if (kill(pids[i], SIGTERM) != 0) LGLog(@"failed to terminate %s pid %d errno %d", name, pids[i], errno);
    }
}

void LGObserveDarwin(CFStringRef name, dispatch_block_t handler) {
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), CFBridgingRetain([handler copy]),
        LGDarwinNotificationPosted, name, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
}

static void LGEnsurePreferenceCacheInitialized(void) {
    dispatch_once(&sLGPrefsSetupOnce, ^{
        LGReloadPreferences();
        LGObserveDarwin(LGPrefsChangedNotification, ^{
            LGReloadPreferences();
            [NSNotificationCenter.defaultCenter postNotificationName:LGPrefsDidReloadInProcessNotification object:nil];
        });
    });
}

NSString *LGMainBundleIdentifier(void) {
    return NSBundle.mainBundle.bundleIdentifier ?: @"";
}

BOOL LGIsSpringBoardProcess(void) {
    return [LGMainBundleIdentifier() isEqualToString:@"com.apple.springboard"];
}


BOOL LGIsAtLeastiOS16(void) {
    return LGOSMajorVersion() >= 16;
}

NSString *LGRWBDefaultWidgetBundleIDsText(void) {
    return @"com.apple.mobiletimer.WorldClockWidget\n"
        @"com.apple.mobilecal.CalendarWidgetExtension\n"
        @"com.apple.mobilemail.MailWidgetExtension\n"
        @"com.apple.ScreenTimeWidgetApplication.ScreenTimeWidgetExtension\n"
        @"com.apple.reminders.WidgetExtension\n"
        @"com.apple.weather.widget\n"
        @"com.apple.Fitness.FitnessWidget\n"
        @"com.apple.Passbook.PassbookWidgets\n"
        @"com.apple.Health.Sleep.SleepWidgetExtension\n"
        @"com.apple.tips.TipsSwift\n"
        @"com.apple.Music.MusicWidgets\n"
        @"com.apple.gamecenter.widgets.extension\n"
        @"com.apple.tv.TVWidgetExtension\n"
        @"com.apple.news.widget\n"
        @"com.apple.Maps.GeneralMapsWidget\n"
        @"com.apple.stocks.widget\n"
        @"com.apple.Batteries.BatteriesAvocadoWidgetExtension";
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
    os_unfair_lock_lock(&sLGPrefsLock);
    NSDictionary<NSString *, id> *preferences = sLGCachedPreferences;
    os_unfair_lock_unlock(&sLGPrefsLock);
    return preferences[key];
}

static NSNumber *LGPreferenceNumber(NSString *key) {
    id value = LGPreferenceValue(key);
    return [value isKindOfClass:NSNumber.class] ? value : nil;
}

BOOL LGHasExplicitPreferenceValue(NSString *key) {
    return LGPreferenceValue(key) != nil;
}

BOOL LG_prefBool(NSString *key, BOOL fallback) {
    NSNumber *value = LGPreferenceNumber(key);
    return value ? value.boolValue : fallback;
}

CGFloat LG_prefFloat(NSString *key, CGFloat fallback) {
    NSNumber *value = LGPreferenceNumber(key);
    return value ? value.doubleValue : fallback;
}

NSInteger LG_prefInteger(NSString *key, NSInteger fallback) {
    NSNumber *value = LGPreferenceNumber(key);
    return value ? value.integerValue : fallback;
}

NSString *LG_prefString(NSString *key, NSString *fallback) {
    id value = LGPreferenceValue(key);
    return [value isKindOfClass:NSString.class] && [value length] ? value : fallback;
}

BOOL LG_globalEnabled(void) {
    return LG_prefBool(@"Global.Enabled", LGDefaultGlobalEnabled);
}

BOOL LGDebugLoggingEnabled(void) {
    return LG_prefBool(@"Debug.Logging.Enabled", NO);
}

static void LGLogMessage(NSString *format, va_list args) {
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    NSLog(@"[LiquidAss] %@", message);
    LGAppendLogLine([NSString stringWithFormat:@"[LiquidAss] %@\n", message]);
}

void LGLog(NSString *format, ...) {
    if (!LGDebugLoggingEnabled()) return;
    va_list args;
    va_start(args, format);
    LGLogMessage(format, args);
    va_end(args);
}

void LGLogAlways(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    LGLogMessage(format, args);
    va_end(args);
}

