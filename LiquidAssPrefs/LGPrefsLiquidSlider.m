#import "LGPrefsLiquidSlider.h"
#import "../Shared/LGLiveBackdropView.h"
#import "../Shared/LGSharedSupport.h"
#import "../Shared/LGLiquidMotion.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

void * const kLGPrefsSliderSegmentedKey = (void *)&kLGPrefsSliderSegmentedKey;
void * const kLGPrefsSliderSegmentCountKey = (void *)&kLGPrefsSliderSegmentCountKey;
void * const kLGPrefsSliderSegmentCentersKey = (void *)&kLGPrefsSliderSegmentCentersKey;
void * const kLGPrefsSliderEndpointCentersKey = (void *)&kLGPrefsSliderEndpointCentersKey;

static const CGFloat kLGPrefsSliderContractedThumbWidth = 36.0;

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

static NSInteger LGSliderSegmentCount(UISlider *slider) {
    NSNumber *count = objc_getAssociatedObject(slider, kLGPrefsSliderSegmentCountKey);
    NSInteger segmentCount = MAX(0, count.integerValue);
    if (segmentCount > 0) return segmentCount;
    float range = slider.maximumValue - slider.minimumValue;
    float roundedRange = roundf(range);
    if (fabsf(range - roundedRange) <= 0.001f && roundedRange >= 1.0f && roundedRange <= 24.0f) {
        return (NSInteger)roundedRange;
    }
    return 0;
}

static NSInteger LGSliderSnapPointCount(UISlider *slider) {
    NSInteger segmentCount = LGSliderSegmentCount(slider);
    if (segmentCount <= 0) return 0;
    return segmentCount + 1;
}

static NSArray<NSNumber *> *LGSliderSegmentCenters(UISlider *slider) {
    id value = objc_getAssociatedObject(slider, kLGPrefsSliderSegmentCentersKey);
    return [value isKindOfClass:[NSArray class]] ? value : nil;
}

static NSArray<NSNumber *> *LGSliderEndpointCenters(UISlider *slider) {
    id value = objc_getAssociatedObject(slider, kLGPrefsSliderEndpointCentersKey);
    return [value isKindOfClass:[NSArray class]] ? value : nil;
}

static CGFloat LGSliderThumbCenterXForValue(UISlider *slider, float value) {

    NSInteger snapPointCount = LGSliderSnapPointCount(slider);
    NSArray<NSNumber *> *segmentCenters = LGSliderSegmentCenters(slider);
    float range = slider.maximumValue - slider.minimumValue;
    if (snapPointCount >= 2 && segmentCenters.count == (NSUInteger)snapPointCount && fabsf(range) > FLT_EPSILON) {
        CGFloat normalized = (value - slider.minimumValue) / range;
        normalized = fmax(0.0, fmin(1.0, normalized));
        NSInteger index = lround(normalized * (CGFloat)(snapPointCount - 1));
        index = MAX(0, MIN(index, snapPointCount - 1));
        return segmentCenters[(NSUInteger)index].doubleValue;
    }
    NSArray<NSNumber *> *endpointCenters = LGSliderEndpointCenters(slider);
    if (endpointCenters.count == 2 && fabsf(range) > FLT_EPSILON) {
        CGFloat normalized = (value - slider.minimumValue) / range;
        normalized = fmax(0.0, fmin(1.0, normalized));
        CGFloat minCenterX = endpointCenters[0].doubleValue;
        CGFloat maxCenterX = endpointCenters[1].doubleValue;
        return minCenterX + ((maxCenterX - minCenterX) * normalized);
    }
    CGRect trackRect = [slider trackRectForBounds:slider.bounds];
    if ([slider isKindOfClass:[LGPrefsLiquidSlider class]]) {
        CGFloat thumbWidth = kLGPrefsSliderContractedThumbWidth;
        CGFloat minCenterX = CGRectGetMinX(trackRect) + thumbWidth * 0.5;
        CGFloat maxCenterX = CGRectGetMaxX(trackRect) - thumbWidth * 0.5;
        if (LGViewIsRTL(slider)) {
            CGFloat temp = minCenterX;
            minCenterX = maxCenterX;
            maxCenterX = temp;
        }
        if (fabsf(range) <= FLT_EPSILON) return minCenterX;
        CGFloat normalized = (value - slider.minimumValue) / range;
        normalized = fmax(0.0, fmin(1.0, normalized));
        return minCenterX + ((maxCenterX - minCenterX) * normalized);
    }
    CGRect thumbRect = [slider thumbRectForBounds:slider.bounds trackRect:trackRect value:value];
    if (!CGRectIsEmpty(thumbRect)) {
        return CGRectGetMidX(thumbRect);
    }
    return CGRectGetMidX(trackRect);
}

