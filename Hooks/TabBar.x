#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <unistd.h>
#import "../Shared/LGGlassKit.h"
#import "../Shared/LGLiquidMotion.h"
#import "../Shared/LGLensRectState.h"
#import "../Shared/LGLiveBackdropView.h"
#import "../Shared/LGSharedSupport.h"
#import "../Shared/LGFramework.h"

static const void *kLGTabBarPendingDumpKey = &kLGTabBarPendingDumpKey;
static const void *kLGTabBarLastSignatureKey = &kLGTabBarLastSignatureKey;
static const void *kLGTabBarGlassKey = &kLGTabBarGlassKey;
static const void *kLGTabBarStylingKey = &kLGTabBarStylingKey;
static const void *kLGTabBarSelectedHighlightKey = &kLGTabBarSelectedHighlightKey;
static const void *kLGTabBarSelectionGlassKey = &kLGTabBarSelectionGlassKey;
static const void *kLGTabBarSelectionAnimatorKey = &kLGTabBarSelectionAnimatorKey;
static const void *kLGTabBarMotionStateKey = &kLGTabBarMotionStateKey;
static const void *kLGTabBarBlueOverlayKey = &kLGTabBarBlueOverlayKey;
static const void *kLGTabBarGlyphSourceImageKey = &kLGTabBarGlyphSourceImageKey;
static const void *kLGTabBarAccentColorKey = &kLGTabBarAccentColorKey;
static const void *kLGTabBarOriginalTintKey = &kLGTabBarOriginalTintKey;
static const void *kLGTabBarOriginalBarTintKey = &kLGTabBarOriginalBarTintKey;
static const void *kLGTabBarOriginalBackgroundColorKey =
    &kLGTabBarOriginalBackgroundColorKey;
static const void *kLGTabBarOriginalBackgroundHiddenKey =
    &kLGTabBarOriginalBackgroundHiddenKey;
static const void *kLGTabBarOriginalClipsKey = &kLGTabBarOriginalClipsKey;
static const void *kLGTabBarOriginalMasksKey = &kLGTabBarOriginalMasksKey;
static const void *kLGTabBarRemapOutKey = &kLGTabBarRemapOutKey;
static const void *kLGTabBarNativeLayoutKey = &kLGTabBarNativeLayoutKey;
static const void *kLGTabBarOriginalButtonFrameKey =
    &kLGTabBarOriginalButtonFrameKey;
static const void *kLGTabBarAppliedOverhangKey = &kLGTabBarAppliedOverhangKey;
static const void *kLGTabBarGeometryGenerationKey =
    &kLGTabBarGeometryGenerationKey;
static const void *kLGTabBarAppearanceConfiguredKey = &kLGTabBarAppearanceConfiguredKey;
static const void *kLGTabBarInnerGlowKey = &kLGTabBarInnerGlowKey;
static const void *kLGTabBarOriginalSublayerTransformKey = &kLGTabBarOriginalSublayerTransformKey;
static const CGFloat kLGTabBarPortraitHighlightHeight = 54.0;
static const CGFloat kLGTabBarLandscapeHighlightHeight = 46.0;
static const CGFloat kLGTabBarPortraitLensWidth = 94.0;
static const CGFloat kLGTabBarLandscapeHeight = 52.0;


static const void *kLGTabBarVibranceKey = &kLGTabBarVibranceKey;


@interface UITabBarButton : UIControl
@end

@interface LGTabBarSelectionLensView : LGLiveBackdropView
@property (nonatomic, strong) LGLiveBackdropView *zoomView;
- (void)syncZoom;
- (void)moveToFront;
@end

@implementation LGTabBarSelectionLensView
- (instancetype)initWithFrame:(CGRect)frame groupName:(NSString *)groupName filterType:(NSString *)filterType {
    self = [super initWithFrame:frame groupName:groupName filterType:filterType];
    if (self) {
        self.zoomView = [[LGLiveBackdropView alloc] initWithFrame:frame groupName:nil
            filterType:[filterType stringByAppendingString:@".zoom"]];
        self.zoomView.lgNativeBlurRadiusOverride = @0.0;
        self.zoomView.lgSpecularEnabledOverride = @NO;
        lgTrackGlass(self.zoomView, @"TabBarSelection", nil);
    }
    return self;
}
- (void)syncZoom {
    self.zoomView.bounds = self.bounds;
    self.zoomView.center = self.center;
    self.zoomView.layer.cornerRadius = self.layer.cornerRadius;
    self.zoomView.layer.cornerCurve = self.layer.cornerCurve;
    self.zoomView.lgShapeRect = self.lgShapeRect;
    self.zoomView.lgShapeCornerRadius = self.lgShapeCornerRadius;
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


@interface LGTabBarMotionState : NSObject
@property (nonatomic, weak) UITabBar *bar;
@property (nonatomic, weak) LGLiveBackdropView *lens;
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic, assign) BOOL active;
@property (nonatomic, assign) CGFloat targetCenterX;
@property (nonatomic, assign) CGFloat targetWidth;
@property (nonatomic, assign) CGFloat targetHeight;
@property (nonatomic, assign) CGFloat renderedCenterX;
@property (nonatomic, assign) CGFloat renderedWidth;
@property (nonatomic, assign) CGFloat renderedHeight;
@property (nonatomic, assign) CGFloat widthVelocity;
@property (nonatomic, assign) CGFloat heightVelocity;
@property (nonatomic, assign) CGFloat centerVelocity;
@property (nonatomic, assign) CGFloat deformation;
@property (nonatomic, assign) CGFloat deformationVelocity;
@property (nonatomic, assign) CGFloat velocityX;
@property (nonatomic, assign) CGFloat gestureStartX;
@property (nonatomic, assign) CGFloat tapTravel;
@property (nonatomic, assign) CGFloat touchOffsetX;
@property (nonatomic, assign) CGFloat barTargetX;
@property (nonatomic, assign) CGFloat barOffsetX;
@property (nonatomic, assign) CGFloat barScale;
@property (nonatomic, assign) BOOL barPressed;
@property (nonatomic, assign) BOOL dragged;
@property (nonatomic, assign) NSUInteger generation;
@property (nonatomic, assign) BOOL awaitingTapDestination;
@property (nonatomic, assign) BOOL awaitingRestingShape;
@property (nonatomic, assign) CGFloat restingTargetWidth;
@property (nonatomic, assign) CGFloat collapseStartDistance;
@property (nonatomic, assign) CFTimeInterval destinationStartTime;
@property (nonatomic, assign) CFTimeInterval gestureStartTime;
@property (nonatomic, assign) CFTimeInterval tapCollapseTime;
@property (nonatomic, assign) CGFloat lastTouchX;
@property (nonatomic, assign) CFTimeInterval lastTouchTime;
@property (nonatomic, assign) CFTimeInterval lastDisplayTime;
@property (nonatomic, copy) void (^onArrival)(void);
- (void)start;
- (void)stop;
@end

static CGRect LGTabBarPillFrame(UITabBar *bar);
static CGRect LGTabBarPixelAlignedRect(UITabBar *bar, CGRect rect);
static BOOL LGTabBarUsesLandscapeMetrics(UITabBar *bar);
static CGFloat LGTabBarHighlightHeight(UITabBar *bar);
static CGFloat LGTabBarLensWidth(UITabBar *bar);
static CGFloat LGTabBarLensHeight(UITabBar *bar);
static NSArray<UIView *> *LGStockTabBarButtons(UITabBar *bar);
static void LGApplyTabBarNudge(UITabBar *bar, CGFloat shiftX, CGFloat scale);
static LGLiveBackdropView *LGTabBarSelectionLens(UITabBar *bar);
static LGTabBarMotionState *LGTabBarMotionStateForBar(UITabBar *bar,
                                                       BOOL create);
static void LGPersistTabBarDump(NSString *dump, NSString *reason);
static void LGHookTabBarHostControllers(void);
static UITabBar *LGTabBarForButton(UIView *button);
static BOOL LGIsStockTabBar(UITabBar *bar);
static const CGFloat kLGTabBarLensShapeScaleX = 0.75;
static const CGFloat kLGTabBarLensShapeScaleY = 0.48;
static const void *kLGTabBarLensPillKey = &kLGTabBarLensPillKey;

static CGRect LGTabBarLensPillRect(LGLiveBackdropView *lens) {
    NSValue *value = objc_getAssociatedObject(lens, kLGTabBarLensPillKey);
    return value ? value.CGRectValue : lens.frame;
}

static CGPoint LGTabBarLensPillCenter(LGLiveBackdropView *lens) {
    CGRect pill = LGTabBarLensPillRect(lens);
    return CGPointMake(CGRectGetMidX(pill), CGRectGetMidY(pill));
}

