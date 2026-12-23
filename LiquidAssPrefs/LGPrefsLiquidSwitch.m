#import "LGPrefs.h"
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
static void LGSwitchCapturedTap(CGFloat elapsed, CGFloat *expansion, CGFloat *progress) {
    static const CGFloat samples[28][2] = {{37.000000f, 0.000000f}, {45.475619f, 0.099135f}, {54.690791f, 0.349221f}, {59.262154f, 0.570288f}, {60.505339f, 0.711156f}, {60.153411f, 0.828942f}, {59.280580f, 0.901660f},
                                           {57.125782f, 0.948357f}, {54.258667f, 0.968542f}, {49.584913f, 0.984228f}, {45.680284f, 0.991316f}, {42.490803f, 1.000000f}, {40.056169f, 1.000000f}, {38.251138f, 1.000000f},
                                           {36.912106f, 1.000000f}, {36.381484f, 1.000000f}, {36.037470f, 1.000000f}, {36.027528f, 1.000000f}, {36.100610f, 1.000000f}, {36.308943f, 1.000000f}, {36.487284f, 1.000000f},
                                           {36.856486f, 1.000000f}, {37.000000f, 1.000000f}, {37.000000f, 1.000000f}, {37.000000f, 1.000000f}, {37.000000f, 1.000000f}, {37.000000f, 1.000000f}, {37.000000f, 1.000000f}};
    CGFloat frame = fmax(0, fmin(elapsed * 30.0, 27.0));
    NSUInteger index = MIN((NSUInteger)frame, 26);
    CGFloat t = frame - index;
    *expansion = (samples[index][0] + (samples[index + 1][0] - samples[index][0]) * t - 37.0) / 21.0;
    *progress = samples[index][1] + (samples[index + 1][1] - samples[index][1]) * t;
}
static BOOL LGSwitchAncestorIsScrolling(UIView *view) {
    for (UIView *candidate = view.superview; candidate; candidate = candidate.superview) {
        if (![candidate isKindOfClass:UIScrollView.class]) continue;
        UIScrollView *scrollView = (UIScrollView *)candidate;
        if (scrollView.dragging || scrollView.decelerating) return YES;
    }
    return NO;
}
@interface LGPrefsLiquidSwitch ()
@property(nonatomic, strong) UIView *trackView;
@property(nonatomic, strong) UIView *fillView;
@property(nonatomic, strong) UIView *contractedThumbView;
@property(nonatomic, strong) LGSelectionLensView *glassThumbView;
@property(nonatomic, strong) id contractionBlurFilter;
@property(nonatomic, strong) UIImpactFeedbackGenerator *feedbackGenerator;
@property(nonatomic, strong) CADisplayLink *displayLink;
@property(nonatomic, assign) CGFloat renderedProgress;
@property(nonatomic, assign) CGFloat targetProgress;
@property(nonatomic, assign) CGFloat progressVelocity;
@property(nonatomic, assign) CGFloat expansionVelocity;
@property(nonatomic, assign) BOOL pressed;
@property(nonatomic, assign) BOOL dragMoved;
@property(nonatomic, assign) CGFloat renderedExpansion;
@property(nonatomic, assign) CGFloat targetExpansion;
@property(nonatomic, assign) CGFloat renderedFillAlpha;
@property(nonatomic, assign) CGFloat targetFillAlpha;
@property(nonatomic, assign) CGFloat fillAnimationStartAlpha;
@property(nonatomic, assign) CFTimeInterval fillAnimationStartTime;
@property(nonatomic, assign) BOOL fillAnimating;
@property(nonatomic, assign) BOOL pendingTapAutoContract;
@property(nonatomic) CFTimeInterval tapMotionStart;
@property(nonatomic) BOOL tapMotionOn;
@property(nonatomic) BOOL tapMotionFromDrag;
@property(nonatomic) CGFloat dragDeformation;
@property(nonatomic) CGFloat dragDeformationVelocity;
@property(nonatomic) CGFloat dragMotionDirection;
@property(nonatomic) CGFloat previousMotionCenter;
@property(nonatomic) BOOL hasMotionCenter;
@property(nonatomic) CGFloat tapMotionStartProgress;
@property(nonatomic) CGFloat tapMotionStartExpansion;
@property(nonatomic, assign) CFTimeInterval lastDisplayLinkTimestamp;
@property(nonatomic, assign) BOOL isDragging;
@property(nonatomic, assign) BOOL didToggleDuringDrag;
@property(nonatomic, assign) BOOL wasOnWhenDragStarted;
@property(nonatomic, assign) CFTimeInterval touchBeganTime;
@property(nonatomic, assign) CGFloat dragStartLocation;
@property(nonatomic, assign) CGFloat dragStartThumbCenterX;
@end
static const CGSize kLGSwitchRestThumbSize = {37.0, 24.0};
static const CGSize kLGSwitchExpandedThumbSize = {58.0, 38.333};
@implementation LGPrefsLiquidSwitch
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) [self commonInit];
    return self;
}
// swell first, shrink back after
- (void)scheduleAutoContract {
    self.tapMotionStart = CACurrentMediaTime();
    self.tapMotionOn = self.isOn;
    self.tapMotionStartProgress = self.renderedProgress;
    self.tapMotionStartExpansion = self.renderedExpansion;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.pressed) return;
        self.pendingTapAutoContract = NO;
        self.targetExpansion = 0.0;
        [self startDisplayLinkIfNeeded];
        [self updateVisuals];
    });
}
- (void)dealloc {
    [self stopDisplayLink];
}
- (CGSize)intrinsicContentSize {
    return CGSizeMake(63.0, 28.0);
}
- (CGSize)sizeThatFits:(CGSize)size {
    return self.intrinsicContentSize;
}
- (void)commonInit {
    self.onTintColor = UIColor.systemGreenColor;
    self.tintColor = UIColor.clearColor;
    self.thumbTintColor = UIColor.clearColor;
    self.backgroundColor = UIColor.clearColor;
    self.clipsToBounds = NO;
    self.targetProgress = self.targetFillAlpha = self.isOn ? 1.0 : 0.0;
    self.feedbackGenerator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    self.trackView = [UIView new];
    self.fillView = [UIView new];
    [self.trackView addSubview:self.fillView];
    self.contractedThumbView = [UIView new];
    self.glassThumbView = [[LGSelectionLensView alloc] initWithFrame:CGRectZero groupName:nil filterType:LGFilterTypeForHostPrefix(@"PrefsSwitch")];
    for (UIView *view in @[self.trackView, self.contractedThumbView, self.glassThumbView]) {
        view.userInteractionEnabled = NO;
        [self addSubview:view];
    }
    [self updateMaterialColors];
    [self syncRenderedStateImmediately];
    [self updateVisuals];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) { [self stopDisplayLink]; }
    [self updateVisuals];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    for (UIView *subview in self.subviews) {
        if (subview != self.trackView && subview != self.contractedThumbView && subview != self.glassThumbView) { subview.alpha = 0.0; }
    }
    [self updateMaterialColors];
    [self updateVisuals];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (![self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) return;
    [self updateMaterialColors];
    [self updateVisuals];
}
- (void)setOn:(BOOL)on animated:(BOOL)animated {
    [super setOn:on animated:animated];
    self.targetProgress = on ? 1.0 : 0.0;
    [self setFillVisible:on animated:animated];
    if (animated && !self.pressed && !self.isDragging && !self.pendingTapAutoContract) {
        self.pendingTapAutoContract = YES;
        self.targetExpansion = 1.0;
        [self scheduleAutoContract];
    }
    if (animated) [self startDisplayLinkIfNeeded];
    else [self syncRenderedStateImmediately];
    [self updateVisuals];
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    self.tapMotionStart = 0;
    self.tapMotionFromDrag = NO;
    self.pressed = YES;
    self.dragMoved = NO;
    self.isDragging = NO;
    self.didToggleDuringDrag = NO;
    self.wasOnWhenDragStarted = self.isOn;
    self.touchBeganTime = CACurrentMediaTime();
    self.dragStartLocation = [touch locationInView:self].x;
    self.dragStartThumbCenterX = [self resolvedThumbCenterX];
    BOOL touchingThumb = CGRectContainsPoint(self.contractedThumbView.bounds, [touch locationInView:self.contractedThumbView]);
    self.targetExpansion = touchingThumb ? 1.0 : 0.0;
    if (touchingThumb) [self startDisplayLinkIfNeeded];
    [self.feedbackGenerator prepare];
    [self updateVisuals];
    return YES;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    if (!touch) return NO;
    if (!self.isDragging && CACurrentMediaTime() - self.touchBeganTime >= 0.15) {
        self.isDragging = YES;
        self.targetExpansion = 1.0;
        [self startDisplayLinkIfNeeded];
    }
    CGFloat translation = [touch locationInView:self].x - self.dragStartLocation;
    CGFloat clampedCenterX = [self rubberBandedThumbCenterXForValue:self.dragStartThumbCenterX + translation];
    CGFloat progress = [self progressForThumbCenterX:clampedCenterX];
    if (fabs(progress - self.targetProgress) > 0.015 || fabs(translation) > 2.0) { self.dragMoved = YES; }
    self.targetProgress = self.renderedProgress = progress;
    self.progressVelocity = 0.0;
    [self checkForEdgeToggleAtCenterX:clampedCenterX];
    [self updateVisuals];
    return YES;
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL inside = touch && CGRectContainsPoint(CGRectInset(self.bounds, -10.0, -10.0), [touch locationInView:self]);
    if (touch) {
        CGFloat translation = [touch locationInView:self].x - self.dragStartLocation;
        self.dragMoved |= fabs(translation) > 2.0;
        if (self.dragMoved) { self.targetProgress = [self progressForThumbCenterX:self.dragStartThumbCenterX + translation]; }
    }
    self.pressed = NO;
    self.pendingTapAutoContract = NO;
    BOOL tapped = inside && CACurrentMediaTime() - self.touchBeganTime < 0.15 && !self.dragMoved && !self.didToggleDuringDrag;
    self.targetExpansion = tapped ? 1.0 : 0.0;
    if (tapped) {
        [self moveToOn:!self.wasOnWhenDragStarted];
        self.pendingTapAutoContract = YES;
    } else {
        if (!inside) self.targetProgress = self.isOn ? 1.0 : 0.0;
        if (inside || self.didToggleDuringDrag || self.dragMoved || self.isDragging) [self finishDragInteraction];
        else [self setFillVisible:self.isOn animated:YES];
    }
    self.dragMoved = NO;
    self.isDragging = NO;
    [self startDisplayLinkIfNeeded];
    [self updateVisuals];
    if (self.pendingTapAutoContract) [self scheduleAutoContract];
}
- (void)settleImmediately {
    self.pressed = NO;
    self.dragMoved = NO;
    self.isDragging = NO;
    self.pendingTapAutoContract = NO;
    self.targetExpansion = 0.0;
    self.targetProgress = self.targetFillAlpha = self.isOn ? 1.0 : 0.0;
    [self syncRenderedStateImmediately];
    [self updateVisuals];
    [self stopDisplayLink];
}
- (void)cancelTrackingWithEvent:(UIEvent *)event {
    self.didToggleDuringDrag = NO;
    [self settleImmediately];
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -10.0, -10.0), point);
}
- (CGRect)trackFrame {
    CGSize size = self.intrinsicContentSize;
    return CGRectMake(floor((CGRectGetWidth(self.bounds) - size.width) * 0.5), floor((CGRectGetHeight(self.bounds) - size.height) * 0.5), size.width, size.height);
}
- (CGFloat)minimumThumbCenterX {
    return CGRectGetMinX([self trackFrame]) + 20.0;
}
- (CGFloat)maximumThumbCenterX {
    return CGRectGetMaxX([self trackFrame]) - 20.0;
}
- (CGFloat)resolvedThumbCenterX {
    return [self minimumThumbCenterX] + (([self maximumThumbCenterX] - [self minimumThumbCenterX]) * self.renderedProgress);
}
- (CGFloat)progressForThumbCenterX:(CGFloat)centerX {
    CGFloat minX = [self minimumThumbCenterX];
    return (centerX - minX) / ([self maximumThumbCenterX] - minX);
}
- (CGFloat)rubberBandedThumbCenterXForValue:(CGFloat)value {
    CGFloat minValue = [self minimumThumbCenterX];
    CGFloat maxValue = [self maximumThumbCenterX];
    if (value < minValue) { return minValue - sqrt(minValue - value); }
    if (value > maxValue) { return maxValue + sqrt(value - maxValue); }
    return value;
}
- (void)moveToOn:(BOOL)on {
    BOOL changed = on != self.isOn;
    if (changed) {
        [self.feedbackGenerator impactOccurred];
        [super setOn:on animated:NO];
    }
    self.targetProgress = on ? 1.0 : 0.0;
    [self setFillVisible:on animated:YES];
    if (changed) [self sendActionsForControlEvents:UIControlEventValueChanged];
}
- (void)checkForEdgeToggleAtCenterX:(CGFloat)centerX {
    BOOL atOppositeEdge = self.isOn ? centerX <= [self minimumThumbCenterX] + 5.0 : centerX >= [self maximumThumbCenterX] - 5.0;
    if (!atOppositeEdge) return;
    self.didToggleDuringDrag = YES;
    [self moveToOn:!self.isOn];
}
- (void)finishDragInteraction {
    BOOL newOn = self.didToggleDuringDrag ? self.targetProgress >= 0.5 : !self.wasOnWhenDragStarted;
    if (!self.didToggleDuringDrag && newOn != self.isOn) self.tapMotionFromDrag = self.pendingTapAutoContract = YES;
    [self moveToOn:newOn];
}
- (void)syncRenderedStateImmediately {
    self.renderedProgress = self.targetProgress;
    self.renderedExpansion = self.targetExpansion;
    self.renderedFillAlpha = self.targetFillAlpha;
    self.fillAnimating = NO;
}
- (void)setFillVisible:(BOOL)visible animated:(BOOL)animated {
    CGFloat nextTarget = visible ? 1.0 : 0.0;
    if (fabs(self.targetFillAlpha - nextTarget) < 0.001 && (!animated || !self.fillAnimating)) return;
    self.targetFillAlpha = nextTarget;
    if (animated) {
        self.fillAnimationStartAlpha = self.renderedFillAlpha;
        self.fillAnimationStartTime = CACurrentMediaTime();
        self.fillAnimating = YES;
        [self startDisplayLinkIfNeeded];
    } else {
        self.renderedFillAlpha = nextTarget;
        self.fillAnimating = NO;
    }
}
- (void)startDisplayLinkIfNeeded {
    if (self.displayLink || !self.window) return;
    self.lastDisplayLinkTimestamp = 0.0;
    self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(handleDisplayLink:)];
    [self.displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}
