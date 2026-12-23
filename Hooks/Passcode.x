#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "../Shared/LGSharedUI.h"
#import <objc/runtime.h>

static const CFTimeInterval kPCMinLightHold = 0.2;

static void *kPCGlassKey          = &kPCGlassKey;
static void *kPCVibranceKey       = &kPCVibranceKey;
static void *kPCBgTintKey         = &kPCBgTintKey;
static void *kPCAnimatorKey       = &kPCAnimatorKey;
static void *kPCHostKey           = &kPCHostKey;
static void *kPCHighlightedKey    = &kPCHighlightedKey;
static void *kPCHighlightBeganKey = &kPCHighlightBeganKey;
static void *kPCReleaseTokenKey   = &kPCReleaseTokenKey;
static void *kPCStockLookKey      = &kPCStockLookKey;
static void *kPCSuppressedKey     = &kPCSuppressedKey;

static BOOL sPasscodeVisible = NO;
static void setPasscodeButtonHighlighted(UIView *button, BOOL highlighted);

static void handlePasscodeBackgroundMaterial(UIView *mat) {
    UIView *host = mat.superview;
    if (!isExactClass(mat, @"MTMaterialView") || !isExactClass(host, @"CSPasscodeBackgroundView") || !lgHostEnabled(@"Passcode")) return;
    UIView *tint = objc_getAssociatedObject(host, kPCBgTintKey);
    if (!tint) {
        tint = [[UIView alloc] initWithFrame:host.bounds];
        tint.userInteractionEnabled = NO;
        tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        tint.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.2];
        [host addSubview:tint];
        objc_setAssociatedObject(host, kPCBgTintKey, tint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    tint.frame = host.bounds;
    [host bringSubviewToFront:tint];
    lgSuppressStock(mat, @"Passcode", YES);
    lgTrackGlass(tint, @"Passcode", nil);
}

// the subview that looks like a faint empty circle
static UIView *pcButtonHost(UIView *button) {
    UIView *existing = objc_getAssociatedObject(button, kPCHostKey);
    if (existing.superview == button && !CGRectIsEmpty(existing.bounds)) return existing;
    UIView *best = nil;
    CGFloat bestScore = CGFLOAT_MAX;
    for (UIView *sub in button.subviews) {
        CGFloat w = CGRectGetWidth(sub.bounds), h = CGRectGetHeight(sub.bounds);
        if (!isExactClass(sub, @"UIView") || w < 40.0 || h < 40.0) continue;
        CGFloat score = fabs(w - h) + fabs(sub.layer.cornerRadius - fmin(w, h) * 0.5) +
            fabs(sub.alpha - 0.15) * 100.0 + sub.subviews.count * 50.0;
        if (score < bestScore) { best = sub; bestScore = score; }
    }
    return best;
}

static void pcStopAnimator(UIView *host) {
    [(UIViewPropertyAnimator *)objc_getAssociatedObject(host, kPCAnimatorKey) stopAnimation:YES];
    objc_setAssociatedObject(host, kPCAnimatorKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static void pcApplyVisualState(UIView *host, BOOL highlighted, BOOL animated) {
    LGVibranceView *vibrance = objc_getAssociatedObject(host, kPCVibranceKey);
    void (^changes)(void) = ^{
        CGFloat scale = highlighted ? 1.16 : 1.0;
        host.transform = CGAffineTransformMakeScale(scale, scale);
        vibrance.alpha = highlighted ? 1.0 : 0.0;
    };
    // continue from wherever the animation is
    CALayer *shown = host.layer.presentationLayer;
    CGAffineTransform current = shown && CATransform3DIsAffine(shown.transform)
        ? CATransform3DGetAffineTransform(shown.transform) : host.transform;
    [vibrance.layer removeAllAnimations];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [host.layer removeAllAnimations];
    host.transform = current;
    [CATransaction commit];
    pcStopAnimator(host);
    if (!animated) { changes(); return; }

    UISpringTimingParameters *timing = [[UISpringTimingParameters alloc] initWithMass:0.8 stiffness:300.0
        damping:highlighted ? 18.0 : 12.0 initialVelocity:highlighted ? CGVectorMake(0.5, 0.5) : CGVectorMake(1.0, 1.0)];
    UIViewPropertyAnimator *animator = [[UIViewPropertyAnimator alloc] initWithDuration:highlighted ? 0.3 : 0.5 timingParameters:timing];
    [animator addAnimations:changes];
    [animator startAnimation];
    objc_setAssociatedObject(host, kPCAnimatorKey, animator, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void pcRemoveGlass(UIView *host) {
    pcStopAnimator(host);
    const void *keys[] = {kPCGlassKey, kPCVibranceKey};
    for (int i = 0; i < 2; i++) {
        [objc_getAssociatedObject(host, keys[i]) removeFromSuperview];
        objc_setAssociatedObject(host, keys[i], nil, OBJC_ASSOCIATION_ASSIGN);
    }
    host.transform = CGAffineTransformIdentity;
    NSArray *look = objc_getAssociatedObject(host, kPCStockLookKey);
    if (!look) return;
    host.backgroundColor = look[0] == NSNull.null ? nil : look[0];
    host.alpha = [look[1] doubleValue];
    host.opaque = [look[2] boolValue];
}

static void injectPasscodeButton(UIView *button) {
    if (!lgHostEnabled(@"Passcode")) return;
    UIView *host = pcButtonHost(button);
    if (!host) return;
    LGInstallSurfaceMotion(button, button.superview, ^BOOL { return lgHostEnabled(@"Passcode"); });
    LGSetSurfacePressScale(button, 1.0);
    __weak UIView *weakButton = button;
    LGSetSurfacePressHandler(button, ^(BOOL pressed) {
        UIView *strongButton = weakButton;
        if (strongButton) setPasscodeButtonHighlighted(strongButton, pressed);
    });

    UIView *previous = objc_getAssociatedObject(button, kPCHostKey);
    if (previous && previous != host) pcRemoveGlass(previous);
    objc_setAssociatedObject(button, kPCHostKey, host, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!objc_getAssociatedObject(host, kPCStockLookKey))
        objc_setAssociatedObject(host, kPCStockLookKey, @[host.backgroundColor ?: (id)NSNull.null, @(host.alpha), @(host.opaque)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    host.backgroundColor = UIColor.clearColor;
    host.alpha = 1.0;
    host.opaque = NO;

    LGLiveBackdropView *glass = objc_getAssociatedObject(host, kPCGlassKey);
    LGVibranceView *vibrance = objc_getAssociatedObject(host, kPCVibranceKey);
    BOOL fresh = !glass;
    if (!glass) {
        glass = LGCreateRegisteredGlass(host.bounds, nil, @"Passcode");
        if (!glass) return;
        objc_setAssociatedObject(host, kPCGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!vibrance) {
        vibrance = [[LGVibranceView alloc] initWithFrame:host.bounds saturation:2.2 contrast:1.08];
        vibrance.brightness = 0.50;
        vibrance.alpha = 0.0;
        objc_setAssociatedObject(host, kPCVibranceKey, vibrance, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != host) [host insertSubview:glass atIndex:0];
    if (vibrance.superview != host) [host insertSubview:vibrance aboveSubview:glass];
    CGFloat radius = fmin(CGRectGetWidth(host.bounds), CGRectGetHeight(host.bounds)) * 0.5;
    for (UIView *view in @[host, glass, vibrance]) {
        if (view != host) {
            view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            view.frame = host.bounds;
            lgTrackGlass(view, @"Passcode", nil);
        }
        view.layer.cornerRadius = radius;
        view.layer.cornerCurve = kCACornerCurveCircular;
        if (view != vibrance) view.layer.masksToBounds = YES;
    }
    [glass applyFilters];

    BOOL highlighted = [objc_getAssociatedObject(button, kPCHighlightedKey) boolValue];
    if (fresh || previous != host) pcApplyVisualState(host, highlighted, NO);
    else vibrance.alpha = highlighted ? 1.0 : 0.0;
}

static void resetPasscodeButton(UIView *button) {
    LGRemoveSurfaceMotion(button);
    UIView *host = objc_getAssociatedObject(button, kPCHostKey) ?: pcButtonHost(button);
    if (!host) return;
    pcRemoveGlass(host);
    objc_setAssociatedObject(button, kPCHostKey, nil, OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(button, kPCHighlightedKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static void setPasscodeButtonHighlighted(UIView *button, BOOL highlighted) {
    if (!lgHostEnabled(@"Passcode")) {
        resetPasscodeButton(button);
        return;
    }
    if (!highlighted && LGSurfaceMotionIsTracking(button)) return;
    UIView *host = objc_getAssociatedObject(button, kPCHostKey) ?: pcButtonHost(button);
    NSNumber *current = objc_getAssociatedObject(button, kPCHighlightedKey);
    if (!host || (current && current.boolValue == highlighted)) return;
    objc_setAssociatedObject(button, kPCHighlightedKey, @(highlighted), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSUInteger token = [objc_getAssociatedObject(button, kPCReleaseTokenKey) unsignedIntegerValue] + 1;
    objc_setAssociatedObject(button, kPCReleaseTokenKey, @(token), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    // quick taps still light up
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval lit = now - [objc_getAssociatedObject(button, kPCHighlightBeganKey) doubleValue];
    if (highlighted) objc_setAssociatedObject(button, kPCHighlightBeganKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (highlighted || lit >= kPCMinLightHold) {
        pcApplyVisualState(host, highlighted, YES);
        return;
    }
    __weak UIView *weakButton = button, *weakHost = host;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((kPCMinLightHold - lit) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *strongButton = weakButton, *strongHost = weakHost;
        if (strongButton && strongHost && [objc_getAssociatedObject(strongButton, kPCReleaseTokenKey) unsignedIntegerValue] == token)
            pcApplyVisualState(strongHost, NO, YES);
    });
}

static void setPasscodeSuppressed(UIView *view, BOOL suppressed) {
    NSArray *stock = objc_getAssociatedObject(view, kPCSuppressedKey);
    if (suppressed && !stock) stock = @[@(view.alpha), @(view.hidden)];
    objc_setAssociatedObject(view, kPCSuppressedKey, suppressed ? stock : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [view.layer removeAllAnimations];
    if (!suppressed) view.hidden = [stock[1] boolValue];
    [UIView animateWithDuration:suppressed ? 0.18 : 0.2 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseInOut
                     animations:^{ view.alpha = suppressed ? 0.0 : stock ? [stock[0] doubleValue] : 1.0; }
                     completion:^(__unused BOOL finished) {
        if (suppressed && sPasscodeVisible) view.hidden = YES;
    }];
}

static void applyPasscodeSuppression(UIView *view) {
    static NSSet<NSString *> *classes;
    if (!classes) classes = [NSSet setWithArray:@[ @"CSQuickActionsButton", @"CSProminentTimeView", @"SBFLockScreenDateView",
        @"PLPlatterView", @"NCNotificationListView", @"NCNotificationCombinedListView", @"NCNotificationShortLookView", @"NCNotificationLongLookView" ]];
    if ([classes containsObject:NSStringFromClass(view.class)]) setPasscodeSuppressed(view, sPasscodeVisible);
    else for (UIView *subview in view.subviews) applyPasscodeSuppression(subview);
}

static void updatePasscodeVisible(BOOL visible) {
    if (!lgHostEnabled(@"Passcode")) visible = NO;
    if (sPasscodeVisible == visible) return;
    sPasscodeVisible = visible;
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIWindow *window in UIApplication.sharedApplication.windows) applyPasscodeSuppression(window);
    });
}

static void updatePasscodeBackground(UIView *view) {
    updatePasscodeVisible(isExactClass(view, @"CSPasscodeBackgroundView") && view.window &&
                          !view.hidden && view.alpha > 0.01);
}

static void restorePasscodeSubtree(UIView *view) {
    if (isExactClass(view, @"SBPasscodeNumberPadButton")) resetPasscodeButton(view);
    if (isExactClass(view, @"CSPasscodeBackgroundView")) {
        [objc_getAssociatedObject(view, kPCBgTintKey) removeFromSuperview];
        objc_setAssociatedObject(view, kPCBgTintKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }
    for (UIView *sub in [view.subviews copy]) restorePasscodeSubtree(sub);
}

%hook MTMaterialView
- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) handlePasscodeBackgroundMaterial((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    handlePasscodeBackgroundMaterial((UIView *)self);
}
%end

%hook UIView
- (void)setAlpha:(CGFloat)alpha {
    %orig(objc_getAssociatedObject(self, kPCGlassKey) && lgHostEnabled(@"Passcode") ? 1.0 : alpha);
}
%end

%hook SBPasscodeNumberPadButton
- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) injectPasscodeButton((UIView *)self);
    else resetPasscodeButton((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    injectPasscodeButton((UIView *)self);
}
- (void)setHighlighted:(BOOL)highlighted {
    %orig;
    setPasscodeButtonHighlighted((UIView *)self, highlighted);
}
%end

%hook CSPasscodeBackgroundView
- (void)didMoveToWindow { %orig; updatePasscodeBackground((UIView *)self); }
- (void)layoutSubviews { %orig; updatePasscodeBackground((UIView *)self); }
- (void)setHidden:(BOOL)hidden { %orig; updatePasscodeBackground((UIView *)self); }
%end

%ctor {
    lgObservePreferenceReload(^{
        if (lgHostEnabled(@"Passcode")) return;
        updatePasscodeVisible(NO);
        for (UIWindow *window in UIApplication.sharedApplication.windows) restorePasscodeSubtree(window);
    });
}