static float LGSliderNearestSegmentValueForCenterX(UISlider *slider, CGFloat centerX) {
    NSInteger snapPointCount = LGSliderSnapPointCount(slider);
    if (snapPointCount < 2) return slider.value;
    float range = slider.maximumValue - slider.minimumValue;
    if (fabsf(range) <= FLT_EPSILON) return slider.minimumValue;
    NSArray<NSNumber *> *segmentCenters = LGSliderSegmentCenters(slider);
    CGFloat bestDistance = CGFLOAT_MAX;
    float bestValue = slider.minimumValue;
    for (NSInteger index = 0; index < snapPointCount; index++) {
        float candidateValue = slider.minimumValue + ((float)index / (float)(snapPointCount - 1)) * range;
        CGFloat candidateCenter = (segmentCenters.count == (NSUInteger)snapPointCount)
            ? segmentCenters[(NSUInteger)index].doubleValue
            : LGSliderThumbCenterXForValue(slider, candidateValue);
        CGFloat distance = fabs(candidateCenter - centerX);
        if (distance < bestDistance) {
            bestDistance = distance;
            bestValue = candidateValue;
        }
    }
    return bestValue;
}

static UIColor *LGSliderEffectiveAccentColor(UISlider *slider) {
    NSArray<UIColor *> *candidates = @[
        slider.minimumTrackTintColor ?: UIColor.clearColor,
        slider.window.tintColor ?: UIColor.clearColor,
        slider.superview.tintColor ?: UIColor.clearColor,
        slider.tintColor ?: UIColor.clearColor,
        UIColor.systemBlueColor
    ];
    for (UIColor *candidate in candidates) {
        if (!candidate || candidate == UIColor.clearColor) continue;
        if (LGColorLooksTooDarkForAccent(candidate)) continue;
        return candidate;
    }
    return UIColor.systemBlueColor;
}

static BOOL LGSliderIsDarkMode(UITraitCollection *traitCollection) {
    if (@available(iOS 12.0, *)) {
        return traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    }
    return NO;
}

static UIColor *LGSliderIdleThumbColor(UITraitCollection *traitCollection) {
    (void)traitCollection;
    return UIColor.whiteColor;
}

static UIColor *LGSliderInactiveTrackColor(UITraitCollection *traitCollection) {
    return LGSliderIsDarkMode(traitCollection)
        ? [UIColor colorWithWhite:1.0 alpha:0.24]
        : [UIColor colorWithWhite:0.0 alpha:0.20];
}

@interface LGPrefsLiquidSlider ()
@property (nonatomic, strong) LGLiveBackdropView *glassThumbView;
@property (nonatomic, strong) UIView *trackBackgroundView;
@property (nonatomic, strong) UIView *magneticFillView;
@property (nonatomic, strong) UIColor *liquidAccentColor;
@property (nonatomic, strong) UIColor *liquidTrackColor;
@property (nonatomic, strong) UIView *contractedThumbView;
@property (nonatomic, strong) UIImpactFeedbackGenerator *lightFeedbackGenerator;
@property (nonatomic, strong) UIImpactFeedbackGenerator *mediumFeedbackGenerator;
@property (nonatomic, assign) BOOL trackingActive;
@property (nonatomic, assign) BOOL hasPresentedThumbCenter;
@property (nonatomic, assign) CGFloat presentedThumbCenterX;
@property (nonatomic, assign) CGFloat logicalThumbCenterX;
@property (nonatomic, assign) BOOL didTriggerMinHaptic;
@property (nonatomic, assign) BOOL didTriggerMaxHaptic;
@property (nonatomic, assign) CGFloat rubberBandOffset;
@property (nonatomic, assign) CFTimeInterval touchBeganTime;
@property (nonatomic, assign) CGFloat thumbVelocityX;
@property (nonatomic, assign) CGFloat lastTouchX;
@property (nonatomic, assign) CFTimeInterval lastTouchTime;
@property (nonatomic, assign) CGSize currentThumbSize;
@property (nonatomic, assign) CGSize targetThumbSize;
@property (nonatomic, assign) CGSize contractedThumbSize;
@property (nonatomic, assign) CGSize expandedThumbSize;
@property (nonatomic, assign) CGFloat renderedThumbCenterX;
@property (nonatomic, assign) CGSize renderedThumbSize;
@property (nonatomic, assign) CGFloat renderedExpansion;
@property (nonatomic, assign) CGFloat targetExpansion;
@property (nonatomic, assign) BOOL hasRenderedThumbState;
@property (nonatomic, strong) CADisplayLink *thumbDisplayLink;
@property (nonatomic, assign) CFTimeInterval lastDisplayLinkTimestamp;
@end

