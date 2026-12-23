#include <notify.h>
#import "Shared/LGSharedDefs.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <fcntl.h>
#import <unistd.h>
#import <dlfcn.h>

static const char *kLGSafeModePendingPath =
    LG_ACCESSIBILITY_ROOT "/liquidass-backboardd-alert";
static const char *kLGGlassBrokenPath =
    LG_ACCESSIBILITY_ROOT "/liquidass-backboardd-glass";

NSString *LGLocalized(NSString *key); // Hooks/Clock/LiteEditor.inc
void LGPresentDiagnosticsExport(UIViewController *controller, UIView *sourceView, void (^completion)(void));

static void LG_safeModeAlertLog(NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    FILE *file = fopen(LG_ACCESSIBILITY_ROOT "/liquidass-safemode.log", "a");
    if (!file) return;
    fprintf(file, "springboard alert: %s\n", message.UTF8String ?: "");
    fclose(file);
}

static void LG_requestRespring(void) {
    LGTerminateProcesses(@[ @"chronod", @"WidgetRenderer_Default", @"WidgetRenderer_CarPlay", @"backboardd" ]);
}

static UIWindow *sLGExportWindow = nil;

static void LG_presentLogExport(void) {
    if (sLGExportWindow) return;
    UIWindowScene *scene = nil;
    for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes)
        if ([candidate isKindOfClass:UIWindowScene.class] &&
            candidate.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)candidate; break; }
    if (!scene) { LG_safeModeAlertLog(@"export: no foreground scene"); return; }
    // own window so it shows above whatever opens after unlock
    sLGExportWindow = [[UIWindow alloc] initWithWindowScene:scene];
    sLGExportWindow.windowLevel = UIWindowLevelAlert + 1.0;
    UIViewController *root = [UIViewController new];
    sLGExportWindow.rootViewController = root;
    [sLGExportWindow makeKeyAndVisible];
    LGPresentDiagnosticsExport(root, nil, ^{
        [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
            if (root.presentedViewController) return;
            [timer invalidate];
            sLGExportWindow.hidden = YES;
            sLGExportWindow = nil;
        }];
    });
}

static void LG_exportLogsAfterUnlock(void) {
    id manager = [NSClassFromString(@"SBLockScreenManager") valueForKey:@"sharedInstance"];
    SEL isLocked = NSSelectorFromString(@"isUILocked"), unlock = NSSelectorFromString(@"unlockWithRequest:completion:");
    if (![manager respondsToSelector:isLocked] || !((BOOL (*)(id, SEL))objc_msgSend)(manager, isLocked)) {
        LG_presentLogExport();
        return;
    }
    id request = [NSClassFromString(@"SBLockScreenUnlockRequest") new];
    if (!request || ![manager respondsToSelector:unlock]) { LG_safeModeAlertLog(@"export: unlock request unavailable"); return; }
    @try {
        [request setValue:@"dylv.liquidass.export-logs" forKey:@"name"];
        [request setValue:@25 forKey:@"source"];
        [request setValue:@3 forKey:@"intent"];
        [request setValue:@YES forKey:@"wantsBiometricPresentation"];
    } @catch (NSException *exception) { LG_safeModeAlertLog(@"export: unlock request setup failed %@", exception); return; }
    ((BOOL (*)(id, SEL, id, void (^)(BOOL)))objc_msgSend)(manager, unlock, request, ^(BOOL unlocked) {
        LG_safeModeAlertLog(@"export: unlock finished unlocked=%d", unlocked);
        if (unlocked) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC),
                                     dispatch_get_main_queue(), ^{ LG_presentLogExport(); });
    });
}

@interface NCNotificationRequest : NSObject
- (NSString *)threadIdentifier;
@end
@interface LGHealthActionRunner : NSObject
@property (nonatomic, copy) void (^handler)(void);
@end
@implementation LGHealthActionRunner
- (void)lg_run:(id)completion {
    if (completion) ((void (^)(BOOL))completion)(YES);
    void (^handler)(void) = self.handler;
    if (handler) dispatch_async(dispatch_get_main_queue(), handler);
}
- (void)executeAction:(id)action fromOrigin:(id)origin endpoint:(id)endpoint withParameters:(id)parameters completion:(id)completion { [self lg_run:completion]; }
- (void)executeAction:(id)action fromOrigin:(id)origin withParameters:(id)parameters completion:(id)completion { [self lg_run:completion]; }
@end

