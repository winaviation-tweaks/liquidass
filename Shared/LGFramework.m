#import "LGSharedUI.h"
#import "LGSharedDefs.h"
#import <objc/message.h>

static void LGTraceRelease(UIView *view, NSString *phase, NSString *detail) {
    if (!LGDebugLoggingEnabled()) return;
    static NSUInteger count;
    if (count++ >= 400) return;
    NSMutableString *out = [NSMutableString stringWithFormat:@"[MOTION-RELEASE] time=%.6f process=%@ phase=%@ view=%p class=%@ window=%p animationsEnabled=%d reduceMotion=%d actionsDisabled=%d frame=%@ %@", CACurrentMediaTime(), NSProcessInfo.processInfo.processName, phase, view, NSStringFromClass(view.class), view.window, UIView.areAnimationsEnabled, UIAccessibilityIsReduceMotionEnabled(), CATransaction.disableActions, NSStringFromCGRect(view.frame), detail ?: @""];
    NSMutableArray<CALayer *> *layers = [NSMutableArray arrayWithObject:view.layer];
    for (NSUInteger i = 0; i < layers.count && i < 12; i++) {
        CALayer *layer = layers[i];
        CALayer *shown = layer.presentationLayer;
        CATransform3D t = layer.transform, p = shown.transform;
        CATransform3D st = layer.sublayerTransform, sp = shown.sublayerTransform;
        [out appendFormat:@"\n layer=%p class=%@ delegate=%@ bounds=%@ pos=%@ opacity=%g hidden=%d keys=%@ transform=[%.4f,%.4f %.3f,%.3f] presented=[%.4f,%.4f %.3f,%.3f] sublayer=[%.4f,%.4f %.3f,%.3f] presentedSublayer=[%.4f,%.4f %.3f,%.3f]", layer, NSStringFromClass(layer.class), NSStringFromClass([layer.delegate class]), NSStringFromCGRect(layer.bounds), NSStringFromCGPoint(layer.position), layer.opacity, layer.hidden, layer.animationKeys, t.m11,t.m22,t.m41,t.m42,p.m11,p.m22,p.m41,p.m42,st.m11,st.m22,st.m41,st.m42,sp.m11,sp.m22,sp.m41,sp.m42];
        [layers addObjectsFromArray:layer.sublayers ?: @[]];
    }
    LGLog(@"%@", out);
}

static void LGTraceReleaseFrames(UIView *view) {
    if (!LGDebugLoggingEnabled()) return;
    __weak UIView *weakView = view;
    for (NSNumber *delay in @[@.05, @.15, @.35, @.65]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *current = weakView;
            if (current) LGTraceRelease(current, @"release-frame", [NSString stringWithFormat:@"delay=%@", delay]);
        });
    }
}

static void LGAddLayerReleaseSpring(CALayer *layer, NSString *key, CATransform3D target) {
    CALayer *shown = layer.presentationLayer ?: layer;
    CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:key];
    spring.fromValue = [shown valueForKey:key];
    spring.toValue = [NSValue valueWithCATransform3D:target];
    spring.mass = 1.0;
    CGFloat omega = 2.0 * M_PI / .26;
    spring.stiffness = omega * omega;
    spring.damping = 2.0 * .44 * omega;
    spring.initialVelocity = 1.8;
    spring.duration = .52;
    [layer setValue:spring.toValue forKey:key];
    if (!UIAccessibilityIsReduceMotionEnabled())
        [layer addAnimation:spring forKey:[@"lg.release." stringByAppendingString:key]];
}