@implementation LGPrefsLiquidSlider

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    [self commonInit];
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (!self) return nil;
    [self commonInit];
    return self;
}

- (void)dealloc {
    [self stopThumbDisplayLink];
}

- (void)commonInit {
    self.clipsToBounds = NO;
    self.contractedThumbSize = CGSizeMake(kLGPrefsSliderContractedThumbWidth, 24.0);
    self.expandedThumbSize = CGSizeMake(54.0, 34.0);
    self.currentThumbSize = self.contractedThumbSize;
    self.targetThumbSize = self.contractedThumbSize;
    self.renderedThumbSize = self.contractedThumbSize;
    self.renderedExpansion = 0.0;
    self.targetExpansion = 0.0;
    UIImage *clearImage = LGTransparentThumbImage(self.contractedThumbSize);
    [self setThumbImage:clearImage forState:UIControlStateNormal];
    [self setThumbImage:clearImage forState:UIControlStateHighlighted];
    [self enforceCustomTrackOnly];
    self.thumbTintColor = UIColor.clearColor;
    self.lightFeedbackGenerator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    self.mediumFeedbackGenerator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [self ensureGlassThumbView];
    [self ensureContractedThumbView];
    [self ensureTrackBackgroundView];
    [self ensureMagneticFillView];
    [self updateThumbMaterialColors];
}

- (void)enforceCustomTrackOnly {
    UIImage *transparentTrack = [LGTransparentThumbImage(CGSizeMake(2.0, 2.0))
        resizableImageWithCapInsets:UIEdgeInsetsZero resizingMode:UIImageResizingModeStretch];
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
    if (!self.window) {
        [self stopThumbDisplayLink];
    }
    [self syncRenderedThumbStateImmediately];
    [self updateGlassThumbFrameAnimated:NO];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self ensureGlassThumbView];
    [self ensureContractedThumbView];
    [self ensureTrackBackgroundView];
    [self ensureMagneticFillView];
    [self updateThumbMaterialColors];
    if (!self.hasRenderedThumbState) {
        [self syncRenderedThumbStateImmediately];
    }
    [self updateGlassThumbFrameAnimated:NO];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (@available(iOS 13.0, *)) {
        if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
            [self updateThumbMaterialColors];
            [self updateGlassThumbFrameAnimated:NO];
        }
    }
}

- (void)setValue:(float)value {
    [super setValue:value];
    if (!self.trackingActive && !self.thumbDisplayLink) {
        [self syncRenderedThumbStateImmediately];
    }
    [self updateGlassThumbFrameAnimated:NO];
}

- (void)setValue:(float)value animated:(BOOL)animated {
    [super setValue:value animated:animated];
    if (!self.trackingActive && !self.thumbDisplayLink) {
        [self syncRenderedThumbStateImmediately];
    }
    [self updateGlassThumbFrameAnimated:animated];
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL began = [super beginTrackingWithTouch:touch withEvent:event];
    if (!began) return NO;
    self.trackingActive = YES;
    self.hasPresentedThumbCenter = YES;
    self.presentedThumbCenterX = [self resolvedThumbCenterX];
    self.logicalThumbCenterX = self.presentedThumbCenterX;
    self.touchBeganTime = CACurrentMediaTime();
    self.didTriggerMinHaptic = NO;
    self.didTriggerMaxHaptic = NO;
    self.rubberBandOffset = 0.0;
    self.thumbVelocityX = 0.0;
    self.lastTouchX = [touch locationInView:self].x;
    self.lastTouchTime = self.touchBeganTime;
    self.targetThumbSize = self.expandedThumbSize;
    self.targetExpansion = 1.0;
    [self startThumbDisplayLinkIfNeeded];
    [self.lightFeedbackGenerator prepare];
    [self.mediumFeedbackGenerator prepare];
    [self setThumbExpanded:YES animated:YES];
    [self updateGlassThumbFrameAnimated:NO];
    return YES;
}

- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL continued = [super continueTrackingWithTouch:touch withEvent:event];
    CGFloat touchX = [touch locationInView:self].x;
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval dt = MAX(now - self.lastTouchTime, 0.001);
    CGFloat rawVelocity = (touchX - self.lastTouchX) / dt;
    self.thumbVelocityX = LGLiquidFilteredVelocity(self.thumbVelocityX, rawVelocity);
    self.lastTouchX = touchX;
    self.lastTouchTime = now;
    [self updatePresentedThumbForTouchX:touchX];
    [self updateEdgeHapticsForTouchX:touchX];
    [self updateGlassThumbFrameAnimated:NO];
    return continued;
}

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [super endTrackingWithTouch:touch withEvent:event];
    CFTimeInterval touchDuration = CACurrentMediaTime() - self.touchBeganTime;
    if (touchDuration < 0.15 && touch) {
        CGFloat tapX = [touch locationInView:self].x;
        [self updatePresentedThumbForTouchX:tapX];
    }
    if (LGSliderUsesSegmentedMode(self)) {
        CGFloat snapCenterX = self.hasPresentedThumbCenter ? self.logicalThumbCenterX : [self resolvedThumbCenterX];
        float snappedValue = LGSliderNearestSegmentValueForCenterX(self, snapCenterX);
        [super setValue:snappedValue animated:NO];
        [self sendActionsForControlEvents:UIControlEventValueChanged];
    }
    self.trackingActive = NO;
    self.hasPresentedThumbCenter = NO;
    self.rubberBandOffset = 0.0;
    self.thumbVelocityX = 0.0;
    self.logicalThumbCenterX = 0.0;
    self.targetThumbSize = self.expandedThumbSize;
    self.currentThumbSize = self.expandedThumbSize;
    self.targetExpansion = 0.0;
    [self setThumbExpanded:NO animated:YES];
}

- (void)cancelTrackingWithEvent:(UIEvent *)event {
    [super cancelTrackingWithEvent:event];
    if (LGSliderUsesSegmentedMode(self)) {
        CGFloat snapCenterX = self.hasPresentedThumbCenter ? self.logicalThumbCenterX : [self resolvedThumbCenterX];
        float snappedValue = LGSliderNearestSegmentValueForCenterX(self, snapCenterX);
        [super setValue:snappedValue animated:NO];
        [self sendActionsForControlEvents:UIControlEventValueChanged];
    }
    self.trackingActive = NO;
    self.hasPresentedThumbCenter = NO;
    self.rubberBandOffset = 0.0;
    self.thumbVelocityX = 0.0;
    self.logicalThumbCenterX = 0.0;
    self.targetThumbSize = self.expandedThumbSize;
    self.currentThumbSize = self.expandedThumbSize;
    self.targetExpansion = 0.0;
    [self setThumbExpanded:NO animated:YES];
}

- (CGRect)glassThumbFrameForCurrentValue {
    CGFloat centerX = self.hasRenderedThumbState ? self.renderedThumbCenterX : [self resolvedThumbCenterX];
    CGSize size = self.hasRenderedThumbState ? self.renderedThumbSize : self.currentThumbSize;
    CGPoint center = CGPointMake(centerX, CGRectGetMidY(self.bounds));
    return CGRectMake(center.x - size.width * 0.5,
                      center.y - size.height * 0.5,
                      size.width,
                      size.height);
}

- (CGFloat)minimumThumbCenterX {
    return LGSliderThumbCenterXForValue(self, self.minimumValue);
}

- (CGFloat)maximumThumbCenterX {
    return LGSliderThumbCenterXForValue(self, self.maximumValue);
}

- (CGFloat)resolvedThumbCenterX {
    if (self.trackingActive && self.hasPresentedThumbCenter) {
        return self.presentedThumbCenterX;
    }
    return LGSliderThumbCenterXForValue(self, self.value);
}

- (CGFloat)rubberBandedCenterXForTouchX:(CGFloat)touchX {
    CGFloat minX = fmin([self minimumThumbCenterX], [self maximumThumbCenterX]);
    CGFloat maxX = fmax([self minimumThumbCenterX], [self maximumThumbCenterX]);
    return LGLiquidRubberBandedCenterX(touchX, minX, maxX, 1.24);
}

