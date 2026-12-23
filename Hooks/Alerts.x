#import "../Shared/LGSharedDefs.h"
#import "../Shared/LGSharedUI.h"
#import <objc/runtime.h>

static void *kLGAlertGlassKey = &kLGAlertGlassKey;
static void *kLGAlertGlowKey = &kLGAlertGlowKey;
static void *kLGAlertTransitionBackgroundKey = &kLGAlertTransitionBackgroundKey;
static void *kLGAlertSuppressedViewsKey = &kLGAlertSuppressedViewsKey;
static void *kLGAlertActionBackgroundKey = &kLGAlertActionBackgroundKey;
static void *kLGAlertActionPressGestureKey = &kLGAlertActionPressGestureKey;
static void *kLGAlertActionHoverGestureKey = &kLGAlertActionHoverGestureKey;
static void *kLGAlertActionHighlightedKey = &kLGAlertActionHighlightedKey;
static void *kLGAlertActionLabelWidthKey = &kLGAlertActionLabelWidthKey;
static void *kLGAlertActionDestructiveKey = &kLGAlertActionDestructiveKey;
static void *kLGAlertActionBaseFontKey = &kLGAlertActionBaseFontKey;
static void *kLGAlertHeaderLayoutPendingKey = &kLGAlertHeaderLayoutPendingKey;
static void *kLGAlertHeaderRightInsetKey = &kLGAlertHeaderRightInsetKey;
static void *kLGAlertDescriptionBaseFontKey = &kLGAlertDescriptionBaseFontKey;
static void *kLGAlertHierarchyProbeKey = &kLGAlertHierarchyProbeKey;

static BOOL LGAlertsEnabled(void) {
    return lgHostEnabled(@"Alerts");
}

static BOOL LGAlertTransitionDimTarget(UIView *view) {
    if (view.class != UIView.class) return NO;
    Class transitionClass = NSClassFromString(@"UITransitionView");
    Class windowClass = NSClassFromString(@"SBAlertItemWindow");
    return transitionClass && windowClass && view.superview.class == transitionClass &&
        [view.superview.superview isKindOfClass:windowClass];
}

static UIColor *LGAlertTransitionDimColor(void) {
    return [UIColor colorWithWhite:0.0 alpha:122.0 / 255.0];
}

