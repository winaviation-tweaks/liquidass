static NSHashTable<UIViewController *> *gLGClockWidgetControllers;
static void *kLGClockOriginalGraphicFrameKey = &kLGClockOriginalGraphicFrameKey;
static void *kLGClockWidgetDragRelayKey = &kLGClockWidgetDragRelayKey;

@interface LGClockWidgetDragRelay : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIViewController *controller;
@property (nonatomic, strong) UIPanGestureRecognizer *pan;
@end

@implementation LGClockWidgetDragRelay
- (BOOL)gestureRecognizerShouldBegin:(UIPanGestureRecognizer *)gesture {
    UIViewController *controller = self.controller;
    if (!controller || [(id)controller isFocused] || !controller.view.subviews.count) return NO;
    CGPoint velocity = [gesture velocityInView:controller.view];
    return fabs(velocity.y) > fabs(velocity.x);
}
- (void)drag:(UIPanGestureRecognizer *)gesture {
    UIGestureRecognizerState phase = gesture.state;
    CGFloat translation = [gesture translationInView:self.controller.parentViewController.view].y;
    if (gLGClockWidgetDragToken < 0 || !isfinite(translation) ||
        fabs(translation) > 65535.0 || phase < UIGestureRecognizerStateBegan ||
        phase > UIGestureRecognizerStateCancelled) return;
    uint64_t value = (uint32_t)(int32_t)llround(translation * 16.0) | ((uint64_t)phase << 32);
    notify_set_state(gLGClockWidgetDragToken, value);
    notify_post(LGClockWidgetDragNotification);
}
@end

static void LGClockApplyWidgetFrame(UIViewController *controller) {
    uint64_t value = 0;
    if (notify_get_state(gLGClockWidgetLayoutToken, &value) != NOTIFY_STATUS_OK) return;
    UIView *addGestureView = LGClockObjectIvar(controller, "_complicationsAddGestureView");
    if ((gLGClockLocationWidgetTap || [addGestureView isKindOfClass:UIView.class]) &&
        [controller respondsToSelector:@selector(_updateAddComplicationsTapGestureAllowed)]) {
        [(id)controller _updateAddComplicationsTapGestureAllowed];
        return;
    }
    UIViewController *child = LGClockObjectIvar(controller, "_graphicComplicationContainerViewController");
    if (![child isKindOfClass:UIViewController.class]) return;
    UIView *graphic = child.view;
    NSValue *original = objc_getAssociatedObject(graphic, kLGClockOriginalGraphicFrameKey);
    LGClockWidgetDragRelay *relay = objc_getAssociatedObject(graphic, kLGClockWidgetDragRelayKey);
    if (!LGClockActiveWidgetLayout()) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        relay.pan.enabled = NO;
        for (UIGestureRecognizer *gesture in graphic.gestureRecognizers)
            if ([gesture isKindOfClass:UITapGestureRecognizer.class]) gesture.enabled = YES;
        [graphic.layer removeAnimationForKey:@"lgWidgetPickerMove"];
        if (original) graphic.frame = original.CGRectValue;
        [CATransaction commit];
        return;
    }
    if (!relay) {
        relay = [LGClockWidgetDragRelay new];
        relay.controller = child;
        relay.pan = [[UIPanGestureRecognizer alloc] initWithTarget:relay action:@selector(drag:)];
        relay.pan.delegate = relay;
        relay.pan.maximumNumberOfTouches = 1;
        [graphic addGestureRecognizer:relay.pan];
        objc_setAssociatedObject(graphic, kLGClockWidgetDragRelayKey, relay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    relay.pan.enabled = graphic.subviews.count > 0 && ![(id)child isFocused];
    for (UIGestureRecognizer *gesture in graphic.gestureRecognizers)
        if ([gesture isKindOfClass:UITapGestureRecognizer.class])
            gesture.enabled = graphic.subviews.count > 0;
    CGFloat top = LGClockWidgetLayoutTop(value), height = LGClockWidgetLayoutHeight(value);
    if (height <= 0 || top + height > CGRectGetHeight(controller.view.bounds) + 1) return;
    CGRect frame = graphic.frame;
    CGPoint center = [controller.view convertPoint:CGPointMake(0, top + height * 0.5) toView:graphic.superview];
    frame.origin.y = center.y - CGRectGetHeight(frame) * 0.5;
    [UIView performWithoutAnimation:^{
        if (!CGRectEqualToRect(frame, graphic.frame)) graphic.frame = frame;
    }];
}

