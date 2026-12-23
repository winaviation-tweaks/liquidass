static void *kLGSidebarStateKey = &kLGSidebarStateKey;
static void *kLGSidebarPressHandlerKey = &kLGSidebarPressHandlerKey;
static void *kLGSidebarLabelColorKey = &kLGSidebarLabelColorKey;
static void *kLGSidebarSelectedRowKey = &kLGSidebarSelectedRowKey;
static void *kLGWideTransitionKey = &kLGWideTransitionKey;
static void *kLGGroupSpacingKey = &kLGGroupSpacingKey;
// Hooks/Controls.x reads these too
#define kLGSidebarContentHostKey NSSelectorFromString(@"lg_sidebarContentHost")
#define kLGSidebarTitleExpandedKey NSSelectorFromString(@"lg_sidebarVirtualLargeTitleExpanded")
#define kLGSidebarTitleMeasurementKey NSSelectorFromString(@"lg_sidebarTitleCollapseMeasurement")

static void LGClearBackground(UIView *view) {
    UIColor *clear = [UIColor colorWithRed:0.0 green:0.0 blue:0.0 alpha:0.0];
    if (![view.backgroundColor isEqual:clear]) view.backgroundColor = clear;
}

static UITableView *LGSidebarTableView(UIView *transitionView, BOOL clearing) {
    if (clearing) LGClearBackground(transitionView);
    for (UIView *wrapper in transitionView.subviews) {
        if (!isExactClass(wrapper, @"UIViewControllerWrapperView")) continue;
        if (clearing) LGClearBackground(wrapper);
        for (UIView *controllerView in wrapper.subviews) {
            if (clearing) LGClearBackground(controllerView);
            for (UIView *sub in controllerView.subviews)
                if ([sub isKindOfClass:UITableView.class]) return (UITableView *)sub;
        }
    }
    return nil;
}

static UIView *LGColumnTransitionView(UIView *column) {
    return LGChildNamed(column, @"UINavigationTransitionView");
}

static UINavigationBar *LGColumnNavigationBar(UIView *column) {
    for (UIView *child in column.subviews)
        if ([child isKindOfClass:UINavigationBar.class]) return (UINavigationBar *)child;
    return nil;
}

static BOOL LGViewIsColumnContainer(UIView *view) {
    return isExactClass(view, @"UILayoutContainerView") && LGColumnTransitionView(view);
}

// sidebar = narrowest column
static BOOL LGIsSettingsSidebarContainer(UIView *view) {
    if (!LGViewIsColumnContainer(view) || !isExactClass(view.superview, @"UILayoutContainerView")) return NO;
    BOOL sawOtherColumn = NO;
    for (UIView *sibling in view.superview.subviews) {
        if (sibling == view || !LGViewIsColumnContainer(sibling)) continue;
        sawOtherColumn = YES;
        if (CGRectGetWidth(sibling.bounds) <= CGRectGetWidth(view.bounds)) return NO;
    }
    return sawOtherColumn;
}

static BOOL LGViewIsInsideSidebar(UIView *view) {
    for (; view; view = view.superview)
        if (objc_getAssociatedObject(view, kLGSidebarStateKey)) return YES;
    return NO;
}

