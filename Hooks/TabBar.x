#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <unistd.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"

static const void *kLGTabBarRemapOutKey = &kLGTabBarRemapOutKey;
static const void *kLGTabBarOriginalButtonFrameKey =
    &kLGTabBarOriginalButtonFrameKey;
static const CGFloat kLGTabBarPortraitHighlightHeight = 54.0;
static const CGFloat kLGTabBarLandscapeHighlightHeight = 46.0;
static const CGFloat kLGTabBarPortraitLensWidth = 94.0;
static const CGFloat kLGTabBarLandscapeHeight = 52.0;

@interface UITabBarButton : UIControl
@end

@interface LGTabBarMotionState : NSObject
@property (nonatomic, weak) UITabBar *bar;
@property (nonatomic, weak) LGSelectionLensView *lens;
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
@property (nonatomic) CGFloat gestureStartWindowX;
@property (nonatomic, assign) CGFloat tapTravel;
@property (nonatomic, assign) CGFloat touchOffsetX;
@property (nonatomic, assign) BOOL barPressed;
@property (nonatomic, assign) BOOL dragged;
@property (nonatomic, assign) BOOL stationaryHold;
@property (nonatomic, assign) CGFloat holdAmount;
@property (nonatomic, assign) CGFloat releaseHoldAmount;
@property (nonatomic, assign) CFTimeInterval releaseTime;
@property (nonatomic, assign) NSUInteger generation;
@property (nonatomic) NSUInteger requestSequence;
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

@interface LGTabBarGlyphCopy : NSObject
@property (nonatomic, weak) UIView *source;
@property (nonatomic, strong) UIImage *sourceImage;
@property (nonatomic, strong) UIView *view;
@property (nonatomic, strong) CALayer *originalMask;
@property (nonatomic, strong) CAShapeLayer *inverseMask;
@end

@interface LGTabBarGlyphOverlay : UIView
@property (nonatomic, strong) NSMapTable<UIView *, LGTabBarGlyphCopy *> *glyphs;
@end

@interface LGTabBarState : NSObject
@property (nonatomic, strong) LGVibranceView *vibrance;
@property (nonatomic, strong) LGLiveBackdropView *glass;
@property (nonatomic, strong) UIView *highlight;
@property (nonatomic, strong) LGSelectionLensView *lens;
@property (nonatomic, strong) LGTabBarGlyphOverlay *overlay;
@property (nonatomic, strong) LGVibranceGlowView *glow;
@property (nonatomic, strong) LGTabBarMotionState *motion;
@property (nonatomic, strong) UIViewPropertyAnimator *animator;
@property (nonatomic, strong) UIColor *accentColor;
@property (nonatomic, strong) id originalTint, originalBarTint, originalBackgroundColor; // NSNull when nil
@property (nonatomic, strong) NSNumber *originalBackgroundHidden, *originalClips;
@property (nonatomic, strong) NSValue *originalTransform;
@property (nonatomic) BOOL styling, nativeLayout, appearanceConfigured;
@property (nonatomic) CGFloat appliedOverhang;
@property (nonatomic) NSUInteger geometryGeneration;
@end
@implementation LGTabBarState
@end