CGFloat LGBlurRadiusWithLiquidity(CGFloat radius) {
    id value = LGGlassPreferenceValue(@"Global.Liquidity");
    CGFloat multiplier = [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : 0.7;
    if (!isfinite(multiplier)) multiplier = 0.7;
    return radius * fmin(2.0, fmax(0.1, multiplier));
}

CGAffineTransform LGButtonDragTransform(CGPoint delta, CGSize size) {
    if (!isfinite(size.width) || !isfinite(size.height) ||
        !isfinite(delta.x) || !isfinite(delta.y) ||
        size.width <= 0.0 || size.height <= 0.0) return CGAffineTransformIdentity;
    CGFloat distance = hypot(delta.x, delta.y);
    CGFloat travel = 0.05 * distance * distance / (distance + 180.0);
    CGFloat shift = 80.0 * tanh(travel / 80.0);
    CGFloat shiftX = distance > 0.0 ? shift * delta.x / distance : 0.0;
    CGFloat shiftY = distance > 0.0 ? shift * delta.y / distance : 0.0;
    CGFloat pressScale = 1.0 + 12.0 / size.height;
    CGFloat deformation = 0.55 * (fabs(shiftX) - fabs(shiftY));
    CGFloat limit = fmin(size.width, size.height) * pressScale * 0.45;
    deformation = fmin(limit, fmax(-limit, deformation));
    CGFloat scaleX = pressScale + deformation / size.width;
    CGFloat scaleY = pressScale - deformation / size.height;
    return CGAffineTransformMake(scaleX, 0.0, 0.0, scaleY, shiftX, shiftY);
}

CGAffineTransform LGSurfaceDragTransform(CGPoint delta, CGSize size) {
    if (size.width <= 0.0 || size.height <= 0.0) return CGAffineTransformIdentity;
    CGSize buttonSize = CGSizeMake(fmax(44.0, size.width), fmax(44.0, size.height));
    const CGFloat stretchGain = 1.8;
    const CGFloat travelGain = 0.35;
    CGAffineTransform motion = LGButtonDragTransform(
        CGPointMake(delta.x * stretchGain, delta.y * stretchGain), buttonSize);
    CGFloat strength = fmin(1.0, 160.0 / sqrt(size.width * size.height));
    CGFloat base = LGButtonDragTransform(CGPointZero, buttonSize).a;
    CGFloat press = 1.0 + (base - 1.0) * strength * 0.1;
    CGFloat scaleX = press * pow(motion.a / base, strength);
    return CGAffineTransformMake(scaleX, 0.0, 0.0, press * press / scaleX,
                                 motion.tx * strength * travelGain,
                                 motion.ty * strength * travelGain);
}

static void *kLGSurfaceMotionKey = &kLGSurfaceMotionKey;

@interface LGSurfaceMotion : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *view;
@property (nonatomic, strong) UILongPressGestureRecognizer *gesture;
@property (nonatomic, assign) CGPoint startPoint;
@property (nonatomic, assign) CATransform3D originalTransform;
@property (nonatomic, assign) BOOL originalClipping;
@property (nonatomic, assign) BOOL hasOriginalState;
@property (nonatomic, copy) BOOL (^enabled)(void);
@property (nonatomic, strong) LGVibranceGlowView *glow;
@property (nonatomic, assign) CGFloat pressScale;
@property (nonatomic, assign) BOOL tracking;
@property (nonatomic, copy) void (^pressHandler)(BOOL pressed);
@end

LGLiveBackdropView *LGFindSurfaceGlass(UIView *view) {
    if ([view isKindOfClass:LGLiveBackdropView.class]) return (LGLiveBackdropView *)view;
    return (LGLiveBackdropView *)LGFindDescendant(view, ^BOOL(UIView *child) { return [child isKindOfClass:LGLiveBackdropView.class]; });
}

static LGSurfaceMotion *LGMotionOf(UIView *view) { return objc_getAssociatedObject(view, kLGSurfaceMotionKey); }
@implementation LGSurfaceMotion
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    return gesture.view == self.view || CGRectContainsPoint(self.view.bounds, [touch locationInView:self.view]);
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
- (void)handleGesture:(UIGestureRecognizer *)gesture {
    UIView *view = self.view;
    if (!view) return;
    if (!self.enabled()) {
        LGTraceRelease(view, @"surface-disabled", [NSString stringWithFormat:@"gestureState=%ld", (long)gesture.state]);
        LGRemoveSurfaceMotion(view);
        return;
    }
    CGPoint point = [gesture locationInView:view];
    BOOL beginning = gesture.state == UIGestureRecognizerStateBegan ||
        (gesture.state == UIGestureRecognizerStateChanged && !self.hasOriginalState);
    if (beginning) {
        [view.layer removeAnimationForKey:@"lg.release.sublayerTransform"];
        LGTraceRelease(view, @"surface-begin", [NSString stringWithFormat:@"gesture=%@ state=%ld original=%d", NSStringFromClass(gesture.class), (long)gesture.state, self.hasOriginalState]);
        if (!self.hasOriginalState) {
            self.originalTransform = view.layer.sublayerTransform;
            self.originalClipping = view.clipsToBounds;
            self.hasOriginalState = YES;
        }
        self.startPoint = point;
        self.tracking = YES;
        if (self.pressHandler) self.pressHandler(YES);
        if (!UIAccessibilityIsReduceMotionEnabled()) view.clipsToBounds = NO;
        [self.glow showAtPoint:[self.glow convertPoint:point fromView:view]];
    }
    if (gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged) {
        CGPoint delta = CGPointMake(point.x - self.startPoint.x, point.y - self.startPoint.y);
        CGAffineTransform motion = LGSurfaceDragTransform(delta, view.bounds.size);
        if (self.pressScale > 0.0) {
            CGFloat ratio = self.pressScale / LGSurfaceDragTransform(CGPointZero, view.bounds.size).a;
            motion.a *= ratio;
            motion.d *= ratio;
        }
        CATransform3D transform = UIAccessibilityIsReduceMotionEnabled() ? self.originalTransform :
            CATransform3DConcat(self.originalTransform, CATransform3DMakeAffineTransform(motion));
        if (beginning) {
            [UIView animateWithDuration:0.18 delay:0.0 usingSpringWithDamping:0.55 initialSpringVelocity:1.2
                options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                animations:^{
                    view.layer.sublayerTransform = transform;
                } completion:nil];
        } else {
            view.layer.sublayerTransform = transform;
            [self.glow moveToPoint:[self.glow convertPoint:point fromView:view]];
        }
    } else if (self.hasOriginalState) {
        LGTraceRelease(view, @"surface-release", [NSString stringWithFormat:@"gesture=%@ state=%ld tracking=%d", NSStringFromClass(gesture.class), (long)gesture.state, self.tracking]);
        LGTraceReleaseFrames(view);
        if (self.tracking) {
            self.tracking = NO;
            if (self.pressHandler) self.pressHandler(NO);
        }
        [self.glow hideGlow];
        CATransform3D transform = self.originalTransform;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [CATransaction setCompletionBlock:^{
            LGTraceRelease(view, @"surface-completion", [NSString stringWithFormat:@"gestureState=%ld tracking=%d", (long)gesture.state, self.tracking]);
            if (!self.tracking) {
                view.clipsToBounds = self.originalClipping;
                self.hasOriginalState = NO;
            }
        }];
        LGAddLayerReleaseSpring(view.layer, @"sublayerTransform", transform);
        [CATransaction commit];
    }
}
@end

void LGInstallSurfaceMotion(UIView *view, UIView *touchHost, BOOL (^enabled)(void)) {
    LGSurfaceMotion *existing = LGMotionOf(view);
    if (existing && existing.gesture.view != touchHost) LGRemoveSurfaceMotion(view);
    else if (existing) return;
    if (!enabled || !view.window || !touchHost) return;
    LGSurfaceMotion *motion = [LGSurfaceMotion new];
    motion.view = view;
    motion.enabled = enabled;
    UILongPressGestureRecognizer *gesture = [[UILongPressGestureRecognizer alloc]
        initWithTarget:motion action:@selector(handleGesture:)];
    gesture.minimumPressDuration = 0.0;
    gesture.allowableMovement = CGFLOAT_MAX;
    gesture.cancelsTouchesInView = NO;
    gesture.delaysTouchesBegan = NO;
    gesture.delaysTouchesEnded = NO;
    gesture.delegate = motion;
    motion.gesture = gesture;
    [touchHost addGestureRecognizer:gesture];
    objc_setAssociatedObject(view, kLGSurfaceMotionKey, motion, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void LGUpdateSurfaceMotion(UIView *view, UIGestureRecognizer *gesture) { if (gesture) [LGMotionOf(view) handleGesture:gesture]; }
void LGSetSurfaceGlow(UIView *view, LGVibranceGlowView *glow) { LGMotionOf(view).glow = glow; }
void LGSetSurfacePressScale(UIView *view, CGFloat scale) { LGMotionOf(view).pressScale = scale; }
void LGSetSurfacePressHandler(UIView *view, void (^handler)(BOOL pressed)) { LGMotionOf(view).pressHandler = handler; }
BOOL LGSurfaceMotionIsTracking(UIView *view) { return LGMotionOf(view).tracking; }

void LGRemoveSurfaceMotion(UIView *view) {
    LGSurfaceMotion *motion = LGMotionOf(view);
    if (!motion) return;
    [motion.glow stopGlow];
    objc_setAssociatedObject(view, kLGSurfaceMotionKey, nil, OBJC_ASSOCIATION_ASSIGN);
    if (motion.tracking) {
        motion.tracking = NO;
        if (motion.pressHandler) motion.pressHandler(NO);
    }
    [motion.gesture.view removeGestureRecognizer:motion.gesture];
    [motion.glow removeFromSuperview];
    if (motion.hasOriginalState) {
        [view.layer removeAnimationForKey:@"sublayerTransform"];
        view.layer.sublayerTransform = motion.originalTransform;
        view.clipsToBounds = motion.originalClipping;
    }
}

CGRect LGSearchPillFrame(CGRect column, UIEdgeInsets safeArea, CGRect keyboard) {
    CGRect available = UIEdgeInsetsInsetRect(column, safeArea);
    CGFloat bottom = CGRectGetMaxY(available) - 12.0;
    CGRect overlap = CGRectIntersection(column, keyboard);
    if (!CGRectIsNull(overlap) && CGRectGetHeight(overlap) > 0.0 &&
        CGRectGetMaxY(overlap) >= CGRectGetMaxY(column))
        bottom = MIN(bottom, CGRectGetMinY(overlap) - 12.0);
    return CGRectMake(CGRectGetMinX(available) + 16.0,
        MAX(CGRectGetMinY(available), bottom - 48.0), MAX(0.0, available.size.width - 32.0), 48.0);
}

CGRect LGSearchPillBottomFadeFrame(CGRect bounds, CGRect search) {
    CGFloat top = MAX(CGRectGetMinY(bounds), CGRectGetMinY(search) - 20.0);
    return CGRectMake(CGRectGetMinX(bounds), top, bounds.size.width, MAX(0.0, CGRectGetMaxY(bounds) - top));
}

CGFloat LGSearchPillContentInset(CGRect bounds, CGRect search, CGFloat safeBottom) {
    return MAX(0.0, CGRectGetMaxY(bounds) - CGRectGetMinY(search) - safeBottom + 12.0);
}

static UIView *LGSearchFieldBacking(UITextField *field) {
    SEL selector = NSSelectorFromString(@"_backgroundView");
    id backing = [field respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(field, selector) : nil;
    return [backing isKindOfClass:UIView.class] ? backing : nil;
}

@implementation LGSearchPillView {
    LGLiveBackdropView *_glass;
    UIImage *_emptyBackground;
    UIImage *_originalBackground;
    UIFont *_originalFont;
    UIColor *_originalFieldBackground;
    UIView *_originalBacking;
    BOOL _originalBackingHidden;
    UISearchBarStyle _originalStyle;
    CGAffineTransform _originalTransform;
    CGFloat _originalAlpha;
    BOOL _originalHidden;
}
- (instancetype)initWithSearchBar:(UISearchBar *)searchBar {
    self = [super initWithFrame:CGRectZero];
    if (!self || !searchBar) return nil;
    _searchBar = searchBar;
    _glassEnabled = YES;
    _emptyBackground = [UIImage new];
    _originalBackground = searchBar.backgroundImage;
    _originalStyle = searchBar.searchBarStyle;
    _originalTransform = searchBar.transform;
    _originalAlpha = searchBar.alpha;
    _originalHidden = searchBar.hidden;
    _originalFont = searchBar.searchTextField.font;
    _originalFieldBackground = searchBar.searchTextField.backgroundColor;
    _originalBacking = LGSearchFieldBacking(searchBar.searchTextField);
    _originalBackingHidden = _originalBacking.hidden;
    self.layer.cornerRadius = 24.0;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    [self addSubview:searchBar];
    [self refreshAppearance];
    return self;
}
- (void)setGlassEnabled:(BOOL)glassEnabled {
    if (_glassEnabled == glassEnabled) return;
    _glassEnabled = glassEnabled;
    [self setNeedsLayout];
}
- (void)refreshAppearance {
    if (!CGAffineTransformIsIdentity(self.searchBar.transform)) self.searchBar.transform = CGAffineTransformIdentity;
    if (self.searchBar.hidden) self.searchBar.hidden = NO;
    if (self.searchBar.alpha != 1.0) self.searchBar.alpha = 1.0;
    if (self.searchBar.searchBarStyle != UISearchBarStyleMinimal)
        self.searchBar.searchBarStyle = UISearchBarStyleMinimal;
    if (self.searchBar.backgroundImage != _emptyBackground) self.searchBar.backgroundImage = _emptyBackground;
    UITextField *field = self.searchBar.searchTextField;
    UIFont *font = [UIFont systemFontOfSize:20.0];
    if (![field.font isEqual:font]) field.font = font;
    field.backgroundColor = UIColor.clearColor;
    LGSearchFieldBacking(field).hidden = YES;
}
- (void)restoreAppearance {
    self.searchBar.searchBarStyle = _originalStyle;
    self.searchBar.transform = _originalTransform;
    self.searchBar.alpha = _originalAlpha;
    self.searchBar.hidden = _originalHidden;
    self.searchBar.backgroundImage = _originalBackground;
    self.searchBar.searchTextField.font = _originalFont;
    self.searchBar.searchTextField.backgroundColor = _originalFieldBackground;
    _originalBacking.hidden = _originalBackingHidden;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.glassEnabled && !_glass) {
        _glass = [[LGLiveBackdropView alloc] initWithFrame:self.bounds groupName:nil filterType:LGFilterTypeForHostPrefix(@"Spotlight")];
        if (_glass) [self insertSubview:_glass atIndex:0];
    }
    _glass.hidden = !self.glassEnabled;
    _glass.frame = self.bounds;
    _glass.layer.cornerRadius = CGRectGetHeight(self.bounds) * 0.5;
    _glass.layer.cornerCurve = kCACornerCurveContinuous;
    self.backgroundColor = _glass && self.glassEnabled ? UIColor.clearColor : UIColor.secondarySystemGroupedBackgroundColor;
    CGRect frame = CGRectInset(self.bounds, 8.0, 0.0);
    if (!CGRectEqualToRect(self.searchBar.frame, frame)) self.searchBar.frame = frame;
    [self refreshAppearance];
}
@end

static id LGAmountFilter(NSString *type, CGFloat amount) {
    id filter = nil;
    @try {
        filter = ((id (*)(id, SEL, NSString *))objc_msgSend)(NSClassFromString(@"CAFilter"), NSSelectorFromString(@"filterWithType:"), type);
        [filter setValue:@(amount) forKey:@"inputAmount"];
    } @catch (__unused NSException *exception) {}
    return filter;
}

NSArray *LGVibranceFilters(CGFloat saturation, CGFloat contrast) {
    NSMutableArray *filters = [NSMutableArray array];
    id saturate = LGAmountFilter(@"colorSaturate", saturation), contrasted = LGAmountFilter(@"colorContrast", contrast);
    if (saturate) [filters addObject:saturate];
    if (contrasted) [filters addObject:contrasted];
    return filters;
}

@implementation LGVibranceView {
    CGSize _baseSize;
    CGFloat _saturation;
    CGFloat _contrast;
    NSArray *_filters;
    BOOL _backdropConfigured;
}
+ (Class)layerClass {
    return NSClassFromString(@"CABackdropLayer") ?: CALayer.class;
}
- (instancetype)initWithFrame:(CGRect)frame {
    return [self initWithFrame:frame saturation:1.85 contrast:1.06];
}
- (instancetype)initWithFrame:(CGRect)frame saturation:(CGFloat)saturation contrast:(CGFloat)contrast {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _baseSize = frame.size;
    _saturation = saturation;
    _contrast = contrast;
    _captureScale = 1.0;
    self.userInteractionEnabled = NO;
    self.backgroundColor = UIColor.clearColor;
    self.opaque = NO;
    self.clipsToBounds = YES;
    self.layer.cornerRadius = frame.size.height * 0.5;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    [self applyFilters];
    return self;
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self applyFilters];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [self applyFilters];
}
- (void)setCaptureScale:(CGFloat)captureScale {
    if (!isfinite(captureScale) || captureScale <= 0.0) return;
    if (fabs(_captureScale - captureScale) < 0.001) return;
    _captureScale = captureScale;
    _backdropConfigured = NO;
    [self applyFilters];
}
- (void)setBrightness:(CGFloat)brightness {
    if (fabs(_brightness - brightness) < 0.001) return;
    _brightness = brightness;
    _filters = nil;
    [self applyFilters];
}
- (void)applyFilters {
    Class backdrop = NSClassFromString(@"CABackdropLayer");
    if (!backdrop || ![self.layer isKindOfClass:backdrop]) return;
    @try {
        if (!_backdropConfigured) {
            [self.layer setValue:@NO forKey:@"layerUsesCoreImageFilters"];
            [self.layer setValue:@YES forKey:@"windowServerAware"];
            [self.layer setValue:@(_captureScale) forKey:@"scale"];
            _backdropConfigured = YES;
        }
        if (!_filters.count) {
            NSMutableArray *filters = [LGVibranceFilters(_saturation, _contrast) mutableCopy];
            if (fabs(_brightness) > 0.001) {
                id filter = LGAmountFilter(@"colorBrightness", _brightness);
                if (filter) [filters addObject:filter];
            }
            _filters = [filters copy];
        }
        if (_filters.count && ![self.layer.filters isEqualToArray:_filters]) self.layer.filters = _filters;
    } @catch (__unused NSException *exception) {}
}
- (void)updateShapeForBounds:(CGRect)bounds {
    _baseSize = bounds.size;
    self.frame = bounds;
    [self updateShapeWithScale:1.0 stretchX:1.0 stretchY:1.0 shiftX:0.0 shiftY:0.0];
}
- (void)updateShapeWithScale:(CGFloat)baseScale stretchX:(CGFloat)stretchX stretchY:(CGFloat)stretchY
                    shiftX:(CGFloat)shiftX shiftY:(CGFloat)shiftY {
    CGSize size = self.superview ? self.superview.bounds.size : _baseSize;
    CGFloat width = size.width > 0.0 ? size.width : 60.0;
    CGFloat height = size.height > 0.0 ? size.height : 60.0;
    self.bounds = CGRectMake(0.0, 0.0, width * baseScale * stretchX, height * baseScale * stretchY);
    self.center = CGPointMake(width * 0.5 + shiftX, height * 0.5 + shiftY);
    self.layer.cornerRadius = CGRectGetHeight(self.bounds) * 0.5;
}
@end

UIImage *LGCreateRadialGlowImage(CGFloat diameter, NSArray *colors, const CGFloat *locations) {
    if (!(diameter > 0.0) || colors.count < 2 || !locations) return nil;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(diameter, diameter), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context) { UIGraphicsEndImageContext(); return nil; }
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColors(colorSpace, (__bridge CFArrayRef)colors, locations);
    if (gradient) {
        CGPoint center = CGPointMake(diameter * 0.5, diameter * 0.5);
        CGContextDrawRadialGradient(context, gradient, center, 0.0, center, diameter * 0.5,
                                   kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(gradient);
    }
    CGColorSpaceRelease(colorSpace);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

@implementation LGBlurView {
    id _blurFilter;
    CGFloat _appliedBlurRadius;
    BOOL _backdropConfigured;
}

+ (Class)layerClass {
    return NSClassFromString(@"CABackdropLayer") ?: CALayer.class;
}

- (instancetype)initWithFrame:(CGRect)frame blurRadius:(CGFloat)radius {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _blurRadius = radius;
    _qualityScale = 0.35;
    @try { [self.layer setValue:@YES forKey:@"ignoresScreenClip"]; }
    @catch (__unused NSException *exception) {}

    self.userInteractionEnabled = NO;
    self.backgroundColor = UIColor.clearColor;
    self.opaque = NO;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    [self applyFilters];
    return self;
}

- (void)setCornerRadius:(CGFloat)cornerRadius {
    _cornerRadius = cornerRadius;
    self.layer.cornerRadius = cornerRadius;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.masksToBounds = YES;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self applyFilters];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self applyFilters];
}

- (void)setBlurRadius:(CGFloat)blurRadius {
    if (fabs(_blurRadius - blurRadius) <= 0.01) return;
    _blurRadius = blurRadius;
    [self applyFilters];
}

- (void)setFollowsSurfaceLiquidity:(BOOL)followsSurfaceLiquidity {
    if (_followsSurfaceLiquidity == followsSurfaceLiquidity) return;
    _followsSurfaceLiquidity = followsSurfaceLiquidity;
    [self applyFilters];
}

- (void)applyFilters {
    Class backdrop = NSClassFromString(@"CABackdropLayer");
    if (!backdrop || ![self.layer isKindOfClass:backdrop]) return;
    @try {
        if (self.blurRadius <= 0.0) {
            if (self.layer.filters.count) self.layer.filters = nil;
            return;
        }
        if (!_backdropConfigured) {
            [self.layer setValue:@NO forKey:@"layerUsesCoreImageFilters"];
            [self.layer setValue:@YES forKey:@"windowServerAware"];
            if (![self.layer valueForKey:@"groupName"])
                [self.layer setValue:NSUUID.UUID.UUIDString forKey:@"groupName"];
            _backdropConfigured = YES;
        }
        CGFloat radius = self.followsSurfaceLiquidity ? LGBlurRadiusWithLiquidity(self.blurRadius) : self.blurRadius;
        BOOL changed = !_blurFilter || fabs(_appliedBlurRadius - radius) > 0.001;
        if (changed) {
            id filter = ((id (*)(id, SEL, NSString *))objc_msgSend)(NSClassFromString(@"CAFilter"), NSSelectorFromString(@"filterWithName:"), @"gaussianBlur");
            if (!filter) return;
            [filter setValue:@(radius) forKey:@"inputRadius"];
            [filter setValue:@YES forKey:@"inputNormalizeEdges"];
            _blurFilter = filter;
            _appliedBlurRadius = radius;
        }
        // reattach or CA ignores the new radius
        if (changed || self.layer.filters.count != 1 || self.layer.filters.firstObject != _blurFilter)
            self.layer.filters = @[_blurFilter];
    } @catch (__unused NSException *exception) {}
}

@end

static const void *kLGLegacyMenuKey = &kLGLegacyMenuKey;
static const void *kLGLegacyMenuHandlerKey = &kLGLegacyMenuHandlerKey;

static UIViewController *LGLegacyPresenterForView(UIView *view) {
    UIResponder *responder = view;
    while (responder && ![responder isKindOfClass:UIViewController.class]) responder = responder.nextResponder;
    UIViewController *controller = (UIViewController *)responder ?: view.window.rootViewController;
    while (controller.presentedViewController && !controller.presentedViewController.isBeingDismissed)
        controller = controller.presentedViewController;
    return controller;
}

static void LGLegacyPresentMenu(UIMenu *menu, UIView *source);

static void LGLegacyAddMenuActions(UIAlertController *sheet, UIMenu *menu, UIView *source) {
    __weak UIView *weakSource = source;
    for (UIMenuElement *element in menu.children) {
        if ([element isKindOfClass:UIMenu.class]) {
            UIMenu *submenu = (UIMenu *)element;
            if (submenu.options & UIMenuOptionsDisplayInline) {
                LGLegacyAddMenuActions(sheet, submenu, source);
                continue;
            }
            [sheet addAction:[UIAlertAction actionWithTitle:[submenu.title stringByAppendingString:@" ›"] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *alertAction) {
                dispatch_async(dispatch_get_main_queue(), ^{ LGLegacyPresentMenu(submenu, weakSource); });
            }]];
        } else if ([element isKindOfClass:UIAction.class]) {
            UIAction *action = (UIAction *)element;
            if (action.attributes & UIMenuElementAttributesHidden) continue;
            NSString *title = action.state == UIMenuElementStateOn ? [@"✓ " stringByAppendingString:action.title] : action.title;
            UIAlertAction *item = [UIAlertAction actionWithTitle:title
                style:(action.attributes & UIMenuElementAttributesDestructive) ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault
                handler:^(__unused UIAlertAction *alertAction) {
                UIActionHandler handler = nil;
                @try { handler = [action valueForKey:@"handler"]; } @catch (__unused NSException *exception) {}
                if (handler) handler(action);
            }];
            item.enabled = !(action.attributes & UIMenuElementAttributesDisabled);
            [sheet addAction:item];
        }
    }
}