static void LGUpdateAlertTransitionDim(UIView *view) {
    UIColor *original = objc_getAssociatedObject(view, kLGAlertTransitionBackgroundKey);
    if (LGAlertTransitionDimTarget(view) && LGAlertsEnabled() && view.backgroundColor) {
        if (!original)
            objc_setAssociatedObject(view, kLGAlertTransitionBackgroundKey, view.backgroundColor,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIColor *dim = LGAlertTransitionDimColor();
        if (![view.backgroundColor isEqual:dim]) view.backgroundColor = dim;
    } else if (original) {
        objc_setAssociatedObject(view, kLGAlertTransitionBackgroundKey, nil, OBJC_ASSOCIATION_ASSIGN);
        view.backgroundColor = original;
    }
}

// alerts only, not action sheets
static BOOL LGAlertViewIsStyled(UIView *view) {
    if (!LGAlertsEnabled()) return NO;
    UIResponder *responder = view;
    while (responder && ![responder isKindOfClass:UIAlertController.class]) responder = responder.nextResponder;
    return responder && ((UIAlertController *)responder).preferredStyle == UIAlertControllerStyleAlert;
}

static BOOL LGAlertIsChrome(UIView *view) {
    return [NSStringFromClass(view.class) hasPrefix:@"_UIAlertControllerPhoneTVMacView"];
}

static BOOL LGAlertIsActionGroup(UIView *view) {
    return [NSStringFromClass(view.class) hasPrefix:@"_UIAlertControllerInterfaceActionGroupView"];
}

static UIView *LGAlertStockChromeView(UIView *view) {
    if (LGAlertIsChrome(view)) return view;
    UIView *chrome = LGFindDescendant(view, ^BOOL(UIView *child) { return LGAlertIsChrome(child); });
    if (chrome || LGAlertIsActionGroup(view)) return chrome ?: view;
    return LGFindDescendant(view, ^BOOL(UIView *child) { return LGAlertIsActionGroup(child); });
}

static BOOL LGAlertViewHasBackdropAncestor(UIView *view, UIView *chrome) {
    for (view = view.superview; view && view != chrome; view = view.superview)
        if ([NSStringFromClass(view.class) containsString:@"Backdrop"]) return YES;
    return NO;
}

static void LGAlertCollectStockBackdrops(UIView *root, UIView *chrome,
                                         NSMutableArray<UIView *> *matches) {
    // only hide effects that belong to the alert chrome
    for (UIView *subview in root.subviews) {
        if ([subview isKindOfClass:LGLiveBackdropView.class]) continue;
        NSString *className = NSStringFromClass(subview.class);
        BOOL stockEffect = [subview isKindOfClass:UIVisualEffectView.class] &&
                           LGAlertViewHasBackdropAncestor(subview, chrome);
        BOOL stockBackdrop = [className containsString:@"VisualEffectBackdrop"];
        if (stockEffect || stockBackdrop) {
            [matches addObject:subview];
            continue;
        }
        LGAlertCollectStockBackdrops(subview, chrome, matches);
    }
}

static void LGAlertSuppressStockBackdrops(UIAlertController *controller, UIView *chrome) {
    NSMutableArray<UIView *> *matches = [NSMutableArray array];
    LGAlertCollectStockBackdrops(chrome, chrome, matches);
    NSMapTable<UIView *, NSArray *> *originals = objc_getAssociatedObject(controller, kLGAlertSuppressedViewsKey);
    if (!originals) {
        originals = NSMapTable.strongToStrongObjectsMapTable;
        objc_setAssociatedObject(controller, kLGAlertSuppressedViewsKey, originals, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (UIView *view in matches) {
        if (![originals objectForKey:view]) [originals setObject:@[ @(view.hidden), @(view.alpha) ] forKey:view];
        view.hidden = YES;
        view.alpha = 0.0;
    }
}

static void LGAlertRestoreStockBackdrops(UIAlertController *controller) {
    NSMapTable<UIView *, NSArray *> *originals = objc_getAssociatedObject(controller, kLGAlertSuppressedViewsKey);
    for (UIView *view in originals) {
        NSArray *original = [originals objectForKey:view];
        view.hidden = [original[0] boolValue];
        view.alpha = [original[1] doubleValue];
    }
    objc_setAssociatedObject(controller, kLGAlertSuppressedViewsKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static void LGAlertRemoveNativeGlass(UIAlertController *controller) {
    LGLiveBackdropView *glass =
        objc_getAssociatedObject(controller, kLGAlertGlassKey);
    UIView *chrome = glass.superview;
    LGVibranceGlowView *glow = objc_getAssociatedObject(chrome, kLGAlertGlowKey);
    [glow stopGlow];
    if (chrome) objc_setAssociatedObject(chrome, kLGAlertGlowKey, nil, OBJC_ASSOCIATION_ASSIGN);
    LGRemoveSurfaceMotion(chrome);
    [glass removeFromSuperview];
    objc_setAssociatedObject(controller, kLGAlertGlassKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
    LGAlertRestoreStockBackdrops(controller);
}

static void LGAlertInstallNativeGlass(UIAlertController *controller) {
    if (!LGAlertsEnabled() ||
        controller.preferredStyle != UIAlertControllerStyleAlert) {
        LGAlertRemoveNativeGlass(controller);
        return;
    }

    UIView *chrome = LGAlertStockChromeView(controller.view);
    if (!chrome || !chrome.window || CGRectIsEmpty(chrome.bounds)) return;

    LGLiveBackdropView *glass =
        objc_getAssociatedObject(controller, kLGAlertGlassKey);
    if (!glass) {
        glass = LGCreateRegisteredGlass(chrome.bounds, nil, @"Alerts");
        if (!glass) return;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(controller, kLGAlertGlassKey, glass,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != chrome) [chrome insertSubview:glass atIndex:0];
    LGInstallSurfaceMotion(chrome, chrome, ^BOOL { return LGAlertsEnabled(); });
    glass.frame = chrome.bounds;
    glass.layer.cornerRadius = 35.0;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.layer.masksToBounds = YES;
    LGVibranceGlowView *glow = objc_getAssociatedObject(chrome, kLGAlertGlowKey);
    if (!glow) {
        glow = [[LGVibranceGlowView alloc] initWithFrame:chrome.bounds];
        glow.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        glow.layer.cornerRadius = glass.layer.cornerRadius;
        glow.layer.cornerCurve = kCACornerCurveContinuous;
        [chrome insertSubview:glow aboveSubview:glass];
        objc_setAssociatedObject(chrome, kLGAlertGlowKey, glow, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    glow.spreadsOnRelease = YES;
    LGSetSurfaceGlow(chrome, glow);
    [glass applyFilters];

    LGAlertSuppressStockBackdrops(controller, chrome);
}

static BOOL LGAlertColorLooksRed(UIColor *color, UITraitCollection *traits) {
    if (!color) return NO;
    UIColor *resolved = [color resolvedColorWithTraitCollection:traits];
    CGFloat hue = 0.0, saturation = 0.0, brightness = 0.0, alpha = 0.0;
    if ([resolved getHue:&hue saturation:&saturation brightness:&brightness alpha:&alpha])
        return saturation > 0.35 && brightness > 0.35 && (hue < 0.08 || hue > 0.92);
    CGFloat red = 0.0, green = 0.0, blue = 0.0;
    return [resolved getRed:&red green:&green blue:&blue alpha:&alpha] &&
           red > 0.5 && red > green * 1.25 && red > blue * 1.10;
}

static BOOL LGAlertActionLabelIsDestructive(UILabel *label, UIView *representation) {
    NSNumber *stored = objc_getAssociatedObject(label, kLGAlertActionDestructiveKey);
    if (stored) return stored.boolValue;
    BOOL destructive = LGAlertColorLooksRed(label.textColor, label.traitCollection) ||
                       LGAlertColorLooksRed(label.highlightedTextColor, label.traitCollection);
    for (UIView *view = label; !destructive && view; view = view.superview) {
        destructive = LGAlertColorLooksRed(view.tintColor, view.traitCollection);
        if (view == representation) break;
    }
    objc_setAssociatedObject(label, kLGAlertActionDestructiveKey, @(destructive),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return destructive;
}

static BOOL LGAlertActionUsesHorizontalSlot(UIView *view) {
    CGFloat width = CGRectGetWidth(view.bounds);
    if (width > 0.0 && width < 200.0) return YES;
    CGFloat actionWidth = 0.0;
    for (; view; view = view.superview) {
        if ([view isKindOfClass:UIStackView.class] && ((UIStackView *)view).axis == UILayoutConstraintAxisHorizontal) return YES;
        if (isExactClass(view, @"_UIAlertControllerActionView")) actionWidth = CGRectGetWidth(view.bounds);
        if (LGAlertIsChrome(view)) return actionWidth > 0.0 && actionWidth < CGRectGetWidth(view.bounds) * 0.75;
    }
    return NO;
}

static void LGAlertStyleActionLabel(UILabel *label, UIView *representation) {
    UIView *background = objc_getAssociatedObject(representation, kLGAlertActionBackgroundKey);
    CGFloat centerOffset = background ? CGRectGetMidX(background.frame) - CGRectGetMidX(representation.bounds) : 0.0;
    label.transform = CGAffineTransformMakeTranslation(centerOffset, 0.0);
    UIColor *color = LGAlertActionLabelIsDestructive(label, representation) ? UIColor.systemRedColor : UIColor.labelColor;
    label.alpha = 1.0;
    label.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
    label.tintColor = label.textColor = label.highlightedTextColor = color;
    UIFont *baseFont = objc_getAssociatedObject(label, kLGAlertActionBaseFontKey);
    if (!baseFont) {
        baseFont = label.font;
        objc_setAssociatedObject(label, kLGAlertActionBaseFontKey, baseFont, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    label.font = [UIFont systemFontOfSize:MAX(1.0, baseFont.pointSize - 1.5) weight:UIFontWeightSemibold];
    label.numberOfLines = 1;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.adjustsFontSizeToFitWidth = NO;
    label.layer.filters = nil;
    label.layer.compositingFilter = nil;
    if (objc_getAssociatedObject(label, kLGAlertActionLabelWidthKey)) return;
    NSLayoutConstraint *width = [label.widthAnchor constraintLessThanOrEqualToAnchor:representation.widthAnchor
        constant:LGAlertActionUsesHorizontalSlot(representation) ? -16.0 : -64.0];
    width.priority = UILayoutPriorityRequired - 1.0;
    width.active = YES;
    objc_setAssociatedObject(label, kLGAlertActionLabelWidthKey, width, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void LGAlertHideActionSeparators(UIView *root) {
    LGFindDescendant(root, ^BOOL(UIView *view) {
        if (isExactClass(view, @"_UIInterfaceActionVibrantSeparatorView")) {
            view.hidden = YES;
            view.alpha = 0.0;
        }
        return NO;
    });
}

static BOOL LGAlertHidesSeparator(UIView *separator) {
    if (!LGAlertViewIsStyled(separator)) return NO;
    for (UIView *view = separator; view; view = view.superview)
        if (LGAlertIsChrome(view) || isExactClass(view, @"_UIAlertControllerView") ||
            isExactClass(view, @"_UIAlertControllerInterfaceActionGroupView")) return YES;
    return NO;
}

// top of the first pill below lowerBound, CGFLOAT_MAX if none
static CGFloat LGAlertNearestActionBelowY(UIWindow *window, CGFloat lowerBound) {
    __block CGFloat nearest = CGFLOAT_MAX;
    LGFindDescendant(window, ^BOOL(UIView *view) {
        if (!isExactClass(view, @"_UIInterfaceActionCustomViewRepresentationView") || view.hidden || view.alpha <= 0.0) return NO;
        UIView *pill = objc_getAssociatedObject(view, kLGAlertActionBackgroundKey) ?: view;
        CGFloat top = CGRectGetMinY([pill convertRect:pill.bounds toView:window]);
        if (top >= lowerBound) nearest = MIN(nearest, top);
        return NO;
    });
    return nearest;
}

static void LGAlertStyleHeaderLabels(UIView *headerScrollView);

static void LGAlertScheduleHeaderStyle(UIView *headerScrollView) {
    if (!LGAlertsEnabled()) return;
    if (!headerScrollView.window || objc_getAssociatedObject(headerScrollView, kLGAlertHeaderLayoutPendingKey)) return;
    objc_setAssociatedObject(headerScrollView, kLGAlertHeaderLayoutPendingKey,
                             @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(0.01 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        objc_setAssociatedObject(headerScrollView, kLGAlertHeaderLayoutPendingKey,
                                 nil, OBJC_ASSOCIATION_ASSIGN);
        if (headerScrollView.window) LGAlertStyleHeaderLabels(headerScrollView);
    });
}

// centers the message between the title and the first action
static CGFloat LGAlertDescriptionShift(UILabel *title, UILabel *description, UIWindow *window) {
    if (!window) return 0.0;
    CGFloat actionTop = LGAlertNearestActionBelowY(window, CGRectGetMaxY([title convertRect:title.bounds toView:window]));
    if (actionTop == CGFLOAT_MAX) return 0.0;
    CGFloat minimumTop = CGRectGetMaxY([title convertRect:title.bounds toView:description.superview]) + 4.0;
    CGFloat maximumBottom = [description.superview convertPoint:CGPointMake(0.0, actionTop) fromView:window].y - 8.0;
    CGFloat halfHeight = CGRectGetHeight(description.bounds) * 0.5;
    CGFloat center = MAX(minimumTop + halfHeight, MIN((minimumTop + maximumBottom) * 0.5, maximumBottom - halfHeight));
    CGFloat shift = center - CGRectGetMidY(description.frame);
    LGLog(@"[alert-layout] title=%@ description=%@ actionTop=%.2f shiftY=%.2f",
          NSStringFromCGRect(title.frame), NSStringFromCGRect(description.frame), actionTop, shift);
    return shift;
}

static void LGAlertStyleHeaderLabels(UIView *headerScrollView) {
    if (!LGAlertViewIsStyled(headerScrollView)) return;
    for (UIView *child in headerScrollView.subviews) {
        NSMutableArray<UILabel *> *labels = [NSMutableArray array];
        for (UILabel *label in child.subviews) {
            if (![label isKindOfClass:UILabel.class]) continue;
            label.transform = CGAffineTransformIdentity;
            label.textAlignment = NSTextAlignmentLeft;
            objc_setAssociatedObject(label, kLGAlertHeaderRightInsetKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [labels addObject:label];
        }
        [labels sortUsingComparator:^NSComparisonResult(UILabel *a, UILabel *b) {
            return [@(CGRectGetMinY(a.frame)) compare:@(CGRectGetMinY(b.frame))];
        }];
        UILabel *title = labels.firstObject;
        if (labels.count >= 2) {
            UILabel *description = labels[1];
            UIFont *baseFont = objc_getAssociatedObject(description, kLGAlertDescriptionBaseFontKey);
            if (!baseFont) {
                baseFont = description.font;
                objc_setAssociatedObject(description, kLGAlertDescriptionBaseFontKey, baseFont, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            description.font = [baseFont fontWithSize:baseFont.pointSize + 2.0];
            if (CGRectIsEmpty(title.bounds) || CGRectIsEmpty(description.bounds)) {
                LGAlertScheduleHeaderStyle(headerScrollView);
                continue;
            }
            description.transform = CGAffineTransformMakeTranslation(7.5, LGAlertDescriptionShift(title, description, headerScrollView.window));
        }
        title.transform = CGAffineTransformMakeTranslation(7.5, 0.0);
    }
}

static void LGAlertInvalidateActionHierarchy(UIView *representation) {
    for (UIView *ancestor = representation; ancestor; ancestor = ancestor.superview) {
        if ([ancestor isKindOfClass:UIStackView.class]) {
            UIStackView *stack = (UIStackView *)ancestor;
            BOOL horizontalPair =
                stack.axis == UILayoutConstraintAxisHorizontal &&
                stack.arrangedSubviews.count == 2;
            stack.layoutMargins = horizontalPair
                ? UIEdgeInsetsMake(16.0, 16.0, 16.0, 16.0)
                : UIEdgeInsetsMake(16.0, 0.0, 16.0, 0.0);
            stack.layoutMarginsRelativeArrangement = YES;
            stack.spacing = stack.arrangedSubviews.count > 1 ? 8.0 : 0.0;
        }
        [ancestor invalidateIntrinsicContentSize];
        [ancestor setNeedsUpdateConstraints];
        [ancestor setNeedsLayout];
        if (LGAlertIsChrome(ancestor)) {
            LGAlertHideActionSeparators(ancestor);
            break;
        }
    }
}

static void LGAlertSuppressNativeActionHighlight(UIView *root);

static UIColor *LGAlertActionBackgroundColor(UIView *view, BOOL highlighted) {
    BOOL dark = LGTraitsAreDark(view.traitCollection);
    return [UIColor colorWithWhite:dark ? 1.0 : 0.0 alpha:highlighted ? (dark ? 0.24 : 0.18) : (dark ? 0.14 : 0.10)];
}

static void LGAlertStyleActionRepresentation(UIView *representation) {
    if (!representation.window || !LGAlertViewIsStyled(representation)) return;
    UIView *background =
        objc_getAssociatedObject(representation, kLGAlertActionBackgroundKey);
    if (!background) {
        background = [[UIView alloc] initWithFrame:CGRectZero];
        background.userInteractionEnabled = NO;
        background.layer.cornerCurve = kCACornerCurveContinuous;
        [representation insertSubview:background atIndex:0];
        objc_setAssociatedObject(representation, kLGAlertActionBackgroundKey,
                                 background, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL horizontalPair = LGAlertActionUsesHorizontalSlot(representation);
    CGFloat leftInset = 16.0;
    CGFloat rightInset = 16.0;
    if (horizontalPair) {
        UIView *container = representation.superview;
        CGFloat slotMinX = CGRectGetMinX(representation.frame);
        CGFloat slotMaxX = CGRectGetMaxX(representation.frame);
        CGFloat containerWidth = CGRectGetWidth(container.bounds);
        leftInset = slotMinX <= 1.0 ? 16.0 : 0.0;
        rightInset = slotMaxX >= containerWidth - 1.0 ? 16.0 : 0.0;
    }
    background.frame = CGRectMake(leftInset, 0.0,
        MAX(0.0, CGRectGetWidth(representation.bounds) - leftInset - rightInset),
        48.0);
    background.layer.cornerRadius = CGRectGetHeight(background.bounds) * 0.5;
    background.layer.masksToBounds = YES;
    BOOL highlighted = [objc_getAssociatedObject(representation,
                                                  kLGAlertActionHighlightedKey) boolValue];
    background.alpha = 1.0;
    background.backgroundColor = LGAlertActionBackgroundColor(representation,
                                                               highlighted);
    LGLog(@"[alert-action-layout] representation=%p horizontal=%d result=%@", representation, horizontalPair, NSStringFromCGRect(background.frame));
    representation.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
    LGAlertSuppressNativeActionHighlight(representation);
    LGFindDescendant(representation, ^BOOL(UIView *view) {
        if ([view isKindOfClass:UILabel.class]) LGAlertStyleActionLabel((UILabel *)view, representation);
        return NO;
    });
}

static void LGAlertSetActionHighlighted(UIView *representation, BOOL highlighted, NSTimeInterval fadeOut) {
    UIView *background = objc_getAssociatedObject(representation, kLGAlertActionBackgroundKey);
    if (!background) return;
    objc_setAssociatedObject(representation, kLGAlertActionHighlightedKey, @(highlighted), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (highlighted) [background.layer removeAllAnimations];
    [UIView animateWithDuration:highlighted ? 0.0 : fadeOut delay:0.0
        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
        animations:^{
            background.alpha = 1.0;
            background.backgroundColor = LGAlertActionBackgroundColor(representation, highlighted);
        } completion:nil];
}

static void LGAlertSuppressNativeActionHighlight(UIView *root) {
    root.backgroundColor = UIColor.clearColor;
    root.layer.backgroundColor = nil;
    UIView *customBackground =
        objc_getAssociatedObject(root, kLGAlertActionBackgroundKey);
    for (UIView *subview in root.subviews) {
        if (subview == customBackground) continue;
        NSString *className = NSStringFromClass(subview.class);
        if ([className localizedCaseInsensitiveContainsString:@"highlight"] ||
            [className localizedCaseInsensitiveContainsString:@"selection"] ||
            [className localizedCaseInsensitiveContainsString:@"pressed"]) {
            subview.hidden = YES;
            subview.alpha = 0.0;
            continue;
        }
        LGAlertSuppressNativeActionHighlight(subview);
    }
}

@interface UIView (LGAlertProbe)
- (NSString *)recursiveDescription;
@end

static void LGAlertProbeHierarchy(UIAlertController *controller, NSString *reason) {
    if (!LGDebugLoggingEnabled() ||
        (objc_getAssociatedObject(controller, kLGAlertHierarchyProbeKey) && ![reason isEqualToString:@"appear"])) return;
    objc_setAssociatedObject(controller, kLGAlertHierarchyProbeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *root = controller.view;
    LGLog(@"[alert-probe] reason=%@ os=%@ process=%@ controller=%@ presenting=%@ window=%@ level=%.2f chrome=%@\nWINDOWS %@\n%@",
        reason, UIDevice.currentDevice.systemVersion, NSProcessInfo.processInfo.processName, controller,
        controller.presentingViewController, root.window, root.window.windowLevel, LGAlertStockChromeView(root),
        UIApplication.sharedApplication.windows, [root recursiveDescription]);
}

static void LGAlertHideSeparatorIfNeeded(UIView *separator) {
    if (!LGAlertHidesSeparator(separator)) return;
    separator.hidden = YES;
    separator.alpha = 0.0;
}

%group LGAlertsSpringBoard

%hook UIView
- (void)didMoveToSuperview {
    %orig;
    LGUpdateAlertTransitionDim(self);
}
- (void)layoutSubviews {
    %orig;
    LGUpdateAlertTransitionDim(self);
}
- (void)setBackgroundColor:(UIColor *)color {
    if (color && LGAlertTransitionDimTarget(self) && LGAlertsEnabled()) {
        if (!objc_getAssociatedObject(self, kLGAlertTransitionBackgroundKey))
            objc_setAssociatedObject(self, kLGAlertTransitionBackgroundKey, color,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        %orig(LGAlertTransitionDimColor());
    } else {
        objc_setAssociatedObject(self, kLGAlertTransitionBackgroundKey, nil, OBJC_ASSOCIATION_ASSIGN);
        %orig(color);
    }
}
%end

%hook UILabel

- (CGRect)textRectForBounds:(CGRect)bounds
     limitedToNumberOfLines:(NSInteger)numberOfLines {
    if (objc_getAssociatedObject(self, kLGAlertHeaderRightInsetKey))
        bounds.size.width = MAX(0.0, bounds.size.width - 7.5);
    return %orig(bounds, numberOfLines);
}

- (void)drawTextInRect:(CGRect)rect {
    if (objc_getAssociatedObject(self, kLGAlertHeaderRightInsetKey))
        rect.size.width = MAX(0.0, rect.size.width - 7.5);
    %orig(rect);
}

%end

%hook _UIInterfaceActionGroupHeaderScrollView

- (void)didMoveToWindow {
    %orig;
    LGAlertStyleHeaderLabels((UIView *)self);
}

- (void)layoutSubviews {
    %orig;
    LGAlertStyleHeaderLabels((UIView *)self);
}

%end

%hook _UIInterfaceActionCustomViewRepresentationView

- (CGSize)intrinsicContentSize {
    CGSize size = %orig;
    if (LGAlertViewIsStyled((UIView *)self)) size.height = 48.0;
    return size;
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGSize fitted = %orig;
    if (LGAlertViewIsStyled((UIView *)self)) fitted.height = 48.0;
    return fitted;
}

%new
- (void)lg_alertActionPressChanged:(UILongPressGestureRecognizer *)gesture {
    if (!LGAlertViewIsStyled((UIView *)self)) return;
    UIView *view = (UIView *)self;
    CGPoint point = [gesture locationInView:view];
    BOOL active = (gesture.state == UIGestureRecognizerStateBegan ||
                   gesture.state == UIGestureRecognizerStateChanged) &&
                  CGRectContainsPoint(view.bounds, point);
    LGAlertSuppressNativeActionHighlight(view);
    LGAlertSetActionHighlighted(view, active, 0.10);
}

%new
- (void)lg_alertActionHoverChanged:(UIHoverGestureRecognizer *)gesture {
    if (!LGAlertViewIsStyled((UIView *)self)) return;
    BOOL active = gesture.state == UIGestureRecognizerStateBegan || gesture.state == UIGestureRecognizerStateChanged;
    LGAlertSetActionHighlighted((UIView *)self, active, 0.08);
}

%new
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

- (void)didMoveToWindow {
    %orig;
    UIView *view = (UIView *)self;
    if (!LGAlertViewIsStyled(view)) return;
    if (view.window) {
        LGAlertInvalidateActionHierarchy(view);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (view.window) LGAlertInvalidateActionHierarchy(view);
        });
    }
    if (!objc_getAssociatedObject(view, kLGAlertActionPressGestureKey)) {
        UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc]
            initWithTarget:self action:@selector(lg_alertActionPressChanged:)];
        press.minimumPressDuration = 0.0;
        press.cancelsTouchesInView = NO;
        press.delaysTouchesBegan = NO;
        press.delaysTouchesEnded = NO;
        press.delegate = (id<UIGestureRecognizerDelegate>)self;
        [view addGestureRecognizer:press];
        objc_setAssociatedObject(view, kLGAlertActionPressGestureKey, press,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!objc_getAssociatedObject(view, kLGAlertActionHoverGestureKey)) {
        UIHoverGestureRecognizer *hover = [[UIHoverGestureRecognizer alloc] initWithTarget:self action:@selector(lg_alertActionHoverChanged:)];
        hover.delegate = (id<UIGestureRecognizerDelegate>)self;
        [view addGestureRecognizer:hover];
        objc_setAssociatedObject(view, kLGAlertActionHoverGestureKey, hover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    LGAlertStyleActionRepresentation(view);
}

- (void)layoutSubviews {
    %orig;
    LGAlertStyleActionRepresentation((UIView *)self);
}

%end

%hook _UIAlertControllerActionView

- (void)layoutSubviews {
    %orig;
    if (LGAlertViewIsStyled((UIView *)self))
        LGAlertSuppressNativeActionHighlight((UIView *)self);
}

%end

%hook _UIInterfaceActionVibrantSeparatorView

- (void)didMoveToWindow {
    %orig;
    LGAlertHideSeparatorIfNeeded((UIView *)self);
}

- (void)layoutSubviews {
    %orig;
    LGAlertHideSeparatorIfNeeded((UIView *)self);
}

- (void)setHidden:(BOOL)hidden {
    if (LGAlertHidesSeparator((UIView *)self)) hidden = YES;
    %orig(hidden);
}

- (void)setAlpha:(CGFloat)alpha {
    if (LGAlertHidesSeparator((UIView *)self)) alpha = 0.0;
    %orig(alpha);
}

%end

%hook UIAlertController

- (void)viewWillDisappear:(BOOL)animated {
    if (self.preferredStyle == UIAlertControllerStyleAlert) {
        LGLiveBackdropView *glass = objc_getAssociatedObject(self, kLGAlertGlassKey);
        LGVibranceGlowView *glow = objc_getAssociatedObject(glass.superview, kLGAlertGlowKey);
        [glow stopGlow];
    }
    %orig;
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (LGAlertsEnabled() && self.preferredStyle == UIAlertControllerStyleAlert)
        LGAlertProbeHierarchy((UIAlertController *)self, @"appear");
    LGAlertInstallNativeGlass((UIAlertController *)self);
}

- (void)viewDidLayoutSubviews {
    %orig;
    if (LGAlertsEnabled() && self.preferredStyle == UIAlertControllerStyleAlert &&
        !LGAlertStockChromeView(((UIAlertController *)self).view))
        LGAlertProbeHierarchy((UIAlertController *)self, @"missing-chrome");
    LGAlertInstallNativeGlass((UIAlertController *)self);
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    LGAlertRemoveNativeGlass((UIAlertController *)self);
}

%end

%end

%ctor {
    %init(LGAlertsSpringBoard);
    lgObservePreferenceReload(^{
        for (UIWindow *window in UIApplication.sharedApplication.windows)
            for (UIView *transition in window.subviews)
                for (UIView *view in transition.subviews)
                    LGUpdateAlertTransitionDim(view);
    });
}
