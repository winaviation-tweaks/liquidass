#import "LGPreferenceStorage.h"
#import "LGLiveBackdropView.h"
#import "LGHostRegistry.h"
#import "LGFramework.h"
#import "LGCoverSheetState.h"
#import <CoreMotion/CoreMotion.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <time.h>
#import <math.h>
#import <unistd.h>
#import <stdatomic.h>

static const void *kLGOutsetKey = &kLGOutsetKey;
static const void *kLGRadiusKey = &kLGRadiusKey;
static const void *kLGSpecularEnabledOverrideKey = &kLGSpecularEnabledOverrideKey;

static NSDictionary<NSString *, id> *sLGGlassPreferences;

static NSString *LGGlassPreferencesPath(void) {
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        path = LGPreferencesPath();
    });
    return path;
}

id LGGlassPreferenceValue(NSString *key) {
    if (!key.length) return nil;
    @synchronized([LGLiveBackdropView class]) {
        if (!sLGGlassPreferences) {
            sLGGlassPreferences =
                [NSDictionary dictionaryWithContentsOfFile:LGGlassPreferencesPath()] ?: @{};
        }
        return sLGGlassPreferences[key];
    }
}

void LGInvalidateGlassPreferenceCache(void) {
    @synchronized([LGLiveBackdropView class]) {
        sLGGlassPreferences = nil;
    }
}

NSString *LGFilterTypeForHostPrefix(NSString *prefix) {
    if (!prefix.length) return nil;
    const LGHostDefinition *host =
        LGHostDefinitionForPreferencePrefix(prefix.UTF8String);
    return host ? [NSString stringWithUTF8String:host->filterType] : nil;
}