static void LGLegacyPresentMenu(UIMenu *menu, UIView *source) {
    UIViewController *presenter = LGLegacyPresenterForView(source);
    if (!menu || !presenter || [presenter isKindOfClass:UIAlertController.class]) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:menu.title.length ? menu.title : nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    LGLegacyAddMenuActions(sheet, menu, source);
    NSString *cancel = [[NSBundle bundleForClass:UIApplication.class] localizedStringForKey:@"Cancel" value:@"Cancel" table:nil];
    [sheet addAction:[UIAlertAction actionWithTitle:cancel style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = source;
    sheet.popoverPresentationController.sourceRect = source.bounds;
    [presenter presentViewController:sheet animated:YES completion:nil];
}

void LGSetButtonPrimaryMenu(UIButton *button, UIMenu *menu) {
    if (!button) return;
    if (@available(iOS 14.0, *)) {
        button.menu = menu;
        button.showsMenuAsPrimaryAction = menu != nil;
        return;
    }
    objc_setAssociatedObject(button, kLGLegacyMenuKey, menu, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (objc_getAssociatedObject(button, kLGLegacyMenuHandlerKey)) return;
    objc_setAssociatedObject(button, kLGLegacyMenuHandlerKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LGAddControlHandler(button, UIControlEventTouchUpInside, ^(UIButton *sender) {
        LGLegacyPresentMenu(objc_getAssociatedObject(sender, kLGLegacyMenuKey), sender);
    });
}

#pragma mark - block control actions

@interface LGLegacyControlTarget : NSObject
@property (nonatomic, copy) void (^handler)(__kindof UIControl *sender);
- (void)lg_fire:(UIControl *)sender;
@end

@implementation LGLegacyControlTarget
- (void)lg_fire:(UIControl *)sender {
    self.handler(sender);
}
@end

void LGAddControlHandler(UIControl *control, UIControlEvents events,
                         void (^handler)(__kindof UIControl *sender)) {
    if (!control || !handler) return;
    if (@available(iOS 14.0, *)) {
        [control addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            handler((UIControl *)action.sender);
        }] forControlEvents:events];
        return;
    }
    LGLegacyControlTarget *target = [LGLegacyControlTarget new];
    target.handler = handler;
    // controls dont retain targets
    objc_setAssociatedObject(control, (__bridge void *)target, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [control addTarget:target action:@selector(lg_fire:) forControlEvents:events];
}

#pragma mark - color well

@interface LGLegacyColorPicker : UIViewController
@property (nonatomic, strong) UIColor *color;
@property (nonatomic, copy) void (^changed)(UIColor *color);
@end

@implementation LGLegacyColorPicker {
    UISlider *_sliders[4];
    UILabel *_values[4];
    UIView *_preview;
    UILabel *_hex;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self action:@selector(lg_done)];

    CGFloat components[4] = { 1.0, 1.0, 1.0, 1.0 };
    [self.color getRed:&components[0] green:&components[1] blue:&components[2] alpha:&components[3]];

    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectZero];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 18.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];

    _preview = [[UIView alloc] initWithFrame:CGRectZero];
    _preview.layer.cornerRadius = 16.0;
    _preview.layer.cornerCurve = kCACornerCurveContinuous;
    _preview.layer.borderWidth = 1.0;
    _preview.layer.borderColor = UIColor.separatorColor.CGColor;
    [_preview.heightAnchor constraintEqualToConstant:72.0].active = YES;
    [stack addArrangedSubview:_preview];

    _hex = [[UILabel alloc] initWithFrame:CGRectZero];
    _hex.textAlignment = NSTextAlignmentCenter;
    _hex.font = [UIFont monospacedDigitSystemFontOfSize:15.0 weight:UIFontWeightMedium];
    _hex.textColor = UIColor.secondaryLabelColor;
    [stack addArrangedSubview:_hex];

    NSArray<NSString *> *names = @[ @"R", @"G", @"B", @"A" ];
    NSArray<UIColor *> *tints = @[ UIColor.systemRedColor, UIColor.systemGreenColor,
                                   UIColor.systemBlueColor, UIColor.systemGrayColor ];
    for (NSInteger index = 0; index < 4; index++) {
        UILabel *name = [[UILabel alloc] initWithFrame:CGRectZero];
        name.text = names[index];
        name.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
        [name.widthAnchor constraintEqualToConstant:18.0].active = YES;

        UISlider *slider = [[UISlider alloc] initWithFrame:CGRectZero];
        slider.minimumValue = 0.0;
        slider.maximumValue = 1.0;
        slider.value = (float)components[index];
        slider.minimumTrackTintColor = tints[index];
        [slider addTarget:self action:@selector(lg_sliderChanged)
         forControlEvents:UIControlEventValueChanged];
        _sliders[index] = slider;

        UILabel *value = [[UILabel alloc] initWithFrame:CGRectZero];
        value.font = [UIFont monospacedDigitSystemFontOfSize:14.0 weight:UIFontWeightRegular];
        value.textColor = UIColor.secondaryLabelColor;
        value.textAlignment = NSTextAlignmentRight;
        [value.widthAnchor constraintEqualToConstant:36.0].active = YES;
        _values[index] = value;

        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ name, slider, value ]];
        row.axis = UILayoutConstraintAxisHorizontal;
        row.spacing = 12.0;
        row.alignment = UIStackViewAlignmentCenter;
        [stack addArrangedSubview:row];
    }

    UILayoutGuide *guide = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:guide.topAnchor constant:24.0],
        [stack.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor constant:24.0],
        [stack.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor constant:-24.0],
    ]];
    [self lg_refresh];
}

