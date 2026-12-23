#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"
#import <objc/runtime.h>
#import <objc/message.h>

static const CGFloat kWidgetCornerRadius = 20.2;
static void *kWidgetGlassKey = &kWidgetGlassKey;

@interface CHSWidget : NSObject
@property (nonatomic, copy, readonly) NSString *extensionBundleIdentifier;
@end

@interface CHUISWidgetHostViewController : UIViewController
@property (nonatomic, copy) CHSWidget *widget;
@property (nonatomic) unsigned long long backgroundViewPolicy;
@property (nonatomic, readonly) BOOL canAppearInSecureEnvironment;
@end

@interface UIViewController (LGWidgets)
+ (UIViewController *)viewControllerForView:(UIView *)view;
@end

@interface CHUISAvocadoHostViewController : UIViewController
@property (nonatomic, copy) CHSWidget *widget;
@end

static UIViewController *widgetNearestStackController(UIView *view) {
    for (UIResponder *r = view; r; r = r.nextResponder)
        if ([NSStringFromClass(r.class) isEqualToString:@"SBHWidgetStackViewController"] &&
            [r isKindOfClass:[UIViewController class]])
            return (UIViewController *)r;
    return nil;
}

static BOOL widgetHasAncestorNamedWithinDepth(UIView *view, NSString *name, NSInteger maxDepth) {
    for (UIView *a = view.superview; a && maxDepth-- > 0; a = a.superview)
        if (isExactClass(a, name)) return YES;
    return NO;
}

static BOOL isWidgetGlassHostContainer(UIView *view) {
    // widget internals vary so use the nearest stable container
    if (!isExactClass(view, @"UIView")) return NO;
    if (view.bounds.size.width < 120.0 || view.bounds.size.height < 120.0) return NO;
    if (!widgetNearestStackController(view)) return NO;
    // iOS 18 renamed the wrapper to SBHTouchPassThroughView
    if (!widgetHasAncestorNamedWithinDepth(view, @"SBFTouchPassThroughView", 8) &&
        !widgetHasAncestorNamedWithinDepth(view, @"SBHTouchPassThroughView", 8)) return NO;
    if (!widgetHasAncestorNamedWithinDepth(view, @"SBIconView", 10)) return NO;
    for (UIView *sub in view.subviews) {
        if (!isExactClass(sub, @"UIView") && !isExactClass(sub, @"BSUIScrollView")) continue;
        UIView *scroll = isExactClass(sub, @"BSUIScrollView") ? sub
                       : LGFindDescendantNamed(sub, @"BSUIScrollView");
        if (LGFindDescendantNamed(scroll, @"SBHWidgetContainerView")) return YES;
    }
    return NO;
}

static UIView *widgetAncestorContainerHost(UIView *view) {
    NSInteger depth = 0;
    for (UIView *a = view; a && depth < 12; a = a.superview, depth++)
        if (isWidgetGlassHostContainer(a)) return a;
    return nil;
}

static BOOL isWidgetStackBackgroundMaterial(UIView *mat) {
    // stack backgrounds stay stock so child widgets keep separate lenses
    if (!isExactClass(mat, @"MTMaterialView")) return NO;
    UIView *parent = mat.superview;
    if (!isExactClass(parent, @"UIView")) return NO;
    UIViewController *vc = widgetNearestStackController(parent);
    if (!vc) return NO;
    return vc.view == parent || parent.superview == vc.view;
}

