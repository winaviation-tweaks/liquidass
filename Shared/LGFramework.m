#import "LGFramework.h"
#import "LGLegacyCompat.h"
#import "LGHostRegistry.h"
#import <objc/message.h>

CGFloat LGBlurRadiusWithLiquidity(CGFloat radius) {
    id value = LGGlassPreferenceValue(@"Global.Liquidity");
    CGFloat multiplier = [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : 1.0;
    if (!isfinite(multiplier)) multiplier = 1.0;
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
    CGAffineTransform motion = LGButtonDragTransform(delta, buttonSize);
    CGFloat strength = fmin(1.0, 160.0 / sqrt(size.width * size.height));
    CGFloat base = LGButtonDragTransform(CGPointZero, buttonSize).a;
    CGFloat press = 1.0 + (base - 1.0) * strength * 0.1;
    CGFloat scaleX = press * pow(motion.a / base, strength);
    return CGAffineTransformMake(scaleX, 0.0, 0.0, press * press / scaleX,
                                 motion.tx * strength, motion.ty * strength);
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
    for (UIView *child in view.subviews) {
        LGLiveBackdropView *glass = LGFindSurfaceGlass(child);
        if (glass) return glass;
    }
    return nil;
}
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
        LGRemoveSurfaceMotion(view);
        return;
    }
    CGPoint point = [gesture locationInView:view];
    BOOL beginning = gesture.state == UIGestureRecognizerStateBegan ||
        (gesture.state == UIGestureRecognizerStateChanged && !self.hasOriginalState);
    if (beginning) {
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
        if (self.tracking) {
            self.tracking = NO;
            if (self.pressHandler) self.pressHandler(NO);
        }
        [self.glow hideGlow];
        CATransform3D transform = self.originalTransform;
        [UIView animateWithDuration:0.52 delay:0.0 usingSpringWithDamping:0.44 initialSpringVelocity:1.8
            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
            animations:^{
                view.layer.sublayerTransform = transform;
            }
            completion:^(BOOL finished) {
                if (finished && gesture.state != UIGestureRecognizerStateBegan &&
                    gesture.state != UIGestureRecognizerStateChanged) {
                    view.clipsToBounds = self.originalClipping;
                    self.hasOriginalState = NO;
                }
            }];
    }
}
@end

