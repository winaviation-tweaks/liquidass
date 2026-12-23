static BOOL LGControllerContainsLiquidAssPrefs(UIViewController *controller) {
    if (!controller) return NO;
    if ([[NSBundle bundleForClass:controller.class].bundleIdentifier
         isEqualToString:@"dylv.liquidassprefs"] ||
        [NSStringFromClass(controller.class) hasPrefix:@"LG"]) return YES;
    for (UIViewController *child in controller.childViewControllers)
        if (LGControllerContainsLiquidAssPrefs(child)) return YES;
    return controller.presentedViewController &&
           LGControllerContainsLiquidAssPrefs(controller.presentedViewController);
}

static BOOL LGSettingsChromeEnabledForView(UIView *view) {
    if (gLGSettingsControlsEnabled) return YES;
    if (LGViewIsInLiquidAssPrefs(view)) return YES;
    return LGControllerContainsLiquidAssPrefs(view.window.rootViewController);
}

@interface LGSettingsBackButton : UIControl
@property (nonatomic, strong) LGButtonView *visual;
@property (nonatomic, weak) UINavigationController *navigationController;
@property (nonatomic, weak) UIView *stockButton;
@end

@implementation LGSettingsBackButton
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    _visual = [[LGButtonView alloc] initWithFrame:self.bounds
                                       symbolName:@"chevron.left"];
    _visual.userInteractionEnabled = NO;
    [self addSubview:_visual];
    [self addTarget:self action:@selector(lg_pop)
        forControlEvents:UIControlEventTouchUpInside];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [self.visual updateLayoutWithFrame:self.bounds];
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL tracking = [super beginTrackingWithTouch:touch withEvent:event];
    if (tracking) [self.visual handleTouchDownAtPoint:[touch locationInView:self.visual]];
    return tracking;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL tracking = [super continueTrackingWithTouch:touch withEvent:event];
    [self.visual handleTouchMovedToPoint:[touch locationInView:self.visual]];
    return tracking;
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self.visual handleTouchEnded];
    [super endTrackingWithTouch:touch withEvent:event];
}
- (void)cancelTrackingWithEvent:(UIEvent *)event {
    [self.visual handleTouchEnded];
    [super cancelTrackingWithEvent:event];
}
- (BOOL)lg_invokeView:(UIView *)view {
    if ([view isKindOfClass:UIControl.class] && ((UIControl *)view).allTargets.count) {
        [(UIControl *)view sendActionsForControlEvents:UIControlEventTouchUpInside];
        return YES;
    }
    for (UIGestureRecognizer *recognizer in view.gestureRecognizers) {
        NSArray *targets = nil;
        @try { targets = [recognizer valueForKey:@"_targets"]; }
        @catch (__unused NSException *exception) {}
        for (id targetAction in targets) {
            id target = nil;
            NSString *actionName = nil;
            @try {
                target = [targetAction valueForKey:@"target"];
                actionName = [targetAction valueForKey:@"action"];
            } @catch (__unused NSException *exception) {}
            SEL action = NSSelectorFromString(actionName);
            if (target && action && [target respondsToSelector:action]) {
                ((void (*)(id, SEL, id))objc_msgSend)(target, action, recognizer);
                return YES;
            }
        }
    }
    for (UIView *subview in view.subviews)
        if ([self lg_invokeView:subview]) return YES;
    return NO;
}
- (void)lg_pop {
    if (![self lg_invokeView:self.stockButton])
        [self.navigationController popViewControllerAnimated:YES];
}
@end

static void LGRestoreSettingsStockBackButtons(UIView *content) {
    for (UIView *stock in content.subviews) {
        NSDictionary *original = objc_getAssociatedObject(stock, kLGSettingsStockBackStateKey);
        if (!original) continue;
        objc_setAssociatedObject(stock, kLGSettingsStockBackStateKey, nil, OBJC_ASSOCIATION_ASSIGN);
        stock.hidden = [original[@"hidden"] boolValue];
        stock.alpha = [original[@"alpha"] doubleValue];
        stock.userInteractionEnabled = [original[@"interaction"] boolValue];
    }
}

static BOOL LGIsStockBackButton(UIView *view) {
    return isExactClass(view, @"_UIButtonBarButton") && LGFindDescendantNamed(view, @"_UIBackButtonMaskView");
}

