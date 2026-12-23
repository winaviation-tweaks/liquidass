#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"
#import <objc/runtime.h>

@interface LGLiveBackdropView (CCFilterRefresh)
- (void)updateSpecular;
@end

static CGFloat sCCSmallModuleRadius = 0.0;

static UIView *ccModuleAncestor(UIView *v) {
    return LGAncestorOfClass(v, NSClassFromString(@"CCUIContentModuleContainerView"));
}

static BOOL ccIsContentContainer(UIView *view) {
    return isExactClass(view, @"CCUIContentModuleContentContainer") || isExactClass(view, @"CCUIContentModuleContentContainerView");
}

static BOOL ccIsModuleCandidate(UIView *module) {
    CGSize s = module.bounds.size;
    CGFloat mn = fmin(s.width, s.height), mx = fmax(s.width, s.height);
    return mn >= 20.0 && mx <= mn * 1.25;
}

static CGFloat ccModuleCornerRadius(UIView *module) {
    CGFloat h = CGRectGetHeight(module.bounds);
    if (h <= 0.0) return 0.0;
    CGFloat r = h * 0.5;
    if (h < 100.0) { sCCSmallModuleRadius = r; return r; }
    return sCCSmallModuleRadius > 0.0 ? sCCSmallModuleRadius : r;
}

static BOOL ccIsSliderView(UIView *view) {
    Class cc = NSClassFromString(@"CCUIContinuousSliderView"), mru = NSClassFromString(@"MRUContinuousSliderView");
    return (cc && [view isKindOfClass:cc]) || (mru && [view isKindOfClass:mru]);
}

static BOOL ccHasSBElasticHierarchy(UIView *view) {
    // volume hud reuses cc views so leave its elastic hierarchy alone
    for (NSInteger level = 0; view && level < 3; level++, view = view.superview)
        if ([NSStringFromClass(view.class) hasPrefix:@"SBElastic"]) return YES;
    return NO;
}

static CGFloat ccPillRadius(UIView *v) {
    return fmin(CGRectGetWidth(v.bounds), CGRectGetHeight(v.bounds)) * 0.5;
}

static UIView *ccSliderAncestor(UIView *view) {
    for (UIView *v = view; v; v = v.superview)
        if (ccIsSliderView(v)) return v;
    return nil;
}

static BOOL ccIsSliderFillMaterial(UIView *mat) {
    UIView *slider = ccSliderAncestor(mat);
    if (!slider) return NO;
    for (UIView *v = mat.superview; v && v != slider; v = v.superview)
        if (isExactClass(v, @"UIView") && v.layer.masksToBounds) return YES;
    return NO;
}

static BOOL ccContainerHasWholeSlider(UIView *container);

static BOOL ccUsesLegacyWholeSliderPill(void) {
    NSInteger version = LGOSMajorVersion();
    return version == 13 || version == 15 || version == 16;
}

static CGFloat ccGlassRadiusForMaterial(UIView *mat) {
    if (!isExactClass(mat, @"MTMaterialView") || ccHasSBElasticHierarchy(mat)) return -1.0;
    UIView *module = ccModuleAncestor(mat), *slider = ccSliderAncestor(mat);
    BOOL inContainer = ccIsContentContainer(mat.superview), hasGlass = LGMaterialHasGlass(mat, kGlassKey);
    if (inContainer && ccUsesLegacyWholeSliderPill() && ccContainerHasWholeSlider(mat.superview)) return ccPillRadius(mat.superview);

    if (slider) {
        if ((!module && !hasGlass) || ccIsSliderFillMaterial(mat) ||
            CGRectGetWidth(slider.bounds) < 30.0 || CGRectGetHeight(slider.bounds) < 30.0) return -1.0;
        return ccPillRadius(slider);
    }
    if (!module) return inContainer && hasGlass ? mat.layer.cornerRadius : -1.0; // an expanded module

    CGFloat w = CGRectGetWidth(mat.bounds), h = CGRectGetHeight(mat.bounds);
    if (w < 30.0 || h < 30.0) return -1.0;
    if (!ccIsModuleCandidate(module)) return ccPillRadius(mat);
    CGFloat radius = ccModuleCornerRadius(module);
    return LGOSMajorVersion() == 13 ? fmin(radius, ccPillRadius(mat)) : radius;
}

// stock blurs way too much behind cc, so cap it and dim instead
static void *kCCFullscreenBlurCapKey = &kCCFullscreenBlurCapKey;         // layers and filters we capped
static void *kCCFullscreenDimViewKey = &kCCFullscreenDimViewKey;
static void *kCCFullscreenMaterialKey = &kCCFullscreenMaterialKey;
static void *kCCFullscreenOverlayRootKey = &kCCFullscreenOverlayRootKey; // unretained
static void *kCCFullscreenOriginalScaleKey = &kCCFullscreenOriginalScaleKey;
static NSHashTable<UIView *> *sCCOverlayRoots;