static void sblog(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void sblog(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *format = [NSString stringWithUTF8String:fmt ?: ""];
    NSString *message = [[NSString alloc] initWithFormat:format arguments:ap];
    va_end(ap);
    LGLog(@"[LGSB] %@", message);
}

static const NSInteger kLGDynamicRadiusSteps = 32;

static BOOL LGNeedsGaussianIdentityFallback(void) {
    return access("/var/mobile/Library/Accessibility/liquidass-gaussian-identity-state.bin",
                  F_OK) == 0;
}

static CFStringRef const kLGParametersReloadedNotification =
    CFSTR("dylv.liquidglass/ParametersReloaded");
static CFStringRef const kLGSpecularTypeChangedNotification =
    CFSTR("dylv.liquidglass/SpecularTypeChanged");
static NSHashTable<LGLiveBackdropView *> *sLGAllGlasses;
static BOOL sLGFilterRefreshSetup;
LGGlassRimMode LGGlassRimModeForFilterType(NSString *type) {
    const LGHostDefinition *host = LGHostDefinitionForFilterType(type.UTF8String);
    NSString *prefix = host ? [NSString stringWithUTF8String:host->preferencePrefix] : nil;
    if (!prefix.length) return LGGlassRimModeGlass;

    NSString *modeKey = [prefix stringByAppendingString:@".SpecularMode"];
    NSString *legacyKey = [prefix stringByAppendingString:@".SpecularEnabled"];
    NSString *customPrefix = @"dylv.liquidglass.custom.";
    if ([type hasPrefix:customPrefix]) {
        NSString *ruleID = [type substringFromIndex:customPrefix.length];
        if (ruleID.length) {
            modeKey = [NSString stringWithFormat:@"CustomViews.Rule.%@.SpecularMode", ruleID];
            legacyKey = [NSString stringWithFormat:@"CustomViews.Rule.%@.SpecularEnabled", ruleID];
        }
    }

    id mode = LGGlassPreferenceValue(modeKey);
    if ([mode isKindOfClass:NSString.class]) {
        if ([mode isEqualToString:@"none"]) return LGGlassRimModeNone;
        if ([mode isEqualToString:@"border"]) return LGGlassRimModeBorder;
        if ([mode isEqualToString:@"glass"]) return LGGlassRimModeGlass;
    }

    id legacyMode = LGGlassPreferenceValue([prefix stringByAppendingString:@".Specular.Mode"]);
    if ([legacyMode isKindOfClass:NSString.class]) {
        if ([legacyMode isEqualToString:@"none"]) return LGGlassRimModeNone;
        if ([legacyMode isEqualToString:@"border"]) return LGGlassRimModeBorder;
        if ([legacyMode isEqualToString:@"glass"]) return LGGlassRimModeGlass;
    }

    id legacy = LGGlassPreferenceValue(legacyKey);
    if (![legacy respondsToSelector:@selector(boolValue)])
        legacy = LGGlassPreferenceValue([prefix stringByAppendingString:@".Specular.Enabled"]);
    if ([legacy isKindOfClass:NSNumber.class] && ![legacy boolValue]) {
        return LGGlassRimModeNone;
    }
    return host && host->specularOpacity <= 0.001f
        ? LGGlassRimModeBorder : LGGlassRimModeGlass;
}

static BOOL LGUsesExternalBorderForFilterType(NSString *type) {
    enum LGHostIdentifier identifier = LGHostIdentifierForFilterType(type.UTF8String);
    return identifier == LGHostIdentifierKeyboard ||
           identifier == LGHostIdentifierCoverSheet;
}

static BOOL LGUsesIOS27Specular(void) {
    return [LGGlassPreferenceValue(@"Renderer.SpecularType") isEqual:@"ios27"];
}

static NSHashTable<LGLiveBackdropView *> *sLGMotionGlasses;
static CMMotionManager *sLGMotionManager;
static NSOperationQueue *sLGMotionQueue;
static BOOL sLGMotionSetup;
static BOOL sLGMotionRunning;
static CGFloat sLGSpecularAngle = -M_PI_4;
static CGFloat sLGTargetSpecularAngle = -M_PI_4;
static CGFloat sLGLastTargetSpecularAngle = -M_PI_4;
static CGFloat sLGLastAppliedSpecularAngle = -100.0;
static CADisplayLink *sLGMotionDisplayLink;
static BOOL sLGMotionEnabled;
static CGFloat sLGMotionSensitivity = 2.0;
static CGFloat sLGMotionLoggedSensitivity = -1.0;
static CFStringRef const kLGMotionPrefsReloadNotification = CFSTR("dylv.liquidassprefs/Reload");

static void LGApplyMotionHighlightAngle(void);
static void LGRefreshMotionHighlights(void);
static void LGEnsureFilterRefreshObserver(void);

@interface LGLiveBackdropView ()
- (void)updateSpecular;
- (void)applySpecularAngle:(CGFloat)angle;
- (void)invalidateSpecularCache;
- (void)reapplyFilterForParameterReload;
@end

@interface LGMotionDisplayLinkTarget : NSObject
- (void)tick:(CADisplayLink *)displayLink;
@end

static BOOL LGIsSpringBoardBundle(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"];
}

static void LGReloadMotionHighlightPreferences(void) {
    id enabled = LGGlassPreferenceValue(@"Specular.Motion.Enabled");
    id sensitivity = LGGlassPreferenceValue(@"Specular.Motion.Sensitivity");
    BOOL previousEnabled = sLGMotionEnabled;
    CGFloat previousSensitivity = sLGMotionSensitivity;
    sLGMotionEnabled = !LGUsesIOS27Specular() &&
        ([enabled respondsToSelector:@selector(boolValue)] ? [enabled boolValue] : NO);
    CGFloat value = [sensitivity respondsToSelector:@selector(doubleValue)] ? [sensitivity doubleValue] : 2.0;
    sLGMotionSensitivity = MAX(0.0, MIN(8.0, value));
    if (sLGMotionLoggedSensitivity < 0.0 || previousEnabled != sLGMotionEnabled ||
        fabs(previousSensitivity - sLGMotionSensitivity) > 0.01) {
        sLGMotionLoggedSensitivity = sLGMotionSensitivity;
        LGLog(@"motion highlights prefs enabled=%d sensitivity=%.2f", sLGMotionEnabled, sLGMotionSensitivity);
    }
}

static void LGMotionPreferencesDidChange(CFNotificationCenterRef center, void *observer,
                                         CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    dispatch_async(dispatch_get_main_queue(), ^{
        LGInvalidateGlassPreferenceCache();
        LGReloadMotionHighlightPreferences();
        LGRefreshMotionHighlights();
        for (LGLiveBackdropView *glass in sLGMotionGlasses.allObjects) {
            [glass invalidateSpecularCache];
            [glass reapplyFilterForParameterReload];
        }
    });
}

static BOOL LGUsesDynamicRadiusType(NSString *filterType) {

    return filterType.length &&
           LGHostIdentifierForFilterType(filterType.UTF8String) != LGHostIdentifierClock &&
           LGHostIdentifierForFilterType(filterType.UTF8String) != LGHostIdentifierClockEditor;
}

static CGFloat LGNativeBlurRadiusForFilterType(NSString *filterType) {
    const LGHostDefinition *host = LGHostDefinitionForFilterType(filterType.UTF8String);
    if (!host) return 0.0;
    NSString *prefix = [NSString stringWithUTF8String:host->preferencePrefix];
    id value = LGGlassPreferenceValue([prefix stringByAppendingString:@".Blur"]);
    return [value respondsToSelector:@selector(doubleValue)]
        ? MAX(0.0, [value doubleValue]) : host->blur;
}

static const CGFloat kLGScaleMax    = 0.75;
static const CGFloat kLGScaleMin    = 0.25;
static const CGFloat kLGCustomScaleMin = 0.10;
static const CGFloat kLGCustomScaleMax = 1.50;

static const CGFloat kLGDefaultScaleBudget = 8000.0;
static CGFloat LGScaleBudget(void) {
    id value = LGGlassPreferenceValue(@"Global.ScaleBudget");
    CGFloat budget = [value respondsToSelector:@selector(doubleValue)]
        ? (CGFloat)[value doubleValue] : kLGDefaultScaleBudget;
    if (!isfinite(budget)) budget = kLGDefaultScaleBudget;
    return fmin(32000.0, fmax(1000.0, budget));
}

static NSNumber *LGCustomScaleForFilterType(NSString *filterType) {
    const LGHostDefinition *host = LGHostDefinitionForFilterType(filterType.UTF8String);
    if (!host) return nil;
    NSString *prefix = [NSString stringWithUTF8String:host->preferencePrefix];
    NSString *customPrefix = @"dylv.liquidglass.custom.";
    if ([filterType hasPrefix:customPrefix]) {
        NSString *ruleID = [filterType substringFromIndex:customPrefix.length];
        if (ruleID.length)
            prefix = [NSString stringWithFormat:@"CustomViews.Rule.%@", ruleID];
    }
    id enabled = LGGlassPreferenceValue([prefix stringByAppendingString:@".CustomScaleEnabled"]);
    enum LGHostIdentifier identifier = LGHostIdentifierForDefinition(host);
    BOOL enabledByDefault = identifier == LGHostIdentifierClock ||
        identifier == LGHostIdentifierTextLoupe ||
        identifier == LGHostIdentifierCoverSheet ||
        identifier == LGHostIdentifierTabBar ||
        identifier == LGHostIdentifierTabBarSelection ||
        identifier == LGHostIdentifierPrefsSlider ||
        identifier == LGHostIdentifierPrefsSwitch ||
        identifier == LGHostIdentifierPrefsButton ||
        identifier == LGHostIdentifierPrefsSegment;
    BOOL customScaleEnabled = [enabled respondsToSelector:@selector(boolValue)]
        ? [enabled boolValue] : enabledByDefault;
    if (!customScaleEnabled) return nil;
    id value = LGGlassPreferenceValue([prefix stringByAppendingString:@".CustomScale"]);
    BOOL prefsControl = identifier == LGHostIdentifierPrefsSlider ||
        identifier == LGHostIdentifierPrefsSwitch ||
        identifier == LGHostIdentifierPrefsButton ||
        identifier == LGHostIdentifierPrefsSegment;
    CGFloat fallback = prefsControl ? 1.50 : 1.00;
    CGFloat scale = [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : fallback;
    if (!isfinite(scale)) scale = fallback;
    return @(fmin(kLGCustomScaleMax, fmax(kLGCustomScaleMin, scale)));
}

static CGFloat LGScaleForSize(CGSize s) {
    // area budget keeps total capture cost predictable
    CGFloat area = s.width * s.height;
    if (area <= 1.0) return kLGScaleMax;
    CGFloat scale = sqrt(LGScaleBudget() / area);
    return fmin(kLGScaleMax, fmax(kLGScaleMin, scale));
}

static void LGParametersReloaded(CFNotificationCenterRef center, void *observer,
                                 CFStringRef name, const void *object,
                                 CFDictionaryRef userInfo) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    dispatch_async(dispatch_get_main_queue(), ^{

        // clear cached prefs before rebuilding every live filter
        LGInvalidateGlassPreferenceCache();
        NSArray<LGLiveBackdropView *> *glasses = sLGAllGlasses.allObjects;
        LGLog(@"render parameters ready; refreshing %lu live filters",
              (unsigned long)glasses.count);
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        for (LGLiveBackdropView *glass in glasses) {
            [glass reapplyFilterForParameterReload];
        }
        [CATransaction commit];
    });
}

static void LGSpecularTypeChanged(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object,
                                  CFDictionaryRef userInfo) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    dispatch_async(dispatch_get_main_queue(), ^{
        LGInvalidateGlassPreferenceCache();
        LGReloadMotionHighlightPreferences();
        LGRefreshMotionHighlights();
        for (LGLiveBackdropView *glass in sLGAllGlasses.allObjects)
            [glass updateSpecular];
    });
}

static void LGEnsureFilterRefreshObserver(void) {
    if (!sLGAllGlasses) sLGAllGlasses = [NSHashTable weakObjectsHashTable];
    if (sLGFilterRefreshSetup) return;
    sLGFilterRefreshSetup = YES;
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                                    LGParametersReloaded,
                                    kLGParametersReloadedNotification, NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                                    LGSpecularTypeChanged,
                                    kLGSpecularTypeChangedNotification, NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
}