- (UIColor *)lg_currentColor {
    return [UIColor colorWithRed:_sliders[0].value green:_sliders[1].value
                            blue:_sliders[2].value alpha:_sliders[3].value];
}

- (void)lg_refresh {
    _preview.backgroundColor = [self lg_currentColor];
    for (NSInteger index = 0; index < 4; index++)
        _values[index].text = [NSString stringWithFormat:@"%ld",
                               (long)lround(_sliders[index].value * 255.0)];
    _hex.text = [NSString stringWithFormat:@"#%02lX%02lX%02lX%02lX",
                 (long)lround(_sliders[0].value * 255.0), (long)lround(_sliders[1].value * 255.0),
                 (long)lround(_sliders[2].value * 255.0), (long)lround(_sliders[3].value * 255.0)];
}

- (void)lg_sliderChanged {
    [self lg_refresh];
    self.color = [self lg_currentColor];
    if (self.changed) self.changed(self.color);
}

- (void)lg_done {
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

@interface LGLegacyColorWell : UIControl
@property (nonatomic, strong) UIColor *selectedColor;
@property (nonatomic, copy) void (^changed)(UIColor *color);
@end

@implementation LGLegacyColorWell {
    UIView *_swatch;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    _swatch = [[UIView alloc] initWithFrame:self.bounds];
    _swatch.userInteractionEnabled = NO;
    _swatch.layer.borderWidth = 2.0;
    _swatch.layer.borderColor = UIColor.separatorColor.CGColor;
    [self addSubview:_swatch];
    [self addTarget:self action:@selector(lg_open) forControlEvents:UIControlEventTouchUpInside];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _swatch.frame = self.bounds;
    _swatch.layer.cornerRadius = MIN(CGRectGetWidth(self.bounds), CGRectGetHeight(self.bounds)) * 0.5;
}

- (void)setSelectedColor:(UIColor *)color {
    _selectedColor = color;
    _swatch.backgroundColor = color;
}

- (void)lg_open {
    UIViewController *presenter = LGLegacyPresenterForView(self);
    if (!presenter) return;
    LGLegacyColorPicker *picker = [LGLegacyColorPicker new];
    picker.color = self.selectedColor ?: UIColor.whiteColor;
    __weak typeof(self) weakSelf = self;
    picker.changed = ^(UIColor *color) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.selectedColor = color;
        if (strongSelf.changed) strongSelf.changed(color);
    };
    UINavigationController *navigation =
        [[UINavigationController alloc] initWithRootViewController:picker];
    [presenter presentViewController:navigation animated:YES completion:nil];
}
@end

