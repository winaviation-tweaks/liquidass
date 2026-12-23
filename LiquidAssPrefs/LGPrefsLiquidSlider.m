#import "LGPrefs.h"
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
void *const kLGPrefsSliderSegmentedKey = (void *)&kLGPrefsSliderSegmentedKey;
void *const kLGPrefsSliderSegmentCountKey = (void *)&kLGPrefsSliderSegmentCountKey;
void *const kLGPrefsSliderSegmentCentersKey = (void *)&kLGPrefsSliderSegmentCentersKey;
void *const kLGPrefsSliderEndpointCentersKey = (void *)&kLGPrefsSliderEndpointCentersKey;
static const CGSize kLGSliderRestThumbSize = {37.0, 24.0};
static const CGSize kLGSliderExpandedThumbSize = {57.35, 37.2};
static const CGFloat kLGPrefsSliderEndpointTravel = 13.6;
static const CGFloat kLGPrefsSliderEndpointTrackWidth = 8.746;
static const CGFloat kLGPrefsSliderEndpointTrackShift = 9.227;
static const CGFloat kLGPrefsSliderEndpointTrackHeight = 2.0;
static CGFloat LGSliderEndpointRecovery(CFTimeInterval elapsed) {
    // approx from ios 26
    static const CGFloat times[] = {0, .05, .10, .15, .20, .30, .50, .65};
    static const CGFloat values[] = {1, .991, .957, .894, .794, .486, .057, 0};
    if (elapsed >= .65) return 0;
    for (NSUInteger i = 1; i < sizeof(times) / sizeof(times[0]); i++) {
        if (elapsed <= times[i]) {
            CGFloat t = MAX(0, (elapsed - times[i - 1]) / (times[i] - times[i - 1]));
            CGFloat duration = times[i] - times[i - 1];
            CGFloat startSlope = i == 1 ? 0 : (values[i] - values[i - 2]) / (times[i] - times[i - 2]);
            CGFloat endSlope = i + 1 == sizeof(times) / sizeof(times[0]) ? 0 : (values[i + 1] - values[i - 1]) / (times[i + 1] - times[i - 1]);
            CGFloat t2 = t * t, t3 = t2 * t;
            return MAX(0, MIN(1, (2 * t3 - 3 * t2 + 1) * values[i - 1] + (t3 - 2 * t2 + t) * duration * startSlope + (-2 * t3 + 3 * t2) * values[i] + (t3 - t2) * duration * endSlope));
        }
    }
    return 0;
}
static UIImage *LGTransparentThumbImage(CGSize size) {
    if (size.width <= 0 || size.height <= 0) return nil;
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}
static BOOL LGSliderUsesSegmentedMode(UISlider *slider) {
    return [objc_getAssociatedObject(slider, kLGPrefsSliderSegmentedKey) boolValue];
}
static NSInteger LGSliderSnapPointCount(UISlider *slider) {
    NSInteger segments = [objc_getAssociatedObject(slider, kLGPrefsSliderSegmentCountKey) integerValue];
    float range = slider.maximumValue - slider.minimumValue, rounded = roundf(range);
    if (segments <= 0 && fabsf(range - rounded) <= 0.001f && rounded >= 1.0f && rounded <= 24.0f) segments = (NSInteger)rounded;
    return segments > 0 ? segments + 1 : 0;
}
static CGFloat LGSliderThumbCenterXForValue(UISlider *slider, float value) {
    float range = slider.maximumValue - slider.minimumValue;
    BOOL hasRange = fabsf(range) > FLT_EPSILON;
    CGFloat progress = hasRange ? fmax(0.0, fmin(1.0, (value - slider.minimumValue) / range)) : 0.0;
    NSInteger snapPoints = LGSliderSnapPointCount(slider);
    NSArray<NSNumber *> *centers = objc_getAssociatedObject(slider, kLGPrefsSliderSegmentCentersKey);
    if (hasRange && snapPoints >= 2 && centers.count == (NSUInteger)snapPoints)
        return centers[(NSUInteger)lround(progress * (snapPoints - 1))].doubleValue;
    centers = objc_getAssociatedObject(slider, kLGPrefsSliderEndpointCentersKey);
    if (hasRange && centers.count == 2)
        return centers[0].doubleValue + (centers[1].doubleValue - centers[0].doubleValue) * progress;
    CGRect track = [slider trackRectForBounds:slider.bounds];
    CGFloat thumbWidth = kLGSliderRestThumbSize.width;
    if (LGViewIsRTL(slider)) progress = 1.0 - progress;
    return CGRectGetMinX(track) + thumbWidth * 0.5 + (CGRectGetWidth(track) - thumbWidth) * progress;
}
static float LGSliderNearestSegmentValueForCenterX(UISlider *slider, CGFloat centerX) {
    NSInteger snapPoints = LGSliderSnapPointCount(slider);
    float range = slider.maximumValue - slider.minimumValue, bestValue = snapPoints < 2 ? slider.value : slider.minimumValue;
    CGFloat bestDistance = CGFLOAT_MAX;
    for (NSInteger index = 0; snapPoints >= 2 && index < snapPoints; index++) {
        float value = slider.minimumValue + ((float)index / (float)(snapPoints - 1)) * range;
        CGFloat distance = fabs(LGSliderThumbCenterXForValue(slider, value) - centerX);
        if (distance >= bestDistance) continue;
        bestDistance = distance;
        bestValue = value;
    }
    return bestValue;
}
UIColor *LGLiquidAccentColor(UIView *control, UIColor *tint, UIColor *fallback) {
    UIColor *candidates[] = { tint, control.window.tintColor, control.superview.tintColor, control.tintColor };
    for (NSUInteger i = 0; i < 4; i++)
        if (candidates[i] && candidates[i] != UIColor.clearColor && !LGColorLooksTooDarkForAccent(candidates[i])) return candidates[i];
    return fallback;
}
void LGSetPlainBackground(UIView *view, UIColor *color) {
    if (LGOSMajorVersion() == 13) view.layer.backgroundColor = color.CGColor;
    else view.backgroundColor = color;
}
static void LGSetThumbShadow(CALayer *layer, float opacity, CGFloat radius, CGFloat offsetY) {
    layer.shadowColor = UIColor.blackColor.CGColor;
    layer.shadowOpacity = opacity;
    layer.shadowRadius = radius;
    layer.shadowOffset = CGSizeMake(0.0, offsetY);
}
void LGStyleLiquidThumbs(UIView *thumb, UIView *glass, BOOL dark) {
    LGSetPlainBackground(thumb, UIColor.whiteColor);
    LGSetThumbShadow(thumb.layer, 0.12, 5.0, 0.0);
    LGSetThumbShadow(glass.layer, dark ? 0.12 : 0.08, dark ? 7.0 : 4.0, dark ? 2.0 : 1.0);
}
@interface LGPrefsLiquidSlider ()
@property(nonatomic, strong) LGSelectionLensView *glassThumbView;
@property(nonatomic, strong) UIVisualEffectView *contractionBlurView;
@property(nonatomic, strong) UIView *trackBackgroundView;
@property(nonatomic, strong) UIView *magneticFillView;
@property(nonatomic, strong) UIColor *liquidAccentColor;
@property(nonatomic, strong) UIColor *liquidTrackColor;
@property(nonatomic, strong) UIView *contractedThumbView;
@property(nonatomic, strong) UIImpactFeedbackGenerator *lightFeedbackGenerator;
@property(nonatomic, strong) UIImpactFeedbackGenerator *mediumFeedbackGenerator;
@property(nonatomic, assign) BOOL trackingActive;
@property(nonatomic, assign) CGFloat presentedThumbCenterX;
@property(nonatomic, assign) CGFloat logicalThumbCenterX;
@property(nonatomic, assign) BOOL didTriggerMinHaptic;
@property(nonatomic, assign) BOOL didTriggerMaxHaptic;
@property(nonatomic, assign) CFTimeInterval touchBeganTime;
@property(nonatomic, assign) CFTimeInterval quickTapContractTime;
@property(nonatomic, assign) BOOL quickTapContractPending;
@property(nonatomic, assign) CGFloat renderedThumbCenterX;
@property(nonatomic, assign) CGFloat renderedExpansion;
@property(nonatomic, assign) CGFloat targetExpansion;
@property(nonatomic, assign) CGFloat expansionVelocity;
@property(nonatomic, assign) CGFloat centerVelocity;
@property(nonatomic) CFTimeInterval contractionStart;
@property(nonatomic) CGFloat contractionStartExpansion;
@property(nonatomic) CGFloat incomingTouchVelocity;
@property(nonatomic) BOOL inertialEndpointRelease;
@property(nonatomic) CFTimeInterval impactCaptureStart;
@property(nonatomic) CGFloat impactCaptureDirection;
@property(nonatomic) CGFloat impactCaptureStrength;
@property(nonatomic) CGFloat impactCaptureInitialDeformation;
@property(nonatomic) CGFloat pendingImpactVelocity;
@property(nonatomic) CGFloat previousTouchX;
@property(nonatomic) CFTimeInterval previousTouchTime;
@property(nonatomic) CGFloat lensDeformation;
@property(nonatomic) CGFloat lensDeformationVelocity;
@property(nonatomic) CGFloat lensTranslation;
@property(nonatomic) CGFloat lensTranslationVelocity;
@property(nonatomic) CGFloat endpointTouchOffset;
@property(nonatomic) CGFloat endpointReleaseOffset;
@property(nonatomic) CFTimeInterval endpointReleaseTime;
@property(nonatomic, strong) CADisplayLink *thumbDisplayLink;
@property(nonatomic, assign) CFTimeInterval lastDisplayLinkTimestamp;
@end
@implementation LGPrefsLiquidSlider
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) [self commonInit];
    return self;
}
- (void)dealloc {
    [self stopThumbDisplayLink];
}
- (void)commonInit {
    self.clipsToBounds = NO;
    UIImage *clearImage = LGTransparentThumbImage(kLGSliderRestThumbSize);
    [self setThumbImage:clearImage forState:UIControlStateNormal];
    [self setThumbImage:clearImage forState:UIControlStateHighlighted];
    [self enforceCustomTrackOnly];
    self.thumbTintColor = UIColor.clearColor;
    self.lightFeedbackGenerator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    self.mediumFeedbackGenerator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    self.trackBackgroundView = [UIView new];
    self.magneticFillView = [UIView new];
    self.magneticFillView.clipsToBounds = YES;
    self.trackBackgroundView.layer.cornerCurve = self.magneticFillView.layer.cornerCurve = kCACornerCurveContinuous;
    self.glassThumbView = [[LGSelectionLensView alloc] initWithFrame:CGRectZero groupName:nil filterType:LGFilterTypeForHostPrefix(@"PrefsSlider")];
    self.contractionBlurView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleProminent]];
    self.contractionBlurView.clipsToBounds = YES;
    [self.glassThumbView addSubview:self.contractionBlurView];
    self.contractedThumbView = [UIView new];
    for (UIView *view in @[self.trackBackgroundView, self.magneticFillView, self.glassThumbView, self.contractedThumbView]) {
        view.userInteractionEnabled = NO;
        [self addSubview:view];
    }
    [self updateThumbMaterialColors];
}
- (void)enforceCustomTrackOnly {
    UIImage *transparentTrack = [LGTransparentThumbImage(CGSizeMake(2.0, 2.0)) resizableImageWithCapInsets:UIEdgeInsetsZero resizingMode:UIImageResizingModeStretch];
    [self setMinimumTrackImage:transparentTrack forState:UIControlStateNormal];
    [self setMinimumTrackImage:transparentTrack forState:UIControlStateHighlighted];
    [self setMaximumTrackImage:transparentTrack forState:UIControlStateNormal];
    [self setMaximumTrackImage:transparentTrack forState:UIControlStateHighlighted];
    [super setMinimumTrackTintColor:UIColor.clearColor];
    [super setMaximumTrackTintColor:UIColor.clearColor];
}
- (void)setMinimumTrackTintColor:(UIColor *)color {
    if (color && color != UIColor.clearColor) self.liquidAccentColor = color;
    [super setMinimumTrackTintColor:UIColor.clearColor];
    [self enforceCustomTrackOnly];
    [self updateThumbMaterialColors];
}
- (void)setMaximumTrackTintColor:(UIColor *)color {
    if (color && color != UIColor.clearColor) self.liquidTrackColor = color;
    [super setMaximumTrackTintColor:UIColor.clearColor];
    [self enforceCustomTrackOnly];
    [self updateThumbMaterialColors];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) [self stopThumbDisplayLink];
    [self syncRenderedThumbStateImmediately];
    [self updateThumbFrame];
}
- (CGRect)trackRectForBounds:(CGRect)bounds {
    CGRect track = [super trackRectForBounds:bounds];
    track.origin.y = CGRectGetMidY(bounds) - 3.0;
    track.size.height = 6.0;
    return track;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [self updateThumbMaterialColors];
    [self updateThumbFrame];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (![self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) return;
    [self updateThumbMaterialColors];
    [self updateThumbFrame];
}
- (void)setValue:(float)value {
    [super setValue:value];
    [self updateThumbFrame];
}
- (void)setValue:(float)value animated:(BOOL)animated {
    [super setValue:value animated:animated];
    [self updateThumbFrame];
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL began = [super beginTrackingWithTouch:touch withEvent:event];
    if (!began) return NO;
    self.presentedThumbCenterX = self.logicalThumbCenterX = [self resolvedThumbCenterX];
    self.trackingActive = YES;
    self.touchBeganTime = CACurrentMediaTime();
    self.endpointTouchOffset = [touch locationInView:self].x - self.presentedThumbCenterX;
    self.endpointReleaseTime = 0;
    self.inertialEndpointRelease = NO;
    self.impactCaptureStart = 0;
    self.incomingTouchVelocity = 0;
    self.contractionStart = 0;
    self.pendingImpactVelocity = 0;
    self.previousTouchX = [touch locationInView:self].x;
    self.previousTouchTime = touch.timestamp;
    self.quickTapContractPending = NO;
    self.didTriggerMinHaptic = NO;
    self.didTriggerMaxHaptic = NO;
    [self.lightFeedbackGenerator prepare];
    [self.mediumFeedbackGenerator prepare];
    [self setThumbExpanded:YES];
    return YES;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL continued = [super continueTrackingWithTouch:touch withEvent:event];
    [self updateMotionForTouch:touch];
    return continued;
}
- (void)updateMotionForTouch:(UITouch *)touch {
    CGFloat touchX = [touch locationInView:self].x;
    CGFloat left = [self leftThumbCenterX], right = [self rightThumbCenterX];
    BOOL hitLeft = self.previousTouchX > left && touchX <= left;
    BOOL hitRight = self.previousTouchX < right && touchX >= right;
    CFTimeInterval elapsed = touch.timestamp - self.previousTouchTime;
    if ((hitLeft || hitRight) && elapsed > 0 && !UIAccessibilityIsReduceMotionEnabled())
        self.pendingImpactVelocity = (hitLeft ? -1.0 : 1.0) * MIN(1.0, fabs(touchX - self.previousTouchX) / elapsed / 1200.0);
    if (elapsed > 0 && fabs(touchX - self.previousTouchX) > .1) self.incomingTouchVelocity = (touchX - self.previousTouchX) / elapsed;
    self.previousTouchX = touchX;
    self.previousTouchTime = touch.timestamp;
    [self updatePresentedThumbForTouchX:touchX];
    [self updateEdgeHapticsForTouchX:touchX];
    [self updateThumbFrame];
}
- (void)releaseThumb {
    CGFloat centerX = self.renderedThumbCenterX;
    BOOL pastEnd = centerX < [self leftThumbCenterX] || centerX > [self rightThumbCenterX];
    self.endpointReleaseOffset = centerX - LGSliderThumbCenterXForValue(self, self.value);
    self.endpointReleaseTime = pastEnd ? CACurrentMediaTime() : 0;
    self.trackingActive = NO;
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    if (touch) [self updateMotionForTouch:touch];
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    CGFloat velocity = self.incomingTouchVelocity, flick = MIN(1.0, fabs(velocity) / 1200.0);
    if (!reduceMotion && flick > .15) {
        self.lensDeformationVelocity += 6.5 * flick;
        self.lensTranslationVelocity -= 155.0 * flick * (velocity < 0 ? -1 : 1);
    }
    [super endTrackingWithTouch:touch withEvent:event];
    BOOL quickTap = touch && CACurrentMediaTime() - self.touchBeganTime < 0.15;
    if (quickTap) [self updatePresentedThumbForTouchX:[touch locationInView:self].x];
    if (LGSliderUsesSegmentedMode(self)) {
        [super setValue:LGSliderNearestSegmentValueForCenterX(self, self.logicalThumbCenterX) animated:NO];
        [self sendActionsForControlEvents:UIControlEventValueChanged];
    }
    quickTap = quickTap && !reduceMotion;
    [self releaseThumb];
    BOOL towardsLeft = self.value <= self.minimumValue && velocity < -300;
    BOOL towardsRight = self.value >= self.maximumValue && velocity > 300;
    self.inertialEndpointRelease = !reduceMotion && (towardsLeft || towardsRight);
    if (self.inertialEndpointRelease) {
        self.centerVelocity = MAX(-2500, MIN(2500, velocity));
        self.endpointReleaseTime = 0;
        if (self.pendingImpactVelocity == 0 && self.renderedThumbCenterX > [self leftThumbCenterX] && self.renderedThumbCenterX < [self rightThumbCenterX])
            self.pendingImpactVelocity = towardsLeft ? -flick : flick;
    }
    self.contractionStart = CACurrentMediaTime();
    self.contractionStartExpansion = self.renderedExpansion;
    self.quickTapContractPending = quickTap;
    self.quickTapContractTime = self.touchBeganTime + 0.20;
    [self setThumbExpanded:quickTap];
}
- (void)cancelTrackingWithEvent:(UIEvent *)event {
    [super cancelTrackingWithEvent:event];
    [self releaseThumb];
    self.quickTapContractPending = NO;
    [self setThumbExpanded:NO];
}
- (CGFloat)minimumThumbCenterX {
    return LGSliderThumbCenterXForValue(self, self.minimumValue);
}
- (CGFloat)maximumThumbCenterX {
    return LGSliderThumbCenterXForValue(self, self.maximumValue);
}
- (CGFloat)leftThumbCenterX {
    return fmin([self minimumThumbCenterX], [self maximumThumbCenterX]);
}
- (CGFloat)rightThumbCenterX {
    return fmax([self minimumThumbCenterX], [self maximumThumbCenterX]);
}
- (CGFloat)resolvedThumbCenterX {
    return self.trackingActive ? self.presentedThumbCenterX : LGSliderThumbCenterXForValue(self, self.value);
}
- (CGFloat)rubberBandedCenterXForTouchX:(CGFloat)touchX {
    CGFloat minX = [self leftThumbCenterX], maxX = [self rightThumbCenterX];
    CGFloat overshoot = touchX < minX ? minX - touchX : (touchX > maxX ? touchX - maxX : 0.0);
    CGFloat deadzone = MAX(0, 28.0 + (touchX < minX ? self.endpointTouchOffset : -self.endpointTouchOffset));
    CGFloat pull = MAX(0, overshoot - deadzone);
    CGFloat displacement = kLGPrefsSliderEndpointTravel * pull / (pull + 21.0);
    if (touchX < minX) return minX - displacement;
    if (touchX > maxX) return maxX + displacement;
    return touchX;
}
- (void)updatePresentedThumbForTouchX:(CGFloat)touchX {
    CGFloat minX = [self leftThumbCenterX], maxX = [self rightThumbCenterX];
    CGFloat clampedX = fmax(minX, fmin(touchX, maxX));
    self.logicalThumbCenterX = clampedX;
    self.presentedThumbCenterX = [self rubberBandedCenterXForTouchX:touchX];
    CGFloat startX = [self minimumThumbCenterX], travel = [self maximumThumbCenterX] - startX;
    if (fabs(travel) <= FLT_EPSILON) return;
    float progress = fmax(0.0, fmin(1.0, (clampedX - startX) / travel));
    float newValue = self.minimumValue + progress * (self.maximumValue - self.minimumValue);
    if (fabs(self.value - newValue) <= 0.0001f) return;
    [super setValue:newValue animated:NO];
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}
- (void)updateEdgeHapticsForTouchX:(CGFloat)touchX {
    CGFloat minX = [self leftThumbCenterX], maxX = [self rightThumbCenterX];
    BOOL minIsLeft = [self minimumThumbCenterX] <= minX + 0.1;
    BOOL atLeft = touchX <= minX + 2.0;
    if (atLeft || touchX >= maxX - 2.0) {
        BOOL atMinimum = atLeft == minIsLeft;
        if (atMinimum ? self.didTriggerMinHaptic : self.didTriggerMaxHaptic) return;
        self.didTriggerMinHaptic = atMinimum;
        self.didTriggerMaxHaptic = !atMinimum;
        [atMinimum ? self.lightFeedbackGenerator : self.mediumFeedbackGenerator impactOccurred];
    } else if (touchX > minX + 4.0 && touchX < maxX - 4.0) {
        self.didTriggerMinHaptic = self.didTriggerMaxHaptic = NO;
    }
}
- (void)updateThumbMaterialColors {
    BOOL dark = LGTraitsAreDark(self.traitCollection);
    LGStyleLiquidThumbs(self.contractedThumbView, self.glassThumbView, dark);
    LGSetPlainBackground(self.magneticFillView, self.liquidAccentColor ?: LGLiquidAccentColor(self, self.minimumTrackTintColor, UIColor.systemBlueColor));
    LGSetPlainBackground(self.trackBackgroundView, self.liquidTrackColor ?: [UIColor colorWithWhite:dark ? 1.0 : 0.0 alpha:dark ? 0.24 : 0.20]);
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -18.0, -14.0), point);
}
- (void)startThumbDisplayLinkIfNeeded {
    if (self.thumbDisplayLink || !self.window) return;
    self.lastDisplayLinkTimestamp = 0.0;
    self.thumbDisplayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(handleThumbDisplayLink:)];
    [self.thumbDisplayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}