void LGInstallSurfaceMotion(UIView *view, UIView *touchHost, BOOL (^enabled)(void)) {
    LGSurfaceMotion *existing = objc_getAssociatedObject(view, kLGSurfaceMotionKey);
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

void LGUpdateSurfaceMotion(UIView *view, UIGestureRecognizer *gesture) {
    LGSurfaceMotion *motion = objc_getAssociatedObject(view, kLGSurfaceMotionKey);
    if (motion && gesture) [motion handleGesture:gesture];
}

void LGSetSurfaceGlow(UIView *view, LGVibranceGlowView *glow) {
    LGSurfaceMotion *motion = objc_getAssociatedObject(view, kLGSurfaceMotionKey);
    motion.glow = glow;
}

void LGSetSurfacePressScale(UIView *view, CGFloat scale) {
    LGSurfaceMotion *motion = objc_getAssociatedObject(view, kLGSurfaceMotionKey);
    motion.pressScale = scale;
}

void LGSetSurfacePressHandler(UIView *view, void (^handler)(BOOL pressed)) {
    LGSurfaceMotion *motion = objc_getAssociatedObject(view, kLGSurfaceMotionKey);
    motion.pressHandler = handler;
}

BOOL LGSurfaceMotionIsTracking(UIView *view) {
    LGSurfaceMotion *motion = objc_getAssociatedObject(view, kLGSurfaceMotionKey);
    return motion.tracking;
}

void LGRemoveSurfaceMotion(UIView *view) {
    LGSurfaceMotion *motion = objc_getAssociatedObject(view, kLGSurfaceMotionKey);
    if (!motion) return;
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
    SEL selector = NSSelectorFromString(@"_backgroundView");
    if ([searchBar.searchTextField respondsToSelector:selector]) {
        id backing = ((id (*)(id, SEL))objc_msgSend)(searchBar.searchTextField, selector);
        if ([backing isKindOfClass:UIView.class]) _originalBacking = backing;
    }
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
    SEL selector = NSSelectorFromString(@"_backgroundView");
    if ([field respondsToSelector:selector]) {
        UIView *backing = ((id (*)(id, SEL))objc_msgSend)(field, selector);
        if ([backing isKindOfClass:UIView.class]) backing.hidden = YES;
    }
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
        const LGHostDefinition *host = &kLGHostRegistry[LGHostIdentifierSpotlight];
        _glass = [[LGLiveBackdropView alloc] initWithFrame:self.bounds groupName:nil
            filterType:[NSString stringWithUTF8String:host->filterType]];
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

NSArray *LGVibranceFilters(CGFloat saturation, CGFloat contrast) {
    Class filterClass = NSClassFromString(@"CAFilter");
    if (!filterClass) return nil;
    NSMutableArray *filters = [NSMutableArray array];
    NSArray *types = @[@"colorSaturate", @"colorContrast"];
    NSArray *amounts = @[@(saturation), @(contrast)];
    for (NSUInteger index = 0; index < types.count; index++) {
        @try {
            id filter = ((id (*)(Class, SEL, NSString *))objc_msgSend)(filterClass,
                NSSelectorFromString(@"filterWithType:"), types[index]);
            if (filter) {
                @try { [filter setValue:amounts[index] forKey:@"inputAmount"]; }
                @catch (__unused NSException *exception) {}
                [filters addObject:filter];
            }
        } @catch (__unused NSException *exception) {}
    }
    return filters;
}

@implementation LGVibranceView {
    CGSize _baseSize;
    CGFloat _saturation;
    CGFloat _contrast;
    CGFloat _brightness;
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
- (CGFloat)brightness {
    return _brightness;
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
            [self.layer setValue:@1.0 forKey:@"scale"];
            _backdropConfigured = YES;
        }
        if (!_filters.count) {
            NSMutableArray *filters = [LGVibranceFilters(_saturation, _contrast) mutableCopy];
            if (fabs(_brightness) > 0.001) {
                Class filterClass = NSClassFromString(@"CAFilter");
                id filter = filterClass ? ((id (*)(id, SEL, NSString *))objc_msgSend)(filterClass,
                    NSSelectorFromString(@"filterWithType:"), @"colorBrightness") : nil;
                if (filter) {
                    [filter setValue:@(_brightness) forKey:@"inputAmount"];
                    [filters addObject:filter];
                }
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

@implementation LGBlurView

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
            self.layer.filters = nil;
            return;
        }
        [self.layer setValue:@NO forKey:@"layerUsesCoreImageFilters"];
        [self.layer setValue:@YES forKey:@"windowServerAware"];
        if (![self.layer valueForKey:@"groupName"])
            [self.layer setValue:NSUUID.UUID.UUIDString forKey:@"groupName"];
        Class filterClass = NSClassFromString(@"CAFilter");
        SEL selector = NSSelectorFromString(@"filterWithName:");
        id filter = filterClass && [filterClass respondsToSelector:selector]
            ? ((id (*)(Class, SEL, NSString *))objc_msgSend)
                (filterClass, selector, @"gaussianBlur") : nil;
        if (filter) {
            CGFloat radius = self.followsSurfaceLiquidity
                ? LGBlurRadiusWithLiquidity(self.blurRadius) : self.blurRadius;
            [filter setValue:@(radius) forKey:@"inputRadius"];
            [filter setValue:@YES forKey:@"inputNormalizeEdges"];
            self.layer.filters = @[ filter ];
        }
    } @catch (__unused NSException *exception) {}
}

@end

@interface LGButtonView ()
@property (nonatomic, assign) NSTimeInterval touchDownTime;
@property (nonatomic, assign) uint64_t touchCycleId;
@property (nonatomic, assign) BOOL stretchActive;
@end

@interface LGSpecularHighlightView ()
@property (nonatomic, strong) CAGradientLayer *specularRim;
@property (nonatomic, strong) CAShapeLayer *rimMask;
@end

@implementation LGVibranceGlowView {
    LGVibranceView *_vibrance;
    CAGradientLayer *_glowMask;
    CGPoint _glowPoint;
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
    _glowMask.colors = @[(__bridge id)UIColor.whiteColor.CGColor,
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.45].CGColor, (__bridge id)UIColor.clearColor.CGColor];
    _glowMask.locations = @[@0.0, @0.45, @1.0];
    _vibrance.layer.mask = _glowMask;
    [self addSubview:_vibrance];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _vibrance.frame = self.bounds;
    [self moveToPoint:_glowPoint];
}
- (void)moveToPoint:(CGPoint)point {
    _glowPoint = point;
    CGFloat diameter = self.diameter > 0.0 ? self.diameter : CGRectGetWidth(self.bounds) * 1.6;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _glowMask.frame = CGRectMake(point.x - diameter * 0.5, point.y - diameter * 0.5, diameter, diameter);
    [CATransaction commit];
}
- (void)showAtPoint:(CGPoint)point {
    [self moveToPoint:point];
    self.hidden = NO;
    [self animateMaskOpacity:1.0 duration:0.16];
    [UIView animateWithDuration:0.16 delay:0.0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
        animations:^{ self.alpha = 1.0; } completion:nil];
}
- (void)hideGlow {
    [self animateMaskOpacity:0.0 duration:0.34];
    [UIView animateWithDuration:0.34 delay:0.0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
        animations:^{ self.alpha = 0.0; }
        completion:^(BOOL finished) { if (finished && self.alpha == 0.0) self.hidden = YES; }];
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

@implementation LGSpecularHighlightView

- (instancetype)initWithFrame:(CGRect)frame {
    return [self initWithFrame:frame cornerRadius:40.0];
}

- (instancetype)initWithFrame:(CGRect)frame cornerRadius:(CGFloat)cornerRadius {
    self = [super initWithFrame:frame];
    if (self) {
        _cornerRadius = cornerRadius;
        _strokeWidth = 1.5;
        _topSpecularOpacity = 0.65;
        _bottomSpecularOpacity = 0.35;
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.specularRim = [CAGradientLayer layer];
        self.specularRim.colors = @[(id)[UIColor colorWithWhite:1.0 alpha:_topSpecularOpacity].CGColor,
                                    (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
                                    (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
                                    (id)[UIColor colorWithWhite:1.0 alpha:_bottomSpecularOpacity].CGColor];
        self.specularRim.locations = @[@0.0, @0.35, @0.65, @1.0];
        self.specularRim.startPoint = CGPointMake(0, 0);
        self.specularRim.endPoint = CGPointMake(1, 1);
        self.rimMask = [CAShapeLayer layer];
        self.rimMask.fillColor = UIColor.clearColor.CGColor;
        self.rimMask.strokeColor = UIColor.whiteColor.CGColor;
        self.rimMask.lineWidth = _strokeWidth;
        self.specularRim.mask = self.rimMask;
        [self.layer addSublayer:self.specularRim];
    }
    return self;
}

- (void)setCornerRadius:(CGFloat)cornerRadius {
    _cornerRadius = cornerRadius;
    self.rimMask.path = [UIBezierPath bezierPathWithRoundedRect:self.bounds
                                                  cornerRadius:cornerRadius].CGPath;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.specularRim.frame = self.bounds;
    self.rimMask.lineWidth = self.strokeWidth;
    self.rimMask.path = [UIBezierPath bezierPathWithRoundedRect:self.bounds
                                                  cornerRadius:self.cornerRadius].CGPath;
}

@end

@implementation LGButtonView

- (void)commonInitWithBlurRadius:(CGFloat)blurRadius {
    self.clipsToBounds = NO;
    self.layer.masksToBounds = NO;
    self.backgroundColor = [UIColor clearColor];

    BOOL isCircular = fabs(self.bounds.size.width - self.bounds.size.height) < 1.0;
    CGFloat radius = MIN(self.bounds.size.width, self.bounds.size.height) * 0.5;
    CALayerCornerCurve curve = isCircular ? kCACornerCurveCircular : kCACornerCurveContinuous;

    self.backgroundContainer = [[UIView alloc] initWithFrame:self.bounds];
    self.backgroundContainer.clipsToBounds = NO;
    self.backgroundContainer.layer.cornerRadius = radius;
    self.backgroundContainer.layer.cornerCurve = curve;
    self.backgroundContainer.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.04];
    self.backgroundContainer.userInteractionEnabled = NO;
    [self addSubview:self.backgroundContainer];

    CAShapeLayer *containerMask = [CAShapeLayer layer];
    UIBezierPath *maskPath = isCircular ?
        [UIBezierPath bezierPathWithOvalInRect:self.backgroundContainer.bounds] :
        [UIBezierPath bezierPathWithRoundedRect:self.backgroundContainer.bounds cornerRadius:radius];
    containerMask.path = maskPath.CGPath;
    self.backgroundContainer.layer.mask = containerMask;

    self.lgView = [[LGLiveBackdropView alloc] initWithFrame:self.backgroundContainer.bounds
                                                  groupName:nil
                                                 filterType:LGFilterTypeForHostPrefix(@"PrefsButton")];
    self.lgView.clipsToBounds = NO;
    self.lgView.layer.cornerRadius = radius;
    self.lgView.layer.cornerCurve = curve;
    self.lgView.tag = 998;
    [self.backgroundContainer addSubview:self.lgView];

    self.darkTintView = [[UIView alloc] initWithFrame:self.backgroundContainer.bounds];
    self.darkTintView.userInteractionEnabled = NO;
    self.darkTintView.clipsToBounds = NO;
    self.darkTintView.layer.cornerRadius = radius;
    self.darkTintView.layer.cornerCurve = curve;
    self.darkTintView.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
        return trait.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:1.0 alpha:0.06] : [UIColor colorWithWhite:1.0 alpha:0.12];
    }];
    [self.backgroundContainer addSubview:self.darkTintView];

    self.innerGlowView = [[LGVibranceGlowView alloc] initWithFrame:self.backgroundContainer.bounds];
    self.innerGlowView.brightness = 0.30;
    self.innerGlowView.diameter = MAX(self.bounds.size.width, self.bounds.size.height) * 3.2;
    self.innerGlowView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.backgroundContainer addSubview:self.innerGlowView];

}