UIView *LGMakeColorWell(UIColor *color, void (^changed)(UIColor *color)) {
    if (@available(iOS 14.0, *)) {
        UIColorWell *well = [[UIColorWell alloc] initWithFrame:CGRectZero];
        well.selectedColor = color;
        well.supportsAlpha = YES;
        LGAddControlHandler(well, UIControlEventValueChanged, ^(UIColorWell *sender) {
            if (changed) changed(sender.selectedColor);
        });
        return well;
    }
    LGLegacyColorWell *well = [[LGLegacyColorWell alloc] initWithFrame:CGRectZero];
    well.selectedColor = color;
    well.changed = changed;
    return well;
}

UIDocumentPickerViewController *LGMakeJSONOpenPicker(void) {
    if (@available(iOS 14.0, *)) {
        Class typeClass = NSClassFromString(@"UTType");
        id jsonType = [typeClass respondsToSelector:@selector(typeWithIdentifier:)]
            ? [typeClass performSelector:@selector(typeWithIdentifier:) withObject:@"public.json"]
            : nil;
        if (jsonType)
            return [[UIDocumentPickerViewController alloc]
                initForOpeningContentTypes:@[ jsonType ]];
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return [[UIDocumentPickerViewController alloc]
        initWithDocumentTypes:@[ @"public.json" ] inMode:UIDocumentPickerModeOpen];
#pragma clang diagnostic pop
}

#pragma mark - SF Symbols missing before iOS 14

static NSString *LGLegacySymbolFallback(NSString *name) {
    static NSDictionary<NSString *, NSString *> *fallbacks;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fallbacks = @{
            @"apps.iphone": @"square.grid.2x2.fill",
            @"iphone": @"rectangle.fill",
            @"rectangle.bottomthird.inset.filled": @"rectangle.dock",
            @"rectangle.topthird.inset.filled": @"rectangle.fill.badge.checkmark",
            @"switch.2": @"slider.horizontal.3",
            @"rectangle.3.group.fill": @"rectangle.3.offgrid.fill",
            @"keyboard.fill": @"keyboard",
            @"hand.tap.fill": @"hand.point.right.fill",
            @"speaker.wave.3.fill": @"speaker.3.fill",
            @"bell.badge.fill": @"bell.fill",
            @"line.3.horizontal": @"line.horizontal.3",
        };
    });
    return [name isKindOfClass:NSString.class] ? fallbacks[name] : nil;
}