- (CGFloat)overshootDistanceForTouchX:(CGFloat)touchX {
    CGFloat minX = fmin([self minimumThumbCenterX], [self maximumThumbCenterX]);
    CGFloat maxX = fmax([self minimumThumbCenterX], [self maximumThumbCenterX]);
    return LGLiquidOvershootDistance(touchX, minX, maxX);
}

- (void)updatePresentedThumbForTouchX:(CGFloat)touchX {

    CGFloat minX = fmin([self minimumThumbCenterX], [self maximumThumbCenterX]);
    CGFloat maxX = fmax([self minimumThumbCenterX], [self maximumThumbCenterX]);
    CGFloat clampedX = fmax(minX, fmin(touchX, maxX));
    self.hasPresentedThumbCenter = YES;
    self.logicalThumbCenterX = clampedX;
    self.presentedThumbCenterX = [self rubberBandedCenterXForTouchX:touchX];
    if (touchX < minX) {
        self.rubberBandOffset = self.presentedThumbCenterX - minX;
    } else if (touchX > maxX) {
        self.rubberBandOffset = self.presentedThumbCenterX - maxX;
    } else {
        self.rubberBandOffset = 0.0;
    }

    CGFloat minValX = [self minimumThumbCenterX];
    CGFloat maxValX = [self maximumThumbCenterX];
    CGFloat travel = maxValX - minValX;
    if (fabs(travel) > FLT_EPSILON) {
        CGFloat normalized = (clampedX - minValX) / travel;
        normalized = fmax(0.0, fmin(1.0, normalized));
        float newValue = self.minimumValue + (float)normalized * (self.maximumValue - self.minimumValue);
        if (fabs(self.value - newValue) > 0.0001f) {
            [super setValue:newValue animated:NO];
            [self sendActionsForControlEvents:UIControlEventValueChanged];
        }
    }

    LGLiquidDragState dragState = LGLiquidDragStateMake(touchX,
                                                        minX,
                                                        maxX,
                                                        self.expandedThumbSize,
                                                        self.thumbVelocityX,
                                                        25.0);
    self.presentedThumbCenterX = dragState.centerX;
    self.targetThumbSize = CGSizeMake(dragState.width, dragState.height);
    self.currentThumbSize = self.targetThumbSize;
}

- (void)updateEdgeHapticsForTouchX:(CGFloat)touchX {
    CGFloat minX = fmin([self minimumThumbCenterX], [self maximumThumbCenterX]);
    CGFloat maxX = fmax([self minimumThumbCenterX], [self maximumThumbCenterX]);
    CGFloat minValX = [self minimumThumbCenterX];
    BOOL minIsLeft = (minValX <= minX + 0.1);
    CGFloat threshold = 2.0;
    if (touchX <= minX + threshold) {
        if (minIsLeft ? !self.didTriggerMinHaptic : !self.didTriggerMaxHaptic) {
            if (minIsLeft) {
                self.didTriggerMinHaptic = YES;
                self.didTriggerMaxHaptic = NO;
                [self.lightFeedbackGenerator impactOccurred];
            } else {
                self.didTriggerMaxHaptic = YES;
                self.didTriggerMinHaptic = NO;
                [self.mediumFeedbackGenerator impactOccurred];
            }
        }
    } else if (touchX >= maxX - threshold) {
        if (minIsLeft ? !self.didTriggerMaxHaptic : !self.didTriggerMinHaptic) {
            if (minIsLeft) {
                self.didTriggerMaxHaptic = YES;
                self.didTriggerMinHaptic = NO;
                [self.mediumFeedbackGenerator impactOccurred];
            } else {
                self.didTriggerMinHaptic = YES;
                self.didTriggerMaxHaptic = NO;
                [self.lightFeedbackGenerator impactOccurred];
            }
        }
    } else if (touchX > minX + threshold * 2.0 && touchX < maxX - threshold * 2.0) {
        self.didTriggerMinHaptic = NO;
        self.didTriggerMaxHaptic = NO;
    }
}

- (void)ensureGlassThumbView {
    if (self.glassThumbView) return;
    LGLiveBackdropView *glass = [[LGLiveBackdropView alloc] initWithFrame:CGRectZero
                                                               groupName:nil
                                                              filterType:LGFilterTypeForHostPrefix(@"PrefsSlider")];
    glass.userInteractionEnabled = NO;
    glass.layer.shadowColor = UIColor.blackColor.CGColor;
    glass.layer.shadowOpacity = 0.08;
    glass.layer.shadowRadius = 4.0;
    glass.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    glass.alpha = 0.0;
    glass.hidden = YES;
    self.glassThumbView = glass;
    [self addSubview:glass];

}

