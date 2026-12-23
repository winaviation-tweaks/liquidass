// Adapted from Soko (GPLv3); see NOTICES.md in project root.
// Combined work licensed under CC BY-NC 4.0
#import <QuartzCore/QuartzCore.h>


@interface LGClockSavedPosterDepthMask : NSObject
@property (nonatomic, strong) NSMapTable<UIView *, CAShapeLayer *> *masks;
@end

@implementation LGClockSavedPosterDepthMask
@end

static const void *kLGClockSavedPosterDepthMaskKey = &kLGClockSavedPosterDepthMaskKey;

static CSProminentDisplayView *LGClockSavedVisibleProminentDisplay(UIView *view) {
	if (view.hidden) return nil;
	if ([view isKindOfClass:NSClassFromString(@"CSProminentDisplayView")]) return view.alpha > 0.01 ? (CSProminentDisplayView *)view : nil;
	for (UIView *child in view.subviews) {
		CSProminentDisplayView *display = LGClockSavedVisibleProminentDisplay(child);
		if (display) return display;
	}
	return nil;
}

static NSHashTable<UIViewController *> *gLGClockSavedComplicationContainerViewControllers;
@implementation LGClockSavedPosterLayout


+ (void)clearDepthMaskForPosterCell:(UIView *)cell {
	LGClockSavedPosterDepthMask *state = objc_getAssociatedObject(cell, kLGClockSavedPosterDepthMaskKey);
	for (UIView *foreground in state.masks.keyEnumerator.allObjects) {
		if (foreground.layer.mask == [state.masks objectForKey:foreground]) foreground.layer.mask = nil;
	}
	objc_setAssociatedObject(cell, kLGClockSavedPosterDepthMaskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

+ (void)updateDepthMaskForPosterCell:(UIView *)cell {
	if (!LGClockInfoUsesBottomWidgets(LGClockPosterInfo(cell))) {
        [self clearDepthMaskForPosterCell:cell];
        return;
    }
    id layout = LGClockSavedPosterCellComplicationLayout(cell);
	NSArray *widgets = [layout respondsToSelector:@selector(complications)] ? [layout complications] : nil;
	CSProminentDisplayView *display = LGClockSavedVisibleProminentDisplay(cell);
	UIView *row = [display respondsToSelector:@selector(complicationRowView)] ? display.complicationRowView : nil;
	NSMutableArray<UIView *> *foregrounds = [NSMutableArray array];
	if ([widgets isKindOfClass:[NSArray class]] && widgets.count && row && !row.hidden &&
		!CGRectIsEmpty(row.bounds) && LGClockSavedIsPortrait(display.bounds)) {
		Class displayClass = NSClassFromString(@"CSProminentDisplayView");
		Class portalClass = NSClassFromString(@"_UIPortalView");
		BOOL afterDisplay = NO;
		for (UIView *sibling in display.superview.subviews) {
			if (sibling == display) {
				afterDisplay = YES;
				continue;
			}
			if (!afterDisplay) continue;
			if ([sibling isKindOfClass:displayClass]) break;
			if (!([sibling isKindOfClass:[UIImageView class]] || (portalClass && [sibling isKindOfClass:portalClass])) ||
				!CGRectEqualToRect(sibling.bounds, display.bounds)) continue;
			CGRect cutout = [row convertRect:row.bounds toView:sibling];
			if (CGRectGetMinY(cutout) >= CGRectGetMidY(sibling.bounds) && CGRectIntersectsRect(cutout, sibling.bounds)) {
				[foregrounds addObject:sibling];
			}
		}
	}
	if (!foregrounds.count) {
		[self clearDepthMaskForPosterCell:cell];
		return;
	}
	LGClockSavedPosterDepthMask *state = objc_getAssociatedObject(cell, kLGClockSavedPosterDepthMaskKey);
	if (!state) {
		state = [LGClockSavedPosterDepthMask new];
		state.masks = [NSMapTable weakToStrongObjectsMapTable];
		objc_setAssociatedObject(cell, kLGClockSavedPosterDepthMaskKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
	}
	for (UIView *old in state.masks.keyEnumerator.allObjects) {
		if ([foregrounds containsObject:old]) continue;
		if (old.layer.mask == [state.masks objectForKey:old]) old.layer.mask = nil;
		[state.masks removeObjectForKey:old];
	}
	[CATransaction begin];
	[CATransaction setDisableActions:YES];
	for (UIView *foreground in foregrounds) {
		CAShapeLayer *mask = [state.masks objectForKey:foreground];
		if (foreground.layer.mask && foreground.layer.mask != mask) continue;
		if (!mask) {
			mask = [CAShapeLayer layer];
			mask.fillRule = kCAFillRuleEvenOdd;
			[state.masks setObject:mask forKey:foreground];
		}
		CGRect cutout = [row convertRect:row.bounds toView:foreground];
		UIBezierPath *path = [UIBezierPath bezierPathWithRect:foreground.bounds];
		[path appendPath:[UIBezierPath bezierPathWithRect:cutout]];
		if (!CGRectEqualToRect(mask.frame, foreground.bounds)) mask.frame = foreground.bounds;
		if (!mask.path || !CGPathEqualToPath(mask.path, path.CGPath)) mask.path = path.CGPath;
		if (foreground.layer.mask != mask) foreground.layer.mask = mask;
	}
	[CATransaction commit];
}

+ (BOOL)isSupported {
	Class containerClass = NSClassFromString(@"PRComplicationContainerViewController");
	if ([containerClass instancesRespondToSelector:NSSelectorFromString(@"setWidgetsUseBottomLayout:")]) return NO;

	Class layoutClass = NSClassFromString(@"CSProminentLayoutController");
	return [layoutClass instancesRespondToSelector:@selector(_frameForElement:withBoundingRect:variant:)] &&
		[layoutClass instancesRespondToSelector:@selector(complicationRowElementEditingReticleFrameWithBoundingRect:)] &&
		[layoutClass instancesRespondToSelector:@selector(frameForElements:variant:withBoundingRect:)] &&
		[layoutClass respondsToSelector:@selector(frameForElements:variant:)];
}


+ (BOOL)layoutControllerUsesBottomLayout:(CSProminentLayoutController *)controller {
    id environment = controller.traitEnvironment;
    UIView *view = [environment isKindOfClass:UIViewController.class] ? [(UIViewController *)environment viewIfLoaded] : environment;
    if (![view isKindOfClass:UIView.class]) return NO;
    UIView *cell = LGClockPosterCell(view);
    return cell ? LGClockInfoUsesBottomWidgets(LGClockPosterInfo(cell)) : LGClockSavedDockActiveUsesBottomLayout();
}
+ (CGRect)frameByAdjustingFrame:(CGRect)frame forElement:(unsigned long long)element boundingRect:(CGRect)bounds variant:(unsigned long long)variant layoutController:(CSProminentLayoutController *)controller {
    if (!lgHostEnabled(@"Clock") || element != 8 || variant == 2 || variant == 3 ||
        ![self layoutControllerUsesBottomLayout:controller]) return frame;
    CGFloat inset = LGClockSavedDockGeometryBottomInset();
    if (!isfinite(inset) || CGRectIsNull(frame) || frame.size.height <= 0 || !LGClockSavedIsPortrait(bounds)) return frame;
    frame.origin.y = CGRectGetMaxY(bounds) - inset - frame.size.height;
    return frame;
}
+ (void)registerComplicationContainerViewController:(UIViewController *)controller {
    if (!gLGClockSavedComplicationContainerViewControllers) gLGClockSavedComplicationContainerViewControllers = NSHashTable.weakObjectsHashTable;
    [gLGClockSavedComplicationContainerViewControllers addObject:controller];
}
+ (void)relayoutAnimated:(BOOL)animated {
    void (^layout)(void) = ^{
        for (UIViewController *controller in gLGClockSavedComplicationContainerViewControllers.allObjects) {
            if ([controller respondsToSelector:@selector(usesEditingLayout)] && [(id)controller usesEditingLayout]) continue;
            [controller.viewIfLoaded setNeedsLayout];
            [controller.viewIfLoaded layoutIfNeeded];
        }
    };
    if (!animated || UIAccessibilityIsReduceMotionEnabled()) layout();
    else [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:1 initialSpringVelocity:0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:layout completion:nil];
}
@end