- (instancetype)initWithFrame:(CGRect)frame symbolName:(NSString *)symbolName blurRadius:(CGFloat)blurRadius {
    self = [super initWithFrame:frame];
    if (self) {
        [self commonInitWithBlurRadius:blurRadius];
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:21.0 weight:UIImageSymbolWeightSemibold];
        self.glyphImageView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbolName withConfiguration:config]];
        self.glyphImageView.contentMode = UIViewContentModeCenter;
        self.glyphImageView.tintColor = [UIColor labelColor];
        self.glyphImageView.frame = self.bounds;
        self.glyphImageView.userInteractionEnabled = NO;
        [self addSubview:self.glyphImageView];
    }
    return self;
}

- (instancetype)initWithFrame:(CGRect)frame title:(NSString *)title blurRadius:(CGFloat)blurRadius {
    self = [super initWithFrame:frame];
    if (self) {
        [self commonInitWithBlurRadius:blurRadius];
        self.titleLabel = [[UILabel alloc] initWithFrame:self.bounds];
        self.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
        self.titleLabel.textColor = [UIColor labelColor];
        self.titleLabel.textAlignment = NSTextAlignmentCenter;
        self.titleLabel.text = title;
        self.titleLabel.tag = 997;
        self.titleLabel.userInteractionEnabled = NO;
        [self addSubview:self.titleLabel];
    }
    return self;
}