static void LGSetTabBarLensPill(UITabBar *bar, LGLiveBackdropView *lens,
                                CGRect pill) {
    if (!bar || !lens) return;
    objc_setAssociatedObject(lens, kLGTabBarLensPillKey,
                             [NSValue valueWithCGRect:pill],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (LGTabBarUsesLandscapeMetrics(bar)) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        lens.bounds = CGRectMake(0.0, 0.0, CGRectGetWidth(pill),
                                 CGRectGetHeight(pill));
        lens.center = CGPointMake(CGRectGetMidX(pill), CGRectGetMidY(pill));
        lens.layer.cornerRadius = CGRectGetHeight(pill) * 0.5;
        lens.lgShapeRect = CGRectNull;
        lens.lgShapeCornerRadius = 0.0;
        [(LGTabBarSelectionLensView *)lens syncZoom];
        [CATransaction commit];
        LGLensRectWrite(LGLensRectSlotTabBarSelection, false, 0.0, 0.0, 0.0, 0.0);
        return;
    }

    CGSize capture = CGSizeMake(CGRectGetWidth(pill) / kLGTabBarLensShapeScaleX,
                                CGRectGetHeight(pill) / kLGTabBarLensShapeScaleY);
    CGPoint centre = CGPointMake(CGRectGetMidX(pill), CGRectGetMidY(pill));
    UIWindow *window = bar.window;
    if (window) {
        CGPoint inWindow = [bar convertPoint:centre toView:window];
        CGFloat half = capture.width * 0.5;
        CGFloat lo = half, hi = CGRectGetWidth(window.bounds) - half;
        if (lo <= hi) {
            CGFloat clamped = MAX(lo, MIN(hi, inWindow.x));
            if (clamped != inWindow.x)
                centre.x = [bar convertPoint:CGPointMake(clamped, inWindow.y)
                                    fromView:window].x;
        }
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    lens.bounds = CGRectMake(0.0, 0.0, capture.width, capture.height);
    lens.center = centre;
    lens.layer.cornerRadius = MIN(capture.width, capture.height) * 0.5;
    lens.layer.masksToBounds = NO;
    lens.clipsToBounds = NO;
    CGRect pillInLens = [bar convertRect:pill toView:lens];
    lens.lgShapeRect = pillInLens;
    lens.lgShapeCornerRadius = CGRectGetHeight(pillInLens) * 0.5;
    [(LGTabBarSelectionLensView *)lens syncZoom];
    [CATransaction commit];
    LGLensRectWrite(LGLensRectSlotTabBarSelection, YES,
                    CGRectGetMinX(pillInLens) / capture.width,
                    CGRectGetMinY(pillInLens) / capture.height,
                    CGRectGetWidth(pillInLens) / capture.width,
                    CGRectGetHeight(pillInLens) / capture.height);
}

static void LGPositionTabBarBlueOverlay(UITabBar *bar,
                                        LGLiveBackdropView *lens);
static UIView *LGTabBarBlueOverlay(UITabBar *bar, BOOL create);
static void LGFinalizeTabBarSelection(UITabBar *bar,
                                      LGLiveBackdropView *lens,
                                      LGTabBarMotionState *state);

@implementation LGTabBarMotionState

static void LGTabBarTapShape(CGFloat elapsed, CGFloat distance, CGFloat *values) {
    static const struct {
        CGFloat time;
        CGFloat values[6];
    } samples[] = {
        {0.00, {1.000, 1.000, 0.000, 1.000, 1.000, 1.000}},
        {0.05, {0.993, 1.005, 0.141, 0.859, 0.995, 1.004}},
        {0.10, {0.918, 1.061, 0.560, 0.440, 0.908, 1.068}},
        {0.15, {0.836, 1.118, 0.805, 0.195, 0.838, 1.121}},
        {0.20, {0.881, 1.060, 0.940, 0.060, 0.861, 1.093}},
        {0.25, {0.988, 0.930, 0.977, 0.023, 0.945, 1.003}},
        {0.28, {1.055, 0.855, 1.000, 0.011, 0.995, 0.954}},
        {0.33, {1.099, 0.816, 0.642, 0.361, 1.032, 0.930}},
        {0.37, {1.076, 0.859, 0.381, 0.621, 1.031, 0.941}},
        {0.45, {0.942, 1.037, 0.079, 0.922, 0.993, 1.002}},
        {0.55, {0.869, 1.148, 0.000, 0.990, 0.970, 1.036}},
        {0.75, {0.962, 1.053, 0.000, 1.000, 0.991, 1.011}},
        {0.95, {1.000, 1.000, 0.000, 1.000, 1.000, 1.000}},
        {1.10, {1.000, 1.000, 0.000, 1.000, 1.000, 1.000}},
    };
    const NSUInteger count = sizeof(samples) / sizeof(samples[0]);
    CGFloat blend = fmin(fmax((distance - 0.25) / 0.75, 0.0), 1.0);
    CGFloat interpolated[6];
    for (NSUInteger component = 0; component < 6; component++) {
        CGFloat sampleTime = component == 2 || component == 3
            ? elapsed * 0.28 / (0.25 + 0.03 * blend) : elapsed;
        NSUInteger index = 0;
        while (index + 2 < count && sampleTime > samples[index + 1].time) index++;
        NSUInteger previous = index > 0 ? index - 1 : index;
        NSUInteger following = MIN(index + 2, count - 1);
        CGFloat duration = samples[index + 1].time - samples[index].time;
        CGFloat progress = fmin(fmax((sampleTime - samples[index].time) / duration, 0.0), 1.0);
        CGFloat squared = progress * progress;
        CGFloat cubed = squared * progress;
        CGFloat start = samples[index].values[component];
        CGFloat end = samples[index + 1].values[component];
        CGFloat startSlope = index == 0 ? 0.0 :
            (end - samples[previous].values[component]) /
            (samples[index + 1].time - samples[previous].time);
        CGFloat endSlope = following == index + 1 ? 0.0 :
            (samples[following].values[component] - start) /
            (samples[following].time - samples[index].time);
        interpolated[component] = (2.0 * cubed - 3.0 * squared + 1.0) * start +
            (cubed - 2.0 * squared + progress) * duration * startSlope +
            (-2.0 * cubed + 3.0 * squared) * end +
            (cubed - squared) * duration * endSlope;
    }
    values[0] = interpolated[4] + (interpolated[0] - interpolated[4]) * blend;
    values[1] = interpolated[5] + (interpolated[1] - interpolated[5]) * blend;
    values[2] = fmin(fmax(interpolated[2], 0.0), 1.0);
    values[3] = fmin(fmax(interpolated[3], 0.0), 1.0);
}

static inline CGFloat LGTabBarSpringStep(CGFloat current,
                                         CGFloat target,
                                         CGFloat *velocity,
                                         CGFloat response,
                                         CGFloat dampingRatio,
                                         CGFloat dt) {
    CGFloat remaining = fmin(fmax(dt, 0.0), 1.0 / 30.0);
    while (remaining > 0.0) {
        CGFloat step = fmin(remaining, 1.0 / 120.0);
        CGFloat omega = 2.0 * M_PI / response;
        CGFloat acceleration =
            (target - current) * omega * omega -
            2.0 * dampingRatio * omega * (*velocity);
        *velocity += acceleration * step;
        current += *velocity * step;
        remaining -= step;
    }
    return current;
}

- (void)start {
    if (self.displayLink) return;
    self.lastDisplayTime = 0.0;
    self.displayLink = [CADisplayLink displayLinkWithTarget:self
                                                   selector:@selector(tick:)];
    [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)stop {
    [self.displayLink invalidate];
    self.displayLink = nil;
    self.lastDisplayTime = 0.0;
    LGApplyTabBarNudge(self.bar, 0.0, 1.0);
    if (self.onArrival) {
        void (^callback)(void) = self.onArrival;
        self.onArrival = nil;
        callback();
    }
}

- (void)tick:(CADisplayLink *)link {
    LGLiveBackdropView *lens = self.lens;
    UITabBar *bar = self.bar;
    if (!lens || !bar || lens.hidden) {
        [self stop];
        return;
    }
    CFTimeInterval dt = self.lastDisplayTime > 0.0
        ? link.timestamp - self.lastDisplayTime : 1.0 / 60.0;
    if (dt > 1.0 / 30.0) dt = 1.0 / 30.0;
    self.lastDisplayTime = link.timestamp;
    BOOL barMotion = !LGTabBarUsesLandscapeMetrics(bar) && !UIAccessibilityIsReduceMotionEnabled();
    CGFloat nudge = barMotion ? self.barTargetX : 0.0;
    CGFloat blend = 1.0 - exp(-dt / 0.06);
    self.barOffsetX += (nudge - self.barOffsetX) * blend;
    CGFloat scale = barMotion && self.barPressed ? 1.05 : 1.0;
    self.barScale += (scale - self.barScale) * blend;
    if (fabs(self.barScale - 1.0) < 0.0001 && scale == 1.0) self.barScale = 1.0;
    if (fabs(self.barOffsetX) < 0.01 && nudge == 0.0) self.barOffsetX = 0.0;
    LGLiquidRenderedState current =
        LGLiquidRenderedStateMake(self.renderedCenterX,
                                  CGSizeMake(self.renderedWidth,
                                             self.renderedHeight));
    LGLiquidRenderedState target =
        LGLiquidRenderedStateMake(self.targetCenterX,
                                  CGSizeMake(self.targetWidth,
                                             self.targetHeight));
    LGLiquidRenderedState next = current;
    BOOL tapMotion = !self.dragged;
    next.centerX = LGTabBarSpringStep(current.centerX, target.centerX,
                                      &_centerVelocity, tapMotion ? 0.38 : 0.16,
                                      tapMotion ? 0.87 : 0.85, dt);
    CGFloat response = tapMotion && self.active ? 0.55 : 0.20;
    CGFloat damping = tapMotion || !self.active ? 1.0 : 0.8;
    next.width = LGTabBarSpringStep(current.width, target.width,
                                    &_widthVelocity, response, damping, dt);
    next.height = LGTabBarSpringStep(current.height, target.height,
                                     &_heightVelocity, response, damping, dt);
    if (CACurrentMediaTime() - self.lastTouchTime > 0.025)
        self.velocityX *= exp(-dt / 0.045);
    CGFloat motionVelocity = self.active && self.dragged ? self.velocityX
        : fmax(fabs(self.centerVelocity), fabs(self.velocityX));
    CGFloat deformationTarget = fmin(fmax(motionVelocity / 4700.0, -0.22), 0.16);
    self.deformation = LGTabBarSpringStep(self.deformation, deformationTarget,
                                          &_deformationVelocity, 0.32, 0.40, dt);
    CGFloat deformation = fmin(fmax(self.deformation, -0.24), 0.17);
    CGFloat tapShape[4];
    CFTimeInterval now = CACurrentMediaTime();
    CGFloat tapElapsed = now - self.gestureStartTime;
    tapElapsed = now >= self.tapCollapseTime ? 0.28 + now - self.tapCollapseTime
                                             : MIN(tapElapsed, 0.28);
    CGFloat tapStrength = fmin(fabs(self.tapTravel) /
        MAX(self.restingTargetWidth * 3.6, 1.0), 1.0);
    if (tapMotion) {
        LGTabBarTapShape(tapElapsed, tapStrength, tapShape);
        next.width = self.restingTargetWidth + 16.0 * tapShape[2];
        next.height = LGTabBarHighlightHeight(bar) + 16.0 * tapShape[2];
        self.widthVelocity = self.heightVelocity = 0.0;
        self.deformation = self.deformationVelocity = 0.0;
        deformation = 0.0;
    }
    if (UIAccessibilityIsReduceMotionEnabled()) {
        next = target;
        deformation = 0.0;
    }
    self.renderedCenterX = next.centerX;
    self.renderedWidth = next.width;
    self.renderedHeight = next.height;
    CGFloat pillMidY = CGRectGetMidY(LGTabBarPillFrame(bar));
    CGFloat visibleWidth = next.width * (1.0 + deformation);
    CGFloat visibleHeight = next.height * (1.0 - deformation);
    CGFloat visibleCenter = next.centerX - deformation * MAX(next.width - 16.0, 1.0)
        * (deformation >= 0.0 ? 0.25 : 0.18);
    if (tapMotion && !UIAccessibilityIsReduceMotionEnabled()) {
        CGFloat horizontal = self.tapTravel >= 0.0 ? tapShape[0] : tapShape[1];
        CGFloat vertical = self.tapTravel >= 0.0 ? tapShape[1] : tapShape[0];
        visibleWidth *= horizontal;
        visibleHeight *= vertical;
    }
    LGSetTabBarLensPill(bar, lens,
        CGRectMake(visibleCenter - visibleWidth * 0.5,
                   pillMidY - visibleHeight * 0.5,
                   visibleWidth, visibleHeight));
    LGPositionTabBarBlueOverlay(bar, lens);

    if (self.awaitingTapDestination) {
        BOOL timedOut =
            CACurrentMediaTime() - self.destinationStartTime > 0.75;
        BOOL collapseDue = now >= self.tapCollapseTime || UIAccessibilityIsReduceMotionEnabled();
        if (collapseDue || timedOut) {
            self.awaitingTapDestination = NO;
            self.active = NO;
            if (self.onArrival) {
                void (^callback)(void) = self.onArrival;
                self.onArrival = nil;
                callback();
            }
            self.targetWidth = self.restingTargetWidth;
            self.targetHeight = LGTabBarHighlightHeight(bar);
            self.awaitingRestingShape = YES;
            self.collapseStartDistance =
                hypot(next.width - self.targetWidth,
                      next.height - self.targetHeight);
            self.destinationStartTime = CACurrentMediaTime();
        }
    }
    UIView *highlight =
        objc_getAssociatedObject(bar, kLGTabBarSelectedHighlightKey);
    if (highlight) {
        highlight.bounds = CGRectMake(0.0, 0.0, visibleWidth, visibleHeight);
        highlight.center = CGPointMake(visibleCenter, pillMidY);
        highlight.layer.cornerRadius = visibleHeight * 0.5;
        highlight.hidden = NO;
    }
    if (tapMotion) {
        CGFloat opacity = UIAccessibilityIsReduceMotionEnabled() ? 1.0 : tapShape[3];
        highlight.alpha = opacity;
        lens.alpha = 1.0 - opacity;
    } else if (self.active) {
        highlight.alpha = 0.0;
        lens.alpha = 1.0;
    }
    if (self.awaitingRestingShape) {
        CGFloat remaining =
            hypot(next.width - self.targetWidth,
                  next.height - self.targetHeight);
        CGFloat progress = self.collapseStartDistance > 0.001
            ? 1.0 - remaining / self.collapseStartDistance : 1.0;
        progress = fmin(fmax(progress, 0.0), 1.0);
        CGFloat handoff = tapMotion ? tapShape[3] : progress * progress * (3.0 - 2.0 * progress);
        if (UIAccessibilityIsReduceMotionEnabled()) handoff = 1.0;
        highlight.alpha = handoff;
        lens.alpha = 1.0 - handoff;
        UIView *blueOverlay = LGTabBarBlueOverlay(bar, NO);
        blueOverlay.alpha = 1.0;
        BOOL settled =
            (!tapMotion || tapElapsed >= 0.95 || UIAccessibilityIsReduceMotionEnabled()) &&
            fabs(next.centerX - self.targetCenterX) < 0.75 &&
            fabs(next.width - self.targetWidth) < 0.75 &&
            fabs(next.height - self.targetHeight) < 0.75 &&
            (UIAccessibilityIsReduceMotionEnabled() ||
             (fabs(self.centerVelocity) < 2.0 &&
              fabs(self.widthVelocity) < 2.0 && fabs(self.heightVelocity) < 2.0 &&
              fabs(self.deformation) < 0.001 && fabs(self.deformationVelocity) < 0.02)) &&
            fabs(self.barOffsetX) < 0.05 && fabs(self.barScale - 1.0) < 0.001;
        BOOL timedOut =
            CACurrentMediaTime() - self.destinationStartTime > 0.80;
        if (settled || timedOut) {
            self.awaitingRestingShape = NO;
            LGFinalizeTabBarSelection(bar, lens, self);
        }
    }
    if (self.displayLink)
        LGApplyTabBarNudge(bar, self.barOffsetX, self.barScale);
}

@end

static BOOL LGIsCarPlayView(UIView *view) {
    if (!view) return NO;
    if (view.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomCarPlay) return YES;
    UIWindow *window = view.window;
    if (window) {
        if (window.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomCarPlay) return YES;
        if (window.screen.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomCarPlay) return YES;
        NSString *winClass = NSStringFromClass(window.class);
        if ([winClass containsString:@"CarPlay"] || [winClass hasPrefix:@"CP"]) return YES;
        if (@available(iOS 13.0, *)) {
            UIScene *scene = window.windowScene;
            if (scene) {
                if ([scene.session.role containsString:@"CarPlay"]) return YES;
                if ([NSStringFromClass(scene.class) containsString:@"CarPlay"]) return YES;
            }
        }
    }
    return NO;
}

static BOOL LGIsCarPlayController(UIViewController *vc) {
    if (!vc) return NO;
    if (vc.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomCarPlay) return YES;
    NSString *vcClass = NSStringFromClass(vc.class);
    if ([vcClass containsString:@"CarPlay"] || [vcClass hasPrefix:@"CP"]) return YES;
    if (@available(iOS 13.0, *)) {
        if (vc.viewIfLoaded && LGIsCarPlayView(vc.viewIfLoaded)) return YES;
    }
    return NO;
}

static BOOL LGTabBarAllowed(void) {
    if (!lgHostEnabled(@"TabBar")) return NO;
    static BOOL excluded = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        id stored = LGGlassPreferenceValue(@"TabBar.Exclusions");
        id list = stored ?: @"TikTok\ncom.zhiliaoapp.musically";
        excluded = LGProcessMatchesExclusionList(list);
    });
    return !excluded;
}