static void LGApplyMotionHighlightAngle(void) {
    if (sLGMotionGlasses.count == 0) return;
    if (sLGMotionDisplayLink && sLGMotionDisplayLink.paused &&
        fabs(sLGSpecularAngle - sLGLastAppliedSpecularAngle) < 0.001) return;
    sLGLastAppliedSpecularAngle = sLGSpecularAngle;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (LGLiveBackdropView *glass in sLGMotionGlasses.allObjects) {
        UIWindow *window = glass.window;
        if (!window || glass.hidden || glass.alpha <= 0.01 ||
            window.hidden || window.alpha <= 0.01) continue;
        CGRect bounds = glass.bounds;
        if (CGRectIsEmpty(bounds) ||
            !CGRectIntersectsRect(window.bounds, [glass convertRect:bounds toView:nil])) continue;
        [glass applySpecularAngle:sLGSpecularAngle];
    }
    [CATransaction commit];
}

@implementation LGMotionDisplayLinkTarget
- (void)tick:(CADisplayLink *)displayLink {
    CGFloat dt = displayLink.targetTimestamp > displayLink.timestamp
        ? displayLink.targetTimestamp - displayLink.timestamp : 1.0 / 60.0;
    CGFloat delta = atan2(sin(sLGTargetSpecularAngle - sLGSpecularAngle),
                          cos(sLGTargetSpecularAngle - sLGSpecularAngle));
    if (fabs(delta) < 0.001) {
        sLGSpecularAngle = sLGTargetSpecularAngle;
        LGApplyMotionHighlightAngle();
        displayLink.paused = YES;
        return;
    }
    CGFloat response = 1.0 - exp(-14.0 * dt);
    sLGSpecularAngle += delta * response;
    LGApplyMotionHighlightAngle();
}
@end

static void LGRefreshMotionHighlights(void) {
    if (!sLGMotionSetup || !LGIsSpringBoardBundle()) return;
    if (!sLGMotionEnabled) {
        [sLGMotionManager stopDeviceMotionUpdates];
        [sLGMotionDisplayLink invalidate];
        sLGMotionDisplayLink = nil;
        sLGMotionRunning = NO;
        sLGSpecularAngle = LGUsesIOS27Specular() ? -M_PI_2 : -M_PI_4;
        sLGTargetSpecularAngle = sLGSpecularAngle;
        sLGLastAppliedSpecularAngle = -100.0;
        LGApplyMotionHighlightAngle();
        return;
    }
    if (sLGMotionRunning) return;

    if (!sLGMotionQueue) {
        sLGMotionQueue = [[NSOperationQueue alloc] init];
        sLGMotionQueue.name = @"com.ngkhoi.liquidass.motion";
        sLGMotionQueue.maxConcurrentOperationCount = 1;
        sLGMotionQueue.qualityOfService = NSQualityOfServiceUtility;
    }

    CMAttitudeReferenceFrame frame = CMAttitudeReferenceFrameXArbitraryZVertical;

    sLGMotionManager.deviceMotionUpdateInterval = 1.0 / 30.0;
    static LGMotionDisplayLinkTarget *displayLinkTarget;
    if (!displayLinkTarget) displayLinkTarget = [LGMotionDisplayLinkTarget new];
    if (!sLGMotionDisplayLink) {
        sLGMotionDisplayLink = [CADisplayLink displayLinkWithTarget:displayLinkTarget
                                                           selector:@selector(tick:)];
        [sLGMotionDisplayLink addToRunLoop:NSRunLoop.mainRunLoop
                                   forMode:NSRunLoopCommonModes];
    }
    sLGMotionRunning = YES;
    [sLGMotionManager startDeviceMotionUpdatesUsingReferenceFrame:frame
                                                            toQueue:sLGMotionQueue
                                                        withHandler:^(CMDeviceMotion *motion, NSError *error) {
        if (!motion || error || !sLGMotionEnabled) return;
        CMAttitude *attitude = motion.attitude;

        CGFloat baseMotion = attitude.roll * 1.2 + attitude.pitch * 1.2 + attitude.yaw;
        CGFloat target = baseMotion * (sLGMotionSensitivity * 1.2);
        CGFloat delta = atan2(sin(target - sLGLastTargetSpecularAngle),
                              cos(target - sLGLastTargetSpecularAngle));
        if (fabs(delta) <= 0.001) return;
        sLGLastTargetSpecularAngle = target;
        sLGTargetSpecularAngle = target;
        if (sLGMotionDisplayLink && sLGMotionDisplayLink.paused) {
            dispatch_async(dispatch_get_main_queue(), ^{
                sLGMotionDisplayLink.paused = NO;
            });
        }
    }];
    LGLog(@"motion highlights started reference=tilt+yaw rate=30Hz high-sensitivity");
}