- (void)updateLayoutWithFrame:(CGRect)frame {
    self.frame = frame;
    if (!self.isPressed && !self.backgroundContainer.layer.animationKeys.count)
        [self updateShapeWithTransform:CGAffineTransformIdentity shiftX:0 shiftY:0];
    if (self.titleLabel) self.titleLabel.frame = self.bounds;
    if (self.glyphImageView) self.glyphImageView.frame = self.bounds;
    if (self.menuAnchorButton) self.menuAnchorButton.frame = self.bounds;
}

- (CGSize)intrinsicContentSize {
    return self.bounds.size.width > 0 ? self.bounds.size : CGSizeMake(44.0, 44.0);
}

- (void)refreshGlass {
    [self.lgView applyFilters];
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

    BOOL isCircular = fabs(self.bounds.size.width - self.bounds.size.height) < 1.0;
    CGFloat radius = MIN(self.bounds.size.width, self.bounds.size.height) * 0.5;
    CALayerCornerCurve curve = isCircular ? kCACornerCurveCircular : kCACornerCurveContinuous;

    if (self.backgroundContainer && !CGSizeEqualToSize(self.backgroundContainer.bounds.size, self.bounds.size)) {
        self.backgroundContainer.frame = self.bounds;
        self.lgView.frame = self.backgroundContainer.bounds;
        self.darkTintView.frame = self.backgroundContainer.bounds;
        self.backgroundContainer.layer.cornerRadius = radius;
        self.backgroundContainer.layer.cornerCurve = curve;
        self.lgView.layer.cornerRadius = radius;
        self.lgView.layer.cornerCurve = curve;
        self.darkTintView.layer.cornerRadius = radius;
        self.darkTintView.layer.cornerCurve = curve;
    }

    UIBezierPath *path = isCircular ?
        [UIBezierPath bezierPathWithOvalInRect:self.backgroundContainer.bounds] :
        [UIBezierPath bezierPathWithRoundedRect:self.backgroundContainer.bounds cornerRadius:radius];

    if (self.backgroundContainer.layer.mask && [self.backgroundContainer.layer.mask isKindOfClass:[CAShapeLayer class]]) {
        ((CAShapeLayer *)self.backgroundContainer.layer.mask).path = path.CGPath;
    }
    if (self.menuAnchorButton) {
        self.menuAnchorButton.frame = self.bounds;
    }
}

