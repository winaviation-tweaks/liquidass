#import "LGSharedDefs.h"
#import "LGSharedUI.h"
#import <CoreMotion/CoreMotion.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <unistd.h>
#import <stdatomic.h>

static const void *kLGOutsetKey = &kLGOutsetKey;
static const void *kLGRadiusKey = &kLGRadiusKey;

static NSDictionary<NSString *, id> *sLGGlassPreferences;

id LGGlassPreferenceValue(NSString *key) {
    if (!key.length) return nil;
    @synchronized([LGLiveBackdropView class]) {
        if (!sLGGlassPreferences) {
            sLGGlassPreferences = [NSDictionary dictionaryWithContentsOfFile:LGPreferencesPath()] ?: @{};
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

static double LGGlassNumber(NSString *key, double fallback) {
    id value = LGGlassPreferenceValue(key);
    double number = [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : fallback;
    return isfinite(number) ? number : fallback;
}

static BOOL LGIsClockType(NSString *filterType) {
    enum LGHostIdentifier identifier = LGHostIdentifierForFilterType(filterType.UTF8String);
    return identifier == LGHostIdentifierClock || identifier == LGHostIdentifierClockEditor;
}

static BOOL LGIsKeyboardType(NSString *filterType) {
    return LGHostIdentifierForFilterType(filterType.UTF8String) == LGHostIdentifierKeyboard;
}

// custom views share a host so each rule has its own prefix
static NSString *LGPreferencePrefixForFilterType(NSString *filterType) {
    NSString *custom = @"dylv.liquidglass.custom.";
    if ([filterType hasPrefix:custom] && filterType.length > custom.length)
        return [@"CustomViews.Rule." stringByAppendingString:[filterType substringFromIndex:custom.length]];
    const LGHostDefinition *host = LGHostDefinitionForFilterType(filterType.UTF8String);
    return host ? @(host->preferencePrefix) : nil;
}

static const NSInteger kLGDynamicRadiusSteps = 32;

static BOOL LGNeedsGaussianIdentityFallback(void) {
    return access(LG_ACCESSIBILITY_ROOT "/liquidass-gaussian-identity-state.bin",
                  F_OK) == 0;
}

static NSHashTable<LGLiveBackdropView *> *sLGAllGlasses;

static LGGlassRimMode LGGlassRimModeForFilterTypeRaw(NSString *type, BOOL defaultToNone) {
    const LGHostDefinition *host = LGHostDefinitionForFilterType(type.UTF8String);
    if (!host) return LGGlassRimModeGlass;
    NSString *hostPrefix = @(host->preferencePrefix);
    NSString *prefix = LGPreferencePrefixForFilterType(type);
    for (NSString *key in @[ [prefix stringByAppendingString:@".SpecularMode"], [hostPrefix stringByAppendingString:@".Specular.Mode"] ]) {
        NSUInteger mode = [@[ @"none", @"border", @"glass" ] indexOfObject:LGGlassPreferenceValue(key) ?: @""];
        if (mode != NSNotFound) return (LGGlassRimMode)mode;
    }
    // used to be an on/off switch
    id legacy = LGGlassPreferenceValue([prefix stringByAppendingString:@".SpecularEnabled"]);
    if (![legacy respondsToSelector:@selector(boolValue)])
        legacy = LGGlassPreferenceValue([hostPrefix stringByAppendingString:@".Specular.Enabled"]);
    BOOL hasLegacy = [legacy isKindOfClass:NSNumber.class];
    if ((hasLegacy && ![legacy boolValue]) || defaultToNone ||
        (!hasLegacy && host == &kLGHostRegistry[LGHostIdentifierCoverSheet])) return LGGlassRimModeNone;
    return host->specularOpacity <= 0.001f ? LGGlassRimModeBorder : LGGlassRimModeGlass;
}

static BOOL LGUsesExternalBorderForFilterType(NSString *type) {
    enum LGHostIdentifier identifier = LGHostIdentifierForFilterType(type.UTF8String);
    return identifier == LGHostIdentifierKeyboard ||
           identifier == LGHostIdentifierCoverSheet;
}

static BOOL LGUsesIOS27Specular(void) {
    NSString *type = LGGlassPreferenceValue(@"Renderer.SpecularType") ?: LGDefaultSpecularType;
    return [type isEqual:@"ios27"];
}

static LGGlassRimMode LGResolveGlassRimMode(NSString *type, BOOL defaultToNone) {
    LGGlassRimMode mode = LGGlassRimModeForFilterTypeRaw(type, defaultToNone);
    // the iso 26 glass specular dont suit the keyboard's screen edge shape so it gets the border
    if (mode == LGGlassRimModeGlass && !LGUsesIOS27Specular() &&
        [type isEqualToString:@(kLGHostRegistry[LGHostIdentifierKeyboard].filterType)]) return LGGlassRimModeBorder;
    return mode;
}

LGGlassRimMode LGGlassRimModeForFilterType(NSString *type) {
    return LGResolveGlassRimMode(type, NO);
}

static CMMotionManager *sLGMotionManager;
static NSOperationQueue *sLGMotionQueue;
static BOOL sLGMotionRunning;
static const CGFloat kLGIOS26SpecularAngle = -135.0 * M_PI / 180.0;
static CGFloat sLGSpecularAngle = kLGIOS26SpecularAngle;
static CGFloat sLGTargetSpecularAngle = kLGIOS26SpecularAngle;
static CGFloat sLGLastTargetSpecularAngle = kLGIOS26SpecularAngle;
static CGFloat sLGLastAppliedSpecularAngle = -100.0;
static CADisplayLink *sLGMotionDisplayLink;
static BOOL sLGMotionEnabled;
static CGFloat sLGMotionSensitivity = 2.0;

@interface LGLiveBackdropView ()
- (void)updateSpecular;
- (void)applySpecularAngle:(CGFloat)angle;
- (void)invalidateSpecularCache;
- (void)reapplyFilterForParameterReload;
+ (void)lg_motionTick:(CADisplayLink *)displayLink;
@end

static void LGReloadMotionHighlightPreferences(void) {
    id enabled = LGGlassPreferenceValue(@"Specular.Motion.Enabled");
    sLGMotionEnabled = !LGUsesIOS27Specular() && [enabled respondsToSelector:@selector(boolValue)] && [enabled boolValue];
    sLGMotionSensitivity = MAX(0.0, MIN(8.0, LGGlassNumber(@"Specular.Motion.Sensitivity", 2.0)));
    LGLog(@"motion highlights prefs enabled=%d sensitivity=%.2f", sLGMotionEnabled, sLGMotionSensitivity);
}

// 1 = full res capture
static CGFloat LGCaptureScale(NSString *filterType, CGSize size) {
    BOOL prefsControl = NO, customByDefault = NO;
    switch (LGHostIdentifierForFilterType(filterType.UTF8String)) {
        case LGHostIdentifierPrefsSlider: case LGHostIdentifierPrefsSwitch:
        case LGHostIdentifierPrefsButton: case LGHostIdentifierPrefsSegment:
            prefsControl = customByDefault = YES;
            break;
        case LGHostIdentifierClock: case LGHostIdentifierTextLoupe: case LGHostIdentifierCoverSheet:
        case LGHostIdentifierTabBar: case LGHostIdentifierTabBarSelection:
            customByDefault = YES;
            break;
        default: break;
    }
    NSString *prefix = LGPreferencePrefixForFilterType(filterType);
    id enabled = LGGlassPreferenceValue([prefix stringByAppendingString:@".CustomScaleEnabled"]);
    if (prefix && ([enabled respondsToSelector:@selector(boolValue)] ? [enabled boolValue] : customByDefault))
        return fmin(1.50, fmax(0.10, LGGlassNumber([prefix stringByAppendingString:@".CustomScale"], prefsControl ? 1.50 : 1.00)));
    CGFloat budget = fmin(32000.0, fmax(1000.0, LGGlassNumber(@"Global.ScaleBudget", 8000.0)));
    CGFloat area = size.width * size.height;
    return area <= 1.0 ? 0.75 : fmin(0.75, fmax(0.25, sqrt(budget / area)));
}

static void LGApplyMotionHighlightAngle(void) {
    if (sLGMotionDisplayLink.paused && fabs(sLGSpecularAngle - sLGLastAppliedSpecularAngle) < 0.001) return;
    sLGLastAppliedSpecularAngle = sLGSpecularAngle;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (LGLiveBackdropView *glass in sLGAllGlasses.allObjects) {
        UIWindow *window = glass.window;
        if (!window || glass.hidden || glass.alpha <= 0.01 || window.hidden || window.alpha <= 0.01 || CGRectIsEmpty(glass.bounds) ||
            !CGRectIntersectsRect(window.bounds, [glass convertRect:glass.bounds toView:nil])) continue;
        [glass applySpecularAngle:sLGSpecularAngle];
    }
    [CATransaction commit];
}

static CGFloat LGAngleDelta(CGFloat to, CGFloat from) { return atan2(sin(to - from), cos(to - from)); }

static void LGRefreshMotionHighlights(void) {
    if (!sLGMotionManager) return;
    if (!sLGMotionEnabled) {
        [sLGMotionManager stopDeviceMotionUpdates];
        [sLGMotionDisplayLink invalidate];
        sLGMotionDisplayLink = nil;
        sLGMotionRunning = NO;
        sLGSpecularAngle = sLGTargetSpecularAngle = LGUsesIOS27Specular() ? -M_PI_2 : kLGIOS26SpecularAngle;
        sLGLastAppliedSpecularAngle = -100.0;
        LGApplyMotionHighlightAngle();
        return;
    }
    if (sLGMotionRunning) return;
    sLGMotionRunning = YES;
    if (!sLGMotionQueue) {
        sLGMotionQueue = [NSOperationQueue new];
        sLGMotionQueue.maxConcurrentOperationCount = 1;
        sLGMotionQueue.qualityOfService = NSQualityOfServiceUtility;
    }
    sLGMotionDisplayLink = [CADisplayLink displayLinkWithTarget:LGLiveBackdropView.class selector:@selector(lg_motionTick:)];
    [sLGMotionDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    sLGMotionManager.deviceMotionUpdateInterval = 1.0 / 30.0;
    [sLGMotionManager startDeviceMotionUpdatesUsingReferenceFrame:CMAttitudeReferenceFrameXArbitraryZVertical
                                                          toQueue:sLGMotionQueue
                                                      withHandler:^(CMDeviceMotion *motion, NSError *error) {
        if (!motion || error || !sLGMotionEnabled) return;
        CMAttitude *attitude = motion.attitude;
        CGFloat tilt = attitude.roll * 1.2 + attitude.pitch * 1.2 + attitude.yaw;
        CGFloat target = kLGIOS26SpecularAngle + tilt * (sLGMotionSensitivity * 1.2);
        if (fabs(LGAngleDelta(target, sLGLastTargetSpecularAngle)) <= 0.001) return;
        sLGLastTargetSpecularAngle = sLGTargetSpecularAngle = target;
        if (sLGMotionDisplayLink.paused)
            dispatch_async(dispatch_get_main_queue(), ^{ sLGMotionDisplayLink.paused = NO; });
    }];
    LGLog(@"motion highlights started");
}

static void LGRegisterGlass(LGLiveBackdropView *view) {
    if (!sLGAllGlasses) {
        sLGAllGlasses = [NSHashTable weakObjectsHashTable];
        LGObserveDarwin(CFSTR("dylv.liquidglass/ParametersReloaded"), ^{
            LGInvalidateGlassPreferenceCache();
            NSArray<LGLiveBackdropView *> *glasses = sLGAllGlasses.allObjects;
            LGLog(@"render parameters ready; refreshing %lu live filters", (unsigned long)glasses.count);
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            for (LGLiveBackdropView *glass in glasses) [glass reapplyFilterForParameterReload];
            [CATransaction commit];
        });
        LGObserveDarwin(CFSTR("dylv.liquidglass/SpecularTypeChanged"), ^{
            LGInvalidateGlassPreferenceCache();
            LGReloadMotionHighlightPreferences();
            LGRefreshMotionHighlights();
            for (LGLiveBackdropView *glass in sLGAllGlasses.allObjects) [glass updateSpecular];
        });
    }
    [sLGAllGlasses addObject:view];
    if (sLGMotionManager || !LGIsSpringBoardProcess() || LGUsesIOS27Specular()) return;
    sLGMotionManager = [CMMotionManager new];
    LGObserveDarwin(LGPrefsChangedNotification, ^{
        LGInvalidateGlassPreferenceCache();
        LGReloadMotionHighlightPreferences();
        LGRefreshMotionHighlights();
        for (LGLiveBackdropView *glass in sLGAllGlasses.allObjects) {
            [glass invalidateSpecularCache];
            [glass reapplyFilterForParameterReload];
        }
    });
    LGReloadMotionHighlightPreferences();
    LGRefreshMotionHighlights();
}

static const CGFloat kLGIOS27EdgeWidth = 0.604;
static const CGFloat kLGIOS27FresnelGlowWidth = 7.5;
static NSArray *LGWhites(const CGFloat *alphas, NSUInteger count, CGFloat intensity) {
    NSMutableArray *colors = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++)
        [colors addObject:(id)[UIColor colorWithWhite:1.0 alpha:MIN(1.0, alphas[i] * intensity)].CGColor];
    return colors;
}

// brightest in the middle, used by specular and fresnel
static CAGradientLayer *LGSpecularRampLayer(CGFloat intensity) {
    static const CGFloat alphas[] = { 0.0, 0.0, 0.37, 0.70, 0.92, 1.0, 0.92, 0.70, 0.37, 0.0, 0.0 };
    CAGradientLayer *ramp = [CAGradientLayer layer];
    ramp.startPoint = CGPointMake(0.0, 0.5);
    ramp.endPoint = CGPointMake(1.0, 0.5);
    ramp.locations = @[ @0.0, @0.05, @0.18, @0.31, @0.41, @0.50, @0.59, @0.69, @0.82, @0.95, @1.0 ];
    ramp.colors = LGWhites(alphas, 11, intensity);
    return ramp;
}

// 1pt line along the edge
static CALayer *LGRimMask(void) {
    CALayer *mask = [CALayer layer];
    mask.borderColor = UIColor.whiteColor.CGColor;
    mask.borderWidth = 1.0;
    return mask;
}

static CGImageRef LGInwardGlowImage(CGSize canvas, CGFloat radius) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 64; });
    NSString *key = [NSString stringWithFormat:@"%.2f|%.2f|%.2f", canvas.width, canvas.height, radius];
    id cached = [cache objectForKey:key];
    if (cached) return (__bridge CGImageRef)cached;
    CGRect bounds = (CGRect){CGPointZero, canvas};
    UIGraphicsBeginImageContextWithOptions(canvas, NO, 1.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, 0.5, 0.5)
                                                     cornerRadius:MAX(0, radius - 0.5)];
    [[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:radius] addClip];
    CGContextSetShadowWithColor(context, CGSizeZero, 3.0, UIColor.whiteColor.CGColor);
    [UIColor.whiteColor setStroke];
    outline.lineWidth = 0.6;
    [outline stroke];
    CGImageRef image = UIGraphicsGetImageFromCurrentImageContext().CGImage;
    if (image) [cache setObject:(__bridge id)image forKey:key];
    UIGraphicsEndImageContext();
    return image;
}