static void LGEnsureMotionHighlights(void) {
    if (!LGIsSpringBoardBundle()) return;
    if (!sLGMotionGlasses) sLGMotionGlasses = [NSHashTable weakObjectsHashTable];
    if (!sLGMotionManager) sLGMotionManager = [CMMotionManager new];
    if (!sLGMotionSetup) {
        sLGMotionSetup = YES;
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                                        LGMotionPreferencesDidChange,
                                        kLGMotionPrefsReloadNotification, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    LGReloadMotionHighlightPreferences();
    LGRefreshMotionHighlights();
}

static const CGFloat kLGGlassEdgeWidth = 1.0;
static const CGFloat kLGIOS27EdgeWidth = 0.604;
static const CGFloat kLGIOS27SpecularWidth = 0.575;
static const CGFloat kLGIOS27SpecularInset = 0.90;
static const CGFloat kLGIOS27FresnelGlowWidth = 7.5;

@implementation LGLiveBackdropView {
    NSString        *_lgGroupName;
    CAGradientLayer *_darkEdgeLayer;
    CAShapeLayer    *_darkEdgeMask;
    CAGradientLayer *_fresnelGlareLayer;
    CAGradientLayer *_fresnelGlareMask;
    CAGradientLayer *_specularLayer;
    CAShapeLayer    *_specularMask;
    CAShapeLayer    *_edge;
    CALayer         *_refractionLayer;
    UIView          *_nativeBlurView;
    CGFloat          _nativeBlurRadius;
    BOOL             _backdropConfigured;
    BOOL             _filterAttached;
    uint32_t         _lgId;
    CGFloat          _appliedScale;
    CGFloat          _appliedBackdropZoom;
    BOOL             _parameterRefreshVariant;
    NSInteger        _lastRadiusStep;
    CGFloat          _appliedSpecularOpacity;
    BOOL              _specularModelIOS27;
    CFTimeInterval    _captureLogTime;
    unsigned          _captureLogCount;
}

- (NSString *)lgEffectiveFilterType {
    if (!_lgFilterType.length)
        return [NSString stringWithUTF8String:kLGHostRegistry[LGHostIdentifierDefault].filterType];
    NSString *base = _lgFilterType;

    if (LGUsesDynamicRadiusType(base) && !CGRectIsEmpty(self.bounds)) {
        CGFloat shortest = MIN(CGRectGetWidth(self.bounds), CGRectGetHeight(self.bounds));
        BOOL keyboard = LGHostIdentifierForFilterType(base.UTF8String) ==
            LGHostIdentifierKeyboard;
        CGFloat radius = keyboard ? _lgShapeCornerRadius : self.layer.cornerRadius;
        CGFloat ratio = shortest > 0.0 ? radius / shortest : 0.0;
        CGFloat exact = MAX(0.0, MIN(0.5, ratio)) * kLGDynamicRadiusSteps;
        NSInteger step = (NSInteger)llround(exact);
        if (_lastRadiusStep >= 0 && fabs(exact - (CGFloat)_lastRadiusStep) < 0.75)
            step = _lastRadiusStep;
        _lastRadiusStep = step;
        base = [base stringByAppendingFormat:@".r%ld", (long)step];
    }
    NSString *type = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark
        ? [base stringByAppendingString:@".dark"] : base;
    if (_parameterRefreshVariant) type = [type stringByAppendingString:@".refresh"];
    return type;
}

+ (Class)layerClass {
    return CALayer.class;
}

- (CALayer *)lgBackdropLayer {
    return _refractionLayer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    return [self initWithFrame:frame groupName:nil filterType:nil];
}

- (instancetype)initWithFrame:(CGRect)frame groupName:(NSString *)groupName {
    return [self initWithFrame:frame groupName:groupName filterType:nil];
}

- (instancetype)initWithFrame:(CGRect)frame groupName:(NSString *)groupName filterType:(NSString *)filterType {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _lastRadiusStep = -1;
    _appliedSpecularOpacity = -1.0;
    _lgShapeRect = CGRectNull;
    _lgFilterType = [filterType copy];
    static atomic_uint idCounter = 0;
    _lgId = atomic_fetch_add(&idCounter, 1) + 1;
    if (groupName.length) {
        _lgGroupName = [groupName copy];
    } else {
        static uint32_t salt = 0;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{ salt = arc4random(); });
        _lgGroupName = [NSString stringWithFormat:@"dylv.liquidglass.p%d.%08x.g%u",
                                                  getpid(), salt, _lgId];
    }
    self.userInteractionEnabled = NO;
    self.backgroundColor        = [UIColor clearColor];
    self.opaque                 = NO;
    Class backdrop = NSClassFromString(@"CABackdropLayer") ?: CALayer.class;
    if ([self.layer isKindOfClass:backdrop] && backdrop != CALayer.class) {
        _refractionLayer = self.layer;
    } else {
        _refractionLayer = [backdrop layer];
        _refractionLayer.frame = self.bounds;
        [self.layer addSublayer:_refractionLayer];
    }

    self.autoresizingMask       = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    LGEnsureFilterRefreshObserver();
    [sLGAllGlasses addObject:self];
    LGEnsureMotionHighlights();
    [sLGMotionGlasses addObject:self];
    [self applyFilters];
    return self;
}

- (void)dealloc {
    [sLGAllGlasses removeObject:self];
    [sLGMotionGlasses removeObject:self];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self applyFilters];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (previousTraitCollection.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        _filterAttached = NO;
        [self applyFilters];
        [self updateSpecular];
        }
}

- (NSNumber *)lgSpecularEnabledOverride {
    return objc_getAssociatedObject(self, kLGSpecularEnabledOverrideKey);
}

- (void)setLgSpecularEnabledOverride:(NSNumber *)override {
    NSNumber *previous = self.lgSpecularEnabledOverride;
    if ((previous == override) || [previous isEqualToNumber:override]) return;
    objc_setAssociatedObject(self, kLGSpecularEnabledOverrideKey, [override copy],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self updateSpecular];
}

- (void)setLgSpecularOpacityOverride:(NSNumber *)override {
    NSNumber *previous = self.lgSpecularOpacityOverride;
    if ((previous == override) || [previous isEqualToNumber:override]) return;
    objc_setAssociatedObject(self, @selector(lgSpecularOpacityOverride), override,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
    _appliedSpecularOpacity = -1.0;
    [self updateSpecular];
}

- (NSNumber *)lgSpecularOpacityOverride {
    return objc_getAssociatedObject(self, _cmd);
}

- (void)setLgNativeBlurRadiusOverride:(NSNumber *)override {
    NSNumber *previous = self.lgNativeBlurRadiusOverride;
    if ((previous == override) || [previous isEqualToNumber:override]) return;
    objc_setAssociatedObject(self, @selector(lgNativeBlurRadiusOverride), override,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
    [self applyFilters];
}

- (NSNumber *)lgNativeBlurRadiusOverride {
    return objc_getAssociatedObject(self, _cmd);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self applyFilters];
    [self updateSpecular];
    [self logCaptureHierarchy];
}

- (void)logCaptureHierarchy {
    const LGHostDefinition *host = LGHostDefinitionForFilterType(_lgFilterType.UTF8String);
    enum LGHostIdentifier identifier = LGHostIdentifierForDefinition(host);
    if (identifier != LGHostIdentifierTabBar && identifier != LGHostIdentifierTabBarSelection) return;
    if (_captureLogCount >= 40 || ![LGGlassPreferenceValue(@"Debug.Logging.Enabled") boolValue]) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (_captureLogCount && now - _captureLogTime < 0.5) return;
    _captureLogTime = now;
    unsigned sequence = _captureLogCount++;
    LGLog(@"capture-ui[%u:%u] wall=%.6f type=%@ view=%p window=%p screen=%@ nativeBlur=%p blurRadius=%.4f group=%@ appliedScale=%.4f zoom=%.4f attached=%d",
        _lgId, sequence, CFAbsoluteTimeGetCurrent(), _lgFilterType, self, self.window,
        NSStringFromCGRect(self.window.screen.bounds), _nativeBlurView, _nativeBlurRadius,
        _lgGroupName, _appliedScale, _appliedBackdropZoom, _filterAttached);
    if (identifier == LGHostIdentifierTabBar && self.window) {
        NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:self.window];
        unsigned visited = 0;
        while (pending.count && visited++ < 120) {
            UIView *view = pending.lastObject;
            [pending removeLastObject];
            if (view.hidden || view.alpha < 0.01) continue;
            if ([view isKindOfClass:UIScrollView.class]) {
                UIScrollView *scroll = (UIScrollView *)view;
                LGLog(@"capture-scroll[%u:%u] view=%p class=%@ frame=%@ offset=%@ content=%@ inset=%@ dragging=%d decelerating=%d tracking=%d",
                    _lgId, sequence, view, NSStringFromClass(view.class),
                    NSStringFromCGRect([view convertRect:view.bounds toView:self.window]),
                    NSStringFromCGPoint(scroll.contentOffset), NSStringFromCGSize(scroll.contentSize),
                    NSStringFromUIEdgeInsets(scroll.adjustedContentInset), scroll.dragging,
                    scroll.decelerating, scroll.tracking);
            }
            for (UIView *child in view.subviews) {
                if (pending.count >= 120) break;
                [pending addObject:child];
            }
        }
    }
    CALayer *root = self.layer;
    for (unsigned depth = 0; root && depth < 6; depth++, root = root.superlayer) {
        CALayer *presentation = root.presentationLayer;
        LGLog(@"capture-ui[%u:%u] ancestor=%u class=%@ layer=%p bounds=%@ position=%@ anchor=%@ transform=%@ sublayerTransform=%@ z=%.3f opacity=%.3f hidden=%d clips=%d mask=%p rasterize=%d rasterScale=%.3f contentsScale=%.3f opaque=%d contents=%p filters=%@ backgroundFilters=%@ animations=%@ presentationBounds=%@ presentationPosition=%@ presentationTransform=%@",
            _lgId, sequence, depth, NSStringFromClass(root.class), root,
            NSStringFromCGRect(root.bounds), NSStringFromCGPoint(root.position),
            NSStringFromCGPoint(root.anchorPoint), [NSValue valueWithCATransform3D:root.transform],
            [NSValue valueWithCATransform3D:root.sublayerTransform], root.zPosition,
            root.opacity, root.hidden, root.masksToBounds, root.mask,
            root.shouldRasterize, root.rasterizationScale, root.contentsScale, root.opaque,
            root.contents, root.filters, root.backgroundFilters, root.animationKeys,
            NSStringFromCGRect(presentation.bounds), NSStringFromCGPoint(presentation.position),
            [NSValue valueWithCATransform3D:presentation ? presentation.transform : CATransform3DIdentity]);
        if (depth <= 1) {
            unsigned childIndex = 0;
            for (CALayer *child in root.sublayers) {
                if (childIndex++ >= 16) break;
                LGLog(@"capture-ui[%u:%u] parent=%p child=%p class=%@ frame=%@ z=%.3f opacity=%.3f hidden=%d contents=%p filters=%@ mask=%p",
                    _lgId, sequence, root, child, NSStringFromClass(child.class),
                    NSStringFromCGRect(child.frame), child.zPosition, child.opacity,
                    child.hidden, child.contents, child.filters, child.mask);
            }
        }
    }
    if (self.window && _captureLogCount < 40) {
        __weak LGLiveBackdropView *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            LGLiveBackdropView *view = weakSelf;
            if (view.window) [view logCaptureHierarchy];
        });
    }
}

