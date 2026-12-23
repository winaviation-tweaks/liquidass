#import <UIKit/UIKit.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"
#import <objc/runtime.h>

static BOOL LGIsPlatterMaterial(UIView *material) {
    Class platterClass = NSClassFromString(@"PLPlatterView"), materialClass = NSClassFromString(@"MTMaterialView");
    for (UIView *v = material.superview; v; v = v.superview) {
        if ([v isKindOfClass:platterClass]) return YES;
        if ([v isKindOfClass:materialClass]) return NO;
    }
    return NO;
}

static UIView *LGPlatterActionButtonAncestor(UIView *material) {
    Class materialClass = NSClassFromString(@"MTMaterialView");
    for (UIView *v = material.superview; v; v = v.superview) {
        NSString *name = NSStringFromClass(v.class);
        if ([name isEqualToString:@"PLPlatterActionButton"] ||
            [name isEqualToString:@"NCNotificationListCellActionButton"])
            return v;
        if ([v isKindOfClass:materialClass]) return nil;
    }
    return nil;
}

static UIView *LGNotificationCell(UIView *view) {
    return LGAncestorOfClass(view, NSClassFromString(@"NCNotificationListCell"));
}

static BOOL LGResponderChainContainsClass(UIResponder *responder, NSString *name) {
    Class cls = NSClassFromString(name);
    for (UIResponder *r = responder; r; r = r.nextResponder)
        if ([r isKindOfClass:cls]) return YES;
    return NO;
}

static void *kLGPlatterClassificationKey = &kLGPlatterClassificationKey;
static char kLGNotificationCellGlassKey;
static char kLGNotificationCellActionGlassesKey;
static char kLGNotificationPortalKey;
static char kLGNotificationGroupingCountKey;
static char kLGNotificationGroupingDisplayLinkKey;

@interface UIView (LGNotificationGrouping)
- (BOOL)isPerformingGroupingAnimation;
- (BOOL)isSubviewPerformingGroupingAnimation;
- (void)lg_updateNotificationGroupingClips:(CADisplayLink *)displayLink;
@end

@interface CALayer (LGNotificationPortal)
@property (nonatomic, strong) CALayer *sourceLayer;
@property (nonatomic) BOOL hidesSourceLayer;
@property (nonatomic) BOOL matchesPosition;
@property (nonatomic) BOOL matchesTransform;
@property (nonatomic) BOOL matchesOpacity;
@end
static char kLGNotificationCutsKey;
static NSString * const kLGNotificationClipMaskName = @"dylv.liquidass.notificationClip";

static BOOL LGIsTopBannerPresentation(UIView *view) {
    if (!view.window) return NO;
    if ([NSStringFromClass(view.window.class) isEqualToString:@"SBBannerWindow"]) return YES;
    if (hasAncestorOfClassName(view, @"BNContentViewControllerView")) return YES;
    if (LGResponderChainContainsClass(view, @"BNContentViewController")) return YES;
    return LGResponderChainContainsClass(view, @"SBNotificationPresentableViewController");
}

static UIView *LGNotificationAncestor(UIView *view) {
    for (UIView *ancestor = view; ancestor; ancestor = ancestor.superview) {
        NSString *name = NSStringFromClass(ancestor.class);
        if ([name isEqualToString:@"NCNotificationShortLookView"] ||
            [name isEqualToString:@"NCNotificationLongLookView"] ||
            [name isEqualToString:@"PLPlatterView"]) return ancestor;
    }
    return nil;
}

static UIColor *LGForcedPlatterTextColor(UIView *view) {
    if (!view) return nil;
    if (LGIsTopBannerPresentation(view))
        return lgHostEnabled(@"Banner") &&
               view.traitCollection.userInterfaceStyle == UIUserInterfaceStyleLight
            ? UIColor.blackColor : nil;
    if (!lgHostEnabled(@"Notification") || !LGNotificationAncestor(view)) return nil;
    return [LGGlassPreferenceValue(@"Notification.LabelColor") isEqual:@"black"]
        ? UIColor.blackColor : UIColor.whiteColor;
}