- (void)unclipHierarchy {
    self.clipsToBounds = NO;
    self.layer.masksToBounds = NO;
    self.layer.zPosition = 9999;

    UIView *cur = self.superview;
    while (cur) {
        cur.clipsToBounds = NO;
        cur.layer.masksToBounds = NO;
        cur = cur.superview;
    }
}

static void LGDumpSubviewsAndLayers(UIView *view, int indent, NSMutableString *out) {
    if (!view) return;
    NSString *ind = [@"" stringByPaddingToLength:indent * 2 withString:@" " startingAtIndex:0];
    CALayer *l = view.layer;
    [out appendFormat:@"%@V[%@]: frame=%@ bounds=%@ clips=%d masks=%d mask=%@ radius=%.1f transform=%@\n",
        ind, NSStringFromClass(view.class), NSStringFromCGRect(view.frame), NSStringFromCGRect(view.bounds),
        view.clipsToBounds, l.masksToBounds, l.mask ? NSStringFromClass(l.mask.class) : @"nil",
        l.cornerRadius, NSStringFromCGAffineTransform(view.transform)];

    for (CALayer *sublayer in l.sublayers) {
        if (sublayer.delegate != (id)view) {
            [out appendFormat:@"%@  L[%@]: frame=%@ bounds=%@ masks=%d mask=%@ radius=%.1f\n",
                ind, NSStringFromClass(sublayer.class), NSStringFromCGRect(sublayer.frame), NSStringFromCGRect(sublayer.bounds),
                sublayer.masksToBounds, sublayer.mask ? NSStringFromClass(sublayer.mask.class) : @"nil",
                sublayer.cornerRadius];
        }
    }

    for (UIView *sub in view.subviews) {
        LGDumpSubviewsAndLayers(sub, indent + 1, out);
    }
}

