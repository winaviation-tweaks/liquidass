#import "../Shared/LGSharedDefs.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "../Shared/LGSharedUI.h"

typedef NS_ENUM(NSInteger, LGCoverSheetMode) {
    LGCoverSheetModeIdle,
    LGCoverSheetModePresentingGlass,
    LGCoverSheetModeDismissing
};

static LGCoverSheetMode sLGCoverSheetMode = LGCoverSheetModeIdle;
static NSHashTable<UIView *> *sLGCoverSheetPanels;
static NSHashTable<UIViewController *> *sLGCoverSheetWallpaperControllers;
#if !TARGET_OS_SIMULATOR
static CADisplayLink *sLGCoverSheetDisplayLink;
#endif
static const void *kLGCoverSheetGlassKey = &kLGCoverSheetGlassKey;
static const void *kLGCoverSheetWallpaperSnapshotKey =
    &kLGCoverSheetWallpaperSnapshotKey;
static const void *kLGCoverSheetOriginalStateKey = &kLGCoverSheetOriginalStateKey; // panel -> [hidden, alpha]
static const void *kLGCoverSheetFadeKey = &kLGCoverSheetFadeKey;
static const void *kLGCoverSheetBorderKey = &kLGCoverSheetBorderKey;
static BOOL sLGCoverSheetCommitEndPresented;
static BOOL sLGCoverSheetCancellingPresentation;
static BOOL sLGCoverSheetCancellingDismissal;
static BOOL sLGCoverSheetLockedPasscodeTriggered;
static BOOL sLGCoverSheetLockedHandoffActive;
static BOOL sLGCoverSheetLockedRollbackCommitted;
static BOOL sLGCoverSheetLockedFirstRollbackDidEnd;
static __weak id sLGCoverSheetLockedHandoffManager;
static __weak UIView *sLGCoverSheetLockedVisualPinView; // only set while pinned
static CATransform3D sLGCoverSheetLockedVisualPinBaseTransform;
static CGPoint sLGCoverSheetLockedVisualPinOrigin;
static CGPoint sLGCoverSheetLockedVisualPinOffset;
static NSMutableArray<NSArray *> *sLGCoverSheetLockedBranchPins; // [view, original transform]
static BOOL sLGCoverSheetLockedBranchPinSawPasscodeVisible;
static BOOL sLGCoverSheetLastKnownLocked;
static dispatch_block_t sLGCoverSheetDeferredDismissalCommit;
static const CFTimeInterval kLGCoverSheetHandoffDuration = 0.20;

static UIDeviceOrientation sLGCoverSheetLastLandscapeOrientation =
    UIDeviceOrientationLandscapeLeft;
static UIDeviceOrientation sLGCoverSheetLastPortraitOrientation =
    UIDeviceOrientationPortrait;

static UIDeviceOrientation LGCoverSheetDeviceOrientation(UIView *view) {
    UIDeviceOrientation device = UIDevice.currentDevice.orientation;
    UIInterfaceOrientation scene = view.window.windowScene.interfaceOrientation;
    CGRect bounds = view.bounds;
    BOOL wide = CGRectGetWidth(bounds) > CGRectGetHeight(bounds);
    UIDeviceOrientation resolved = UIDeviceOrientationUnknown;
    NSString *source = @"fixed-space";
    if (view.window) {
        id<UICoordinateSpace> fixed = view.window.screen.fixedCoordinateSpace;
        CGPoint origin = [view convertPoint:bounds.origin toCoordinateSpace:fixed];
        CGPoint right = [view convertPoint:CGPointMake(CGRectGetMaxX(bounds), CGRectGetMinY(bounds)) toCoordinateSpace:fixed];
        CGPoint down = [view convertPoint:CGPointMake(CGRectGetMinX(bounds), CGRectGetMaxY(bounds)) toCoordinateSpace:fixed];
        CGPoint x = CGPointMake(right.x - origin.x, right.y - origin.y), y = CGPointMake(down.x - origin.x, down.y - origin.y);
        if (fabs(x.x) > fabs(x.y) && fabs(y.y) > fabs(y.x)) {
            if (x.x < 0.0 && y.y < 0.0) resolved = UIDeviceOrientationPortraitUpsideDown;
            else if (x.x > 0.0 && y.y > 0.0) resolved = UIDeviceOrientationPortrait;
        }
    }
    if (!resolved && wide && UIDeviceOrientationIsLandscape(device)) { resolved = device; source = @"landscape-bounds-device"; }
    if (!resolved && UIInterfaceOrientationIsPortrait(scene)) {
        resolved = scene == UIInterfaceOrientationPortrait ? UIDeviceOrientationPortrait : UIDeviceOrientationPortraitUpsideDown;
        source = @"window-scene";
    }
    if (!resolved && UIDeviceOrientationIsValidInterfaceOrientation(device)) { resolved = device; source = @"device"; }
    if (!resolved) {
        resolved = wide ? sLGCoverSheetLastLandscapeOrientation : sLGCoverSheetLastPortraitOrientation;
        source = @"remembered-fallback";
    }
    if (UIDeviceOrientationIsLandscape(resolved)) sLGCoverSheetLastLandscapeOrientation = resolved;
    else sLGCoverSheetLastPortraitOrientation = resolved;

    static NSArray *logged;
    NSArray *now = @[ source, @(resolved), @(device), @(scene) ];
    if (![now isEqual:logged]) {
        logged = now;
        LGLog(@"[coversheet-orientation] source=%@ resolved=%ld device=%ld scene=%ld bounds=%@ window=%@", source, (long)resolved,
              (long)device, (long)scene, NSStringFromCGRect(bounds), NSStringFromCGRect(view.window.bounds));
    }
    return resolved;
}

// NO off the main thread, `again` runs on main instead
static BOOL LGCoverSheetOnMain(dispatch_block_t again) {
    if (NSThread.isMainThread) return YES;
    dispatch_async(dispatch_get_main_queue(), again);
    return NO;
}

