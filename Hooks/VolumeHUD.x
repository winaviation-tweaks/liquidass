#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "../Shared/LGLiveBackdropView.h"
#import "../Shared/LGGlassKit.h"
#import "../Shared/LGSharedSupport.h"
#import "../Shared/LGFramework.h"

@interface MTMaterialView : UIView
@end

@interface CCUIContinuousSliderView : UIControl
@end

@interface SBElasticSliderView : CCUIContinuousSliderView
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
static const void * const kLGVolumeHUDProbePendingKey = &kLGVolumeHUDProbePendingKey;
static const void * const kLGVolumeHUDTrackAlphaKey = &kLGVolumeHUDTrackAlphaKey;
static const void * const kLGVolumeHUDSliderFractionKey = &kLGVolumeHUDSliderFractionKey;
static NSHashTable<UIView *> *sLGModernVolumeSliders;

static BOOL LGVolumeHUDEnabled(void) {
    return lgHostEnabled(@"VolumeHUD");
}

static BOOL LGVolumeHUDNeedsLegacyMaterialWorkaround(void) {
    return NSProcessInfo.processInfo.operatingSystemVersion.majorVersion < 16;
}

static UIView *LGVolumeHUDDescendant(UIView *view, Class targetClass) {
    if ([view isKindOfClass:targetClass]) return view;
    for (UIView *subview in view.subviews) {
        UIView *found = LGVolumeHUDDescendant(subview, targetClass);
        if (found) return found;
    }
    return nil;
}

static UIView *LGVolumeHUDIvarView(id object, const char *name) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    if (!ivar) return nil;
    const char *type = ivar_getTypeEncoding(ivar);
    if (!type || type[0] != '@') return nil;
    id value = object_getIvar(object, ivar);
    return [value isKindOfClass:UIView.class] ? value : nil;
}

static UIView *LGVolumeHUDDirectChild(UIView *ancestor, UIView *view) {
    for (UIView *candidate = view; candidate; candidate = candidate.superview)
        if (candidate.superview == ancestor) return candidate;
    return nil;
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
        NSNumber *original = objc_getAssociatedObject(view, kLGVolumeHUDMaterialHiddenKey);
        if (hidden) {
            if (!original)
                objc_setAssociatedObject(view, kLGVolumeHUDMaterialHiddenKey, @(view.hidden),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            view.hidden = YES;
        } else if (original) {
            view.hidden = original.boolValue;
            objc_setAssociatedObject(view, kLGVolumeHUDMaterialHiddenKey, nil,
                                     OBJC_ASSOCIATION_ASSIGN);
        }
        return;
    }
    for (UIView *subview in view.subviews)
        LGSetVolumeHUDLegacyMaterialsHidden(subview, wrapper, sliderView, hidden);
}

static void LGSetVolumeHUDBackgroundMaterialsHidden(UIView *view, BOOL hidden) {
    if ([view isKindOfClass:NSClassFromString(@"MTMaterialView")] &&
        [view.superview isKindOfClass:NSClassFromString(@"MTMaterialShadowView")]) {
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
    for (UIView *subview in view.subviews) LGSetVolumeHUDBackgroundMaterialsHidden(subview, hidden);
}

static void LGAppendVolumeHUDMaterialRows(UIView *view, NSString *path,
                                          NSMutableArray<NSString *> *rows) {
    NSString *nextPath = [path stringByAppendingFormat:@"/%@", NSStringFromClass(view.class)];
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 13 ||
        [view isKindOfClass:NSClassFromString(@"MTMaterialView")])
        [rows addObject:[NSString stringWithFormat:@"%@ frame=%@ hidden=%d alpha=%.2f radius=%.2f",
            nextPath, NSStringFromCGRect(view.frame), view.hidden, view.alpha, view.layer.cornerRadius]];
    for (UIView *subview in view.subviews) LGAppendVolumeHUDMaterialRows(subview, nextPath, rows);
}

static void LGScheduleVolumeHUDProbe(UIView *wrapper) {
    if (!LGDebugLoggingEnabled() || [objc_getAssociatedObject(wrapper, kLGVolumeHUDProbePendingKey) boolValue]) return;
    objc_setAssociatedObject(wrapper, kLGVolumeHUDProbePendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        objc_setAssociatedObject(wrapper, kLGVolumeHUDProbePendingKey, nil, OBJC_ASSOCIATION_ASSIGN);
        if (!wrapper.window) return;
        NSMutableArray<NSString *> *rows = [NSMutableArray array];
        LGAppendVolumeHUDMaterialRows(wrapper, @"", rows);
        LGLog(@"[VolumeHUD probe] wrapper=%@ bounds=%@ materials=[%@]",
              NSStringFromClass(wrapper.class), NSStringFromCGRect(wrapper.bounds),
              [rows componentsJoinedByString:@" | "]);
    });
}