static CGFloat LGTabBarRequiredContentHeight(UITabBar *bar) {
    BOOL landscape = LGTabBarUsesLandscapeMetrics(bar);
    return (landscape ? kLGTabBarLandscapeHeight : 62.0) +
           (landscape ? 8.0 : 10.0);
}

static CGFloat LGTabBarAppliedOverhang(UITabBar *bar) {
    return [objc_getAssociatedObject(bar, kLGTabBarAppliedOverhangKey) doubleValue];
}

static CGRect LGTabBarPillFrame(UITabBar *bar) {
    if (LGIsCarPlayView(bar)) {
        if (CGRectIsEmpty(bar.bounds)) return CGRectZero;
        return CGRectInset(bar.bounds, 4.0, 2.0);
    }
    BOOL landscape = LGTabBarUsesLandscapeMetrics(bar);
    const CGFloat height = landscape ? kLGTabBarLandscapeHeight : 62.0;
    const CGFloat minimumScreenInset = landscape ? 24.0 : 21.0;
    const CGFloat bottomInset = landscape ? 8.0 : 10.0;
    const CGFloat itemSlotWidth = landscape ? 110.0 : 88.6666666667;
    const CGFloat pillEdgePadding = landscape ? 12.0 : 8.0;
    CGFloat availableWidth =
        MAX(0.0, CGRectGetWidth(bar.bounds) - minimumScreenInset * 2.0);
    NSUInteger itemCount = bar.items.count;
    CGFloat intrinsicWidth = itemCount
        ? itemSlotWidth * itemCount + pillEdgePadding * 2.0
        : availableWidth;
    CGFloat width = MIN(availableWidth, intrinsicWidth);
    CGFloat originX = (CGRectGetWidth(bar.bounds) - width) * 0.5;
    CGFloat safeBottom = bar.safeAreaInsets.bottom;
    CGFloat bottom = CGRectGetHeight(bar.bounds)
                   - (safeBottom > 0.0 ? safeBottom - 2.5 : bottomInset);
    return LGTabBarPixelAlignedRect(
        bar,
        CGRectMake(originX, bottom - height, width, height));
}

static CGRect LGTabBarPixelAlignedRect(UITabBar *bar, CGRect rect) {
    CGFloat scale = bar.window.screen.scale;
    if (scale <= 0.0) scale = UIScreen.mainScreen.scale;
    if (scale <= 0.0) scale = 1.0;
    CGFloat minX = round(CGRectGetMinX(rect) * scale) / scale;
    CGFloat minY = round(CGRectGetMinY(rect) * scale) / scale;
    CGFloat maxX = round(CGRectGetMaxX(rect) * scale) / scale;
    CGFloat maxY = round(CGRectGetMaxY(rect) * scale) / scale;
    return CGRectMake(minX, minY, maxX - minX, maxY - minY);
}

static BOOL LGTabBarUsesLandscapeMetrics(UITabBar *bar) {
    if (!bar) return NO;
    CGSize size = bar.window ? bar.window.bounds.size : UIScreen.mainScreen.bounds.size;
    return size.width > size.height;
}

static CGFloat LGTabBarHighlightHeight(UITabBar *bar) {
    return LGTabBarUsesLandscapeMetrics(bar)
        ? kLGTabBarLandscapeHighlightHeight : kLGTabBarPortraitHighlightHeight;
}

static CGFloat LGTabBarLensWidth(UITabBar *bar) {
    UIView *button = LGStockTabBarButtons(bar).firstObject;
    CGFloat width = CGRectGetWidth(button.bounds);
    return width > 0.0 ? width + 16.0 : kLGTabBarPortraitLensWidth;
}

static CGFloat LGTabBarLensHeight(UITabBar *bar) {
    return LGTabBarHighlightHeight(bar) + 16.0;
}

static BOOL LGIsStockTabBar(UITabBar *bar) {
    return bar && [bar isKindOfClass:UITabBar.class];
}

static BOOL LGTabBarCanReceiveTouches(UITabBar *bar) {
    if (!LGTabBarAllowed() || !LGIsStockTabBar(bar) || !bar.window ||
        bar.hidden || bar.alpha < 0.01 || !bar.userInteractionEnabled ||
        LGIsCarPlayView(bar)) return NO;

    for (UIView *view = bar.superview; view; view = view.superview) {
        if (view.hidden || view.alpha < 0.01) return NO;
    }

    CGRect windowFrame = [bar convertRect:bar.bounds toView:bar.window];
    return !CGRectIsEmpty(CGRectIntersection(windowFrame, bar.window.bounds));
}