static BOOL LGCoverSheetEnabled(void) {
    return lgHostEnabled(@"CoverSheet");
}

static BOOL LGCoverSheetUsesLegacyLockedDismissal(void) {
    return LGOSMajorVersion() < 26;
}

static BOOL LGCoverSheetIsEffectivelyLocked(id manager) {
    if (!manager) return NO;
    if (![NSThread isMainThread]) {
        return sLGCoverSheetLastKnownLocked;
    }
    SEL selector = NSSelectorFromString(@"_isEffectivelyLocked");
    if (![manager respondsToSelector:selector]) return NO;
    BOOL locked = ((BOOL (*)(id, SEL))objc_msgSend)(manager, selector);
    sLGCoverSheetLastKnownLocked = locked;
    return locked;
}

static BOOL LGCoverSheetShouldRelaxLockedGate(id manager) {
    return LGCoverSheetEnabled() &&
           LGCoverSheetUsesLegacyLockedDismissal() &&
           LGCoverSheetIsEffectivelyLocked(manager);
}

static void LGCoverSheetSetPinTransform(UIView *view, CATransform3D transform) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    view.layer.sublayerTransform = transform;
    [CATransaction commit];
}

static void LGCoverSheetReleaseLockedVisualPin(void) {
    if (!LGCoverSheetOnMain(^{ LGCoverSheetReleaseLockedVisualPin(); })) return;
    if (sLGCoverSheetLockedVisualPinView)
        LGCoverSheetSetPinTransform(sLGCoverSheetLockedVisualPinView, sLGCoverSheetLockedVisualPinBaseTransform);
    sLGCoverSheetLockedVisualPinView = nil;
}

static UIView *LGCoverSheetSlidingControllerView(id controller) {
    return [controller isKindOfClass:UIViewController.class] ? ((UIViewController *)controller).view : nil;
}

static void LGCoverSheetBeginLockedVisualPin(id controller, CGRect coverSheetFrame) {
    if (!LGCoverSheetOnMain(^{ LGCoverSheetBeginLockedVisualPin(controller, coverSheetFrame); })) return;
    if (sLGCoverSheetLockedVisualPinView) return;
    UIView *view = LGCoverSheetSlidingControllerView(controller);
    if (!view) {
        LGLog(@"[coversheet-unlock] visual pin unavailable controller=%@", NSStringFromClass([controller class]));
        return;
    }
    sLGCoverSheetLockedVisualPinView = view;
    sLGCoverSheetLockedVisualPinBaseTransform = view.layer.sublayerTransform;
    sLGCoverSheetLockedVisualPinOrigin = coverSheetFrame.origin;
    sLGCoverSheetLockedVisualPinOffset = CGPointZero;
}

static void LGCoverSheetUpdateLockedVisualPin(CGRect coverSheetFrame) {
    if (!LGCoverSheetOnMain(^{ LGCoverSheetUpdateLockedVisualPin(coverSheetFrame); })) return;
    if (!sLGCoverSheetLockedVisualPinView) return;
    CGPoint offset = CGPointMake(sLGCoverSheetLockedVisualPinOrigin.x - coverSheetFrame.origin.x,
                                 sLGCoverSheetLockedVisualPinOrigin.y - coverSheetFrame.origin.y);
    sLGCoverSheetLockedVisualPinOffset = offset;
    LGCoverSheetSetPinTransform(sLGCoverSheetLockedVisualPinView,
        CATransform3DTranslate(sLGCoverSheetLockedVisualPinBaseTransform, offset.x, offset.y, 0.0));
}

static void LGCoverSheetReleaseLockedBranchPins(void) {
    if (!LGCoverSheetOnMain(^{ LGCoverSheetReleaseLockedBranchPins(); })) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSArray *pin in sLGCoverSheetLockedBranchPins) ((UIView *)pin[0]).layer.transform = [pin[1] CATransform3DValue];
    [CATransaction commit];
    sLGCoverSheetLockedBranchPins = nil;
    sLGCoverSheetLockedBranchPinSawPasscodeVisible = NO;
}

static void LGCoverSheetPinEverythingExceptPasscodePath(UIView *root, CGPoint offset) {
    BOOL (^isPasscode)(UIView *) = ^BOOL(UIView *view) {
        return [NSStringFromClass(view.class) rangeOfString:@"Passcode" options:NSCaseInsensitiveSearch].location != NSNotFound;
    };
    for (UIView *child in root.subviews) {
        if (isPasscode(child)) continue;
        if (LGFindDescendant(child, isPasscode)) {
            LGCoverSheetPinEverythingExceptPasscodePath(child, offset);
            continue;
        }
        CATransform3D original = child.layer.transform;
        [sLGCoverSheetLockedBranchPins addObject:@[ child, [NSValue valueWithCATransform3D:original] ]];
        [child.layer removeAnimationForKey:@"transform"];
        child.layer.transform = CATransform3DTranslate(original, offset.x, offset.y, 0.0);
    }
}

static NSUInteger LGCoverSheetTransferRootPinToNonPasscodeBranches(id controller) {
    if (!sLGCoverSheetLockedVisualPinView) return 0;
    UIView *root = LGCoverSheetSlidingControllerView(controller);
    UIView *coverSheet = isExactClass(root, @"CSCoverSheetView") ? root : LGFindDescendantNamed(root, @"CSCoverSheetView");
    CGPoint offset = sLGCoverSheetLockedVisualPinOffset;
    if (!coverSheet || (fabs(offset.x) < 0.5 && fabs(offset.y) < 0.5)) {
        LGLog(@"[coversheet-unlock] branch pin unavailable: view=%@ offset=%@", coverSheet, NSStringFromCGPoint(offset));
        return 0;
    }
    LGCoverSheetReleaseLockedBranchPins();
    sLGCoverSheetLockedBranchPins = [NSMutableArray array];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    LGCoverSheetPinEverythingExceptPasscodePath(coverSheet, offset);
    [CATransaction commit];
    return sLGCoverSheetLockedBranchPins.count;
}

