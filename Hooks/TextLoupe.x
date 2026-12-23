#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"

static NSHashTable<UIView *> *loupeViews;

static id loupeGet(id object, const char *name) {
    return objc_getAssociatedObject(object, sel_registerName(name));
}

static void loupeSet(id object, const char *name, id value) {
    if (object) objc_setAssociatedObject(object, sel_registerName(name), value, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// getter first, then ivar
static UIView *loupeView(UIView *owner, const char *name) {
    SEL getter = sel_registerName(name);
    id view = nil;
    if ([owner respondsToSelector:getter]) {
        view = ((id (*)(id, SEL))objc_msgSend)(owner, getter);
    } else {
        Ivar ivar = class_getInstanceVariable(owner.class, [@"_" stringByAppendingString:@(name)].UTF8String);
        const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
        if (type && type[0] == '@') view = object_getIvar(owner, ivar);
    }
    return [view isKindOfClass:UIView.class] ? view : nil;
}

typedef struct { CGFloat velocity, deformation, deformationVelocity; } LGLoupeAxis;

// stretch while dragging
@interface LGTextLoupeMotion : NSObject {
@public
    LGLoupeAxis x, y;
}
@property(nonatomic) CGPoint lastPosition;
@property(nonatomic) CFTimeInterval lastTime;
@property(nonatomic) CFTimeInterval lastMoveTime;
@property(nonatomic) CGRect baseBounds;
@property(nonatomic) CGRect appliedBounds;
@property(nonatomic, weak) UIView *content;
@end

@implementation LGTextLoupeMotion
@end

static void loupeRestoreMotion(UIView *loupe) {
    LGTextLoupeMotion *motion = loupeGet(loupe, "lg_textLoupeMotion");
    UIView *content = motion.content;
    if (!content || !CGRectEqualToRect(content.bounds, motion.appliedBounds) ||
        CGRectEqualToRect(motion.appliedBounds, motion.baseBounds)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    content.bounds = motion.baseBounds;
    [CATransaction commit];
}

static void loupeApplyMotion(LGTextLoupeMotion *motion) {
    UIView *content = motion.content;
    if (!content) return;
    CGRect base = content.bounds;
    CGFloat stretch = UIAccessibilityIsReduceMotionEnabled() ? 0.0 : motion->x.deformation - motion->y.deformation;
    CGFloat width = base.size.width * fmin(fmax(1.0 + stretch, 0.88), 1.14);
    CGFloat height = base.size.height * fmin(fmax(1.0 - stretch, 0.88), 1.14);
    motion.baseBounds = base;
    motion.appliedBounds = CGRectMake(base.origin.x + (base.size.width - width) * 0.5,
                                      base.origin.y + (base.size.height - height) * 0.5, width, height);
    content.bounds = motion.appliedBounds;
}

static void loupeStepAxis(LGLoupeAxis *axis, CGFloat moved, BOOL resting, CGFloat dt) {
    CGFloat raw = fmin(fmax(moved / dt, -3000.0), 3000.0);
    axis->velocity += (raw - axis->velocity) * (1.0 - exp(-dt / 0.07));
    if (resting) axis->velocity *= exp(-dt / 0.045);
    CGFloat drive = copysign(fmax(0.0, fabs(axis->velocity) - 150.0), axis->velocity);
    axis->deformation = LGLiquidSpringStep(axis->deformation, fmin(fmax(drive / 2600.0, -0.13), 0.15),
                                           &axis->deformationVelocity, 0.30, 0.60, dt);
}

static void loupeUpdateMotion(UIView *loupe, CFTimeInterval tickTime) {
    UIView *content = loupeView(loupe, "maskView") ?: [loupeGet(loupe, "lg_textLoupeGlass") superview];
    if (!content || content == loupe || !loupe.window || !lgHostEnabled(@"TextLoupe")) {
        loupeRestoreMotion(loupe);
        loupeSet(loupe, "lg_textLoupeMotion", nil);
        return;
    }
    if (content.bounds.size.width < 1 || content.bounds.size.height < 1) return;
    CGPoint position = [loupe convertPoint:CGPointMake(CGRectGetMidX(loupe.bounds), CGRectGetMidY(loupe.bounds)) toView:loupe.window];
    CFTimeInterval now = tickTime > 0.0 ? tickTime : CACurrentMediaTime();
    LGTextLoupeMotion *motion = loupeGet(loupe, "lg_textLoupeMotion");
    if (!motion || motion.content != content) {
        motion = [LGTextLoupeMotion new];
        motion.content = content;
        motion.lastPosition = position;
        motion.lastTime = motion.lastMoveTime = now;
        loupeSet(loupe, "lg_textLoupeMotion", motion);
    }
    CGFloat dt = MAX(1.0 / 240.0, MIN(1.0 / 30.0, now - motion.lastTime));
    CGFloat dx = position.x - motion.lastPosition.x, dy = position.y - motion.lastPosition.y;
    if (hypot(dx, dy) > 0.5) motion.lastMoveTime = now;
    BOOL resting = now - motion.lastMoveTime > 0.025;
    loupeStepAxis(&motion->x, dx, resting, dt);
    loupeStepAxis(&motion->y, dy, resting, dt);
    loupeApplyMotion(motion);
    motion.lastTime = now;
    motion.lastPosition = position;
}

// empty mask, stock keeps changing alpha and hidden
static void loupeSetStockFillHidden(UIView *view, BOOL hidden) {
    CALayer *mask = loupeGet(view, "lg_textLoupeFillMask");
    if (hidden) {
        if (!mask) {
            mask = [CALayer layer];
            loupeSet(view, "lg_textLoupeOriginalMask", view.layer.mask);
            loupeSet(view, "lg_textLoupeFillMask", mask);
        }
        view.layer.mask = mask;
    } else if (mask) {
        if (view.layer.mask == mask) view.layer.mask = loupeGet(view, "lg_textLoupeOriginalMask");
        loupeSet(view, "lg_textLoupeFillMask", nil);
        loupeSet(view, "lg_textLoupeOriginalMask", nil);
    }
}

static CGRect loupeVisibleRect(UIWindow *window) {
    CGRect onScreen = CGRectIntersection(window.bounds, [window convertRect:window.screen.bounds fromWindow:nil]);
    return CGRectIsEmpty(onScreen) ? window.bounds : onScreen;
}

// ignores the drag stretch
static BOOL loupeCutByScreen(UIView *view, LGTextLoupeMotion *motion) {
    if (!view.window) return NO;
    CGSize size = motion.baseBounds.size;
    BOOL stretched = motion.content == view && !CGSizeEqualToSize(size, CGSizeZero);
    CGRect rect = stretched
        ? [view.superview convertRect:CGRectMake(view.center.x - size.width * 0.5, view.center.y - size.height * 0.5, size.width, size.height) toView:nil]
        : [view convertRect:view.bounds toView:nil];
    return !CGRectContainsRect(CGRectInset(loupeVisibleRect(view.window), -0.5, -0.5), rect);
}

// keep it off the top edge, remembers where ios wanted it
static void loupeKeepOnScreen(UIView *content) {
    if (!content.window) return;
    NSNumber *placed = loupeGet(content, "lg_textLoupeSetY"), *wanted = loupeGet(content, "lg_textLoupeBaseY");
    CGPoint center = content.center;
    CGFloat base = placed && wanted && fabs(center.y - placed.doubleValue) < 0.01 ? wanted.doubleValue : center.y;
    CGRect rect = [content convertRect:content.bounds toView:nil];
    CGFloat top = CGRectGetMinY(rect) - (center.y - base);
    CGFloat y = base + fmin(fmax(CGRectGetMinY(loupeVisibleRect(content.window)) + 6.0 - top, 0.0), rect.size.height);
    if (fabs(center.y - y) > 0.01) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        content.center = CGPointMake(center.x, y);
        [CATransaction commit];
    }
    loupeSet(content, "lg_textLoupeSetY", @(y));
    loupeSet(content, "lg_textLoupeBaseY", @(base));
}

// crop to the text line
static void loupeSetBand(UIView *portal, BOOL on) {
    NSValue *full = loupeGet(portal, "lg_textLoupeFull");
    CGRect bounds = portal.bounds;
    if (!on) {
        if (!full) return;
        if (bounds.origin.y != 0.0) portal.bounds = full.CGRectValue;
        portal.layer.masksToBounds = NO;
        portal.layer.cornerRadius = 0.0;
        loupeSet(portal, "lg_textLoupeFull", nil);
        return;
    }
    if (bounds.origin.y == 0.0) {
        full = [NSValue valueWithCGRect:bounds];
        loupeSet(portal, "lg_textLoupeFull", full);
    }
    CGSize whole = full.CGRectValue.size;
    CGFloat height = floor(whole.height * 0.46);
    if (!full || height < 12.0) return;
    CGRect band = CGRectMake(0.0, floor((whole.height - height) * 0.5), whole.width, height);
    if (!CGRectEqualToRect(bounds, band)) portal.bounds = band;
    if (portal.layer.masksToBounds) return;
    portal.layer.masksToBounds = YES;
    portal.layer.cornerRadius = 12.0;
    portal.layer.cornerCurve = kCACornerCurveContinuous;
}

// show copies of the text field subviews so only the text gets magnified
static BOOL loupeSetTextOnly(UIView *loupe, UIView *holder, BOOL on) {
    UIView *wrap = loupeGet(loupe, "lg_textLoupeTextWrap");
    UIView *system = loupeView(loupe, "portalView");
    UIView *root = loupeView(system, "sourceView");
    Class portalClass = NSClassFromString(@"_UIPortalView");
    UIView *responder = nil;
    if (on && portalClass && root && system.superview == holder)
        responder = loupeView([root isKindOfClass:UIWindow.class] ? root : root.window, "firstResponder");
    if (!([responder isKindOfClass:UITextField.class] || [responder isKindOfClass:UITextView.class]) ||
        ![responder isDescendantOfView:root]) {
        if (wrap) {
            [wrap removeFromSuperview];
            loupeSet(loupe, "lg_textLoupeTextWrap", nil);
            system.hidden = NO;
        }
        return NO;
    }

    UIView *fill = loupeView(responder, "_backgroundView");
    NSMutableArray<UIView *> *parts = [NSMutableArray array];
    for (UIView *subview in responder.subviews)
        if (subview != fill) [parts addObject:subview];
    BOOL whole = parts.count == 0 || parts.count > 24;
    if (whole) [parts setArray:@[responder]];

    if (!wrap) {
        wrap = [UIView new];
        wrap.userInteractionEnabled = NO;
        UIView *newClip = [UIView new];
        newClip.clipsToBounds = YES;
        [wrap addSubview:newClip];
        loupeSet(loupe, "lg_textLoupeTextWrap", wrap);
    }
    UIView *clip = wrap.subviews.firstObject;
    if (wrap.superview != holder) [holder addSubview:wrap];
    if (![loupeGet(wrap, "lg_textLoupeParts") isEqualToArray:parts]) {
        [clip.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
        for (UIView *part in parts) {
            UIView *spot = [UIView new];
            UIView *copy = ((id (*)(id, SEL, id))objc_msgSend)([portalClass alloc], sel_registerName("initWithSourceView:"), part);
            if (copy) [spot addSubview:copy];
            [clip addSubview:spot];
        }
        loupeSet(wrap, "lg_textLoupeParts", [parts copy]);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    wrap.layer.anchorPoint = system.layer.anchorPoint;
    wrap.layer.bounds = system.layer.bounds;
    wrap.layer.position = system.layer.position;
    wrap.layer.transform = system.layer.transform;
    CGRect place = [responder convertRect:responder.bounds toView:root];
    clip.bounds = responder.bounds;
    clip.center = CGPointMake(CGRectGetMidX(place), CGRectGetMidY(place));
    [clip.subviews enumerateObjectsUsingBlock:^(UIView *spot, NSUInteger index, __unused BOOL *stop) {
        spot.frame = whole ? responder.bounds : parts[index].frame;
        spot.subviews.firstObject.frame = spot.bounds;
    }];
    [CATransaction commit];
    system.hidden = YES;
    return YES;
}

static BOOL loupeIsDark(UIView *loupe) {
    return loupe.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
}

static void loupeSetFrost(UIView *loupe, UIView *container, BOOL on) {
    UIView *frost = loupeGet(container, "lg_textLoupeFrost");
    frost.hidden = !on;
    if (!on) return;
    CGFloat radius = LG_prefFloat(@"TextLoupe.Blur", 6.0);
    if (!frost) {
        frost = [[UIView alloc] initWithFrame:container.bounds];
        frost.userInteractionEnabled = NO;
        LGBlurView *newBlur = [[LGBlurView alloc] initWithFrame:frost.bounds blurRadius:radius];
        newBlur.followsSurfaceLiquidity = YES;
        for (UIView *view in @[newBlur, [[UIView alloc] initWithFrame:frost.bounds]]) {
            view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [frost addSubview:view];
        }
        loupeSet(container, "lg_textLoupeFrost", frost);
    }
    if (container.subviews.firstObject != frost) [container insertSubview:frost atIndex:0];
    if (!CGRectEqualToRect(frost.frame, container.bounds)) frost.frame = container.bounds;
    ((LGBlurView *)frost.subviews.firstObject).blurRadius = radius;
    frost.subviews.lastObject.backgroundColor = [UIColor colorWithWhite:1.0 alpha:loupeIsDark(loupe) ? 0.10 : 0.18];
}

static void loupeSetClear(UIView *loupe, UIView *container, BOOL clear) {
    UIView *portal = loupeView(loupe, "portalContainerView");
    if (!container || !portal) return;
    loupeSetFrost(loupe, container, clear);
    loupeSetStockFillHidden(loupeView(loupe, "backgroundView"), clear);
    loupeSetStockFillHidden(loupeView(loupe, "glowView"), clear);
    BOOL textOnly = loupeSetTextOnly(loupe, portal, clear);
    loupeSetBand(portal, clear && !textOnly);
    CALayer *layer = container.layer;
    if (clear) {
        UIColor *backing = container.backgroundColor;
        if (backing && CGColorGetAlpha(backing.CGColor) > 0.0) {
            loupeSet(container, "lg_textLoupeBacking", backing);
            container.backgroundColor = UIColor.clearColor;
        }
        if (layer.borderWidth > 0.0 && layer.borderWidth <= 3.0) {
            loupeSet(container, "lg_textLoupeRing", @(layer.borderWidth));
            layer.borderWidth = 0.0;
        }
        return;
    }
    NSNumber *wanted = loupeGet(container, "lg_textLoupeBaseY"), *placed = loupeGet(container, "lg_textLoupeSetY");
    if (wanted && placed && fabs(container.center.y - placed.doubleValue) < 0.01)
        container.center = CGPointMake(container.center.x, wanted.doubleValue);
    UIColor *backing = loupeGet(container, "lg_textLoupeBacking");
    NSNumber *ring = loupeGet(container, "lg_textLoupeRing");
    if (backing) container.backgroundColor = backing;
    if (ring && layer.borderWidth == 0.0) layer.borderWidth = ring.doubleValue;
    const char *keys[] = {"lg_textLoupeBaseY", "lg_textLoupeSetY", "lg_textLoupeBacking", "lg_textLoupeRing"};
    for (int i = 0; i < 4; i++) loupeSet(container, keys[i], nil);
}

static CFTimeInterval sLoupeLastUpdate;

static void loupeUpdate(UIView *loupe) {
    sLoupeLastUpdate = CACurrentMediaTime();
    LGLiveBackdropView *glass = loupeGet(loupe, "lg_textLoupeGlass");
    LGTextLoupeMotion *motion = loupeGet(loupe, "lg_textLoupeMotion");
    UIView *content = nil;
    for (UIView *subview in loupe.subviews)
        if (subview != glass && subview.layer.masksToBounds && subview.layer.cornerRadius > 0.0) { content = subview; break; }
    UIView *parent = content ?: loupe;
    CGRect frame = parent.bounds;
    CGSize resting = motion.content == parent && !CGSizeEqualToSize(motion.baseBounds.size, CGSizeZero)
        ? motion.baseBounds.size : frame.size;
    CGFloat shortSide = MIN(resting.width, resting.height);
    if (!lgHostEnabled(@"TextLoupe") || shortSide < 20.0) {
        if (glass) {
            glass.hidden = YES;
            loupeSetClear(loupe, glass.superview, NO);
        }
        return;
    }
    if (!glass) {
        glass = LGCreateRegisteredGlass(frame, nil, @"TextLoupe");
        if (!glass) return;
        glass.lgNativeBlurRadiusOverride = @0;
        glass.userInteractionEnabled = NO;
        loupeSet(loupe, "lg_textLoupeGlass", glass);
    }
    if (glass.superview != parent) [parent addSubview:glass];
    else if (parent.subviews.lastObject != glass) [parent bringSubviewToFront:glass];
    if (content) loupeKeepOnScreen(content);
    BOOL cut = loupeCutByScreen(parent, motion);
    if (glass.hidden != cut) glass.hidden = cut;
    loupeSetClear(loupe, content, YES);

    CGFloat radius = MIN(content ? content.layer.cornerRadius : shortSide * 0.5, shortSide * 0.5);
    NSString *curve = parent.layer.cornerCurve;
    // no glass while its cut off, the frost draws the rim
    CALayer *frost = [loupeGet(content, "lg_textLoupeFrost") layer];
    if (cut) {
        frost.cornerRadius = radius;
        frost.cornerCurve = curve;
        frost.borderColor = [UIColor colorWithWhite:1.0 alpha:loupeIsDark(loupe) ? 0.45 : 0.7].CGColor;
    }
    frost.borderWidth = cut ? 1.0 : 0.0;
    if (!CGRectEqualToRect(glass.frame, frame)) glass.frame = frame;
    if (fabs(glass.layer.cornerRadius - radius) > 0.25 || (content && ![glass.layer.cornerCurve isEqualToString:curve])) {
        glass.layer.cornerRadius = radius;
        if (content) glass.layer.cornerCurve = curve;
        glass.layer.masksToBounds = YES;
        [glass applyFilters];
    }
}

static void loupeRefresh(UIView *loupe, dispatch_block_t motion) {
    @try {
        [UIView performWithoutAnimation:^{
            motion();
            if (CACurrentMediaTime() - sLoupeLastUpdate >= 1.0 / 70.0) loupeUpdate(loupe);
        }];
    } @catch (__unused id exception) {}
}

// this class only, make() gets the original
static void loupeHook(Class cls, SEL selector, id (^make)(IMP stock)) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return;
    IMP replacement = imp_implementationWithBlock(make(method_getImplementation(method)));
    if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) method_setImplementation(method, replacement);
}

%ctor {
    loupeViews = [NSHashTable weakObjectsHashTable];
    SEL layout = @selector(layoutSubviews), tick = sel_registerName("_displayLinkFired:");
    for (NSString *name in @[ @"_UITextLightLoupeView", @"_UITextMagnifiedLoupeView", @"UITextModernLoupeView" ]) {
        Class cls = NSClassFromString(name);
        loupeHook(cls, layout, ^id(IMP stock) {
            return ^(UIView *loupe) {
                loupeRestoreMotion(loupe);
                ((void (*)(id, SEL))stock)(loupe, layout);
                [loupeViews addObject:loupe];
                loupeRefresh(loupe, ^{
                    if (lgHostEnabled(@"TextLoupe") && loupe.window) loupeApplyMotion(loupeGet(loupe, "lg_textLoupeMotion"));
                });
            };
        });
        loupeHook(cls, tick, ^id(IMP stock) {
            return ^(UIView *loupe, CADisplayLink *link) {
                loupeRestoreMotion(loupe);
                ((void (*)(id, SEL, id))stock)(loupe, tick, link);
                loupeRefresh(loupe, ^{ loupeUpdateMotion(loupe, link.timestamp); });
            };
        });
    }
    lgObservePreferenceReload(^{
        for (UIView *loupe in loupeViews.allObjects) {
            loupeRestoreMotion(loupe);
            loupeSet(loupe, "lg_textLoupeMotion", nil);
            @try { loupeUpdate(loupe); }
            @catch (__unused NSException *exception) {}
        }
    });
}