static void LGDumpButtonHierarchy(UIView *view) {
    @try {
        NSMutableString *str = [NSMutableString string];
        [str appendFormat:@"\n=== LGButtonView Hierarchy Dump ===\n"];
        [str appendFormat:@"--- Button Tree ---\n"];
        LGDumpSubviewsAndLayers(view, 0, str);

        [str appendFormat:@"--- Layer Superlayers ---\n"];
        CALayer *curLayer = view.layer;
        int layerDepth = 0;
        while (curLayer) {
            [str appendFormat:@"Layer[%d]: %@, frame=%@, bounds=%@, masks=%d, mask=%@, cornerRadius=%.1f, zPos=%.1f\n",
                layerDepth, NSStringFromClass(curLayer.class), NSStringFromCGRect(curLayer.frame), NSStringFromCGRect(curLayer.bounds),
                curLayer.masksToBounds, curLayer.mask ? NSStringFromClass(curLayer.mask.class) : @"nil",
                curLayer.cornerRadius, curLayer.zPosition];
            curLayer = curLayer.superlayer;
            layerDepth++;
        }

        [str appendFormat:@"--- View Superviews ---\n"];
        UIView *cur = view.superview;
        int depth = 1;
        while (cur) {
            [str appendFormat:@"Super[%d]: %@, frame: %@, bounds: %@, clips: %d, masks: %d, hasMaskLayer: %d, zPos: %.1f\n",
                depth, NSStringFromClass(cur.class), NSStringFromCGRect(cur.frame), NSStringFromCGRect(cur.bounds),
                cur.clipsToBounds, cur.layer.masksToBounds, (cur.layer.mask != nil), cur.layer.zPosition];
            cur = cur.superview;
            depth++;
        }

        if (view.superview) {
            [str appendFormat:@"--- Siblings in Superview (%@) ---\n", NSStringFromClass(view.superview.class)];
            for (UIView *sib in view.superview.subviews) {
                [str appendFormat:@"Sibling: %@, frame: %@, hidden: %d, alpha: %.2f, zPos: %.1f\n",
                    NSStringFromClass(sib.class), NSStringFromCGRect(sib.frame), sib.hidden, sib.alpha, sib.layer.zPosition];
            }
        }

        [str writeToFile:@"/var/tmp/button_obstruction_dump.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
    } @catch (...) {}
}

- (void)updateShapeWithTransform:(CGAffineTransform)transform shiftX:(CGFloat)shiftX shiftY:(CGFloat)shiftY {
    self.backgroundContainer.transform = transform;
    if (self.glyphImageView) {
        self.glyphImageView.transform = transform;
    }
    if (self.titleLabel) {
        self.titleLabel.transform = transform;
    }
}

- (void)updateGlowPositionWithTouchPoint:(CGPoint)point shiftX:(CGFloat)shiftX shiftY:(CGFloat)shiftY {
    CGFloat cx = self.bounds.size.width / 2.0;
    CGFloat cy = self.bounds.size.height / 2.0;

    CGFloat dx = point.x - (cx + shiftX);
    CGFloat dy = point.y - (cy + shiftY);

    CGFloat R = MAX(self.bounds.size.width, self.bounds.size.height) * 0.5;
    CGFloat dist = sqrt(dx * dx + dy * dy);
    if (dist > R && dist > 0.001) {
        dx = (dx / dist) * R;
        dy = (dy / dist) * R;
    }

    [self.innerGlowView moveToPoint:CGPointMake(cx + dx, cy + dy)];
}

- (void)setPrimaryMenu:(UIMenu *)menu {
    _primaryMenu = menu;
    if (menu) {
        if (!self.menuAnchorButton) {
            self.menuAnchorButton = [UIButton buttonWithType:UIButtonTypeCustom];
            self.menuAnchorButton.frame = self.bounds;
            self.menuAnchorButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            self.menuAnchorButton.backgroundColor = [UIColor clearColor];
            self.menuAnchorButton.clipsToBounds = NO;
            self.menuAnchorButton.layer.masksToBounds = NO;
            [self.menuAnchorButton addTarget:self action:@selector(lg_menuButtonTouchDown) forControlEvents:UIControlEventTouchDown];
            [self.menuAnchorButton addTarget:self action:@selector(lg_menuButtonTouchUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
            [self.menuAnchorButton addTarget:self action:@selector(lg_menuButtonTouchMoved:forEvent:) forControlEvents:UIControlEventTouchDragInside | UIControlEventTouchDragOutside];
            [self addSubview:self.menuAnchorButton];
            [self bringSubviewToFront:self.menuAnchorButton];
        }
        LGSetButtonPrimaryMenu(self.menuAnchorButton, menu);
    } else {
        [self.menuAnchorButton removeFromSuperview];
        self.menuAnchorButton = nil;
    }
}

- (void)lg_menuButtonTouchDown {
    [self handleTouchDownAtPoint:CGPointMake(self.bounds.size.width / 2.0, self.bounds.size.height / 2.0)];
    uint64_t currentCycle = self.touchCycleId;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.isPressed && self.touchCycleId == currentCycle) {
            [self handleTouchEnded];
        }
    });
}