@interface LGGlassRootLayer : CALayer
@property (nonatomic, weak) CALayer *lgClipTarget;
@end

@implementation LGGlassRootLayer {
    BOOL _lgClips;
}
- (BOOL)masksToBounds { return _lgClips; }
- (void)setMasksToBounds:(BOOL)clips {
    _lgClips = clips;
    self.lgClipTarget.masksToBounds = clips;
}
@end

@implementation LGLiveBackdropView {
    NSString        *_lgGroupName;
    NSString        *_lgUniqueGroupName;
    CAGradientLayer *_darkEdgeLayer;
    CALayer *_darkEdgeMask;
    CACornerMask _darkEdgeCorners;
    CAGradientLayer *_fresnelGlareLayer;
    CAGradientLayer *_fresnelGlareMask;
    CAGradientLayer *_specularLayer;
    CALayer         *_specularMask;
    CAGradientLayer *_specularCenterGlow;
    UIView           *_specularOverlay;
    CALayer         *_specularOverlayMask;
    CALayer         *_inwardGlowMask;
    CALayer         *_edge;
    CALayer         *_refractionLayer;
    LGBlurView      *_nativeBlurView;
    BOOL             _backdropConfigured;
    BOOL             _filterAttached;
    uint32_t         _lgId;
    CGFloat          _appliedScale;
    CGFloat          _appliedBackdropZoom;
    BOOL             _parameterRefreshVariant;
    NSInteger        _lastRadiusStep;
    CGFloat          _appliedSpecularOpacity;
    CGRect           _appliedLayoutBounds;
    CGRect           _appliedLayoutShape;
    CGFloat          _appliedLayoutRadius;
    BOOL             _hasAppliedLayout;
    BOOL              _specularModelIOS27;
    BOOL              _shaderRim;
    NSArray          *_specularInputs;      // what the highlight was last built from
#if TARGET_OS_SIMULATOR
    CALayer         *_simulatorTint;
#endif
}