__attribute__((constructor))
static void LGLegacySymbolsInit(void) {
    if (@available(iOS 14.0, *)) return;
    Class meta = object_getClass(UIImage.class);

    SEL plain = @selector(systemImageNamed:);
    Method plainMethod = class_getClassMethod(UIImage.class, plain);
    if (plainMethod) {
        UIImage *(*original)(id, SEL, NSString *) = (void *)method_getImplementation(plainMethod);
        class_replaceMethod(meta, plain, imp_implementationWithBlock(^UIImage *(id self, NSString *name) {
            UIImage *image = original(self, plain, name);
            NSString *fallback = image ? nil : LGLegacySymbolFallback(name);
            return fallback ? original(self, plain, fallback) : image;
        }), method_getTypeEncoding(plainMethod));
    }

    SEL configured = @selector(systemImageNamed:withConfiguration:);
    Method configuredMethod = class_getClassMethod(UIImage.class, configured);
    if (configuredMethod) {
        UIImage *(*original)(id, SEL, NSString *, id) =
            (void *)method_getImplementation(configuredMethod);
        class_replaceMethod(meta, configured, imp_implementationWithBlock(^UIImage *(id self, NSString *name, id configuration) {
            UIImage *image = original(self, configured, name, configuration);
            NSString *fallback = image ? nil : LGLegacySymbolFallback(name);
            return fallback ? original(self, configured, fallback, configuration) : image;
        }), method_getTypeEncoding(configuredMethod));
    }
}

@interface LGButtonView ()
@property (nonatomic, assign) NSTimeInterval touchDownTime;
@property (nonatomic, assign) uint64_t touchCycleId;
@property (nonatomic, assign) BOOL stretchActive;
@end