static LGTabBarState *LGTab(UITabBar *bar) {
    static const void *key = &key;
    LGTabBarState *state = objc_getAssociatedObject(bar, key);
    if (!state && bar) {
        state = [LGTabBarState new];
        objc_setAssociatedObject(bar, key, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

static CGRect LGTabBarPillFrame(UITabBar *bar);
static CGRect LGTabBarPixelAlignedRect(UITabBar *bar, CGRect rect);
static BOOL LGTabBarUsesLandscapeMetrics(UITabBar *bar);
static CGFloat LGTabBarHighlightHeight(UITabBar *bar);
static CGFloat LGTabBarLensWidth(UITabBar *bar);
static CGFloat LGTabBarLensHeight(UITabBar *bar);
static NSArray<UIView *> *LGStockTabBarButtons(UITabBar *bar);
static void LGApplyTabBarNudge(UITabBar *bar, CGFloat shiftX, CGFloat scale);
static void LGHookTabBarHostControllers(void);
static UITabBar *LGTabBarForButton(UIView *button);
void LGUpdateTabBarBottomFade(UITabBar *bar, CGRect pill, BOOL enabled); // Controls.x
static const CGFloat kLGTabBarLensShapeScaleX = 0.75;
static const CGFloat kLGTabBarLensShapeScaleY = 0.48;
static const void *kLGTabBarLensPillKey = &kLGTabBarLensPillKey;

static CGRect LGTabBarLensPillRect(LGSelectionLensView *lens) {
    NSValue *value = objc_getAssociatedObject(lens, kLGTabBarLensPillKey);
    return value ? value.CGRectValue : lens.frame;
}

static CGPoint LGTabBarLensPillCenter(LGSelectionLensView *lens) {
    CGRect pill = LGTabBarLensPillRect(lens);
    return CGPointMake(CGRectGetMidX(pill), CGRectGetMidY(pill));
}

static void LGSetTabBarLensPill(UITabBar *bar, LGSelectionLensView *lens,
                                CGRect pill) {
    if (!bar || !lens) return;
    if (!isfinite(pill.origin.x) || !isfinite(pill.origin.y) ||
        !isfinite(pill.size.width) || !isfinite(pill.size.height) || CGRectIsEmpty(pill)) return;
    objc_setAssociatedObject(lens, kLGTabBarLensPillKey,
                             [NSValue valueWithCGRect:pill],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    CGSize capture = CGSizeMake(CGRectGetWidth(pill) / kLGTabBarLensShapeScaleX,
                                CGRectGetHeight(pill) / kLGTabBarLensShapeScaleY);
    CGPoint centre = CGPointMake(CGRectGetMidX(pill), CGRectGetMidY(pill));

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
    [lens syncZoom];
    [CATransaction commit];
    LGLensRectWrite(LGLensRectSlotTabBarSelection, YES,
                    CGRectGetMinX(pillInLens) / capture.width,
                    CGRectGetMinY(pillInLens) / capture.height,
                    CGRectGetWidth(pillInLens) / capture.width,
                    CGRectGetHeight(pillInLens) / capture.height);
}

static void LGPositionTabBarBlueOverlay(UITabBar *bar,
                                        LGSelectionLensView *lens);
static void LGFinalizeTabBarSelection(UITabBar *bar,
                                      LGSelectionLensView *lens,
                                      LGTabBarMotionState *state);

static void LGPlaceTabBarHighlight(UIView *highlight, CGPoint center, CGSize size) {
    CGRect bounds = CGRectMake(0.0, 0.0, size.width, size.height);
    if (!CGRectEqualToRect(highlight.bounds, bounds)) highlight.bounds = bounds;
    if (!CGPointEqualToPoint(highlight.center, center)) highlight.center = center;
    highlight.layer.cornerRadius = size.height * 0.5;
}

static void LGTraceTabSwitch(UITabBar *bar, UITabBarController *controller, NSString *phase,
                             NSUInteger target, NSUInteger request, double elapsedMs) {
    if (!LGDebugLoggingEnabled() || !bar) return;
    static unsigned reports;
    if (reports++ >= 1200) return;
    LGTabBarMotionState *state = LGTab(bar).motion;
    if (!controller && [bar.delegate isKindOfClass:UITabBarController.class]) controller = (id)bar.delegate;
    UIViewController *page = target < controller.viewControllers.count ? controller.viewControllers[target] : nil;
    NSUInteger selectedItem = [bar.items indexOfObjectIdenticalTo:bar.selectedItem];
    LGLog(@"[TAB-LOAD] time=%.6f process=%@ phase=%@ bar=%p controller=%p request=%lu latest=%lu target=%ld selected=%ld item=%ld page=%@/%p loaded=%d generation=%lu active=%d pending=%d link=%d lensHidden=%d elapsedMs=%.3f main=%d",
        CACurrentMediaTime(), NSProcessInfo.processInfo.processName, phase, bar, controller,
        (unsigned long)request, (unsigned long)state.requestSequence,
        target == NSNotFound ? -1L : (long)target, controller ? (long)controller.selectedIndex : -1L,
        selectedItem == NSNotFound ? -1L : (long)selectedItem, page ? NSStringFromClass(page.class) : @"nil", page,
        page.isViewLoaded, (unsigned long)state.generation, state.active, state.onArrival != nil,
        state.displayLink != nil, state.lens.hidden, elapsedMs, NSThread.isMainThread);
}

static NSUInteger LGTabSwitchRequest(UITabBar *bar) {
    return LGTab(bar).motion.requestSequence;
}

@implementation LGTabBarMotionState

- (void)start {
    if (self.displayLink) return;
    self.lastDisplayTime = 0.0;
    self.displayLink = [CADisplayLink displayLinkWithTarget:self
                                                   selector:@selector(tick:)];
    [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)arrive {
    void (^callback)(void) = self.onArrival;
    self.onArrival = nil;
    if (callback) callback();
}

- (void)stop {
    [self.displayLink invalidate];
    self.displayLink = nil;
    self.lastDisplayTime = 0.0;
    LGApplyTabBarNudge(self.bar, 0.0, 1.0);
    [self arrive];
}

- (void)tick:(CADisplayLink *)link {
    LGSelectionLensView *lens = self.lens;
    UITabBar *bar = self.bar;
    if (!lens || !bar || lens.hidden) {
        [self stop];
        return;
    }
    CFTimeInterval dt = self.lastDisplayTime > 0.0
        ? link.timestamp - self.lastDisplayTime : 1.0 / 60.0;
    if (dt > 0.05) LGTraceTabSwitch(bar, nil, @"lens-frame-gap", NSNotFound, self.requestSequence, dt * 1000);
    if (dt > 1.0 / 30.0) dt = 1.0 / 30.0;
    self.lastDisplayTime = link.timestamp;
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
    next.centerX = LGLiquidSpringStep(current.centerX, target.centerX,
                                      &_centerVelocity, tapMotion ? 0.38 : 0.21,
                                      tapMotion ? 0.87 : 0.76, dt);
    CGFloat response = tapMotion && self.active ? 0.55 : 0.24;
    CGFloat damping = tapMotion || !self.active ? 1.0 : 0.72;
    next.width = LGLiquidSpringStep(current.width, target.width,
                                    &_widthVelocity, response, damping, dt);
    next.height = LGLiquidSpringStep(current.height, target.height,
                                     &_heightVelocity, response, damping, dt);
    if (CACurrentMediaTime() - self.lastTouchTime > 0.025)
        self.velocityX *= exp(-dt / 0.045);
    CGFloat motionVelocity = self.active && self.dragged ? self.velocityX
        : fmax(fabs(self.centerVelocity), fabs(self.velocityX));
    CGFloat deformationTarget = fmin(fmax(motionVelocity / 3900.0, -0.22), 0.16);
    self.deformation = LGLiquidSpringStep(self.deformation, deformationTarget,
                                          &_deformationVelocity, 0.32, 0.40, dt);
    CGFloat deformation = fmin(fmax(self.deformation, -0.24), 0.17);
    CGFloat tapShape[4];
    CFTimeInterval now = CACurrentMediaTime();
    CGFloat tapElapsed = now - self.gestureStartTime;
    tapElapsed = !self.barPressed && now >= self.tapCollapseTime ? 0.28 + now - self.tapCollapseTime
                                             : MIN(tapElapsed, 0.28);
    CGFloat tapStrength = fmin(fabs(self.tapTravel) /
        MAX(self.restingTargetWidth * 3.6, 1.0), 1.0);
    BOOL holdMotion = self.stationaryHold && tapMotion;
    if (tapMotion) {
        LGLiquidTapShape(tapElapsed, tapStrength, tapShape);
        next.width = self.restingTargetWidth + 16.0 * tapShape[2];
        next.height = LGTabBarHighlightHeight(bar) + 16.0 * tapShape[2];
        self.widthVelocity = self.heightVelocity = 0.0;
        self.deformation = self.deformationVelocity = 0.0;
        deformation = 0.0;
    }
    if (holdMotion) {
        self.holdAmount = self.barPressed
            ? LGLiquidBoundsProgress(now - self.gestureStartTime, 1.0 / 30.0)
            : self.releaseHoldAmount * (1.0 - LGLiquidBoundsProgress(now - self.releaseTime, 1.0 / 60.0));
        next.width = self.restingTargetWidth + 16.0 * self.holdAmount;
        next.height = LGTabBarHighlightHeight(bar) + 16.0 * self.holdAmount;
        self.widthVelocity = self.heightVelocity = 0;
        self.deformation = self.deformationVelocity = 0;
        deformation = 0;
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
    if (tapMotion && !holdMotion && !UIAccessibilityIsReduceMotionEnabled()) {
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
            [self arrive];
            self.targetWidth = self.restingTargetWidth;
            self.targetHeight = LGTabBarHighlightHeight(bar);
            self.awaitingRestingShape = YES;
            self.collapseStartDistance =
                hypot(next.width - self.targetWidth,
                      next.height - self.targetHeight);
            self.destinationStartTime = CACurrentMediaTime();
        }
    }
    UIView *highlight = LGTab(bar).highlight;
    LGPlaceTabBarHighlight(highlight, CGPointMake(visibleCenter, pillMidY), CGSizeMake(visibleWidth, visibleHeight));
    highlight.hidden = NO;
    if (tapMotion) {
        CGFloat opacity = UIAccessibilityIsReduceMotionEnabled() ? 1.0 : holdMotion ? 1.0 - self.holdAmount : tapShape[3];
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
        if (holdMotion) handoff = 1.0 - self.holdAmount;
        if (UIAccessibilityIsReduceMotionEnabled()) handoff = 1.0;
        highlight.alpha = handoff;
        lens.alpha = 1.0 - handoff;
        LGTab(bar).overlay.alpha = 1.0;
        BOOL settled =
            (!tapMotion || (holdMotion ? self.holdAmount <= 0.001 : tapElapsed >= 0.95) || UIAccessibilityIsReduceMotionEnabled()) &&
            fabs(next.centerX - self.targetCenterX) < 0.75 &&
            fabs(next.width - self.targetWidth) < 0.75 &&
            fabs(next.height - self.targetHeight) < 0.75 &&
            (UIAccessibilityIsReduceMotionEnabled() ||
             (fabs(self.centerVelocity) < 2.0 &&
              fabs(self.widthVelocity) < 2.0 && fabs(self.heightVelocity) < 2.0 &&
              fabs(self.deformation) < 0.001 && fabs(self.deformationVelocity) < 0.02));
        BOOL timedOut =
            CACurrentMediaTime() - self.destinationStartTime > 0.80;
        if (settled || timedOut) {
            self.awaitingRestingShape = NO;
            LGFinalizeTabBarSelection(bar, lens, self);
        }
    }
}

@end

static BOOL LGIsCarPlayController(UIViewController *vc) {
    NSString *name = NSStringFromClass(vc.class);
    return vc.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomCarPlay ||
        [name containsString:@"CarPlay"] || [name hasPrefix:@"CP"] || LGViewIsCarPlay(vc.viewIfLoaded);
}

static BOOL LGTabBarAllowed(void) {
    if (!lgHostEnabled(@"TabBar")) return NO;
    static BOOL excluded = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        excluded = LGProcessMatchesExclusionList(
            LGGlassPreferenceValue(@"TabBar.Exclusions") ?: @"TikTok\ncom.zhiliaoapp.musically");
    });
    return !excluded;
}

static CGFloat LGTabBarRequiredContentHeight(UITabBar *bar) {
    BOOL landscape = LGTabBarUsesLandscapeMetrics(bar);
    return (landscape ? kLGTabBarLandscapeHeight : 62.0) +
           (landscape ? 8.0 : 10.0);
}

static CGRect LGTabBarPillFrame(UITabBar *bar) {
    if (LGViewIsCarPlay(bar)) {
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
    CGFloat gap = safeBottom > 0.0 ? safeBottom - 2.5 : bottomInset;
    if (safeBottom > 0.0 && bar.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPhone) {
        CGFloat homeIndicatorCenterInset = landscape ? 8.5 : 10.5;
        gap = homeIndicatorCenterInset * 2.0;
    }
    CGFloat bottom = CGRectGetHeight(bar.bounds) - gap;
    return LGTabBarPixelAlignedRect(
        bar,
        CGRectMake(originX, bottom - height, width, height));
}

static CGRect LGTabBarPixelAlignedRect(UITabBar *bar, CGRect rect) {
    CGFloat scale = bar.window.screen.scale;
    if (scale <= 0.0) scale = LGMainScreen().scale;
    if (scale <= 0.0) scale = 1.0;
    CGFloat minX = round(CGRectGetMinX(rect) * scale) / scale;
    CGFloat minY = round(CGRectGetMinY(rect) * scale) / scale;
    CGFloat maxX = round(CGRectGetMaxX(rect) * scale) / scale;
    CGFloat maxY = round(CGRectGetMaxY(rect) * scale) / scale;
    return CGRectMake(minX, minY, maxX - minX, maxY - minY);
}

static BOOL LGTabBarUsesLandscapeMetrics(UITabBar *bar) {
    if (!bar) return NO;
    CGSize size = bar.window ? bar.window.bounds.size : LGMainScreen().bounds.size;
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

static BOOL LGTabBarCanReceiveTouches(UITabBar *bar) {
    if (!LGTabBarAllowed() || !bar || !bar.window ||
        bar.hidden || bar.alpha < 0.01 || !bar.userInteractionEnabled ||
        LGViewIsCarPlay(bar)) return NO;

    for (UIView *view = bar.superview; view; view = view.superview) {
        if (view.hidden || view.alpha < 0.01) return NO;
    }

    CGRect windowFrame = [bar convertRect:bar.bounds toView:bar.window];
    return !CGRectIsEmpty(CGRectIntersection(windowFrame, bar.window.bounds));
}

static NSArray<UIView *> *LGStockTabBarButtons(UITabBar *bar) {

    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    Class buttonClass = objc_getClass("UITabBarButton");
    if (!buttonClass) return buttons;
    for (UIView *view in bar.subviews) {
        if ([view isKindOfClass:buttonClass]) [buttons addObject:view];
    }
    const BOOL isRTL = LGViewIsRTL(bar);
    [buttons sortUsingComparator:^NSComparisonResult(UIView *left, UIView *right) {
        return isRTL ? [@(right.center.x) compare:@(left.center.x)] : [@(left.center.x) compare:@(right.center.x)];
    }];
    return buttons;
}

static UIView *LGTabBarStockBackground(UITabBar *bar) {
    Class backgroundClass = objc_getClass("_UIBarBackground");
    for (UIView *view in bar.subviews)
        if ([view isKindOfClass:backgroundClass]) return view;
    return nil;
}

static void LGRemoveTabBarInjection(UITabBar *bar) {
    LGTabBarState *tab = LGTab(bar);
    LGUpdateTabBarBottomFade(bar, CGRectZero, NO);
    if (!tab.styling && !tab.glass && !tab.vibrance && !tab.highlight && !tab.lens && !tab.overlay) return;

    [tab.motion stop];
    tab.motion.active = tab.motion.awaitingTapDestination = tab.motion.awaitingRestingShape = NO;
    for (NSString *key in @[@"glass", @"vibrance", @"highlight", @"lens", @"overlay"]) {
        [[tab valueForKey:key] removeFromSuperview];
        [tab setValue:nil forKey:key];
    }
    if (tab.originalBackgroundHidden)
        LGTabBarStockBackground(bar).hidden = tab.originalBackgroundHidden.boolValue;
    if (tab.originalBarTint) {
        bar.barTintColor = tab.originalBarTint == NSNull.null ? nil : tab.originalBarTint;
        bar.backgroundColor = tab.originalBackgroundColor == NSNull.null ? nil : tab.originalBackgroundColor;
    }
    if (tab.originalClips) bar.clipsToBounds = tab.originalClips.boolValue;
    tab.originalBarTint = tab.originalBackgroundColor = nil;
    tab.originalBackgroundHidden = tab.originalClips = nil;
    tab.styling = tab.appearanceConfigured = NO;
    tab.glow = nil;
    tab.animator = nil;
}

static NSArray<UIView *> *LGTabBarContentViews(UIView *button) {
    NSMutableArray<UIView *> *content = [NSMutableArray array];
    LGFindDescendant(button, ^BOOL(UIView *view) {
        if (isExactClass(view, @"UITabBarSwappableImageView") || isExactClass(view, @"UITabBarButtonLabel"))
            [content addObject:view];
        return NO;
    });
    return content;
}

static void LGApplyTabBarGlyphColor(UITabBar *bar, UIColor *color) {
    NSArray<UIView *> *buttons = LGStockTabBarButtons(bar);
    NSUInteger selectedIndex = [bar.items indexOfObjectIdenticalTo:bar.selectedItem];
    [buttons enumerateObjectsUsingBlock:^(UIView *button, NSUInteger index,
                                          __unused BOOL *stop) {
        UIColor *glyphColor = index == selectedIndex ? bar.tintColor : color;
        for (UIView *view in LGTabBarContentViews(button)) {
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
        style = LGMainScreen().traitCollection.userInterfaceStyle;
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
    NSArray<UIView *> *content = LGTabBarContentViews(button);
    CGRect contentBounds = CGRectNull;
    for (UIView *view in content)
        contentBounds = CGRectUnion(contentBounds, [view.superview convertRect:view.frame toView:button]);
    if (CGRectIsNull(contentBounds)) return;

    CGFloat offset = CGRectGetMidY(button.bounds) - CGRectGetMidY(contentBounds);
    if (fabs(offset) < 0.01) return;
    for (UIView *view in content) {
        CGPoint center = view.center;
        center.y += offset;
        view.center = center;
    }
}

@implementation LGTabBarGlyphCopy
- (void)dealloc {
    if (self.source.layer.mask == self.inverseMask) {
        self.inverseMask.mask = nil;
        self.source.layer.mask = self.originalMask;
    }
    [self.view removeFromSuperview];
}
@end

@implementation LGTabBarGlyphOverlay
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.glyphs = [NSMapTable weakToStrongObjectsMapTable];
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        self.hidden = YES;
        self.alpha = 0.0;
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
            [copy.inverseMask removeAnimationForKey:@"lg.tabRelease.path"];
            [copy.view.layer.mask removeAnimationForKey:@"lg.tabRelease.path"];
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
    UITabBarItemStateAppearance *selected = bar.standardAppearance.stackedLayoutAppearance.selected;
    id title = selected.titleTextAttributes[NSForegroundColorAttributeName];
    return LGTab(bar).accentColor ?: bar.tintColor ?: selected.iconColor ?:
        ([title isKindOfClass:UIColor.class] ? title : UIColor.systemBlueColor);
}

// lens coords -> glyph coords
static CGAffineTransform LGLensToSourceTransform(CALayer *lens, CALayer *source, CGPoint boundsOrigin) {
    CGPoint origin = [source convertPoint:CGPointZero fromLayer:lens];
    CGPoint x = [source convertPoint:CGPointMake(1.0, 0.0) fromLayer:lens];
    CGPoint y = [source convertPoint:CGPointMake(0.0, 1.0) fromLayer:lens];
    return CGAffineTransformMake(x.x - origin.x, x.y - origin.y, y.x - origin.x, y.y - origin.y,
                                 origin.x - boundsOrigin.x, origin.y - boundsOrigin.y);
}

static void LGPositionTabBarBlueOverlay(UITabBar *bar,
                                        LGSelectionLensView *lens) {
    LGTabBarGlyphOverlay *overlay = LGTab(bar).overlay;
    if (!overlay || !lens) return;
    NSMutableArray<UIView *> *content = [NSMutableArray array];
    for (UIView *button in LGStockTabBarButtons(bar))
        [content addObjectsFromArray:LGTabBarContentViews(button)];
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
            if (record.sourceImage != image) {
                imageCopy.image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
                record.sourceImage = image;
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
        CGAffineTransform transform = LGLensToSourceTransform(lensLayer, sourceLayer, source.bounds.origin);
        CGPathRef converted = CGPathCreateCopyByTransformingPath(path.CGPath, &transform);
        CAShapeLayer *mask = (CAShapeLayer *)copy.layer.mask;
        [mask removeAnimationForKey:@"lg.tabRelease.path"];
        [record.inverseMask removeAnimationForKey:@"lg.tabRelease.path"];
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

static LGVibranceGlowView *LGTabBarInnerGlow(UITabBar *bar) {
    LGTabBarState *tab = LGTab(bar);
    if (tab.glow || !tab.glass) return tab.glow;
    LGVibranceGlowView *glow = [[LGVibranceGlowView alloc] initWithFrame:tab.glass.bounds];
    glow.spreadsOnRelease = YES;
    glow.brightness = 0.12;
    glow.diameter = 280.0;
    glow.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [tab.glass addSubview:glow];
    return tab.glow = glow;
}

static void LGLogTabBarCapture(UITabBar *bar, NSString *phase) {
    if (!bar.window || !LGDebugLoggingEnabled()) return;
    LGLiveBackdropView *glass = LGTab(bar).glass;
    CALayer *backdrop = glass.lgBackdropLayer;
    CALayer *shownBar = bar.layer.presentationLayer ?: bar.layer;
    CALayer *shownBackdrop = backdrop.presentationLayer ?: backdrop;
    LGLog(@"[TAB-CAPTURE] time=%.6f phase=%@ bar=%p bounds=%@ transform=%@ shownTransform=%@ glass=%@ backdropBounds=%@ shownBackdropBounds=%@ backdropPosition=%@ shownBackdropPosition=%@ captureScale=%@ zoom=%@ filters=%@",
        CFAbsoluteTimeGetCurrent(), phase, bar, NSStringFromCGRect(bar.bounds),
        [NSValue valueWithCATransform3D:bar.layer.transform], [NSValue valueWithCATransform3D:shownBar.transform],
        NSStringFromCGRect(glass.frame), NSStringFromCGRect(backdrop.bounds), NSStringFromCGRect(shownBackdrop.bounds),
        NSStringFromCGPoint(backdrop.position), NSStringFromCGPoint(shownBackdrop.position),
        [backdrop valueForKey:@"scale"], [backdrop valueForKey:@"zoom"], backdrop.filters);
}

static void LGApplyTabBarNudge(UITabBar *bar, CGFloat shiftX, CGFloat scale) {
    if (!bar) return;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    if (reduceMotion) {
        shiftX = 0;
        scale = 1;
    }
    NSValue *original = LGTab(bar).originalTransform;
    BOOL resting = shiftX == 0.0 && scale == 1.0;
    if (!original && resting) return;
    if (!original) {
        original = [NSValue valueWithCGAffineTransform:bar.transform];
        LGTab(bar).originalTransform = original;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGPoint pivot = CGPointMake(CGRectGetMidX(LGTabBarPillFrame(bar)), CGRectGetMidY(LGTabBarPillFrame(bar)));
    CGPoint anchor = CGPointMake(CGRectGetMinX(bar.bounds) + bar.layer.anchorPoint.x * CGRectGetWidth(bar.bounds),
                                CGRectGetMinY(bar.bounds) + bar.layer.anchorPoint.y * CGRectGetHeight(bar.bounds));
    CGAffineTransform motion = CGAffineTransformMake(scale, 0.0, 0.0, scale,
        shiftX + (pivot.x - anchor.x) * (1.0 - scale), (pivot.y - anchor.y) * (1.0 - scale));
    CGAffineTransform target = CGAffineTransformConcat(original.CGAffineTransformValue, motion);
    CGAffineTransform from = CATransform3DGetAffineTransform((bar.layer.presentationLayer ?: bar.layer).transform);
    BOOL changed = !CGAffineTransformEqualToTransform(bar.transform, target);
    if (changed) LGLogTabBarCapture(bar, resting ? @"before-idle" : @"before-hold");
    bar.transform = target;
    if (reduceMotion) {
        [bar.layer removeAnimationForKey:@"lg.tabBar.motion"];
    } else if (changed) {
        NSMutableArray *values = [NSMutableArray array];
        for (NSUInteger i = 0; i <= 36; i++) {
            CGFloat progress = i == 36 ? 1 : 1 - exp(-(i / 100.0) / 0.06);
            CGAffineTransform value = CGAffineTransformMake(
                from.a + (target.a - from.a) * progress,
                from.b + (target.b - from.b) * progress,
                from.c + (target.c - from.c) * progress,
                from.d + (target.d - from.d) * progress,
                from.tx + (target.tx - from.tx) * progress,
                from.ty + (target.ty - from.ty) * progress);
            [values addObject:[NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(value)]];
        }
        CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
        animation.values = values;
        animation.duration = 0.36;
        [bar.layer addAnimation:animation forKey:@"lg.tabBar.motion"];
    }
    [CATransaction commit];
    if (changed && LGDebugLoggingEnabled()) {
        __weak UITabBar *weakBar = bar;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 450 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            LGLogTabBarCapture(weakBar, resting ? @"idle-settled" : @"hold-settled");
        });
    }
    if (resting)
        LGTab(bar).originalTransform = nil;
}

static void LGConfigureTabBarAppearance(UITabBar *bar) {
    if (LGTab(bar).appearanceConfigured || LGViewIsCarPlay(bar)) return;
    LGTab(bar).appearanceConfigured = YES;

    UIColor *color = LGTabBarAppearanceGlyphColor(bar);
    bar.unselectedItemTintColor = color;
    UITabBarAppearance *appearance = [bar.standardAppearance copy] ?: [UITabBarAppearance new];
    for (UITabBarItemAppearance *layout in @[appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance,
                                             appearance.compactInlineLayoutAppearance]) {
        NSMutableDictionary *attributes = [layout.normal.titleTextAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
        attributes[NSForegroundColorAttributeName] = color;
        layout.normal.iconColor = color;
        layout.normal.titleTextAttributes = attributes;
    }
    bar.standardAppearance = appearance;
    if (@available(iOS 15.0, *)) bar.scrollEdgeAppearance = appearance;
}

static void LGLayoutTabBarGlass(UITabBar *bar, LGTabBarState *tab) {
    tab.originalClips = @(bar.clipsToBounds);
    if (bar.clipsToBounds) bar.clipsToBounds = NO;

    UIView *stockBackground = LGTabBarStockBackground(bar);
    if (stockBackground) {
        tab.originalBackgroundHidden = @(stockBackground.hidden);
        stockBackground.hidden = YES;
    }

    if (object_getClass(bar) == objc_getClass("UITabBar")) {
        UIColor *clear = [UIColor colorWithRed:0.0 green:0.0 blue:0.0 alpha:0.0];
        if (!tab.originalBarTint) {
            tab.originalBarTint = bar.barTintColor ?: NSNull.null;
            tab.originalBackgroundColor = bar.backgroundColor ?: NSNull.null;
        }
        if (!CGColorEqualToColor(bar.barTintColor.CGColor, clear.CGColor)) bar.barTintColor = clear;
        if (!CGColorEqualToColor(bar.backgroundColor.CGColor, clear.CGColor)) bar.backgroundColor = clear;
    }

    CGRect pillFrame = LGTabBarPillFrame(bar);
    if (CGRectIsEmpty(pillFrame)) return;
    const CGFloat radius = CGRectGetHeight(pillFrame) * 0.5;

    if (!tab.vibrance) {
        tab.vibrance = [[LGVibranceView alloc] initWithFrame:pillFrame];
        [bar insertSubview:tab.vibrance atIndex:0];
    }
    if (CGAffineTransformIsIdentity(tab.vibrance.transform) && !CGRectEqualToRect(tab.vibrance.frame, pillFrame)) {
        tab.vibrance.frame = pillFrame;
        tab.vibrance.layer.cornerRadius = radius;
        [tab.vibrance applyFilters];
    }

    if (!tab.glass) {
        tab.glass = LGCreateRegisteredGlass(pillFrame, nil, @"TabBar");
        tab.glass.userInteractionEnabled = NO;
        if (tab.glass) [bar insertSubview:tab.glass aboveSubview:tab.vibrance];
    }
    LGLiveBackdropView *glass = tab.glass;
    if (glass && CGAffineTransformIsIdentity(glass.transform) && !CGRectEqualToRect(glass.frame, pillFrame)) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        glass.frame = pillFrame;
        [glass.layer setNeedsDisplay];
        [CATransaction commit];
        [glass applyFilters];
        NSUInteger generation = ++tab.geometryGeneration;
        __weak LGTabBarState *weakTab = tab;
        __weak LGLiveBackdropView *weakGlass = glass;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            LGLiveBackdropView *strongGlass = weakGlass;
            if (!strongGlass.window || weakTab.geometryGeneration != generation) return;
            [strongGlass.layer setNeedsDisplay];
            [strongGlass applyFilters];
        });
    }
    if (fabs(glass.layer.cornerRadius - radius) > 0.01) glass.layer.cornerRadius = radius;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.layer.masksToBounds = YES;
    if (LGViewIsCarPlay(bar)) return;

    NSArray<UIView *> *buttons = LGStockTabBarButtons(bar);
    if (buttons.count) {
        if (!tab.highlight) {
            tab.highlight = [[LGBlurView alloc] initWithFrame:CGRectZero blurRadius:1.5];
            tab.highlight.userInteractionEnabled = NO;
            tab.highlight.layer.masksToBounds = YES;
            tab.highlight.layer.cornerCurve = kCACornerCurveContinuous;
            if (glass) [bar insertSubview:tab.highlight aboveSubview:glass];
            else [bar insertSubview:tab.highlight atIndex:0];
        }
        NSUInteger selected = [bar.items indexOfObjectIdenticalTo:bar.selectedItem];
        LGTabBarMotionState *motion = tab.motion;
        tab.highlight.hidden = selected >= buttons.count;
        if (selected < buttons.count && !motion.active && !motion.awaitingTapDestination && !motion.awaitingRestingShape) {
            CGRect buttonFrame = [buttons[selected].superview convertRect:buttons[selected].frame toView:bar];
            LGPlaceTabBarHighlight(tab.highlight, CGPointMake(CGRectGetMidX(buttonFrame), CGRectGetMidY(pillFrame)),
                                   CGSizeMake(CGRectGetWidth(buttonFrame), LGTabBarHighlightHeight(bar)));
            BOOL dark = LGTraitsAreDark(bar.traitCollection);
            tab.highlight.backgroundColor = [UIColor colorWithWhite:dark ? 1.0 : 0.0 alpha:dark ? 0.10 : 0.06];
            tab.highlight.alpha = 1.0;
        }
    }

    LGVibranceGlowView *glow = LGTabBarInnerGlow(bar);
    if (glow.layer.cornerRadius != glass.layer.cornerRadius) glow.layer.cornerRadius = glass.layer.cornerRadius;
    if (![glow.layer.cornerCurve isEqualToString:glass.layer.cornerCurve])
        glow.layer.cornerCurve = glass.layer.cornerCurve;
    LGApplyTabBarGlyphColor(bar, LGTabBarAppearanceGlyphColor(bar));
    LGUpdateTabBarBottomFade(bar, pillFrame, YES);
}

static void LGStyleStockTabBar(UITabBar *bar) {
    LGTabBarState *tab = LGTab(bar);
    if (tab.nativeLayout) return;
    if (!LGTabBarAllowed()) {
        LGRemoveTabBarInjection(bar);
        return;
    }
    if (!bar.window || tab.styling) return;
    LGConfigureTabBarAppearance(bar);
    tab.styling = YES;
    LGLayoutTabBarGlass(bar, tab);
    tab.styling = NO;
}

static UITabBar *LGTabBarForButton(UIView *button) {
    return LGAncestorOfClass(button, UITabBar.class);
}

static BOOL LGTabBarRemapButtonFrame(UIView *button, CGRect *frame) {
    if (!button || !LGTabBarAllowed() || LGViewIsCarPlay(button)) return NO;
    UITabBar *bar = LGTabBarForButton(button);
    if (!bar || !bar || !bar.window || LGViewIsCarPlay(bar)) return NO;
    if (!LGTab(bar).glass) return NO;

    CGFloat barWidth = CGRectGetWidth(bar.bounds);
    if (barWidth < 1.0) return NO;

    if (LGTab(bar).nativeLayout) {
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
        NSValue *value = objc_getAssociatedObject(tabButton, kLGTabBarOriginalButtonFrameKey);
        if (value) source = CGRectUnion(source, value.CGRectValue);
    }
    if (CGRectGetWidth(source) < 1.0)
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
        ? LGTab(bar).appliedOverhang : 0.0;
    CGFloat height = MAX(1.0, CGRectGetHeight(*frame) - overhang);
    mapped.size.height = height;
    mapped.origin.y = CGRectGetMidY(pill) - height * 0.5;
    objc_setAssociatedObject(button, kLGTabBarRemapOutKey,
                             [NSValue valueWithCGRect:mapped],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    *frame = mapped;
    return YES;
}

static LGSelectionLensView *LGTabBarSelectionLens(UITabBar *bar) {
    LGTabBarState *tab = LGTab(bar);
    if (tab.lens || !lgHostEnabled(@"TabBarSelection")) return tab.lens;
    LGSelectionLensView *lens = [[LGSelectionLensView alloc] initWithFrame:CGRectZero groupName:nil
        filterType:LGFilterTypeForHostPrefix(@"TabBarSelection")];
    lgTrackGlass(lens, @"TabBarSelection", nil);
    lgTrackGlass(lens.zoomView, @"TabBarSelection", nil);
    lens.userInteractionEnabled = NO;
    lens.hidden = YES;
    lens.alpha = 0.0;
    lens.layer.masksToBounds = NO;
    lens.layer.cornerCurve = kCACornerCurveContinuous;
    if (tab.glass) [bar insertSubview:lens aboveSubview:tab.glass];
    else [bar insertSubview:lens atIndex:0];
    return tab.lens = lens;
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

static LGTabBarMotionState *LGTabBarMotion(UITabBar *bar) {
    LGTabBarState *state = LGTab(bar);
    if (!state.motion) {
        state.motion = [LGTabBarMotionState new];
        state.motion.bar = bar;
    }
    return state.motion;
}

static BOOL LGTabBarMotionRange(UITabBar *bar, CGFloat *minimum, CGFloat *maximum) {
    NSArray<UIView *> *buttons = LGStockTabBarButtons(bar);
    if (!buttons.count) return NO;
    UIView *first = buttons.firstObject, *last = buttons.lastObject;
    CGFloat x1 = CGRectGetMidX([first.superview convertRect:first.frame toView:bar]);
    CGFloat x2 = CGRectGetMidX([last.superview convertRect:last.frame toView:bar]);
    *minimum = MIN(x1, x2) - 6.0;
    *maximum = MAX(x1, x2) + 6.0;
    return YES;
}

static void LGBeginTabBarLiquidMotion(UITabBar *bar,
                                      LGSelectionLensView *lens,
                                      UITabBarButton *button,
                                      UITouch *touch) {

    LGTabBarMotionState *state = LGTabBarMotion(bar);
    if (LGDebugLoggingEnabled()) {
        state.requestSequence++;
        LGTraceTabSwitch(bar, nil, @"touch-begin", [LGStockTabBarButtons(bar) indexOfObjectIdenticalTo:button], state.requestSequence, 0);
    }
    state.onArrival = nil;
    state.generation += 1;
    [state stop];
    CGRect frame = LGTabBarLensFrameForButton(bar, button);
    CGRect buttonFrame =
        [button.superview convertRect:button.frame toView:bar];
    CGFloat centerX = CGRectGetMidX(frame);
    UIView *highlight = LGTab(bar).highlight;
    CGFloat restingCenterX = highlight
        ? highlight.center.x : CGRectGetMidX(buttonFrame);
    CGFloat restingWidth = highlight && CGRectGetWidth(highlight.bounds) > 0.0
        ? CGRectGetWidth(highlight.bounds) : CGRectGetWidth(buttonFrame);
    state.bar = bar;
    state.lens = lens;
    for (UIView *view in @[lens, lens.zoomView, highlight ?: lens]) {
        [view.layer removeAnimationForKey:@"lg.tabRelease.transform"];
        [view.layer removeAnimationForKey:@"lg.tabRelease.opacity"];
    }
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
    state.stationaryHold = fabs(state.tapTravel) < 0.75;
    state.holdAmount = state.releaseHoldAmount = 0;
    state.renderedHeight = LGTabBarHighlightHeight(bar);
    state.widthVelocity = state.heightVelocity = state.centerVelocity = state.velocityX = 0.0;
    state.deformation = state.deformationVelocity = 0.0;
    state.gestureStartX = touch ? [touch locationInView:bar].x : centerX;
    state.gestureStartWindowX = touch ? [touch locationInView:bar.window].x : 0;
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
    LGApplyTabBarNudge(bar, 0, 1.05);
}

static void LGOrderTabBarSelectionLayers(UITabBar *bar, LGSelectionLensView *lens) {
    [bar bringSubviewToFront:lens.zoomView];
    UIView *highlight = LGTab(bar).highlight;
    if (highlight) [bar bringSubviewToFront:highlight];
    for (UIView *button in LGStockTabBarButtons(bar)) [bar bringSubviewToFront:button];
    UIView *overlay = LGTab(bar).overlay;
    if (overlay) [bar bringSubviewToFront:overlay];
    [bar bringSubviewToFront:lens];
}

static void LGShowTabBarSelectionLens(UITabBarButton *button, UITouch *touch) {
    if (!LGTabBarAllowed()) return;
    UITabBar *bar = LGTabBarForButton(button);
    if (!bar) return;
    LGStyleStockTabBar(bar);

    LGSelectionLensView *lens = LGTabBarSelectionLens(bar);
    if (!lens) return;
    [LGTab(bar).animator stopAnimation:YES];
    LGTab(bar).animator = nil;

    LGOrderTabBarSelectionLayers(bar, lens);
    LGSetTabBarLensPill(bar, lens, LGTabBarLensFrameForButton(bar, button));
    lens.hidden = NO;
    lens.alpha = 0.0;
    lens.transform = CGAffineTransformIdentity;
    lens.backgroundColor = UIColor.clearColor;
    UIView *selectedHighlight = LGTab(bar).highlight;
    selectedHighlight.hidden = NO;
    selectedHighlight.alpha = 1.0;
    if (!LGTab(bar).originalTint) {
        LGTab(bar).accentColor = LGTabBarAccentColor(bar);
        LGTab(bar).originalTint = bar.tintColor ?: NSNull.null;
    }
    UIColor *neutralTint = bar.unselectedItemTintColor;
    bar.tintColor = neutralTint ?: [UIColor colorWithWhite:LGTraitsAreDark(bar.traitCollection) ? 0.65 : 0.35 alpha:1.0];
    LGBeginTabBarLiquidMotion(bar, lens, button, touch);
    LGTabBarState *tab = LGTab(bar);
    if (!tab.overlay) {
        tab.overlay = [[LGTabBarGlyphOverlay alloc] initWithFrame:CGRectZero];
        [bar addSubview:tab.overlay];
    }
    LGTabBarGlyphOverlay *overlay = tab.overlay;
    LGPositionTabBarBlueOverlay(bar, lens);
    LGOrderTabBarSelectionLayers(bar, lens);
    overlay.hidden = NO;
    overlay.alpha = 0.0;

    tab.animator = [[UIViewPropertyAnimator alloc] initWithDuration:0.12 curve:UIViewAnimationCurveEaseOut
                                                         animations:^{ overlay.alpha = 1.0; }];
    [tab.animator startAnimation];
    if (touch && tab.glass) [LGTabBarInnerGlow(bar) showAtPoint:[touch locationInView:tab.glass]];
}

static void LGMoveTabBarSelectionLens(UITabBarButton *button, UITouch *touch) {
    UITabBar *bar = LGTabBarForButton(button);
    LGSelectionLensView *lens = LGTab(bar).lens;
    if (!lens || lens.hidden) return;

    CGPoint point = [touch locationInView:bar];
    LGTabBarMotionState *state = LGTabBarMotion(bar);
    if (fabs([touch locationInView:bar.window].x - state.gestureStartWindowX) > 4.0) state.dragged = YES;
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval dt = MAX(now - state.lastTouchTime, 0.001);
    CGFloat rawVelocity = (point.x - state.lastTouchX) / dt;
    CGFloat blend = 1.0 - exp(-dt / 0.03);
    state.velocityX += (fmin(fmax(rawVelocity, -3000.0), 3000.0) - state.velocityX) * blend;
    state.lastTouchX = point.x;
    state.lastTouchTime = now;

    LGTabBarState *tab = LGTab(bar);
    if (!tab.glow.hidden && touch && tab.glass) [tab.glow moveToPoint:[touch locationInView:tab.glass]];

    CGFloat minimum = 0.0, maximum = 0.0;
    if (!LGTabBarMotionRange(bar, &minimum, &maximum)) return;
    CGFloat wanted = point.x - state.touchOffsetX, clamped = fmin(fmax(wanted, minimum), maximum);
    CGFloat overshoot = wanted - clamped;
    LGApplyTabBarNudge(bar, 8.0 * overshoot / (100.0 + fabs(overshoot)), 1.05);
    state.active = YES;
    state.targetCenterX = clamped;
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
    LGSelectionLensView *lens = LGTab(bar).lens;
    NSMutableString *log = !LGDebugLoggingEnabled() ? nil : [NSMutableString stringWithFormat:
        @"[TABBAR INTERACTION] bar=%p tracking=%p touch=%@ lens=%p "
         "lensHidden=%d lensFrame=%@ selectedBefore=%p\n",
        bar, trackingButton, NSStringFromCGPoint([touch locationInView:bar]), lens,
        lens.hidden, NSStringFromCGRect(LGTabBarLensPillRect(lens)), bar.selectedItem];
    void (^report)(NSString *) = ^(NSString *result) {
        static NSUInteger count;
        if (log && count++ < 100) LGLog(@"[TABBAR-INTERACTION] reason=interaction-release %@result=%@\n", log, result);
    };
    if (!lens || lens.hidden) return report(@"aborted-no-visible-lens");

    LGTabBarMotionState *state = LGTab(bar).motion;
    BOOL tapped = state && !state.dragged;
    UITabBarButton *target = tapped ? trackingButton : LGNearestTabBarButton(bar, LGTabBarLensPillCenter(lens).x);
    if (!target) return report(@"aborted-no-nearest-button");

    BOOL originalWillCommit = target == trackingButton &&
        CGRectContainsPoint(trackingButton.bounds, [touch locationInView:trackingButton]);
    NSArray<UIView *> *buttons = LGStockTabBarButtons(bar);
    NSUInteger index = [buttons indexOfObjectIdenticalTo:target];
    if (log) {
        [buttons enumerateObjectsUsingBlock:^(UIView *button, NSUInteger buttonIndex, __unused BOOL *stop) {
            CGRect frame = [button.superview convertRect:button.frame toView:bar];
            [log appendFormat:@"button[%lu]=%p frame=%@ centerX=%.2f%@\n",
                (unsigned long)buttonIndex, button, NSStringFromCGRect(frame),
                CGRectGetMidX(frame), button == target ? @" TARGET" : @""];
        }];
        [log appendFormat:
            @"target=%p targetIndex=%@ itemCount=%lu delegate=%p/%@ originalWillCommit=%d\n",
            target, index == NSNotFound ? @"NSNotFound" : @(index), (unsigned long)bar.items.count,
            bar.delegate, NSStringFromClass([bar.delegate class]), originalWillCommit];
    }
    if (tapped || originalWillCommit) return report(@"native-original-button");
    if (index >= bar.items.count) return report(@"aborted-index-item-mismatch");

    id delegate = bar.delegate;
    if ([delegate isKindOfClass:UITabBarController.class]) {
        UITabBarController *controller = delegate;
        NSUInteger request = LGTabSwitchRequest(bar);
        NSUInteger generation = state.generation;
        LGTraceTabSwitch(bar, controller, @"lens-commit-queued", index, request, 0);
        void (^commitBlock)(void) = ^{
            if (state && state.generation != generation) {
                LGTraceTabSwitch(bar, controller, @"lens-commit-drop", index, request, 0);
                return;
            }
            LGTraceTabSwitch(bar, controller, @"lens-commit-run", index, request, 0);
            controller.selectedIndex = index;
            report([NSString stringWithFormat:@"deferred-controller-index selectedAfter=%p controllerIndexAfter=%lu",
                bar.selectedItem, (unsigned long)controller.selectedIndex]);
        };
        if (state.active || state.awaitingTapDestination) state.onArrival = commitBlock;
        else dispatch_async(dispatch_get_main_queue(), commitBlock);
        return;
    }

    UITabBarItem *item = bar.items[index];
    dispatch_async(dispatch_get_main_queue(), ^{
        bar.selectedItem = item;
        BOOL calledDelegate = [delegate respondsToSelector:@selector(tabBar:didSelectItem:)];
        if (calledDelegate) [(id<UITabBarDelegate>)delegate tabBar:bar didSelectItem:item];
        report([NSString stringWithFormat:@"deferred-standalone delegateCallback=%d selectedAfter=%p",
            calledDelegate, bar.selectedItem]);
    });
}

static void LGFinalizeTabBarSelection(UITabBar *bar,
                                      LGSelectionLensView *lens,
                                      LGTabBarMotionState *state) {
    if (!bar || !lens || lens.hidden) return;
    UIView *blueOverlay = LGTab(bar).overlay;
    UIView *highlight = LGTab(bar).highlight;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        id originalTint = LGTab(bar).originalTint;
        bar.tintColor = originalTint == NSNull.null ? nil : originalTint;
        LGTab(bar).originalTint = nil;
        LGTab(bar).accentColor = nil;
        [state stop];
        LGStyleStockTabBar(bar);
        LGApplyTabBarGlyphColor(bar, LGTabBarAppearanceGlyphColor(bar));
        lens.alpha = 0.0;
        lens.hidden = YES;
        lens.backgroundColor = UIColor.clearColor;
        highlight.alpha = 1.0;
        highlight.hidden = NO;
        blueOverlay.hidden = YES;
        blueOverlay.alpha = 0.0;
    }];
    [CATransaction commit];
}

static void LGHideTabBarSelectionLens(UITabBarButton *button) {
    UITabBar *bar = LGTabBarForButton(button);
    LGTabBarState *tab = LGTab(bar);
    LGTabBarMotionState *state = tab.motion;
    LGApplyTabBarNudge(bar, 0, 1);
    state.releaseHoldAmount = state.holdAmount;
    state.releaseTime = CACurrentMediaTime();
    state.barPressed = NO;
    if (!tab.glow.hidden) [tab.glow hideGlow];
    if (!tab.lens || tab.lens.hidden) return;
    [tab.animator stopAnimation:YES];
    tab.animator = nil;
    if (!state) return;

    BOOL isTap = !state.dragged;
    CGFloat lensCenter = LGTabBarLensPillCenter(tab.lens).x;
    UITabBarButton *nearest = isTap ? button : LGNearestTabBarButton(bar, lensCenter);
    CGRect frame = [nearest.superview convertRect:nearest.frame toView:bar];
    state.active = state.awaitingTapDestination = isTap;
    state.awaitingRestingShape = !isTap;
    state.targetCenterX = nearest ? CGRectGetMidX(frame) : lensCenter;
    state.restingTargetWidth = nearest ? CGRectGetWidth(frame) : state.renderedWidth;
    state.targetWidth = isTap ? LGTabBarLensWidth(bar) : state.restingTargetWidth;
    state.targetHeight = isTap ? LGTabBarLensHeight(bar) : LGTabBarHighlightHeight(bar);
    if (isTap) state.tapCollapseTime = MAX(state.tapCollapseTime, CACurrentMediaTime());
    else state.collapseStartDistance = hypot(state.renderedWidth - state.targetWidth,
                                             state.renderedHeight - state.targetHeight);
    state.destinationStartTime = CACurrentMediaTime();
    [state start];
}

static BOOL LGAnimateTabBarRelease(UITabBarButton *button) {
    UITabBar *bar = LGTabBarForButton(button);
    LGTabBarMotionState *state = LGTab(bar).motion;
    LGSelectionLensView *lens = state.lens;
    if (!lens || lens.hidden || state.dragged || UIAccessibilityIsReduceMotionEnabled()) return NO;

    CGRect start = LGTabBarLensPillRect(lens);
    UIView *highlight = LGTab(bar).highlight;
    if (!highlight) return NO;
    CGRect destination = [button.superview convertRect:button.frame toView:bar];
    CGFloat width = CGRectGetWidth(destination), height = LGTabBarHighlightHeight(bar);
    if (width <= 0 || CGRectIsEmpty(start)) return NO;
    CFTimeInterval profileStart = LGDebugLoggingEnabled() ? CACurrentMediaTime() : 0;
    CFTimeInterval now = CACurrentMediaTime();
    CGFloat center = CGRectGetMidX(start), velocity = state.centerVelocity;
    CGFloat target = CGRectGetMidX(destination);
    CGFloat strength = MIN(fabs(state.tapTravel) / MAX(width * 3.6, 1.0), 1.0);
    CGFloat elapsed = MIN(now - state.gestureStartTime, 0.28);
    CGFloat shape[4];
    LGLiquidTapShape(elapsed, strength, shape);
    const int along = state.tapTravel >= 0 ? 0 : 1;
    CGFloat initialW = (width + 16 * shape[2]) * shape[along];
    CGFloat initialH = (height + 16 * shape[2]) * shape[1 - along];
    NSMutableArray *transforms = [NSMutableArray array];
    NSMutableArray *opacities = [NSMutableArray array];
    for (NSUInteger i = 0; i <= 96; i++) {
        CGFloat t = i / 120.0;
        if (i) center = LGLiquidSpringStep(center, target, &velocity, 0.38, 0.87, 1.0 / 120.0);
        LGLiquidTapShape(elapsed + t, strength, shape);
        CGFloat amount = state.stationaryHold
            ? state.holdAmount * (1 - LGLiquidBoundsProgress(t, 1.0 / 60.0)) : shape[2];
        CGFloat w = (width + 16 * amount) * (state.stationaryHold ? 1 : shape[along]);
        CGFloat h = (height + 16 * amount) * (state.stationaryHold ? 1 : shape[1 - along]);
        CGFloat blend = 1 - LGLiquidBoundsProgress(t, 0);
        if (!state.stationaryHold) {
            w += (CGRectGetWidth(start) - initialW) * blend;
            h += (CGRectGetHeight(start) - initialH) * blend;
        }
        CGAffineTransform transform = CGAffineTransformMakeTranslation(center - target, 0);
        transform = CGAffineTransformScale(transform, w / width, h / height);
        if (i == 96) transform = CGAffineTransformIdentity;
        [transforms addObject:[NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(transform)]];
        [opacities addObject:@(i == 96 ? 1 : state.stationaryHold ? 1 - amount : shape[3])];
    }
    [state.displayLink invalidate];
    state.displayLink = nil;
    state.barPressed = state.active = NO;
    state.awaitingTapDestination = NO;
    state.awaitingRestingShape = YES;
    NSUInteger generation = ++state.generation;
    [LGTab(bar).animator stopAnimation:YES];
    LGTab(bar).animator = nil;
    LGApplyTabBarNudge(bar, 0, 1);
    [LGTab(bar).glow hideGlow];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    LGSetTabBarLensPill(bar, lens, CGRectMake(target - width / 2, CGRectGetMidY(start) - height / 2, width, height));
    LGPlaceTabBarHighlight(highlight, CGPointMake(target, CGRectGetMidY(start)), CGSizeMake(width, height));
    LGPositionTabBarBlueOverlay(bar, lens);
    LGTabBarGlyphOverlay *overlay = LGTab(bar).overlay;
    overlay.alpha = 1;
    NSMutableArray *lensTransforms = [NSMutableArray arrayWithCapacity:transforms.count];
    for (NSValue *value in transforms) {
        CATransform3D transform = value.CATransform3DValue;
        transform.m41 += (1.0 - transform.m11) * (target - lens.center.x);
        transform.m42 += (1.0 - transform.m22) * (CGRectGetMidY(start) - lens.center.y);
        [lensTransforms addObject:[NSValue valueWithCATransform3D:transform]];
    }
    [CATransaction setCompletionBlock:^{
        if (state.generation != generation) return;
        state.awaitingRestingShape = NO;
        LGFinalizeTabBarSelection(bar, lens, state);
    }];
    for (UIView *view in @[lens, lens.zoomView, highlight]) {
        CAKeyframeAnimation *motion = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
        motion.values = view == highlight ? transforms : lensTransforms;
        motion.duration = 0.8;
        [view.layer addAnimation:motion forKey:@"lg.tabRelease.transform"];
        CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        fade.values = opacities;
        if (view != highlight) {
            NSMutableArray *inverse = [NSMutableArray array];
            for (NSNumber *value in opacities) [inverse addObject:@(1 - value.doubleValue)];
            fade.values = inverse;
        }
        fade.duration = 0.8;
        view.layer.opacity = view == highlight ? 1 : 0;
        [view.layer addAnimation:fade forKey:@"lg.tabRelease.opacity"];
    }
    CGRect shapeRect = CGRectIsNull(lens.lgShapeRect) ? lens.bounds : lens.lgShapeRect;
    CGPathRef pill = CGPathCreateWithRoundedRect(shapeRect, CGRectGetHeight(shapeRect) / 2,
                                                CGRectGetHeight(shapeRect) / 2, NULL);
    for (LGTabBarGlyphCopy *record in overlay.glyphs.objectEnumerator) {
        UIView *source = record.source;
        if (!source) continue;
        CGAffineTransform toSource = LGLensToSourceTransform(lens.layer, source.layer, source.bounds.origin);
        NSMutableArray *insidePaths = [NSMutableArray array];
        NSMutableArray *outsidePaths = [NSMutableArray array];
        CGPoint anchor = CGPointMake(CGRectGetMidX(lens.bounds), CGRectGetMidY(lens.bounds));
        for (NSValue *value in transforms) {
            CGAffineTransform motion = CATransform3DGetAffineTransform(value.CATransform3DValue);
            CGAffineTransform local = CGAffineTransformMakeTranslation(-anchor.x, -anchor.y);
            local = CGAffineTransformConcat(local, motion);
            local = CGAffineTransformConcat(local, CGAffineTransformMakeTranslation(anchor.x, anchor.y));
            local = CGAffineTransformConcat(local, toSource);
            CGPathRef inside = CGPathCreateCopyByTransformingPath(pill, &local);
            CGMutablePathRef outside = CGPathCreateMutable();
            CGPathAddRect(outside, NULL, CGRectMake(0, 0, CGRectGetWidth(source.bounds), CGRectGetHeight(source.bounds)));
            CGPathAddPath(outside, NULL, inside);
            [insidePaths addObject:(__bridge id)inside];
            [outsidePaths addObject:(__bridge id)outside];
            CGPathRelease(inside);
            CGPathRelease(outside);
        }
        CAShapeLayer *insideMask = (CAShapeLayer *)record.view.layer.mask;
        insideMask.path = (__bridge CGPathRef)insidePaths.lastObject;
        record.inverseMask.path = (__bridge CGPathRef)outsidePaths.lastObject;
        for (CAShapeLayer *mask in @[insideMask, record.inverseMask]) {
            CAKeyframeAnimation *clip = [CAKeyframeAnimation animationWithKeyPath:@"path"];
            clip.values = mask == insideMask ? insidePaths : outsidePaths;
            clip.duration = 0.8;
            [mask addAnimation:clip forKey:@"lg.tabRelease.path"];
        }
    }
    CGPathRelease(pill);
    [CATransaction commit];
    [CATransaction flush];
    if (profileStart) {
        static unsigned reports;
        if (reports++ < 100) LGLog(@"[TABBAR-RELEASE] prepareSubmitMs=%.3f glyphs=%lu samples=%lu barSubviews=%lu generation=%lu",
            (CACurrentMediaTime() - profileStart) * 1000, (unsigned long)overlay.glyphs.count,
            (unsigned long)transforms.count, (unsigned long)bar.subviews.count, (unsigned long)generation);
    }
    return YES;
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
    if (!self.window) return;
    LGHookTabBarHostControllers();
    LGStyleStockTabBar(self);
}

- (void)layoutSubviews {
    LGTabBarState *tab = LGTab(self);
    BOOL remap = !tab.nativeLayout && tab.glass && self.window && LGTabBarAllowed() && !LGViewIsCarPlay(self);
    if (remap) tab.nativeLayout = YES;
    %orig;
    if (remap) {
        tab.nativeLayout = NO;
        for (UIView *button in LGStockTabBarButtons(self)) {
            NSValue *original = objc_getAssociatedObject(button, kLGTabBarOriginalButtonFrameKey);
            if (!original) continue;
            button.frame = original.CGRectValue;
            LGCenterStockTabBarButtonContent(button);
        }
    }
    LGStyleStockTabBar(self);
}

- (void)setFrame:(CGRect)frame {
    NSValue *original = LGTab(self).originalTransform;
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
    if (!LGTabBarAllowed() || LGViewIsCarPlay(self)) return fitted;
    CGFloat content = fitted.height - self.safeAreaInsets.bottom;
    CGFloat overhang = MAX(0.0, LGTabBarRequiredContentHeight(self) - content);
    LGTab(self).appliedOverhang = overhang;
    fitted.height += overhang;
    return fitted;
}

- (void)setItems:(NSArray<UITabBarItem *> *)items animated:(BOOL)animated {
    %orig(items, animated);
    [self setNeedsLayout];
    LGStyleStockTabBar(self);
}

- (void)setSelectedItem:(UITabBarItem *)item {
    NSUInteger request = LGDebugLoggingEnabled() ? LGTabSwitchRequest(self) : 0;
    LGTraceTabSwitch(self, nil, @"set-item-begin", [self.items indexOfObjectIdenticalTo:item], request, 0);
    %orig(item);
    LGTraceTabSwitch(self, nil, @"set-item-end", [self.items indexOfObjectIdenticalTo:item], request, 0);
    LGStyleStockTabBar(self);
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    %orig;
    if (!previous || previous.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        LGTab(self).appearanceConfigured = NO;
        LGStyleStockTabBar(self);
    }
}

%end

static void LGTraceAround(UITabBarController *controller, NSString *phase, NSUInteger target, void (^original)(void)) {
    if (!LGDebugLoggingEnabled() || !LGTabBarAllowed() || LGIsCarPlayController(controller) || !controller.isViewLoaded)
        return original();
    UITabBar *bar = controller.tabBar;
    NSUInteger request = LGTabSwitchRequest(bar);
    LGTraceTabSwitch(bar, controller, [phase stringByAppendingString:@"-begin"], target, request, 0);
    CFTimeInterval start = CACurrentMediaTime();
    original();
    LGTraceTabSwitch(bar, controller, [phase stringByAppendingString:@"-end"],
        [phase isEqualToString:@"replace-pages"] ? controller.selectedIndex : target,
        request, (CACurrentMediaTime() - start) * 1000);
}

%hook UITabBarController

- (void)setViewControllers:(NSArray<UIViewController *> *)controllers animated:(BOOL)animated {
    LGTraceAround(self, @"replace-pages", self.selectedIndex, ^{ %orig; });
}

- (void)setSelectedIndex:(NSUInteger)index {
    LGTraceAround(self, @"set-index", index, ^{ %orig; });
}

- (void)setSelectedViewController:(UIViewController *)controller {
    LGTraceAround(self, @"set-controller", [self.viewControllers indexOfObjectIdenticalTo:controller], ^{ %orig; });
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (!LGTabBarAllowed() || LGIsCarPlayController(self)) return;

    NSArray<UIViewController *> *vcs = self.viewControllers;
    if (vcs.count <= 1) return;

    for (NSUInteger i = 0; i < vcs.count; i++) {
        UIViewController *vc = vcs[i];
        if (!vc.isViewLoaded) {
            NSUInteger preloadRequest = LGTabSwitchRequest(self.tabBar);
            LGTraceTabSwitch(self.tabBar, self, @"preload-queued", i, preloadRequest, 0);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((0.4 * (i + 1)) * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if (!vc.isViewLoaded) {
                    LGTraceTabSwitch(self.tabBar, self, @"preload-begin", i, preloadRequest, 0);
                    CFTimeInterval start = LGDebugLoggingEnabled() ? CACurrentMediaTime() : 0;
                    (void)vc.view;
                    if (start) LGTraceTabSwitch(self.tabBar, self, @"preload-end", i, preloadRequest, (CACurrentMediaTime()-start)*1000);
                }
            });
        }
    }
}

- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    if (!LGTabBarAllowed() || !tabBar || LGViewIsCarPlay(tabBar) || LGIsCarPlayController(self)) {
        %orig;
        return;
    }

    NSUInteger index = [tabBar.items indexOfObjectIdenticalTo:item];
    if (index == NSNotFound || index >= self.viewControllers.count) {
        %orig;
        return;
    }

    NSUInteger request = LGTabSwitchRequest(tabBar);
    LGTraceTabSwitch(tabBar, self, @"delegate-selection", index, request, 0);
    if (index == self.selectedIndex) {
        %orig;
        return;
    }

    UIViewController *targetVC = self.viewControllers[index];
    if (targetVC.isViewLoaded) {

        LGTraceTabSwitch(tabBar, self, @"loaded-selection-queued", index, request, 0);
        dispatch_async(dispatch_get_main_queue(), ^{
            LGTraceTabSwitch(tabBar, self, @"loaded-selection-run", index, request, 0);
            self.selectedIndex = index;
        });
        return;
    }

    __weak UITabBarController *weakSelf = self;
    LGTabBarMotionState *state = LGTabBarMotion(tabBar);
    state.onArrival = ^{
        UITabBarController *strongSelf = weakSelf;
        if (strongSelf) {
            LGTraceTabSwitch(tabBar, strongSelf, @"unloaded-selection-run", index, request, 0);
            strongSelf.selectedIndex = index;
        }
    };

    LGTraceTabSwitch(tabBar, self, @"unloaded-selection-queued", index, request, 0);
    void (^pending)(void) = state.onArrival;
    NSUInteger generation = state.generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (state.generation != generation || state.onArrival != pending) {
            LGTraceTabSwitch(tabBar, self, @"unloaded-fallback-drop", index, request, 0);
            return;
        }
        LGTraceTabSwitch(tabBar, self, @"unloaded-fallback-fire", index, request, 0);
        state.onArrival = nil;
        pending();
    });
}

%end

static void LGRefreshTabBarsInView(UIView *root) {
    LGFindDescendant(root, ^BOOL(UIView *view) {
        if ([view isKindOfClass:UITabBar.class]) LGStyleStockTabBar((UITabBar *)view);
        return NO;
    });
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
    if (LGTabBarAllowed() && bar && !LGViewIsCarPlay(self) && !LGViewIsCarPlay(bar))
        LGCenterStockTabBarButtonContent(self);
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL tracking = %orig;
    if (tracking && LGTabBarAllowed() && !LGViewIsCarPlay(self))
        LGShowTabBarSelectionLens(self, touch);
    return tracking;
}

- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL tracking = %orig;
    if (!LGTabBarAllowed() || LGViewIsCarPlay(self)) return tracking;
    LGTabBarMotionState *state =
        LGTab(LGTabBarForButton(self)).motion;
    if (tracking || state.active) LGMoveTabBarSelectionLens(self, touch);
    return tracking || state.active;
}

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL animated = LGTabBarAllowed() && !LGViewIsCarPlay(self) && LGAnimateTabBarRelease(self);
    UITabBar *traceBar = LGDebugLoggingEnabled() ? LGTabBarForButton(self) : nil;
    NSUInteger request = LGTabSwitchRequest(traceBar);
    LGTraceTabSwitch(traceBar, nil, @"native-release-begin", NSNotFound, request, 0);
    CFTimeInterval start = traceBar ? CACurrentMediaTime() : 0;
    %orig;
    if (traceBar) LGTraceTabSwitch(traceBar, nil, @"native-release-end", NSNotFound, request, (CACurrentMediaTime()-start)*1000);
    if (!LGTabBarAllowed() || LGViewIsCarPlay(self)) return;
    LGCommitTabBarSelectionAtLens(self, touch);
    if (!animated) LGHideTabBarSelectionLens(self);
}

- (void)cancelTrackingWithEvent:(UIEvent *)event {
    %orig;
    if (LGTabBarAllowed() && !LGViewIsCarPlay(self)) LGHideTabBarSelectionLens(self);
}

%end

static const CGFloat kLGZoomControlTabBarGap = 5.0;

@interface PXCuratedLibraryZoomLevelControl : UIView
@end

%hook PXCuratedLibraryZoomLevelControl

- (void)layoutSubviews {
    %orig;
    if (!LGTabBarAllowed()) return;
    UIView *host = self.superview;
    if (!host || !self.window) return;
    UITabBar *bar = (UITabBar *)LGFindDescendant(self.window, ^BOOL(UIView *view) {
        return [view isKindOfClass:UITabBar.class];
    });
    if (!bar || bar.hidden || !bar) return;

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