static BOOL LGIsRTLBar(UITabBar *bar) {
    if (@available(iOS 9.0, *)) {
        if (bar && bar.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft)
            return YES;
        if ([UIView userInterfaceLayoutDirectionForSemanticContentAttribute:
                bar ? bar.semanticContentAttribute : UISemanticContentAttributeUnspecified] == UIUserInterfaceLayoutDirectionRightToLeft)
            return YES;
    }
    return [UIApplication sharedApplication].userInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

static NSArray<UIView *> *LGStockTabBarButtons(UITabBar *bar) {

    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    Class buttonClass = objc_getClass("UITabBarButton");
    if (!buttonClass) return buttons;
    for (UIView *view in bar.subviews) {
        if ([view isKindOfClass:buttonClass]) [buttons addObject:view];
    }
    const BOOL isRTL = LGIsRTLBar(bar);
    [buttons sortUsingComparator:^NSComparisonResult(UIView *left, UIView *right) {
        CGFloat leftX = left.center.x;
        CGFloat rightX = right.center.x;
        if (isRTL) {
            if (leftX > rightX) return NSOrderedAscending;
            if (leftX < rightX) return NSOrderedDescending;
        } else {
            if (leftX < rightX) return NSOrderedAscending;
            if (leftX > rightX) return NSOrderedDescending;
        }
        return NSOrderedSame;
    }];
    return buttons;
}

static void LGRemoveTabBarInjection(UITabBar *bar) {
    if (!bar) return;
    BOOL injected =
        [objc_getAssociatedObject(bar, kLGTabBarStylingKey) boolValue] ||
        objc_getAssociatedObject(bar, kLGTabBarGlassKey) ||
        objc_getAssociatedObject(bar, kLGTabBarVibranceKey) ||
        objc_getAssociatedObject(bar, kLGTabBarSelectedHighlightKey) ||
        objc_getAssociatedObject(bar, kLGTabBarSelectionGlassKey) ||
        objc_getAssociatedObject(bar, kLGTabBarBlueOverlayKey);
    if (!injected) return;

    LGTabBarMotionState *state = LGTabBarMotionStateForBar(bar, NO);
    [state stop];
    state.active = NO;
    state.awaitingTapDestination = NO;
    state.awaitingRestingShape = NO;

    NSArray<NSValue *> *keys = @[
        [NSValue valueWithPointer:kLGTabBarGlassKey],
        [NSValue valueWithPointer:kLGTabBarVibranceKey],
        [NSValue valueWithPointer:kLGTabBarSelectedHighlightKey],
        [NSValue valueWithPointer:kLGTabBarSelectionGlassKey],
        [NSValue valueWithPointer:kLGTabBarBlueOverlayKey]
    ];
    for (NSValue *keyValue in keys) {
        const void *key = keyValue.pointerValue;
        UIView *view = objc_getAssociatedObject(bar, key);
        [view removeFromSuperview];
        objc_setAssociatedObject(bar, key, nil, OBJC_ASSOCIATION_ASSIGN);
    }

    Class backgroundClass = objc_getClass("_UIBarBackground");
    for (UIView *view in bar.subviews) {
        if (backgroundClass && [view isKindOfClass:backgroundClass]) {
            NSNumber *originalHidden = objc_getAssociatedObject(
                bar, kLGTabBarOriginalBackgroundHiddenKey);
            if (originalHidden) view.hidden = originalHidden.boolValue;
            break;
        }
    }
    id storedTint = objc_getAssociatedObject(bar, kLGTabBarOriginalBarTintKey);
    if (storedTint) {
        bar.barTintColor = storedTint == NSNull.null ? nil : storedTint;
        id storedBg = objc_getAssociatedObject(bar, kLGTabBarOriginalBackgroundColorKey);
        bar.backgroundColor = storedBg == NSNull.null ? nil : storedBg;
        objc_setAssociatedObject(bar, kLGTabBarOriginalBarTintKey, nil,
                                 OBJC_ASSOCIATION_ASSIGN);
        objc_setAssociatedObject(bar, kLGTabBarOriginalBackgroundColorKey, nil,
                                 OBJC_ASSOCIATION_ASSIGN);
    }
    NSNumber *originalClips =
        objc_getAssociatedObject(bar, kLGTabBarOriginalClipsKey);
    NSNumber *originalMasks =
        objc_getAssociatedObject(bar, kLGTabBarOriginalMasksKey);
    if (originalClips) bar.clipsToBounds = originalClips.boolValue;
    if (originalMasks) bar.layer.masksToBounds = originalMasks.boolValue;
    objc_setAssociatedObject(bar, kLGTabBarOriginalBackgroundHiddenKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(bar, kLGTabBarOriginalClipsKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(bar, kLGTabBarOriginalMasksKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(bar, kLGTabBarStylingKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(bar, kLGTabBarAppearanceConfiguredKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(bar, kLGTabBarInnerGlowKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
}

static void LGCollectTabBarContentViews(UIView *root,
                                        NSMutableArray<UIView *> *content,
                                        NSUInteger depth) {
    if (!root || depth > 5) return;
    for (UIView *view in root.subviews) {
        NSString *className = NSStringFromClass(view.class);
        if ([className isEqualToString:@"UITabBarSwappableImageView"] ||
            [className isEqualToString:@"UITabBarButtonLabel"]) {
            [content addObject:view];
        }
        LGCollectTabBarContentViews(view, content, depth + 1);
    }
}

static void LGApplyTabBarGlyphColor(UITabBar *bar, UIColor *color) {
    NSArray<UIView *> *buttons = LGStockTabBarButtons(bar);
    NSUInteger selectedIndex = [bar.items indexOfObjectIdenticalTo:bar.selectedItem];
    [buttons enumerateObjectsUsingBlock:^(UIView *button, NSUInteger index,
                                          __unused BOOL *stop) {
        NSMutableArray<UIView *> *content = [NSMutableArray array];
        LGCollectTabBarContentViews(button, content, 0);
        UIColor *glyphColor = index == selectedIndex ? bar.tintColor : color;
        for (UIView *view in content) {
            if (view.layer.compositingFilter) view.layer.compositingFilter = nil;
            if ([view isKindOfClass:UIImageView.class]) {
                if (![((UIImageView *)view).tintColor isEqual:glyphColor])
                    ((UIImageView *)view).tintColor = glyphColor;
            } else if ([view isKindOfClass:UILabel.class]) {
                if (![((UILabel *)view).textColor isEqual:glyphColor])
                    ((UILabel *)view).textColor = glyphColor;
            }
        }
    }];
}

static UIColor *LGTabBarAppearanceGlyphColor(UITabBar *bar) {
    UIUserInterfaceStyle style = bar.traitCollection.userInterfaceStyle;
    if (style == UIUserInterfaceStyleUnspecified)
        style = bar.window.traitCollection.userInterfaceStyle;
    if (style == UIUserInterfaceStyleUnspecified)
        style = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    return style == UIUserInterfaceStyleDark
        ? UIColor.whiteColor : UIColor.blackColor;
}

static BOOL LGTabBarButtonGeometryIsConstraintManaged(UIView *button) {
    if (!button) return YES;
    if (!button.translatesAutoresizingMaskIntoConstraints) return YES;

    Class autoresizing = NSClassFromString(@"NSAutoresizingMaskLayoutConstraint");
    for (NSLayoutConstraint *constraint in button.superview.constraints) {
        if (autoresizing && [constraint isKindOfClass:autoresizing]) continue;
        if (constraint.firstItem == button) return YES;
    }
    for (NSLayoutConstraint *constraint in button.constraints) {
        if (autoresizing && [constraint isKindOfClass:autoresizing]) continue;
        if (constraint.firstItem == button &&
            (constraint.firstAttribute == NSLayoutAttributeWidth ||
             constraint.firstAttribute == NSLayoutAttributeHeight)) return YES;
    }
    return NO;
}

static void LGCenterStockTabBarButtonContent(UIView *button) {
    if (LGTabBarButtonGeometryIsConstraintManaged(button)) return;
    NSMutableArray<UIView *> *content = [NSMutableArray array];
    LGCollectTabBarContentViews(button, content, 0);
    if (!content.count) return;

    CGRect contentBounds = CGRectNull;
    for (UIView *view in content) {
        CGRect rect = [view.superview convertRect:view.frame toView:button];
        contentBounds = CGRectIsNull(contentBounds)
            ? rect : CGRectUnion(contentBounds, rect);
    }
    if (CGRectIsNull(contentBounds)) return;

    CGFloat offset = CGRectGetMidY(button.bounds) - CGRectGetMidY(contentBounds);
    if (fabs(offset) < 0.01) return;
    for (UIView *view in content) {
        CGPoint center = view.center;
        center.y += offset;
        view.center = center;
    }
}

@interface LGTabBarGlyphCopy : NSObject
@property (nonatomic, weak) UIView *source;
@property (nonatomic, strong) UIView *view;
@property (nonatomic, strong) CALayer *originalMask;
@property (nonatomic, strong) CAShapeLayer *inverseMask;
@end

@implementation LGTabBarGlyphCopy
- (void)dealloc {
    if (self.source.layer.mask == self.inverseMask) {
        self.inverseMask.mask = nil;
        self.source.layer.mask = self.originalMask;
    }
    [self.view removeFromSuperview];
}
@end

@interface LGTabBarGlyphOverlay : UIView
@property (nonatomic, strong) NSMapTable<UIView *, LGTabBarGlyphCopy *> *glyphs;
@end

@implementation LGTabBarGlyphOverlay
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.glyphs = [NSMapTable weakToStrongObjectsMapTable];
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
    }
    return self;
}
- (void)setAlpha:(CGFloat)alpha {
    [super setAlpha:alpha];
    for (LGTabBarGlyphCopy *copy in self.glyphs.objectEnumerator)
        copy.view.alpha = alpha * copy.source.alpha;
}
- (void)setHidden:(BOOL)hidden {
    [super setHidden:hidden];
    for (LGTabBarGlyphCopy *copy in self.glyphs.objectEnumerator) {
        copy.view.hidden = hidden || copy.source.hidden;
        if (hidden) {
            if (copy.source.layer.mask == copy.inverseMask) {
                copy.inverseMask.mask = nil;
                copy.source.layer.mask = copy.originalMask;
            }
        } else {
            copy.inverseMask.mask = copy.originalMask;
            copy.source.layer.mask = copy.inverseMask;
        }
    }
}
@end

static UIColor *LGTabBarAccentColor(UITabBar *bar) {
    UIColor *stored = objc_getAssociatedObject(bar, kLGTabBarAccentColorKey);
    if (stored) return stored;

    UIColor *accent = bar.tintColor;
    if (!accent) {
        if (@available(iOS 13.0, *)) {
            UITabBarItemStateAppearance *selected =
                bar.standardAppearance.stackedLayoutAppearance.selected;
            accent = selected.iconColor;
            if (!accent) {
                id titleColor = selected.titleTextAttributes[NSForegroundColorAttributeName];
                if ([titleColor isKindOfClass:[UIColor class]]) accent = titleColor;
            }
        }
    }
    return accent ?: UIColor.systemBlueColor;
}

static UIView *LGTabBarBlueOverlay(UITabBar *bar, BOOL create) {
    LGTabBarGlyphOverlay *overlay = objc_getAssociatedObject(bar, kLGTabBarBlueOverlayKey);
    if (overlay || !create) return overlay;
    overlay = [[LGTabBarGlyphOverlay alloc] initWithFrame:CGRectZero];
    overlay.hidden = YES;
    overlay.alpha = 0.0;
    [bar addSubview:overlay];
    objc_setAssociatedObject(bar, kLGTabBarBlueOverlayKey, overlay,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return overlay;
}

static void LGPositionTabBarBlueOverlay(UITabBar *bar,
                                        LGLiveBackdropView *lens) {
    LGTabBarGlyphOverlay *overlay = (LGTabBarGlyphOverlay *)LGTabBarBlueOverlay(bar, NO);
    if (!overlay || !lens) return;
    NSMutableArray<UIView *> *content = [NSMutableArray array];
    for (UIView *button in LGStockTabBarButtons(bar))
        LGCollectTabBarContentViews(button, content, 0);
    for (UIView *source in overlay.glyphs.keyEnumerator.allObjects) {
        if (![content containsObject:source]) {
            [overlay.glyphs removeObjectForKey:source];
        }
    }
    UIColor *accent = LGTabBarAccentColor(bar);
    CGRect shape = CGRectIsNull(lens.lgShapeRect) ? lens.bounds : lens.lgShapeRect;
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:shape
        cornerRadius:CGRectGetHeight(shape) * 0.5];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (UIView *source in content) {
        LGTabBarGlyphCopy *record = [overlay.glyphs objectForKey:source];
        if (!record) {
            record = [LGTabBarGlyphCopy new];
            record.source = source;
            record.originalMask = source.layer.mask;
            record.inverseMask = [CAShapeLayer layer];
            record.inverseMask.fillColor = UIColor.whiteColor.CGColor;
            record.inverseMask.fillRule = kCAFillRuleEvenOdd;
            record.view = [source isKindOfClass:UIImageView.class]
                ? [[UIImageView alloc] initWithFrame:source.bounds]
                : [[UILabel alloc] initWithFrame:source.bounds];
            UIView *copy = record.view;
            copy.userInteractionEnabled = NO;
            copy.accessibilityElementsHidden = YES;
            copy.layer.anchorPoint = source.layer.anchorPoint;
            CAShapeLayer *mask = [CAShapeLayer layer];
            mask.fillColor = UIColor.whiteColor.CGColor;
            copy.layer.mask = mask;
            [source.superview insertSubview:copy aboveSubview:source];
            [overlay.glyphs setObject:record forKey:source];
        }
        UIView *copy = record.view;
        if (copy.superview != source.superview) [source.superview insertSubview:copy aboveSubview:source];
        CALayer *display = source.layer.presentationLayer ?: source.layer;
        if (!CGRectEqualToRect(copy.bounds, display.bounds)) copy.bounds = display.bounds;
        if (!CGPointEqualToPoint(copy.layer.position, display.position)) copy.layer.position = display.position;
        if (!CATransform3DEqualToTransform(copy.layer.transform, display.transform)) copy.layer.transform = display.transform;
        copy.hidden = overlay.hidden || source.hidden;
        copy.alpha = overlay.alpha * display.opacity;
        if ([source isKindOfClass:UIImageView.class]) {
            UIImageView *original = (UIImageView *)source;
            UIImageView *imageCopy = (UIImageView *)copy;
            UIImage *image = original.highlighted && original.highlightedImage
                ? original.highlightedImage : original.image;
            if (objc_getAssociatedObject(imageCopy, kLGTabBarGlyphSourceImageKey) != image) {
                imageCopy.image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
                objc_setAssociatedObject(imageCopy, kLGTabBarGlyphSourceImageKey, image,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (![imageCopy.tintColor isEqual:accent]) imageCopy.tintColor = accent;
            if (imageCopy.contentMode != original.contentMode) imageCopy.contentMode = original.contentMode;
        } else {
            UILabel *original = (UILabel *)source;
            UILabel *labelCopy = (UILabel *)copy;
            if (![labelCopy.font isEqual:original.font]) labelCopy.font = original.font;
            labelCopy.textAlignment = original.textAlignment;
            labelCopy.numberOfLines = original.numberOfLines;
            labelCopy.lineBreakMode = original.lineBreakMode;
            labelCopy.baselineAdjustment = original.baselineAdjustment;
            labelCopy.adjustsFontSizeToFitWidth = original.adjustsFontSizeToFitWidth;
            labelCopy.minimumScaleFactor = original.minimumScaleFactor;
            if (original.attributedText) {
                NSMutableAttributedString *text = [original.attributedText mutableCopy];
                [text addAttribute:NSForegroundColorAttributeName value:accent
                             range:NSMakeRange(0, text.length)];
                if (![labelCopy.attributedText isEqualToAttributedString:text]) labelCopy.attributedText = text;
            } else if (labelCopy.attributedText || ![labelCopy.text isEqualToString:original.text]) {
                labelCopy.text = original.text;
            }
            if (![labelCopy.textColor isEqual:accent]) labelCopy.textColor = accent;
        }
        CALayer *sourceLayer = source.layer.presentationLayer;
        CALayer *lensLayer = lens.layer.presentationLayer;
        if (!sourceLayer || !lensLayer) {
            sourceLayer = source.layer;
            lensLayer = lens.layer;
        }
        CGPoint origin = [sourceLayer convertPoint:CGPointZero fromLayer:lensLayer];
        CGPoint horizontal = [sourceLayer convertPoint:CGPointMake(1.0, 0.0) fromLayer:lensLayer];
        CGPoint vertical = [sourceLayer convertPoint:CGPointMake(0.0, 1.0) fromLayer:lensLayer];
        CGAffineTransform transform = CGAffineTransformMake(
            horizontal.x - origin.x, horizontal.y - origin.y,
            vertical.x - origin.x, vertical.y - origin.y,
            origin.x - CGRectGetMinX(source.bounds), origin.y - CGRectGetMinY(source.bounds));
        CGPathRef converted = CGPathCreateCopyByTransformingPath(path.CGPath, &transform);
        CAShapeLayer *mask = (CAShapeLayer *)copy.layer.mask;
        mask.frame = copy.bounds;
        mask.path = converted;
        UIBezierPath *outside = [UIBezierPath bezierPathWithRect:
            CGRectMake(0.0, 0.0, CGRectGetWidth(source.bounds), CGRectGetHeight(source.bounds))];
        [outside appendPath:[UIBezierPath bezierPathWithCGPath:converted]];
        record.inverseMask.frame = source.bounds;
        record.inverseMask.path = outside.CGPath;
        if (!overlay.hidden && source.layer.mask != record.inverseMask) {
            record.originalMask = source.layer.mask;
            record.inverseMask.mask = record.originalMask;
            source.layer.mask = record.inverseMask;
        }
        CGPathRelease(converted);
    }
    [CATransaction commit];
}

static LGVibranceGlowView *LGTabBarInnerGlow(UITabBar *bar, BOOL create) {
    if (!bar) return nil;
    LGVibranceGlowView *glow = objc_getAssociatedObject(bar, kLGTabBarInnerGlowKey);
    if (glow || !create) return glow;

    LGLiveBackdropView *glass = objc_getAssociatedObject(bar, kLGTabBarGlassKey);
    if (!glass) return nil;

    glow = [[LGVibranceGlowView alloc] initWithFrame:glass.bounds];
    glow.brightness = 0.12;
    glow.diameter = 280.0;
    glow.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    glow.userInteractionEnabled = NO;
    glow.alpha = 0.0;
    glow.hidden = YES;

    [glass addSubview:glow];
    objc_setAssociatedObject(bar, kLGTabBarInnerGlowKey, glow, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return glow;
}

static void LGApplyTabBarNudge(UITabBar *bar, CGFloat shiftX, CGFloat scale) {
    if (!bar) return;
    NSValue *original = objc_getAssociatedObject(bar, kLGTabBarOriginalSublayerTransformKey);
    BOOL resting = shiftX == 0.0 && scale == 1.0;
    if (!original && resting) return;
    if (!original) {
        original = [NSValue valueWithCGAffineTransform:bar.transform];
        objc_setAssociatedObject(bar, kLGTabBarOriginalSublayerTransformKey, original,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGPoint pivot = CGPointMake(CGRectGetMidX(LGTabBarPillFrame(bar)), CGRectGetMidY(LGTabBarPillFrame(bar)));
    CGPoint anchor = CGPointMake(CGRectGetMinX(bar.bounds) + bar.layer.anchorPoint.x * CGRectGetWidth(bar.bounds),
                                CGRectGetMinY(bar.bounds) + bar.layer.anchorPoint.y * CGRectGetHeight(bar.bounds));
    CGAffineTransform motion = CGAffineTransformMake(scale, 0.0, 0.0, scale,
        shiftX + (pivot.x - anchor.x) * (1.0 - scale), (pivot.y - anchor.y) * (1.0 - scale));
    bar.transform = CGAffineTransformConcat(original.CGAffineTransformValue, motion);
    [CATransaction commit];
    if (resting)
        objc_setAssociatedObject(bar, kLGTabBarOriginalSublayerTransformKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static void LGConfigureTabBarAppearance(UITabBar *bar) {
    if (!bar || !LGTabBarAllowed() || !LGIsStockTabBar(bar) || LGIsCarPlayView(bar)) return;
    if ([objc_getAssociatedObject(bar, kLGTabBarAppearanceConfiguredKey) boolValue]) return;
    objc_setAssociatedObject(bar, kLGTabBarAppearanceConfiguredKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UIColor *fallback = LGTabBarAppearanceGlyphColor(bar);
    bar.unselectedItemTintColor = fallback;
    if (@available(iOS 13.0, *)) {
        UITabBarAppearance *appearance = bar.standardAppearance;
        if (!appearance) appearance = [[UITabBarAppearance alloc] init];
        else appearance = [appearance copy];
        appearance.stackedLayoutAppearance.normal.iconColor = fallback;
        NSMutableDictionary *stackedAttrs = [appearance.stackedLayoutAppearance.normal.titleTextAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
        stackedAttrs[NSForegroundColorAttributeName] = fallback;
        appearance.stackedLayoutAppearance.normal.titleTextAttributes = stackedAttrs;

        appearance.inlineLayoutAppearance.normal.iconColor = fallback;
        NSMutableDictionary *inlineAttrs = [appearance.inlineLayoutAppearance.normal.titleTextAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
        inlineAttrs[NSForegroundColorAttributeName] = fallback;
        appearance.inlineLayoutAppearance.normal.titleTextAttributes = inlineAttrs;

        appearance.compactInlineLayoutAppearance.normal.iconColor = fallback;
        NSMutableDictionary *compactAttrs = [appearance.compactInlineLayoutAppearance.normal.titleTextAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
        compactAttrs[NSForegroundColorAttributeName] = fallback;
        appearance.compactInlineLayoutAppearance.normal.titleTextAttributes = compactAttrs;

        bar.standardAppearance = appearance;
        if (@available(iOS 15.0, *)) {
            bar.scrollEdgeAppearance = appearance;
        }
    }
}

static void LGStyleStockTabBar(UITabBar *bar) {
    if ([objc_getAssociatedObject(bar, kLGTabBarNativeLayoutKey) boolValue]) return;
    if (!LGTabBarAllowed()) {
        LGRemoveTabBarInjection(bar);
        return;
    }
    if (!LGIsStockTabBar(bar) || !bar.window ||
        [objc_getAssociatedObject(bar, kLGTabBarStylingKey) boolValue]) return;

    if (!LGIsCarPlayView(bar)) {
        LGConfigureTabBarAppearance(bar);
    }

    objc_setAssociatedObject(bar, kLGTabBarStylingKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    objc_setAssociatedObject(bar, kLGTabBarOriginalClipsKey,
                             @(bar.clipsToBounds),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(bar, kLGTabBarOriginalMasksKey,
                             @(bar.layer.masksToBounds),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (bar.clipsToBounds) bar.clipsToBounds = NO;
    if (bar.layer.masksToBounds) bar.layer.masksToBounds = NO;

    UIView *stockBackground = nil;
    Class backgroundClass = objc_getClass("_UIBarBackground");
    for (UIView *view in bar.subviews) {
        if (backgroundClass && [view isKindOfClass:backgroundClass]) {
            stockBackground = view;
            break;
        }
    }
    if (stockBackground) {
        objc_setAssociatedObject(bar, kLGTabBarOriginalBackgroundHiddenKey,
                                 @(stockBackground.hidden),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        stockBackground.hidden = YES;
    }

    if (object_getClass(bar) == objc_getClass("UITabBar")) {
        UIColor *clear = [UIColor colorWithRed:0.0 green:0.0 blue:0.0 alpha:0.0];
        if (!objc_getAssociatedObject(bar, kLGTabBarOriginalBarTintKey)) {
            objc_setAssociatedObject(bar, kLGTabBarOriginalBarTintKey,
                                     bar.barTintColor ?: NSNull.null,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(bar, kLGTabBarOriginalBackgroundColorKey,
                                     bar.backgroundColor ?: NSNull.null,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!CGColorEqualToColor(bar.barTintColor.CGColor, clear.CGColor))
            bar.barTintColor = clear;
        if (!CGColorEqualToColor(bar.backgroundColor.CGColor, clear.CGColor))
            bar.backgroundColor = clear;
    }

    CGRect pillFrame = LGTabBarPillFrame(bar);
    if (CGRectIsEmpty(pillFrame)) {
        objc_setAssociatedObject(bar, kLGTabBarStylingKey, nil,
                                 OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    const CGFloat height = CGRectGetHeight(pillFrame);

    LGVibranceView *vibrance = objc_getAssociatedObject(bar, kLGTabBarVibranceKey);
    if (!vibrance) {
        vibrance = [[LGVibranceView alloc] initWithFrame:pillFrame];
        if (vibrance) {
            vibrance.userInteractionEnabled = NO;
            [bar insertSubview:vibrance atIndex:0];
            objc_setAssociatedObject(bar, kLGTabBarVibranceKey, vibrance,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    if (vibrance && CGAffineTransformIsIdentity(vibrance.transform) &&
        !CGRectEqualToRect(vibrance.frame, pillFrame)) {
        vibrance.frame = pillFrame;
        vibrance.layer.cornerRadius = height * 0.5;
        [vibrance applyFilters];
    }

    LGLiveBackdropView *glass = objc_getAssociatedObject(bar, kLGTabBarGlassKey);
    if (!glass) {
        glass = LGCreateRegisteredGlass(pillFrame, nil, @"TabBar");
        if (glass) {
            glass.userInteractionEnabled = NO;
            if (vibrance) [bar insertSubview:glass aboveSubview:vibrance];
            else [bar insertSubview:glass atIndex:0];
            objc_setAssociatedObject(bar, kLGTabBarGlassKey, glass,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    if (glass && CGAffineTransformIsIdentity(glass.transform) &&
        !CGRectEqualToRect(glass.frame, pillFrame)) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        glass.frame = pillFrame;
        [glass.layer setNeedsDisplay];
        [CATransaction commit];
        [glass applyFilters];
        NSUInteger generation =
            [objc_getAssociatedObject(bar, kLGTabBarGeometryGenerationKey)
                unsignedIntegerValue] + 1;
        objc_setAssociatedObject(bar, kLGTabBarGeometryGenerationKey,
                                 @(generation),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UITabBar *weakBar = bar;
        __weak LGLiveBackdropView *weakGlass = glass;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC),
                       dispatch_get_main_queue(), ^{
            UITabBar *strongBar = weakBar;
            LGLiveBackdropView *strongGlass = weakGlass;
            if (!strongBar || !strongGlass.window ||
                [objc_getAssociatedObject(strongBar,
                    kLGTabBarGeometryGenerationKey) unsignedIntegerValue] !=
                    generation) return;
            [strongGlass.layer setNeedsDisplay];
            [strongGlass applyFilters];
        });
    }
    if (glass && fabs(glass.layer.cornerRadius - height * 0.5) > 0.01)
        glass.layer.cornerRadius = height * 0.5;
    if (@available(iOS 13.0, *)) glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.layer.masksToBounds = YES;

    if (LGIsCarPlayView(bar)) {
        objc_setAssociatedObject(bar, kLGTabBarStylingKey, nil,
                                 OBJC_ASSOCIATION_ASSIGN);
        return;
    }

    NSArray<UIView *> *buttons = LGStockTabBarButtons(bar);
    if (buttons.count) {
        UIView *highlight =
            objc_getAssociatedObject(bar, kLGTabBarSelectedHighlightKey);
        if (!highlight) {
            highlight = [[LGBlurView alloc] initWithFrame:CGRectZero blurRadius:1.5];
            highlight.userInteractionEnabled = NO;
            highlight.layer.masksToBounds = YES;
            if (@available(iOS 13.0, *)) {
                highlight.layer.cornerCurve = kCACornerCurveContinuous;
            }
            if (glass) [bar insertSubview:highlight aboveSubview:glass];
            else [bar insertSubview:highlight atIndex:0];
            objc_setAssociatedObject(bar, kLGTabBarSelectedHighlightKey,
                                     highlight,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        LGTabBarMotionState *motion = LGTabBarMotionStateForBar(bar, NO);
        BOOL transitioning = motion &&
            (motion.active || motion.awaitingTapDestination ||
             motion.awaitingRestingShape);
        NSUInteger selectedIndex = [bar.items indexOfObjectIdenticalTo:bar.selectedItem];
        if (selectedIndex != NSNotFound && selectedIndex < buttons.count) {
            BOOL dark = bar.traitCollection.userInterfaceStyle ==
                        UIUserInterfaceStyleDark;
            if (!transitioning) {
                UIView *selectedButton = buttons[selectedIndex];
                CGRect buttonFrame = [selectedButton.superview
                    convertRect:selectedButton.frame toView:bar];
                CGRect highlightBounds = CGRectMake(0.0, 0.0,
                                                    CGRectGetWidth(buttonFrame),
                                                    LGTabBarHighlightHeight(bar));
                CGPoint highlightCenter = CGPointMake(CGRectGetMidX(buttonFrame),
                                                      CGRectGetMidY(pillFrame));
                if (!CGRectEqualToRect(highlight.bounds, highlightBounds))
                    highlight.bounds = highlightBounds;
                if (!CGPointEqualToPoint(highlight.center, highlightCenter))
                    highlight.center = highlightCenter;
                if (fabs(highlight.layer.cornerRadius -
                         LGTabBarHighlightHeight(bar) * 0.5) > 0.01)
                    highlight.layer.cornerRadius = LGTabBarHighlightHeight(bar) * 0.5;
                highlight.backgroundColor =
                    [UIColor colorWithWhite:dark ? 1.0 : 0.0
                                      alpha:dark ? 0.10 : 0.06];
                highlight.alpha = 1.0;
                highlight.hidden = NO;
            } else {
                highlight.hidden = NO;
                if (!motion.awaitingRestingShape) highlight.alpha = 0.0;
            }
        } else {
            highlight.hidden = YES;
        }
    }

    LGTabBarInnerGlow(bar, YES);
    LGApplyTabBarGlyphColor(bar, LGTabBarAppearanceGlyphColor(bar));

    objc_setAssociatedObject(bar, kLGTabBarStylingKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
}

static UITabBar *LGTabBarForButton(UIView *button) {
    for (UIView *view = button.superview; view; view = view.superview) {
        if ([view isKindOfClass:[UITabBar class]]) return (UITabBar *)view;
    }
    return nil;
}

static BOOL LGTabBarRemapButtonFrame(UIView *button, CGRect *frame) {
    if (!button || !LGTabBarAllowed() || LGIsCarPlayView(button)) return NO;
    UITabBar *bar = LGTabBarForButton(button);
    if (!bar || !LGIsStockTabBar(bar) || !bar.window || LGIsCarPlayView(bar)) return NO;
    if (!objc_getAssociatedObject(bar, kLGTabBarGlassKey)) return NO;

    CGFloat barWidth = CGRectGetWidth(bar.bounds);
    if (barWidth < 1.0) return NO;

    if ([objc_getAssociatedObject(bar, kLGTabBarNativeLayoutKey) boolValue]) {
        objc_setAssociatedObject(button, kLGTabBarOriginalButtonFrameKey,
                                 [NSValue valueWithCGRect:*frame],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(button, kLGTabBarRemapOutKey, nil,
                                 OBJC_ASSOCIATION_ASSIGN);
        *frame = button.frame;
        return YES;
    }

    NSValue *previous = objc_getAssociatedObject(button, kLGTabBarRemapOutKey);
    if (previous && CGRectEqualToRect(previous.CGRectValue, *frame)) return NO;
    objc_setAssociatedObject(button, kLGTabBarOriginalButtonFrameKey,
                             [NSValue valueWithCGRect:*frame],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    CGRect pill = CGRectInset(LGTabBarPillFrame(bar), 4.0, 0.0);
    if (CGRectIsEmpty(pill)) return NO;
    CGRect source = CGRectNull;
    for (UIView *tabButton in LGStockTabBarButtons(bar)) {
        NSValue *value = objc_getAssociatedObject(
            tabButton, kLGTabBarOriginalButtonFrameKey);
        if (!value) continue;
        source = CGRectIsNull(source) ? value.CGRectValue
                                     : CGRectUnion(source, value.CGRectValue);
    }
    if (CGRectIsNull(source) || CGRectGetWidth(source) < 1.0)
        source = CGRectMake(0.0, 0.0, barWidth, CGRectGetHeight(*frame));
    CGFloat scale = CGRectGetWidth(pill) / CGRectGetWidth(source);

    CGRect mapped = *frame;
    mapped.origin.x = CGRectGetMinX(pill) +
        (CGRectGetMinX(*frame) - CGRectGetMinX(source)) * scale;
    mapped.size.width = CGRectGetWidth(*frame) * scale;
    if (!LGTabBarUsesLandscapeMetrics(bar) && bar.items.count > 1) {
        CGFloat width = MIN(CGRectGetWidth(pill), MAX(74.0, CGRectGetWidth(pill) / bar.items.count));
        CGFloat sourceSpan = CGRectGetWidth(source) - CGRectGetWidth(*frame);
        CGFloat fraction = sourceSpan > 0.0
            ? (CGRectGetMinX(*frame) - CGRectGetMinX(source)) / sourceSpan : 0.5;
        mapped.size.width = width;
        mapped.origin.x = CGRectGetMinX(pill) + fraction * (CGRectGetWidth(pill) - width);
    }
    CGFloat overhang = CGRectGetHeight(bar.bounds) + 0.5 >=
                       LGTabBarRequiredContentHeight(bar)
        ? LGTabBarAppliedOverhang(bar) : 0.0;
    CGFloat height = MAX(1.0, CGRectGetHeight(*frame) - overhang);
    mapped.size.height = height;
    mapped.origin.y = CGRectGetMidY(pill) - height * 0.5;
    objc_setAssociatedObject(button, kLGTabBarRemapOutKey,
                             [NSValue valueWithCGRect:mapped],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    *frame = mapped;
    return YES;
}

static void LGStopTabBarSelectionAnimation(LGLiveBackdropView *lens) {
    UIViewPropertyAnimator *animator =
        objc_getAssociatedObject(lens, kLGTabBarSelectionAnimatorKey);
    [animator stopAnimation:YES];
    objc_setAssociatedObject(lens, kLGTabBarSelectionAnimatorKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
}

static LGLiveBackdropView *LGTabBarSelectionLens(UITabBar *bar) {
    if (!LGTabBarAllowed() || !LGIsStockTabBar(bar)) return nil;
    LGLiveBackdropView *lens =
        objc_getAssociatedObject(bar, kLGTabBarSelectionGlassKey);
    if (lens) return lens;

    if (!lgHostEnabled(@"TabBarSelection")) return nil;
    NSString *filterType = LGFilterTypeForHostPrefix(@"TabBarSelection");
    if (!filterType) return nil;
    lens = [[LGTabBarSelectionLensView alloc] initWithFrame:CGRectZero groupName:nil filterType:filterType];
    if (!lens) return nil;
    lgTrackGlass(lens, @"TabBarSelection", nil);
    lens.userInteractionEnabled = NO;
    lens.hidden = YES;
    lens.alpha = 0.0;
    lens.layer.masksToBounds = NO;
    if (@available(iOS 13.0, *)) lens.layer.cornerCurve = kCACornerCurveContinuous;

    LGLiveBackdropView *base = objc_getAssociatedObject(bar, kLGTabBarGlassKey);
    if (base) [bar insertSubview:lens aboveSubview:base];
    else [bar insertSubview:lens atIndex:0];
    objc_setAssociatedObject(bar, kLGTabBarSelectionGlassKey, lens,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return lens;
}

static CGRect LGTabBarLensFrameForButton(UITabBar *bar, UIView *button) {
    CGRect buttonFrame = [button.superview convertRect:button.frame toView:bar];
    CGRect pillFrame = LGTabBarPillFrame(bar);
    const CGFloat height = LGTabBarLensHeight(bar);
    const CGFloat width = LGTabBarLensWidth(bar);
    CGFloat centerX = CGRectGetMidX(buttonFrame);
    return CGRectMake(centerX - width * 0.5,
                      CGRectGetMidY(pillFrame) - height * 0.5,
                      width, height);
}

static LGTabBarMotionState *LGTabBarMotionStateForBar(UITabBar *bar,
                                                       BOOL create) {
    LGTabBarMotionState *state =
        objc_getAssociatedObject(bar, kLGTabBarMotionStateKey);
    if (!state && create) {
        state = [LGTabBarMotionState new];
        state.bar = bar;
        objc_setAssociatedObject(bar, kLGTabBarMotionStateKey, state,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

static BOOL LGTabBarMotionRange(UITabBar *bar, CGFloat *minimum,
                                CGFloat *maximum) {
    NSArray<UIView *> *buttons = LGStockTabBarButtons(bar);
    if (!buttons.count) return NO;
    UIView *first = buttons.firstObject;
    UIView *last = buttons.lastObject;
    CGRect firstFrame = [first.superview convertRect:first.frame toView:bar];
    CGRect lastFrame = [last.superview convertRect:last.frame toView:bar];
    CGFloat x1 = CGRectGetMidX(firstFrame);
    CGFloat x2 = CGRectGetMidX(lastFrame);
    if (minimum) *minimum = MIN(x1, x2) - 6.0;
    if (maximum) *maximum = MAX(x1, x2) + 6.0;
    return YES;
}

static void LGBeginTabBarLiquidMotion(UITabBar *bar,
                                      LGLiveBackdropView *lens,
                                      UITabBarButton *button,
                                      UITouch *touch) {

    LGTabBarMotionState *state = LGTabBarMotionStateForBar(bar, YES);
    [state stop];
    CGRect frame = LGTabBarLensFrameForButton(bar, button);
    CGRect buttonFrame =
        [button.superview convertRect:button.frame toView:bar];
    CGFloat centerX = CGRectGetMidX(frame);
    UIView *highlight =
        objc_getAssociatedObject(bar, kLGTabBarSelectedHighlightKey);
    CGFloat restingCenterX = highlight
        ? highlight.center.x : CGRectGetMidX(buttonFrame);
    CGFloat restingWidth = highlight && CGRectGetWidth(highlight.bounds) > 0.0
        ? CGRectGetWidth(highlight.bounds) : CGRectGetWidth(buttonFrame);
    state.bar = bar;
    state.lens = lens;
    state.generation += 1;
    state.awaitingTapDestination = NO;
    state.awaitingRestingShape = NO;
    state.active = YES;
    state.targetCenterX = centerX;
    state.targetWidth = LGTabBarLensWidth(bar);
    state.targetHeight = LGTabBarLensHeight(bar);
    state.renderedCenterX = restingCenterX;
    state.renderedWidth = restingWidth;
    state.restingTargetWidth = restingWidth;
    state.tapTravel = centerX - restingCenterX;
    state.renderedHeight = LGTabBarHighlightHeight(bar);
    state.widthVelocity = 0.0;
    state.heightVelocity = 0.0;
    state.centerVelocity = 0.0;
    state.deformation = 0.0;
    state.deformationVelocity = 0.0;
    state.velocityX = 0.0;
    state.gestureStartX = touch ? [touch locationInView:bar].x : centerX;
    state.barTargetX = 0.0;
    state.barOffsetX = 0.0;
    state.barScale = 1.0;
    state.barPressed = YES;
    state.touchOffsetX = state.gestureStartX - centerX;
    state.lastTouchX = state.gestureStartX;
    state.dragged = NO;
    state.gestureStartTime = CACurrentMediaTime();
    state.tapCollapseTime = state.gestureStartTime + 0.28;
    state.lastTouchTime = state.gestureStartTime;
    CGFloat restingHeight = LGTabBarHighlightHeight(bar);
    LGSetTabBarLensPill(bar, lens,
        CGRectMake(restingCenterX - restingWidth * 0.5,
                   CGRectGetMidY(LGTabBarPillFrame(bar)) - restingHeight * 0.5,
                   restingWidth, restingHeight));
    [state start];
}

static void LGShowTabBarSelectionLens(UITabBarButton *button, UITouch *touch) {
    if (!LGTabBarAllowed()) return;
    UITabBar *bar = LGTabBarForButton(button);
    if (!LGIsStockTabBar(bar)) return;
    LGStyleStockTabBar(bar);

    LGLiveBackdropView *lens = LGTabBarSelectionLens(bar);
    if (!lens) return;
    LGStopTabBarSelectionAnimation(lens);

    [(LGTabBarSelectionLensView *)lens moveToFront];
    LGSetTabBarLensPill(bar, lens, LGTabBarLensFrameForButton(bar, button));
    lens.hidden = NO;
    lens.alpha = 0.0;
    lens.transform = CGAffineTransformIdentity;
    lens.backgroundColor = UIColor.clearColor;
    UIView *selectedHighlight =
        objc_getAssociatedObject(bar, kLGTabBarSelectedHighlightKey);
    selectedHighlight.hidden = NO;
    selectedHighlight.alpha = 1.0;
    if (!objc_getAssociatedObject(bar, kLGTabBarOriginalTintKey)) {
        objc_setAssociatedObject(bar, kLGTabBarAccentColorKey,
                                 LGTabBarAccentColor(bar),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kLGTabBarOriginalTintKey,
                                 bar.tintColor ?: NSNull.null,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIColor *neutralTint = bar.unselectedItemTintColor;
    if (!neutralTint) {
        neutralTint = [UIColor colorWithWhite:
            bar.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark
                ? 0.65 : 0.35 alpha:1.0];
    }
    bar.tintColor = neutralTint;
    LGBeginTabBarLiquidMotion(bar, lens, button, touch);
    UIView *blueOverlay = LGTabBarBlueOverlay(bar, YES);
    LGPositionTabBarBlueOverlay(bar, lens);
    [bar bringSubviewToFront:blueOverlay];

    [(LGTabBarSelectionLensView *)lens moveToFront];
    blueOverlay.hidden = NO;
    blueOverlay.alpha = 0.0;

    UIViewPropertyAnimator *animator =
        [[UIViewPropertyAnimator alloc] initWithDuration:0.12
                                                  curve:UIViewAnimationCurveEaseOut
                                             animations:nil];
    [animator addAnimations:^{
        blueOverlay.alpha = 1.0;
    }];
    objc_setAssociatedObject(lens, kLGTabBarSelectionAnimatorKey, animator,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [animator startAnimation];

    LGVibranceGlowView *glow = LGTabBarInnerGlow(bar, YES);
    if (glow && touch) {
        LGLiveBackdropView *glass = objc_getAssociatedObject(bar, kLGTabBarGlassKey);
        if (glass) {
            CGPoint p = [touch locationInView:glass];
            [glow showAtPoint:p];
        }
    }
}

static void LGMoveTabBarSelectionLens(UITabBarButton *button, UITouch *touch) {
    UITabBar *bar = LGTabBarForButton(button);
    LGLiveBackdropView *lens =
        objc_getAssociatedObject(bar, kLGTabBarSelectionGlassKey);
    if (!lens || lens.hidden) return;

    CGPoint point = [touch locationInView:bar];
    LGTabBarMotionState *state = LGTabBarMotionStateForBar(bar, YES);
    if (fabs(point.x - state.gestureStartX) > 4.0) state.dragged = YES;
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval dt = MAX(now - state.lastTouchTime, 0.001);
    CGFloat rawVelocity = (point.x - state.lastTouchX) / dt;
    CGFloat blend = 1.0 - exp(-dt / 0.03);
    state.velocityX += (fmin(fmax(rawVelocity, -3000.0), 3000.0) - state.velocityX) * blend;
    state.lastTouchX = point.x;
    state.lastTouchTime = now;

    LGVibranceGlowView *glow = LGTabBarInnerGlow(bar, NO);
    if (glow && !glow.hidden && touch) {
        LGLiveBackdropView *glass = objc_getAssociatedObject(bar, kLGTabBarGlassKey);
        if (glass) {
            CGPoint p = [touch locationInView:glass];
            [glow moveToPoint:p];
        }
    }

    CGFloat minimum = 0.0, maximum = 0.0;
    if (!LGTabBarMotionRange(bar, &minimum, &maximum)) return;
    CGFloat overshoot = point.x - state.touchOffsetX - fmin(fmax(point.x - state.touchOffsetX, minimum), maximum);
    state.barTargetX = 8.0 * overshoot / (100.0 + fabs(overshoot));
    state.active = YES;
    state.targetCenterX = fmin(fmax(point.x - state.touchOffsetX, minimum), maximum);
    state.targetWidth = LGTabBarLensWidth(bar);
    state.targetHeight = LGTabBarLensHeight(bar);
    [state start];
}

static UITabBarButton *LGNearestTabBarButton(UITabBar *bar, CGFloat centerX) {
    UITabBarButton *nearest = nil;
    CGFloat nearestDistance = CGFLOAT_MAX;
    for (UIView *view in LGStockTabBarButtons(bar)) {
        CGRect frame = [view.superview convertRect:view.frame toView:bar];
        CGFloat distance = fabs(CGRectGetMidX(frame) - centerX);
        if (distance < nearestDistance) {
            nearestDistance = distance;
            nearest = (UITabBarButton *)view;
        }
    }
    return nearest;
}

static void LGCommitTabBarSelectionAtLens(UITabBarButton *trackingButton,
                                          UITouch *touch) {
    UITabBar *bar = LGTabBarForButton(trackingButton);
    LGLiveBackdropView *lens =
        objc_getAssociatedObject(bar, kLGTabBarSelectionGlassKey);
    CGPoint touchInBar = touch ? [touch locationInView:bar] : CGPointZero;
    NSMutableString *log = [NSMutableString stringWithFormat:
        @"[TABBAR INTERACTION] bar=%p tracking=%p touch=%@ lens=%p "
         "lensHidden=%d lensFrame=%@ selectedBefore=%p\n",
        bar, trackingButton, NSStringFromCGPoint(touchInBar), lens,
        lens.hidden, NSStringFromCGRect(LGTabBarLensPillRect(lens)), bar.selectedItem];
    if (!lens || lens.hidden) {
        [log appendString:@"result=aborted-no-visible-lens\n"];
        LGPersistTabBarDump(log, @"interaction-release");
        return;
    }

    LGTabBarMotionState *state = LGTabBarMotionStateForBar(bar, NO);
    UITabBarButton *target = state && !state.dragged
        ? trackingButton : LGNearestTabBarButton(bar, LGTabBarLensPillCenter(lens).x);
    if (!target) {
        [log appendString:@"result=aborted-no-nearest-button\n"];
        LGPersistTabBarDump(log, @"interaction-release");
        return;
    }

    BOOL originalWillCommit =
        target == trackingButton &&
        CGRectContainsPoint(trackingButton.bounds,
                            [touch locationInView:trackingButton]);

    NSArray<UIView *> *buttons = LGStockTabBarButtons(bar);
    NSUInteger index = [buttons indexOfObjectIdenticalTo:target];
    [buttons enumerateObjectsUsingBlock:^(UIView *button, NSUInteger buttonIndex,
                                          __unused BOOL *stop) {
        CGRect frame = [button.superview convertRect:button.frame toView:bar];
        [log appendFormat:@"button[%lu]=%p frame=%@ centerX=%.2f%@\n",
            (unsigned long)buttonIndex, button, NSStringFromCGRect(frame),
            CGRectGetMidX(frame), button == target ? @" TARGET" : @""];
    }];
    [log appendFormat:
        @"target=%p targetIndex=%@ itemCount=%lu delegate=%p/%@ "
         "originalWillCommit=%d\n",
        target, index == NSNotFound ? @"NSNotFound" :
            [NSString stringWithFormat:@"%lu", (unsigned long)index],
        (unsigned long)bar.items.count, bar.delegate,
        NSStringFromClass([bar.delegate class]), originalWillCommit];
    if (originalWillCommit) {
        [log appendString:@"result=native-original-button\n"];
        LGPersistTabBarDump(log, @"interaction-release");
        return;
    }
    if (index == NSNotFound || index >= bar.items.count) {
        [log appendString:@"result=aborted-index-item-mismatch\n"];
        LGPersistTabBarDump(log, @"interaction-release");
        return;
    }
    UITabBarItem *item = bar.items[index];

    id delegate = bar.delegate;
    if ([delegate isKindOfClass:[UITabBarController class]]) {
        UITabBarController *controller = (UITabBarController *)delegate;
        NSString *initialLog = [log copy];
        void (^commitBlock)(void) = ^{
            controller.selectedIndex = index;
            NSString *result = [initialLog stringByAppendingFormat:
                @"result=deferred-controller-index selectedAfter=%p "
                 "controllerIndexAfter=%lu\n",
                bar.selectedItem, (unsigned long)controller.selectedIndex];
            LGPersistTabBarDump(result, @"interaction-release");
        };
        if (state && (state.active || state.awaitingTapDestination)) {
            state.onArrival = commitBlock;
        } else {
            dispatch_async(dispatch_get_main_queue(), commitBlock);
        }
        return;
    }

    NSString *initialLog = [log copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        bar.selectedItem = item;
        SEL didSelect = @selector(tabBar:didSelectItem:);
        BOOL calledDelegate = [delegate respondsToSelector:didSelect];
        if (calledDelegate) {
            ((void (*)(id, SEL, UITabBar *, UITabBarItem *))objc_msgSend)(
                delegate, didSelect, bar, item);
        }
        NSString *result = [initialLog stringByAppendingFormat:
            @"result=deferred-standalone delegateCallback=%d selectedAfter=%p\n",
            calledDelegate, bar.selectedItem];
        LGPersistTabBarDump(result, @"interaction-release");
    });
}

static void LGFinalizeTabBarSelection(UITabBar *bar,
                                      LGLiveBackdropView *lens,
                                      LGTabBarMotionState *state) {
    if (!bar || !lens || lens.hidden) return;
    UIView *blueOverlay = LGTabBarBlueOverlay(bar, NO);
    UIView *highlight =
        objc_getAssociatedObject(bar, kLGTabBarSelectedHighlightKey);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    lens.alpha = 0.0;
    lens.hidden = YES;
    lens.backgroundColor = UIColor.clearColor;
    highlight.alpha = 1.0;
    highlight.hidden = NO;
    if (blueOverlay) {
        blueOverlay.hidden = YES;
        blueOverlay.alpha = 0.0;
    }
    [CATransaction commit];
    id originalTint =
        objc_getAssociatedObject(bar, kLGTabBarOriginalTintKey);
    bar.tintColor = originalTint == NSNull.null ? nil : originalTint;
    objc_setAssociatedObject(bar, kLGTabBarOriginalTintKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(bar, kLGTabBarAccentColorKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
    [state stop];
    LGStyleStockTabBar(bar);
}

static void LGHideTabBarSelectionLens(UITabBarButton *button) {
    UITabBar *bar = LGTabBarForButton(button);
    if (bar) {
        LGTabBarMotionState *motion = LGTabBarMotionStateForBar(bar, NO);
        motion.barTargetX = 0.0;
        motion.barPressed = NO;
        LGVibranceGlowView *glow = LGTabBarInnerGlow(bar, NO);
        if (glow && !glow.hidden) {
            [glow hideGlow];
        }
    }
    LGLiveBackdropView *lens =
        objc_getAssociatedObject(bar, kLGTabBarSelectionGlassKey);
    if (!lens || lens.hidden) return;
    LGStopTabBarSelectionAnimation(lens);
    LGTabBarMotionState *state = LGTabBarMotionStateForBar(bar, NO);
    BOOL isTap = state && !state.dragged;
    UITabBarButton *nearest = isTap
        ? button : LGNearestTabBarButton(bar, LGTabBarLensPillCenter(lens).x);
    CGRect frame = nearest
        ? [nearest.superview convertRect:nearest.frame toView:bar]
        : CGRectZero;
    if (state) {

        state.active = isTap;
        state.targetCenterX = nearest ? CGRectGetMidX(frame)
                                      : LGTabBarLensPillCenter(lens).x;
        state.targetWidth = isTap ? LGTabBarLensWidth(bar)
                                  : (nearest ? CGRectGetWidth(frame)
                                             : state.renderedWidth);
        state.targetHeight = isTap ? LGTabBarLensHeight(bar)
                                   : LGTabBarHighlightHeight(bar);
        state.awaitingTapDestination = isTap;
        if (isTap) state.tapCollapseTime = MAX(state.tapCollapseTime, CACurrentMediaTime());
        state.awaitingRestingShape = !isTap;
        state.restingTargetWidth = nearest ? CGRectGetWidth(frame)
                                           : state.renderedWidth;
        if (!isTap) {
            state.collapseStartDistance =
                hypot(state.renderedWidth - state.targetWidth,
                      state.renderedHeight - state.targetHeight);
        }
        state.destinationStartTime = CACurrentMediaTime();
        [state start];
    }

}

static void LGPersistTabBarDump(NSString *dump, NSString *reason) {
    if (!dump.length) return;
    NSString *path = [NSTemporaryDirectory()
        stringByAppendingPathComponent:@"liquidass-tabbar.plist"];
    NSArray *existing = [NSArray arrayWithContentsOfFile:path];
    NSMutableArray *entries = [existing isKindOfClass:[NSArray class]]
        ? [existing mutableCopy] : [NSMutableArray array];
    [entries addObject:@{
        @"timestamp": @([[NSDate date] timeIntervalSince1970]),
        @"bundle": NSBundle.mainBundle.bundleIdentifier ?: @"unknown",
        @"pid": @(getpid()),
        @"reason": reason ?: @"unknown",
        @"dump": dump,
    }];
    while (entries.count > 12) [entries removeObjectAtIndex:0];
    [entries writeToFile:path atomically:YES];
}

static NSString *LGTabBarColorDescription(UIColor *color) {
    if (!color) return @"nil";
    CGFloat r = 0.0, g = 0.0, b = 0.0, a = 0.0;
    if ([color getRed:&r green:&g blue:&b alpha:&a]) {
        return [NSString stringWithFormat:@"rgba(%.3f,%.3f,%.3f,%.3f)", r, g, b, a];
    }
    CGFloat white = 0.0;
    if ([color getWhite:&white alpha:&a]) {
        return [NSString stringWithFormat:@"white(%.3f,%.3f)", white, a];
    }
    return color.description ?: @"unknown";
}

static void LGAppendTabBarViewTree(NSMutableString *output, UIView *view,
                                   NSUInteger depth, NSUInteger *visited) {
    if (!view || depth > 5 || *visited >= 120) return;
    (*visited)++;

    NSMutableString *indent = [NSMutableString string];
    for (NSUInteger index = 0; index < depth; index++) [indent appendString:@"  "];

    CGRect windowFrame = CGRectNull;
    if (view.window) {
        @try {
            windowFrame = [view convertRect:view.bounds toView:view.window];
        } @catch (__unused NSException *exception) {}
    }

    CALayer *layer = view.layer;
    NSString *maskClass = layer.mask ? NSStringFromClass(layer.mask.class) : @"nil";
    [output appendFormat:
        @"%@[%lu] %@ %p frame=%@ bounds=%@ window=%@ alpha=%.3f hidden=%d "
         "opaque=%d user=%d bg=%@ layer=%@ radius=%.2f curve=%@ masks=%d "
         "mask=%@ subviews=%lu constraints=%lu autoresize=0x%lx\n",
        indent, (unsigned long)depth, NSStringFromClass(view.class), view,
        NSStringFromCGRect(view.frame), NSStringFromCGRect(view.bounds),
        NSStringFromCGRect(windowFrame), view.alpha, view.hidden, view.opaque,
        view.userInteractionEnabled, LGTabBarColorDescription(view.backgroundColor),
        NSStringFromClass(layer.class), layer.cornerRadius,
        layer.cornerCurve ?: @"nil", layer.masksToBounds, maskClass,
        (unsigned long)view.subviews.count, (unsigned long)view.constraints.count,
        (unsigned long)view.autoresizingMask];

    if ([view isKindOfClass:[UIControl class]]) {
        UIControl *control = (UIControl *)view;
        [output appendFormat:@"%@  control state=0x%lx enabled=%d selected=%d "
                              "highlighted=%d label=%@\n",
            indent, (unsigned long)control.state, control.enabled, control.selected,
            control.highlighted, control.accessibilityLabel ?: @"nil"];
    }

    for (UIView *subview in view.subviews) {
        LGAppendTabBarViewTree(output, subview, depth + 1, visited);
        if (*visited >= 120) break;
    }
}

static NSString *LGTabBarSignature(UITabBar *bar) {
    NSMutableString *signature = [NSMutableString stringWithFormat:
        @"%@|%@|%@|%.3f|%lu|",
        NSStringFromCGRect(bar.frame), NSStringFromCGRect(bar.bounds),
        NSStringFromUIEdgeInsets(bar.safeAreaInsets), bar.alpha,
        (unsigned long)bar.items.count];
    for (UITabBarItem *item in bar.items) {
        [signature appendFormat:@"%p:%ld:%d:%@|", item, (long)item.tag,
         item.enabled, item == bar.selectedItem ? @"selected" : @"normal"];
    }
    for (UIView *subview in bar.subviews) {
        [signature appendFormat:@"%@:%@:%d:%.2f|", NSStringFromClass(subview.class),
         NSStringFromCGRect(subview.frame), subview.hidden, subview.alpha];
    }
    return signature;
}

static void LGDumpTabBar(UITabBar *bar, NSString *reason) {
    if (!bar.window) return;

    NSString *signature = LGTabBarSignature(bar);
    NSString *previous = objc_getAssociatedObject(bar, kLGTabBarLastSignatureKey);
    if ([previous isEqualToString:signature]) return;
    objc_setAssociatedObject(bar, kLGTabBarLastSignatureKey, signature,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);

    UIWindow *window = bar.window;
    id scrollEdgeAppearance = nil;
    if ([bar respondsToSelector:NSSelectorFromString(@"scrollEdgeAppearance")]) {
        @try { scrollEdgeAppearance = [bar valueForKey:@"scrollEdgeAppearance"]; }
        @catch (__unused NSException *exception) {}
    }
    NSMutableString *dump = [NSMutableString stringWithFormat:
        @"[TABBAR] reason=%@ process=%@ os=%@ bar=%p class=%@ window=%p/%@ "
         "windowBounds=%@ screenScale=%.2f frame=%@ bounds=%@ safe=%@ "
         "layoutMargins=%@ intrinsic=%@ standardAppearance=%p scrollEdgeAppearance=%p "
         "items=%lu selected=%p\n",
        reason ?: @"unknown", NSBundle.mainBundle.bundleIdentifier ?: @"unknown",
        UIDevice.currentDevice.systemVersion, bar, NSStringFromClass(bar.class),
        window, NSStringFromClass(window.class), NSStringFromCGRect(window.bounds),
        window.screen.scale, NSStringFromCGRect(bar.frame), NSStringFromCGRect(bar.bounds),
        NSStringFromUIEdgeInsets(bar.safeAreaInsets),
        NSStringFromUIEdgeInsets(bar.layoutMargins),
        NSStringFromCGSize(bar.intrinsicContentSize), bar.standardAppearance,
        scrollEdgeAppearance, (unsigned long)bar.items.count, bar.selectedItem];

    [bar.items enumerateObjectsUsingBlock:^(UITabBarItem *item, NSUInteger index,
                                            __unused BOOL *stop) {
        [dump appendFormat:
            @"  item[%lu]=%p title=%@ tag=%ld enabled=%d selected=%d badge=%@ "
             "image=%@ selectedImage=%@ accessibility=%@\n",
            (unsigned long)index, item, item.title ?: @"nil", (long)item.tag,
            item.enabled, item == bar.selectedItem, item.badgeValue ?: @"nil",
            item.image.description ?: @"nil", item.selectedImage.description ?: @"nil",
            item.accessibilityLabel ?: @"nil"];
    }];

    NSUInteger visited = 0;
    LGAppendTabBarViewTree(dump, bar, 0, &visited);
    if (visited >= 120) [dump appendString:@"  ... hierarchy truncated at 120 views\n"];
    LGLog(@"%@", dump);
    LGPersistTabBarDump(dump, reason);
}

static void LGScheduleTabBarDump(UITabBar *bar, NSString *reason) {

    (void)bar;
    (void)reason;
    return;

    if (!bar.window || [objc_getAssociatedObject(bar, kLGTabBarPendingDumpKey) boolValue])
        return;
    objc_setAssociatedObject(bar, kLGTabBarPendingDumpKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UITabBar *weakBar = bar;
    dispatch_async(dispatch_get_main_queue(), ^{
        UITabBar *strongBar = weakBar;
        if (!strongBar) return;
        objc_setAssociatedObject(strongBar, kLGTabBarPendingDumpKey, nil,
                                 OBJC_ASSOCIATION_ASSIGN);
        LGDumpTabBar(strongBar, reason);
    });
}

%group LGTabBarHooks

%hook UITabBar

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (LGTabBarCanReceiveTouches(self) &&
        CGRectContainsPoint(LGTabBarPillFrame(self), point)) {
        for (UIView *button in LGStockTabBarButtons(self)) {
            if (button.hidden || button.alpha < 0.01 ||
                !button.userInteractionEnabled ||
                ([button isKindOfClass:UIControl.class] &&
                 !((UIControl *)button).enabled)) continue;
            CGRect frame = [button.superview convertRect:button.frame toView:self];
            if (CGRectContainsPoint(frame, point)) return button;
        }
    }
    return %orig;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (LGTabBarCanReceiveTouches(self) &&
        CGRectContainsPoint(LGTabBarPillFrame(self), point)) return YES;
    return %orig;
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        LGHookTabBarHostControllers();
        if (!LGIsCarPlayView(self)) {
            LGConfigureTabBarAppearance(self);
        }
        LGStyleStockTabBar(self);
        LGScheduleTabBarDump(self, @"didMoveToWindow");
    }
}

- (void)layoutSubviews {
    BOOL remap = LGTabBarAllowed() && LGIsStockTabBar(self) &&
                 !LGIsCarPlayView(self) && self.window &&
                 objc_getAssociatedObject(self, kLGTabBarGlassKey);
    BOOL wasLayingOut = [objc_getAssociatedObject(self, kLGTabBarNativeLayoutKey) boolValue];
    if (remap && !wasLayingOut)
        objc_setAssociatedObject(self, kLGTabBarNativeLayoutKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
    if (remap && !wasLayingOut) {
        objc_setAssociatedObject(self, kLGTabBarNativeLayoutKey, nil,
                                 OBJC_ASSOCIATION_ASSIGN);
        for (UIView *button in LGStockTabBarButtons(self)) {
            NSValue *original = objc_getAssociatedObject(button, kLGTabBarOriginalButtonFrameKey);
            if (original) {
                button.frame = original.CGRectValue;
                LGCenterStockTabBarButtonContent(button);
            }
        }
    }
    LGStyleStockTabBar(self);
    LGScheduleTabBarDump(self, @"layoutSubviews");
}

- (void)setFrame:(CGRect)frame {
    NSValue *original = objc_getAssociatedObject(self, kLGTabBarOriginalSublayerTransformKey);
    if (original) {
        CGAffineTransform motion = self.transform;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.transform = original.CGAffineTransformValue;
        %orig(frame);
        if (self.window) LGStyleStockTabBar(self);
        self.transform = motion;
        [CATransaction commit];
    } else {
        %orig(frame);
        if (self.window) LGStyleStockTabBar(self);
    }
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGSize fitted = %orig;
    if (!LGTabBarAllowed() || !LGIsStockTabBar(self) || LGIsCarPlayView(self)) return fitted;
    CGFloat content = fitted.height - self.safeAreaInsets.bottom;
    CGFloat overhang = MAX(0.0, LGTabBarRequiredContentHeight(self) - content);
    objc_setAssociatedObject(self, kLGTabBarAppliedOverhangKey, @(overhang),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    fitted.height += overhang;
    return fitted;
}

- (void)setItems:(NSArray<UITabBarItem *> *)items animated:(BOOL)animated {
    %orig(items, animated);
    [self setNeedsLayout];
    LGStyleStockTabBar(self);
    LGScheduleTabBarDump(self, @"setItems");
}

- (void)setSelectedItem:(UITabBarItem *)item {
    %orig(item);
    LGStyleStockTabBar(self);
    LGScheduleTabBarDump(self, @"setSelectedItem");
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    %orig;
    if (!previous || previous.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        objc_setAssociatedObject(self, kLGTabBarAppearanceConfiguredKey, nil,
                                 OBJC_ASSOCIATION_ASSIGN);
        LGStyleStockTabBar(self);
    }
}

%end

%hook UITabBarController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (!LGTabBarAllowed() || LGIsCarPlayController(self)) return;

    NSArray<UIViewController *> *vcs = self.viewControllers;
    if (vcs.count <= 1) return;

    for (NSUInteger i = 0; i < vcs.count; i++) {
        UIViewController *vc = vcs[i];
        if (!vc.isViewLoaded) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((0.4 * (i + 1)) * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if (!vc.isViewLoaded) {
                    (void)vc.view;
                }
            });
        }
    }
}

- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    if (!LGTabBarAllowed() || !LGIsStockTabBar(tabBar) || LGIsCarPlayView(tabBar) || LGIsCarPlayController(self)) {
        %orig;
        return;
    }

    NSUInteger index = [tabBar.items indexOfObjectIdenticalTo:item];
    if (index == NSNotFound || index >= self.viewControllers.count) {
        %orig;
        return;
    }

    if (index == self.selectedIndex) {
        %orig;
        return;
    }

    UIViewController *targetVC = self.viewControllers[index];
    if (targetVC.isViewLoaded) {

        dispatch_async(dispatch_get_main_queue(), ^{
            self.selectedIndex = index;
        });
        return;
    }

    __weak UITabBarController *weakSelf = self;
    LGTabBarMotionState *state = LGTabBarMotionStateForBar(tabBar, YES);
    state.onArrival = ^{
        UITabBarController *strongSelf = weakSelf;
        if (strongSelf) {
            strongSelf.selectedIndex = index;
        }
    };

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (state.onArrival) {
            void (^pending)(void) = state.onArrival;
            state.onArrival = nil;
            pending();
        }
    });
}

%end

static void LGRefreshTabBarsInView(UIView *view) {
    if ([view isKindOfClass:UITabBar.class]) {
        LGStyleStockTabBar((UITabBar *)view);
    }
    for (UIView *subview in view.subviews) LGRefreshTabBarsInView(subview);
}

static NSMutableDictionary<NSString *, NSValue *> *g_tabBarHostOrigs;

static void LGHookedHostDidLayout(id self, SEL _cmd) {
    IMP orig = NULL;
    for (Class cls = object_getClass(self); cls; cls = class_getSuperclass(cls)) {
        NSValue *stored = g_tabBarHostOrigs[NSStringFromClass(cls)];
        if (stored) { orig = (IMP)stored.pointerValue; break; }
    }
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (!LGTabBarAllowed()) return;
    if ([self isKindOfClass:[UIViewController class]] && LGIsCarPlayController((UIViewController *)self)) return;
    if (![self respondsToSelector:@selector(view)]) return;
    UIView *view = ((UIView *(*)(id, SEL))objc_msgSend)(self, @selector(view));
    if (view) LGRefreshTabBarsInView(view);
}

static void LGHookTabBarHostControllers(void) {
    static NSArray<NSString *> *names = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        g_tabBarHostOrigs = [NSMutableDictionary dictionary];
        names = @[
            @"Sileo.TabBarController",
            @"MusicApplication.TabBarController",
            @"PHSTabBarController",
            @"WATabBarController",
            @"FBTabNavigationViewController",
            @"LineUtilUIComponents.RootTabBarController",
            @"LineHomeTab.FriendTabViewController",
            @"MainTabBar_Community.CommunityTabViewController",
            @"Rooms.RoomsRootViewController",
            @"Inbox_RedditInbox.InboxActivityViewController",
            @"SubredditWidgets.SubredditWrapperViewController",
            @"Deezer.CurrentUserLibraryRootViewController",
            @"Deezer.MiniPlayerViewController",
            @"HomePageModule.HomeVerticalLandingPageViewController",
            @"EngagementModule.MyEbayLandingViewController",
            @"SearchModule.SearchResultsViewController",
            @"IGChainingFeedViewController",
            @"IGSundialFeedViewController",
        ];
    });
    for (NSString *name in names) {
        if (g_tabBarHostOrigs[name]) continue;
        Class cls = NSClassFromString(name);
        if (!cls) continue;
        SEL selector = @selector(viewDidLayoutSubviews);
        Method method = class_getInstanceMethod(cls, selector);
        if (!method) continue;
        IMP orig = method_getImplementation(method);
        if (!class_addMethod(cls, selector, (IMP)LGHookedHostDidLayout,
                             method_getTypeEncoding(method))) {
            orig = method_setImplementation(method, (IMP)LGHookedHostDidLayout);
        }
        if (orig) g_tabBarHostOrigs[name] = [NSValue valueWithPointer:orig];
    }
}

%hook UITabBarButton

- (void)setFrame:(CGRect)frame {
    if (!CGAffineTransformIsIdentity(self.transform)) {
        return;
    }
    CGRect mapped = frame;
    if (LGTabBarRemapButtonFrame(self, &mapped)) {
        if (!CGRectEqualToRect(self.frame, mapped)) %orig(mapped);
    } else {
        %orig(frame);
    }
}

- (void)layoutSubviews {
    %orig;
    UITabBar *bar = LGTabBarForButton(self);
    if (LGTabBarAllowed() && LGIsStockTabBar(bar) && !LGIsCarPlayView(self) && !LGIsCarPlayView(bar))
        LGCenterStockTabBarButtonContent(self);
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL tracking = %orig;
    if (tracking && LGTabBarAllowed() && !LGIsCarPlayView(self))
        LGShowTabBarSelectionLens(self, touch);
    return tracking;
}

- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL tracking = %orig;
    if (!LGTabBarAllowed() || LGIsCarPlayView(self)) return tracking;
    LGTabBarMotionState *state =
        LGTabBarMotionStateForBar(LGTabBarForButton(self), NO);
    if (tracking || state.active) LGMoveTabBarSelectionLens(self, touch);
    return tracking || state.active;
}

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    %orig;
    if (!LGTabBarAllowed() || LGIsCarPlayView(self)) return;
    LGCommitTabBarSelectionAtLens(self, touch);
    LGHideTabBarSelectionLens(self);
}

- (void)cancelTrackingWithEvent:(UIEvent *)event {
    %orig;
    if (LGTabBarAllowed() && !LGIsCarPlayView(self)) LGHideTabBarSelectionLens(self);
}

%end

static const CGFloat kLGZoomControlTabBarGap = 5.0;

static UITabBar *LGFindTabBarInView(UIView *view) {
    if ([view isKindOfClass:UITabBar.class]) return (UITabBar *)view;
    for (UIView *subview in view.subviews) {
        UITabBar *found = LGFindTabBarInView(subview);
        if (found) return found;
    }
    return nil;
}

@interface PXCuratedLibraryZoomLevelControl : UIView
@end

%hook PXCuratedLibraryZoomLevelControl

- (void)layoutSubviews {
    %orig;
    if (!LGTabBarAllowed()) return;
    UIView *host = self.superview;
    if (!host || !self.window) return;
    UITabBar *bar = LGFindTabBarInView(self.window);
    if (!bar || bar.hidden || !LGIsStockTabBar(bar)) return;

    CGFloat lift = 0.0;
    for (UIView *sub in bar.subviews)
        lift = MIN(lift, CGRectGetMinY(sub.frame));
    CGRect barTop = bar.bounds;
    barTop.origin.y += lift;
    barTop.size.height -= lift;
    CGRect barInHost = [host convertRect:barTop fromView:bar];
    CGFloat wanted = CGRectGetMinY(barInHost) - kLGZoomControlTabBarGap
                   - CGRectGetHeight(self.frame);

    CGFloat shift = wanted - CGRectGetMinY(self.frame);
    if (fabs(shift) < 0.5) return;
    CGRect box = host.frame;
    box.origin.y += shift;
    host.frame = box;
}

%end

%end

%ctor {
    if (LGIsExcludedSystemProcess()) return;
    %init(LGTabBarHooks);
    LGHookTabBarHostControllers();
    lgObservePreferenceReload(^{
        dispatch_async(dispatch_get_main_queue(), ^{
            for (UIWindow *window in UIApplication.sharedApplication.windows) {
                LGRefreshTabBarsInView(window);
            }
        });
    });
}