static void LGUpdateVolumeHUDGlass(SBElasticSliderMaterialWrapperView *self) {
    if (!self) return;

    MTMaterialView *base = nil;
    MTMaterialView *cap = nil;
    UIView *shadow = nil;
    UIView *sliderWrapper = nil;
    UIView *sliderView = nil;
    BOOL legacy = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 13;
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

    if (!LGVolumeHUDEnabled()) {
        if (legacy) LGSetVolumeHUDLegacyMaterialsHidden(self, self, sliderView, NO);
        LGLiveBackdropView *existing = objc_getAssociatedObject(self, kLGVolumeHUDGlassKey);
        if (existing) existing.hidden = YES;
        LGVibranceView *existingVib = objc_getAssociatedObject(self, kLGVolumeHUDVibranceKey);
        if (existingVib) existingVib.hidden = YES;
        if (base) base.hidden = NO;
        if (cap) cap.hidden = NO;
        if (shadow) shadow.hidden = NO;
        LGSetVolumeHUDBackgroundMaterialsHidden(self, NO);
        return;
    }

    if (legacy) LGSetVolumeHUDLegacyMaterialsHidden(self, self, sliderView, YES);
    if (base) base.hidden = YES;
    if (cap) cap.hidden = YES;
    if (shadow) shadow.hidden = YES;
    LGSetVolumeHUDBackgroundMaterialsHidden(self, YES);

    LGVibranceView *vibrance = objc_getAssociatedObject(self, kLGVolumeHUDVibranceKey);
    if (!vibrance) {
        vibrance = [[LGVibranceView alloc] initWithFrame:self.bounds];
        if (vibrance) {
            objc_setAssociatedObject(self, kLGVolumeHUDVibranceKey, vibrance, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            UIView *above = legacy
                ? LGVolumeHUDDirectChild(self, sliderWrapper ?: sliderView) : sliderWrapper;
            if (above) {
                [self insertSubview:vibrance belowSubview:above];
            } else if (legacy) {
                [self insertSubview:vibrance atIndex:0];
            } else {
                [self addSubview:vibrance];
            }
        }
    }

    LGLiveBackdropView *glass = objc_getAssociatedObject(self, kLGVolumeHUDGlassKey);
    if (!glass) {
        glass = LGCreateRegisteredGlass(self.bounds, nil, @"VolumeHUD");
        if (!glass) return;
        objc_setAssociatedObject(self, kLGVolumeHUDGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        lgTrackGlass(glass, @"VolumeHUD", self);

        [self insertSubview:glass atIndex:0];
    }
    if (legacy && vibrance && glass.superview == self && vibrance.superview == self &&
        [self.subviews indexOfObject:glass] > [self.subviews indexOfObject:vibrance])
        [self insertSubview:glass belowSubview:vibrance];

    CGFloat radius = MIN(self.bounds.size.width, self.bounds.size.height) * 0.5f;

    glass.hidden = NO;
    glass.frame = self.bounds;
    glass.layer.cornerRadius = radius;
    if (@available(iOS 13.0, *)) {
        glass.layer.cornerCurve = kCACornerCurveContinuous;
    }
    glass.layer.masksToBounds = YES;
    [glass applyFilters];

    if (vibrance) {
        vibrance.hidden = NO;
        vibrance.frame = self.bounds;
        vibrance.layer.cornerRadius = radius;
        if (@available(iOS 13.0, *)) {
            vibrance.layer.cornerCurve = kCACornerCurveContinuous;
        }
        vibrance.layer.masksToBounds = YES;
    }

    self.layer.cornerRadius = radius;
    if (@available(iOS 13.0, *)) {
        self.layer.cornerCurve = kCACornerCurveContinuous;
    }

    if (sliderWrapper) {
        sliderWrapper.layer.cornerRadius = radius;
        if (@available(iOS 13.0, *)) {
            sliderWrapper.layer.cornerCurve = kCACornerCurveContinuous;
        }
        sliderWrapper.layer.masksToBounds = YES;
    }

    if (sliderView) {
        sliderView.layer.cornerRadius = radius;
        if (@available(iOS 13.0, *)) {
            sliderView.layer.cornerCurve = kCACornerCurveContinuous;
        }
        sliderView.layer.masksToBounds = YES;
        if (LGVolumeHUDNeedsLegacyMaterialWorkaround()) {
            for (UIView *subview in sliderView.subviews) {
                if (![subview isKindOfClass:NSClassFromString(@"MTMaterialView")]) continue;
                subview.layer.cornerRadius = radius;
                subview.layer.cornerCurve = kCACornerCurveContinuous;
                subview.layer.masksToBounds = YES;
            }
        }
    }
    LGScheduleVolumeHUDProbe(self);
}

static void LGUpdateModernVolumeHUDGlass(UIView *slider) {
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
    SEL fractionGetter = NSSelectorFromString(@"cornerRadiusMinorAxisFraction");
    SEL fractionSetter = NSSelectorFromString(@"setCornerRadiusMinorAxisFraction:");
    SEL updateRadius = NSSelectorFromString(@"_updateCornerRadius");
    BOOL changesFraction = [slider respondsToSelector:fractionGetter] &&
                           [slider respondsToSelector:fractionSetter];
    if (active && !glass) {
        glass = LGCreateRegisteredGlass(frame, nil, @"VolumeHUD");
        if (!glass) return;
        glass.userInteractionEnabled = NO;
        objc_setAssociatedObject(slider, kLGVolumeHUDGlassKey, glass,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        lgTrackGlass(glass, @"VolumeHUD", nil);
    }
    for (id material in @[base ?: NSNull.null, capture ?: NSNull.null, shadow ?: NSNull.null]) {
        if (![material isKindOfClass:UIView.class]) continue;
        NSNumber *original = objc_getAssociatedObject(material, kLGVolumeHUDMaterialHiddenKey);
        if (active) {
            if (!original)
                objc_setAssociatedObject(material, kLGVolumeHUDMaterialHiddenKey,
                                         @(((UIView *)material).hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ((UIView *)material).hidden = YES;
        } else if (original) {
            ((UIView *)material).hidden = original.boolValue;
            objc_setAssociatedObject(material, kLGVolumeHUDMaterialHiddenKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
    }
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
            ((void (*)(id, SEL, double))objc_msgSend)(slider, fractionSetter, fraction.doubleValue);
            if ([slider respondsToSelector:updateRadius])
                ((void (*)(id, SEL))objc_msgSend)(slider, updateRadius);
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
        double current = ((double (*)(id, SEL))objc_msgSend)(slider, fractionGetter);
        if (fabs(current - 0.5) > 0.001) {
            if (!fraction)
                objc_setAssociatedObject(slider, kLGVolumeHUDSliderFractionKey, @(current),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ((void (*)(id, SEL, double))objc_msgSend)(slider, fractionSetter, 0.5);
            if ([slider respondsToSelector:updateRadius])
                ((void (*)(id, SEL))objc_msgSend)(slider, updateRadius);
        }
    }
    if (!vibrance) {
        vibrance = [[LGVibranceView alloc] initWithFrame:frame];
        objc_setAssociatedObject(slider, kLGVolumeHUDVibranceKey, vibrance,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != host) [host insertSubview:glass aboveSubview:base];
    if (vibrance.superview != host) [host insertSubview:vibrance aboveSubview:glass];
    CGFloat radius = MIN(CGRectGetWidth(frame), CGRectGetHeight(frame)) * 0.5;
    glass.hidden = NO;
    glass.frame = frame;
    glass.layer.cornerRadius = radius;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.layer.masksToBounds = YES;
    [glass applyFilters];
    vibrance.hidden = NO;
    vibrance.frame = frame;
    vibrance.layer.cornerRadius = radius;
    vibrance.layer.cornerCurve = kCACornerCurveContinuous;
    vibrance.layer.masksToBounds = YES;
    LGScheduleVolumeHUDProbe(slider);
}

%group LGModernVolumeHUDHooks

%hook SBElasticSliderView
- (void)didMoveToWindow {
    %orig;
    if (!sLGModernVolumeSliders) sLGModernVolumeSliders = [NSHashTable weakObjectsHashTable];
    [sLGModernVolumeSliders addObject:(UIView *)self];
    LGUpdateModernVolumeHUDGlass((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    LGUpdateModernVolumeHUDGlass((UIView *)self);
}
%end

%end

%group LGVolumeHUDHooks

%hook SBElasticSliderMaterialWrapperView

- (instancetype)initWithFrame:(CGRect)frame {
    self = %orig;
    if (self) {
        LGUpdateVolumeHUDGlass(self);
    }
    return self;
}

- (instancetype)initWithSliderView:(id)sliderView {
    self = %orig;
    if (self) {
        LGUpdateVolumeHUDGlass(self);
    }
    return self;
}

- (void)layoutSubviews {
    %orig;
    LGUpdateVolumeHUDGlass(self);
}

- (void)_setContinuousCornerRadius:(double)radius {
    if (LGVolumeHUDEnabled()) {
        CGFloat pillRadius = MIN(self.bounds.size.width, self.bounds.size.height) * 0.5f;
        %orig((double)pillRadius);
        LGLiveBackdropView *glass = objc_getAssociatedObject(self, kLGVolumeHUDGlassKey);
        if (glass) {
            glass.layer.cornerRadius = pillRadius;
            if (@available(iOS 13.0, *)) {
                glass.layer.cornerCurve = kCACornerCurveContinuous;
            }
        }
        LGVibranceView *vibrance = objc_getAssociatedObject(self, kLGVolumeHUDVibranceKey);
        if (vibrance) {
            vibrance.layer.cornerRadius = pillRadius;
            if (@available(iOS 13.0, *)) {
                vibrance.layer.cornerCurve = kCACornerCurveContinuous;
            }
        }
    } else {
        %orig;
    }
}

%end

%end

%ctor {
    if (!LGIsSpringBoardProcess()) return;
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 17 &&
        NSClassFromString(@"SBElasticSliderView")) {
        %init(LGModernVolumeHUDHooks);
    } else {
        %init(LGVolumeHUDHooks);
    }
    lgObservePreferenceReload(^{
        for (UIView *slider in sLGModernVolumeSliders.allObjects)
            LGUpdateModernVolumeHUDGlass(slider);
        LGLog(@"VolumeHUD: Preferences reloaded");
    });
}