static NSString * const kLGHealthThread = @"dylv.liquidass.health";
static id sLGBBServer = nil;
static NSArray *sLGHealthActions = nil;
static BOOL sLGHealthPosted = NO;
static BOOL sLGHealthCleared = NO;
static NSString * const kLGHealthBulletinID = @"dylv.liquidass.health.active";
static NSString * const kLGHealthSection = @"com.apple.Preferences";

static dispatch_queue_t LG_bulletinQueue(void) {
    __unsafe_unretained dispatch_queue_t *queue = (__unsafe_unretained dispatch_queue_t *)dlsym(RTLD_DEFAULT, "__BBServerQueue");
    return queue ? *queue : nil;
}

static void LG_clearHealthBulletin(void) {
    if (sLGHealthCleared) return;
    id server = sLGBBServer;
    dispatch_queue_t queue = LG_bulletinQueue();
    SEL withdraw = NSSelectorFromString(@"withdrawBulletinRequestsWithPublisherBulletinID:forSectionID:");
    if (!queue || ![server respondsToSelector:withdraw]) return;

    sLGHealthCleared = YES;
    sLGHealthPosted = NO;
    sLGHealthActions = nil;
    unlink(kLGSafeModePendingPath);
    unlink(kLGGlassBrokenPath);
    dispatch_async(queue, ^{
        void (*remove)(id, SEL, id, id) = (void (*)(id, SEL, id, id))objc_msgSend;
        remove(server, withdraw, kLGHealthBulletinID, kLGHealthSection);

        SEL list = NSSelectorFromString(@"_allBulletinsForSectionID:");
        if (![server respondsToSelector:list]) return;
        id bulletins = ((id (*)(id, SEL, id))objc_msgSend)(server, list, kLGHealthSection);
        if (![bulletins isKindOfClass:NSArray.class] && ![bulletins isKindOfClass:NSSet.class]) return;
        for (id bulletin in [bulletins copy]) {
            SEL publisherID = NSSelectorFromString(@"publisherBulletinID");
            if (![bulletin respondsToSelector:publisherID]) continue;
            NSString *identifier = ((id (*)(id, SEL))objc_msgSend)(bulletin, publisherID);
            if ([identifier isKindOfClass:NSString.class] &&
                [identifier hasPrefix:@"dylv.liquidass.health."] &&
                ![identifier isEqualToString:kLGHealthBulletinID])
                remove(server, withdraw, identifier, kLGHealthSection);
        }
    });
}

static void LG_setIfSupported(id object, NSString *key, id value) {
    NSString *setter = [NSString stringWithFormat:@"set%@%@:", [key substringToIndex:1].uppercaseString, [key substringFromIndex:1]];
    if ([object respondsToSelector:NSSelectorFromString(setter)]) [object setValue:value forKey:key];
}

static id LG_healthAction(NSString *identifier, NSString *title, BOOL destructive, void (^handler)(void)) {
    id action = [NSClassFromString(@"NCMutableNotificationAction") new];
    if (!action) return nil;
    LGHealthActionRunner *runner = [LGHealthActionRunner new];
    runner.handler = handler;
    LG_setIfSupported(action, @"identifier", identifier);
    LG_setIfSupported(action, @"title", title);
    LG_setIfSupported(action, @"destructiveAction", @(destructive));
    LG_setIfSupported(action, @"actionRunner", runner);
    return action;
}

%group LGHealthBulletin
%hook BBServer
- (id)initWithQueue:(id)queue { return sLGBBServer = %orig; }
- (id)initWithQueue:(id)queue dataProviderManager:(id)a syncService:(id)b dismissalSyncCache:(id)c observerListener:(id)d conduitListener:(id)e settingsListener:(id)f { return sLGBBServer = %orig; }
- (id)initWithQueue:(id)queue dataProviderManager:(id)a syncService:(id)b dismissalSyncCache:(id)c observerListener:(id)d utilitiesListener:(id)e conduitListener:(id)f systemStateListener:(id)g settingsListener:(id)h { return sLGBBServer = %orig; }
%end