- (LGGlassRimMode)lg_effectiveRimMode {
    NSNumber *override = self.lgSpecularEnabledOverride;
    if (override) return override.boolValue ? LGGlassRimModeGlass : LGGlassRimModeNone;
    return LGResolveGlassRimMode(_lgFilterType, _lgDefaultsToNoSpecular);
}

- (BOOL)lg_wantsShaderRim {
#if TARGET_OS_SIMULATOR && !defined(__x86_64__)
    return NO;
#else
    if (!LGUsesIOS27Specular()) return NO;
    const LGHostDefinition *host = LGHostDefinitionForFilterType(_lgFilterType.UTF8String);
    if (!host || LGIsClockType(_lgFilterType)) return NO;
    if ([self lg_effectiveRimMode] != LGGlassRimModeGlass) return NO;
    return !self.lgSpecularOpacityOverride || [_lgFilterType hasPrefix:@"dylv.liquidglass.custom."];
#endif
}

- (NSString *)lgEffectiveFilterType {
    if (!_lgFilterType.length)
        return [NSString stringWithUTF8String:kLGHostRegistry[LGHostIdentifierDefault].filterType];
    NSString *base = _lgFilterType;

    if (!LGIsClockType(base) && !CGRectIsEmpty(self.bounds)) {
        CGFloat shortest = MIN(CGRectGetWidth(self.bounds), CGRectGetHeight(self.bounds));
        CGFloat radius = LGIsKeyboardType(base) ? _lgShapeCornerRadius : self.layer.cornerRadius;
        CGFloat exact = MAX(0.0, MIN(0.5, radius / shortest)) * kLGDynamicRadiusSteps;
        NSInteger step = (NSInteger)llround(exact);
        if (_lastRadiusStep >= 0 && fabs(exact - (CGFloat)_lastRadiusStep) < 0.75)
            step = _lastRadiusStep;
        _lastRadiusStep = step;
        base = [base stringByAppendingFormat:@".r%ld", (long)step];
    }
    NSString *type = LGTraitsAreDark(self.traitCollection)
        ? [base stringByAppendingString:@".dark"] : base;
    if (_parameterRefreshVariant) type = [type stringByAppendingString:@".refresh"];
    if ([self lg_wantsShaderRim]) type = [type stringByAppendingString:@".s27"];
    return type;
}

