#import <UIKit/UIKit.h>
#import "../Shared/LGLiveBackdropView.h"
#import "../Shared/LGGlassKit.h"
#import "../Shared/LGFramework.h"
#import <objc/runtime.h>

static void *kLGAppLibrarySearchGlowKey = &kLGAppLibrarySearchGlowKey;

static void updateAppLibrarySearchMotion(UIView *view) {
    if (!view.window || !lgHostEnabled(@"AppLibSearch")) {
        LGRemoveSurfaceMotion(view);
        objc_setAssociatedObject(view, kLGAppLibrarySearchGlowKey, nil, OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    LGInstallSurfaceMotion(view, view, ^BOOL { return lgHostEnabled(@"AppLibSearch"); });
    LGVibranceGlowView *glow = objc_getAssociatedObject(view, kLGAppLibrarySearchGlowKey);
    UIView *glass = LGFindSurfaceGlass(view);
    if (!glass.superview) return;
    if (!glow) {
        glow = [[LGVibranceGlowView alloc] initWithFrame:glass.frame];
        glow.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(view, kLGAppLibrarySearchGlowKey, glow, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glow.superview != glass.superview) {
        [glow removeFromSuperview];
        [glass.superview insertSubview:glow aboveSubview:glass];
    }
    glow.frame = glass.frame;
    glow.layer.cornerRadius = glass.layer.cornerRadius;
    glow.layer.cornerCurve = glass.layer.cornerCurve;
    LGSetSurfaceGlow(view, glow);
}

static BOOL isAppLibrarySearchMaterial(UIView *material) {
    if (!hasAncestorOfClassName(material, @"SBHSearchTextField")) return NO;
    Class materialClass = NSClassFromString(@"MTMaterialView");
    Class searchClass = NSClassFromString(@"SBHSearchTextField");
    for (UIView *view = material.superview; view; view = view.superview) {
        if (searchClass && [view isKindOfClass:searchClass]) return YES;
        if (materialClass && [view isKindOfClass:materialClass]) return NO;
    }
    return YES;
}

static void injectAppLibraryPod(UIView *pod) {
    CGRect bounds = pod.bounds;
    if (CGRectGetWidth(bounds) < 2.0 || CGRectGetHeight(bounds) < 2.0) return;
    CGFloat radius = pod.layer.cornerRadius > 0.0
        ? pod.layer.cornerRadius
        : 20.0;
    LGInstallRegisteredGlassInMaterial(pod, kGlassKey, @"AppLibrary",
                                       UIEdgeInsetsZero, radius, nil);
}

%hook SBHLibraryCategoryPodBackgroundView
- (void)didMoveToWindow {
    %orig;
    UIView *view = (UIView *)self;
    if (!view.window) {
        LGRemoveGlassFromMaterial(view, kGlassKey);
        return;
    }
    injectAppLibraryPod(view);
}
- (void)layoutSubviews {
    %orig;
    injectAppLibraryPod((UIView *)self);
}
- (void)setHidden:(BOOL)hidden {
    if (LGMaterialHasGlass((UIView *)self, kGlassKey)) hidden = YES;
    %orig(hidden);
}
%end

%hook SBHSearchTextField
- (void)didMoveToWindow {
    %orig;
    updateAppLibrarySearchMotion((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    updateAppLibrarySearchMotion((UIView *)self);
}
%end

%ctor {
    LGRegisterMaterialHost(@"AppLibSearch", 90, ^BOOL(UIView *material) {
        return isAppLibrarySearchMaterial(material);
    }, UIEdgeInsetsZero, ^CGFloat(UIView *material) {
        return CGRectGetHeight(material.bounds) * 0.5;
    }, nil, nil);
}