static void LGHideSettingsStockBackButtons(UIView *content) {
    for (UIView *candidate in content.subviews) {
        if (!LGIsStockBackButton(candidate)) continue;
        if (!objc_getAssociatedObject(candidate, kLGSettingsStockBackStateKey))
            objc_setAssociatedObject(candidate, kLGSettingsStockBackStateKey,
                @{@"hidden": @(candidate.hidden), @"alpha": @(candidate.alpha),
                  @"interaction": @(candidate.userInteractionEnabled)}, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        candidate.hidden = YES;
        candidate.alpha = 0.0;
        candidate.userInteractionEnabled = NO;
    }
}

static void LGAnimateSettingsBackTransition(UIView *button, NSMutableDictionary *state) {
    if (!button || !state || [state[@"started"] boolValue]) return;
    state[@"started"] = @YES;
    state[@"button"] = button;
    state[@"filters"] = button.layer.filters ?: NSNull.null;
    state[@"alpha"] = @(button.alpha);
    BOOL popping = [state[@"popping"] boolValue];
    @try {
        Class filterClass = NSClassFromString(@"CAFilter");
        SEL selector = NSSelectorFromString(@"filterWithType:");
        id blur = [filterClass respondsToSelector:selector]
            ? ((id (*)(id, SEL, NSString *))objc_msgSend)(filterClass, selector, @"gaussianBlur") : nil;
        if (blur) {
            [blur setValue:@"lgBackExit" forKey:@"name"];
            [blur setValue:(popping ? @4.0 : @0.0) forKey:@"inputRadius"];
            button.layer.filters = [(button.layer.filters ?: @[]) arrayByAddingObject:blur];
            CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"filters.lgBackExit.inputRadius"];
            animation.fromValue = popping ? @0.0 : @4.0;
            animation.toValue = popping ? @4.0 : @0.0;
            animation.duration = 0.14;
            animation.beginTime = [button.layer convertTime:CACurrentMediaTime() fromLayer:nil] + (popping ? 0.0 : 0.04);
            animation.fillMode = kCAFillModeBackwards;
            animation.timingFunction = [CAMediaTimingFunction functionWithName:
                popping ? kCAMediaTimingFunctionEaseIn : kCAMediaTimingFunctionEaseOut];
            [button.layer addAnimation:animation forKey:@"lgBackExitBlur"];
        }
    } @catch (__unused NSException *exception) {}
    if (!popping) [UIView performWithoutAnimation:^{ button.alpha = 0.0; }];
    [UIView animateWithDuration:0.14 delay:popping ? 0.04 : 0.0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                            (popping ? UIViewAnimationOptionCurveEaseIn : UIViewAnimationOptionCurveEaseOut)
                     animations:^{ button.alpha = popping ? 0.0 : [state[@"alpha"] doubleValue]; }
                     completion:nil];
}