+ (Class)layerClass {
    return LGGlassRootLayer.class;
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
    static uint32_t salt = 0;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ salt = arc4random(); });
    _lgUniqueGroupName = [NSString stringWithFormat:@"dylv.liquidglass.p%d.%08x.g%u",
                                                    getpid(), salt, _lgId];
    _lgGroupName = groupName.length ? [groupName copy] : _lgUniqueGroupName;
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
    if ([self.layer isKindOfClass:LGGlassRootLayer.class]) {
        ((LGGlassRootLayer *)self.layer).lgClipTarget = _refractionLayer;
        _refractionLayer.masksToBounds = self.layer.masksToBounds;
    }

    self.autoresizingMask       = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    LGRegisterGlass(self);
    [self applyFilters];
    return self;
}

+ (void)lg_motionTick:(CADisplayLink *)displayLink {
    CGFloat dt = displayLink.targetTimestamp > displayLink.timestamp
        ? displayLink.targetTimestamp - displayLink.timestamp : 1.0 / 60.0;
    CGFloat delta = LGAngleDelta(sLGTargetSpecularAngle, sLGSpecularAngle);
    BOOL settled = fabs(delta) < 0.001;
    sLGSpecularAngle = settled ? sLGTargetSpecularAngle : sLGSpecularAngle + delta * (1.0 - exp(-14.0 * dt));
    LGApplyMotionHighlightAngle();
    if (settled) displayLink.paused = YES;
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

- (void)setLgDefaultsToNoSpecular:(BOOL)defaultsToNoSpecular {
    if (_lgDefaultsToNoSpecular == defaultsToNoSpecular) return;
    _lgDefaultsToNoSpecular = defaultsToNoSpecular;
    [self updateSpecular];
}

- (void)setLgSpecularEnabledOverride:(NSNumber *)override {
    if (_lgSpecularEnabledOverride == override || [_lgSpecularEnabledOverride isEqual:override]) return;
    _lgSpecularEnabledOverride = [override copy];
    [self updateSpecular];
}

- (void)setLgSpecularOpacityOverride:(NSNumber *)override {
    if (_lgSpecularOpacityOverride == override || [_lgSpecularOpacityOverride isEqual:override]) return;
    _lgSpecularOpacityOverride = [override copy];
    [self invalidateSpecularCache];
}

- (void)setLgNativeBlurRadiusOverride:(NSNumber *)override {
    if (_lgNativeBlurRadiusOverride == override || [_lgNativeBlurRadiusOverride isEqual:override]) return;
    _lgNativeBlurRadiusOverride = [override copy];
    [self applyFilters];
}

- (CGFloat)lg_nativeBlurRadius {
    if (_lgNativeBlurRadiusOverride) return _lgNativeBlurRadiusOverride.doubleValue;
    const LGHostDefinition *host = _lgFilterType ? LGHostDefinitionForFilterType(_lgFilterType.UTF8String) : &kLGHostRegistry[LGHostIdentifierDefault];
    return host ? MAX(0.0, LGGlassNumber([@(host->preferencePrefix) stringByAppendingString:@".Blur"], host->blur)) : 0.0;
}

- (CGFloat)lg_screenScale {
    return self.window.screen.scale ?: LGMainScreen().scale;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // skip redundant passes while scrolling
    BOOL sameGeometry = _hasAppliedLayout &&
        CGRectEqualToRect(self.bounds, _appliedLayoutBounds) &&
        CGRectEqualToRect(_lgShapeRect, _appliedLayoutShape) &&
        fabs(_lgShapeCornerRadius - _appliedLayoutRadius) < 0.01;
    _appliedLayoutBounds = self.bounds;
    _appliedLayoutShape = _lgShapeRect;
    _appliedLayoutRadius = _lgShapeCornerRadius;
    _hasAppliedLayout = YES;
    if (sameGeometry) return;
    [self applyFilters];
    [self updateSpecular];
}

- (void)lgAnimateBoundsFromSize:(CGSize)size cornerRadius:(CGFloat)radius spring:(CASpringAnimation *)spring {
    if ((size.width <= 0.0 || size.height <= 0.0) || CGRectIsEmpty(self.bounds)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGRect startBounds = (CGRect){self.bounds.origin, size};
    if (_refractionLayer != self.layer) {
        _refractionLayer.frame = startBounds;
        _refractionLayer.cornerRadius = radius;
    }
    _nativeBlurView.layer.frame = startBounds;
    _nativeBlurView.layer.cornerRadius = radius;
#if TARGET_OS_SIMULATOR
    _simulatorTint.frame = startBounds;
    _simulatorTint.cornerRadius = radius;
#endif
    [self updateSpecularForBounds:startBounds cornerRadius:radius];

    NSMutableArray<CALayer *> *layers = [NSMutableArray arrayWithArray:self.layer.sublayers ?: @[]];
    for (NSUInteger i = 0; i < layers.count; i++) {
        CALayer *layer = layers[i];
        if (layer.mask) [layers addObject:layer.mask];
        [layers addObjectsFromArray:layer.sublayers ?: @[]];
    }
    NSArray<NSString *> *keys = @[@"bounds", @"position", @"cornerRadius"];
    NSMutableArray<NSArray *> *initial = [NSMutableArray arrayWithCapacity:layers.count];
    for (CALayer *layer in layers)
        [initial addObject:@[[NSValue valueWithCGRect:layer.bounds],
                             [NSValue valueWithCGPoint:layer.position], @(layer.cornerRadius)]];

    [self applyFilters];
    [self updateSpecular];
    for (NSUInteger i = 0; i < layers.count; i++) {
        CALayer *layer = layers[i];
        for (NSUInteger j = 0; j < keys.count; j++) {
            NSString *key = keys[j];
            NSString *animationKey = [@"lg.menu.geometry." stringByAppendingString:key];
            [layer removeAnimationForKey:animationKey];
            id from = initial[i][j];
            id to = [layer valueForKey:key];
            if (layer.hidden || [from isEqual:to] || UIAccessibilityIsReduceMotionEnabled()) continue;
            CASpringAnimation *animation = [spring copy];
            animation.keyPath = key;
            animation.fromValue = from;
            animation.toValue = to;
            [layer addAnimation:animation forKey:animationKey];
        }
    }
    [CATransaction commit];
}

- (void)updateNativeBlurOverlayWithRadius:(CGFloat)radius {
    if (_refractionLayer == self.layer) radius = 0.0;
    if (radius <= 0.0) {
        [_nativeBlurView removeFromSuperview];
        _nativeBlurView = nil;
        return;
    }

    if (!_nativeBlurView) {
        _nativeBlurView = [[LGBlurView alloc] initWithFrame:self.bounds blurRadius:radius];
        [self insertSubview:_nativeBlurView atIndex:0];
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _nativeBlurView.followsSurfaceLiquidity = LGHostDefinitionForFilterType(_lgFilterType.UTF8String) != NULL;
    _nativeBlurView.frame = self.bounds;
    _nativeBlurView.layer.cornerRadius = self.layer.cornerRadius;
    _nativeBlurView.layer.maskedCorners = self.layer.maskedCorners;
    _nativeBlurView.layer.cornerCurve = self.layer.cornerCurve;
    _nativeBlurView.clipsToBounds = YES;
    _nativeBlurView.blurRadius = radius;
    NSArray<CALayer *> *layers = self.layer.sublayers;
    NSUInteger blurIndex = [layers indexOfObjectIdenticalTo:_nativeBlurView.layer];
    if (blurIndex != NSNotFound &&
        (blurIndex + 1 >= layers.count || layers[blurIndex + 1] != _refractionLayer))
        [self.layer insertSublayer:_refractionLayer above:_nativeBlurView.layer];
    [CATransaction commit];
}

- (void)lg_shapeChanged {
    if (LGIsKeyboardType(_lgFilterType)) {
        _filterAttached = NO;
        [self applyFilters];
    }
    [self updateSpecular];
}

- (void)setLgShapeRect:(CGRect)rect {
    if (CGRectEqualToRect(_lgShapeRect, rect)) return;
    _lgShapeRect = rect;
    [self lg_shapeChanged];
}

- (void)setLgShapeCornerRadius:(CGFloat)radius {
    if (fabs(_lgShapeCornerRadius - radius) < 0.01) return;
    _lgShapeCornerRadius = radius;
    [self lg_shapeChanged];
}

- (void)lg_resetSpecular {
    _specularInputs = nil;
    _appliedSpecularOpacity = -1.0;
}

- (void)invalidateSpecularCache {
    [self lg_resetSpecular];
    [self updateSpecular];
}

- (void)lg_setRimRasterization:(NSNumber *)rasterize {
    CGRect screen = (self.window.screen ?: LGMainScreen()).bounds;
    BOOL enabled = rasterize.boolValue && CGRectGetWidth(self.bounds) * CGRectGetHeight(self.bounds) <=
        CGRectGetWidth(screen) * CGRectGetHeight(screen) * 0.25;
    void (^apply)(CALayer *) = ^(CALayer *layer) {
        if (layer.shouldRasterize == enabled) return;
        layer.rasterizationScale = [self lg_screenScale];
        layer.shouldRasterize = enabled;
    };
    apply(_specularLayer);
    apply(_specularCenterGlow);
    apply(_fresnelGlareLayer);
}

- (void)lg_layoutDarkEdge:(CGRect)shapeRect radius:(CGFloat)radius {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!_darkEdgeLayer) {
        _darkEdgeLayer = [CAGradientLayer layer];
        NSMutableArray *colors = [NSMutableArray array];
        for (NSNumber *alpha in @[ @0.24, @0.36, @0.48, @0.48, @0.36, @0.28 ])
            [colors addObject:(id)[UIColor colorWithWhite:0.0 alpha:alpha.doubleValue].CGColor];
        _darkEdgeLayer.colors = colors;
        _darkEdgeLayer.locations = @[@0.0, @0.15, @0.30, @0.70, @0.85, @1.0];
        _darkEdgeMask = [CALayer layer];
        _darkEdgeMask.borderColor = UIColor.blackColor.CGColor;
        _darkEdgeMask.borderWidth = kLGIOS27EdgeWidth;
        _darkEdgeMask.allowsEdgeAntialiasing = YES;
        _darkEdgeLayer.mask = _darkEdgeMask;
        _darkEdgeLayer.opacity = 0.75;
        _darkEdgeLayer.zPosition = 1.0;
        [self.layer addSublayer:_darkEdgeLayer];
    }
    CGFloat scale = [self lg_screenScale];
    CGFloat outset = kLGIOS27EdgeWidth * 0.5;
    CGRect frame = CGRectInset(shapeRect, -outset, -outset);
    radius += outset;
    _darkEdgeLayer.hidden = NO;
    if (CGRectEqualToRect(_darkEdgeLayer.frame, frame) &&
        _darkEdgeMask.cornerRadius == radius &&
        _darkEdgeMask.contentsScale == scale &&
        [_darkEdgeMask.cornerCurve isEqualToString:self.layer.cornerCurve] &&
        _darkEdgeCorners == self.layer.maskedCorners) {
        [CATransaction commit];
        return;
    }
    _darkEdgeLayer.frame = frame;
    _darkEdgeMask.frame = _darkEdgeLayer.bounds;
    _darkEdgeMask.contentsScale = scale;
    _darkEdgeMask.cornerRadius = radius;
    _darkEdgeMask.cornerCurve = self.layer.cornerCurve;
    _darkEdgeCorners = self.layer.maskedCorners;
    _darkEdgeMask.maskedCorners = _darkEdgeCorners;
    [CATransaction commit];
}

- (void)updateSpecular {
    [self updateSpecularForBounds:self.bounds cornerRadius:self.layer.cornerRadius];
}

- (void)updateSpecularForBounds:(CGRect)bounds cornerRadius:(CGFloat)cornerRadius {
    if (CGRectIsEmpty(bounds)) return;

    BOOL hasShape = !CGRectIsEmpty(_lgShapeRect);
    CGRect shapeRect = hasShape ? _lgShapeRect : bounds;
    CGFloat shapeRadius = hasShape ? _lgShapeCornerRadius : cornerRadius;
    BOOL ios27 = LGUsesIOS27Specular();
    if (ios27 != _specularModelIOS27) {
        _specularModelIOS27 = ios27;
        [self lg_resetSpecular];
        sLGSpecularAngle = sLGTargetSpecularAngle = sLGLastTargetSpecularAngle = ios27 ? -M_PI_2 : kLGIOS26SpecularAngle;
    }
    if (shapeRadius <= 0.0 && self.superview) shapeRadius = self.superview.layer.cornerRadius;
    CGFloat maxRadius = MIN(CGRectGetWidth(shapeRect), CGRectGetHeight(shapeRect)) * 0.5;
    shapeRadius = MIN(shapeRadius, maxRadius);
    BOOL circle = shapeRadius >= maxRadius - 1.5 && maxRadius > 0.0;
    if (circle && ![self.layer.cornerCurve isEqualToString:kCACornerCurveCircular])
        self.layer.cornerCurve = kCACornerCurveCircular;
    if (LGIsClockType(_lgFilterType)) return;

    LGGlassRimMode mode = [self lg_effectiveRimMode];
    const LGHostDefinition *host = LGHostDefinitionForFilterType(_lgFilterType.UTF8String);
    BOOL shaderRim = [self lg_wantsShaderRim];
    if (shaderRim != _shaderRim) {
        _shaderRim = shaderRim;
        [self lg_resetSpecular];
        _backdropConfigured = NO; // repick the capture group
        [self applyFilters]; // also switches .s27 and capture scale
    }
    BOOL glassRim = mode == LGGlassRimModeGlass && !shaderRim;
    BOOL border = mode == LGGlassRimModeBorder && !LGUsesExternalBorderForFilterType(_lgFilterType);
    _specularLayer.hidden = !glassRim;
    _specularOverlay.hidden = _fresnelGlareLayer.hidden = _specularCenterGlow.hidden = !(ios27 && glassRim);
    _edge.hidden = !border;
    if (shaderRim && host != &kLGHostRegistry[LGHostIdentifierPrefsButton]) [self lg_layoutDarkEdge:shapeRect radius:shapeRadius];
    else _darkEdgeLayer.hidden = !(ios27 && glassRim);

    CGFloat scale = MAX([self lg_screenScale], 1.0);
    if (border) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (!_edge) {
            _edge = [CALayer layer];
            _edge.zPosition = 1.0;
            _edge.borderColor = [UIColor colorWithWhite:1.0 alpha:0.42].CGColor;
            [self.layer addSublayer:_edge];
        }
        _edge.borderWidth = 1.0 / scale;
        _edge.frame = shapeRect;
        _edge.cornerRadius = shapeRadius;
        _edge.maskedCorners = self.layer.maskedCorners;
        _edge.cornerCurve = self.layer.cornerCurve;
        [CATransaction commit];
    }
    if (!glassRim) return;

    CGFloat alpha = 0.85;
    if (_lgSpecularOpacityOverride) alpha = _lgSpecularOpacityOverride.doubleValue;
    else if (host) alpha = LGGlassNumber([@(host->preferencePrefix) stringByAppendingString:@".SpecularOpacity"],
                                         host->specularOpacity > 0.001f ? host->specularOpacity : alpha);
    alpha *= 0.5 * fmin(2.0, fmax(0.0, LGGlassNumber(@"Specular.Brightness", 1.0)));
    alpha = fmax(0.0, fmin(1.0, alpha));

    NSArray *inputs = @[ [NSValue valueWithCGRect:bounds], [NSValue valueWithCGRect:shapeRect], @(shapeRadius), @(alpha),
                         @(scale), @(self.layer.maskedCorners), self.layer.cornerCurve ];
    if ([inputs isEqual:_specularInputs]) return;
    _specularInputs = inputs;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self lg_buildSpecularLayersForIOS27:ios27];
    if (fabs(_appliedSpecularOpacity - alpha) > 0.001) {
        _appliedSpecularOpacity = alpha;
        static const CGFloat ios27Lobes[] = { 0.48, 0.30, 0.16, 0.07, 0.01, 0.01, 0.07, 0.16, 0.30, 0.48 };
        static const CGFloat ios26Lobes[] = { 0.32, 0.28, 0.16, 0.04, 0.0, 0.0, 0.04, 0.16, 0.28, 0.32 };
        static const CGFloat glow[] = { 1.0, 0.96, 0.84, 0.62, 0.38, 0.15, 0.03, 0.0, 0.0, 0.03, 0.15, 0.38, 0.62, 0.84, 0.96, 1.0 };
        _specularLayer.colors = LGWhites(ios27 ? ios27Lobes : ios26Lobes, 10, ios27 ? alpha * 1.72 : alpha);
        _fresnelGlareLayer.colors = LGWhites(glow, 16, MIN(alpha * 0.80, 0.60));
    }

    CGFloat inset = MIN(0.5 / scale, MIN(CGRectGetWidth(shapeRect), CGRectGetHeight(shapeRect)) * 0.25);
    CGRect rim = CGRectInset(shapeRect, inset, inset);
    _specularLayer.frame = _specularCenterGlow.frame = rim;
    _specularCenterGlow.opacity = alpha;
    for (CALayer *mask in @[ _specularMask, _specularCenterGlow.mask ]) {
        mask.frame = (CGRect){CGPointZero, rim.size};
        mask.cornerRadius = MIN(MIN(CGRectGetWidth(rim), CGRectGetHeight(rim)) * 0.5, MAX(0.0, shapeRadius - inset));
        mask.maskedCorners = self.layer.maskedCorners;
        mask.cornerCurve = self.layer.cornerCurve;
    }
    if (ios27) {
        [self lg_layoutDarkEdge:shapeRect radius:shapeRadius];
        _specularOverlay.frame = _specularOverlayMask.frame = bounds;
        [self lg_layoutFresnelGlow:shapeRect radius:shapeRadius];
    }
    [CATransaction commit];
    [self applySpecularAngle:sLGSpecularAngle];
    [self lg_setRimRasterization:@NO];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(lg_setRimRasterization:) object:@YES];
    [self performSelector:@selector(lg_setRimRasterization:) withObject:@YES afterDelay:0.3];
}