// scroll distance before the large title collapses
static CGFloat LGSidebarTitleCollapseDistance(UINavigationBar *bar) {
    NSDictionary *measurement = objc_getAssociatedObject(bar, kLGSidebarTitleMeasurementKey);
    CGFloat width = CGRectGetWidth(bar.bounds);
    NSString *category = bar.traitCollection.preferredContentSizeCategory ?: @"";
    if (!measurement || fabs([measurement[@"width"] doubleValue] - width) > 0.5 || ![measurement[@"category"] isEqual:category]) {
        UINavigationBar *probe = [[UINavigationBar alloc] initWithFrame:bar.bounds];
        UINavigationItem *item = [[UINavigationItem alloc] initWithTitle:bar.topItem.title ?: @""];
        item.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;
        probe.prefersLargeTitles = YES;
        probe.items = @[ item ];
        CGFloat expandedHeight = [probe sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height;
        item.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
        probe.prefersLargeTitles = NO;
        CGFloat distance = expandedHeight - [probe sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height;
        if (distance <= 0.0) distance = [UIFont preferredFontForTextStyle:UIFontTextStyleLargeTitle].lineHeight;
        measurement = @{@"width" : @(width), @"category" : category, @"distance" : @(distance)};
        objc_setAssociatedObject(bar, kLGSidebarTitleMeasurementKey, measurement, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return [measurement[@"distance"] doubleValue];
}

static void LGUpdateSidebarFadeForScroll(UIScrollView *scroll) {
    if (!gLGSettingsControlsEnabled || !scroll.window) return;
    UIView *column = scroll.superview;
    while (column && !LGIsSettingsSidebarContainer(column)) column = column.superview;
    UINavigationBar *bar = LGColumnNavigationBar(column);
    if (!bar) return;
    BOOL expanded = scroll.contentOffset.y + scroll.adjustedContentInset.top < LGSidebarTitleCollapseDistance(bar) - 0.5;
    NSNumber *previous = objc_getAssociatedObject(bar, kLGSidebarTitleExpandedKey);
    if (previous && previous.boolValue == expanded) return;
    objc_setAssociatedObject(bar, kLGSidebarTitleExpandedKey, @(expanded), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [bar setNeedsLayout];
}

// swell and glow under the finger
@interface LGSidebarPressHandler : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *container;
@property (nonatomic, weak) LGVibranceGlowView *glow;
@property (nonatomic, weak) UIGestureRecognizer *gesture;
@end

@implementation LGSidebarPressHandler
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
- (void)lg_handlePress:(UILongPressGestureRecognizer *)gesture {
    LGVibranceGlowView *glow = self.glow;
    CGPoint point = glow ? [gesture locationInView:glow] : CGPointZero;
    BOOL began = gesture.state == UIGestureRecognizerStateBegan;
    if (began || gesture.state == UIGestureRecognizerStateChanged) {
        glow.diameter = CGRectGetWidth(glow.bounds) * 2.2;
        [glow moveToPoint:point];
        if (!began) return;
        [glow showAtPoint:point];
    } else {
        [glow hideGlow];
    }
    [self lg_setPressed:began];
}
- (void)lg_setPressed:(BOOL)pressed {
    CALayer *layer = self.container.layer;
    if (!layer) return;
    CGFloat scale = pressed ? 1.01 : 1.0;
    CATransform3D target = CATransform3DMakeScale(scale, scale, 1.0);
    CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"sublayerTransform"];
    spring.mass = pressed ? 0.7 : 0.9;
    spring.stiffness = pressed ? 420.0 : 300.0;
    spring.damping = pressed ? 26.0 : 13.0;
    spring.initialVelocity = pressed ? 0.4 : 0.0;
    spring.fromValue = [NSValue valueWithCATransform3D:(layer.presentationLayer ?: layer).sublayerTransform];
    spring.toValue = [NSValue valueWithCATransform3D:target];
    spring.duration = spring.settlingDuration;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.sublayerTransform = target;
    [CATransaction commit];
    [layer addAnimation:spring forKey:@"lgSidebarPress"];
}
@end

static void LGAddSidebarPressGesture(UIView *container, LGVibranceGlowView *glow) {
    LGSidebarPressHandler *handler = [LGSidebarPressHandler new];
    handler.container = container;
    handler.glow = glow;
    UILongPressGestureRecognizer *gesture = [[UILongPressGestureRecognizer alloc] initWithTarget:handler action:@selector(lg_handlePress:)];
    gesture.minimumPressDuration = 0.0;
    gesture.cancelsTouchesInView = NO;
    gesture.delaysTouchesEnded = NO;
    gesture.delegate = handler;
    [container addGestureRecognizer:gesture];
    handler.gesture = gesture;
    objc_setAssociatedObject(container, kLGSidebarPressHandlerKey, handler, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void LGRoundSidebarView(UIView *view) {
    if (fabs(view.layer.cornerRadius - kLGSidebarCornerRadius) > 0.01) {
        view.layer.cornerRadius = kLGSidebarCornerRadius;
        view.layer.cornerCurve = kCACornerCurveContinuous;
    }
    if (!view.clipsToBounds) view.clipsToBounds = YES;
}

static void LGUpdateSidebarPanel(UIView *container, CGRect frame) {
    UIView *panel = objc_getAssociatedObject(container, kLGSidebarPanelKey);
    if (!panel) {
        panel = [[UIView alloc] initWithFrame:frame];
        panel.userInteractionEnabled = NO;
        panel.layer.shadowColor = UIColor.blackColor.CGColor;
        panel.layer.shadowOpacity = 0.08;
        panel.layer.shadowRadius = 16.0;
        panel.layer.shadowOffset = CGSizeMake(5.0, 0.0);
        [panel addSubview:[[LGBlurView alloc] initWithFrame:CGRectZero blurRadius:8.0]];

        SEL selector = NSSelectorFromString(@"tableCellGroupedBackgroundColor");
        UIColor *color = [UIColor respondsToSelector:selector] ? ((UIColor *(*)(Class, SEL))objc_msgSend)(UIColor.class, selector) : nil;
        UIView *tint = [[UIView alloc] initWithFrame:CGRectZero];
        tint.userInteractionEnabled = NO;
        tint.backgroundColor = [color ?: UIColor.secondarySystemGroupedBackgroundColor colorWithAlphaComponent:0.88];
        [panel addSubview:tint];

        LGVibranceGlowView *glow = [[LGVibranceGlowView alloc] initWithFrame:CGRectZero];
        glow.spreadsOnRelease = YES;
        glow.brightness = 0.10;
        glow.userInteractionEnabled = NO;
        [panel addSubview:glow];
        LGAddSidebarPressGesture(container, glow);

        [container insertSubview:panel atIndex:0];
        objc_setAssociatedObject(container, kLGSidebarPanelKey, panel, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGRectEqualToRect(panel.frame, frame)) panel.frame = frame;
    CGRect bounds = CGRectMake(0.0, 0.0, CGRectGetWidth(frame), CGRectGetHeight(frame));
    panel.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:kLGSidebarCornerRadius].CGPath;
    for (UIView *sub in panel.subviews) {
        if (!CGRectEqualToRect(sub.frame, bounds)) sub.frame = bounds;
        LGRoundSidebarView(sub);
    }
}

@interface LGSidebarPillView : UIView
@end
@implementation LGSidebarPillView
- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = CGRectGetHeight(self.bounds) * 0.5;
    self.layer.cornerCurve = kCACornerCurveContinuous;
}
@end

static LGSidebarPillView *LGMakeSidebarPill(UITableViewCell *cell) {
    LGSidebarPillView *pill = [[LGSidebarPillView alloc] initWithFrame:cell.bounds];
    pill.backgroundColor = UIColor.systemGray5Color;
    return pill;
}

static void LGClearSidebarCellBackground(UITableViewCell *cell) {
    if (!gLGSettingsControlsEnabled || !LGViewIsInsideSidebar(cell)) return;
    LGClearBackground(cell);
    LGClearBackground(cell.contentView);
    for (UIView *sub in cell.subviews)
        if (isExactClass(sub, @"_UITableViewCellSeparatorView") && !sub.hidden) sub.hidden = YES;
    if (![cell.selectedBackgroundView isKindOfClass:LGSidebarPillView.class]) cell.selectedBackgroundView = LGMakeSidebarPill(cell);
    if (![cell.backgroundView isKindOfClass:LGSidebarPillView.class]) cell.backgroundView = LGMakeSidebarPill(cell);

    UITableView *table = LGAncestorOfClass(cell, UITableView.class);
    NSIndexPath *indexPath = [table indexPathForCell:cell];
    BOOL active = cell.selected || cell.highlighted ||
        (indexPath && ([indexPath isEqual:table.indexPathForSelectedRow] || [indexPath isEqual:objc_getAssociatedObject(table, kLGSidebarSelectedRowKey)]));
    cell.selectedBackgroundView.hidden = !active;
    UIColor *backgroundColor = active ? UIColor.systemGray5Color : UIColor.clearColor;
    if (![cell.backgroundView.backgroundColor isEqual:backgroundColor]) cell.backgroundView.backgroundColor = backgroundColor;

    UIColor *activeColor = [UIColor.systemBlueColor colorWithAlphaComponent:0.7];
    for (UILabel *label in cell.contentView.subviews) {
        if (!isExactClass(label, @"UITableViewLabel")) continue;
        id original = objc_getAssociatedObject(label, kLGSidebarLabelColorKey);
        if (active) {
            if (!original) objc_setAssociatedObject(label, kLGSidebarLabelColorKey, label.textColor ?: NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (![label.textColor isEqual:activeColor]) label.textColor = activeColor;
            if (![label.highlightedTextColor isEqual:activeColor]) label.highlightedTextColor = activeColor;
        } else if (original) {
            label.textColor = original == NSNull.null ? nil : original;
            objc_setAssociatedObject(label, kLGSidebarLabelColorKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
    }
}

static void LGResetSettingsSidebar(UIView *container) {
    NSDictionary *state = objc_getAssociatedObject(container, kLGSidebarStateKey);
    if (!state) return;
    objc_setAssociatedObject(container, kLGSidebarStateKey, nil, OBJC_ASSOCIATION_ASSIGN);
    container.clipsToBounds = [state[@"clips"] boolValue];
    container.superview.backgroundColor = state[@"pageColor"] == NSNull.null ? nil : state[@"pageColor"];

    UIView *content = LGColumnTransitionView(container);
    [LGUpdateOutline(content, 0.0) removeFromSuperlayer];
    content.layer.cornerRadius = 0.0;
    content.clipsToBounds = NO;
    content.frame = container.bounds;
    UITableView *table = LGSidebarTableView(content, NO);
    if (table) {
        objc_setAssociatedObject(table, kLGSidebarSelectedRowKey, nil, OBJC_ASSOCIATION_ASSIGN);
        for (UITableViewCell *cell in table.visibleCells) {
            if ([cell.backgroundView isKindOfClass:LGSidebarPillView.class]) cell.backgroundView = nil;
            if ([cell.selectedBackgroundView isKindOfClass:LGSidebarPillView.class]) cell.selectedBackgroundView = nil;
        }
        table.backgroundColor = nil;
        table.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    }

    UINavigationBar *bar = LGColumnNavigationBar(container);
    if (bar) {
        LGUpdateSidebarTitle(bar, NO);
        NSNumber *largeTitles = objc_getAssociatedObject(bar, kLGSidebarLargeTitleKey);
        if (largeTitles) bar.prefersLargeTitles = largeTitles.boolValue;
        const void *keys[] = {kLGSidebarContentHostKey, kLGSidebarTitleExpandedKey, kLGSidebarTitleMeasurementKey, kLGSidebarLargeTitleKey};
        for (int i = 0; i < 4; i++) objc_setAssociatedObject(bar, keys[i], nil, OBJC_ASSOCIATION_ASSIGN);
        LGChildNamed(bar, @"_UINavigationBarLargeTitleView").hidden = NO;
        [bar setNeedsLayout];
    }

    LGSidebarPressHandler *pressHandler = objc_getAssociatedObject(container, kLGSidebarPressHandlerKey);
    if (pressHandler.gesture) [container removeGestureRecognizer:pressHandler.gesture];
    [container.layer removeAnimationForKey:@"lgSidebarPress"];
    container.layer.sublayerTransform = CATransform3DIdentity;
    [(UIView *)objc_getAssociatedObject(container, kLGSidebarPanelKey) removeFromSuperview];
    objc_setAssociatedObject(container, kLGSidebarPressHandlerKey, nil, OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(container, kLGSidebarPanelKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

// let the column draw under the sidebar while sliding
@interface LGSettingsWideTransition : NSObject
@property (nonatomic, weak) UIView *column;
@property (nonatomic, weak) UIView *transition;
@property (nonatomic, weak) UIView *sidebar;
@property (nonatomic, assign) BOOL columnClips;
@property (nonatomic, assign) BOOL transitionClips;
@property (nonatomic, assign) CGFloat sidebarZ;
@property (nonatomic, strong) NSMapTable<UIView *, id> *dimmingColors;
@end

@implementation LGSettingsWideTransition
- (void)restore {
    if (objc_getAssociatedObject(self.column, kLGWideTransitionKey) != self) return;
    objc_setAssociatedObject(self.column, kLGWideTransitionKey, nil, OBJC_ASSOCIATION_ASSIGN);
    self.column.clipsToBounds = self.columnClips;
    self.transition.clipsToBounds = self.transitionClips;
    self.sidebar.layer.zPosition = self.sidebarZ;
    for (UIView *view in self.dimmingColors) {
        id color = [self.dimmingColors objectForKey:view];
        view.backgroundColor = color == NSNull.null ? nil : color;
    }
}
@end

static LGSettingsWideTransition *LGWideTransitionForView(UIView *view) {
    for (UIView *ancestor = view.superview; ancestor; ancestor = ancestor.superview) {
        LGSettingsWideTransition *state = objc_getAssociatedObject(ancestor, kLGWideTransitionKey);
        if (state) return state;
    }
    return nil;
}

static void LGClearWideTransitionDimming(UIView *view) {
    LGSettingsWideTransition *state = LGWideTransitionForView(view);
    if (!state) return;
    if (![state.dimmingColors objectForKey:view]) [state.dimmingColors setObject:view.backgroundColor ?: NSNull.null forKey:view];
    view.layer.backgroundColor = UIColor.clearColor.CGColor;
}

static LGSettingsWideTransition *LGBeginSettingsWideTransition(UINavigationController *navigation, BOOL animated) {
    UIView *column = navigation.viewIfLoaded;
    if (!animated || !column.window || !LGSettingsChromeEnabledForView(column) ||
        column.traitCollection.userInterfaceIdiom != UIUserInterfaceIdiomPad ||
        !LGViewIsColumnContainer(column) || LGIsSettingsSidebarContainer(column) ||
        objc_getAssociatedObject(column, kLGWideTransitionKey)) return nil;
    UIView *sidebar = nil;
    for (UIView *sibling in column.superview.subviews)
        if (LGIsSettingsSidebarContainer(sibling)) { sidebar = sibling; break; }
    if (!sidebar || CGRectGetWidth(column.bounds) <= 0.0 ||
        CGRectGetWidth(column.bounds) >= CGRectGetWidth(column.window.bounds) - 0.5) return nil;
    UIView *transition = LGColumnTransitionView(column);
    LGSettingsWideTransition *state = [LGSettingsWideTransition new];
    state.column = column;
    state.transition = transition;
    state.sidebar = sidebar;
    state.columnClips = column.clipsToBounds;
    state.transitionClips = transition.clipsToBounds;
    state.sidebarZ = sidebar.layer.zPosition;
    state.dimmingColors = [NSMapTable weakToStrongObjectsMapTable];
    objc_setAssociatedObject(column, kLGWideTransitionKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    column.clipsToBounds = NO;
    transition.clipsToBounds = NO;
    sidebar.layer.zPosition = MAX(sidebar.layer.zPosition, column.layer.zPosition + 1.0);
    return state;
}

static void LGSettingsApplyGroupSpacing(UITableView *table) {
    if (!gLGSettingsControlsEnabled || UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad || table.style == UITableViewStylePlain) return;
    CGFloat width = CGRectGetWidth(table.bounds);
    if (width < 1.0) return;
    CGFloat half = width < 400.0 ? 5.0 : 17.5;
    if (fabs(table.sectionHeaderHeight - half) < 0.01 && fabs(table.sectionFooterHeight - half) < 0.01) return;
    table.sectionHeaderHeight = half;
    table.sectionFooterHeight = half;
    objc_setAssociatedObject(table, kLGGroupSpacingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [table setNeedsLayout];
}

static BOOL LGSettingsClaimsGroupSpacing(UITableView *table) {
    return gLGSettingsControlsEnabled && table.style != UITableViewStylePlain && objc_getAssociatedObject(table, kLGGroupSpacingKey);
}

static BOOL LGSettingsSectionIsEmpty(UITableView *table, NSInteger section) {
    @try {
        return table.dataSource && [table.dataSource tableView:table numberOfRowsInSection:section] == 0;
    } @catch (__unused NSException *e) {
        return NO;
    }
}

static void LGUpdateSettingsSidebar(UIView *container) {
    if (!LGIsSettingsSidebarContainer(container)) {
        if (LGViewIsColumnContainer(container)) LGResetSettingsSidebar(container);
        return;
    }
    if (!container.window) return;
    if (!LGSettingsChromeEnabledForView(container)) {
        LGResetSettingsSidebar(container);
        return;
    }
    UIView *page = container.superview;
    if (!objc_getAssociatedObject(container, kLGSidebarStateKey))
        objc_setAssociatedObject(container, kLGSidebarStateKey, @{@"clips" : @(container.clipsToBounds), @"pageColor" : page.backgroundColor ?: NSNull.null},
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (![page.backgroundColor isEqual:UIColor.systemGroupedBackgroundColor]) page.backgroundColor = UIColor.systemGroupedBackgroundColor;
    container.clipsToBounds = NO;

    UIView *content = LGColumnTransitionView(container);
    UINavigationBar *bar = LGColumnNavigationBar(container);
    if (bar) {
        LGUpdateSidebarTitle(bar, YES);
        if (!objc_getAssociatedObject(bar, kLGSidebarLargeTitleKey))
            objc_setAssociatedObject(bar, kLGSidebarLargeTitleKey, @(bar.prefersLargeTitles), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (bar.prefersLargeTitles) bar.prefersLargeTitles = NO;
        for (UINavigationItem *item in bar.items)
            if (item.largeTitleDisplayMode != UINavigationItemLargeTitleDisplayModeNever) item.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
        UIView *largeTitle = LGChildNamed(bar, @"_UINavigationBarLargeTitleView");
        if (!largeTitle.hidden) largeTitle.hidden = YES;
        if ([objc_getAssociatedObject(bar, kLGSidebarContentHostKey) anyObject] != content) {
            NSHashTable *host = [NSHashTable weakObjectsHashTable];
            [host addObject:content];
            objc_setAssociatedObject(bar, kLGSidebarContentHostKey, host, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [bar setNeedsLayout];
        }
    }

    CGFloat containerTop = [container convertPoint:CGPointZero toView:container.window].y;
    CGFloat top = MAX(kLGSidebarInset, container.window.safeAreaInsets.top - containerTop);
    CGRect frame = UIEdgeInsetsInsetRect(container.bounds, UIEdgeInsetsMake(top, kLGSidebarInset, kLGSidebarInset, kLGSidebarInset));
    if (!CGRectEqualToRect(content.frame, frame)) content.frame = frame;
    LGRoundSidebarView(content);

    UITableView *table = LGSidebarTableView(content, YES);
    LGUpdateSidebarFadeForScroll(table);
    LGClearBackground(table);
    for (UITableViewCell *cell in table.visibleCells) LGClearSidebarCellBackground(cell);
    if (table.separatorStyle != UITableViewCellSeparatorStyleNone) table.separatorStyle = UITableViewCellSeparatorStyleNone;
    LGUpdateSidebarPanel(container, frame);
    LGUpdateOutline(content, kLGSidebarCornerRadius);
}