static NSAttributedString *LGAttributedTextWithColor(NSAttributedString *text, UIColor *color) {
    if (!color || !text.length) return text;
    NSMutableAttributedString *copy = [text mutableCopy];
    [copy addAttribute:NSForegroundColorAttributeName
                 value:color
                 range:NSMakeRange(0, copy.length)];
    return copy;
}

static void LGDisableLockscreenStackDimming(UIViewController *controller) {
    // stack dimming belongs to notifications and not top banners
    if (LGIsTopBannerPresentation(controller.view)) return;
    @try {
        UIView *dimming = [[controller valueForKey:@"viewForPreview"] valueForKey:@"stackDimmingOverlayView"] ?:
            [[controller valueForKey:@"contentSizeManagingView"] valueForKey:@"stackDimmingView"];
        dimming.hidden = lgHostEnabled(@"Notification");
    } @catch (__unused NSException *exception) {}
}

static CGFloat LGActionButtonRadius(UIView *material) {
    UIView *button = LGPlatterActionButtonAncestor(material) ?: material;
    if (button.layer.cornerRadius > 0.5) return button.layer.cornerRadius;
    if (material.layer.cornerRadius > 0.5) return material.layer.cornerRadius;
    return CGRectGetHeight(button.bounds) * 0.5;
}

static void LGClipNotificationLayer(CALayer *clip, CGRect bounds, CGFloat scale,
                                     NSArray<NSValue *> *cuts) {
    CAShapeLayer *mask = (CAShapeLayer *)clip.mask;
    if (mask && ![mask.name isEqualToString:kLGNotificationClipMaskName]) return;
    if (mask && CGRectEqualToRect(mask.bounds, bounds) && mask.contentsScale == scale &&
        [objc_getAssociatedObject(mask, &kLGNotificationCutsKey) isEqualToArray:cuts]) return;

    NSMutableArray<UIBezierPath *> *holes = [NSMutableArray array];
    BOOL cutsOverlap = NO, translucent = NO;
    for (NSUInteger i = 0; i < cuts.count; i += 3) {
        CGRect rect = cuts[i].CGRectValue;
        for (NSUInteger j = 0; !cutsOverlap && j < i; j += 3)
            cutsOverlap = CGRectIntersectsRect(rect, cuts[j].CGRectValue);
        translucent |= [(NSNumber *)cuts[i + 2] floatValue] < 1.0f;
        CGSize radius = cuts[i + 1].CGSizeValue;
        CGPathRef path = CGPathCreateWithRoundedRect(rect, radius.width, radius.height, NULL);
        [holes addObject:[UIBezierPath bezierPathWithCGPath:path]];
        CGPathRelease(path);
    }

    UIBezierPath *outline = [UIBezierPath bezierPathWithRect:bounds];
    CGPathRef visible = NULL;
    if (!translucent && !cutsOverlap) {
        for (UIBezierPath *hole in holes) [outline appendPath:hole];
        visible = CGPathRetain(outline.CGPath);
    }
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 160000
    else if (@available(iOS 16.0, *)) {
        if (!translucent) visible = CGPathRetain(outline.CGPath);
        for (UIBezierPath *hole in holes) {
            if (!visible) break;
            CGPathRef remaining = CGPathCreateCopyBySubtractingPath(visible, hole.CGPath, false);
            CGPathRelease(visible);
            visible = remaining;
        }
    }
#endif

    if (!mask) {
        mask = [CAShapeLayer layer];
        mask.name = kLGNotificationClipMaskName;
        mask.fillColor = UIColor.blackColor.CGColor;
        mask.fillRule = kCAFillRuleEvenOdd;
        mask.masksToBounds = YES;
    }
    mask.frame = bounds;
    mask.bounds = bounds;
    mask.contentsScale = scale;
    mask.path = visible;
    if (visible) {
        mask.contents = nil;
        CGPathRelease(visible);
    } else {
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
        format.opaque = NO;
        format.scale = scale;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:bounds.size format:format];
        UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGContextRef ctx = context.CGContext;
            CGContextTranslateCTM(ctx, -CGRectGetMinX(bounds), -CGRectGetMinY(bounds));
            [UIColor.blackColor setFill];
            UIRectFill(bounds);
            CGContextSetBlendMode(ctx, kCGBlendModeDestinationOut);
            for (NSUInteger i = 0; i < holes.count; i++) {
                CGContextSetAlpha(ctx, [(NSNumber *)cuts[i * 3 + 2] floatValue]);
                CGContextAddPath(ctx, holes[i].CGPath);
                CGContextFillPath(ctx);
            }
        }];
        mask.contents = (__bridge id)image.CGImage;
    }
    objc_setAssociatedObject(mask, &kLGNotificationCutsKey, cuts, OBJC_ASSOCIATION_COPY_NONATOMIC);
    clip.mask = mask;
}