- (void)lg_buildSpecularLayersForIOS27:(BOOL)ios27 {
    if (!_specularLayer) {
        _specularLayer = [CAGradientLayer layer];
        _specularLayer.zPosition = 2.0;
        _specularLayer.locations = @[ @0.0, @0.04, @0.08, @0.12, @0.16, @0.84, @0.88, @0.92, @0.96, @1.0 ];
        _specularLayer.mask = _specularMask = LGRimMask();
        _specularCenterGlow = LGSpecularRampLayer(0.60);
        _specularCenterGlow.zPosition = 2.5;
        _specularCenterGlow.mask = LGRimMask();
        _specularCenterGlow.hidden = !ios27;
        [self.layer addSublayer:_specularCenterGlow];
    }
    if (ios27 && !_specularOverlay) {
        _inwardGlowMask = [CALayer layer];
        _inwardGlowMask.contentsScale = 1.0;
        _fresnelGlareMask = LGSpecularRampLayer(1.0);
        _fresnelGlareMask.mask = _inwardGlowMask;
        _fresnelGlareLayer = [CAGradientLayer layer];
        _fresnelGlareLayer.zPosition = 1.0;
        _fresnelGlareLayer.masksToBounds = YES;
        _fresnelGlareLayer.mask = _fresnelGlareMask;
        _appliedSpecularOpacity = -1.0; // so the new layer gets colored
        _specularOverlayMask = [CALayer layer];
        [_specularOverlayMask addSublayer:_fresnelGlareLayer];
        _specularOverlay = [UIView new];
        _specularOverlay.userInteractionEnabled = NO;
        _specularOverlay.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.15];
        _specularOverlay.layer.zPosition = 2;
        _specularOverlay.layer.mask = _specularOverlayMask;
        [self addSubview:_specularOverlay];
    }
    CALayer *parent = ios27 ? _specularOverlayMask : self.layer;
    if (_specularLayer.superlayer != parent) [parent addSublayer:_specularLayer];
}

