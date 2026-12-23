static __weak UIViewController *gLGClockLegacyNotificationController;
static CGFloat gLGClockLegacyNotificationPadding = -1.0;

@interface UIViewController (LGClockLegacyNotifications)
- (void)_updateListViewContentInset;
- (UIScrollView *)notificationListScrollView;
@end

static BOOL gLGClockReadingLegacyScroll;

static UIView *LGClockLegacyTimeView(UIViewController *controller) {
    if (!lgHostEnabled(@"Clock")) return nil;
    UIWindow *window = controller.viewIfLoaded.window;
    if (![NSStringFromClass(window.class) isEqualToString:@"SBCoverSheetWindow"]) return nil;
    for (UIView *timeView in LGClockTimeViews().allObjects)
        if (timeView.window == window && LGClockIsLegacyDateView(timeView)) return timeView;
    return nil;
}

static CGFloat LGClockLegacyExtraHeight(UIViewController *controller) {
    UIView *timeView = LGClockLegacyTimeView(controller);
    LGClockReplacementTimeView *replacement = objc_getAssociatedObject(timeView, kLGClockReplacementTimeKey);
    if (!replacement) return 0.0;
    // ios can move the clock host while its being resized
    if (gLGClockLiteState && gLGClockLegacyNotificationPadding >= 0.0)
        return gLGClockLegacyNotificationPadding;
    return MAX(0.0, replacement.renderedTop + replacement.renderedMaximumHeight - CGRectGetHeight(timeView.bounds));
}

static CGFloat LGClockLegacyCollapseRange(void) {
    UIView *timeView = LGClockLegacyTimeView(gLGClockLegacyNotificationController);
    LGClockReplacementTimeView *replacement = objc_getAssociatedObject(timeView, kLGClockReplacementTimeKey);
    CGFloat minimum = kLGClockMinimumHeight * timeView.window.bounds.size.width / 430.0;
    return MAX(0.0, replacement.renderedMaximumHeight - minimum);
}

static CGFloat LGClockLegacyScrollDistance(UIView *timeView) {
    if (LGClockLegacyTimeView(gLGClockLegacyNotificationController) != timeView) return 0.0;
    UIScrollView *scroll = [(id)gLGClockLegacyNotificationController notificationListScrollView];
    return MAX(0.0, scroll.bounds.origin.y + scroll.contentInset.top);
}

static void LGClockUpdateLegacyNotificationInsets(void) {
    UIViewController *controller = gLGClockLegacyNotificationController;
    if (!controller || ![controller respondsToSelector:@selector(_updateListViewContentInset)]) return;
    CGFloat padding = LGClockLegacyExtraHeight(controller);
    if (fabs(padding - gLGClockLegacyNotificationPadding) < 0.5) return;
    // to prevent recursive inset updates we gotta store before UIKit relayout
    gLGClockLegacyNotificationPadding = padding;
    [controller _updateListViewContentInset];
}