static BOOL LGCoverSheetViewEffectivelyVisible(UIView *view) {
    if (!view.window) return NO;
    for (; view; view = view.superview)
        if (view.hidden || view.alpha <= 0.01) return NO;
    return YES;
}

static BOOL LGCoverSheetPasscodeModelVisible(void) {
    for (UIWindow *window in UIApplication.sharedApplication.windows)
        if (LGFindDescendant(window, ^BOOL(UIView *view) {
            return (isExactClass(view, @"CSPasscodeBackgroundView") || isExactClass(view, @"SBUIPasscodeLockViewSimpleFixedDigitKeypad")) &&
                   LGCoverSheetViewEffectivelyVisible(view);
        })) return YES;
    return NO;
}

static void LGCoverSheetWatchBranchPinsForPasscodeDismissal(void) {
    if (!sLGCoverSheetLockedBranchPins.count) return;
    if (LGCoverSheetPasscodeModelVisible()) sLGCoverSheetLockedBranchPinSawPasscodeVisible = YES;
    else if (sLGCoverSheetLockedBranchPinSawPasscodeVisible) {
        LGCoverSheetReleaseLockedBranchPins();
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        LGCoverSheetWatchBranchPinsForPasscodeDismissal();
    });
}

static void LGCoverSheetEndLockedHandoff(void) {
    sLGCoverSheetLockedHandoffActive = NO;
    sLGCoverSheetLockedRollbackCommitted = NO;
    sLGCoverSheetLockedFirstRollbackDidEnd = NO;
    sLGCoverSheetLockedHandoffManager = nil;
}

static void LGCoverSheetResetLockedHandoff(void) {
    LGCoverSheetReleaseLockedBranchPins();
    LGCoverSheetReleaseLockedVisualPin();
    sLGCoverSheetLockedPasscodeTriggered = NO;
    LGCoverSheetEndLockedHandoff();
}

static void LGCoverSheetRequestLockedPasscode(id manager) {
    BOOL relax = LGCoverSheetShouldRelaxLockedGate(manager);
    if (!relax || sLGCoverSheetLockedPasscodeTriggered) {
        LGLog(@"[coversheet-unlock] skipped relax=%d alreadyTriggered=%d", relax, sLGCoverSheetLockedPasscodeTriggered);
        return;
    }

    SEL selector = NULL;
    for (NSString *name in @[@"_notifyDelegateRequestsUnlock",
                             @"_requestUnlockWithPasscode",
                             @"notifyDelegateRequestsUnlock",
                             @"_notifyDelegateRequestsUnlockWithIntent:"]) {
        SEL candidate = NSSelectorFromString(name);
        if ([manager respondsToSelector:candidate]) { selector = candidate; break; }
    }
    if (!selector) {
        LGLog(@"[coversheet-unlock] passcode request unavailable manager=%@ (%@)",
              NSStringFromClass([manager class]),
              UIDevice.currentDevice.systemVersion);
        return;
    }
    LGLog(@"[coversheet-unlock] requesting passcode via %@", NSStringFromSelector(selector));

    sLGCoverSheetLockedPasscodeTriggered = YES;
    sLGCoverSheetLockedHandoffActive = NO;
    sLGCoverSheetLockedRollbackCommitted = NO;
    if ([NSStringFromSelector(selector) hasSuffix:@":"])
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(manager, selector, 0);
    else
        ((void (*)(id, SEL))objc_msgSend)(manager, selector);
}

static BOOL LGCoverSheetUsesGlass(void) {
    return sLGCoverSheetMode != LGCoverSheetModeIdle;
}

static LGLiveBackdropView *LGCoverSheetGlass(UIView *panel) {
    return objc_getAssociatedObject(panel, kLGCoverSheetGlassKey);
}

static void LGCoverSheetConsumeDeferredDismissalCommit(void) {
    dispatch_block_t commit = sLGCoverSheetDeferredDismissalCommit;
    sLGCoverSheetDeferredDismissalCommit = nil;
    if (commit) commit();
}

static UIView *LGCoverSheetWallpaperSnapshot(UIView *panel) {
    return objc_getAssociatedObject(panel, kLGCoverSheetWallpaperSnapshotKey);
}

