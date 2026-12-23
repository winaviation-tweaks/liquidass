#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "../Shared/LGSharedUI.h"
#import <objc/runtime.h>

static void *kQAGlassKey = &kQAGlassKey;
static void *kQABackdropKey = &kQABackdropKey;
static NSHashTable<UIVisualEffectView *> *sQuickActionHosts;

static void setQuickActionsStyle(UIVisualEffectView *fx, UIUserInterfaceStyle style) {
    fx.overrideUserInterfaceStyle = style;
    fx.contentView.overrideUserInterfaceStyle = style;
}

static BOOL isQuickActionsHost(UIView *view) {
    UIView *ancestor = view.superview;
    Class button = NSClassFromString(@"CSQuickActionsButton");
    while (ancestor && ![ancestor isKindOfClass:button] && ![ancestor isKindOfClass:UIVisualEffectView.class]) ancestor = ancestor.superview;
    return [ancestor isKindOfClass:button] && view.window.safeAreaInsets.bottom > 0.0;
}

static void removeQuickActionsGlass(UIVisualEffectView *fx) {
    if (![sQuickActionHosts containsObject:fx]) return;
    setQuickActionsStyle(fx, UIUserInterfaceStyleUnspecified);
    NSArray *stock = objc_getAssociatedObject(fx, kQABackdropKey);
    ((UIView *)stock.firstObject).alpha = [stock.lastObject doubleValue];
    [objc_getAssociatedObject(fx, kQAGlassKey) removeFromSuperview];
    objc_setAssociatedObject(fx, kQABackdropKey, nil, OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(fx, kQAGlassKey, nil, OBJC_ASSOCIATION_ASSIGN);
    [sQuickActionHosts removeObject:fx];
}

static void injectQuickActionsGlass(UIVisualEffectView *fx) {
    if (!lgHostEnabled(@"QuickActions")) {
        removeQuickActionsGlass(fx);
        return;
    }
    UIView *container = fx.superview;
    if (!container || CGRectGetWidth(fx.bounds) < 4.0 || CGRectGetHeight(fx.bounds) < 4.0) return;
    setQuickActionsStyle(fx, UIUserInterfaceStyleLight);

    LGLiveBackdropView *glass = objc_getAssociatedObject(fx, kQAGlassKey);
    if (!glass) {
        glass = LGCreateRegisteredGlass(fx.frame, nil, @"QuickActions");
        if (!glass) return;
        objc_setAssociatedObject(fx, kQAGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!sQuickActionHosts) sQuickActionHosts = [NSHashTable weakObjectsHashTable];
    }
    [sQuickActionHosts addObject:fx];
    [container insertSubview:glass aboveSubview:fx];

    UIView *backdrop = LGFindDescendant(fx, ^BOOL(UIView *view) {
        return ![view isKindOfClass:LGLiveBackdropView.class] && [NSStringFromClass(view.class) containsString:@"Backdrop"];
    });
    if (backdrop && !objc_getAssociatedObject(fx, kQABackdropKey))
        objc_setAssociatedObject(fx, kQABackdropKey, @[backdrop, @(backdrop.alpha)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    backdrop.alpha = 0.0;

    glass.frame = [fx convertRect:fx.bounds toView:container];
    glass.layer.cornerRadius = fmin(CGRectGetWidth(glass.bounds), CGRectGetHeight(glass.bounds)) * 0.5;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.layer.masksToBounds = YES;
    [glass applyFilters];
    lgTrackGlass(glass, @"QuickActions", nil);
}

%hook UIVisualEffectView
- (void)didMoveToWindow {
    %orig;
    if (!((UIView *)self).window) removeQuickActionsGlass((UIVisualEffectView *)self);
    else if (isQuickActionsHost((UIView *)self)) injectQuickActionsGlass((UIVisualEffectView *)self);
}
- (void)layoutSubviews {
    %orig;
    if (isQuickActionsHost((UIView *)self)) injectQuickActionsGlass((UIVisualEffectView *)self);
}
%end

%ctor {
    lgObservePreferenceReload(^{
        for (UIVisualEffectView *host in sQuickActionHosts.allObjects) injectQuickActionsGlass(host);
    });
}
