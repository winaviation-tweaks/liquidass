#import <UIKit/UIKit.h>

static const CGFloat kLGNavigationTopFadeDeepAlpha = 0.85;

static inline UIColor *LGContentBackgroundColor(UIViewController *top, CGRect edgeInWindow) {
    if ([top isKindOfClass:UINavigationController.class]) top = ((UINavigationController *)top).topViewController;
    UIView *start = top.view, *best = nil;
    CGFloat bestArea = 0.0;
    NSMutableArray<UIView *> *queue = start ? [NSMutableArray arrayWithObject:start] : [NSMutableArray array];
    for (NSUInteger i = 0; i < queue.count && i < 4096; i++) {
        UIView *view = queue[i];
        if (view.hidden || view.alpha < 0.01) continue;
        if ([view isKindOfClass:UIScrollView.class] && view.window) {
            CGRect frame = [view convertRect:view.bounds toView:nil];
            CGFloat area = CGRectGetWidth(frame) * CGRectGetHeight(frame);
            if (CGRectIntersectsRect(frame, edgeInWindow) && area > bestArea) { best = view; bestArea = area; }
        }
        [queue addObjectsFromArray:view.subviews];
    }
    if (!best && start.window) {
        CGPoint point = CGPointMake(CGRectGetMidX(edgeInWindow), CGRectGetMidY(edgeInWindow));
        for (UIView *view = start; view;) {
            best = view;
            UIView *next = nil;
            for (UIView *subview in view.subviews.reverseObjectEnumerator) {
                if (subview.hidden || subview.alpha < 0.01) continue;
                if (CGRectContainsPoint([subview convertRect:subview.bounds toView:nil], point)) { next = subview; break; }
            }
            view = next;
        }
    }
    for (UIView *view = best ?: start; view; view = view.superview) {
        UIColor *color = view.backgroundColor;
        if (color && CGColorGetAlpha(color.CGColor) > 0.01) return color;
    }
    return UIColor.systemBackgroundColor;
}