static void LGCoverSheetRemoveWallpaperSnapshot(UIView *panel) {
    [LGCoverSheetWallpaperSnapshot(panel) removeFromSuperview];
    objc_setAssociatedObject(panel, kLGCoverSheetWallpaperSnapshotKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static void LGCoverSheetRemoveGlass(UIView *panel) {
    [LGCoverSheetGlass(panel) removeFromSuperview];
    objc_setAssociatedObject(panel, kLGCoverSheetGlassKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static void LGCoverSheetMatchViewGeometry(UIView *destination, UIView *source, UIView *container) {
    CGRect bounds = source.bounds;
    CGFloat width = CGRectGetWidth(bounds), height = CGRectGetHeight(bounds);
    if (width <= 0.0 || height <= 0.0) return;
    CGPoint origin = [source convertPoint:bounds.origin toView:container];
    CGPoint right = [source convertPoint:CGPointMake(CGRectGetMaxX(bounds), CGRectGetMinY(bounds)) toView:container];
    CGPoint down = [source convertPoint:CGPointMake(CGRectGetMinX(bounds), CGRectGetMaxY(bounds)) toView:container];
    destination.bounds = bounds;
    destination.center = [source convertPoint:CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds)) toView:container];
    destination.transform = CGAffineTransformMake((right.x - origin.x) / width, (right.y - origin.y) / width,
                                                  (down.x - origin.x) / height, (down.y - origin.y) / height, 0.0, 0.0);
}

static void LGCoverSheetCaptureWallpaperSnapshots(void) {
    // topmost visible wallpaper, or the panel
    UIView *wallpaper = nil;
    for (UIViewController *controller in sLGCoverSheetWallpaperControllers.allObjects) {
        UIView *view = controller.viewIfLoaded;
        if (!view.window || view.hidden || view.alpha <= 0.001) continue;
        if (!wallpaper || view.window.windowLevel > wallpaper.window.windowLevel) wallpaper = view;
    }
    for (UIView *panel in sLGCoverSheetPanels.allObjects) {
        UIView *parent = panel.superview;
        if (!parent || !panel.window) continue;
        LGCoverSheetRemoveWallpaperSnapshot(panel);
        UIView *source = wallpaper ?: panel;
        UIView *snapshot = [source snapshotViewAfterScreenUpdates:NO];
        if (!snapshot) continue;
        LGCoverSheetMatchViewGeometry(snapshot, source, parent);
        snapshot.autoresizingMask = UIViewAutoresizingNone;
        snapshot.userInteractionEnabled = NO;
        [parent insertSubview:snapshot belowSubview:panel];
        objc_setAssociatedObject(panel, kLGCoverSheetWallpaperSnapshotKey, snapshot, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void LGCoverSheetFade(UIView *view, CGFloat from, CGFloat to, NSString *key) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    view.alpha = to;
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @(from);
    fade.toValue = @(to);
    fade.duration = kLGCoverSheetHandoffDuration;
    fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [view.layer addAnimation:fade forKey:key];
    [CATransaction commit];
}

static BOOL LGCoverSheetUpdateBottomCornerMask(LGLiveBackdropView *glass) {
    CGRect bounds = glass.bounds;
    if (CGRectIsEmpty(bounds)) return NO;
    // the layer transform rotates this local bottom edge into place
    CAShapeLayer *mask = (CAShapeLayer *)glass.layer.mask;
    CAShapeLayer *border = objc_getAssociatedObject(glass, kLGCoverSheetBorderKey);
    if (!border) {
        glass.layer.mask = mask = [CAShapeLayer layer];
        border = [CAShapeLayer layer];
        border.fillColor = UIColor.clearColor.CGColor;
        border.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.42].CGColor;
        objc_setAssociatedObject(glass, kLGCoverSheetBorderKey, border, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [glass.layer addSublayer:border];
    }
    CGFloat radius = MAX(0.0, LG_prefFloat(@"CoverSheet.CornerRadius", LGDefaultDisplayCornerRadius()));
    CGPathRef path = [UIBezierPath bezierPathWithRoundedRect:bounds byRoundingCorners:UIRectCornerBottomLeft | UIRectCornerBottomRight
                                                 cornerRadii:CGSizeMake(radius, radius)].CGPath;
    BOOL hideBorder = LGGlassRimModeForFilterType(glass.lgFilterType) != LGGlassRimModeBorder;
    if (border.hidden == hideBorder && CGRectEqualToRect(mask.frame, bounds) && mask.path && CGPathEqualToPath(mask.path, path)) return NO;

    CGFloat scale = glass.window.screen.scale ?: LGMainScreen().scale;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    mask.frame = border.frame = bounds;
    mask.path = border.path = path;
    border.contentsScale = scale;
    border.lineWidth = 1.0 / MAX(scale, 1.0);
    border.hidden = hideBorder;
    [CATransaction commit];
    return YES;
}

static BOOL LGCoverSheetIsWide(CGRect rect) { return CGRectGetWidth(rect) > CGRectGetHeight(rect); }

static LGLiveBackdropView *LGCoverSheetEnsureGlass(UIView *panel) {
    if (!panel.superview) return nil;
    LGLiveBackdropView *glass = LGCoverSheetGlass(panel);
    if (glass && !CGRectIsEmpty(glass.bounds) && !CGRectIsEmpty(panel.bounds) &&
        LGCoverSheetIsWide(glass.bounds) != LGCoverSheetIsWide(panel.bounds)) {
        LGCoverSheetRemoveGlass(panel);
        glass = nil;
    }
    if (!glass) {
        glass = LGCreateRegisteredGlass(panel.frame, nil, @"CoverSheet");
        if (!glass) return nil;
        glass.autoresizingMask = UIViewAutoresizingNone;
        glass.layer.cornerRadius = 0.0;
        glass.layer.masksToBounds = NO;
        glass.hidden = YES;
        objc_setAssociatedObject(panel, kLGCoverSheetGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [panel.superview insertSubview:glass belowSubview:panel];
    return glass;
}

static void LGCoverSheetSyncGlassGeometry(UIView *panel, LGLiveBackdropView *glass, BOOL fromMotionTick, BOOL useModelGeometry) {
    if (glass.superview != panel.superview) return;

    // presentation geometry keeps the glass attached during interactive pulls
    CALayer *source = useModelGeometry ? panel.layer : (panel.layer.presentationLayer ?: panel.layer);
    if (LGCoverSheetIsWide(panel.layer.bounds) != LGCoverSheetIsWide(source.bounds)) source = panel.layer;
    CALayer *layer = glass.layer;
    BOOL changed = !CGPointEqualToPoint(layer.anchorPoint, source.anchorPoint) || !CGRectEqualToRect(layer.bounds, source.bounds) ||
                   !CGPointEqualToPoint(layer.position, source.position) || !CATransform3DEqualToTransform(layer.transform, source.transform);
    if (changed) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        layer.anchorPoint = source.anchorPoint;
        layer.bounds = source.bounds;
        layer.position = source.position;
        layer.transform = source.transform;
        [CATransaction commit];
    }
    changed |= LGCoverSheetUpdateBottomCornerMask(glass);
    if (!LGCoverSheetUsesGlass()) return;
#if !TARGET_OS_SIMULATOR
    if ((changed || !fromMotionTick) && NSThread.isMainThread) [CATransaction flush];
#endif

    CGPoint origin = glass.frame.origin;
    if (glass.window) {
        CGPoint windowOrigin = [glass convertPoint:glass.window.bounds.origin fromView:glass.window];
        origin = CGPointMake(-windowOrigin.x, -windowOrigin.y);
    }
    CGFloat width = CGRectGetWidth(glass.bounds), height = CGRectGetHeight(glass.bounds);
    UIDeviceOrientation orientation = LGCoverSheetDeviceOrientation(glass);
    if (width > height && !UIDeviceOrientationIsLandscape(orientation)) orientation = sLGCoverSheetLastLandscapeOrientation;
    LGCoverSheetWriteSharedState(true, width > 0.0 ? origin.x / width : 0.0, height > 0.0 ? origin.y / height : 0.0,
                                 glass.window.screen.scale ?: LGMainScreen().scale, (uint32_t)orientation);
}

static void LGCoverSheetSyncVisibleGlass(BOOL useModelGeometry) {
    if (!LGCoverSheetUsesGlass()) return;
    for (UIView *panel in sLGCoverSheetPanels.allObjects) {
        LGLiveBackdropView *glass = LGCoverSheetGlass(panel);
        if (glass && !glass.hidden) LGCoverSheetSyncGlassGeometry(panel, glass, YES, useModelGeometry);
    }
}

#if !TARGET_OS_SIMULATOR
@interface LGCoverSheetDisplayLinkTarget : NSObject
@end
@implementation LGCoverSheetDisplayLinkTarget
+ (void)tick:(CADisplayLink *)displayLink { LGCoverSheetSyncVisibleGlass(NO); }
@end

static void LGCoverSheetSetDisplayLinkActive(BOOL active) {
    if (!active) {
        [sLGCoverSheetDisplayLink invalidate];
        sLGCoverSheetDisplayLink = nil;
    } else if (!sLGCoverSheetDisplayLink) {
        sLGCoverSheetDisplayLink = [CADisplayLink displayLinkWithTarget:LGCoverSheetDisplayLinkTarget.class selector:@selector(tick:)];
        [sLGCoverSheetDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
}
#endif

// returns the alpha it had before
static CGFloat LGCoverSheetRestorePanelVisibility(UIView *panel) {
    NSArray<NSNumber *> *original = objc_getAssociatedObject(panel, kLGCoverSheetOriginalStateKey);
    if (!original) return panel.alpha;
    panel.hidden = original[0].boolValue;
    objc_setAssociatedObject(panel, kLGCoverSheetOriginalStateKey, nil, OBJC_ASSOCIATION_ASSIGN);
    return original[1].doubleValue;
}

static void LGCoverSheetFadeOutGlass(UIView *panel, LGLiveBackdropView *glass, UIView *snapshot, dispatch_block_t completion) {
    objc_setAssociatedObject(panel, kLGCoverSheetFadeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    glass.hidden = NO;
    glass.alpha = 1.0;
    [UIView animateWithDuration:kLGCoverSheetHandoffDuration delay:0.0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction
        animations:^{
            glass.alpha = 0.0;
            snapshot.alpha = 0.0;
        } completion:^(__unused BOOL finished) {
            glass.hidden = YES;
            glass.alpha = 1.0;
            objc_setAssociatedObject(panel, kLGCoverSheetFadeKey, nil, OBJC_ASSOCIATION_ASSIGN);
            if (completion) completion();
        }];
}

static void LGCoverSheetCrossfadeToLockscreen(UIView *panel, LGLiveBackdropView *glass) {
    LGCoverSheetFade(panel, 0.0, LGCoverSheetRestorePanelVisibility(panel), @"dylv.coversheet.fadeIn");
    for (UIViewController *controller in sLGCoverSheetWallpaperControllers.allObjects) {
        UIView *wallpaper = controller.view;
        if (wallpaper.window && !wallpaper.hidden) LGCoverSheetFade(wallpaper, 0.0, wallpaper.alpha, @"dylv.coversheet.fadeIn");
    }
    LGCoverSheetFadeOutGlass(panel, glass, nil, nil);
}

static void LGCoverSheetCrossfadeToHome(UIView *panel, LGLiveBackdropView *glass) {
    panel.hidden = YES;
    UIView *snapshot = LGCoverSheetWallpaperSnapshot(panel);
    snapshot.hidden = NO;
    snapshot.alpha = 1.0;
    LGCoverSheetFadeOutGlass(panel, glass, snapshot, ^{
        panel.alpha = LGCoverSheetRestorePanelVisibility(panel);
        LGCoverSheetRemoveWallpaperSnapshot(panel);
        LGCoverSheetConsumeDeferredDismissalCommit();
    });
}

typedef NS_ENUM(NSInteger, LGCoverSheetFadeStyle) {
    LGCoverSheetFadeNone,
    LGCoverSheetFadeGlassIn,
    LGCoverSheetFadeToHome,
    LGCoverSheetFadeToLockscreen,
};

static void LGCoverSheetSyncPanel(UIView *panel, LGCoverSheetFadeStyle fade) {
    if (!LGCoverSheetEnabled()) {
        [panel.layer removeAllAnimations];
        panel.alpha = LGCoverSheetRestorePanelVisibility(panel);
        LGCoverSheetRemoveGlass(panel);
        LGCoverSheetRemoveWallpaperSnapshot(panel);
        objc_setAssociatedObject(panel, kLGCoverSheetFadeKey, nil, OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    LGLiveBackdropView *glass = LGCoverSheetEnsureGlass(panel);
    if (!glass) return;
    LGCoverSheetSyncGlassGeometry(panel, glass, NO, NO);
    if (!sLGCoverSheetCancellingDismissal) [glass.layer removeAnimationForKey:@"dylv.coversheet.cancelFadeOut"];
    BOOL fading = objc_getAssociatedObject(panel, kLGCoverSheetFadeKey) != nil;
    if (!LGCoverSheetUsesGlass() && (fading || fade == LGCoverSheetFadeToHome || fade == LGCoverSheetFadeToLockscreen)) {
        if (!fading) (fade == LGCoverSheetFadeToHome ? LGCoverSheetCrossfadeToHome : LGCoverSheetCrossfadeToLockscreen)(panel, glass);
        return;
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (LGCoverSheetUsesGlass()) {
        if (!objc_getAssociatedObject(panel, kLGCoverSheetOriginalStateKey))
            objc_setAssociatedObject(panel, kLGCoverSheetOriginalStateKey, @[ @(panel.hidden), @(panel.alpha) ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        panel.hidden = YES;
        glass.alpha = sLGCoverSheetCancellingDismissal ? 0.0 : 1.0;
        if (fade == LGCoverSheetFadeGlassIn) LGCoverSheetFade(glass, 0.0, 1.0, @"dylv.coversheet.dismissalFadeIn");
        glass.hidden = NO;
        LGCoverSheetWallpaperSnapshot(panel).hidden = sLGCoverSheetMode != LGCoverSheetModeDismissing;
    } else {
        panel.alpha = LGCoverSheetRestorePanelVisibility(panel);
        glass.hidden = YES;
        glass.alpha = 1.0;
        LGCoverSheetRemoveWallpaperSnapshot(panel);
    }
    [CATransaction commit];
}

static void LGCoverSheetSetMode(LGCoverSheetMode mode) {
    if (!LGCoverSheetEnabled()) mode = LGCoverSheetModeIdle;
    LGCoverSheetMode previous = sLGCoverSheetMode;
    sLGCoverSheetMode = mode;
    LGCoverSheetFadeStyle fade = LGCoverSheetFadeNone;
    if (mode == LGCoverSheetModeDismissing && previous != LGCoverSheetModeDismissing) fade = LGCoverSheetFadeGlassIn;
    else if (mode == LGCoverSheetModeIdle && previous == LGCoverSheetModeDismissing && !sLGCoverSheetCommitEndPresented) fade = LGCoverSheetFadeToHome;
    else if (mode == LGCoverSheetModeIdle && previous == LGCoverSheetModePresentingGlass && sLGCoverSheetCommitEndPresented) fade = LGCoverSheetFadeToLockscreen;
    sLGCoverSheetCommitEndPresented = NO;
    if (mode == LGCoverSheetModeIdle) LGCoverSheetWriteSharedState(false, 0.0f, 0.0f, 0.0f, 0u);
#if !TARGET_OS_SIMULATOR
    LGCoverSheetSetDisplayLinkActive(LGCoverSheetUsesGlass());
#endif
    for (UIView *panel in sLGCoverSheetPanels.allObjects) LGCoverSheetSyncPanel(panel, fade);
}

static void LGCoverSheetFinishCancelledPresentation(void) {
    if (!LGCoverSheetOnMain(^{ LGCoverSheetFinishCancelledPresentation(); })) return;
    if (!sLGCoverSheetCancellingPresentation && !sLGCoverSheetCancellingDismissal) return;
    sLGCoverSheetCommitEndPresented = sLGCoverSheetCancellingDismissal;
    sLGCoverSheetCancellingPresentation = NO;
    sLGCoverSheetCancellingDismissal = NO;
    LGCoverSheetSetMode(LGCoverSheetModeIdle);
}

%hook SBCoverSheetPanelBackgroundContainerView

- (void)didMoveToWindow {
    %orig;
    UIView *panel = (UIView *)self;
    if (panel.window) {
        [sLGCoverSheetPanels addObject:panel];
        LGCoverSheetSyncPanel(panel, LGCoverSheetFadeNone);
    } else {
        LGCoverSheetRemoveGlass(panel);
        LGCoverSheetRemoveWallpaperSnapshot(panel);
        [sLGCoverSheetPanels removeObject:panel];
    }
}

- (void)layoutSubviews {
    %orig;
    LGCoverSheetSyncPanel((UIView *)self, LGCoverSheetFadeNone);
}

%end

%hook PBUIPosterWallpaperRemoteViewController

- (void)viewDidLoad {
    %orig;
    if (LGCoverSheetEnabled()) [sLGCoverSheetWallpaperControllers addObject:(UIViewController *)self];
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (LGCoverSheetEnabled()) [sLGCoverSheetWallpaperControllers addObject:(UIViewController *)self];
}

%end

static void LGCoverSheetHandleAnimationTick(id self, id controller, double progress,
                                            CGRect coverSheetFrame,
                                            BOOL gestureActive,
                                            BOOL forPresentationValue,
                                            void (^callOrig)(void)) {
    BOOL terminalModelTick =
        sLGCoverSheetLockedHandoffActive &&
        !forPresentationValue && !gestureActive && progress >= 0.999;
    BOOL shouldBeginLogicalRollback =
        terminalModelTick && !sLGCoverSheetLockedRollbackCommitted;
    BOOL shouldBeginVisualPin =
        terminalModelTick && !sLGCoverSheetLockedVisualPinView;

    if (sLGCoverSheetLockedHandoffActive &&
        sLGCoverSheetLockedRollbackCommitted &&
        forPresentationValue && !gestureActive) {
        return;
    }

    if (shouldBeginVisualPin) {
        LGCoverSheetBeginLockedVisualPin(controller, coverSheetFrame);
    }

    callOrig();

#if TARGET_OS_SIMULATOR
    dispatch_block_t sync = ^{ LGCoverSheetSyncVisibleGlass(!forPresentationValue); };
    if (LGCoverSheetOnMain(sync)) sync();
#endif

    if (forPresentationValue && !gestureActive &&
        ((sLGCoverSheetCancellingPresentation && progress >= 0.999) ||
         (sLGCoverSheetCancellingDismissal && progress <= 0.001))) {
        LGCoverSheetFinishCancelledPresentation();
    }

    if (sLGCoverSheetLockedVisualPinView) LGCoverSheetUpdateLockedVisualPin(coverSheetFrame);

    if (shouldBeginLogicalRollback &&
        !sLGCoverSheetLockedRollbackCommitted) {
        SEL commitSelector = NSSelectorFromString(
            @"coverSheetSlidingViewController:committingToEndPresented:");
        if ([(id)self respondsToSelector:commitSelector]) {
            ((void (*)(id, SEL, id, BOOL))objc_msgSend)(
                self, commitSelector, controller, YES);
        } else {
            LGLog(@"[coversheet-unlock] logical rollback selector unavailable");
            LGCoverSheetResetLockedHandoff();
        }
    }

}

static void LGCoverSheetHandleTransitionEnd(id self, id controller, BOOL cleanup, void (^callOrig)(void)) {
    BOOL trackingRollback =
        sLGCoverSheetLockedHandoffActive &&
        sLGCoverSheetLockedRollbackCommitted;

    if (!trackingRollback) {
        callOrig();
        if (sLGCoverSheetCancellingPresentation || sLGCoverSheetCancellingDismissal) {
            LGCoverSheetFinishCancelledPresentation();
        }
        return;
    }

    callOrig();
    if (!cleanup && !sLGCoverSheetLockedFirstRollbackDidEnd) {
        sLGCoverSheetLockedFirstRollbackDidEnd = YES;
        return;
    }
    LGCoverSheetEndLockedHandoff();
    sLGCoverSheetCommitEndPresented = YES;
    LGCoverSheetSetMode(LGCoverSheetModeIdle);
    id managerCopy = (id)self;
    id controllerCopy = controller;
    dispatch_async(dispatch_get_main_queue(), ^{
        LGCoverSheetRequestLockedPasscode(managerCopy);
        NSUInteger pinned = LGCoverSheetTransferRootPinToNonPasscodeBranches(controllerCopy);
        LGCoverSheetReleaseLockedVisualPin();
        if (pinned) LGCoverSheetWatchBranchPinsForPasscodeDismissal();
    });
}

%hook SBCoverSheetPresentationManager

- (void)_notifyDelegateWillDismiss {
    if (!LGCoverSheetShouldRelaxLockedGate(self)) %orig;
}

- (BOOL)coverSheetSlidingViewControllerShouldAllowDismissal:(id)controller {
    BOOL original = %orig;
    return original || LGCoverSheetShouldRelaxLockedGate(self);
}

- (void)coverSheetSlidingViewControllerDidPassRubberBandThreshold:(id)controller {
    if (!LGCoverSheetShouldRelaxLockedGate(self)) %orig;
}

- (void)_prepareForRubberBandDismissalTransitionForSlidingViewController:(id)controller {
    if (!LGCoverSheetShouldRelaxLockedGate(self)) %orig;
}

- (void)coverSheetSlidingViewController:(id)controller
prepareForPresentationTransitionForUserGesture:(BOOL)userGesture {
    if (LGCoverSheetEnabled() && userGesture &&
        sLGCoverSheetMode == LGCoverSheetModeDismissing) {
        sLGCoverSheetCancellingDismissal = YES;
        for (UIView *panel in sLGCoverSheetPanels.allObjects) {
            LGLiveBackdropView *glass = LGCoverSheetGlass(panel);
            if (!glass || glass.hidden) continue;
            CGFloat alpha = (glass.layer.presentationLayer ?: glass.layer).opacity;
            [glass.layer removeAnimationForKey:@"dylv.coversheet.dismissalFadeIn"];
            LGCoverSheetFade(glass, alpha, 0.0, @"dylv.coversheet.cancelFadeOut");
        }
        %orig;
        return;
    }
    %orig;
    if (LGCoverSheetEnabled() && userGesture) {
        sLGCoverSheetCancellingPresentation = NO;
        sLGCoverSheetCancellingDismissal = NO;
        LGCoverSheetSetMode(LGCoverSheetModePresentingGlass);
    }
}

- (void)coverSheetSlidingViewController:(id)controller
prepareForDismissalTransitionForReversingTransition:(BOOL)reversing
                         forUserGesture:(BOOL)userGesture {
    if (LGCoverSheetEnabled() && reversing &&
        sLGCoverSheetMode == LGCoverSheetModePresentingGlass) {
        sLGCoverSheetCancellingPresentation = YES;
        %orig;
        return;
    }
    BOOL relaxed = LGCoverSheetShouldRelaxLockedGate(self);
    sLGCoverSheetCancellingDismissal = NO;
    if (relaxed) {
        LGCoverSheetResetLockedHandoff();
    } else if (LGCoverSheetEnabled() && userGesture) {
        LGCoverSheetCaptureWallpaperSnapshots();
    }

    %orig;

    if (LGCoverSheetEnabled() && userGesture) {
        LGCoverSheetSetMode(LGCoverSheetModeDismissing);
    }
}

- (void)coverSheetSlidingViewController:(id)controller
             animationTickedWithProgress:(double)progress
                                velocity:(double)velocity
                        coverSheetFrame:(CGRect)coverSheetFrame
                           gestureActive:(BOOL)gestureActive
                 forPresentationValue:(BOOL)forPresentationValue {
    LGCoverSheetHandleAnimationTick(self, controller, progress, coverSheetFrame,
                                    gestureActive, forPresentationValue, ^{
        %orig;
    });
}

- (void)coverSheetSlidingViewController:(id)controller
             animationTickedWithProgress:(double)progress
                        coverSheetFrame:(CGRect)coverSheetFrame
                           gestureActive:(BOOL)gestureActive
                 forPresentationValue:(BOOL)forPresentationValue {
    LGCoverSheetHandleAnimationTick(self, controller, progress, coverSheetFrame,
                                    gestureActive, forPresentationValue, ^{
        %orig;
    });
}

- (void)coverSheetSlidingViewControllerDidEndTransition:(id)controller {
    LGCoverSheetHandleTransitionEnd(self, controller, NO, ^{
        %orig;
    });
}

- (void)coverSheetSlidingViewControllerCleanupPresentationTransition:(id)controller {
    LGCoverSheetHandleTransitionEnd(self, controller, YES, ^{
        %orig;
    });
}

- (void)willUIUnlockWithPendingUnlockRequest:(BOOL)pending {
    if (!LGCoverSheetIsEffectivelyLocked(self)) {
        LGCoverSheetResetLockedHandoff();
    }
    %orig;
}

- (void)coverSheetSlidingViewController:(id)controller
               committingToEndPresented:(BOOL)endPresented {
    if (endPresented ? sLGCoverSheetCancellingDismissal : sLGCoverSheetCancellingPresentation) {
        %orig;
        return;
    }
    if (!LGCoverSheetEnabled()) {
        %orig;
        sLGCoverSheetCommitEndPresented = NO;
        LGCoverSheetSetMode(LGCoverSheetModeIdle);
        LGCoverSheetConsumeDeferredDismissalCommit();
        return;
    }

    BOOL completedDismissal =
        sLGCoverSheetMode == LGCoverSheetModeDismissing && !endPresented;

    if (LGCoverSheetShouldRelaxLockedGate(self) && !endPresented) {
        sLGCoverSheetLockedHandoffActive = YES;
        sLGCoverSheetLockedRollbackCommitted = NO;
        sLGCoverSheetLockedFirstRollbackDidEnd = NO;
        sLGCoverSheetLockedHandoffManager = (id)self;
        return;
    }

    if (sLGCoverSheetLockedHandoffActive && endPresented) {
        if (sLGCoverSheetLockedRollbackCommitted) return;
        sLGCoverSheetLockedRollbackCommitted = YES;
        %orig;
        sLGCoverSheetCommitEndPresented = YES;
        return;
    }

    BOOL hasFrozenWallpaper = NO;
    for (UIView *panel in sLGCoverSheetPanels.allObjects) hasFrozenWallpaper |= LGCoverSheetWallpaperSnapshot(panel) != nil;

    if (completedDismissal && hasFrozenWallpaper) {
        id manager = self;
        id slidingController = controller;
        sLGCoverSheetDeferredDismissalCommit = [^{
            %orig(slidingController, endPresented);
            (void)manager;
        } copy];
        sLGCoverSheetCommitEndPresented = endPresented;
        LGCoverSheetSetMode(LGCoverSheetModeIdle);

        dispatch_after(
            dispatch_time(DISPATCH_TIME_NOW,
                          (int64_t)((kLGCoverSheetHandoffDuration + 0.05) *
                                    NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
                LGCoverSheetConsumeDeferredDismissalCommit();
            });
        return;
    }

    %orig;
    sLGCoverSheetCommitEndPresented = endPresented;
    LGCoverSheetSetMode(LGCoverSheetModeIdle);
}

- (void)_setCoverSheetPresented:(BOOL)presented
                 forcePresented:(BOOL)forcePresented
                       animated:(BOOL)animated
                 withCompletion:(id)completion {
    // already looks presented so finish now
    if (sLGCoverSheetLockedHandoffActive && sLGCoverSheetLockedRollbackCommitted && presented && forcePresented)
        %orig(presented, forcePresented, NO, completion);
    else %orig;
}

- (void)_setCoverSheetPresented:(BOOL)presented
                 forcePresented:(BOOL)forcePresented
                       animated:(BOOL)animated
                        options:(NSUInteger)options
                 withCompletion:(id)completion {
    // already looks presented so finish now
    if (sLGCoverSheetLockedHandoffActive && sLGCoverSheetLockedRollbackCommitted && presented && forcePresented)
        %orig(presented, forcePresented, NO, options, completion);
    else %orig;
}

%end

%hook SBCoverSheetPrimarySlidingViewController

- (void)_commitTransitionToAppeared:(BOOL)appeared animated:(BOOL)animated {
    BOOL fastPhase1 =
        sLGCoverSheetLockedHandoffActive &&
        !sLGCoverSheetLockedRollbackCommitted &&
        !appeared && animated;

    if (!fastPhase1) {
        %orig;
        return;
    }

    id manager = sLGCoverSheetLockedHandoffManager;
    SEL commitSelector = NSSelectorFromString(
        @"coverSheetSlidingViewController:committingToEndPresented:");

    if (!manager || ![(id)manager respondsToSelector:commitSelector]) {
        LGLog(@"[coversheet-unlock] phase 1 accelerator unavailable; "
              "use normal animation");
        %orig;
        return;
    }
    ((void (*)(id, SEL, id, BOOL))objc_msgSend)(
        manager, commitSelector, (id)self, YES);

    if (!sLGCoverSheetLockedRollbackCommitted) {
        LGLog(@"[coversheet-unlock] phase 1 logical commit rejected; "
              "use normal animation");
        %orig;
        return;
    }

    %orig(appeared, NO);
}

%end

%ctor {
    sLGCoverSheetPanels = [NSHashTable weakObjectsHashTable];
    sLGCoverSheetWallpaperControllers = [NSHashTable weakObjectsHashTable];
    lgObservePreferenceReload(^{
        if (!LGCoverSheetEnabled()) {
            sLGCoverSheetCancellingPresentation = NO;
            sLGCoverSheetCancellingDismissal = NO;
            sLGCoverSheetMode = LGCoverSheetModeIdle;
            sLGCoverSheetCommitEndPresented = NO;
            LGCoverSheetResetLockedHandoff();
#if !TARGET_OS_SIMULATOR
            LGCoverSheetSetDisplayLinkActive(NO);
#endif
            LGCoverSheetWriteSharedState(false, 0.0f, 0.0f, 0.0f, 0u);
            LGCoverSheetConsumeDeferredDismissalCommit();
        }
        for (UIView *panel in sLGCoverSheetPanels.allObjects) LGCoverSheetSyncPanel(panel, LGCoverSheetFadeNone);
    });
}