static void LGUpdateSettingsBackButton(UINavigationBar *bar) {
    UIView *content = bar.window ? LGChildNamed(bar, @"_UINavigationBarContentView") : nil;
    if (!content) return;
    LGSettingsBackButton *button = objc_getAssociatedObject(content, kLGSettingsBackButtonKey);
    NSMutableDictionary *transition = objc_getAssociatedObject(bar, kLGSettingsBackTransitionKey);
    if (gLGSettingsControlsEnabled && button && transition) {
        LGHideSettingsStockBackButtons(content);
        [content bringSubviewToFront:button];
        return;
    }
    UIResponder *navigation = bar;
    while (navigation && ![navigation isKindOfClass:UINavigationController.class]) navigation = navigation.nextResponder;
    if (!gLGSettingsControlsEnabled || ((UINavigationController *)navigation).viewControllers.count <= 1 || !bar.backItem) {
        LGRestoreSettingsStockBackButtons(content);
        [button removeFromSuperview];
        objc_setAssociatedObject(content, kLGSettingsBackButtonKey, nil, OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    UIView *stock = nil;
    for (UIView *candidate in content.subviews)
        if (LGIsStockBackButton(candidate)) { stock = candidate; break; }
    if (!stock) return;
    if (!button) {
        button = [[LGSettingsBackButton alloc] initWithFrame:CGRectMake(16, 0, 44, 44)];
        [content addSubview:button];
        objc_setAssociatedObject(content, kLGSettingsBackButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    button.navigationController = (UINavigationController *)navigation;
    button.stockButton = stock;
    LGHideSettingsStockBackButtons(content);
    [UIView performWithoutAnimation:^{
        button.frame = CGRectMake(floor(MAX(16.0, bar.safeAreaInsets.left + 8.0)),
                                  floor(CGRectGetMidY(content.bounds) - 22.0), 44.0, 44.0);
        [button layoutIfNeeded];
    }];
    [content bringSubviewToFront:button];
    // content view clips the button shadow
    for (UIView *view = content; view; view = view.superview) view.clipsToBounds = NO;
    LGAnimateSettingsBackTransition(button, transition);
}

static NSMutableDictionary *LGBeginSettingsBackTransition(UINavigationBar *bar, BOOL animated, BOOL popping) {
    if (!animated || !gLGSettingsControlsEnabled || !bar.window ||
        objc_getAssociatedObject(bar, kLGSettingsBackTransitionKey)) return nil;
    LGUpdateSettingsBackButton(bar);
    NSMutableDictionary *state = [@{@"popping": @(popping)} mutableCopy];
    objc_setAssociatedObject(bar, kLGSettingsBackTransitionKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LGAnimateSettingsBackTransition(LGFindDescendantNamed(bar, @"LGSettingsBackButton"), state);
    return state;
}

static void LGFinishSettingsBackTransition(UINavigationBar *bar, NSDictionary *state) {
    if (objc_getAssociatedObject(bar, kLGSettingsBackTransitionKey) != state) return;
    objc_setAssociatedObject(bar, kLGSettingsBackTransitionKey, nil, OBJC_ASSOCIATION_ASSIGN);
    UIView *button = state[@"button"];
    [button.layer removeAnimationForKey:@"lgBackExitBlur"];
    button.layer.filters = state[@"filters"] == NSNull.null ? nil : state[@"filters"];
    LGUpdateSettingsBackButton(bar);
    if (button.superview)
        [UIView animateWithDuration:0.12 animations:^{ button.alpha = [state[@"alpha"] doubleValue]; }];
}


static BOOL LGSettingsShouldModifyCell(UIView *cell) {
    return ![cell isKindOfClass:NSClassFromString(@"PSSegmentTableCell")] && ![cell isKindOfClass:NSClassFromString(@"PSSliderTableCell")];
}

static void LGUpdateSettingsCell(UITableViewCell *cell) {
    if (!gLGSettingsControlsEnabled) return;
    UIEdgeInsets inset = UIEdgeInsetsMake(0.0, 16.0, 0.0, 16.0);
    cell.separatorInset = inset;
    cell.layoutMargins = inset;
    cell.preservesSuperviewLayoutMargins = NO;
    if (!LGSettingsShouldModifyCell(cell)) return;
    BOOL (^round)(UIView *) = ^BOOL(UIView *view) {
        if (fabs(view.layer.cornerRadius - 10.0) <= 0.25 && CGRectGetHeight(view.bounds) > 0.0) view.layer.cornerRadius = 27.0;
        return NO;
    };
    round(cell);
    LGFindDescendant(cell, round);
}

static const CGFloat kLGSidebarInset = 12.0;
static const CGFloat kLGSidebarCornerRadius = 24.0;
static const CGFloat kLGSidebarWidth = 340.0;
static const CGFloat kLGSettingsCellHeight = 52.0;
static void *kLGSidebarPanelKey = &kLGSidebarPanelKey;
static void *kLGSidebarLargeTitleKey = &kLGSidebarLargeTitleKey;
static void *kLGSidebarTitleViewKey = &kLGSidebarTitleViewKey;

static void LGUpdateSidebarTitle(UINavigationBar *bar, BOOL hidden) {
    for (UINavigationItem *item in bar.items) {
        NSDictionary *saved = objc_getAssociatedObject(item, kLGSidebarTitleViewKey);
        if (hidden && item == bar.topItem) {
            if (!saved) {
                UIView *empty = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 1.0, 1.0)];
                empty.userInteractionEnabled = NO;
                empty.accessibilityElementsHidden = YES;
                saved = @{@"original": item.titleView ?: NSNull.null, @"empty": empty};
                objc_setAssociatedObject(item, kLGSidebarTitleViewKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (item.titleView != saved[@"empty"]) item.titleView = saved[@"empty"];
        } else if (saved) {
            if (item.titleView == saved[@"empty"])
                item.titleView = saved[@"original"] == NSNull.null ? nil : saved[@"original"];
            objc_setAssociatedObject(item, kLGSidebarTitleViewKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
    }
}

