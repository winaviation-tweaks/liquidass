#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"

@interface MTMaterialView : UIView
@end

@interface CCUIContinuousSliderView : UIControl
- (float)value;
@end

@interface SBElasticSliderView : CCUIContinuousSliderView
@property (nonatomic) double cornerRadiusMinorAxisFraction;
- (void)_updateCornerRadius;
@end

@interface SBElasticVolumeSliderView : SBElasticSliderView
@end

@interface SBElasticSliderMaterialWrapperView : UIView {
    MTMaterialView *_captureOnlyMaterialView;
    MTMaterialView *_baseMaterialView;
    UIView *_shadowView;
    UIView *_sliderWrapperView;
    UIView *_maskView;
    SBElasticVolumeSliderView *_sliderView;
}
- (void)_setContinuousCornerRadius:(double)radius;
@end

static const void * const kLGVolumeHUDGlassKey = &kLGVolumeHUDGlassKey;
static const void * const kLGVolumeHUDVibranceKey = &kLGVolumeHUDVibranceKey;
static const void * const kLGVolumeHUDMaterialHiddenKey = &kLGVolumeHUDMaterialHiddenKey;
static const void * const kLGVolumeHUDTrackAlphaKey = &kLGVolumeHUDTrackAlphaKey;
static const void * const kLGVolumeHUDSliderFractionKey = &kLGVolumeHUDSliderFractionKey;
static NSHashTable<SBElasticSliderView *> *sLGModernVolumeSliders;

static BOOL LGVolumeHUDEnabled(void) {
    return lgHostEnabled(@"VolumeHUD");
}

static UIView *LGVolumeHUDDescendant(UIView *view, Class targetClass) {
    return LGFindDescendant(view, ^BOOL(UIView *child) { return [child isKindOfClass:targetClass]; });
}

static void LGVolumeHUDRound(UIView *view, CGFloat radius) {
    view.layer.cornerRadius = radius;
    view.layer.cornerCurve = kCACornerCurveContinuous;
}

static void LGVolumeHUDPlacePill(UIView *view, CGRect frame) {
    if (!CGRectEqualToRect(view.frame, frame)) view.frame = frame;
    LGVolumeHUDRound(view, MIN(CGRectGetWidth(frame), CGRectGetHeight(frame)) * 0.5);
    view.clipsToBounds = YES;
}