- (void)ensureContractedThumbView {
    if (self.contractedThumbView) return;
    UIView *thumb = [[UIView alloc] initWithFrame:CGRectZero];
    thumb.userInteractionEnabled = NO;
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 13)
        thumb.layer.backgroundColor = LGSliderIdleThumbColor(self.traitCollection).CGColor;
    else
        thumb.backgroundColor = LGSliderIdleThumbColor(self.traitCollection);
    thumb.layer.shadowColor = UIColor.blackColor.CGColor;
    thumb.layer.shadowOpacity = 0.12;
    thumb.layer.shadowRadius = 5.0;
    thumb.layer.shadowOffset = CGSizeZero;
    self.contractedThumbView = thumb;
    [self addSubview:thumb];
}

- (void)ensureMagneticFillView {
    if (self.magneticFillView) return;
    [self ensureTrackBackgroundView];
    UIView *fill = [[UIView alloc] initWithFrame:CGRectZero];
    fill.userInteractionEnabled = NO;
    fill.clipsToBounds = YES;
    self.magneticFillView = fill;

    [self insertSubview:fill belowSubview:self.glassThumbView];
}

- (void)ensureTrackBackgroundView {
    if (self.trackBackgroundView) return;
    UIView *track = [[UIView alloc] initWithFrame:CGRectZero];
    track.userInteractionEnabled = NO;
    self.trackBackgroundView = track;
    [self insertSubview:track belowSubview:self.glassThumbView];
}

- (void)updateThumbMaterialColors {
    BOOL darkMode = LGSliderIsDarkMode(self.traitCollection);
    BOOL legacy = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 13;
    if (legacy)
        self.contractedThumbView.layer.backgroundColor = LGSliderIdleThumbColor(self.traitCollection).CGColor;
    else
        self.contractedThumbView.backgroundColor = LGSliderIdleThumbColor(self.traitCollection);
    self.contractedThumbView.layer.shadowOpacity = 0.12;
    self.contractedThumbView.layer.shadowRadius = 5.0;
    self.glassThumbView.layer.shadowOpacity = darkMode ? 0.12 : 0.08;
    self.glassThumbView.layer.shadowRadius = darkMode ? 7.0 : 4.0;
    self.glassThumbView.layer.shadowOffset = darkMode ? CGSizeMake(0.0, 2.0) : CGSizeMake(0.0, 1.0);
    self.glassThumbView.layer.shadowColor = UIColor.blackColor.CGColor;
    if (legacy) {
        self.magneticFillView.layer.backgroundColor = (self.liquidAccentColor ?: LGSliderEffectiveAccentColor(self)).CGColor;
        self.trackBackgroundView.layer.backgroundColor = (self.liquidTrackColor ?: LGSliderInactiveTrackColor(self.traitCollection)).CGColor;
    } else {
        self.magneticFillView.backgroundColor = self.liquidAccentColor ?: LGSliderEffectiveAccentColor(self);
        self.trackBackgroundView.backgroundColor = self.liquidTrackColor ?: LGSliderInactiveTrackColor(self.traitCollection);
    }
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGRect hitRect = CGRectInset(self.bounds, -18.0, -14.0);
    return CGRectContainsPoint(hitRect, point);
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
    self.renderedThumbSize = self.trackingActive ? self.targetThumbSize : self.currentThumbSize;
    self.renderedExpansion = self.targetExpansion;
    self.hasRenderedThumbState = YES;
}