- (void)lg_menuButtonTouchUp {
    [self handleTouchEnded];
}

- (void)lg_menuButtonTouchMoved:(UIButton *)sender forEvent:(UIEvent *)event {
    UITouch *touch = [[event allTouches] anyObject];
    if (touch) {
        [self handleTouchMovedToPoint:[touch locationInView:self]];
    }
}

- (void)presentMenu {
    if (!self.primaryMenu) return;
    LGPresentButtonPrimaryMenu(self.menuAnchorButton);
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    CGPoint point = [touch locationInView:self];
    [self handleTouchDownAtPoint:point];
    return YES;
}

- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    CGPoint point = [touch locationInView:self];
    [self handleTouchMovedToPoint:point];
    return YES;
}

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    CGPoint point = [touch locationInView:self];
    CGFloat dx = point.x - self.touchStartPoint.x;
    CGFloat dy = point.y - self.touchStartPoint.y;
    CGFloat dist = sqrt(dx * dx + dy * dy);

    [self handleTouchEnded];

    if (dist < 55.0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self.actionHandler) {
                self.actionHandler();
            } else if (self.primaryMenu) {
                [self presentMenu];
            } else {
                [self sendActionsForControlEvents:UIControlEventTouchUpInside];
            }
        });
    } else {
        [self cancelTrackingWithEvent:event];
    }
}

- (void)cancelTrackingWithEvent:(UIEvent *)event {
    [self handleTouchCancelled];
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.isPressed) {
        return CGRectContainsPoint(CGRectInset(self.bounds, -90.0, -90.0), point);
    }
    return [super pointInside:point withEvent:event];
}

- (void)handleTouchDownAtPoint:(CGPoint)point {
    if (self.isPressed) return;
    self.isPressed = YES;
    self.stretchActive = NO;
    self.touchStartPoint = point;
    self.touchDownTime = CACurrentMediaTime();
    self.touchCycleId++;

    [self unclipHierarchy];
    LGDumpButtonHierarchy(self);

    if (self.navigationController && self.navigationController.interactivePopGestureRecognizer) {
        self.navigationController.interactivePopGestureRecognizer.enabled = NO;
    }

    if (@available(iOS 13.0, *)) {
        UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleSoft];
        [feedback prepare];
        [feedback impactOccurred];
    }

    self.innerGlowView.diameter = MAX(self.bounds.size.width, self.bounds.size.height) * 3.2;
    [self updateGlowPositionWithTouchPoint:point shiftX:0 shiftY:0];
    self.innerGlowView.hidden = NO;

    [UIView animateWithDuration:0.24 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0.0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.innerGlowView.transform = CGAffineTransformIdentity;
        self.innerGlowView.alpha = 1.0;
    } completion:nil];
    uint64_t currentCycle = self.touchCycleId;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.isPressed && self.touchCycleId == currentCycle && !self.stretchActive)
            [self handleTouchMovedToPoint:self.touchStartPoint];
    });
}