- (void)stopDisplayLink {
    [self.displayLink invalidate];
    self.displayLink = nil;
    self.lastDisplayLinkTimestamp = 0.0;
}
- (void)handleDisplayLink:(CADisplayLink *)link {
    if (LGSwitchAncestorIsScrolling(self)) {
        [self settleImmediately];
        return;
    }
    CFTimeInterval dt = self.lastDisplayLinkTimestamp > 0.0 ? (link.timestamp - self.lastDisplayLinkTimestamp) : (1.0 / 60.0);
    self.lastDisplayLinkTimestamp = link.timestamp;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    if (reduceMotion) {
        self.renderedProgress = self.targetProgress;
        self.renderedExpansion = self.targetExpansion;
        self.progressVelocity = 0.0;
        self.expansionVelocity = 0.0;
    } else {
        self.renderedProgress = LGLiquidSpringStep(self.renderedProgress, self.targetProgress, &_progressVelocity, 0.4, 1.0, dt);
        self.renderedExpansion = LGLensSpringStep(self.renderedExpansion, self.targetExpansion, &_expansionVelocity, dt);
    }
    if (self.tapMotionStart > 0 && !reduceMotion) {
        CFTimeInterval elapsed = CACurrentMediaTime() - self.tapMotionStart;
        CGFloat expansion, position;
        LGSwitchCapturedTap(elapsed, &expansion, &position);
        if (self.tapMotionFromDrag) {
            CGFloat t = fmax(0.0, fmin(elapsed / .35, 1.0));
            CGFloat remaining = 1.0 - t;
            expansion = self.tapMotionStartExpansion * remaining * remaining * remaining;
        }
        self.renderedExpansion = expansion;
        CGFloat destination = self.tapMotionOn ? 1.0 : 0.0;
        self.renderedProgress = self.tapMotionStartProgress + (destination - self.tapMotionStartProgress) * position;
        self.expansionVelocity = self.progressVelocity = 0;
        if (elapsed >= .9) self.tapMotionStart = 0;
    }
    if (self.fillAnimating) {
        CFTimeInterval elapsed = CACurrentMediaTime() - self.fillAnimationStartTime;
        CGFloat t = fmax(0.0, fmin(elapsed / 0.1, 1.0));
        CGFloat eased = t * t * (3.0 - (2.0 * t));
        self.renderedFillAlpha = self.fillAnimationStartAlpha + ((self.targetFillAlpha - self.fillAnimationStartAlpha) * eased);
        if (t >= 1.0) {
            self.renderedFillAlpha = self.targetFillAlpha;
            self.fillAnimating = NO;
        }
    }
    CGFloat motionCenter = [self resolvedThumbCenterX];
    CGFloat motionVelocity = self.hasMotionCenter && dt > 0 ? (motionCenter - self.previousMotionCenter) / dt : 0;
    self.previousMotionCenter = motionCenter;
    self.hasMotionCenter = YES;
    if (fabs(motionVelocity) > 1) self.dragMotionDirection = motionVelocity < 0 ? -1 : 1;
    if (reduceMotion) {
        self.dragDeformation = self.dragDeformationVelocity = 0;
    } else {
        CGFloat target = self.pressed || self.tapMotionFromDrag ? MIN(.074, fabs(motionVelocity) / 1800.0) : 0;
        self.dragDeformation = LGLiquidSpringStep(self.dragDeformation, target, &_dragDeformationVelocity, .35, .25, dt);
    }
    [self updateVisuals];
    BOOL settledDeformation = fabs(self.dragDeformation) < .0005 && fabs(self.dragDeformationVelocity) < .005;
    BOOL settledProgress = fabs(self.targetProgress - self.renderedProgress) < 0.002 && fabs(self.progressVelocity) < 0.01;
    BOOL settledExpansion = fabs(self.targetExpansion - self.renderedExpansion) < 0.005 && fabs(self.expansionVelocity) < 0.01;
    if (!self.pressed && !self.pendingTapAutoContract && self.tapMotionStart == 0 && settledDeformation && settledProgress && settledExpansion && !self.fillAnimating) {
        self.renderedProgress = self.targetProgress;
        self.renderedExpansion = self.targetExpansion;
        self.progressVelocity = 0.0;
        self.expansionVelocity = 0.0;
        [self stopDisplayLink];
    }
}
- (void)updateMaterialColors {
    BOOL dark = LGTraitsAreDark(self.traitCollection);
    LGSetPlainBackground(self.trackView, [UIColor colorWithWhite:dark ? 1.0 : 0.20 alpha:dark ? 0.18 : 0.10]);
    LGSetPlainBackground(self.fillView, [LGLiquidAccentColor(self, self.onTintColor, UIColor.systemGreenColor) colorWithAlphaComponent:dark ? 0.78 : 0.92]);
    LGStyleLiquidThumbs(self.contractedThumbView, self.glassThumbView, dark);
}
- (void)updateVisuals {
    CGRect trackFrame = [self trackFrame];
    self.trackView.frame = trackFrame;
    self.fillView.frame = self.trackView.bounds;
    self.trackView.layer.cornerRadius = self.fillView.layer.cornerRadius = CGRectGetHeight(trackFrame) * 0.5;
    self.fillView.alpha = self.renderedFillAlpha;
    CGSize rest = kLGSwitchRestThumbSize, active = kLGSwitchExpandedThumbSize;
    CGSize size = CGSizeMake(rest.width + (active.width - rest.width) * self.renderedExpansion,
                             rest.height + (active.height - rest.height) * self.renderedExpansion);
    CGFloat expansion = fmax(0.0, fmin(self.renderedExpansion, 1.0));
    BOOL contracting = !self.pressed && (self.targetExpansion == 0 || (self.tapMotionStart > 0 && CACurrentMediaTime() - self.tapMotionStart > .2));
    CGFloat deformation = MAX(-.0553, MIN(.0739, self.dragDeformation));
    CGFloat lag = MAX(-2.303, MIN(2.303, -deformation * 30.0 * self.dragMotionDirection));

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (self.window && !self.hidden && self.alpha > 0.01 && expansion > 0.001) {
        CGFloat zoom = LG_SWITCH_ZOOM_MIN + (LG_SWITCH_ZOOM_MAX - LG_SWITCH_ZOOM_MIN) * expansion;
        LGLensRectWrite(LGLensRectSlotPrefsSwitchZoom, YES, 0, 0, zoom, .01 + (contracting ? 1.0 - expansion : 0));
    }
    UIView *thumbs[] = { self.glassThumbView, self.contractedThumbView };
    for (NSUInteger i = 0; i < 2; i++) {
        UIView *thumb = thumbs[i];
        thumb.hidden = NO;
        thumb.layer.cornerRadius = size.height * 0.5;
        thumb.bounds = (CGRect){CGPointZero, size};
        thumb.center = CGPointMake([self resolvedThumbCenterX], CGRectGetMidY(trackFrame));
        thumb.transform = CGAffineTransformMake(1 + deformation, 0, 0, 1 - 1.04 * deformation, lag, 0);
    }
    if (!self.contractionBlurFilter) { self.contractionBlurFilter = ((id(*)(id, SEL, NSString *))objc_msgSend)(NSClassFromString(@"CAFilter"), NSSelectorFromString(@"filterWithType:"), @"gaussianBlur"); }
    CGFloat blurRadius = contracting ? 20.0 * (1.0 - expansion) : 0;
    [self.contractionBlurFilter setValue:@(blurRadius) forKey:@"inputRadius"];
    self.glassThumbView.layer.filters = blurRadius > .01 && self.contractionBlurFilter ? @[ self.contractionBlurFilter ] : nil;
    self.glassThumbView.alpha = expansion;
    self.contractedThumbView.alpha = 1.0 - expansion;
    [self.glassThumbView syncZoom];
    [self.glassThumbView moveToFront];
    [self bringSubviewToFront:self.contractedThumbView];
    [self.glassThumbView setNeedsLayout];
    [self.glassThumbView layoutIfNeeded];
    self.glassThumbView.hidden = expansion < 0.01;
    self.contractedThumbView.hidden = expansion > 0.99;
    [CATransaction commit];
}
@end