- (void)handleThumbDisplayLink:(CADisplayLink *)link {
    CFTimeInterval dt = self.lastDisplayLinkTimestamp > 0.0 ? (link.timestamp - self.lastDisplayLinkTimestamp) : (1.0 / 60.0);
    self.lastDisplayLinkTimestamp = link.timestamp;
    CGFloat frameFactor = fmin(MAX(dt * 60.0, 0.35), 1.4);
    BOOL expanding = self.targetExpansion > self.renderedExpansion;
    CGFloat expansionLerp = ((self.trackingActive || expanding) ? 0.30 : 0.10) * frameFactor;
    CGFloat targetCenterX = [self resolvedThumbCenterX];
    CGSize targetSize = self.trackingActive ? self.targetThumbSize : self.currentThumbSize;
    if (!self.hasRenderedThumbState) {
        [self syncRenderedThumbStateImmediately];
    } else {
        LGLiquidRenderedState currentState = LGLiquidRenderedStateMake(self.renderedThumbCenterX, self.renderedThumbSize);
        LGLiquidRenderedState targetState = LGLiquidRenderedStateMake(targetCenterX, targetSize);
        LGLiquidRenderedState nextState = LGLiquidRenderedStateStep(currentState, targetState, self.trackingActive, dt);
        self.renderedThumbCenterX = nextState.centerX;
        self.renderedThumbSize = CGSizeMake(nextState.width, nextState.height);
        self.renderedExpansion += (self.targetExpansion - self.renderedExpansion) * expansionLerp;
    }
    [self updateGlassThumbFrameAnimated:NO];

    BOOL settledCenter = fabs(targetCenterX - self.renderedThumbCenterX) < 0.08;
    BOOL settledWidth = fabs(targetSize.width - self.renderedThumbSize.width) < 0.08;
    BOOL settledHeight = fabs(targetSize.height - self.renderedThumbSize.height) < 0.08;
    BOOL settledExpansion = fabs(self.targetExpansion - self.renderedExpansion) < 0.01;
    if (!self.trackingActive && settledCenter && settledWidth && settledHeight && settledExpansion) {
        self.renderedThumbCenterX = targetCenterX;
        self.renderedThumbSize = targetSize;
        self.renderedExpansion = self.targetExpansion;
        [self stopThumbDisplayLink];
    }
}

- (void)setThumbExpanded:(BOOL)expanded animated:(BOOL)animated {
    CGSize nextSize = expanded ? self.expandedThumbSize : self.contractedThumbSize;
    self.currentThumbSize = nextSize;
    self.targetThumbSize = nextSize;
    self.targetExpansion = expanded ? 1.0 : 0.0;
    if (expanded || self.hasRenderedThumbState) {
        [self startThumbDisplayLinkIfNeeded];
    }
    self.glassThumbView.layer.cornerRadius = nextSize.height * 0.5;
    (void)animated;
    [self updateGlassThumbFrameAnimated:NO];
}

- (void)updateGlassThumbFrameAnimated:(BOOL)animated {
    [self ensureGlassThumbView];
    [self ensureContractedThumbView];
    [self ensureTrackBackgroundView];
    [self ensureMagneticFillView];
    if (!self.trackingActive && !self.thumbDisplayLink) {
        [self syncRenderedThumbStateImmediately];
    }
    CGRect frame = [self glassThumbFrameForCurrentValue];
    CGRect contractedFrame = CGRectInset(frame,
                                         (frame.size.width - self.contractedThumbSize.width) * 0.5,
                                         (frame.size.height - self.contractedThumbSize.height) * 0.5);
    self.glassThumbView.layer.cornerRadius = CGRectGetHeight(frame) * 0.5;
    (void)animated;
    CGFloat expansion = fmax(0.0, fmin(self.renderedExpansion, 1.0));
    CGFloat visualExpansion = expansion * expansion * (3.0 - (2.0 * expansion));
    CGFloat contractedScale = 1.0 + (0.08 * visualExpansion);
    CGFloat glassScale = 0.92 + (0.08 * visualExpansion);
    CGFloat stretchExcess = fmax(0.0, frame.size.width - self.expandedThumbSize.width);
    CGFloat motionSquash = fmin(0.10, visualExpansion * 0.028 + stretchExcess * 0.0032);
    CGFloat glassScaleX = glassScale - motionSquash * 0.95;
    CGFloat glassScaleY = glassScale + motionSquash * 0.55;
    self.glassThumbView.bounds = CGRectMake(0.0, 0.0, frame.size.width,
                                            frame.size.height);
    self.glassThumbView.center = CGPointMake(CGRectGetMidX(frame),
                                             CGRectGetMidY(frame));
    self.contractedThumbView.bounds = CGRectMake(0.0, 0.0,
                                                 contractedFrame.size.width,
                                                 contractedFrame.size.height);
    self.contractedThumbView.center = CGPointMake(CGRectGetMidX(contractedFrame),
                                                  CGRectGetMidY(contractedFrame));
    self.glassThumbView.alpha = visualExpansion;
    self.contractedThumbView.alpha = 1.0 - visualExpansion;
    self.glassThumbView.transform = CGAffineTransformMakeScale(glassScaleX, glassScaleY);
    self.contractedThumbView.transform = CGAffineTransformMakeScale(contractedScale, contractedScale);
    self.contractedThumbView.layer.cornerRadius = CGRectGetHeight(contractedFrame) * 0.5;
    self.glassThumbView.hidden = visualExpansion < 0.01;
    self.contractedThumbView.hidden = visualExpansion > 0.99;
    [self updateMagneticFill];
}