%hook NCNotificationRequest
- (id)options {
    id options = %orig;
    if (![self.threadIdentifier isEqualToString:kLGHealthThread] ||
        ![options respondsToSelector:@selector(mutableCopyWithZone:)]) return options;
    id persistent = [options mutableCopy];
    LG_setIfSupported(persistent, @"dismissAutomatically", @NO);
    return persistent;
}
- (NSDictionary *)supplementaryActions {
    NSDictionary *actions = %orig;
    if (!sLGHealthActions || ![self.threadIdentifier isEqualToString:kLGHealthThread]) return actions;
    NSString * __unsafe_unretained *environment =
        (NSString * __unsafe_unretained *)dlsym(RTLD_DEFAULT, "NCNotificationActionEnvironmentDefault");
    if (!environment || !*environment) return actions;
    NSMutableDictionary *merged = [actions isKindOfClass:NSDictionary.class] ? [actions mutableCopy] : [NSMutableDictionary dictionary];
    merged[*environment] = sLGHealthActions;
    return merged;
}
%end
%end

static void LG_showSafeModeAlertIfNeeded(void) {
    BOOL pending = access(kLGSafeModePendingPath, F_OK) == 0;
    BOOL safeMode = LGBackboardSafeModeActive();
    BOOL glassBroken = !pending && !safeMode && access(kLGGlassBrokenPath, F_OK) == 0;
    LG_safeModeAlertLog(@"notification requested pending=%d safeMode=%d glassBroken=%d posted=%d server=%p",
                        pending, safeMode, glassBroken, sLGHealthPosted, sLGBBServer);
    if ((!pending && !safeMode && !glassBroken) || sLGHealthPosted) return;

    Class bulletinClass = NSClassFromString(@"BBBulletin");
    dispatch_queue_t queue = LG_bulletinQueue();
    if (!bulletinClass || !queue ||
        ![sLGBBServer respondsToSelector:NSSelectorFromString(@"publishBulletin:destinations:")]) {
        static int attempts = 0;
        if (++attempts > 30) { LG_safeModeAlertLog(@"notification: BulletinBoard unavailable"); return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{ LG_showSafeModeAlertIfNeeded(); });
        return;
    }
    sLGHealthPosted = YES;
    sLGHealthCleared = NO;

    NSMutableArray *actions = [NSMutableArray array];
    id exportAction = LG_healthAction(@"dylv.liquidass.export-logs", LGLocalized(@"prefs.misc.export_logs.title"), NO, ^{
        LG_exportLogsAfterUnlock();
    });
    if (exportAction) [actions addObject:exportAction];
    if (!glassBroken) {
        id exitAction = LG_healthAction(@"dylv.liquidass.exit-safe-mode", LGLocalized(@"prefs.misc.exit_safe_mode.title"), YES, ^{
            LGClearBackboardSafeMode();
            LG_requestRespring();
        });
        if (exitAction) [actions addObject:exitAction];
    }
    sLGHealthActions = actions;

    id bulletin = [bulletinClass new];
    LG_setIfSupported(bulletin, @"title", LGLocalized(glassBroken ? @"alert.glass_broken.title" : @"alert.safe_mode.title"));
    LG_setIfSupported(bulletin, @"message", LGLocalized(glassBroken ? @"alert.glass_broken.message" : @"alert.safe_mode.message"));
    LG_setIfSupported(bulletin, @"sectionID", kLGHealthSection);
    LG_setIfSupported(bulletin, @"bulletinID", kLGHealthBulletinID);
    LG_setIfSupported(bulletin, @"recordID", kLGHealthBulletinID);
    LG_setIfSupported(bulletin, @"publisherBulletinID", kLGHealthBulletinID);
    LG_setIfSupported(bulletin, @"threadID", kLGHealthThread);
    LG_setIfSupported(bulletin, @"date", NSDate.date);
    LG_setIfSupported(bulletin, @"publicationDate", NSDate.date);
    LG_setIfSupported(bulletin, @"clearable", @YES);
    LG_setIfSupported(bulletin, @"showsMessagePreview", @YES);
    LG_setIfSupported(bulletin, @"turnsOnDisplay", @YES);
    LG_setIfSupported(bulletin, @"preventAutomaticRemovalFromLockScreen", @YES);
    LG_setIfSupported(bulletin, @"ignoresQuietMode", @YES);
    LG_setIfSupported(bulletin, @"ignoresDowntime", @YES);
    LG_setIfSupported(bulletin, @"interruptionLevel", @2); // time sensitive
    id server = sLGBBServer;
    dispatch_async(queue, ^{
        // locscreen, nc, banner
        ((void (*)(id, SEL, id, unsigned long long))objc_msgSend)(server, NSSelectorFromString(@"publishBulletin:destinations:"), bulletin, 15);
        dispatch_async(dispatch_get_main_queue(), ^{
            LG_safeModeAlertLog(@"notification published id=%@ glassBroken=%d actions=%lu",
                                kLGHealthBulletinID, glassBroken, (unsigned long)actions.count);
            unlink(kLGSafeModePendingPath);
            unlink(kLGGlassBrokenPath);
        });
    });
}