@implementation LGVibranceGlowView {
    LGVibranceView *_vibrance;
    CAGradientLayer *_glowMask;
    CGPoint _glowPoint;
    CADisplayLink *_visibilityDisplayLink;
    BOOL _releaseActive;
    NSUInteger _releaseGeneration;
}
- (CGPoint)glowPoint { return _glowPoint; }
- (CGFloat)brightness { return _vibrance.brightness; }
- (void)setBrightness:(CGFloat)brightness { _vibrance.brightness = brightness; }
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.clipsToBounds = YES;
    self.alpha = 0.0;
    self.hidden = YES;
    _vibrance = [[LGVibranceView alloc] initWithFrame:self.bounds saturation:2.2 contrast:1.08];
    _vibrance.brightness = 0.20;
    _vibrance.layer.cornerRadius = 0.0;
    _glowMask = [CAGradientLayer layer];
    _glowMask.type = kCAGradientLayerRadial;
    _glowMask.startPoint = CGPointMake(0.5, 0.5);
    _glowMask.endPoint = CGPointMake(1.0, 1.0);
    [self resetMaskGradient];
    _vibrance.layer.mask = _glowMask;
    [self addSubview:_vibrance];
    return self;
}
- (void)resetMaskGradient {
    _glowMask.colors = @[(__bridge id)UIColor.whiteColor.CGColor,
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.45].CGColor, (__bridge id)UIColor.clearColor.CGColor];
    _glowMask.locations = @[@0.0, @0.45, @1.0];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _vibrance.frame = self.bounds;
    [self moveToPoint:_glowPoint];
}
- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    if (!self.superview) [self stopGlow];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) [self stopGlow];
}
- (BOOL)hostIsVisible {
    if (!self.superview || !self.window) return NO;
    for (UIView *ancestor = self.superview; ancestor; ancestor = ancestor.superview)
        if (ancestor.hidden || ancestor.alpha <= 0.01 || ancestor.layer.opacity <= 0.01) return NO;
    return YES;
}
- (void)checkHostVisibility:(CADisplayLink *)displayLink {
    if (![self hostIsVisible]) [self stopGlow];
}
- (void)startVisibilityCheck {
    if (!self.spreadsOnRelease || _visibilityDisplayLink) return;
    _visibilityDisplayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(checkHostVisibility:)];
    _visibilityDisplayLink.preferredFramesPerSecond = 30;
    [_visibilityDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)stopVisibilityCheck {
    [_visibilityDisplayLink invalidate];
    _visibilityDisplayLink = nil;
}
- (void)moveToPoint:(CGPoint)point {
    if (_releaseActive) return;
    _glowPoint = point;
    CGFloat diameter = self.diameter > 0.0 ? self.diameter : CGRectGetWidth(self.bounds) * 1.6;
    if (self.spreadsOnRelease) diameter *= 1.25;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _glowMask.frame = CGRectMake(point.x - diameter * 0.5, point.y - diameter * 0.5, diameter, diameter);
    [CATransaction commit];
}
- (void)showAtPoint:(CGPoint)point {
    if (![self hostIsVisible]) { [self stopGlow]; return; }
    _releaseActive = NO;
    _releaseGeneration++;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_glowMask removeAnimationForKey:@"releaseRingBounds"];
    [_glowMask removeAnimationForKey:@"releaseRingColors"];
    [self moveToPoint:point];
    [self resetMaskGradient];
    [CATransaction commit];
    self.hidden = NO;
    _vibrance.hidden = NO;
    [self animateMaskOpacity:self.spreadsOnRelease ? 0.65 : 1.0 duration:0.16];
    [UIView animateWithDuration:0.16 delay:0.0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
        animations:^{ self.alpha = 1.0; } completion:nil];
    [self startVisibilityCheck];
}
- (void)hideGlow {
    if (![self hostIsVisible]) { [self stopGlow]; return; }
    if (self.spreadsOnRelease) { [self spreadGlow]; return; }
    [self animateMaskOpacity:0.0 duration:0.34];
    [UIView animateWithDuration:0.34 delay:0.0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
        animations:^{ self.alpha = 0.0; }
        completion:^(BOOL finished) { if (finished && self.alpha == 0.0) self.hidden = YES; }];
}
static CGFloat LGGlowFalloff(CGFloat r) {
    return r <= 0.45 ? 1.0 - 0.55 * r / 0.45 : 0.45 * (1.0 - r) / 0.55;
}
// on release it spreads out and clears from the middle
- (void)spreadGlow {
    if (_releaseActive || (self.hidden && self.alpha == 0.0)) return;
    if (UIAccessibilityIsReduceMotionEnabled()) { [self stopGlow]; return; }
    _releaseActive = YES;
    CALayer *shownMask = _glowMask.presentationLayer ?: _glowMask;
    CGRect fromBounds = shownMask.bounds;
    CGPoint position = shownMask.position;
    float maskOpacity = shownMask.opacity;
    CGFloat alpha = (self.layer.presentationLayer ?: self.layer).opacity;
    [_glowMask removeAnimationForKey:@"opacity"];
    [self.layer removeAnimationForKey:@"opacity"];
    CGFloat x = _glowPoint.x, y = _glowPoint.y;
    CGFloat width = CGRectGetWidth(self.bounds), height = CGRectGetHeight(self.bounds);
    CGFloat edgeRadius = hypot(MAX(fabs(x), fabs(width - x)), MAX(fabs(y), fabs(height - y)));
    CGFloat diameter = 2.0 * MAX(fromBounds.size.width * 0.75, (edgeRadius + 2.0) / 0.70);
    CGRect toBounds = CGRectMake(0.0, 0.0, diameter, diameter);
    NSMutableArray *locations = [NSMutableArray array], *colorFrames = [NSMutableArray array];
    for (NSUInteger i = 0; i <= 20; i++) [locations addObject:@(i / 20.0)];
    for (NSUInteger frame = 0; frame <= 12; frame++) {
        CGFloat front = -1.0 + 1.70 * frame / 12.0;
        NSMutableArray *colors = [NSMutableArray array];
        for (NSUInteger i = 0; i <= 20; i++) {
            CGFloat r = i / 20.0;
            CGFloat reveal = LGGlowFalloff(1.0 - MIN(1.0, MAX(0.0, r - front)));
            [colors addObject:(__bridge id)[UIColor colorWithWhite:1.0 alpha:LGGlowFalloff(r) * reveal].CGColor];
        }
        [colorFrames addObject:colors];
    }
    NSUInteger generation = ++_releaseGeneration;
    CABasicAnimation *bounds = [CABasicAnimation animationWithKeyPath:@"bounds"];
    bounds.fromValue = [NSValue valueWithCGRect:fromBounds];
    bounds.toValue = [NSValue valueWithCGRect:toBounds];
    CAKeyframeAnimation *colors = [CAKeyframeAnimation animationWithKeyPath:@"colors"];
    colors.values = colorFrames;
    for (CAAnimation *animation in @[ bounds, colors ]) {
        animation.duration = 0.50;
        animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [CATransaction setCompletionBlock:^{
        if (generation == self->_releaseGeneration) [self stopGlow];
    }];
    self.alpha = alpha;
    _glowMask.opacity = maskOpacity;
    _glowMask.position = position;
    _glowMask.bounds = toBounds;
    _glowMask.colors = colorFrames.lastObject;
    _glowMask.locations = locations;
    [_glowMask addAnimation:bounds forKey:@"releaseRingBounds"];
    [_glowMask addAnimation:colors forKey:@"releaseRingColors"];
    [CATransaction commit];
}
- (void)stopGlow {
    _releaseGeneration++;
    _releaseActive = NO;
    [self stopVisibilityCheck];
    [_glowMask removeAllAnimations];
    [self.layer removeAllAnimations];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _glowMask.opacity = 0.0;
    self.alpha = 0.0;
    [CATransaction commit];
    self.hidden = YES;
    _vibrance.hidden = YES;
}
- (void)animateMaskOpacity:(float)opacity duration:(CFTimeInterval)duration {
    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"opacity"];
    animation.fromValue = @(((CALayer *)_glowMask.presentationLayer ?: _glowMask).opacity);
    animation.toValue = @(opacity);
    animation.duration = duration;
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _glowMask.opacity = opacity;
    [_glowMask addAnimation:animation forKey:@"opacity"];
    [CATransaction commit];
}
@end

@implementation LGButtonView

- (void)commonInit {
    self.clipsToBounds = NO;
    self.backgroundColor = UIColor.clearColor;

    self.shadowPlate = [UIView new];
    self.shadowPlate.userInteractionEnabled = NO;
    CALayer *shadow = self.shadowPlate.layer;
    shadow.shadowColor = UIColor.blackColor.CGColor;
    shadow.shadowOpacity = 0.10f;
    shadow.shadowRadius = 8.0;
    shadow.shadowOffset = CGSizeMake(0.0, 4.0);
    // no shadow under the glass
    CAShapeLayer *outside = [CAShapeLayer layer];
    outside.fillRule = kCAFillRuleEvenOdd;
    shadow.mask = outside;
    [self addSubview:self.shadowPlate];

    self.backgroundContainer = [[UIView alloc] initWithFrame:self.bounds];
    self.backgroundContainer.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.04];
    self.backgroundContainer.userInteractionEnabled = NO;
    self.backgroundContainer.layer.mask = [CAShapeLayer layer];
    [self addSubview:self.backgroundContainer];

    self.lgView = [[LGLiveBackdropView alloc] initWithFrame:self.bounds groupName:nil filterType:LGFilterTypeForHostPrefix(@"PrefsButton")];
    self.lgView.clipsToBounds = NO;
    [self.backgroundContainer addSubview:self.lgView];

    self.innerGlowView = [[LGVibranceGlowView alloc] initWithFrame:self.bounds];
    self.innerGlowView.brightness = 0.30;
    self.innerGlowView.diameter = MAX(self.bounds.size.width, self.bounds.size.height) * 3.2;
    self.innerGlowView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.backgroundContainer addSubview:self.innerGlowView];
    [self updateOutline];
}

- (void)updateOutline {
    CGRect bounds = self.bounds;
    BOOL isCircular = fabs(bounds.size.width - bounds.size.height) < 1.0;
    CGFloat radius = MIN(bounds.size.width, bounds.size.height) * 0.5;
    UIView *container = self.backgroundContainer;
    if (!CGSizeEqualToSize(container.bounds.size, bounds.size)) {
        container.frame = bounds;
        self.lgView.frame = container.bounds;
    }
    container.layer.cornerRadius = self.lgView.layer.cornerRadius = radius;
    container.layer.cornerCurve = self.lgView.layer.cornerCurve = isCircular ? kCACornerCurveCircular : kCACornerCurveContinuous;

    UIBezierPath *path = isCircular ? [UIBezierPath bezierPathWithOvalInRect:container.bounds]
                                    : [UIBezierPath bezierPathWithRoundedRect:container.bounds cornerRadius:radius];
    if ([container.layer.mask isKindOfClass:CAShapeLayer.class]) ((CAShapeLayer *)container.layer.mask).path = path.CGPath;
    self.shadowPlate.bounds = bounds;
    self.shadowPlate.center = container.center;
    self.shadowPlate.layer.shadowPath = path.CGPath;
    UIBezierPath *outside = [UIBezierPath bezierPathWithRect:CGRectInset(bounds, -80.0, -80.0)];
    [outside appendPath:path];
    ((CAShapeLayer *)self.shadowPlate.layer.mask).path = outside.CGPath;
}