- (void)handleTouchMovedToPoint:(CGPoint)point {
    if (!self.isPressed) {
        [self handleTouchDownAtPoint:point];
    }

    [self unclipHierarchy];

    CGFloat dx = point.x - self.touchStartPoint.x;
    CGFloat dy = point.y - self.touchStartPoint.y;
    CGFloat dist = sqrt(dx * dx + dy * dy);

    BOOL activatingStretch = !self.stretchActive;
    if (activatingStretch) {
        [self updateGlowPositionWithTouchPoint:point shiftX:0 shiftY:0];
        if (dist < 2.0 && CACurrentMediaTime() - self.touchDownTime < 0.05) return;
        self.stretchActive = YES;
    }
    CGAffineTransform transform = LGButtonDragTransform(CGPointMake(dx, dy), self.bounds.size);
    CGFloat shiftX = transform.tx;
    CGFloat shiftY = transform.ty;

    if (activatingStretch) {
        [UIView animateWithDuration:0.18 delay:0.0 usingSpringWithDamping:0.55 initialSpringVelocity:1.2
            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
            animations:^{ [self updateShapeWithTransform:transform shiftX:shiftX shiftY:shiftY]; }
            completion:nil];
    } else {
        [self updateShapeWithTransform:transform shiftX:shiftX shiftY:shiftY];
    }
    [self updateGlowPositionWithTouchPoint:point shiftX:shiftX shiftY:shiftY];

    CGFloat scaleSpread = 1.0 + MIN(dist * 0.006, 0.45);
    self.innerGlowView.diameter = MAX(self.bounds.size.width, self.bounds.size.height) * 3.2 * scaleSpread;
    [self.innerGlowView moveToPoint:self.innerGlowView.glowPoint];
    self.innerGlowView.alpha = 1.0;
}

- (void)handleTouchEnded {
    if (!self.isPressed) return;
    self.isPressed = NO;

    if (self.navigationController && self.navigationController.interactivePopGestureRecognizer) {
        self.navigationController.interactivePopGestureRecognizer.enabled = YES;
    }

    NSTimeInterval elapsed = CACurrentMediaTime() - self.touchDownTime;
    NSTimeInterval minPressDuration = 0.12;
    NSTimeInterval delay = (elapsed < minPressDuration) ? (minPressDuration - elapsed) : 0.0;

    uint64_t currentCycle = self.touchCycleId;
    void (^performBounceRelease)(void) = ^{
        if (self.touchCycleId != currentCycle || self.isPressed) return;
        [UIView animateWithDuration:0.52 delay:0 usingSpringWithDamping:0.44 initialSpringVelocity:1.8 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            [self updateShapeWithTransform:CGAffineTransformIdentity shiftX:0 shiftY:0];
            self.innerGlowView.transform = CGAffineTransformIdentity;
            self.innerGlowView.alpha = 0.0;
        } completion:^(BOOL finished) {
            if (finished && !self.isPressed && self.innerGlowView.alpha == 0.0)
                self.innerGlowView.hidden = YES;
        }];
    };

    if (delay > 0.001) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), performBounceRelease);
    } else {
        performBounceRelease();
    }
}

- (void)handleTouchCancelled {
    [self handleTouchEnded];
}

@end

@implementation LGLiquidBlockerGesture

- (instancetype)init {
    self = [super initWithTarget:nil action:nil];
    if (self) {
        self.delegate = self;
        self.cancelsTouchesInView = NO;
        self.delaysTouchesEnded = NO;
        self.delaysTouchesBegan = NO;
    }
    return self;
}

- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)preventedGestureRecognizer {
    return YES;
}

- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)preventingGestureRecognizer {
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

@end