- (void)updateNativeBlurOverlayWithRadius:(CGFloat)radius {
    if (_refractionLayer == self.layer) radius = 0.0;
    if (radius <= 0.0) {
        [_nativeBlurView removeFromSuperview];
        _nativeBlurView = nil;
        _nativeBlurRadius = 0.0;
        return;
    }

    if (!_nativeBlurView) {
        Class blurClass = NSClassFromString(@"LGBlurView");
        if (!blurClass) return;
        _nativeBlurView = ((id (*)(id, SEL, CGRect, CGFloat))objc_msgSend)(
            [blurClass alloc], NSSelectorFromString(@"initWithFrame:blurRadius:"),
            self.bounds, radius);
        _nativeBlurView.userInteractionEnabled = NO;
        [self insertSubview:_nativeBlurView atIndex:0];
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    ((LGBlurView *)_nativeBlurView).followsSurfaceLiquidity =
        LGHostDefinitionForFilterType(_lgFilterType.UTF8String) != NULL;
    _nativeBlurView.frame = self.bounds;
    _nativeBlurView.layer.cornerRadius = self.layer.cornerRadius;
    _nativeBlurView.layer.cornerCurve = self.layer.cornerCurve;
    _nativeBlurView.clipsToBounds = YES;
    if (fabs(_nativeBlurRadius - radius) > 0.001) {
        @try { [_nativeBlurView setValue:@(radius) forKey:@"blurRadius"]; }
        @catch (__unused NSException *exception) {}
        _nativeBlurRadius = radius;
    }
    [self.layer insertSublayer:_refractionLayer above:_nativeBlurView.layer];
    [CATransaction commit];
}

- (void)setLgShapeRect:(CGRect)rect {
    if (CGRectEqualToRect(_lgShapeRect, rect)) return;
    _lgShapeRect = rect;
    if (LGHostIdentifierForFilterType(_lgFilterType.UTF8String) ==
        LGHostIdentifierKeyboard) {
        _filterAttached = NO;
        [self applyFilters];
    }
    [self updateSpecular];
}

- (void)setLgShapeCornerRadius:(CGFloat)radius {
    if (fabs(_lgShapeCornerRadius - radius) < 0.01) return;
    _lgShapeCornerRadius = radius;
    if (LGHostIdentifierForFilterType(_lgFilterType.UTF8String) ==
        LGHostIdentifierKeyboard) {
        _filterAttached = NO;
        [self applyFilters];
    }
    [self updateSpecular];
}

- (void)invalidateSpecularCache {
    _appliedSpecularOpacity = -1.0;
    [self updateSpecular];
}

- (void)updateSpecular {
    if (CGRectIsEmpty(self.bounds)) return;

    BOOL hasShape = !CGRectIsNull(_lgShapeRect) && !CGRectIsEmpty(_lgShapeRect);
    CGRect shapeRect = hasShape ? _lgShapeRect : self.bounds;
    CGFloat shapeRadius = hasShape ? _lgShapeCornerRadius
                                   : self.layer.cornerRadius;
    BOOL ios27 = LGUsesIOS27Specular();
    if (ios27 != _specularModelIOS27) {
        _specularModelIOS27 = ios27;
        _appliedSpecularOpacity = -1.0;
        if (ios27) {
            sLGSpecularAngle = -M_PI_2;
            sLGTargetSpecularAngle = sLGSpecularAngle;
            sLGLastTargetSpecularAngle = sLGSpecularAngle;
        } else {
            sLGSpecularAngle = -M_PI_4;
            sLGTargetSpecularAngle = sLGSpecularAngle;
            sLGLastTargetSpecularAngle = sLGSpecularAngle;
        }
    }
    if (ios27) {
        if (shapeRadius <= 0.0 && self.superview)
            shapeRadius = self.superview.layer.cornerRadius;
        CGFloat maxRadius = MIN(CGRectGetWidth(shapeRect), CGRectGetHeight(shapeRect)) * 0.5;
        shapeRadius = MIN(shapeRadius, maxRadius);
        BOOL circle = shapeRadius >= maxRadius - 1.5 && maxRadius > 0.0;
        NSString *curve = circle ? kCACornerCurveCircular :
            (self.layer.cornerCurve ?: kCACornerCurveContinuous);
        if (![self.layer.cornerCurve isEqualToString:curve])
            self.layer.cornerCurve = curve;
    }
    NSNumber *override = self.lgSpecularEnabledOverride;
    LGGlassRimMode mode = override
        ? (override.boolValue ? LGGlassRimModeGlass : LGGlassRimModeNone)
        : LGGlassRimModeForFilterType(_lgFilterType);
    const LGHostDefinition *host = LGHostDefinitionForFilterType(_lgFilterType.UTF8String);
    if (host == &kLGHostRegistry[LGHostIdentifierClock] ||
        host == &kLGHostRegistry[LGHostIdentifierClockEditor]) return;


    if (_specularLayer) _specularLayer.hidden = mode != LGGlassRimModeGlass;
    if (_darkEdgeLayer) _darkEdgeLayer.hidden = !ios27 || mode != LGGlassRimModeGlass;
    if (_fresnelGlareLayer) _fresnelGlareLayer.hidden = !ios27 || mode != LGGlassRimModeGlass;
    if (_edge) _edge.hidden = ios27 || mode == LGGlassRimModeNone ||
        (mode == LGGlassRimModeBorder && LGUsesExternalBorderForFilterType(_lgFilterType));
    if (mode == LGGlassRimModeNone ||
        (mode == LGGlassRimModeBorder && LGUsesExternalBorderForFilterType(_lgFilterType))) {
        return;
    }

    if (!_edge) {
        _edge = [CAShapeLayer layer];
        _edge.zPosition = 1.0;
        _edge.backgroundColor = UIColor.clearColor.CGColor;
        _edge.borderWidth = kLGGlassEdgeWidth;
        [self.layer addSublayer:_edge];
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _edge.hidden = NO;
    _edge.frame = shapeRect;
    _edge.cornerRadius = shapeRadius;
    _edge.cornerCurve = self.layer.cornerCurve;

    if (mode == LGGlassRimModeBorder) {
        CGFloat scale = self.window.screen.scale;
        if (scale <= 0.0) scale = UIScreen.mainScreen.scale;
        _edge.borderWidth = 1.0 / MAX(scale, 1.0);
        _edge.borderColor = [UIColor colorWithWhite:1.0 alpha:0.42].CGColor;
        [CATransaction commit];
        return;
    }

    CGFloat maxAlpha = self.lgSpecularOpacityOverride
        ? self.lgSpecularOpacityOverride.doubleValue : (ios27 ? 0.85 : 0.35);
    if (!self.lgSpecularOpacityOverride && host) {
        NSString *prefix = [NSString stringWithUTF8String:host->preferencePrefix];
        id value = prefix.length
            ? LGGlassPreferenceValue([prefix stringByAppendingString:@".SpecularOpacity"])
            : nil;
        if ([value respondsToSelector:@selector(doubleValue)])
            maxAlpha = [value doubleValue];
        else if (host->specularOpacity > 0.001f)
            maxAlpha = host->specularOpacity;
    }
    maxAlpha = fmax(0.0, fmin(1.0, maxAlpha));

    if (!_specularLayer) {
        _specularLayer = [CAGradientLayer layer];
        _specularLayer.zPosition = 2.0;
        _specularLayer.locations = @[@0.0, @0.12, @0.34, @0.66, @0.88, @1.0];
        _specularMask = [CAShapeLayer layer];
        _specularMask.backgroundColor = UIColor.clearColor.CGColor;
        _specularMask.borderColor = UIColor.blackColor.CGColor;
        _specularMask.borderWidth = 1.0;
        _specularLayer.mask = _specularMask;
        [self.layer addSublayer:_specularLayer];
    }
    if (ios27 && !_darkEdgeLayer) {
        _darkEdgeLayer = [CAGradientLayer layer];
        _darkEdgeLayer.zPosition = 1.0;
        _darkEdgeLayer.locations = @[@0.0, @0.15, @0.30, @0.70, @0.85, @1.0];
        _darkEdgeLayer.colors = @[
            (id)[UIColor colorWithWhite:0.0 alpha:0.24].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.36].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.48].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.48].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.36].CGColor,
            (id)[UIColor colorWithWhite:0.0 alpha:0.28].CGColor,
        ];
        _darkEdgeMask = [CAShapeLayer layer];
        _darkEdgeMask.backgroundColor = UIColor.clearColor.CGColor;
        _darkEdgeMask.borderColor = UIColor.whiteColor.CGColor;
        _darkEdgeMask.borderWidth = kLGIOS27EdgeWidth;
        _darkEdgeLayer.mask = _darkEdgeMask;
        [self.layer insertSublayer:_darkEdgeLayer below:_specularLayer];
    }
    if (ios27 && !_fresnelGlareLayer) {
        _fresnelGlareLayer = [CAGradientLayer layer];
        _fresnelGlareLayer.zPosition = 1.0;
        _fresnelGlareLayer.startPoint = CGPointMake(0.5, 0.0);
        _fresnelGlareLayer.endPoint = CGPointMake(0.5, 1.0);
        _fresnelGlareLayer.masksToBounds = YES;
        _fresnelGlareMask = [CAGradientLayer layer];
        _fresnelGlareMask.startPoint = CGPointMake(0.0, 0.5);
        _fresnelGlareMask.endPoint = CGPointMake(1.0, 0.5);
        _fresnelGlareMask.locations = @[
            @0.0, @0.08, @0.16, @0.24, @0.32, @0.40,
            @0.46, @0.50, @0.54, @0.60, @0.68, @0.76,
            @0.84, @0.92, @1.0
        ];
        _fresnelGlareMask.colors = @[
            (id)UIColor.clearColor.CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.12].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.25].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.42].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.62].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.82].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.95].CGColor,
            (id)UIColor.whiteColor.CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.95].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.82].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.62].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.42].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.25].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.12].CGColor,
            (id)UIColor.clearColor.CGColor,
        ];
        _fresnelGlareLayer.mask = _fresnelGlareMask;
        if (_darkEdgeLayer)
            [self.layer insertSublayer:_fresnelGlareLayer below:_darkEdgeLayer];
        else
            [self.layer insertSublayer:_fresnelGlareLayer below:_specularLayer];
    }
    if (ios27) {
        _specularLayer.locations = @[
            @0.0, @0.02, @0.04, @0.06, @0.08, @0.10, @0.12, @0.14, @0.16,
            @0.84, @0.86, @0.88, @0.90, @0.92, @0.94, @0.96, @0.98, @1.0
        ];
        _specularMask.borderColor = UIColor.whiteColor.CGColor;
        _specularMask.borderWidth = kLGIOS27SpecularWidth;
    } else {
        _specularLayer.locations = @[@0.0, @0.12, @0.34, @0.66, @0.88, @1.0];
        _specularMask.borderColor = UIColor.blackColor.CGColor;
        _specularMask.borderWidth = 1.0;
    }
    if (fabs(_appliedSpecularOpacity - maxAlpha) > 0.001) {
        id clear = (id)UIColor.clearColor.CGColor;
        _specularLayer.colors = ios27 ? @[
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.32].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.31].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.28].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.23].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.16].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.09].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.04].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.01].CGColor,
            clear,
            clear,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.01].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.04].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.09].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.16].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.23].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.28].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.31].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.32].CGColor
        ] : @[
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.28].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.10].CGColor,
            clear, clear,
            (id)[UIColor colorWithWhite:0.0 alpha:maxAlpha * 0.04].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:maxAlpha * 0.12].CGColor
        ];
        _appliedSpecularOpacity = maxAlpha;
    }

    _specularLayer.hidden = NO;
    CGRect specularRect = ios27
        ? CGRectInset(shapeRect, kLGIOS27SpecularInset, kLGIOS27SpecularInset)
        : shapeRect;
    if (CGRectGetWidth(specularRect) <= 0.0 || CGRectGetHeight(specularRect) <= 0.0)
        specularRect = shapeRect;
    _specularLayer.frame = specularRect;
    UIColor *edgeColor = [UIColor.separatorColor colorWithAlphaComponent:0.16];
    if (@available(iOS 13.0, *))
        edgeColor = [edgeColor resolvedColorWithTraitCollection:self.traitCollection];
    if (!ios27) {
        _edge.borderWidth = kLGGlassEdgeWidth;
        _edge.borderColor = edgeColor.CGColor;
    }
    if (ios27) _edge.hidden = YES;

    CGFloat specularRadius = ios27 ? MAX(0.0, shapeRadius - kLGIOS27SpecularInset) : shapeRadius;
    _specularMask.frame = CGRectMake(0.0, 0.0, CGRectGetWidth(specularRect),
                                     CGRectGetHeight(specularRect));
    _specularMask.cornerRadius = specularRadius;
    _specularMask.cornerCurve = self.layer.cornerCurve;
    _specularMask.borderWidth = ios27 ? kLGIOS27SpecularWidth : 1.0;
    if (ios27) {
        _darkEdgeLayer.hidden = NO;
        _darkEdgeLayer.frame = shapeRect;
        _darkEdgeMask.frame = CGRectMake(0.0, 0.0, CGRectGetWidth(shapeRect),
                                         CGRectGetHeight(shapeRect));
        _darkEdgeMask.cornerRadius = shapeRadius;
        _darkEdgeMask.cornerCurve = self.layer.cornerCurve;
        _darkEdgeMask.borderWidth = kLGIOS27EdgeWidth;

        _fresnelGlareLayer.hidden = NO;
        _fresnelGlareLayer.frame = shapeRect;
        _fresnelGlareLayer.cornerRadius = shapeRadius;
        _fresnelGlareMask.frame = CGRectMake(0.0, 0.0,
                                             CGRectGetWidth(shapeRect),
                                             CGRectGetHeight(shapeRect));
        CGFloat glowSpan = MIN(0.5, kLGIOS27FresnelGlowWidth /
                               MAX(CGRectGetHeight(shapeRect), 1.0));
        CGFloat glowAlpha = MIN(maxAlpha * 0.11, 0.08);
        _fresnelGlareLayer.locations = @[
            @0.0, @(glowSpan * 0.12), @(glowSpan * 0.25),
            @(glowSpan * 0.40), @(glowSpan * 0.58), @(glowSpan * 0.75),
            @(glowSpan * 0.90), @(glowSpan),
            @(1.0 - glowSpan), @(1.0 - glowSpan * 0.90),
            @(1.0 - glowSpan * 0.75), @(1.0 - glowSpan * 0.58),
            @(1.0 - glowSpan * 0.40), @(1.0 - glowSpan * 0.25),
            @(1.0 - glowSpan * 0.12), @1.0
        ];
        _fresnelGlareLayer.colors = @[
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha * 0.96].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha * 0.84].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha * 0.62].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha * 0.38].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha * 0.15].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha * 0.03].CGColor,
            (id)UIColor.clearColor.CGColor,
            (id)UIColor.clearColor.CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha * 0.03].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha * 0.15].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha * 0.38].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha * 0.62].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha * 0.84].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha * 0.96].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:glowAlpha].CGColor,
        ];
    }
    [CATransaction commit];
    [self applySpecularAngle:sLGSpecularAngle];
}