static void LG_startGlassHealthWatch(void) {
    static NSHashTable<UIView *> *glassViews;
    static int drawToken = -1, blankToken = -1;
    static NSTimeInterval visibleSeconds = 0;
    glassViews = NSHashTable.weakObjectsHashTable;
    [NSNotificationCenter.defaultCenter addObserverForName:@"LGLiveBackdropViewFilterDidAttach"
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if ([note.object isKindOfClass:UIView.class]) [glassViews addObject:note.object];
        }];
    if (notify_register_check("dylv.liquidass/GlassDraws", &drawToken) != NOTIFY_STATUS_OK) return;
    notify_register_check("com.apple.springboard.hasBlankedScreen", &blankToken);
    [NSTimer scheduledTimerWithTimeInterval:3.0 repeats:YES block:^(NSTimer *timer) {
        uint64_t drawn = 0, blanked = 0;
        notify_get_state(drawToken, &drawn);
        if (blankToken >= 0) notify_get_state(blankToken, &blanked);
        BOOL safeMode = LGBackboardSafeModeActive();
        if (drawn || safeMode) {
            visibleSeconds = 0;
            if (drawn && !safeMode) LG_clearHealthBulletin();
            return;
        }
        sLGHealthCleared = NO;
        if (sLGHealthPosted) return;
        BOOL visible = NO;
        for (UIView *view in glassViews.allObjects) {
            UIWindow *window = view.window;
            if (window && !window.hidden && !view.hidden && view.alpha > 0.01 &&
                !CGRectIsEmpty(view.bounds)) { visible = YES; break; }
        }
        if (blanked || !visible) return;
        visibleSeconds += timer.timeInterval;
        if (visibleSeconds < 20.0) return;
        LG_safeModeAlertLog(@"glass health: %lu glass view(s) on screen for %.0fs but backboardd never completed a glass pass",
                            (unsigned long)glassViews.count, visibleSeconds);
        visibleSeconds = 0;
        int fd = open(kLGGlassBrokenPath, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
        if (fd >= 0) close(fd);
        LG_showSafeModeAlertIfNeeded();
    }];
}

static NSHashTable<UIView *> *sLGBatteryViews;
static BOOL LGBatteryCustomEnabled(UIView *view) {
    NSString *mode = LG_prefString(@"Battery.IconStyle", @"ios26");
    if (!LG_globalEnabled() || (![mode isEqualToString:@"ios26"] && ![mode isEqualToString:@"ios27"])) return NO;
    if ([view isKindOfClass:NSClassFromString(@"_UIStaticBatteryView")]) return YES;
    for (UIView *parent = view.superview; parent; parent = parent.superview)
        if ([NSStringFromClass(parent.class) hasPrefix:@"_UIStatusBar"]) return YES;
    return NO;
}