- (void)lg_layoutFresnelGlow:(CGRect)shapeRect radius:(CGFloat)radius {
    CGSize size = shapeRect.size;
    CGRect local = (CGRect){CGPointZero, size};
    _fresnelGlareLayer.frame = shapeRect;
    _fresnelGlareLayer.cornerRadius = radius;
    _fresnelGlareLayer.maskedCorners = self.layer.maskedCorners;
    _fresnelGlareMask.frame = local;
    CGFloat span = MIN(0.5, kLGIOS27FresnelGlowWidth / MAX(size.height, 1.0));
    static const CGFloat stops[] = { 0.0, 0.12, 0.25, 0.40, 0.58, 0.75, 0.90, 1.0 };
    NSMutableArray *locations = [NSMutableArray array];
    for (NSUInteger i = 0; i < 16; i++) [locations addObject:@(i < 8 ? span * stops[i] : 1.0 - span * stops[15 - i])];
    _fresnelGlareLayer.locations = locations;

    if (CGRectEqualToRect(_inwardGlowMask.frame, local) && _inwardGlowMask.cornerRadius == radius) return;
    _inwardGlowMask.frame = local;
    _inwardGlowMask.cornerRadius = radius;
    _inwardGlowMask.maskedCorners = self.layer.maskedCorners;
    // draw only the corners and stretch the middle
    CGFloat cap = ceil(radius * 1.6) + 8.0, sliced = cap * 2.0 + 1.0;
    BOOL sliceX = size.width > sliced, sliceY = size.height > sliced;
    CGSize canvas = CGSizeMake(sliceX ? sliced : size.width, sliceY ? sliced : size.height);
    _inwardGlowMask.contents = (__bridge id)LGInwardGlowImage(canvas, radius);
    _inwardGlowMask.contentsCenter = CGRectMake(sliceX ? cap / canvas.width : 0.0, sliceY ? cap / canvas.height : 0.0,
                                                sliceX ? 1.0 / canvas.width : 1.0, sliceY ? 1.0 / canvas.height : 1.0);
}

