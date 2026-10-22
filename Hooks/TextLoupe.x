#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "../Shared/LGGlassKit.h"
#import "../Shared/LGFramework.h"
#import "../Shared/LGSharedSupport.h"
#import "../Shared/LGLiquidMotion.h"

#define KEY(name) ((const void *)sel_registerName(name))
#define LOUPE_CLASSES 3
static const char *loupeClassNames[LOUPE_CLASSES] = { "_UITextLightLoupeView", "_UITextMagnifiedLoupeView", "UITextModernLoupeView" };
static IMP origLoupeLayout[LOUPE_CLASSES];
static IMP origLoupeTick[LOUPE_CLASSES];
static int loupeHooks;
static NSHashTable<UIView *> *loupeViews;
static UIView *loupeView(UIView *loupe, const char *name);

@interface LGTextLoupeMotion : NSObject
@property(nonatomic) CGPoint lastPosition;
@property(nonatomic) CFTimeInterval lastTime;
@property(nonatomic) CGFloat velocity;
@property(nonatomic) BOOL vertical;
@property(nonatomic) CGSize scale;
@property(nonatomic) CGRect baseBounds;
@property(nonatomic) CGRect appliedBounds;
@property(nonatomic, weak) UIView *content;
@end

@implementation LGTextLoupeMotion
@end

static void loupeRestoreMotion(UIView *loupe) {
    LGTextLoupeMotion *motion = objc_getAssociatedObject(loupe, KEY("lg_textLoupeMotion"));
    if (motion.content && CGRectEqualToRect(motion.content.bounds, motion.appliedBounds))
        motion.content.bounds = motion.baseBounds;
}

static CGSize loupeMotionTarget(CGSize size, CGFloat velocity, BOOL vertical) {
    CGSize axisSize = vertical ? CGSizeMake(size.height, size.width) : size;
    LGLiquidDragState drag = LGLiquidDragStateMake(0, 0, 0, axisSize, velocity,
        MAX(1.0, axisSize.height - 5.4));
    drag.width = axisSize.width + (drag.width - axisSize.width) * 1.5;
    drag.height = MAX(1.0, axisSize.height + (drag.height - axisSize.height) * 1.5);
    return vertical ? CGSizeMake(drag.height / axisSize.height, drag.width / axisSize.width)
                    : CGSizeMake(drag.width / axisSize.width, drag.height / axisSize.height);
}

static void loupeApplyMotionGeometry(LGTextLoupeMotion *motion) {
    UIView *content = motion.content;
    if (!content) return;
    motion.baseBounds = content.bounds;
    CGSize size = motion.baseBounds.size;
    CGSize stretched = CGSizeMake(size.width * motion.scale.width, size.height * motion.scale.height);
    motion.appliedBounds = CGRectMake(CGRectGetMidX(motion.baseBounds) - stretched.width * 0.5,
        CGRectGetMidY(motion.baseBounds) - stretched.height * 0.5, stretched.width, stretched.height);
    content.bounds = motion.appliedBounds;
}