- (instancetype)initWithFrame:(CGRect)frame symbolName:(NSString *)symbolName {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    [self commonInit];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:21.0 weight:UIImageSymbolWeightRegular];
    self.glyphImageView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbolName withConfiguration:config]];
    self.glyphImageView.contentMode = UIViewContentModeCenter;
    self.glyphImageView.tintColor = UIColor.labelColor;
    self.glyphImageView.frame = self.bounds;
    [self addSubview:self.glyphImageView];
    return self;
}

- (instancetype)initWithFrame:(CGRect)frame title:(NSString *)title {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    [self commonInit];
    self.titleLabel = [[UILabel alloc] initWithFrame:self.bounds];
    self.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    self.titleLabel.textColor = UIColor.labelColor;
    self.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.titleLabel.text = title;
    [self addSubview:self.titleLabel];
    return self;
}

// 26Safari uses this, blurRadius does nothing
- (instancetype)initWithFrame:(CGRect)frame title:(NSString *)title blurRadius:(__unused CGFloat)blurRadius {
    return [self initWithFrame:frame title:title];
}

- (void)updateLayoutWithFrame:(CGRect)frame {
    self.frame = frame;
    if (!self.isPressed && !self.backgroundContainer.layer.animationKeys.count)
        [self updateShapeWithTransform:CGAffineTransformIdentity];
    self.titleLabel.frame = self.bounds;
    self.glyphImageView.frame = self.bounds;
}

- (CGSize)intrinsicContentSize {
    return self.bounds.size.width > 0 ? self.bounds.size : CGSizeMake(44.0, 44.0);
}

- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    [self unclipHierarchy];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self unclipHierarchy];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self unclipHierarchy];
    [self updateOutline];
}

- (void)unclipHierarchy {
    self.layer.zPosition = 9999;
    for (UIView *view = self; view; view = view.superview) view.clipsToBounds = NO;
}

- (void)updateShapeWithTransform:(CGAffineTransform)transform {
    self.backgroundContainer.transform = transform;
    self.shadowPlate.transform = transform;
    self.glyphImageView.transform = transform;
    self.titleLabel.transform = transform;
}

- (void)updateGlowPositionWithTouchPoint:(CGPoint)point shiftX:(CGFloat)shiftX shiftY:(CGFloat)shiftY {
    CGSize size = self.bounds.size;
    CGFloat dx = point.x - size.width * 0.5 - shiftX, dy = point.y - size.height * 0.5 - shiftY;
    CGFloat radius = MAX(size.width, size.height) * 0.5, distance = hypot(dx, dy);
    CGFloat scale = distance > radius && distance > 0.001 ? radius / distance : 1.0;
    [self.innerGlowView moveToPoint:CGPointMake(size.width * 0.5 + dx * scale, size.height * 0.5 + dy * scale)];
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self handleTouchDownAtPoint:[touch locationInView:self]];
    return YES;
}

- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self handleTouchMovedToPoint:[touch locationInView:self]];
    return YES;
}

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    CGPoint point = [touch locationInView:self];
    [self handleTouchEnded];
    if (hypot(point.x - self.touchStartPoint.x, point.y - self.touchStartPoint.y) >= 55.0) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.actionHandler) self.actionHandler();
        else [self sendActionsForControlEvents:UIControlEventTouchUpInside];
    });
}

- (void)cancelTrackingWithEvent:(UIEvent *)event {
    [self handleTouchEnded];
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return self.isPressed ? CGRectContainsPoint(CGRectInset(self.bounds, -90.0, -90.0), point) : [super pointInside:point withEvent:event];
}

- (void)handleTouchDownAtPoint:(CGPoint)point {
    LGTraceRelease(self, @"button-down", [NSString stringWithFormat:@"pressed=%d cycle=%llu point=%@", self.isPressed, self.touchCycleId, NSStringFromCGPoint(point)]);
    if (self.isPressed) return;
    self.isPressed = YES;
    self.stretchActive = NO;
    self.touchStartPoint = point;
    self.touchDownTime = CACurrentMediaTime();
    uint64_t currentCycle = ++self.touchCycleId;
    [self unclipHierarchy];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleSoft] impactOccurred];

    self.innerGlowView.diameter = MAX(self.bounds.size.width, self.bounds.size.height) * 3.2;
    [self updateGlowPositionWithTouchPoint:point shiftX:0 shiftY:0];
    [self.innerGlowView showAtPoint:self.innerGlowView.glowPoint];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.isPressed && self.touchCycleId == currentCycle && !self.stretchActive)
            [self handleTouchMovedToPoint:self.touchStartPoint];
    });
}

- (void)handleTouchMovedToPoint:(CGPoint)point {
    if (!self.isPressed) [self handleTouchDownAtPoint:point];
    [self unclipHierarchy];
    CGPoint delta = CGPointMake(point.x - self.touchStartPoint.x, point.y - self.touchStartPoint.y);
    CGFloat distance = hypot(delta.x, delta.y);

    BOOL activatingStretch = !self.stretchActive;
    if (activatingStretch) {
        [self updateGlowPositionWithTouchPoint:point shiftX:0 shiftY:0];
        if (distance < 2.0 && CACurrentMediaTime() - self.touchDownTime < 0.05) return;
        self.stretchActive = YES;
    }
    CGAffineTransform transform = LGButtonDragTransform(delta, self.bounds.size);
    if (activatingStretch) {
        [UIView animateWithDuration:0.18 delay:0.0 usingSpringWithDamping:0.55 initialSpringVelocity:1.2
            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
            animations:^{ [self updateShapeWithTransform:transform]; } completion:nil];
    } else {
        [self updateShapeWithTransform:transform];
    }
    [self updateGlowPositionWithTouchPoint:point shiftX:transform.tx shiftY:transform.ty];
    self.innerGlowView.diameter = MAX(self.bounds.size.width, self.bounds.size.height) * 3.2 * (1.0 + MIN(distance * 0.006, 0.45));
    [self.innerGlowView moveToPoint:self.innerGlowView.glowPoint];
    self.innerGlowView.alpha = 1.0;
}

- (void)handleTouchEnded {
    LGTraceRelease(self, @"button-end", [NSString stringWithFormat:@"pressed=%d stretch=%d cycle=%llu", self.isPressed, self.stretchActive, self.touchCycleId]);
    if (!self.isPressed) return;
    self.isPressed = NO;
    [self.innerGlowView hideGlow];

    uint64_t currentCycle = self.touchCycleId;
    void (^release)(void) = ^{
        LGTraceRelease(self, @"button-bounce-block", [NSString stringWithFormat:@"expectedCycle=%llu actualCycle=%llu pressed=%d", currentCycle, self.touchCycleId, self.isPressed]);
        if (self.touchCycleId != currentCycle || self.isPressed) return;
        LGTraceReleaseFrames(self);
        [UIView animateWithDuration:0.52 delay:0 usingSpringWithDamping:0.44 initialSpringVelocity:1.8 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            [self updateShapeWithTransform:CGAffineTransformIdentity];
        } completion:^(BOOL finished) {
            LGTraceRelease(self, @"button-completion", [NSString stringWithFormat:@"finished=%d cycle=%llu pressed=%d", finished, self.touchCycleId, self.isPressed]);
        }];
    };
    // so quick taps still show
    NSTimeInterval delay = 0.12 - (CACurrentMediaTime() - self.touchDownTime);
    if (delay > 0.001) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), release);
    else release();
}

@end