- (void)applySpecularAngle:(CGFloat)angle {
    CGFloat dx = _specularModelIOS27 ? 0.0 : cos(angle) * 0.5;
    CGFloat dy = _specularModelIOS27 ? -0.5 : sin(angle) * 0.5;
    _specularLayer.startPoint = CGPointMake(0.5 + dx, 0.5 + dy);
    _specularLayer.endPoint = CGPointMake(0.5 - dx, 0.5 - dy);
}

- (void)applyFilters {
    CGRect bounds = self.bounds;
    CGFloat cornerRadius = self.layer.cornerRadius;
    CALayer *layer = _refractionLayer;
    if (layer != self.layer) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        layer.frame = bounds;
        layer.cornerRadius = cornerRadius;
        layer.maskedCorners = self.layer.maskedCorners;
        layer.cornerCurve = self.layer.cornerCurve;
        layer.masksToBounds = self.layer.masksToBounds;
        [CATransaction commit];
    }
    Class backdropCls = NSClassFromString(@"CABackdropLayer");
    if (!backdropCls || ![layer isKindOfClass:backdropCls]) return;

#if TARGET_OS_SIMULATOR && !defined(__x86_64__)
    // other sim archs use the native one
    const LGHostDefinition *host = LGHostDefinitionForFilterType(_lgFilterType.UTF8String);
    BOOL zoomOnly = [_lgFilterType containsString:@".zoom"];
    [self updateNativeBlurOverlayWithRadius:[self lg_nativeBlurRadius]];
    CGRect shape = CGRectIsNull(_lgShapeRect) ? bounds : _lgShapeRect;
    CGFloat radius = CGRectIsNull(_lgShapeRect) ? cornerRadius : _lgShapeCornerRadius;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [layer setValue:@NO forKey:@"layerUsesCoreImageFilters"];
    [layer setValue:@YES forKey:@"windowServerAware"];
    [layer setValue:@1.0 forKey:@"scale"];
    if (!layer.filters.count && !zoomOnly) layer.filters = LGVibranceFilters(1.85, 1.06);
    layer.frame = shape;
    layer.cornerRadius = radius;
    layer.maskedCorners = self.layer.maskedCorners;
    layer.masksToBounds = YES;
    _nativeBlurView.frame = shape;
    _nativeBlurView.layer.cornerRadius = radius;
    _nativeBlurView.layer.maskedCorners = self.layer.maskedCorners;
    if (!_simulatorTint) {
        _simulatorTint = [CALayer layer];
        _simulatorTint.zPosition = 0.5;
        [self.layer addSublayer:_simulatorTint];
    }
    BOOL dark = LGTraitsAreDark(self.traitCollection);
    NSString *hex = nil;
    if (host && !zoomOnly) {
        NSString *key = [NSString stringWithFormat:@"%s.%@TintColor", host->preferencePrefix,
                         dark ? @"Dark" : @"Light"];
        id value = LGGlassPreferenceValue(key);
        hex = [value isKindOfClass:NSString.class] ? value
            : [NSString stringWithUTF8String:dark ? host->darkTintHex : host->lightTintHex];
    }
    _simulatorTint.backgroundColor = (hex ? LGColorFromRGBAHex(hex) : UIColor.clearColor).CGColor;
    _simulatorTint.frame = shape;
    _simulatorTint.cornerRadius = radius;
    _simulatorTint.maskedCorners = self.layer.maskedCorners;
    _simulatorTint.cornerCurve = self.layer.cornerCurve;
    [CATransaction commit];
    if (!_filterAttached) {
        _filterAttached = YES;
        [NSNotificationCenter.defaultCenter postNotificationName:@"LGLiveBackdropViewFilterDidAttach" object:self];
    }
    return;