static void loupeUpdateMotion(UIView *loupe) {
    UIView *content = loupeView(loupe, "maskView");
    if (!content) content = [objc_getAssociatedObject(loupe, KEY("lg_textLoupeGlass")) superview];
    if (!content || content == loupe || !loupe.window || !lgHostEnabled(@"TextLoupe")) {
        loupeRestoreMotion(loupe);
        objc_setAssociatedObject(loupe, KEY("lg_textLoupeMotion"), nil, OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    CGSize size = content.bounds.size;
    if (size.width < 1 || size.height < 1) return;
    CGPoint position = [loupe convertPoint:CGPointMake(CGRectGetMidX(loupe.bounds), CGRectGetMidY(loupe.bounds))
                                   toView:loupe.window];
    CFTimeInterval now = CACurrentMediaTime();
    LGTextLoupeMotion *motion = objc_getAssociatedObject(loupe, KEY("lg_textLoupeMotion"));
    if (!motion || motion.content != content || now - motion.lastTime > 0.1) {
        motion = [LGTextLoupeMotion new];
        motion.content = content;
        motion.scale = CGSizeMake(1, 1);
        motion.lastPosition = position;
        motion.lastTime = now;
        objc_setAssociatedObject(loupe, KEY("lg_textLoupeMotion"), motion, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGFloat dt = MAX(1.0 / 240.0, MIN(1.0 / 30.0, now - motion.lastTime));
    CGFloat deltaX = position.x - motion.lastPosition.x;
    CGFloat deltaY = position.y - motion.lastPosition.y;
    motion.velocity = LGLiquidFilteredVelocity(motion.velocity, hypot(deltaX, deltaY) / dt);
    if (hypot(deltaX, deltaY) > 0.01) motion.vertical = fabs(deltaY) > fabs(deltaX);
    CGSize target = loupeMotionTarget(size, motion.velocity, motion.vertical);
    LGLiquidRenderedState next = LGLiquidRenderedStateStep(
        LGLiquidRenderedStateMake(0, motion.scale), LGLiquidRenderedStateMake(0, target),
        motion.velocity > 20, dt);
    motion.scale = CGSizeMake(next.width, next.height);
    loupeApplyMotionGeometry(motion);
    motion.lastTime = now;
    motion.lastPosition = position;
}

static UIView *loupeView(UIView *loupe, const char *name) {
    SEL getter = sel_registerName(name);
    id view = nil;
    if ([loupe respondsToSelector:getter]) {
        view = ((id (*)(id, SEL))objc_msgSend)(loupe, getter);
    } else {
        NSString *ivarName = [@"_" stringByAppendingString:NSStringFromSelector(getter)];
        Ivar ivar = class_getInstanceVariable(loupe.class, ivarName.UTF8String);
        const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
        if (type && type[0] == '@') view = object_getIvar(loupe, ivar);
    }
    return [view isKindOfClass:UIView.class] ? view : nil;
}

static void loupeSetStockFillHidden(UIView *view, BOOL hidden) {
    if (!view) return;
    CALayer *mask = objc_getAssociatedObject(view, KEY("lg_textLoupeFillMask"));
    if (hidden) {
        if (!mask) {
            objc_setAssociatedObject(view, KEY("lg_textLoupeOriginalMask"),
                view.layer.mask ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            mask = [CALayer layer];
            objc_setAssociatedObject(view, KEY("lg_textLoupeFillMask"), mask,
                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        view.layer.mask = mask;
    } else if (mask) {
        id original = objc_getAssociatedObject(view, KEY("lg_textLoupeOriginalMask"));
        if (view.layer.mask == mask) view.layer.mask = original == NSNull.null ? nil : original;
        objc_setAssociatedObject(view, KEY("lg_textLoupeFillMask"), nil, OBJC_ASSOCIATION_ASSIGN);
        objc_setAssociatedObject(view, KEY("lg_textLoupeOriginalMask"), nil, OBJC_ASSOCIATION_ASSIGN);
    }
}

static BOOL loupeCutByScreen(UIView *view) {
	UIWindow *window = [view window];
	if (!window) return NO;
	CGRect rect = [view convertRect:[view bounds] toView:nil];
	CGRect visible = [window bounds];
	UIScreen *screen = [window screen];
	if (screen) {
		CGRect onScreen = CGRectIntersection(visible, [window convertRect:[screen bounds] fromWindow:nil]);
		if (!CGRectIsEmpty(onScreen)) visible = onScreen;
	}
	return CGRectGetMinX(rect) < CGRectGetMinX(visible) - 0.5 || CGRectGetMinY(rect) < CGRectGetMinY(visible) - 0.5
	    || CGRectGetMaxX(rect) > CGRectGetMaxX(visible) + 0.5 || CGRectGetMaxY(rect) > CGRectGetMaxY(visible) + 0.5;
}

#define LOUPE_TOP_GAP 6.0
static void loupeKeepOnScreen(UIView *content) {
	UIWindow *window = [content window];
	if (!window) return;
	NSNumber *setNumber = objc_getAssociatedObject(content, KEY("lg_textLoupeSetY")), *baseNumber = objc_getAssociatedObject(content, KEY("lg_textLoupeBaseY"));
	CGPoint center = [content center];

	CGFloat base = (setNumber && baseNumber && fabs(center.y - [setNumber doubleValue]) < 0.01) ? [baseNumber doubleValue] : center.y;
	CGRect rect = [content convertRect:[content bounds] toView:nil];
	CGRect visible = [window bounds];
	UIScreen *screen = [window screen];
	if (screen) {
		CGRect onScreen = CGRectIntersection(visible, [window convertRect:[screen bounds] fromWindow:nil]);
		if (!CGRectIsEmpty(onScreen)) visible = onScreen;
	}
	CGFloat top = CGRectGetMinY(rect) - (center.y - base);
	CGFloat need = CGRectGetMinY(visible) + LOUPE_TOP_GAP - top;
	if (need < 0.0) need = 0.0;
	if (need > rect.size.height) need = rect.size.height;
	CGFloat y = base + need;
	if (fabs(center.y - y) > 0.01) {
		[CATransaction begin];
		[CATransaction setDisableActions:YES];
		[content setCenter:CGPointMake(center.x, y)];
		[CATransaction commit];
	}
	objc_setAssociatedObject(content, KEY("lg_textLoupeSetY"), [NSNumber numberWithDouble:y], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	objc_setAssociatedObject(content, KEY("lg_textLoupeBaseY"), [NSNumber numberWithDouble:base], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#define LOUPE_RING_MAX 3.0

#define LOUPE_BAND 0.46
#define LOUPE_BAND_RADIUS 12.0

static void loupeSetBand(UIView *portal, BOOL on) {
	NSValue *full = objc_getAssociatedObject(portal, KEY("lg_textLoupeFull"));
	CGRect bounds = [portal bounds];
	if (!on) {
		if (!full) return;
		if (bounds.origin.y != 0.0) [portal setBounds:[full CGRectValue]];
		[[portal layer] setMasksToBounds:NO];
		[[portal layer] setCornerRadius:0.0];
		objc_setAssociatedObject(portal, KEY("lg_textLoupeFull"), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		return;
	}

	if (bounds.origin.y == 0.0) {
		full = [NSValue valueWithCGRect:bounds];
		objc_setAssociatedObject(portal, KEY("lg_textLoupeFull"), full, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
	if (!full) return;
	CGRect whole = [full CGRectValue];
	CGFloat height = floor(whole.size.height * LOUPE_BAND);
	if (height < 12.0) return;
	CGRect band = CGRectMake(0.0, floor((whole.size.height - height) * 0.5), whole.size.width, height);
	if (!CGRectEqualToRect(bounds, band)) [portal setBounds:band];
	if (![[portal layer] masksToBounds]) {
		[[portal layer] setMasksToBounds:YES];
		[[portal layer] setCornerRadius:LOUPE_BAND_RADIUS];
		[[portal layer] setCornerCurve:kCACornerCurveContinuous];
	}
}

static BOOL loupeSetTextOnly(UIView *loupe, UIView *holder, BOOL on) {
	UIView *wrap = objc_getAssociatedObject(loupe, KEY("lg_textLoupeTextWrap"));
    SEL sourceSel = sel_registerName("sourceView");
    UIView *system = loupeView(loupe, "portalView");
	UIView *root = [system respondsToSelector:sourceSel] ? ((id (*)(id, SEL))objc_msgSend)(system, sourceSel) : nil;
	UIView *responder = nil;
	Class portalClass = objc_getClass("_UIPortalView");
	if (on && portalClass && [root isKindOfClass:[UIView class]] && [system superview] == holder) {
		UIWindow *window = [root isKindOfClass:[UIWindow class]] ? (UIWindow *)root : [root window];
		SEL firstSel = sel_registerName("firstResponder");
		responder = ([window respondsToSelector:firstSel] ? ((id (*)(id, SEL))objc_msgSend)(window, firstSel) : nil);
		if (!([responder isKindOfClass:[UITextField class]] || [responder isKindOfClass:[UITextView class]])
		    || ![responder isDescendantOfView:root]) responder = nil;
	}
	if (!responder) {
		if (wrap) {
			[wrap removeFromSuperview];
			objc_setAssociatedObject(loupe, KEY("lg_textLoupeTextWrap"), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
			if ([system isHidden]) [system setHidden:NO];
		}
		return NO;
	}

	UIView *fill = nil;
	SEL fillSel = sel_registerName("_backgroundView");
	if ([responder respondsToSelector:fillSel]) fill = ((id (*)(id, SEL))objc_msgSend)(responder, fillSel);

	NSMutableArray *parts = [NSMutableArray array];
	for (UIView *sub in [responder subviews]) if (sub != fill) [parts addObject:sub];
	if ([parts count] == 0 || [parts count] > 24) parts = [NSMutableArray arrayWithObject:responder];
	BOOL whole = [parts count] == 1 && [parts objectAtIndex:0] == responder;

	UIView *clip = objc_getAssociatedObject(wrap, KEY("lg_textLoupeClip"));
	if (!wrap) {
		wrap = [[UIView alloc] initWithFrame:CGRectZero];
		[wrap setUserInteractionEnabled:NO];
		clip = [[UIView alloc] initWithFrame:CGRectZero];
		[clip setClipsToBounds:YES];
		[wrap addSubview:clip];
		objc_setAssociatedObject(wrap, KEY("lg_textLoupeClip"), clip, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		objc_setAssociatedObject(loupe, KEY("lg_textLoupeTextWrap"), wrap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
	if ([wrap superview] != holder) [holder addSubview:wrap];
	NSArray *known = objc_getAssociatedObject(wrap, KEY("lg_textLoupeParts"));
	if (![known isEqualToArray:parts]) {
		for (UIView *old in [[clip subviews] copy]) [old removeFromSuperview];
		for (UIView *part in parts) {
			UIView *copy = ((id (*)(id, SEL, id))objc_msgSend)([portalClass alloc], sel_registerName("initWithSourceView:"), part);
			if (!copy) continue;
			[copy setUserInteractionEnabled:NO];

			UIView *spot = [[UIView alloc] initWithFrame:CGRectZero];
			[spot setUserInteractionEnabled:NO];
			[spot addSubview:copy];
			[clip addSubview:spot];
		}
		objc_setAssociatedObject(wrap, KEY("lg_textLoupeParts"), [parts copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	CALayer *from = [system layer], *to = [wrap layer];
	[to setAnchorPoint:[from anchorPoint]];
	[to setBounds:[from bounds]];
	[to setPosition:[from position]];
	[to setTransform:[from transform]];

	CGRect place = [responder convertRect:[responder bounds] toView:root];
	[clip setBounds:[responder bounds]];
	[clip setCenter:CGPointMake(CGRectGetMidX(place), CGRectGetMidY(place))];
	NSArray *copies = [clip subviews];
    for (NSUInteger index = 0; index < [copies count] && index < [parts count]; index++) {
        UIView *part = [parts objectAtIndex:index];
        UIView *spot = [copies objectAtIndex:index];
		[spot setFrame:whole ? [responder bounds] : [part frame]];
		[(UIView *)[[spot subviews] firstObject] setFrame:[spot bounds]];
	}

	[CATransaction commit];
	if (![system isHidden]) [system setHidden:YES];
	return YES;
}

static void loupeSetFrost(UIView *loupe, UIView *container, BOOL on) {
	UIView *frost = objc_getAssociatedObject(container, KEY("lg_textLoupeFrost"));
	if (!on) {
		if (frost && ![frost isHidden]) [frost setHidden:YES];
		return;
	}
	UIView *blur = objc_getAssociatedObject(frost, KEY("lg_textLoupeFrostBlur")), *wash = objc_getAssociatedObject(frost, KEY("lg_textLoupeFrostWash"));
	if (!frost) {
		frost = [[UIView alloc] initWithFrame:[container bounds]];
		[frost setUserInteractionEnabled:NO];
        {
            blur = [[LGBlurView alloc] initWithFrame:frost.bounds
                blurRadius:LG_prefFloat(@"TextLoupe.Blur", 6.0)];
            ((LGBlurView *)blur).followsSurfaceLiquidity = YES;
			[blur setUserInteractionEnabled:NO];
			[blur setAutoresizingMask:UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight];
			[frost addSubview:blur];
			objc_setAssociatedObject(frost, KEY("lg_textLoupeFrostBlur"), blur, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		}
		wash = [[UIView alloc] initWithFrame:[frost bounds]];
		[wash setUserInteractionEnabled:NO];
		[wash setAutoresizingMask:UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight];
		[frost addSubview:wash];
		objc_setAssociatedObject(frost, KEY("lg_textLoupeFrostWash"), wash, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		objc_setAssociatedObject(container, KEY("lg_textLoupeFrost"), frost, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
	if ([frost superview] != container) [container insertSubview:frost atIndex:0];
	else if ([[container subviews] firstObject] != frost) [container sendSubviewToBack:frost];
	if (!CGRectEqualToRect([frost frame], [container bounds])) [frost setFrame:[container bounds]];
	if (blur) {
		@try { ((LGBlurView *)blur).blurRadius = LG_prefFloat(@"TextLoupe.Blur", 6.0); } @catch (id e) {}
	}
	BOOL dark = [[loupe traitCollection] userInterfaceStyle] == UIUserInterfaceStyleDark;
	UIColor *color = [UIColor colorWithWhite:1.0 alpha:dark ? 0.10 : 0.18];
	if (![[wash backgroundColor] isEqual:color]) [wash setBackgroundColor:color];
	if ([frost isHidden]) [frost setHidden:NO];
}

static void loupeSetClear(UIView *loupe, UIView *container, UIView *glass, BOOL clear) {
    if (!container) return;
    UIView *portal = loupeView(loupe, "portalContainerView");
	if (![portal isKindOfClass:[UIView class]]) return;
	loupeSetFrost(loupe, container, clear);
    loupeSetStockFillHidden(loupeView(loupe, "backgroundView"), clear);
    loupeSetStockFillHidden(loupeView(loupe, "glowView"), clear);
	if (!clear) {
        NSNumber *base = objc_getAssociatedObject(container, KEY("lg_textLoupeBaseY"));
        NSNumber *placed = objc_getAssociatedObject(container, KEY("lg_textLoupeSetY"));
        if (base && placed && fabs(container.center.y - placed.doubleValue) < 0.01)
            container.center = CGPointMake(container.center.x, base.doubleValue);
        objc_setAssociatedObject(container, KEY("lg_textLoupeBaseY"), nil, OBJC_ASSOCIATION_ASSIGN);
        objc_setAssociatedObject(container, KEY("lg_textLoupeSetY"), nil, OBJC_ASSOCIATION_ASSIGN);
		loupeSetTextOnly(loupe, portal, NO);
		loupeSetBand(portal, NO);
		UIColor *backing = objc_getAssociatedObject(container, KEY("lg_textLoupeBacking"));
		if (backing) {
			[container setBackgroundColor:backing];
			NSNumber *ring = objc_getAssociatedObject(container, KEY("lg_textLoupeRing"));
			if (ring && [[container layer] borderWidth] == 0.0) [[container layer] setBorderWidth:[ring doubleValue]];
			objc_setAssociatedObject(container, KEY("lg_textLoupeBacking"), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
			objc_setAssociatedObject(container, KEY("lg_textLoupeRing"), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		}
		return;
	}

	BOOL textOnly = loupeSetTextOnly(loupe, portal, YES);
	loupeSetBand(portal, !textOnly);
	UIColor *backing = [container backgroundColor];
	if (backing && CGColorGetAlpha([backing CGColor]) > 0.0) {
		objc_setAssociatedObject(container, KEY("lg_textLoupeBacking"), backing, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		[container setBackgroundColor:[UIColor clearColor]];
	}
	CGFloat ring = [[container layer] borderWidth];
	if (ring > 0.0 && ring <= LOUPE_RING_MAX) {
		objc_setAssociatedObject(container, KEY("lg_textLoupeRing"), [NSNumber numberWithDouble:ring], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
		[[container layer] setBorderWidth:0.0];
	}
}

static void loupeUpdate(UIView *loupe) {
	UIView *glass = objc_getAssociatedObject(loupe, KEY("lg_textLoupeGlass"));
	if (!lgHostEnabled(@"TextLoupe")) {
		if (glass) {
			if (![glass isHidden]) [glass setHidden:YES];
			loupeSetClear(loupe, [glass superview], glass, NO);
		}
		return;
	}

	UIView *content = nil;
	for (UIView *sub in [loupe subviews]) {
		if (sub == glass) continue;
		if ([[sub layer] masksToBounds] && [[sub layer] cornerRadius] > 0.0) { content = sub; break; }
	}
	UIView *parent = content ? content : loupe;
	CGRect frame = [parent bounds];
	CGFloat shortSide = MIN(frame.size.width, frame.size.height);
	if (shortSide < 20.0) {
		if (glass) {
			if (![glass isHidden]) [glass setHidden:YES];
			loupeSetClear(loupe, [glass superview], glass, NO);
		}
		return;
	}
	CGFloat radius = content ? [[content layer] cornerRadius] : shortSide * 0.5;
	if (radius > shortSide * 0.5) radius = shortSide * 0.5;
	if (!glass) {
		glass = LGCreateRegisteredGlass(frame, nil, @"TextLoupe");
		((LGLiveBackdropView *)glass).lgNativeBlurRadiusOverride = @0;
		if (!glass) return;
		[glass setUserInteractionEnabled:NO];
		objc_setAssociatedObject(loupe, KEY("lg_textLoupeGlass"), glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

	}
	if ([glass superview] != parent) [parent addSubview:glass];
	else if ([[parent subviews] lastObject] != glass) [parent bringSubviewToFront:glass];
	if (content) loupeKeepOnScreen(content);
	BOOL cut = loupeCutByScreen(parent);
	if ([glass isHidden] != cut) [glass setHidden:cut];

	loupeSetClear(loupe, content, glass, YES);
	UIView *frost = content ? objc_getAssociatedObject(content, KEY("lg_textLoupeFrost")) : nil;
	CGFloat edge = cut ? 1.0 : 0.0;
	if (frost && ([[frost layer] borderWidth] != edge || (cut && fabs([[frost layer] cornerRadius] - radius) > 0.25))) {
		BOOL dark = [[loupe traitCollection] userInterfaceStyle] == UIUserInterfaceStyleDark;
		[[frost layer] setCornerRadius:radius];
		[[frost layer] setCornerCurve:[[content layer] cornerCurve]];
		[[frost layer] setBorderColor:[[UIColor colorWithWhite:1.0 alpha:dark ? 0.45 : 0.7] CGColor]];
		[[frost layer] setBorderWidth:edge];
	}
	CGSize oldSize = [glass bounds].size;
	BOOL changed = fabs(oldSize.width - frame.size.width) > 0.5 || fabs(oldSize.height - frame.size.height) > 0.5
	            || fabs([[glass layer] cornerRadius] - radius) > 0.25;
	if (!CGRectEqualToRect([glass frame], frame)) [glass setFrame:frame];
	if (changed) {
		[[glass layer] setCornerRadius:radius];
		if (content) [[glass layer] setCornerCurve:[[content layer] cornerCurve]];
		[[glass layer] setMasksToBounds:YES];

		if ([glass respondsToSelector:@selector(applyFilters)]) ((void (*)(id, SEL))objc_msgSend)(glass, @selector(applyFilters));
	}

}

static void loupeLayoutFor(UIView *self, SEL _cmd, int index) {
    loupeRestoreMotion(self);
	((void (*)(id, SEL))origLoupeLayout[index])(self, _cmd);
    [loupeViews addObject:self];
    @try {
        [UIView performWithoutAnimation:^{
            LGTextLoupeMotion *motion = objc_getAssociatedObject(self, KEY("lg_textLoupeMotion"));
            if (lgHostEnabled(@"TextLoupe") && self.window) loupeApplyMotionGeometry(motion);
            loupeUpdate(self);
        }];
    } @catch (id e) {}
}
static void loupeLayout0(UIView *self, SEL _cmd) { loupeLayoutFor(self, _cmd, 0); }
static void loupeLayout1(UIView *self, SEL _cmd) { loupeLayoutFor(self, _cmd, 1); }
static void loupeLayout2(UIView *self, SEL _cmd) { loupeLayoutFor(self, _cmd, 2); }

static void loupeTickFor(UIView *self, SEL _cmd, id link, int index) {
    loupeRestoreMotion(self);
	((void (*)(id, SEL, id))origLoupeTick[index])(self, _cmd, link);

    @try {
        [UIView performWithoutAnimation:^{
            loupeUpdateMotion(self);
            loupeUpdate(self);
        }];
    } @catch (id e) {}
}
static void loupeTick0(UIView *self, SEL _cmd, id link) { loupeTickFor(self, _cmd, link, 0); }
static void loupeTick1(UIView *self, SEL _cmd, id link) { loupeTickFor(self, _cmd, link, 1); }
static void loupeTick2(UIView *self, SEL _cmd, id link) { loupeTickFor(self, _cmd, link, 2); }

static void installLoupe(void) {
	if (loupeHooks) return;
	SEL sel = sel_registerName("layoutSubviews");
	SEL tickSel = sel_registerName("_displayLinkFired:");
    for (int index = 0; index < LOUPE_CLASSES; index++) {
        Class cls = objc_getClass(loupeClassNames[index]);
		Method method = cls ? class_getInstanceMethod(cls, sel) : NULL;
		if (!method) continue;
        IMP layouts[] = { (IMP)loupeLayout0, (IMP)loupeLayout1, (IMP)loupeLayout2 };
        IMP mine = layouts[index];

        origLoupeLayout[index] = method_getImplementation(method);
		if (!class_addMethod(cls, sel, mine, method_getTypeEncoding(method)))
            origLoupeLayout[index] = method_setImplementation(method, mine);
		loupeHooks++;
		Method tick = class_getInstanceMethod(cls, tickSel);
		if (tick) {
            IMP ticks[] = { (IMP)loupeTick0, (IMP)loupeTick1, (IMP)loupeTick2 };
            IMP mineTick = ticks[index];
            origLoupeTick[index] = method_getImplementation(tick);
			if (!class_addMethod(cls, tickSel, mineTick, method_getTypeEncoding(tick)))
                origLoupeTick[index] = method_setImplementation(tick, mineTick);
		}
	}
}

%ctor {
    if (LGIsExcludedSystemProcess()) return;
    loupeViews = [NSHashTable weakObjectsHashTable];
    installLoupe();
    lgObservePreferenceReload(^{
        for (UIView *loupe in loupeViews.allObjects) {
            loupeRestoreMotion(loupe);
            objc_setAssociatedObject(loupe, KEY("lg_textLoupeMotion"), nil, OBJC_ASSOCIATION_ASSIGN);
            @try { loupeUpdate(loupe); }
            @catch (__unused NSException *exception) {}
        }
    });
}