- (void)stopThumbDisplayLink {
    [self.thumbDisplayLink invalidate];
    self.thumbDisplayLink = nil;
    self.lastDisplayLinkTimestamp = 0.0;
}
- (void)syncRenderedThumbStateImmediately {
    self.renderedThumbCenterX = [self resolvedThumbCenterX];
    self.renderedExpansion = self.targetExpansion;
}
- (void)handleThumbDisplayLink:(CADisplayLink *)link {
    CFTimeInterval dt = self.lastDisplayLinkTimestamp > 0.0 ? (link.timestamp - self.lastDisplayLinkTimestamp) : (1.0 / 60.0);
    self.lastDisplayLinkTimestamp = link.timestamp;
    CGFloat previousCenterX = self.renderedThumbCenterX;
    CGFloat targetCenterX = [self resolvedThumbCenterX];
    CFTimeInterval now = CACurrentMediaTime();
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    if (self.quickTapContractPending && now >= self.quickTapContractTime) {
        self.quickTapContractPending = NO;
        self.contractionStart = now;
        self.contractionStartExpansion = self.renderedExpansion;
        self.targetExpansion = 0.0;
    }
    CGFloat targetExpansion = self.targetExpansion;
    if (self.trackingActive && now - self.touchBeganTime < 0.01) targetExpansion = 0.0;
    if (reduceMotion) {
        self.endpointReleaseTime = 0;
        self.renderedThumbCenterX = targetCenterX;
        self.renderedExpansion = targetExpansion;
        self.centerVelocity = 0.0;
        self.expansionVelocity = 0.0;
    } else {
        self.renderedThumbCenterX = LGLiquidSpringStep(self.renderedThumbCenterX, targetCenterX, &_centerVelocity, self.trackingActive ? 0.16 : 0.28, 0.86, dt);
        if (self.inertialEndpointRelease) {
            CGFloat left = [self leftThumbCenterX] - kLGPrefsSliderEndpointTravel;
            CGFloat right = [self rightThumbCenterX] + kLGPrefsSliderEndpointTravel;
            if (self.renderedThumbCenterX < left || self.renderedThumbCenterX > right) {
                self.renderedThumbCenterX = MAX(left, MIN(right, self.renderedThumbCenterX));
                self.centerVelocity *= -0.2;
            }
        }
        if (!self.trackingActive && self.endpointReleaseTime > 0) {
            CGFloat recovery = LGSliderEndpointRecovery(now - self.endpointReleaseTime);
            self.renderedThumbCenterX = targetCenterX + self.endpointReleaseOffset * recovery;
            self.centerVelocity = dt > 0 ? (self.renderedThumbCenterX - previousCenterX) / dt : 0;
            if (recovery == 0) self.endpointReleaseTime = 0;
        }
        self.renderedExpansion = LGLensSpringStep(self.renderedExpansion, targetExpansion, &_expansionVelocity, dt);
        if (!self.trackingActive && !self.quickTapContractPending && self.contractionStart > 0) {
            static const CGFloat times[] = {0, .05, .1, .15, .2, .3, .5};
            static const CGFloat widths[] = {57.35, 54.6293, 48.8135, 43.3978, 39.5246, 36.2727, 37};
            CGFloat elapsed = now - self.contractionStart;
            CGFloat width = 37;
            for (NSUInteger i = 1; i < 7; i++) {
                if (elapsed <= times[i]) {
                    CGFloat t = MAX(0, (elapsed - times[i - 1]) / (times[i] - times[i - 1]));
                    width = widths[i - 1] + (widths[i] - widths[i - 1]) * t;
                    break;
                }
            }
            self.renderedExpansion = (width - 37.0) / 20.35 * self.contractionStartExpansion;
            self.expansionVelocity = 0;
            if (elapsed >= .5) self.contractionStart = 0;
        }
    }
    CGFloat leftImpact = [self leftThumbCenterX], rightImpact = [self rightThumbCenterX];
    if (self.pendingImpactVelocity != 0 && ((self.pendingImpactVelocity < 0 && self.renderedThumbCenterX <= leftImpact + 0.8) || (self.pendingImpactVelocity > 0 && self.renderedThumbCenterX >= rightImpact - 0.8))) {
        CGFloat impact = self.pendingImpactVelocity;
        self.pendingImpactVelocity = 0;
        if (!reduceMotion && !self.trackingActive) {
            self.impactCaptureStart = now;
            self.impactCaptureDirection = impact < 0 ? -1 : 1;
            self.impactCaptureStrength = MIN(1.0, fabs(impact));
            self.impactCaptureInitialDeformation = self.lensDeformation;
        }
        if (!reduceMotion) {
            CGFloat strength = self.inertialEndpointRelease ? MIN(1.5, MAX(fabs(impact), fabs(self.centerVelocity) / 1000.0)) : fabs(impact);
            self.lensDeformationVelocity = MIN(self.lensDeformationVelocity, 0) - 6.5 * strength;
            self.lensTranslationVelocity += copysign(155.0 * strength, impact);
        }
    }
    if (reduceMotion) {
        self.lensDeformation = self.lensDeformationVelocity = 0;
        self.lensTranslation = self.lensTranslationVelocity = 0;
    } else {
        BOOL atEndpoint = self.value <= self.minimumValue || self.value >= self.maximumValue;
        CGFloat motion = self.trackingActive && !atEndpoint ? self.centerVelocity : 0;
        CGFloat deformationTarget = MIN(0.14, fabs(motion) / 6000.0);
        CGFloat lensDelta = atEndpoint || !self.trackingActive ? dt * 0.55 : dt;
        self.lensDeformation = LGLensSpringStep(self.lensDeformation, deformationTarget, &_lensDeformationVelocity, lensDelta);
        self.lensTranslation = LGLensSpringStep(self.lensTranslation, MAX(-4.0, MIN(4.0, -motion / 400.0)), &_lensTranslationVelocity, lensDelta);
    }
    if (!self.trackingActive && self.impactCaptureStart > 0) {
        // apporx from jailbroken ios 26
        static const CGFloat samples[25][3] = {{-0.000000f, 0.046537f, -1.399602f}, {10.804034f, 0.079888f, -2.474690f}, {11.000000f, 0.067330f, -2.062008f}, {11.000000f, 0.031873f, -0.948812f}, {10.677905f, -0.024137f, 0.592262f},
                                               {9.688813f, -0.081833f, 1.808240f},  {8.734176f, -0.125121f, 2.509979f},  {7.755072f, -0.145395f, 2.738013f},  {6.000000f, -0.138669f, 2.506054f},  {5.143156f, -0.099229f, 1.914952f},
                                               {3.200676f, -0.058037f, 1.334250f},  {3.000000f, -0.027137f, 0.903668f},  {2.000000f, -0.001405f, 0.474282f},  {1.000000f, 0.014815f, 0.064073f},   {1.000000f, 0.021441f, -0.215585f},
                                               {0.183610f, 0.018367f, -0.372361f},  {0.000000f, 0.011533f, -0.416853f},  {0.000000f, 0.004732f, -0.391650f},  {0.000000f, -0.002530f, -0.350542f}, {0.000000f, -0.008004f, -0.304307f},
                                               {0.000000f, -0.011032f, -0.234297f}, {0.000000f, -0.010985f, -0.149449f}, {0.000000f, -0.009038f, -0.078268f}, {0.000000f, -0.006224f, -0.023429f}, {0.000000f, 0.000000f, 0.000000f}};
        CGFloat elapsed = now - self.impactCaptureStart;
        CGFloat frame = MIN(24.0, MAX(0, elapsed * 30.0));
        NSUInteger i = MIN((NSUInteger)frame, 23);
        CGFloat t = frame - i;
        CGFloat offset = samples[i][0] + (samples[i + 1][0] - samples[i][0]) * t;
        CGFloat stretch = samples[i][1] + (samples[i + 1][1] - samples[i][1]) * t;
        CGFloat translation = samples[i][2] + (samples[i + 1][2] - samples[i][2]) * t;
        CGFloat direction = self.impactCaptureDirection;
        CGFloat endpoint = direction < 0 ? leftImpact : rightImpact;
        self.renderedThumbCenterX = endpoint + offset * direction * self.impactCaptureStrength;
        self.lensDeformation = stretch * self.impactCaptureStrength + (self.impactCaptureInitialDeformation - samples[0][1] * self.impactCaptureStrength) * MAX(0, 1 - elapsed / .1);
        self.lensTranslation = translation * direction * self.impactCaptureStrength;
        self.centerVelocity = self.lensDeformationVelocity = self.lensTranslationVelocity = 0;
        if (elapsed >= .8) self.impactCaptureStart = 0;
    }
    [self updateThumbFrame];
    BOOL settledLens = fabs(self.lensDeformation) < .001 && fabs(self.lensDeformationVelocity) < .01 && fabs(self.lensTranslation) < .01 && fabs(self.lensTranslationVelocity) < .05;
    BOOL settledCenter = fabs(targetCenterX - self.renderedThumbCenterX) < 0.08;
    BOOL settledExpansion = fabs(targetExpansion - self.renderedExpansion) < 0.005;
    BOOL settledVelocities = fabs(self.centerVelocity) < 0.05 && fabs(self.expansionVelocity) < 0.01;
    if (!self.trackingActive && !self.quickTapContractPending && self.impactCaptureStart == 0 && (self.contractionStart == 0 || reduceMotion) && self.endpointReleaseTime == 0 && settledLens && settledCenter &&
        settledExpansion && settledVelocities) {
        self.renderedThumbCenterX = targetCenterX;
        self.renderedExpansion = targetExpansion;
        self.centerVelocity = 0.0;
        self.expansionVelocity = 0.0;
        [self stopThumbDisplayLink];
    }
}
- (void)setThumbExpanded:(BOOL)expanded {
    self.targetExpansion = expanded ? 1.0 : 0.0;
    [self startThumbDisplayLinkIfNeeded];
    [self updateThumbFrame];
}
- (void)updateThumbFrame {
    if (!self.trackingActive && !self.thumbDisplayLink) [self syncRenderedThumbStateImmediately];
    CGSize rest = kLGSliderRestThumbSize, active = kLGSliderExpandedThumbSize;
    CGSize size = CGSizeMake(rest.width + (active.width - rest.width) * self.renderedExpansion,
                             rest.height + (active.height - rest.height) * self.renderedExpansion);
    CGFloat radius = size.height * 0.5;
    self.glassThumbView.layer.cornerRadius = radius;
    self.glassThumbView.bounds = (CGRect){CGPointZero, size};
    self.glassThumbView.center = CGPointMake(self.renderedThumbCenterX, CGRectGetMidY(self.bounds));
    self.contractedThumbView.bounds = self.glassThumbView.bounds;
    self.contractedThumbView.center = self.glassThumbView.center;
    CGFloat expansion = MAX(0, MIN(1, self.renderedExpansion));
    self.contractionBlurView.frame = self.glassThumbView.bounds;
    self.contractionBlurView.layer.cornerRadius = radius;
    self.contractionBlurView.alpha = !self.trackingActive && !self.quickTapContractPending ? 1.0 - expansion : 0;
    self.glassThumbView.alpha = self.renderedExpansion;
    self.contractedThumbView.alpha = 1.0 - self.renderedExpansion;
    CGFloat deformation = MAX(-0.17, MIN(0.14, self.lensDeformation));
    CGAffineTransform liquidTransform = CGAffineTransformMake(1.0 + deformation, 0, 0, 1.0 - deformation, self.lensTranslation, 0);
    self.glassThumbView.transform = liquidTransform;
    self.contractedThumbView.transform = liquidTransform;
    self.contractedThumbView.layer.cornerRadius = radius;
    self.glassThumbView.hidden = self.renderedExpansion < 0.01;
    self.contractedThumbView.hidden = self.renderedExpansion > 0.99;
    [self updateMagneticFill];
    [self.glassThumbView syncZoom];
    [self.glassThumbView moveToFront];
    [self bringSubviewToFront:self.contractedThumbView];
}
- (void)updateMagneticFill {
    CGRect track = [self trackRectForBounds:self.bounds];
    if (CGRectIsEmpty(track) || LGSliderUsesSegmentedMode(self)) {
        self.trackBackgroundView.hidden = YES;
        self.magneticFillView.hidden = YES;
        return;
    }
    CGFloat trackWidth = CGRectGetWidth(track), minX = CGRectGetMinX(track), maxX = CGRectGetMaxX(track);
    CGFloat range = self.maximumValue - self.minimumValue;
    CGFloat progress = range > FLT_EPSILON ? (self.value - self.minimumValue) / range : 0.0;
    CGFloat presentedX = self.renderedThumbCenterX;
    // pretend min is on the left, flip back at the end
    BOOL isRTL = LGViewIsRTL(self);
    CGFloat (^flip)(CGFloat) = ^CGFloat(CGFloat x) { return isRTL ? minX + maxX - x : x; };
    CGFloat thumbX = flip(presentedX), startX = flip([self minimumThumbCenterX]), endX = flip([self maximumThumbCenterX]);
    CGFloat fillEnd = thumbX, snapZone = fmin(8.0, trackWidth * 0.05);
    if (progress <= 0.0001 || thumbX <= startX + 0.5) {
        fillEnd = minX;
    } else if (progress >= 0.9999 || thumbX >= endX - 0.5) {
        fillEnd = maxX;
    } else if (thumbX < startX + snapZone) {
        CGFloat t = fmax(0.0, fmin((thumbX - startX) / snapZone, 1.0));
        fillEnd = minX + (thumbX - minX) * t * t;
    } else if (thumbX > endX - snapZone) {
        CGFloat t = fmax(0.0, fmin((endX - thumbX) / snapZone, 1.0));
        fillEnd = maxX - (maxX - thumbX) * t * t;
    }
    CGFloat seamOverlap = fillEnd > minX + 0.01 ? 1.25 : 0.0;
    CGFloat fillWidth = fmax(0.0, fmin(fillEnd + seamOverlap, maxX) - minX);
    CGFloat fillX = isRTL ? maxX - fillWidth : minX;

    // stretch the track when pulled past the end
    CGFloat left = [self leftThumbCenterX], right = [self rightThumbCenterX];
    CGFloat overshoot = presentedX < left ? presentedX - left : (presentedX > right ? presentedX - right : 0.0);
    CGFloat pull = fmin(fabs(overshoot) / kLGPrefsSliderEndpointTravel, 1.0);
    CGFloat shift = copysign(kLGPrefsSliderEndpointTrackShift * pull, overshoot);
    CGFloat width = trackWidth + kLGPrefsSliderEndpointTrackWidth * pull;
    CGFloat height = CGRectGetHeight(track) + (kLGPrefsSliderEndpointTrackHeight - CGRectGetHeight(track)) * pull;
    CGRect frame = CGRectMake(CGRectGetMidX(track) - width * 0.5 + shift, CGRectGetMidY(track) - height * 0.5, width, height);
    CGFloat scale = width / MAX(trackWidth, 1.0);
    self.trackBackgroundView.hidden = NO;
    self.trackBackgroundView.frame = frame;
    self.magneticFillView.hidden = fillWidth < 0.5;
    self.magneticFillView.frame = CGRectMake(CGRectGetMinX(frame) + (fillX - minX) * scale, CGRectGetMinY(frame), fillWidth * scale, height);
    self.trackBackgroundView.layer.cornerRadius = self.magneticFillView.layer.cornerRadius = height * 0.5;
}
@end