static CGFloat ccFullscreenBlurRadius(void) {
    return fmax(0.0, LG_prefFloat(@"ControlCenter.FullscreenBackdropBlurRadius", 8.0));
}

static UIColor *ccFullscreenDimColor(void) {
    return LGColorFromRGBAHex(LG_prefString(@"ControlCenter.FullscreenBackdropDimColor", nil)) ?: LGColorFromRGBAHex(@"#00000099");
}

// blur radius keys changed names across ios releases
static NSArray<NSString *> *ccBlurRadiusKeys(void) {
    return @[ @"inputRadius", @"radius", @"inputBlurRadius", @"blurRadius" ];
}

static id ccClampedBlurRadiusValue(id value, CGFloat radius) {
    return [value respondsToSelector:@selector(doubleValue)] && [value doubleValue] > radius ? @(radius) : value;
}

static void ccSetBlurCapMarker(id object, BOOL enabled) {
    objc_setAssociatedObject(object, kCCFullscreenBlurCapKey, enabled ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL ccBlurIsCapped(id object) {
    return objc_getAssociatedObject(object, kCCFullscreenBlurCapKey) && lgHostEnabled(@"ControlCenter");
}

static void ccSetBlurCapOnFilters(NSArray *filters, BOOL enabled, CGFloat radius) {
    for (id filter in filters) {
        ccSetBlurCapMarker(filter, enabled);
        if (!enabled) continue;
        for (NSString *key in ccBlurRadiusKeys()) {
            @try {
                id value = [filter valueForKey:key], clamped = ccClampedBlurRadiusValue(value, radius);
                if (clamped != value) [filter setValue:clamped forKey:key];
            } @catch (__unused NSException *exception) {}
        }
    }
}

static void ccAssociateOverlayRootWithFilters(NSArray *filters, UIView *overlayRoot) {
    for (id filter in filters) objc_setAssociatedObject(filter, kCCFullscreenOverlayRootKey, overlayRoot, OBJC_ASSOCIATION_ASSIGN);
}

static NSArray *ccAllFilters(CALayer *layer) {
    return [layer.filters ?: @[] arrayByAddingObjectsFromArray:layer.backgroundFilters ?: @[]];
}

static CGFloat ccBlurRadiusFromFilters(NSArray *filters) {
    CGFloat found = -1.0;
    for (id filter in filters)
        for (NSString *key in ccBlurRadiusKeys()) {
            @try {
                id value = [filter valueForKey:key];
                if ([value respondsToSelector:@selector(doubleValue)]) found = fmax(found, [value doubleValue]);
            } @catch (__unused NSException *exception) {}
        }
    return found;
}

static CGFloat ccBlurRadiusInLayerTree(CALayer *layer, BOOL presented) {
    if (!layer) return -1.0;
    CGFloat found = ccBlurRadiusFromFilters(ccAllFilters((presented ? layer.presentationLayer : nil) ?: layer));
    for (CALayer *sublayer in layer.sublayers) found = fmax(found, ccBlurRadiusInLayerTree(sublayer, presented));
    return found;
}

static void ccSetBackdropCaptureScale(CALayer *layer, BOOL enabled) {
    if (LGOSMajorVersion() != 13 || ![layer isKindOfClass:NSClassFromString(@"CABackdropLayer")]) return;
    @try {
        NSNumber *original = objc_getAssociatedObject(layer, kCCFullscreenOriginalScaleKey);
        CGFloat current = [[layer valueForKey:@"scale"] doubleValue];
        if (enabled) {
            if (current >= 0.5 - 0.001) return;
            if (!original) objc_setAssociatedObject(layer, kCCFullscreenOriginalScaleKey, @(current), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [layer setValue:@0.5 forKey:@"scale"];
        } else if (original) {
            [layer setValue:original forKey:@"scale"];
            objc_setAssociatedObject(layer, kCCFullscreenOriginalScaleKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
    } @catch (__unused NSException *exception) {}
}

static void ccSetBlurCapOnLayerTree(CALayer *layer, BOOL enabled, CGFloat radius) {
    ccSetBlurCapMarker(layer, enabled);
    ccSetBackdropCaptureScale(layer, enabled);
    ccSetBlurCapOnFilters(ccAllFilters(layer), enabled, radius);
    for (CALayer *sublayer in layer.sublayers) ccSetBlurCapOnLayerTree(sublayer, enabled, radius);
}

static void ccClampBlurAnimation(CAAnimation *animation, CGFloat radius) {
    // stock transitions can restore blur after the model value is clamped
    if ([animation isKindOfClass:CAAnimationGroup.class]) {
        for (CAAnimation *child in ((CAAnimationGroup *)animation).animations) ccClampBlurAnimation(child, radius);
        return;
    }
    if (![animation isKindOfClass:CAPropertyAnimation.class]) return;
    NSString *keyPath = ((CAPropertyAnimation *)animation).keyPath.lowercaseString;
    if (![keyPath containsString:@"radius"] && ![keyPath containsString:@"blur"]) return;

    if ([animation isKindOfClass:CABasicAnimation.class]) {
        CABasicAnimation *basic = (CABasicAnimation *)animation;
        basic.fromValue = ccClampedBlurRadiusValue(basic.fromValue, radius);
        basic.toValue = ccClampedBlurRadiusValue(basic.toValue, radius);
        basic.byValue = ccClampedBlurRadiusValue(basic.byValue, radius);
    } else if ([animation isKindOfClass:CAKeyframeAnimation.class]) {
        CAKeyframeAnimation *keyframe = (CAKeyframeAnimation *)animation;
        if (!keyframe.values.count) return;
        NSMutableArray *values = [NSMutableArray array];
        for (id value in keyframe.values) [values addObject:ccClampedBlurRadiusValue(value, radius)];
        keyframe.values = values;
    }
}

static UIView *ccFullscreenBackdropMaterial(UIView *root) { return objc_getAssociatedObject(root, kCCFullscreenMaterialKey); }
static UIView *ccFullscreenDimView(UIView *root) {
    UIView *material = ccFullscreenBackdropMaterial(root);
    return material ? objc_getAssociatedObject(material, kCCFullscreenDimViewKey) : nil;
}

static void ccApplyFullscreenBackdropStyle(UIView *overlayRoot) {
    if (!overlayRoot) return;
    [sCCOverlayRoots addObject:overlayRoot];
    BOOL enabled = lgHostEnabled(@"ControlCenter");
    UIView *material = nil;
    for (UIView *subview in [overlayRoot.subviews copy]) {
        if (!isExactClass(subview, @"MTMaterialView") || CGRectGetWidth(subview.bounds) < 100.0 || CGRectGetHeight(subview.bounds) < 100.0 ||
            !CGRectContainsRect(CGRectInset(overlayRoot.bounds, -2.0, -2.0), subview.frame)) continue;
        if (!material) material = subview;
        ccSetBlurCapOnLayerTree(subview.layer, enabled, ccFullscreenBlurRadius());
    }
    if (ccFullscreenBackdropMaterial(overlayRoot) != material)
        LGLog(@"[CCFSDBG][target] fullscreen material root=%@:%p material=%@", NSStringFromClass(overlayRoot.class), overlayRoot, material);
    objc_setAssociatedObject(overlayRoot, kCCFullscreenMaterialKey, material, OBJC_ASSOCIATION_ASSIGN);
    if (!material) return;
    objc_setAssociatedObject(material.layer, kCCFullscreenOverlayRootKey, overlayRoot, OBJC_ASSOCIATION_ASSIGN);
    ccAssociateOverlayRootWithFilters(ccAllFilters(material.layer), overlayRoot);

    UIColor *color = ccFullscreenDimColor();
    UIView *dimView = ccFullscreenDimView(overlayRoot);
    if (!enabled || CGColorGetAlpha(color.CGColor) <= 0.001) {
        dimView.hidden = YES;
        return;
    }
    if (!dimView) {
        dimView = [UIView new];
        dimView.userInteractionEnabled = NO;
        dimView.accessibilityElementsHidden = YES;
        dimView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        dimView.alpha = 0.0;
        dimView.opaque = NO;
        objc_setAssociatedObject(material, kCCFullscreenDimViewKey, dimView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [material addSubview:dimView]; // also brings it to front
    dimView.frame = material.bounds;
    dimView.backgroundColor = [color colorWithAlphaComponent:1.0];
    dimView.hidden = NO;
}

// dim follows the blur thats on screen
static void ccSyncFullscreenDimForRoot(UIView *overlayRoot) {
    UIView *material = ccFullscreenBackdropMaterial(overlayRoot);
    if (!material || material.superview != overlayRoot) {
        ccApplyFullscreenBackdropStyle(overlayRoot);
        material = ccFullscreenBackdropMaterial(overlayRoot);
    }
    UIView *dimView = ccFullscreenDimView(overlayRoot);
    if (!dimView) return;
    CGFloat alpha = lgHostEnabled(@"ControlCenter") ? CGColorGetAlpha(ccFullscreenDimColor().CGColor) : 0.0;
    CGFloat cap = ccFullscreenBlurRadius(), radius = ccBlurRadiusInLayerTree(material.layer, YES);
    dimView.hidden = alpha <= 0.001;
    if (dimView.hidden) alpha = 0.0;
    dimView.alpha = cap > 0.001 && radius >= 0.0 ? alpha * fmin(1.0, radius / cap) : alpha;
}

@interface LGCCFullscreenDimSyncDriver : NSObject
@end

static __weak UIView *sCCFullscreenDimRoot;
static CADisplayLink *sCCFullscreenDimDisplayLink;
static CFTimeInterval sCCFullscreenDimSyncDeadline, sCCFullscreenDimSyncHardDeadline;

@implementation LGCCFullscreenDimSyncDriver
+ (void)tick:(CADisplayLink *)displayLink {
    UIView *root = sCCFullscreenDimRoot;
    if (root) ccSyncFullscreenDimForRoot(root);
    CALayer *layer = ccFullscreenBackdropMaterial(root).layer;
    CGFloat model = ccBlurRadiusInLayerTree(layer, NO), presented = ccBlurRadiusInLayerTree(layer, YES);
    BOOL settled = model >= 0.0 && presented >= 0.0 && fabs(model - presented) <= 0.025;
    CFTimeInterval now = CACurrentMediaTime();
    if (!root || (settled && now >= sCCFullscreenDimSyncDeadline) || now >= sCCFullscreenDimSyncHardDeadline) displayLink.paused = YES;
}
@end

static void ccKickFullscreenDimSync(UIView *overlayRoot) {
    if (!overlayRoot) return;
    CFTimeInterval now = CACurrentMediaTime();
    sCCFullscreenDimSyncDeadline = now + 0.18;
    sCCFullscreenDimSyncHardDeadline = now + 1.25;
    sCCFullscreenDimRoot = overlayRoot;
    if (!sCCFullscreenDimDisplayLink) {
        sCCFullscreenDimDisplayLink = [CADisplayLink displayLinkWithTarget:LGCCFullscreenDimSyncDriver.class selector:@selector(tick:)];
        [sCCFullscreenDimDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    sCCFullscreenDimDisplayLink.paused = NO;
}

// these cap values going into a layer or filter
// they return the overlay root if its dim has to update
static UIView *ccCapIncomingValue(id object, NSString *keyPath, id *value) {
    if (!ccBlurIsCapped(object) || ![keyPath isKindOfClass:NSString.class] ||
        ![ccBlurRadiusKeys() containsObject:[keyPath componentsSeparatedByString:@"."].lastObject]) return nil;
    *value = ccClampedBlurRadiusValue(*value, ccFullscreenBlurRadius());
    return objc_getAssociatedObject(object, kCCFullscreenOverlayRootKey);
}

static UIView *ccCapIncomingFilters(CALayer *layer, NSArray *filters) {
    if (!ccBlurIsCapped(layer) || (filters && ![filters isKindOfClass:NSArray.class])) return nil;
    UIView *overlayRoot = objc_getAssociatedObject(layer, kCCFullscreenOverlayRootKey);
    CGFloat radius = ccBlurRadiusFromFilters(filters);
    ccAssociateOverlayRootWithFilters(filters, overlayRoot);
    ccSetBlurCapOnFilters(filters, YES, ccFullscreenBlurRadius());
    return radius >= 0.0 ? overlayRoot : nil;
}

static void *kCCRoundOriginalStateKey = &kCCRoundOriginalStateKey;
static void *kCCRoundDesiredRadiusKey = &kCCRoundDesiredRadiusKey;
static NSHashTable<UIView *> *sCCRoundedViews;

static void ccRestoreRoundState(UIView *view) {
    NSDictionary *original = objc_getAssociatedObject(view, kCCRoundOriginalStateKey);
    if (!original) return;
    objc_setAssociatedObject(view.layer, kCCRoundDesiredRadiusKey, nil, OBJC_ASSOCIATION_ASSIGN);
    [view.layer setValuesForKeysWithDictionary:original];
    objc_setAssociatedObject(view, kCCRoundOriginalStateKey, nil, OBJC_ASSOCIATION_ASSIGN);
    [sCCRoundedViews removeObject:view];
}

static void ccApplyOrRestoreRound(UIView *view, CGFloat radius, BOOL eligible) {
    if (!eligible || !lgHostEnabled(@"ControlCenter") || ccHasSBElasticHierarchy(view) ||
        CGRectGetWidth(view.bounds) < 2.0 || CGRectGetHeight(view.bounds) < 2.0) {
        ccRestoreRoundState(view);
        return;
    }
    CALayer *layer = view.layer;
    if (!objc_getAssociatedObject(view, kCCRoundOriginalStateKey)) {
        [sCCRoundedViews addObject:view];
        objc_setAssociatedObject(view, kCCRoundOriginalStateKey,
            [layer dictionaryWithValuesForKeys:@[ @"cornerRadius", @"cornerCurve", @"masksToBounds" ]], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(layer, kCCRoundDesiredRadiusKey, @(radius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (fabs(layer.cornerRadius - radius) > 0.5) layer.cornerRadius = radius;
    layer.cornerCurve = kCACornerCurveContinuous;
    layer.masksToBounds = YES;
}

static void ccRoundMaterialsInSubtree(UIView *view, CGFloat radius,
                                      BOOL eligible, NSUInteger depth) {
    if (depth > 6) return;
    for (UIView *sub in view.subviews) {
        if (isExactClass(sub, @"MTMaterialView")) {
            ccApplyOrRestoreRound(sub, radius, eligible);
            CGFloat glassRadius = ccGlassRadiusForMaterial(sub);
            if (glassRadius >= 0.0 && LGMaterialHasGlass(sub, kGlassKey))
                LGInstallRegisteredGlassInMaterial(sub, kGlassKey, @"ControlCenter",
                                                   UIEdgeInsetsZero, glassRadius, nil);
        } else {
            ccRoundMaterialsInSubtree(sub, radius, eligible, depth + 1);
        }
    }
}

static void ccRefreshContentContainerGlass(UIView *container);

static void roundSliderMaterials(UIView *slider) {
    CGFloat radius = ccPillRadius(slider);
    if (radius > 0.0) {
        BOOL eligible = !ccHasSBElasticHierarchy(slider);
        ccRoundMaterialsInSubtree(slider, radius, eligible, 0);
        if (isExactClass(slider.superview, @"CCUIContentModuleContentContainerView"))
            for (UIView *sibling in slider.superview.subviews)
                if (isExactClass(sibling, @"MTMaterialView")) ccApplyOrRestoreRound(sibling, radius, eligible);
    }
    UIView *container = LGAncestorOfClass(slider, NSClassFromString(@"CCUIContentModuleContentContainerView"));
    if (container) ccRefreshContentContainerGlass(container);
}

static void roundToggleFills(UIView *buttonModule) {
    UIView *module = ccModuleAncestor(buttonModule);
    BOOL eligible = module && ccIsModuleCandidate(module) &&
                    !ccHasSBElasticHierarchy(buttonModule) &&
                    !ccHasSBElasticHierarchy(module);
    CGFloat r = eligible ? ccModuleCornerRadius(module) : 0.0;
    for (UIView *child in buttonModule.subviews)
        if (isExactClass(child, @"UIView")) ccApplyOrRestoreRound(child, r, eligible);
}

static void roundModuleContainer(UIView *module) {
    if (!isExactClass(module, @"CCUIContentModuleContainerView")) return;
    BOOL eligible = ccIsModuleCandidate(module) && !ccHasSBElasticHierarchy(module);
    CGFloat r = eligible ? ccModuleCornerRadius(module) : 0.0;
    ccApplyOrRestoreRound(module, r, eligible);
    for (UIView *sub in module.subviews)
        if (ccIsContentContainer(sub)) ccApplyOrRestoreRound(sub, r, eligible);
}

static void ccRefreshWholeSliderFilter(LGLiveBackdropView *glass) {
    NSArray *previous = glass.lgBackdropLayer.filters;
    [glass applyFilters];
    if (previous != glass.lgBackdropLayer.filters && ![previous isEqual:glass.lgBackdropLayer.filters]) [glass updateSpecular];
}

static UIView *ccFindWholeSliderContent(UIView *root, BOOL findGlass, NSUInteger depth) {
    if (depth > 4) return nil;
    Class legacySlider = LGOSMajorVersion() == 13 ? NSClassFromString(@"CCUIBaseSliderView") : Nil;
    for (UIView *view in root.subviews) {
        if (findGlass ? ([view isKindOfClass:LGLiveBackdropView.class] && !view.hidden)
                      : (ccIsSliderView(view) || (legacySlider && [view isKindOfClass:legacySlider]))) return view;
        UIView *found = ccFindWholeSliderContent(view, findGlass, depth + 1);
        if (found) return found;
    }
    return nil;
}

static BOOL ccContainerHasWholeSlider(UIView *container) {
    CGSize size = container.bounds.size;
    if (size.height <= 220.0 || size.width <= 60.0) return NO;
    UIView *slider = ccFindWholeSliderContent(container, NO, 0);
    return slider && !slider.hidden &&
        fabs(slider.bounds.size.width - size.width) < 16.0 &&
        fabs(slider.bounds.size.height - size.height) < 16.0;
}

static void ccUpdateWholeSliderGlass(UIView *container) {
    NSInteger version = LGOSMajorVersion();
    if (!ccUsesLegacyWholeSliderPill() && version != 17) return;
    static void *hiddenKey = &hiddenKey;
    static void *pillKey = &pillKey;
    UIView *slider = ccFindWholeSliderContent(container, NO, 0);
    BOOL whole = ccContainerHasWholeSlider(container);
    if (ccUsesLegacyWholeSliderPill()) {
        if (!whole && [objc_getAssociatedObject(container, pillKey) boolValue])
            for (UIView *material in container.subviews)
                if (isExactClass(material, @"MTMaterialView")) ccRestoreRoundState(material);
        objc_setAssociatedObject(container, pillKey, whole ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL duplicate = lgHostEnabled(@"ControlCenter") && container.window && slider &&
        (version == 13 || version == 17) && whole &&
        ccFindWholeSliderContent(slider, YES, 0);
    for (UIView *view in container.subviews) {
        if (![view isKindOfClass:LGLiveBackdropView.class]) continue;
        NSNumber *original = objc_getAssociatedObject(view, hiddenKey);
        if (duplicate) {
            if (!original)
                objc_setAssociatedObject(view, hiddenKey, @(view.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            view.hidden = YES;
        } else if (original) {
            view.hidden = original.boolValue;
            objc_setAssociatedObject(view, hiddenKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
    }
}

static void ccScheduleWholeSliderSettling(UIView *container) {
    if (!ccUsesLegacyWholeSliderPill() || !lgHostEnabled(@"ControlCenter") || !container.window) return;
    static void *sizeKey = &sizeKey;
    static void *generationKey = &generationKey;
    CGSize size = container.bounds.size;
    NSValue *previous = objc_getAssociatedObject(container, sizeKey);
    if (previous && CGSizeEqualToSize(previous.CGSizeValue, size)) return;
    objc_setAssociatedObject(container, sizeKey, [NSValue valueWithCGSize:size], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSUInteger generation = [objc_getAssociatedObject(container, generationKey) unsignedIntegerValue] + 1;
    objc_setAssociatedObject(container, generationKey, @(generation), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (size.height <= 220.0 && (!previous || previous.CGSizeValue.height <= 220.0)) return;
    __weak UIView *weakContainer = container;
    for (NSNumber *delay in @[@0.12, @0.4, @0.9, @1.5]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            UIView *current = weakContainer;
            if (!current.window || !lgHostEnabled(@"ControlCenter") ||
                [objc_getAssociatedObject(current, generationKey) unsignedIntegerValue] != generation) return;
            UIView *slider = ccFindWholeSliderContent(current, NO, 0);
            [slider setNeedsLayout];
            [slider layoutIfNeeded];
            ccRefreshContentContainerGlass(current);
        });
    }
}

static void ccScheduleNowPlayingRefresh(UIView *view);

static void ccRefreshContentContainerGlass(UIView *container) {
    ccUpdateWholeSliderGlass(container);
    BOOL wholeSlider = ccUsesLegacyWholeSliderPill() && ccContainerHasWholeSlider(container);
    for (UIView *material in container.subviews) {
        if (!LGMaterialHasGlass(material, kGlassKey)) continue;
        CGFloat radius = ccGlassRadiusForMaterial(material);
        if (radius < 0.0) continue;
        ccApplyOrRestoreRound(material, radius, YES);
        LGLiveBackdropView *glass = LGInstallRegisteredGlassInMaterial(material, kGlassKey, @"ControlCenter", UIEdgeInsetsZero, radius, nil);
        if (wholeSlider) ccRefreshWholeSliderFilter(glass);
    }
    ccScheduleWholeSliderSettling(container);
    ccScheduleNowPlayingRefresh(container);
}

static void *kCCMediaBackdropMaskKey = &kCCMediaBackdropMaskKey;
static void *kCCMediaOriginalStyleKey = &kCCMediaOriginalStyleKey;
static void *kCCMediaPendingKey = &kCCMediaPendingKey;
static NSHashTable<UIView *> *sCCMediaBackdrops;
static NSHashTable<UIView *> *sCCMediaGlasses;
static UIUserInterfaceStyle sCCMediaReferenceStyle = UIUserInterfaceStyleUnspecified;

static UIView *ccFindView(UIView *root, Class cls) {
    return cls ? LGFindDescendant(root, ^BOOL(UIView *view) { return [view isKindOfClass:cls]; }) : nil;
}

static UIView *ccMediaView(UIView *module) {
    return ccFindView(module, NSClassFromString(@"MRUControlCenterView")) ?: ccFindView(module, NSClassFromString(@"MRUNowPlayingView"));
}

static void ccSetMediaBackdropMasked(UIView *view, BOOL masked) {
    CALayer *owned = objc_getAssociatedObject(view, kCCMediaBackdropMaskKey);
    if (masked) {
        if (view.layer.mask) return;
        if (!owned) {
            owned = [CALayer layer];
            objc_setAssociatedObject(view, kCCMediaBackdropMaskKey, owned, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [sCCMediaBackdrops addObject:view];
        }
        view.layer.mask = owned;
    } else if (owned) {
        if (view.layer.mask == owned) view.layer.mask = nil;
        objc_setAssociatedObject(view, kCCMediaBackdropMaskKey, nil, OBJC_ASSOCIATION_ASSIGN);
        [sCCMediaBackdrops removeObject:view];
    }
}

static void ccUpdateMediaBackdrops(UIView *root, NSUInteger depth) {
    if (depth > 8) return;
    BOOL glassVisible = NO;
    for (UIView *view in root.subviews)
        if ([view isKindOfClass:LGLiveBackdropView.class] && !view.hidden && view.alpha > 0.01)
            glassVisible = YES;
    Class backdrop = NSClassFromString(@"_UIBackdropView");
    for (UIView *view in root.subviews) {
        if (backdrop && [view isKindOfClass:backdrop])
            ccSetMediaBackdropMasked(view, glassVisible && lgHostEnabled(@"ControlCenter"));
        else if (![view isKindOfClass:LGLiveBackdropView.class])
            ccUpdateMediaBackdrops(view, depth + 1);
    }
}

static void ccSetMediaGlassStyle(UIView *root, UIUserInterfaceStyle style, NSUInteger depth) {
    if (depth > 8) return;
    for (UIView *view in root.subviews) {
        if ([view isKindOfClass:LGLiveBackdropView.class]) {
            if (!objc_getAssociatedObject(view, kCCMediaOriginalStyleKey)) {
                objc_setAssociatedObject(view, kCCMediaOriginalStyleKey, @(view.overrideUserInterfaceStyle),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [sCCMediaGlasses addObject:view];
            }
            if (view.overrideUserInterfaceStyle != style) view.overrideUserInterfaceStyle = style;
        } else {
            ccSetMediaGlassStyle(view, style, depth + 1);
        }
    }
}

static void ccRestoreNowPlayingChanges(void) {
    for (UIView *view in sCCMediaBackdrops.allObjects) ccSetMediaBackdropMasked(view, NO);
    for (UIView *view in sCCMediaGlasses.allObjects) {
        NSNumber *original = objc_getAssociatedObject(view, kCCMediaOriginalStyleKey);
        if (original) view.overrideUserInterfaceStyle = original.integerValue;
        objc_setAssociatedObject(view, kCCMediaOriginalStyleKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }
    [sCCMediaGlasses removeAllObjects];
    sCCMediaReferenceStyle = UIUserInterfaceStyleUnspecified;
}

static void ccApplyNowPlayingChanges(UIView *module) {
    if (!module.window || !lgHostEnabled(@"ControlCenter")) return;
    UIView *media = ccMediaView(module);
    if (!media) return;
    NSInteger version = LGOSMajorVersion();
    if (version == 15 || version == 16) {
        ccUpdateMediaBackdrops(media, 0);
    } else if (version == 17) {
        Class moduleClass = NSClassFromString(@"CCUIContentModuleContainerView");
        for (UIView *other in module.superview.subviews) {
            if (other == module || ![other isKindOfClass:moduleClass] ||
                ccFindView(other, NSClassFromString(@"MRUControlCenterView"))) continue;
            UIView *glass = ccFindView(other, LGLiveBackdropView.class);
            if (!glass || glass.hidden) continue;
            sCCMediaReferenceStyle = glass.traitCollection.userInterfaceStyle;
            break;
        }
        if (sCCMediaReferenceStyle == UIUserInterfaceStyleLight || sCCMediaReferenceStyle == UIUserInterfaceStyleDark)
            ccSetMediaGlassStyle(media, sCCMediaReferenceStyle, 0);
    }
}

static void ccScheduleNowPlayingRefresh(UIView *view) {
    NSInteger version = LGOSMajorVersion();
    if (version < 15 || version > 17 || !view.window || !lgHostEnabled(@"ControlCenter")) return;
    UIView *module = ccModuleAncestor(view);
    if (!module || objc_getAssociatedObject(module, kCCMediaPendingKey) || !ccMediaView(module)) return;
    objc_setAssociatedObject(module, kCCMediaPendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ccApplyNowPlayingChanges(module);
    __weak UIView *weakModule = module;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 350 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        UIView *current = weakModule;
        if (!current) return;
        objc_setAssociatedObject(current, kCCMediaPendingKey, nil, OBJC_ASSOCIATION_ASSIGN);
        ccApplyNowPlayingChanges(current);
    });
}

%group LGCCNowPlayingHooks
%hook MRUControlCenterView
- (void)layoutSubviews { %orig; ccScheduleNowPlayingRefresh((UIView *)self); }
%end
%hook MRUNowPlayingView
- (void)layoutSubviews { %orig; ccScheduleNowPlayingRefresh((UIView *)self); }
%end
%end

%hook CCUIContentModuleContainerView
- (void)layoutSubviews { %orig; roundModuleContainer((UIView *)self); }
- (void)didMoveToWindow { %orig; roundModuleContainer((UIView *)self); }
%end

%hook CCUIContentModuleContentContainerView
- (void)layoutSubviews { %orig; ccRefreshContentContainerGlass((UIView *)self); }
%end

%hook CCUIContentModuleContentContainer
- (void)layoutSubviews { %orig; ccRefreshContentContainerGlass((UIView *)self); }
%end

%hook CCUIButtonModuleView
- (void)layoutSubviews { %orig; roundToggleFills((UIView *)self); }
- (void)didMoveToWindow { %orig; roundToggleFills((UIView *)self); }
%end

%hook CCUIContinuousSliderView
- (void)layoutSubviews { %orig; roundSliderMaterials((UIView *)self); }
- (void)didMoveToWindow { %orig; roundSliderMaterials((UIView *)self); }
%end

%hook MRUContinuousSliderView
- (void)layoutSubviews { %orig; roundSliderMaterials((UIView *)self); }
- (void)didMoveToWindow { %orig; roundSliderMaterials((UIView *)self); }
%end

%hook CCUIModularControlCenterOverlayViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    UIView *root = ((UIViewController *)self).view;
    ccApplyFullscreenBackdropStyle(root);
    ccFullscreenDimView(root).alpha = 0.0;
    __weak UIView *weakRoot = root;
    dispatch_async(dispatch_get_main_queue(), ^{ ccApplyFullscreenBackdropStyle(weakRoot); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ ccApplyFullscreenBackdropStyle(weakRoot); });
}
- (void)viewDidAppear:(BOOL)animated { %orig; ccApplyFullscreenBackdropStyle(((UIViewController *)self).view); }
- (void)viewWillDisappear:(BOOL)animated { %orig; ccApplyFullscreenBackdropStyle(((UIViewController *)self).view); }
- (void)viewDidLayoutSubviews { %orig; ccApplyFullscreenBackdropStyle(((UIViewController *)self).view); }

%end

%hook CAFilter

- (void)setValue:(id)value forKey:(NSString *)key {
    UIView *overlayRoot = ccCapIncomingValue(self, key, &value);
    %orig(value, key);
    ccKickFullscreenDimSync(overlayRoot);
}

- (void)setValue:(id)value forKeyPath:(NSString *)keyPath {
    UIView *overlayRoot = ccCapIncomingValue(self, keyPath, &value);
    %orig(value, keyPath);
    ccKickFullscreenDimSync(overlayRoot);
}

%end

%hook CALayer

- (void)setCornerRadius:(CGFloat)radius {
    NSNumber *desired = objc_getAssociatedObject(self, kCCRoundDesiredRadiusKey);
    %orig(desired ? desired.doubleValue : radius);
}

- (void)setFilters:(NSArray *)filters {
    UIView *overlayRoot = ccCapIncomingFilters(self, filters);
    %orig(filters);
    ccKickFullscreenDimSync(overlayRoot);
}

- (void)setValue:(id)value forKey:(NSString *)key {
    UIView *overlayRoot = [key isEqualToString:@"backgroundFilters"] ? ccCapIncomingFilters(self, value) : nil;
    %orig(value, key);
    ccKickFullscreenDimSync(overlayRoot);
}

- (void)setValue:(id)value forKeyPath:(NSString *)keyPath {
    ccCapIncomingValue(self, keyPath, &value);
    %orig(value, keyPath);
}

- (void)addAnimation:(CAAnimation *)animation forKey:(NSString *)key {
    if (ccBlurIsCapped(self)) ccClampBlurAnimation(animation, ccFullscreenBlurRadius());
    NSNumber *desired = objc_getAssociatedObject(self, kCCRoundDesiredRadiusKey);
    NSString *keyPath = [animation respondsToSelector:@selector(keyPath)]
        ? [(id)animation keyPath] : nil;
    UIView *owner = [self.delegate isKindOfClass:UIView.class] ? (UIView *)self.delegate : nil;
    if (desired && !ccSliderAncestor(owner) && [keyPath isEqualToString:@"cornerRadius"]) {
        if ([animation isKindOfClass:CABasicAnimation.class]) {
            CABasicAnimation *basic = (CABasicAnimation *)animation;
            basic.fromValue = basic.toValue = desired;
            basic.byValue = nil;
        } else if ([animation isKindOfClass:CAKeyframeAnimation.class]) {
            CAKeyframeAnimation *keyframe = (CAKeyframeAnimation *)animation;
            NSMutableArray *values = [NSMutableArray array];
            while (values.count < keyframe.values.count) [values addObject:desired];
            keyframe.values = values;
        }
    }
    %orig(animation, key);
}

%end

%ctor {
    sCCOverlayRoots = [NSHashTable weakObjectsHashTable];
    sCCRoundedViews = [NSHashTable weakObjectsHashTable];
    %init;
    NSInteger version = LGOSMajorVersion();
    if (LGIsSpringBoardProcess() && version >= 15 && version <= 17) {
        sCCMediaBackdrops = [NSHashTable weakObjectsHashTable];
        sCCMediaGlasses = [NSHashTable weakObjectsHashTable];
        %init(LGCCNowPlayingHooks);
    }
    lgObservePreferenceReload(^{
        if (!lgHostEnabled(@"ControlCenter")) {
            for (UIView *view in sCCRoundedViews.allObjects) ccRestoreRoundState(view);
            ccRestoreNowPlayingChanges();
        } else {
            for (UIWindow *window in UIApplication.sharedApplication.windows) {
                UIView *media = ccFindView(window, NSClassFromString(@"MRUControlCenterView"));
                if (media) ccScheduleNowPlayingRefresh(media);
            }
        }
        for (UIView *root in sCCOverlayRoots.allObjects) {
            ccApplyFullscreenBackdropStyle(root);
            ccKickFullscreenDimSync(root);
        }
    });

    LGRegisterMaterialHost(@"ControlCenter", 110, ^BOOL(UIView *material) {
        return ccGlassRadiusForMaterial(material) >= 0.0;
    }, UIEdgeInsetsZero, ^CGFloat(UIView *material) {
        return ccGlassRadiusForMaterial(material);
    }, nil, nil);
}