#endif

    @try {

        if (!_backdropConfigured) {
            // these private flags keep capture in render server space
            [layer setValue:@NO  forKey:@"layerUsesCoreImageFilters"];
            [layer setValue:@NO forKey:@"windowServerAware"];
            // shared captures cover every member so the rim would be wrong
            [layer setValue:[self lg_wantsShaderRim] ? _lgUniqueGroupName : _lgGroupName forKey:@"groupName"];
            [layer setValue:@"dylv.liquidglass" forKey:@"groupNamespace"];

            [layer setValue:@YES forKey:@"ignoresScreenClip"];
            _backdropConfigured = YES;
        }

        // rim is 1pt, downscaling blurs it
        CGFloat wantScale = [self lg_wantsShaderRim] ? 1.0 : LGCaptureScale(_lgFilterType, bounds.size);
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
        [self updateNativeBlurOverlayWithRadius:[self lg_nativeBlurRadius]];

        if (_filterAttached && existing.count == 1) {
            NSString *type = nil;
            @try { type = [existing.firstObject valueForKey:@"type"]; } @catch (...) {}
            if ([type isEqualToString:wantType]) return;
        }
        id glassFilter = ((id (*)(id, SEL, NSString *))objc_msgSend)(
            NSClassFromString(@"CAFilter"), NSSelectorFromString(@"filterWithType:"), wantType);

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
        LGLog(@"[LGSB] applyFilters exception: %@", e.reason);
    }
}

- (void)reapplyFilterForParameterReload {

    _parameterRefreshVariant = !_parameterRefreshVariant;

    _appliedScale = -1.0;
    _filterAttached = NO;
    [self applyFilters];
    [self updateSpecular];
    [_nativeBlurView applyFilters];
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

static CGRect LGMaterialGlassFrame(UIView *mat, UIView *parent, UIEdgeInsets outset) {
    CGRect frame = mat.superview == parent ? mat.frame : [mat convertRect:mat.bounds toView:parent];
    return CGRectMake(frame.origin.x - outset.left, frame.origin.y - outset.top,
                      frame.size.width + outset.left + outset.right, frame.size.height + outset.top + outset.bottom);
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
    LGLiveBackdropView *glass = objc_getAssociatedObject(mat, assocKey);
    if (!glass) {
        glass = [[LGLiveBackdropView alloc] initWithFrame:LGMaterialGlassFrame(mat, parent, outset) groupName:groupName filterType:filterType];
        __weak LGLiveBackdropView *weakGlass = glass;
        for (NSNumber *delay in @[ @1.5, @3.0, @5.0, @8.0, @12.0 ])
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ [weakGlass applyFilters]; });
        objc_setAssociatedObject(mat, assocKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != parent) {
        if (mat.superview == parent) [parent insertSubview:glass aboveSubview:mat];
        else [parent insertSubview:glass atIndex:0];
    }
    objc_setAssociatedObject(glass, kLGOutsetKey, [NSValue valueWithUIEdgeInsets:outset], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(glass, kLGRadiusKey, @(cornerRadius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LGResyncGlassGeometry(mat, assocKey);
    glass.layer.cornerCurve   = kCACornerCurveContinuous;
    glass.layer.masksToBounds = YES;
}

void LGResyncGlassGeometry(UIView *mat, const void *assocKey) {
    LGLiveBackdropView *glass = objc_getAssociatedObject(mat, assocKey);
    if (!glass.superview) return;
    NSNumber *stored = objc_getAssociatedObject(glass, kLGRadiusKey);
    CGRect frame = LGMaterialGlassFrame(mat, glass.superview, [objc_getAssociatedObject(glass, kLGOutsetKey) UIEdgeInsetsValue]);
    CGFloat radius = stored && stored.doubleValue >= 0.0 ? stored.doubleValue : mat.layer.cornerRadius;
    if (!CGRectEqualToRect(glass.frame, frame)) glass.frame = frame;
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

@implementation LGSelectionLensView
- (instancetype)initWithFrame:(CGRect)frame groupName:(NSString *)groupName filterType:(NSString *)filterType {
    self = [super initWithFrame:frame groupName:groupName filterType:filterType];
    if (self) {
        self.zoomView = [[LGLiveBackdropView alloc] initWithFrame:frame groupName:nil
            filterType:[filterType stringByAppendingString:@".zoom"]];
        self.zoomView.lgNativeBlurRadiusOverride = @0.0;
        self.zoomView.lgSpecularEnabledOverride = @NO;
    }
    return self;
}
- (void)syncZoom {
    self.zoomView.bounds = self.bounds;
    self.zoomView.center = self.center;
    self.zoomView.layer.cornerRadius = self.layer.cornerRadius;
    self.zoomView.layer.maskedCorners = self.layer.maskedCorners;
    self.zoomView.layer.cornerCurve = self.layer.cornerCurve;
    self.zoomView.lgShapeRect = self.lgShapeRect;
    self.zoomView.lgShapeCornerRadius = self.lgShapeCornerRadius;
    CGRect shape = CGRectIsNull(self.lgShapeRect) ? self.bounds : self.lgShapeRect;
    CGFloat radius = CGRectIsNull(self.lgShapeRect) ? self.layer.cornerRadius : self.lgShapeCornerRadius;
    for (LGLiveBackdropView *view in @[self, self.zoomView]) {
        CAShapeLayer *mask = (CAShapeLayer *)view.layer.mask;
        if (!mask) {
            mask = [CAShapeLayer layer];
            mask.fillColor = UIColor.whiteColor.CGColor;
            view.layer.mask = mask;
        }
        mask.frame = view.bounds;
        mask.path = [UIBezierPath bezierPathWithRoundedRect:shape cornerRadius:radius].CGPath;
        [view applyFilters];
    }
}
- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    if (self.superview) [self.superview insertSubview:self.zoomView belowSubview:self];
    else [self.zoomView removeFromSuperview];
}
- (void)setHidden:(BOOL)hidden {
    [super setHidden:hidden];
    self.zoomView.hidden = hidden;
}
- (void)setAlpha:(CGFloat)alpha {
    [super setAlpha:alpha];
    self.zoomView.alpha = alpha;
}
- (void)setTransform:(CGAffineTransform)transform {
    [super setTransform:transform];
    self.zoomView.transform = transform;
}
- (void)moveToFront {
    [self.superview bringSubviewToFront:self.zoomView];
    [self.superview bringSubviewToFront:self];
}
- (void)removeFromSuperview {
    [self.zoomView removeFromSuperview];
    [super removeFromSuperview];
}
- (void)dealloc {
    [self.zoomView removeFromSuperview];
}
@end