static void removeWidgetGlass(UIView *container) {
    LGLiveBackdropView *glass = objc_getAssociatedObject(container, kWidgetGlassKey);
    if (!glass) return;
    [glass removeFromSuperview];
    objc_setAssociatedObject(container, kWidgetGlassKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static LGLiveBackdropView *widgetInstallGlass(UIView *container, CGFloat radius) {
    LGLiveBackdropView *glass = objc_getAssociatedObject(container, kWidgetGlassKey);
    if (!glass) {
        glass = LGCreateRegisteredGlass(container.bounds, nil, @"Widgets");
        if (!glass) return nil;
        glass.userInteractionEnabled = NO;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(container, kWidgetGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (container.subviews.firstObject != glass) [container insertSubview:glass atIndex:0];
    glass.frame = container.bounds;
    glass.layer.cornerRadius = radius;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.layer.masksToBounds = YES;
    [glass applyFilters];
    lgTrackGlass(glass, @"Widgets", nil);
    return glass;
}

static void injectWidgetGlass(UIView *container) {
    if (!lgHostEnabled(@"Widgets")) { removeWidgetGlass(container); return; }
    if (!widgetInstallGlass(container, kWidgetCornerRadius)) return;
    container.layer.cornerRadius = kWidgetCornerRadius;
    container.layer.cornerCurve = kCACornerCurveContinuous;
    container.clipsToBounds = YES;
}

static void *kLegacyWidgetMaterialStateKey = &kLegacyWidgetMaterialStateKey;
static NSHashTable<UIView *> *sLegacyWidgetPlatters;
static NSHashTable<UIView *> *sLegacyWidgetMaterials;

static void legacyWidgetSetMaterialHidden(UIView *material, BOOL hidden) {
    NSDictionary *state = objc_getAssociatedObject(material, kLegacyWidgetMaterialStateKey);
    if (hidden) {
        if (!state) {
            state = @{@"alpha": @(material.alpha),
                      @"mask": material.layer.mask ?: NSNull.null,
                      @"appliedMask": material.layer.mask ? (id)NSNull.null : [CALayer layer]};
            objc_setAssociatedObject(material, kLegacyWidgetMaterialStateKey, state,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [sLegacyWidgetMaterials addObject:material];
        }
        material.alpha = 0.0;
        if (!material.layer.mask && state[@"appliedMask"] != NSNull.null)
            material.layer.mask = state[@"appliedMask"];
    } else if (state) {
        if (state[@"appliedMask"] != NSNull.null && material.layer.mask == state[@"appliedMask"])
            material.layer.mask = state[@"mask"] == NSNull.null ? nil : state[@"mask"];
        material.alpha = [state[@"alpha"] doubleValue];
        objc_setAssociatedObject(material, kLegacyWidgetMaterialStateKey, nil, OBJC_ASSOCIATION_ASSIGN);
        [sLegacyWidgetMaterials removeObject:material];
    }
}

static void legacyWidgetSetPlatterMaterials(UIView *root, UIView *content, BOOL hidden, NSUInteger depth) {
    Class materialClass = NSClassFromString(@"MTMaterialView");
    for (UIView *view in root.subviews) {
        if (view == content || [view isKindOfClass:LGLiveBackdropView.class]) continue;
        if ([view isKindOfClass:materialClass])
            legacyWidgetSetMaterialHidden(view, hidden);
        else if (depth < 2)
            legacyWidgetSetPlatterMaterials(view, content, hidden, depth + 1);
    }
}

static void legacyWidgetUpdatePlatter(UIView *platter) {
    UIView *content = nil;
    @try {
        if ([platter respondsToSelector:@selector(contentView)]) content = [platter valueForKey:@"contentView"];
    } @catch (__unused NSException *exception) {}
    if (!lgHostEnabled(@"Widgets") || !platter.window) {
        legacyWidgetSetPlatterMaterials(platter, content, NO, 0);
        removeWidgetGlass(platter);
        return;
    }
    if (platter.bounds.size.width < 40.0 || platter.bounds.size.height < 20.0) return;
    CGFloat radius = 13.0;
    SEL radiusGetter = NSSelectorFromString(@"_continuousCornerRadius");
    if ([platter respondsToSelector:radiusGetter]) {
        CGFloat nativeRadius = ((CGFloat (*)(id, SEL))objc_msgSend)(platter, radiusGetter);
        if (nativeRadius > 0.0) radius = nativeRadius;
    }
    if (!widgetInstallGlass(platter, radius)) return;
    legacyWidgetSetPlatterMaterials(platter, content, YES, 0);
    for (UIView *view in [LGAncestorOfClass(platter, NSClassFromString(@"_WGWidgetListScrollView")) superview].subviews)
        if ([view isKindOfClass:NSClassFromString(@"MTMaterialView")]) legacyWidgetSetMaterialHidden(view, YES);
}

%group LGLegacyTodayWidgetHooks
%hook WGWidgetPlatterView
- (void)didMoveToWindow {
    %orig;
    [sLegacyWidgetPlatters addObject:(UIView *)self];
    legacyWidgetUpdatePlatter((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    legacyWidgetUpdatePlatter((UIView *)self);
}
%end
%end

static void *kWidgetBackgroundPolicyKey = &kWidgetBackgroundPolicyKey;
static void *kWidgetBackgroundPolicyPendingKey = &kWidgetBackgroundPolicyPendingKey;

static BOOL widgetIsOnWidgetPage(UIView *content) {
    Class listClass = NSClassFromString(@"SBIconListView");
    NSUInteger depth = 0;
    for (UIView *view = content.superview; view && depth < 24; view = view.superview, depth++)
        if ([view isKindOfClass:listClass])
            return isExactClass(view.superview, @"UIStackView");
    return NO;
}

static BOOL widgetWantsClearBackground(UIView *content, CHUISWidgetHostViewController *controller) {
    return lgHostEnabled(@"Widgets") && content.window &&
        (widgetIsOnWidgetPage(content) || controller.canAppearInSecureEnvironment);
}

// 2 = no widget background, only touch the ones on 0
static void widgetUpdateBackgroundPolicy(UIView *content) {
    @try {
        if (![UIViewController respondsToSelector:@selector(viewControllerForView:)]) return;
        CHUISWidgetHostViewController *controller = (id)[UIViewController viewControllerForView:content];
        if (![controller respondsToSelector:@selector(backgroundViewPolicy)] ||
            ![controller respondsToSelector:@selector(setBackgroundViewPolicy:)] ||
            ![controller respondsToSelector:@selector(canAppearInSecureEnvironment)]) return;
        BOOL want = widgetWantsClearBackground(content, controller);
        BOOL changed = objc_getAssociatedObject(controller, kWidgetBackgroundPolicyKey) != nil;
        unsigned long long policy = controller.backgroundViewPolicy;
        if (want ? (policy == 2 || (policy != 0 && !changed)) : !changed) return;
        if (objc_getAssociatedObject(controller, kWidgetBackgroundPolicyPendingKey)) return;
        objc_setAssociatedObject(controller, kWidgetBackgroundPolicyPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak CHUISWidgetHostViewController *weakController = controller;
        __weak UIView *weakContent = content;
        dispatch_async(dispatch_get_main_queue(), ^{
            CHUISWidgetHostViewController *current = weakController;
            if (!current) return;
            objc_setAssociatedObject(current, kWidgetBackgroundPolicyPendingKey, nil, OBJC_ASSOCIATION_ASSIGN);
            @try {
                if (widgetWantsClearBackground(weakContent, current) != want) return;
                unsigned long long currentPolicy = current.backgroundViewPolicy;
                BOOL currentChanged = objc_getAssociatedObject(current, kWidgetBackgroundPolicyKey) != nil;
                if (want ? (currentPolicy != 0 && !currentChanged) : !currentChanged) return;
                if (want || currentPolicy == 2) current.backgroundViewPolicy = want ? 2 : 0;
                objc_setAssociatedObject(current, kWidgetBackgroundPolicyKey, want ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            } @catch (__unused NSException *exception) {}
        });
    } @catch (__unused NSException *exception) {}
}

static void *kWidgetFillTransformKey = &kWidgetFillTransformKey;
static void *kWidgetFillPendingKey = &kWidgetFillPendingKey;
static NSHashTable<UIView *> *sWidgetFillViews;
static NSMapTable<UIView *, UIView *> *sWidgetFillSlots;

static void widgetRestoreFill(UIView *slot) {
    if (!objc_getAssociatedObject(slot, kWidgetFillTransformKey)) return;
    slot.layer.sublayerTransform = CATransform3DIdentity;
    objc_setAssociatedObject(slot, kWidgetFillTransformKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static void widgetUpdateFill(UIView *content) {
    widgetUpdateBackgroundPolicy(content);
    UIView *slot = content.superview;
    UIView *previousSlot = [sWidgetFillSlots objectForKey:content];
    if (previousSlot != slot) {
        widgetRestoreFill(previousSlot);
        [sWidgetFillSlots removeObjectForKey:content];
    }
    if (!slot) return;
    CGSize own = content.bounds.size;
    CGSize outer = slot.bounds.size;
    CGFloat scale = own.width > 1.0 ? outer.width / own.width : 1.0;
    BOOL fill = lgHostEnabled(@"Widgets") && content.window && own.height > 1.0 &&
        scale > 1.02 && scale < 1.5 && fabs(outer.height / own.height - scale) < 0.03 &&
        CGAffineTransformIsIdentity(content.transform) &&
        fabs(content.frame.origin.x) < 0.5 && fabs(content.frame.origin.y) < 0.5;
    if (!fill) {
        widgetRestoreFill(slot);
        [sWidgetFillSlots removeObjectForKey:content];
        return;
    }
    if (!objc_getAssociatedObject(slot, kWidgetFillTransformKey)) {
        if (!CATransform3DIsIdentity(slot.layer.sublayerTransform)) return;
        objc_setAssociatedObject(slot, kWidgetFillTransformKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CATransform3D transform = CATransform3DMakeScale(scale, scale, 1.0);
    transform.m41 = (scale - 1.0) * outer.width * 0.5;
    transform.m42 = (scale - 1.0) * outer.height * 0.5;
    if (!CATransform3DEqualToTransform(slot.layer.sublayerTransform, transform))
        slot.layer.sublayerTransform = transform;
    [sWidgetFillSlots setObject:slot forKey:content];
}

static void widgetRefreshFillInTree(UIView *root) {
    LGFindDescendant(root, ^BOOL(UIView *view) {
        if ([view isKindOfClass:NSClassFromString(@"CHUISWidgetHostViewControllerView")]) {
            [sWidgetFillViews addObject:view];
            widgetUpdateFill(view);
        }
        return NO;
    });
}

%group LGWidgetPageFillHooks

%hook CHUISWidgetHostViewControllerView
- (void)didMoveToWindow {
    %orig;
    [sWidgetFillViews addObject:(UIView *)self];
    widgetUpdateFill((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    widgetUpdateFill((UIView *)self);
}
%end

%hook SBIconListView
- (void)layoutSubviews {
    %orig;
    if ([objc_getAssociatedObject(self, kWidgetFillPendingKey) boolValue]) return;
    objc_setAssociatedObject(self, kWidgetFillPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakList = (UIView *)self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        UIView *list = weakList;
        if (!list) return;
        objc_setAssociatedObject(list, kWidgetFillPendingKey, nil, OBJC_ASSOCIATION_ASSIGN);
        if (list.window) widgetRefreshFillInTree(list);
    });
}
%end

%end

%hook MTMaterialView
- (void)didMoveToWindow {
    %orig;
    UIView *self_ = (UIView *)self;
    if (self_.window && lgHostEnabled(@"Widgets") && isWidgetStackBackgroundMaterial(self_))
        lgSuppressStock(self_, @"Widgets", YES);
}
- (void)layoutSubviews {
    %orig;
    UIView *self_ = (UIView *)self;
    if (lgHostEnabled(@"Widgets") && isWidgetStackBackgroundMaterial(self_))
        lgSuppressStock(self_, @"Widgets", YES);
}
- (void)setHidden:(BOOL)hidden {
    UIView *self_ = (UIView *)self;
    if (lgHostEnabled(@"Widgets") && isWidgetStackBackgroundMaterial(self_)) {
        hidden = YES;
        lgSuppressStock(self_, @"Widgets", NO);
    }
    %orig(hidden);
}
%end

%hook CHUISAvocadoHostViewController
- (void)_updateBackgroundMaterialAndColor {
    if (self.widget.extensionBundleIdentifier.length) return;
    %orig;
}
- (id)screenshotManager {
    if (self.widget.extensionBundleIdentifier.length) return nil;
    return %orig;
}
%end

%hook CHUISWidgetHostViewController
- (void)_updateBackgroundMaterialAndColor {
    if (self.widget.extensionBundleIdentifier.length) return;
    %orig;
}
- (void)_updatePersistedSnapshotContent {
    if (self.widget.extensionBundleIdentifier.length) return;
    %orig;
}
- (void)_updatePersistedSnapshotContentIfNecessary {
    if (self.widget.extensionBundleIdentifier.length) return;
    %orig;
}
- (id)_snapshotImageFromURL:(id)arg1 {
    if (self.widget.extensionBundleIdentifier.length) return nil;
    return %orig;
}
%end

%hook BSUIScrollView
- (void)didMoveToWindow {
    %orig;
    UIView *self_ = (UIView *)self;
    UIView *host = widgetAncestorContainerHost(self_);
    if (!host) return;
    if (!self_.window) { removeWidgetGlass(host); return; }
    injectWidgetGlass(host);
}
- (void)layoutSubviews {
    %orig;
    UIView *host = widgetAncestorContainerHost((UIView *)self);
    if (host) injectWidgetGlass(host);
}
%end

%ctor {
    %init;
    if (!LGIsSpringBoardProcess()) return;
    NSInteger version = LGOSMajorVersion();
    if (version == 13) {
        sLegacyWidgetPlatters = [NSHashTable weakObjectsHashTable];
        sLegacyWidgetMaterials = [NSHashTable weakObjectsHashTable];
        %init(LGLegacyTodayWidgetHooks);
        lgObservePreferenceReload(^{
            if (!lgHostEnabled(@"Widgets"))
                for (UIView *material in sLegacyWidgetMaterials.allObjects) legacyWidgetSetMaterialHidden(material, NO);
            for (UIView *platter in sLegacyWidgetPlatters.allObjects) legacyWidgetUpdatePlatter(platter);
        });
        return;
    }
    if (version != 17) return;
    sWidgetFillViews = [NSHashTable weakObjectsHashTable];
    sWidgetFillSlots = [NSMapTable weakToWeakObjectsMapTable];
    %init(LGWidgetPageFillHooks);
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIWindow *window in UIApplication.sharedApplication.windows)
            if (isExactClass(window, @"SBHomeScreenWindow")) widgetRefreshFillInTree(window);
    });
    lgObservePreferenceReload(^{
        for (UIView *content in sWidgetFillViews.allObjects) widgetUpdateFill(content);
    });
}