- (void)updateMagneticFill {
    CGRect track = [self trackRectForBounds:self.bounds];
    if (CGRectIsEmpty(track) || LGSliderUsesSegmentedMode(self)) {
        self.trackBackgroundView.hidden = YES;
        self.magneticFillView.hidden = YES;
        return;
    }

    self.trackBackgroundView.hidden = NO;
    self.trackBackgroundView.frame = track;
    self.trackBackgroundView.layer.cornerRadius = CGRectGetHeight(track) * 0.5;
    self.trackBackgroundView.layer.cornerCurve = kCACornerCurveContinuous;

    CGFloat range = self.maximumValue - self.minimumValue;
    CGFloat normalized = range > FLT_EPSILON ? (self.value - self.minimumValue) / range : 0.0;
    normalized = fmax(0.0, fmin(1.0, normalized));
    CGFloat minX = CGRectGetMinX(track), maxX = CGRectGetMaxX(track);
    CGFloat presentedX = self.hasRenderedThumbState ? self.renderedThumbCenterX : [self resolvedThumbCenterX];
    CGFloat fillEnd = presentedX;
    CGFloat minimumThumbX = [self minimumThumbCenterX];
    CGFloat maximumThumbX = [self maximumThumbCenterX];

    BOOL isRTL = LGViewIsRTL(self);

    CGFloat startSnapZone = fmin(8.0, CGRectGetWidth(track) * 0.05);
    CGFloat endSnapZone = fmin(8.0, CGRectGetWidth(track) * 0.05);

    if (!isRTL) {
        if (normalized <= 0.0001 || presentedX <= minimumThumbX + 0.5) {
            fillEnd = minX;
        } else if (normalized >= 0.9999 || presentedX >= maximumThumbX - 0.5) {
            fillEnd = maxX;
        } else if (presentedX < minimumThumbX + startSnapZone) {
            CGFloat t = fmax(0.0, fmin((presentedX - minimumThumbX) / startSnapZone, 1.0));
            fillEnd = minX + (presentedX - minX) * t * t;
        } else if (presentedX > maximumThumbX - endSnapZone) {
            CGFloat t = fmax(0.0, fmin((maximumThumbX - presentedX) / endSnapZone, 1.0));
            fillEnd = maxX - (maxX - presentedX) * t * t;
        }

        CGFloat seamOverlap = fillEnd > minX + 0.01 ? 1.25 : 0.0;
        CGFloat width = fmax(0.0, fmin(fillEnd + seamOverlap, maxX) - minX);
        self.magneticFillView.hidden = width < 0.5;
        self.magneticFillView.frame = CGRectMake(minX, CGRectGetMinY(track), width, CGRectGetHeight(track));
    } else {
        if (normalized <= 0.0001 || presentedX >= minimumThumbX - 0.5) {
            fillEnd = maxX;
        } else if (normalized >= 0.9999 || presentedX <= maximumThumbX + 0.5) {
            fillEnd = minX;
        } else if (presentedX > minimumThumbX - startSnapZone) {
            CGFloat t = fmax(0.0, fmin((minimumThumbX - presentedX) / startSnapZone, 1.0));
            fillEnd = maxX - (maxX - presentedX) * t * t;
        } else if (presentedX < maximumThumbX + endSnapZone) {
            CGFloat t = fmax(0.0, fmin((presentedX - maximumThumbX) / endSnapZone, 1.0));
            fillEnd = minX + (presentedX - minX) * t * t;
        }

        CGFloat seamOverlap = fillEnd < maxX - 0.01 ? 1.25 : 0.0;
        CGFloat startX = fmax(minX, fillEnd - seamOverlap);
        CGFloat width = fmax(0.0, maxX - startX);
        self.magneticFillView.hidden = width < 0.5;
        self.magneticFillView.frame = CGRectMake(startX, CGRectGetMinY(track), width, CGRectGetHeight(track));
    }
    self.magneticFillView.layer.cornerRadius = CGRectGetHeight(track) * 0.5;
    self.magneticFillView.layer.cornerCurve = kCACornerCurveContinuous;
}

@end
