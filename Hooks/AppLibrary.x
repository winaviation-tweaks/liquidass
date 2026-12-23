#import <UIKit/UIKit.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"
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
    if (glow.superview != glass.superview) [glass.superview insertSubview:glow aboveSubview:glass];
    glow.frame = glass.frame;
    glow.layer.cornerRadius = glass.layer.cornerRadius;
    glow.layer.cornerCurve = glass.layer.cornerCurve;
    LGSetSurfaceGlow(view, glow);
}

static BOOL isAppLibrarySearchMaterial(UIView *material) {
    Class materialClass = NSClassFromString(@"MTMaterialView"), searchClass = NSClassFromString(@"SBHSearchTextField");
    UIView *view = material.superview;
    while (view && ![view isKindOfClass:searchClass] && ![view isKindOfClass:materialClass]) view = view.superview;
    return [view isKindOfClass:searchClass];
}

static void *kLGAppLibraryHiddenMaterialKey = &kLGAppLibraryHiddenMaterialKey;

static void setAppLibraryPodSiblingMaterialHidden(UIView *pod, BOOL hide) {
    if (LGOSMajorVersion() < 18) return;
    for (UIView *sibling in pod.superview.subviews) {
        if (sibling == pod || ![sibling isKindOfClass:NSClassFromString(@"MTMaterialView")]) continue;
        if (hide ? sibling.hidden : !objc_getAssociatedObject(sibling, kLGAppLibraryHiddenMaterialKey)) continue;
        sibling.hidden = hide;
        objc_setAssociatedObject(sibling, kLGAppLibraryHiddenMaterialKey, hide ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void injectAppLibraryPod(UIView *pod) {
    if (CGRectGetWidth(pod.bounds) < 2.0 || CGRectGetHeight(pod.bounds) < 2.0) return;
    LGInstallRegisteredGlassInMaterial(pod, kGlassKey, @"AppLibrary", UIEdgeInsetsZero, pod.layer.cornerRadius ?: 20.0, nil);
    setAppLibraryPodSiblingMaterialHidden(pod, LGMaterialHasGlass(pod, kGlassKey));
}

%hook SBHLibraryCategoryPodBackgroundView
- (void)didMoveToWindow {
    %orig;
    UIView *view = (UIView *)self;
    if (!view.window) {
        setAppLibraryPodSiblingMaterialHidden(view, NO);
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
    %orig(hidden || LGMaterialHasGlass((UIView *)self, kGlassKey));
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