static void LGVolumeHUDSetStockHidden(UIView *view, BOOL hidden) {
    NSNumber *original = objc_getAssociatedObject(view, kLGVolumeHUDMaterialHiddenKey);
    if (hidden) {
        if (!original)
            objc_setAssociatedObject(view, kLGVolumeHUDMaterialHiddenKey, @(view.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.hidden = YES;
    } else if (original) {
        view.hidden = original.boolValue;
        objc_setAssociatedObject(view, kLGVolumeHUDMaterialHiddenKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }
}

static UIView *LGVolumeHUDIvarView(id object, const char *name) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    if (!ivar) return nil;
    const char *type = ivar_getTypeEncoding(ivar);
    if (!type || type[0] != '@') return nil;
    id value = object_getIvar(object, ivar);
    return [value isKindOfClass:UIView.class] ? value : nil;
}

static const void *kLGVolumeHUDGlassFollowerKey = &kLGVolumeHUDGlassFollowerKey;
@interface LGVolumeHUDGlassFollower : NSObject
@property (nonatomic, weak) UIView *wrapper, *slider;
@property (nonatomic, weak) LGLiveBackdropView *glass;
@property (nonatomic, weak) LGVibranceView *vibrance;
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic) CFTimeInterval deadline;
- (void)start;
- (void)stop;
@end
@implementation LGVolumeHUDGlassFollower
- (void)sync {
    UIView *parent = self.wrapper.superview;
    if (!self.glass || !self.vibrance) return;
    if (!parent || !self.slider.window) { self.glass.hidden = YES; self.vibrance.hidden = YES; return; }
    CALayer *source = self.slider.layer.presentationLayer ?: self.slider.layer;
    CALayer *target = parent.layer.presentationLayer ?: parent.layer;
    CGRect frame = [source convertRect:source.bounds toLayer:target];
    [UIView performWithoutAnimation:^{
        if (self.glass.superview != parent) [parent insertSubview:self.glass belowSubview:self.wrapper];
        if (self.vibrance.superview != parent) [parent insertSubview:self.vibrance aboveSubview:self.glass];
        for (UIView *view in @[self.glass, self.vibrance]) {
            view.autoresizingMask = UIViewAutoresizingNone;
            [view.layer removeAllAnimations];
            LGVolumeHUDPlacePill(view, frame);
            view.hidden = self.wrapper.hidden || self.slider.hidden || !LGVolumeHUDEnabled();
            view.alpha = (self.wrapper.layer.presentationLayer ?: self.wrapper.layer).opacity * source.opacity;
        }
        self.vibrance.brightness = 0;
        [self.glass setNeedsLayout];
        [self.glass layoutIfNeeded];
    }];
}
- (void)start {
    self.deadline = CACurrentMediaTime() + 0.35;
    [self sync];
    if (self.link || !self.wrapper.window) return;
    self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    self.link.preferredFramesPerSecond = self.wrapper.window.screen.maximumFramesPerSecond;
    [self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)stop { [self.link invalidate]; self.link = nil; }
- (void)tick:(CADisplayLink *)link {
    [self sync];
    if (!LGVolumeHUDEnabled() || !self.wrapper.window || self.wrapper.window.hidden ||
        (CACurrentMediaTime() >= self.deadline && !self.wrapper.layer.animationKeys.count && !self.slider.layer.animationKeys.count)) [self stop];
}
- (void)dealloc { [self.glass removeFromSuperview]; [self.vibrance removeFromSuperview]; }
@end

static const void *kLGVolumeHUDStretchKey = &kLGVolumeHUDStretchKey;
static NSHashTable *sLGVolumeHUDStretchStates;

static CGFloat LGVolumeHUDStretchForValue(CGFloat value) {
    if (!isfinite(value)) return 0.0;
    CGFloat excess = value < 0.0 ? -value : MAX(0.0, value - 1.0);
    // approx from jailbroken ios 26
    CGFloat amount = 0.105 * (0.8 * excess) / (1.0 + 0.8 * excess);
    return value < 0.0 ? amount : -amount;
}

static CGFloat LGVolumeHUDReleaseFactor(CFTimeInterval elapsed) {
    static const CGFloat samples[][2] = {
        {0, 1}, {0.05, 0.9988}, {0.1, 0.9775}, {0.15, 0.9077},
        {0.2, 0.7809}, {0.25, 0.6113}, {0.3, 0.4309}, {0.4, 0.1594},
        {0.5, 0.0570}, {0.6, 0.0145}, {0.7, 0.0030}, {0.8, 0}
    };
    for (NSUInteger i = 1; i < sizeof(samples) / sizeof(samples[0]); i++) {
        if (elapsed > samples[i][0]) continue;
        CGFloat p = MAX(0.0, (elapsed - samples[i - 1][0]) / (samples[i][0] - samples[i - 1][0]));
        return samples[i - 1][1] + p * (samples[i][1] - samples[i - 1][1]);
    }
    return 0.0;
}

static CATransform3D LGVolumeHUDStretchTransform(CGFloat amount, CGFloat height) {
    CGFloat stretch = fabs(amount);
    CATransform3D transform = CATransform3DMakeScale(1.0 - 1.055 * stretch, 1.0 + stretch, 1.0);
    transform.m42 = amount * height * 1.055;
    return transform;
}

@interface LGVolumeHUDStretchState : NSObject
@property (nonatomic, weak) UIView *slider, *host;
@property (nonatomic) CATransform3D originalTransform;
@property (nonatomic) BOOL originalClips;
@property (nonatomic) CGFloat amount, releaseAmount, startValue, trackingLength;
@property (nonatomic) CGPoint startTranslation;
@property (nonatomic) BOOL active;
@property (nonatomic, weak) UIPanGestureRecognizer *pan;
- (void)trackPan:(UIPanGestureRecognizer *)pan;
@property (nonatomic) CFTimeInterval released;
@property (nonatomic, strong) CADisplayLink *link;
- (void)apply;
- (void)finish;
- (void)releaseStretch;
@end

@implementation LGVolumeHUDStretchState
- (void)apply {
    if (!self.host || !self.active) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.host.clipsToBounds = NO;
    self.host.layer.sublayerTransform = CATransform3DConcat(self.originalTransform,
        LGVolumeHUDStretchTransform(self.amount, CGRectGetHeight(self.host.bounds)));
    [CATransaction commit];
    [(LGVolumeHUDGlassFollower *)objc_getAssociatedObject(self.host, kLGVolumeHUDGlassFollowerKey) start];
}
- (void)finish {
    [self.link invalidate]; self.link = nil;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.host.layer.sublayerTransform = self.originalTransform;
    self.host.clipsToBounds = self.originalClips;
    [CATransaction commit];
    self.amount = 0; self.active = NO;
    [(LGVolumeHUDGlassFollower *)objc_getAssociatedObject(self.host, kLGVolumeHUDGlassFollowerKey) start];
}
- (void)tick:(CADisplayLink *)link {
    CFTimeInterval elapsed = CACurrentMediaTime() - self.released;
    if (!self.host.window || !LGVolumeHUDEnabled() || elapsed >= 0.8) { [self finish]; return; }
    self.amount = self.releaseAmount * LGVolumeHUDReleaseFactor(elapsed);
    [self apply];
}
- (void)trackPan:(UIPanGestureRecognizer *)pan {
    if (!LGVolumeHUDEnabled() || !self.host.window) { [self finish]; return; }
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self.link invalidate]; self.link = nil;
        self.startValue = [(CCUIContinuousSliderView *)self.slider value];
        self.startTranslation = [pan translationInView:self.host.window];
        self.trackingLength = MAX(1.0, CGRectGetHeight(self.host.bounds));
        self.active = YES;
    }
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        CGFloat travel = [pan translationInView:self.host.window].y - self.startTranslation.y;
        self.amount = LGVolumeHUDStretchForValue(self.startValue - travel / self.trackingLength);
        [self apply];
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled ||
               pan.state == UIGestureRecognizerStateFailed) [self releaseStretch];
}
- (void)dealloc { [self.pan removeTarget:self action:@selector(trackPan:)]; }
- (void)releaseStretch {
    if (UIAccessibilityIsReduceMotionEnabled() || fabs(self.amount) < 0.00001) { [self finish]; return; }
    [self.link invalidate];
    self.releaseAmount = self.amount;
    self.released = CACurrentMediaTime();
    self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    self.link.preferredFramesPerSecond = (self.host.window.screen ?: LGMainScreen()).maximumFramesPerSecond;
    [self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
@end

static BOOL LGVolumeHUDUsesStretch(UIView *slider) {
    return LGOSMajorVersion() <= 16 &&
        LGVolumeHUDEnabled() &&
        [NSStringFromClass(slider.window.class) isEqualToString:@"SBHUDWindow"] &&
        [NSStringFromClass(slider.class) hasPrefix:@"SBElastic"] &&
        CGRectGetHeight(slider.bounds) > CGRectGetWidth(slider.bounds);
}

static LGVolumeHUDStretchState *LGVolumeHUDStretchStateForSlider(UIView *slider) {
    LGVolumeHUDStretchState *state = objc_getAssociatedObject(slider, kLGVolumeHUDStretchKey);
    if (state) return state;
    UIView *host = LGAncestorOfClass(slider, NSClassFromString(@"SBElasticSliderMaterialWrapperView")) ?: slider;
    state = [LGVolumeHUDStretchState new];
    state.slider = slider; state.host = host;
    state.originalTransform = host.layer.sublayerTransform;
    state.originalClips = host.clipsToBounds;
    objc_setAssociatedObject(slider, kLGVolumeHUDStretchKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!sLGVolumeHUDStretchStates) sLGVolumeHUDStretchStates = NSHashTable.weakObjectsHashTable;
    [sLGVolumeHUDStretchStates addObject:state];
    return state;
}

static UIPanGestureRecognizer *LGVolumeHUDPan(NSArray<UIView *> *views) {
    for (UIView *view in views.reverseObjectEnumerator)
        for (UIGestureRecognizer *gesture in view.gestureRecognizers)
            if ([gesture isKindOfClass:UIPanGestureRecognizer.class]) return (UIPanGestureRecognizer *)gesture;
    return nil;
}

static void LGInstallVolumeHUDStretch(UIView *slider) {
    if (!LGVolumeHUDUsesStretch(slider)) return;
    LGVolumeHUDStretchState *state = LGVolumeHUDStretchStateForSlider(slider);
    UIPanGestureRecognizer *pan = LGVolumeHUDPan(state.host.superview.subviews) ?: LGVolumeHUDPan(@[slider]);
    if (!pan || pan == state.pan) return;
    [state.pan removeTarget:state action:@selector(trackPan:)];
    state.pan = pan;
    [pan addTarget:state action:@selector(trackPan:)];
}

static void LGVolumeHUDApplyStretch(UIView *slider) {
    LGVolumeHUDStretchState *state = objc_getAssociatedObject(slider, kLGVolumeHUDStretchKey);
    if (!state) return;
    if (!LGVolumeHUDUsesStretch(slider)) [state finish];
    else [state apply];
}

static void LGSetVolumeHUDLegacyMaterialsHidden(UIView *view, UIView *wrapper,
                                               UIView *sliderView, BOOL hidden) {
    if (view == sliderView) {
        for (UIView *subview in view.subviews)
            if ([subview isKindOfClass:NSClassFromString(@"MTMaterialView")])
                LGSetVolumeHUDLegacyMaterialsHidden(subview, wrapper, nil, hidden);
        return;
    }
    if (view != wrapper && [view isKindOfClass:NSClassFromString(@"MTMaterialView")]) {
        LGVolumeHUDSetStockHidden(view, hidden);
        return;
    }
    for (UIView *subview in view.subviews)
        LGSetVolumeHUDLegacyMaterialsHidden(subview, wrapper, sliderView, hidden);
}

static void LGSetVolumeHUDBackgroundMaterialsHidden(UIView *view, BOOL hidden) {
    if ([view isKindOfClass:NSClassFromString(@"MTMaterialView")] &&
        [view.superview isKindOfClass:NSClassFromString(@"MTMaterialShadowView")]) LGVolumeHUDSetStockHidden(view, hidden);
    for (UIView *subview in view.subviews) LGSetVolumeHUDBackgroundMaterialsHidden(subview, hidden);
}

static void LGUpdateVolumeHUDGlass(SBElasticSliderMaterialWrapperView *self) {
    if (!self) return;

    MTMaterialView *base = nil;
    MTMaterialView *cap = nil;
    UIView *shadow = nil;
    UIView *sliderWrapper = nil;
    UIView *sliderView = nil;
    BOOL legacy = LGOSMajorVersion() == 13;
    if (legacy) {
        base = (MTMaterialView *)LGVolumeHUDIvarView(self, "_baseMaterialView");
        cap = (MTMaterialView *)LGVolumeHUDIvarView(self, "_captureOnlyMaterialView");
        shadow = LGVolumeHUDIvarView(self, "_shadowView");
        sliderWrapper = LGVolumeHUDIvarView(self, "_sliderWrapperView");
        sliderView = LGVolumeHUDIvarView(self, "_sliderView");
    } else {
    @try {
        base = [self valueForKey:@"_baseMaterialView"];
        cap = [self valueForKey:@"_captureOnlyMaterialView"];
        shadow = [self valueForKey:@"_shadowView"];
        sliderWrapper = [self valueForKey:@"_sliderWrapperView"];
        sliderView = [self valueForKey:@"_sliderView"];
    } @catch (...) {}
    }
    if (!sliderView)
        sliderView = LGVolumeHUDDescendant(self, NSClassFromString(@"SBElasticVolumeSliderView"));
    if (legacy && !sliderView)
        sliderView = LGVolumeHUDDescendant(self, NSClassFromString(@"SBElasticSliderView"));

    BOOL enabled = LGVolumeHUDEnabled();
    LGVibranceView *vibrance = objc_getAssociatedObject(self, kLGVolumeHUDVibranceKey);
    LGLiveBackdropView *glass = objc_getAssociatedObject(self, kLGVolumeHUDGlassKey);
    if (!enabled) {
        LGVolumeHUDApplyStretch(sliderView);
        [(LGVolumeHUDGlassFollower *)objc_getAssociatedObject(self, kLGVolumeHUDGlassFollowerKey) stop];
        glass.hidden = vibrance.hidden = YES;
    }
    LGSetVolumeHUDLegacyMaterialsHidden(self, self, sliderView, enabled);
    base.hidden = cap.hidden = shadow.hidden = enabled;
    LGSetVolumeHUDBackgroundMaterialsHidden(self, enabled);
    if (!enabled) return;

    BOOL followsPresentation = !legacy && sliderView && self.superview;
    CGRect glassFrame = self.bounds;
    if (!vibrance) {
        vibrance = [[LGVibranceView alloc] initWithFrame:glassFrame];
        objc_setAssociatedObject(self, kLGVolumeHUDVibranceKey, vibrance, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!glass) {
        glass = LGCreateRegisteredGlass(glassFrame, nil, @"VolumeHUD");
        if (!glass) return;
        objc_setAssociatedObject(self, kLGVolumeHUDGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        lgTrackGlass(glass, @"VolumeHUD", self);
    }
    CGFloat radius = MIN(self.bounds.size.width, self.bounds.size.height) * 0.5f;
    if (followsPresentation) {
        LGVolumeHUDGlassFollower *follower = objc_getAssociatedObject(self, kLGVolumeHUDGlassFollowerKey);
        if (!follower) {
            follower = [LGVolumeHUDGlassFollower new];
            follower.wrapper = self;
            objc_setAssociatedObject(self, kLGVolumeHUDGlassFollowerKey, follower, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        follower.slider = sliderView;
        follower.glass = glass;
        follower.vibrance = vibrance;
        [follower start];
    } else {
        if (glass.superview != self) [self insertSubview:glass atIndex:0];
        if (vibrance.superview != self) [self insertSubview:vibrance aboveSubview:glass];
        glass.hidden = vibrance.hidden = NO;
        LGVolumeHUDPlacePill(glass, glassFrame);
        [glass applyFilters];
        LGVolumeHUDPlacePill(vibrance, glassFrame);
    }

    LGVolumeHUDRound(self, radius);
    NSMutableArray<UIView *> *rounded = [NSMutableArray array];
    if (sliderWrapper) [rounded addObject:sliderWrapper];
    if (sliderView) [rounded addObject:sliderView];
    if (LGOSMajorVersion() < 16)
        for (UIView *subview in sliderView.subviews)
            if ([subview isKindOfClass:NSClassFromString(@"MTMaterialView")]) [rounded addObject:subview];
    for (UIView *view in rounded) {
        LGVolumeHUDRound(view, radius);
        view.clipsToBounds = YES;
    }
    LGInstallVolumeHUDStretch(sliderView);
    LGVolumeHUDApplyStretch(sliderView);
}

static void LGVolumeHUDSetCornerFraction(SBElasticSliderView *slider, double fraction) {
    slider.cornerRadiusMinorAxisFraction = fraction;
    if ([slider respondsToSelector:@selector(_updateCornerRadius)]) [slider _updateCornerRadius];
}

static void LGUpdateModernVolumeHUDGlass(SBElasticSliderView *slider) {
    UIView *base = LGVolumeHUDIvarView(slider, "_baseMaterialView");
    UIView *capture = LGVolumeHUDIvarView(slider, "_captureOnlyMaterialView");
    UIView *shadow = LGVolumeHUDIvarView(slider, "_shadowView");
    UIView *track = LGVolumeHUDIvarView(slider, "_backgroundView");
    UIView *host = base.superview;
    CGRect frame = base.frame;
    LGLiveBackdropView *glass = objc_getAssociatedObject(slider, kLGVolumeHUDGlassKey);
    LGVibranceView *vibrance = objc_getAssociatedObject(slider, kLGVolumeHUDVibranceKey);
    BOOL active = LGVolumeHUDEnabled() && slider.window && base && host &&
                  ![host isKindOfClass:UIVisualEffectView.class] &&
                  CGRectGetWidth(frame) >= 30.0 && CGRectGetHeight(frame) >= 2.0;
    BOOL changesFraction = [slider respondsToSelector:@selector(cornerRadiusMinorAxisFraction)] &&
                           [slider respondsToSelector:@selector(setCornerRadiusMinorAxisFraction:)];
    if (active && !glass) {
        glass = LGCreateRegisteredGlass(frame, nil, @"VolumeHUD");
        if (!glass) return;
        glass.userInteractionEnabled = NO;
        objc_setAssociatedObject(slider, kLGVolumeHUDGlassKey, glass,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        lgTrackGlass(glass, @"VolumeHUD", nil);
    }
    if (base) LGVolumeHUDSetStockHidden(base, active);
    if (capture) LGVolumeHUDSetStockHidden(capture, active);
    if (shadow) LGVolumeHUDSetStockHidden(shadow, active);
    NSNumber *trackAlpha = objc_getAssociatedObject(track, kLGVolumeHUDTrackAlphaKey);
    NSNumber *fraction = objc_getAssociatedObject(slider, kLGVolumeHUDSliderFractionKey);
    if (!active) {
        glass.hidden = YES;
        vibrance.hidden = YES;
        if (trackAlpha) {
            track.alpha = trackAlpha.doubleValue;
            objc_setAssociatedObject(track, kLGVolumeHUDTrackAlphaKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
        if (fraction && changesFraction) {
            objc_setAssociatedObject(slider, kLGVolumeHUDSliderFractionKey, nil, OBJC_ASSOCIATION_ASSIGN);
            LGVolumeHUDSetCornerFraction(slider, fraction.doubleValue);
        }
        return;
    }
    if (track) {
        if (!trackAlpha)
            objc_setAssociatedObject(track, kLGVolumeHUDTrackAlphaKey, @(track.alpha),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        track.alpha = 0.0;
    }
    if (changesFraction) {
        double current = slider.cornerRadiusMinorAxisFraction;
        if (fabs(current - 0.5) > 0.001) {
            if (!fraction)
                objc_setAssociatedObject(slider, kLGVolumeHUDSliderFractionKey, @(current),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            LGVolumeHUDSetCornerFraction(slider, 0.5);
        }
    }
    if (!vibrance) {
        vibrance = [[LGVibranceView alloc] initWithFrame:frame];
        objc_setAssociatedObject(slider, kLGVolumeHUDVibranceKey, vibrance,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != host) [host insertSubview:glass aboveSubview:base];
    if (vibrance.superview != host) [host insertSubview:vibrance aboveSubview:glass];
    glass.hidden = vibrance.hidden = NO;
    LGVolumeHUDPlacePill(glass, frame);
    [glass applyFilters];
    LGVolumeHUDPlacePill(vibrance, frame);
}

%group LGModernVolumeHUDHooks

%hook SBElasticSliderView
- (void)didMoveToWindow {
    %orig;
    if (!sLGModernVolumeSliders) sLGModernVolumeSliders = [NSHashTable weakObjectsHashTable];
    [sLGModernVolumeSliders addObject:self];
    LGUpdateModernVolumeHUDGlass(self);
}
- (void)layoutSubviews {
    %orig;
    LGUpdateModernVolumeHUDGlass(self);
}
- (void)layoutElasticContentViews {
    %orig;
    LGUpdateModernVolumeHUDGlass(self);
}
%end

%end

%group LGVolumeHUDHooks

%hook SBElasticSliderMaterialWrapperView

- (instancetype)initWithFrame:(CGRect)frame {
    self = %orig;
    LGUpdateVolumeHUDGlass(self);
    return self;
}

- (instancetype)initWithSliderView:(id)sliderView {
    self = %orig;
    LGUpdateVolumeHUDGlass(self);
    return self;
}

- (void)layoutSubviews {
    %orig;
    LGUpdateVolumeHUDGlass(self);
}

- (void)_setContinuousCornerRadius:(double)radius {
    if (!LGVolumeHUDEnabled()) {
        %orig;
        return;
    }
    CGFloat pillRadius = MIN(self.bounds.size.width, self.bounds.size.height) * 0.5f;
    %orig(pillRadius);
    LGVolumeHUDRound(objc_getAssociatedObject(self, kLGVolumeHUDGlassKey), pillRadius);
    LGVolumeHUDRound(objc_getAssociatedObject(self, kLGVolumeHUDVibranceKey), pillRadius);
}

%end

%end

%ctor {
    if (!LGIsSpringBoardProcess()) return;
    if (LGOSMajorVersion() >= 17 &&
        NSClassFromString(@"SBElasticSliderView")) {
        %init(LGModernVolumeHUDHooks);
    } else {
        %init(LGVolumeHUDHooks);
    }
    lgObservePreferenceReload(^{
        if (!LGVolumeHUDEnabled())
            for (LGVolumeHUDStretchState *state in sLGVolumeHUDStretchStates.allObjects) [state finish];
        for (SBElasticSliderView *slider in sLGModernVolumeSliders.allObjects)
            LGUpdateModernVolumeHUDGlass(slider);
        LGLog(@"VolumeHUD: Preferences reloaded");
    });
}