- (void)applySpecularAngle:(CGFloat)angle {
    if (!_specularLayer) return;
    if (_specularModelIOS27) {
        CGFloat dx = cos(angle) * 0.25;
        _specularLayer.startPoint = CGPointMake(0.5 + dx, 0.0);
        _specularLayer.endPoint = CGPointMake(0.5 - dx, 1.0);
        if (_darkEdgeLayer) {
            _darkEdgeLayer.startPoint = CGPointMake(0.5 + dx, 0.0);
            _darkEdgeLayer.endPoint = CGPointMake(0.5 - dx, 1.0);
        }
        return;
    }
    CGFloat dx = cos(angle) * 0.5;
    CGFloat dy = sin(angle) * 0.5;
    _specularLayer.startPoint = CGPointMake(0.5 + dx, 0.5 + dy);
    _specularLayer.endPoint = CGPointMake(0.5 - dx, 0.5 - dy);
}

- (void)applyFilters {
    CALayer *layer = _refractionLayer;
    if (layer != self.layer) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        layer.frame = self.bounds;
        layer.cornerRadius = self.layer.cornerRadius;
        layer.cornerCurve = self.layer.cornerCurve;
        layer.masksToBounds = self.layer.masksToBounds;
        [CATransaction commit];
    }
    Class backdropCls = NSClassFromString(@"CABackdropLayer");
    if (!backdropCls || ![layer isKindOfClass:backdropCls]) return;

    @try {

        if (!_backdropConfigured) {
            // these private flags keep capture in render server space
            [layer setValue:@NO  forKey:@"layerUsesCoreImageFilters"];
            [layer setValue:@NO forKey:@"windowServerAware"];
            [layer setValue:_lgGroupName forKey:@"groupName"];
            [layer setValue:@"dylv.liquidglass" forKey:@"groupNamespace"];

            [layer setValue:@YES forKey:@"ignoresScreenClip"];
            _backdropConfigured = YES;
        }

        CGFloat wantScale;
        NSNumber *customScale = LGCustomScaleForFilterType(_lgFilterType);
        if (customScale) {
            wantScale = customScale.doubleValue;
        } else {
            wantScale = LGScaleForSize(self.bounds.size);
        }
        CGFloat wantZoom = _lgBackdropZoom > 0.0 ? _lgBackdropZoom : 1.0;
        BOOL zoomRelevant = fabs(wantZoom - 1.0) > 0.001 || _appliedBackdropZoom > 0.0;
        if (zoomRelevant && fabs(wantZoom - _appliedBackdropZoom) > 0.001) {
            _appliedBackdropZoom = wantZoom;
            @try { [layer setValue:@(wantZoom) forKey:@"zoom"]; }
            @catch (__unused NSException *exception) {}
            LGLog(@"glass#%u zoom type=%@ want=%.3f readback=%@", _lgId,
                  _lgFilterType ?: @"default", wantZoom,
                  [layer valueForKey:@"zoom"] ?: @"<none>");
        }

        if (fabs(wantScale - _appliedScale) > 0.02) {
            [layer setValue:@(wantScale) forKey:@"scale"];
            _appliedScale = wantScale;
        }

        NSString *wantType = [self lgEffectiveFilterType];
        NSArray *existing = layer.filters;
        Class filterCls = NSClassFromString(@"CAFilter");
        CGFloat blurRadius = self.lgNativeBlurRadiusOverride
            ? self.lgNativeBlurRadiusOverride.doubleValue
            : LGNativeBlurRadiusForFilterType(_lgFilterType ?: wantType);
        [self updateNativeBlurOverlayWithRadius:blurRadius];

        if (_filterAttached && existing.count == 1) {
            NSString *type = nil;
            @try { type = [existing.firstObject valueForKey:@"type"]; } @catch (...) {}
            if ([type isEqualToString:wantType]) {
                return;
            }
        }
        if (!filterCls) { sblog("CAFilter class not found"); return; }

        id glassFilter = ((id (*)(Class, SEL, NSString *))objc_msgSend)(
            filterCls, NSSelectorFromString(@"filterWithType:"), wantType);

        if (!glassFilter) {
            LGLog(@"glass#%u filterWithType nil (not registered yet?)", _lgId);
            return;
        }

        if (LGNeedsGaussianIdentityFallback()) {
            @try { [glassFilter setValue:@1.0 forKey:@"inputRadius"]; }
            @catch (...) {}
        }

        layer.filters = @[glassFilter];
        _filterAttached = YES;
        [[NSNotificationCenter defaultCenter]
            postNotificationName:@"LGLiveBackdropViewFilterDidAttach" object:self];
    } @catch (NSException *e) {
        sblog("applyFilters exception: %s", e.reason.UTF8String);
    }
}