static void LGRemoveNotificationPortal(UIView *cell) {
    CALayer *clip = objc_getAssociatedObject(cell, &kLGNotificationPortalKey);
    if (!clip) return;
    UIView *glass = objc_getAssociatedObject(cell, &kLGNotificationCellGlassKey);
    if ([glass.layer.mask.name isEqualToString:kLGNotificationClipMaskName]) glass.layer.mask = nil;
    CALayer *portal = clip.sublayers.firstObject;
    portal.hidesSourceLayer = NO;
    portal.sourceLayer = nil;
    [clip removeFromSuperlayer];
    objc_setAssociatedObject(cell, &kLGNotificationPortalKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL LGNotificationViewVisible(UIView *view, BOOL animated) {
    CALayer *presentation = animated ? view.layer.presentationLayer : nil;
    return !view.hidden && (presentation ? presentation.opacity : view.alpha) > 0.01;
}

static CALayer *LGNotificationPortalSource(UIView *glass, UIView *cell, BOOL animated) {
    Class platterClass = NSClassFromString(@"PLPlatterView");
    Class contentClass = NSClassFromString(@"PLPlatterCustomContentView");
    for (UIView *view = glass.superview; view && view != cell; view = view.superview) {
        if (!LGNotificationViewVisible(view, animated)) return nil;
        if (![view isKindOfClass:platterClass]) continue;
        for (UIView *child in view.subviews) {
            if ([child isKindOfClass:contentClass] && LGNotificationViewVisible(child, animated) &&
                !CGRectIsEmpty(child.bounds)) return child.layer;
        }
        break;
    }
    return nil;
}

static void LGUpdateNotificationPortal(UIView *list, UIView *cell, UIView *glass, CALayer *glassGeometry,
                                       CALayer *listGeometry, CGRect frame, CGFloat zPosition,
                                       NSArray<NSValue *> *cuts, BOOL animated) {
    CALayer *source = cuts.count ? LGNotificationPortalSource(glass, cell, animated) : nil;
    if (!source) {
        LGRemoveNotificationPortal(cell);
        return;
    }

    CALayer *clip = objc_getAssociatedObject(cell, &kLGNotificationPortalKey);
    CALayer *portal = clip.sublayers.firstObject;
    if (clip && (portal.sourceLayer != source || clip.superlayer != list.layer)) {
        LGRemoveNotificationPortal(cell);
        clip = nil;
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!clip) {
        portal = [NSClassFromString(@"CAPortalLayer") layer];
        if (!portal) {
            [CATransaction commit];
            return;
        }
        clip = [CALayer layer];
        clip.masksToBounds = YES;
        portal.matchesPosition = YES;
        portal.matchesTransform = YES;
        portal.matchesOpacity = YES;
        portal.sourceLayer = source;
        portal.hidesSourceLayer = YES;
        [clip addSublayer:portal];
        [list.layer addSublayer:clip];
        objc_setAssociatedObject(cell, &kLGNotificationPortalKey, clip, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGRectEqualToRect(clip.frame, frame)) clip.frame = frame;
    if (!CGRectEqualToRect(clip.bounds, frame)) clip.bounds = frame;
    if (clip.zPosition != zPosition) clip.zPosition = zPosition;
    if (!CGRectEqualToRect(portal.bounds, source.bounds)) portal.bounds = source.bounds;
    CGFloat scale = list.window.screen.scale;
    LGClipNotificationLayer(clip, frame, scale, cuts);

    CGFloat scaleX = CGRectGetWidth(glassGeometry.bounds) / CGRectGetWidth(frame);
    CGFloat scaleY = CGRectGetHeight(glassGeometry.bounds) / CGRectGetHeight(frame);
    NSMutableArray<NSValue *> *glassCuts = [NSMutableArray arrayWithCapacity:cuts.count];
    for (NSUInteger i = 0; i < cuts.count; i += 3) {
        CGRect rect = [glassGeometry convertRect:cuts[i].CGRectValue fromLayer:listGeometry];
        CGSize radius = cuts[i + 1].CGSizeValue;
        [glassCuts addObject:[NSValue valueWithCGRect:rect]];
        [glassCuts addObject:[NSValue valueWithCGSize:CGSizeMake(radius.width * scaleX, radius.height * scaleY)]];
        [glassCuts addObject:cuts[i + 2]];
    }
    LGClipNotificationLayer(glass.layer, CGRectInset(glass.bounds, -1, -1), scale, glassCuts);
    [CATransaction commit];
}

static BOOL LGNotificationGlassVisibleInCell(UIView *glass, UIView *cell, BOOL animated) {
    for (UIView *view = glass; view; view = view.superview) {
        if (!LGNotificationViewVisible(view, animated)) return NO;
        if (view == cell) return YES;
    }
    return NO;
}

static CGRect LGNotificationActionVisibleFrame(CALayer *action, CALayer *list) {
    CGRect frame = [action convertRect:action.bounds toLayer:list];
    for (CALayer *parent = action.superlayer; parent && parent != list; parent = parent.superlayer) {
        if (parent.masksToBounds)
            frame = CGRectIntersection(frame, [parent convertRect:parent.bounds toLayer:list]);
        if (CGRectIsEmpty(frame)) break;
    }
    return frame;
}

static void LGUpdateNotificationStackPortals(UIView *list, BOOL animated) {
    if (!list.window || LGOSMajorVersion() != 16) return;
    CALayer *listGeometry = animated ? list.layer.presentationLayer : list.layer;
    if (!listGeometry) return;
    NSMutableArray<UIView *> *cells = [NSMutableArray array];
    for (UIView *cell in list.subviews.reverseObjectEnumerator) {
        UIView *glass = objc_getAssociatedObject(cell, &kLGNotificationCellGlassKey);
        if (!glass) continue;
        if (LGNotificationGlassVisibleInCell(glass, cell, animated)) {
            if (animated && !glass.layer.presentationLayer) return;
            [cells addObject:cell];
        } else {
            LGRemoveNotificationPortal(cell);
            if (![glass isDescendantOfView:cell])
                objc_setAssociatedObject(cell, &kLGNotificationCellGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    [cells sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        if (a.layer.zPosition == b.layer.zPosition) return NSOrderedSame;
        return a.layer.zPosition > b.layer.zPosition ? NSOrderedAscending : NSOrderedDescending;
    }];

    CGFloat portalZ = cells.firstObject.layer.zPosition + 1.0;
    NSMutableArray<CALayer *> *foreground = [NSMutableArray array];
    NSMutableArray<NSValue *> *foregroundFrames = [NSMutableArray array];
    NSMutableArray<NSNumber *> *foregroundOpacity = [NSMutableArray array];
    for (UIView *cell in cells) {
        UIView *glass = objc_getAssociatedObject(cell, &kLGNotificationCellGlassKey);
        if (CGRectIsEmpty(glass.bounds)) {
            LGRemoveNotificationPortal(cell);
            continue;
        }
        CALayer *glassGeometry = animated ? glass.layer.presentationLayer : glass.layer;
        CGRect frame = [glassGeometry convertRect:glassGeometry.bounds toLayer:listGeometry];
        if (CGRectIsEmpty(frame)) {
            LGRemoveNotificationPortal(cell);
            continue;
        }
        NSMutableArray<NSValue *> *cuts = [NSMutableArray array];
        for (NSUInteger i = 0; i < foreground.count; ++i) {
            CGRect frontFrame = foregroundFrames[i].CGRectValue;
            if (!CGRectIntersectsRect(frame, frontFrame)) continue;
            CALayer *front = foreground[i];
            CGFloat radius = front.cornerRadius;
            CGSize radii = CGSizeMake(radius * CGRectGetWidth(frontFrame) / CGRectGetWidth(front.bounds),
                                      radius * CGRectGetHeight(frontFrame) / CGRectGetHeight(front.bounds));
            [cuts addObject:[NSValue valueWithCGRect:frontFrame]];
            [cuts addObject:[NSValue valueWithCGSize:radii]];
            [cuts addObject:foregroundOpacity[i]];
        }
        LGUpdateNotificationPortal(list, cell, glass, glassGeometry, listGeometry, frame, portalZ, cuts, animated);
        [foreground addObject:glassGeometry];
        [foregroundFrames addObject:[NSValue valueWithCGRect:frame]];
        [foregroundOpacity addObject:@1.0f];
        NSHashTable<UIView *> *actions = objc_getAssociatedObject(cell, &kLGNotificationCellActionGlassesKey);
        for (UIView *action in actions) {
            if (!LGNotificationGlassVisibleInCell(action, cell, animated)) continue;
            CALayer *geometry = animated ? action.layer.presentationLayer : action.layer;
            if (!geometry || CGRectIsEmpty(geometry.bounds)) continue;
            CGRect actionFrame = LGNotificationActionVisibleFrame(geometry, listGeometry);
            if (CGRectIsEmpty(actionFrame)) continue;
            [foreground addObject:geometry];
            [foregroundFrames addObject:[NSValue valueWithCGRect:actionFrame]];
            float opacity = 1.0f;
            for (CALayer *ancestor = geometry; ancestor && ancestor != listGeometry; ancestor = ancestor.superlayer)
                opacity *= ancestor.opacity;
            [foregroundOpacity addObject:@(opacity)];
        }
    }
}

static void LGUpdatePlatterGlass(UIView *material) {
    // one platter class serves banners notifications and action buttons
    if (!material.window || hasAncestorOfClassName(material, @"SBSwitcherAppSuggestionBannerView")) return;

    if (LGPlatterActionButtonAncestor(material)) {
        UIView *glass = LGInstallRegisteredGlassInMaterial(material, kGlassKey, @"Notification",
                                                           UIEdgeInsetsZero, LGActionButtonRadius(material), nil);
        UIView *cell = glass && LGOSMajorVersion() == 16 ? LGNotificationCell(material) : nil;
        if (!cell) return;
        NSHashTable<UIView *> *actions = objc_getAssociatedObject(cell, &kLGNotificationCellActionGlassesKey);
        if (!actions) {
            actions = [NSHashTable weakObjectsHashTable];
            objc_setAssociatedObject(cell, &kLGNotificationCellActionGlassesKey, actions, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if ([actions containsObject:glass]) return;
        [actions addObject:glass];
        [cell.superview setNeedsLayout];
    } else if (LGIsPlatterMaterial(material)) {
        BOOL topBanner = LGIsTopBannerPresentation(material);
        NSString *prefix = topBanner ? @"Banner" : @"Notification";
        NSString *previous = objc_getAssociatedObject(material, kLGPlatterClassificationKey);
        if (![previous isEqualToString:prefix]) {
            if (previous) LGRemoveGlassFromMaterial(material, kGlassKey);
            objc_setAssociatedObject(material, kLGPlatterClassificationKey, prefix, OBJC_ASSOCIATION_COPY_NONATOMIC);
        }
        UIView *glass = LGInstallRegisteredGlassInMaterial(material, kGlassKey, prefix, UIEdgeInsetsZero, -1.0, nil);
        UIView *cell = LGOSMajorVersion() == 16 ? LGNotificationCell(material) : nil;
        if (topBanner) glass = nil;
        if (!cell || glass == objc_getAssociatedObject(cell, &kLGNotificationCellGlassKey)) return;
        LGRemoveNotificationPortal(cell);
        objc_setAssociatedObject(cell, &kLGNotificationCellGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [cell.superview setNeedsLayout];
    }
}

%hook MTMaterialView
- (void)didMoveToWindow {
    %orig;
    LGUpdatePlatterGlass((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    LGUpdatePlatterGlass((UIView *)self);
}
%end

static NSUInteger LGNotificationGroupingCount(UIView *list) {
    return [objc_getAssociatedObject(list, &kLGNotificationGroupingCountKey) unsignedIntegerValue];
}

static void LGStopNotificationGroupingDisplayLink(UIView *list) {
    [(CADisplayLink *)objc_getAssociatedObject(list, &kLGNotificationGroupingDisplayLinkKey) invalidate];
    objc_setAssociatedObject(list, &kLGNotificationGroupingDisplayLinkKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%hook NCNotificationListView
- (void)layoutSubviews {
    %orig;
    UIView *list = (UIView *)self;
    if (!LGNotificationGroupingCount(list)) LGUpdateNotificationStackPortals(list, NO);
}

%new
- (void)lg_updateNotificationGroupingClips:(CADisplayLink *)displayLink {
    UIView *list = (UIView *)self;
    if (list.window) LGUpdateNotificationStackPortals(list, YES);
    else LGStopNotificationGroupingDisplayLink(list);
}

- (void)_performViewAnimationBlock:(void (^)(void))animation
                   completionBlock:(void (^)(BOOL, BOOL))completion
                        withTension:(double)tension friction:(double)friction {
    UIView *list = (UIView *)self;
    if (LGOSMajorVersion() != 16 ||
        !list.window || (![list isPerformingGroupingAnimation] && ![list isSubviewPerformingGroupingAnimation])) {
        %orig;
        return;
    }

    NSUInteger count = LGNotificationGroupingCount(list);
    objc_setAssociatedObject(list, &kLGNotificationGroupingCountKey, @(count + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!objc_getAssociatedObject(list, &kLGNotificationGroupingDisplayLinkKey)) {
        CADisplayLink *displayLink = [CADisplayLink displayLinkWithTarget:list
                                              selector:@selector(lg_updateNotificationGroupingClips:)];
        objc_setAssociatedObject(list, &kLGNotificationGroupingDisplayLinkKey,
                                 displayLink, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    __weak UIView *weakList = list;
    __block BOOL completed = NO;
    void (^finish)(BOOL, BOOL) = ^(BOOL finished, BOOL settled) {
        if (completion) completion(finished, settled);
        UIView *liveList = weakList;
        if (!liveList || completed) return;
        completed = YES;
        NSUInteger remaining = LGNotificationGroupingCount(liveList) - 1;
        objc_setAssociatedObject(liveList, &kLGNotificationGroupingCountKey,
                                 remaining ? @(remaining) : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!remaining) {
            LGStopNotificationGroupingDisplayLink(liveList);
            [liveList setNeedsLayout];
        }
    };
    %orig(animation, finish, tension, friction);
}
%end

static void LGUpdateNotificationSwipeClips(UIView *cell) {
    UIView *list = cell.superview;
    if (objc_getAssociatedObject(cell, &kLGNotificationCellGlassKey) && !LGNotificationGroupingCount(list))
        LGUpdateNotificationStackPortals(list, NO);
}

%hook PLActionButtonsPresentingView
- (void)setFrame:(CGRect)frame {
    UIView *presenter = (UIView *)self;
    CGRect oldFrame = presenter.frame;
    %orig;
    if (CGRectEqualToRect(oldFrame, presenter.frame) ||
        LGOSMajorVersion() != 16) return;
    LGUpdateNotificationSwipeClips(LGNotificationCell(presenter));
}
- (void)setAlpha:(CGFloat)alpha {
    UIView *presenter = (UIView *)self;
    CGFloat oldAlpha = presenter.alpha;
    %orig;
    if (oldAlpha != presenter.alpha && LGOSMajorVersion() == 16)
        LGUpdateNotificationSwipeClips(LGNotificationCell(presenter));
}
%end

%hook NCNotificationListCell
- (void)prepareForReuse {
    LGRemoveNotificationPortal((UIView *)self);
    %orig;
}
- (void)didMoveToWindow {
    %orig;
    UIView *cell = (UIView *)self;
    if (!cell.window) LGRemoveNotificationPortal(cell);
}
- (void)swipeInteraction:(id)interaction didMoveToNewXPosition:(CGFloat)position {
    %orig;
    LGUpdateNotificationSwipeClips((UIView *)self);
}
- (void)setTransform:(CGAffineTransform)transform {
    UIView *cell = (UIView *)self;
    BOOL changed = !CGAffineTransformEqualToTransform(cell.transform, transform);
    %orig;
    if (changed && objc_getAssociatedObject(cell, &kLGNotificationCellGlassKey))
        [cell.superview setNeedsLayout];
}
- (void)didMoveToSuperview {
    %orig;
    UIView *cell = (UIView *)self;
    LGRemoveNotificationPortal(cell);
    [cell.superview setNeedsLayout];
}
%end

static void LGApplyPlatterTextColor(UILabel *label) {
    UIColor *forced = LGForcedPlatterTextColor(label);
    if (!forced) return;
    if (label.attributedText.length) label.attributedText = LGAttributedTextWithColor(label.attributedText, forced);
    label.textColor = forced;
}

%hook UILabel
- (void)setTextColor:(UIColor *)color {
    %orig(LGForcedPlatterTextColor(self) ?: color);
}
- (void)setAttributedText:(NSAttributedString *)text {
    %orig(LGAttributedTextWithColor(text, LGForcedPlatterTextColor(self)));
}
- (void)didMoveToWindow {
    %orig;
    LGApplyPlatterTextColor(self);
}
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    %orig(previousTraitCollection);
    LGApplyPlatterTextColor(self);
}
%end

%hook NCNotificationShortLookViewController
- (void)viewDidLoad {
    %orig;
    LGDisableLockscreenStackDimming((UIViewController *)self);
}
- (void)viewDidLayoutSubviews {
    %orig;
    LGDisableLockscreenStackDimming((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    LGDisableLockscreenStackDimming((UIViewController *)self);
}
%end

// no stackDimmingOverlayView in ios 15 aand lower so the view controller view lazily builds _stackDimmingView here
%hook NCNotificationViewControllerView
- (void)configureStackDimmingForTransform:(CGAffineTransform)transform {
    %orig;
    if (@available(iOS 16.0, *)) return;
    Ivar ivar = class_getInstanceVariable(object_getClass(self), "_stackDimmingView");
    UIView *dimming = ivar ? object_getIvar(self, ivar) : nil;
    if ([dimming isKindOfClass:UIView.class])
        dimming.hidden = lgHostEnabled(@"Notification") && !LGIsTopBannerPresentation((UIView *)self);
}
%end