@interface _UIBatteryView : UIView
- (CGSize)_batterySizeForTraitCollection:(UITraitCollection *)traits;
- (CGRect)_bodyRectForTraitCollection:(UITraitCollection *)traits;
- (CGFloat)_outsideCornerRadiusForTraitCollection:(UITraitCollection *)traits;
- (CGFloat)_lineWidthAndInterspaceForTraitCollection:(UITraitCollection *)traits;
- (CGFloat)chargePercent;
- (UIColor *)bodyColor;
- (UIColor *)fillColor;
- (UIColor *)_batteryFillColor;
- (UIColor *)pinColor;
- (CALayer *)bodyLayer;
- (CALayer *)pinLayer;
- (CALayer *)percentFillLayer;
- (void)_updateBodyColors;
@end
@interface STUIStatusBarStaticBatteryView : _UIBatteryView
@end

static UIBezierPath *LGBatteryContinuousPath(CGRect rect, UIRectCorner corners, CGSize radius);
static const void *kLGBattery27State = &kLGBattery27State;
static const void *kLGBatteryNativeFillRadius = &kLGBatteryNativeFillRadius;
static const void *kLGBatteryLayoutRunning = &kLGBatteryLayoutRunning;

static BOOL LGBattery27Enabled(UIView *view) {
    return LGBatteryCustomEnabled(view) && [LG_prefString(@"Battery.IconStyle", @"ios26") isEqualToString:@"ios27"];
}

static void LGScheduleBattery27Layout(_UIBatteryView *view) {
    if (objc_getAssociatedObject(view, kLGBatteryLayoutRunning)) return;
    if (objc_getAssociatedObject(view, kLGBattery27State) || LGBattery27Enabled(view)) [view setNeedsLayout];
}

@interface LGBattery27State : NSObject
@property (nonatomic, weak) CALayer *body;
@property (nonatomic, assign) float originalOpacity;
@property (nonatomic, weak) CAShapeLayer *pin;
@property (nonatomic, strong) UIColor *originalPinFill;
@property (nonatomic, weak) CAShapeLayer *percentageFill;
@property (nonatomic, strong) id originalPercentagePath;
@property (nonatomic, strong) UIColor *originalPercentageStroke;
@property (nonatomic, strong) id appliedPercentagePath;
@property (nonatomic, strong) CAShapeLayer *underlay;
@property (nonatomic, strong) CALayer *mask;
@property (nonatomic, strong) CALayer *originalMask;
@property (nonatomic, strong) id originalContents;
@property (nonatomic, strong) UIColor *originalStroke;
@property (nonatomic, strong) UIColor *originalFill;
@end
@implementation LGBattery27State
@end