- (void)reapplyFilterForParameterReload {

    _parameterRefreshVariant = !_parameterRefreshVariant;

    _appliedScale = -1.0;
    _filterAttached = NO;
    [self applyFilters];
    [self updateSpecular];
    if ([_nativeBlurView respondsToSelector:@selector(applyFilters)])
        ((void (*)(id, SEL))objc_msgSend)(_nativeBlurView, @selector(applyFilters));
    [_refractionLayer setNeedsDisplay];
    [self.layer setNeedsDisplay];
    [_specularLayer setNeedsDisplay];
}

- (void)lgInvalidateFilterContents {
    _parameterRefreshVariant = !_parameterRefreshVariant;
    _filterAttached = NO;
    [self applyFilters];
    [_refractionLayer setNeedsDisplay];
    [self.layer setNeedsDisplay];
}

- (BOOL)lgFilterAttached {
    return _filterAttached;
}

@end

static CGRect LGOutsetFrame(CGRect mf, UIEdgeInsets outset) {
    return CGRectMake(mf.origin.x - outset.left,
                      mf.origin.y - outset.top,
                      mf.size.width  + outset.left + outset.right,
                      mf.size.height + outset.top  + outset.bottom);
}

void LGInjectGlassIntoMaterialGroupType(UIView *mat, const void *assocKey,
                                        UIEdgeInsets outset, CGFloat cornerRadius,
                                        NSString *groupName, NSString *filterType) {
    UIView *parent = mat.superview;
    if (!parent) return;
    if ([parent isKindOfClass:UIVisualEffectView.class]) {
        parent = ((UIVisualEffectView *)parent).contentView;
        if (parent == mat) return;
    }

    CGRect materialFrame = mat.superview == parent ? mat.frame
        : [mat convertRect:mat.bounds toView:parent];
    CGRect gf = LGOutsetFrame(materialFrame, outset);

    LGLiveBackdropView *glass = objc_getAssociatedObject(mat, assocKey);
    if (!glass) {
        glass = [[LGLiveBackdropView alloc] initWithFrame:gf groupName:groupName filterType:filterType];
        __weak LGLiveBackdropView *weakGlass = glass;
        for (NSNumber *delay in @[ @1.5, @3.0, @5.0, @8.0, @12.0 ]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [weakGlass applyFilters];
            });
        }
        objc_setAssociatedObject(mat, assocKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != parent) {
        if (mat.superview == parent) [parent insertSubview:glass aboveSubview:mat];
        else [parent insertSubview:glass atIndex:0];
    }
    CGFloat radius = (cornerRadius >= 0.0) ? cornerRadius : mat.layer.cornerRadius;
    if (!CGRectEqualToRect(glass.frame, gf))          glass.frame              = gf;
    if (fabs(glass.layer.cornerRadius - radius) > 0.5) {
        glass.layer.cornerRadius = radius;
        [glass updateSpecular];
        [glass applyFilters];
    }
    glass.layer.cornerCurve   = kCACornerCurveContinuous;
    glass.layer.masksToBounds = YES;

    objc_setAssociatedObject(glass, kLGOutsetKey, [NSValue valueWithUIEdgeInsets:outset],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(glass, kLGRadiusKey, @(cornerRadius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!mat.hidden) mat.hidden = YES;
}

static void LGSyncGlassGeometry(UIView *mat, const void *assocKey,
                                UIEdgeInsets outset, CGFloat cornerRadius);

void LGResyncGlassGeometry(UIView *mat, const void *assocKey) {
    LGLiveBackdropView *glass = objc_getAssociatedObject(mat, assocKey);
    if (!glass) return;
    NSValue *ov  = objc_getAssociatedObject(glass, kLGOutsetKey);
    NSNumber *rv = objc_getAssociatedObject(glass, kLGRadiusKey);
    LGSyncGlassGeometry(mat, assocKey, ov ? ov.UIEdgeInsetsValue : UIEdgeInsetsZero,
                        rv ? rv.doubleValue : -1.0);
}

static void LGSyncGlassGeometry(UIView *mat, const void *assocKey,
                                UIEdgeInsets outset, CGFloat cornerRadius) {
    LGLiveBackdropView *glass = objc_getAssociatedObject(mat, assocKey);
    if (!glass) return;
    if (!glass.superview) return;
    CGRect materialFrame = mat.superview == glass.superview ? mat.frame
        : [mat convertRect:mat.bounds toView:glass.superview];
    CGRect gf = LGOutsetFrame(materialFrame, outset);
    CGFloat radius = (cornerRadius >= 0.0) ? cornerRadius : mat.layer.cornerRadius;

    if (!CGRectEqualToRect(glass.frame, gf)) {
        glass.frame = gf;
    }
    if (fabs(glass.layer.cornerRadius - radius) > 0.5) {
        glass.layer.cornerRadius = radius;
        [glass updateSpecular];
        [glass applyFilters];
    }
    if (!mat.hidden) mat.hidden = YES;
}

void LGRemoveGlassFromMaterial(UIView *mat, const void *assocKey) {
    LGLiveBackdropView *glass = objc_getAssociatedObject(mat, assocKey);
    if (!glass) return;
    objc_setAssociatedObject(mat, assocKey, nil, OBJC_ASSOCIATION_ASSIGN);
    mat.hidden = NO;

    [glass removeFromSuperview];
}

BOOL LGMaterialHasGlass(UIView *mat, const void *assocKey) {
    return objc_getAssociatedObject(mat, assocKey) != nil;
}