static void LGRestoreBattery27(LGBattery27State *state) {
    CALayer *body = state.body;
    body.opacity = state.originalOpacity;
    if (state.pin) state.pin.fillColor = state.originalPinFill.CGColor;
    if (state.appliedPercentagePath && state.percentageFill.path &&
        CGPathEqualToPath(state.percentageFill.path, (__bridge CGPathRef)state.appliedPercentagePath))
        state.percentageFill.path = (__bridge CGPathRef)state.originalPercentagePath;
    if (!state.percentageFill.strokeColor) state.percentageFill.strokeColor = state.originalPercentageStroke.CGColor;
    [state.underlay removeFromSuperlayer];
    if (body.mask == state.mask) body.mask = state.originalMask;
    if (!body.contents) body.contents = state.originalContents;
    if ([body isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *shape = (id)body;
        if (!shape.strokeColor) shape.strokeColor = state.originalStroke.CGColor;
        if (!shape.fillColor) shape.fillColor = state.originalFill.CGColor;
    }
}

static void LGApplyBattery27(_UIBatteryView *view) {
    LGBattery27State *state = objc_getAssociatedObject(view, kLGBattery27State);
    BOOL enabled = LGBattery27Enabled(view);
    if (!enabled && !state) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!enabled) {
        LGRestoreBattery27(state);
        objc_setAssociatedObject(view, kLGBattery27State, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [view _updateBodyColors];
        [CATransaction commit];
        return;
    }
    CALayer *body = view.bodyLayer;
    NSNumber *nativeRadius = objc_getAssociatedObject(view, kLGBatteryNativeFillRadius);
    if (!body || CGRectIsEmpty(body.bounds) || !nativeRadius) {
        [CATransaction commit]; return;
    }
    if (!state) {
        state = [LGBattery27State new];
        state.underlay = [CAShapeLayer layer];
        state.mask = [CALayer layer];
        objc_setAssociatedObject(view, kLGBattery27State, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (state.body != body) {
        LGRestoreBattery27(state);
        state.body = body;
        state.originalOpacity = body.opacity;
        state.originalContents = body.contents;
        state.originalMask = body.mask;
        state.originalStroke = nil; state.originalFill = nil;
    }
    if (body.opacity != 1.0) state.originalOpacity = body.opacity;
    body.opacity = 1.0;
    if (body.contents) state.originalContents = body.contents;
    if (body.mask != state.mask) state.originalMask = body.mask;
    if ([body isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *shape = (id)body;
        if (shape.strokeColor) state.originalStroke = [UIColor colorWithCGColor:shape.strokeColor];
        if (shape.fillColor) state.originalFill = [UIColor colorWithCGColor:shape.fillColor];
        shape.strokeColor = NULL; shape.fillColor = NULL;
    }
    body.contents = nil;
    CGSize bodySize = [view _batterySizeForTraitCollection:view.traitCollection];
    CGRect nativeRect = (CGRect){CGPointZero, bodySize};
    CGRect rect = [body convertRect:nativeRect fromLayer:view.layer];
    CGFloat radius = nativeRadius.doubleValue + 1.0;
    CGFloat scale = MAX(1.0, view.traitCollection.displayScale);
    state.underlay.frame = body.bounds;
    state.underlay.contentsScale = scale;
    CGPathRef rectangle = CGPathCreateWithRect(body.bounds, NULL);
    state.underlay.path = rectangle;
    CGPathRelease(rectangle);
    state.mask.frame = rect;
    state.mask.contentsScale = scale;
    state.mask.backgroundColor = UIColor.blackColor.CGColor;
    state.mask.cornerRadius = radius;
    state.mask.cornerCurve = kCACornerCurveContinuous;
    state.mask.masksToBounds = YES;
    if (state.underlay.superlayer != body) [body insertSublayer:state.underlay atIndex:0];
    if (body.mask != state.mask) body.mask = state.mask;

    state.underlay.fillColor = [UIColor colorWithWhite:1.0 alpha:0.4].CGColor;
    CAShapeLayer *pin = (id)view.pinLayer;
    if ([pin isKindOfClass:CAShapeLayer.class]) {
        if (state.pin != pin) {
            state.pin = pin;
            state.originalPinFill = pin.fillColor ? [UIColor colorWithCGColor:pin.fillColor] : nil;
        }
        UIColor *pinFill = view.pinColor;
        if (pinFill) pin.fillColor = pinFill.CGColor;
    }
    CALayer *percentage = [view respondsToSelector:@selector(percentFillLayer)] ? view.percentFillLayer : nil;
    if (percentage.mask && [percentage isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *shape = (id)percentage;
        if (state.percentageFill != shape || !state.appliedPercentagePath || !shape.path ||
            !CGPathEqualToPath(shape.path, (__bridge CGPathRef)state.appliedPercentagePath))
            state.originalPercentagePath = (__bridge id)shape.path;
        state.percentageFill = shape;
        if (shape.strokeColor) state.originalPercentageStroke = [UIColor colorWithCGColor:shape.strokeColor];
        CGRect percentageRect = [shape convertRect:nativeRect fromLayer:view.layer];
        UIBezierPath *contour = LGBatteryContinuousPath(percentageRect, UIRectCornerAllCorners, CGSizeMake(radius, radius));
        state.appliedPercentagePath = (__bridge id)contour.CGPath;
        shape.path = contour.CGPath;
        shape.strokeColor = NULL;
    }
    [CATransaction commit];
}

static __thread BOOL sLGBatteryContinuousDrawing;
@interface UIBezierPath (LGBatteryContinuous)
+ (UIBezierPath *)_continuousRoundedRectBezierPath:(CGRect)rect withRoundedCorners:(UIRectCorner)corners cornerRadius:(CGSize)radius segments:(int)segments;
@end
static UIBezierPath *LGBatteryContinuousPath(CGRect rect, UIRectCorner corners, CGSize radius) {
    BOOL previous = sLGBatteryContinuousDrawing;
    sLGBatteryContinuousDrawing = NO;
    UIBezierPath *path = [UIBezierPath _continuousRoundedRectBezierPath:rect withRoundedCorners:corners cornerRadius:radius segments:15];
    sLGBatteryContinuousDrawing = previous;
    return path;
}
// continuous corners for whatever the block draws
static void LGDrawBattery(UIView *view, dispatch_block_t draw) {
    BOOL previous = sLGBatteryContinuousDrawing;
    sLGBatteryContinuousDrawing = LGBatteryCustomEnabled(view);
    draw();
    sLGBatteryContinuousDrawing = previous;
}
%group LGBatteryContinuousPaths
%hook UIBezierPath
+ (UIBezierPath *)bezierPathWithRoundedRect:(CGRect)rect cornerRadius:(CGFloat)radius {
    if (sLGBatteryContinuousDrawing) return LGBatteryContinuousPath(rect, UIRectCornerAllCorners, CGSizeMake(radius, radius));
    return %orig;
}
+ (UIBezierPath *)bezierPathWithRoundedRect:(CGRect)rect byRoundingCorners:(UIRectCorner)corners cornerRadii:(CGSize)radii {
    if (sLGBatteryContinuousDrawing) return LGBatteryContinuousPath(rect, corners, radii);
    return %orig;
}
%end
%end

%group LGStatusBarBatteryHooks
%hook _UIBatteryView

- (void)layoutSubviews {
    [sLGBatteryViews addObject:self];
    objc_setAssociatedObject(self, kLGBatteryLayoutRunning, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LGDrawBattery(self, ^{ %orig; });
    if (objc_getAssociatedObject(self, kLGBattery27State) || LGBattery27Enabled(self)) [self _updateBodyColors];
    LGApplyBattery27(self);
    objc_setAssociatedObject(self, kLGBatteryLayoutRunning, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)_updateFillLayer {
    LGDrawBattery(self, ^{ %orig; });
    LGScheduleBattery27Layout(self);
}
- (CGRect)_updateBodyLayers {
    __block CGRect rect;
    LGDrawBattery(self, ^{ rect = %orig; });
    return rect;
}

- (void)_updateBodyColors {
    %orig;
    LGScheduleBattery27Layout(self);
}

- (UIColor *)pinColor {
    if (!LGBattery27Enabled(self)) return %orig;
    UIColor *color = [self _batteryFillColor];
    UIColor *normal = self.fillColor;
    UIColor *rim = self.bodyColor;
    if (!color || !normal || !rim) return %orig;
    if (self.chargePercent >= 0.98) return color;
    CGFloat normalAlpha = CGColorGetAlpha(normal.CGColor);
    CGFloat ratio = normalAlpha > 0 ? MIN(1.0, CGColorGetAlpha(rim.CGColor) / normalAlpha) : 0;
    return [color colorWithAlphaComponent:CGColorGetAlpha(color.CGColor) * ratio];
}

- (BOOL)rounded {
    return LGBatteryCustomEnabled(self) ? YES : %orig;
}

- (CGFloat)_percentageFontSizeForIconSize:(NSInteger)iconSize {
    return LGBatteryCustomEnabled(self) && iconSize == 8 ? 11.0 : %orig;
}

- (CGFloat)_percentageFontSizeForTraitCollection:(UITraitCollection *)traits {
    return LGBatteryCustomEnabled(self) ? 11.0 : %orig;
}

- (CGFloat)_outsideCornerRadiusForTraitCollection:(UITraitCollection *)traits {
    if (!LGBatteryCustomEnabled(self)) return %orig;
    CGFloat radius = 25.0 / 6.0;
    if (LGOSMajorVersion() < 16) {
        CGFloat height = [self _batterySizeForTraitCollection:traits].height;
        radius *= MIN(1.0, height / 12.5);
    }
    return radius;
}

- (CGFloat)_insideCornerRadiusForTraitCollection:(UITraitCollection *)traits {
    return LGBatteryCustomEnabled(self) ? 11.0 / 6.0 : %orig;
}

- (void)_fillLayerFrame:(CGRect *)frame cornerRadius:(CGFloat *)radius {
    %orig;
    if (!LGBatteryCustomEnabled(self) || !frame || !radius) return;
    if (LGOSMajorVersion() < 16)
        *radius = CGRectGetHeight(*frame) / 3.125;
    CGFloat lineWidth = [self _lineWidthAndInterspaceForTraitCollection:self.traitCollection];
    CGFloat insetFillHeight = [self _batterySizeForTraitCollection:self.traitCollection].height - 4.0 * lineWidth;
    CGFloat nativeRadius = MAX(0.0, insetFillHeight / 3.125);
    objc_setAssociatedObject(self, kLGBatteryNativeFillRadius, @(nativeRadius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (LGBattery27Enabled(self)) {
        *frame = (CGRect){CGPointZero, [self _batterySizeForTraitCollection:self.traitCollection]};
        frame->size.width = MAX(1.0, CGRectGetWidth(*frame) * MIN(1.0, MAX(0.0, self.chargePercent)));
        *radius = 0;
    }
}
%end
%end

%group LGStatusBarStaticBatteryHooks
%hook STUIStatusBarStaticBatteryView
- (CGFloat)_percentageFontSizeForIconSize:(NSInteger)iconSize {
    return LGBatteryCustomEnabled(self) && iconSize == 8 ? 11.0 : %orig;
}
%end
%end

%group LGStaticBatteryColorHooks
%hook _UIStaticBatteryView
- (void)_updateFillLayer {
    LGDrawBattery((id)self, ^{ %orig; });
    LGScheduleBattery27Layout((id)self);
}
- (CGRect)_updateBodyLayers {
    __block CGRect rect;
    LGDrawBattery((id)self, ^{ rect = %orig; });
    return rect;
}
- (void)_updateBodyColors { %orig; LGScheduleBattery27Layout((id)self); }
%end
%end

%ctor {
    if (LGIsSpringBoardProcess()) {
#if TARGET_OS_SIMULATOR
        const char *logPath = "/tmp/lg-springboard.log";
#else
        const char *logPath = LG_ACCESSIBILITY_ROOT "/lg-springboard.log";
#endif
        // last session goes to .previous for export logs
        rename(logPath, [@(logPath) stringByAppendingString:@".previous"].fileSystemRepresentation);
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
            CFSTR("dylv.liquidass/ResetBackboardLog"), NULL, NULL, true);
    }
    if (LGOSMajorVersion() < 26 &&
        NSClassFromString(@"_UIBatteryView")) {
        sLGBatteryViews = NSHashTable.weakObjectsHashTable;
        if ([UIBezierPath respondsToSelector:@selector(_continuousRoundedRectBezierPath:withRoundedCorners:cornerRadius:segments:)]) {
            %init(LGBatteryContinuousPaths);
        }
        %init(LGStatusBarBatteryHooks);
        if (NSClassFromString(@"_UIStaticBatteryView")) { %init(LGStaticBatteryColorHooks); }
        if (NSClassFromString(@"STUIStatusBarStaticBatteryView")) { %init(LGStatusBarStaticBatteryHooks); }
        LGObservePreferenceChanges(^{
            for (UIView *view in sLGBatteryViews.allObjects) [view setNeedsLayout];
        });
    }
    if (!LGIsSpringBoardProcess()) return;
    %init(LGHealthBulletin);
    LGObserveDarwin(CFSTR("dylv.liquidassprefs/Respring"), ^{ LG_requestRespring(); });
    LGObserveDarwin(CFSTR("dylv.liquidass/BackboarddSafeMode"), ^{ LG_showSafeModeAlertIfNeeded(); });
    // bulletins before NC attaches get dropped
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC),
                           dispatch_get_main_queue(), ^{ LG_showSafeModeAlertIfNeeded(); });
        }];
    LG_startGlassHealthWatch();
}
