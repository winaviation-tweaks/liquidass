#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "../Shared/LGSharedUI.h"
#import <objc/runtime.h>

static void *kLGAppIconGlassKey = &kLGAppIconGlassKey;
static void *kLGAppIconCrossfadeKey = &kLGAppIconCrossfadeKey;
static void *kLGAppIconMorphingKey = &kLGAppIconMorphingKey;
static NSHashTable<LGLiveBackdropView *> *sLGAppIconGlasses;
static BOOL sLGAppIconLaunchTransition;

static BOOL LGIsAppIconImageView(UIView *view) {
    CGSize size = view.bounds.size;
    return isExactClass(view, @"SBIconImageView") && fabs(size.width - 60.0) <= 0.5 && fabs(size.height - 60.0) <= 0.5 &&
        [view.superview.superview isKindOfClass:NSClassFromString(@"SBIconView")];
}

static BOOL LGAppIconViewFlag(UIView *view, SEL selector) {
    return [view respondsToSelector:selector] && ((BOOL (*)(id, SEL))objc_msgSend)(view, selector);
}

// no glass while pressed, editing, fading or launching
static void LGUpdateAppIconRendering(LGLiveBackdropView *glass) {
    UIView *iconView = glass.superview.superview;
    BOOL active = glass.window && lgHostEnabled(@"AppIcons") && !sLGAppIconLaunchTransition &&
        !LGAppIconViewFlag(iconView, @selector(isHighlighted)) &&
        !LGAppIconViewFlag(iconView, @selector(isTouchDown)) &&
        !LGAppIconViewFlag(iconView, @selector(isEditing)) &&
        ![objc_getAssociatedObject(iconView, kLGAppIconCrossfadeKey) boolValue] &&
        ![objc_getAssociatedObject(iconView, kLGAppIconMorphingKey) boolValue];
    glass.hidden = !active;
    @try { [glass.layer setValue:@(active) forKey:@"enabled"]; }
    @catch (__unused NSException *exception) {}
}

static void LGUpdateAppIconGlass(UIView *imageView) {
    if (!imageView) return;
    LGLiveBackdropView *glass = objc_getAssociatedObject(imageView, kLGAppIconGlassKey);
    if (!LGIsAppIconImageView(imageView) || !lgHostEnabled(@"AppIcons")) {
        [glass removeFromSuperview];
        objc_setAssociatedObject(imageView, kLGAppIconGlassKey, nil, OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    if (!glass) {
        glass = LGCreateRegisteredGlass(imageView.frame, nil, @"AppIcons");
        if (!glass) return;
        glass.userInteractionEnabled = NO;
        glass.autoresizingMask = UIViewAutoresizingNone;
        glass.layer.cornerCurve = kCACornerCurveContinuous;
        glass.layer.masksToBounds = YES;
        objc_setAssociatedObject(imageView, kLGAppIconGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!sLGAppIconGlasses) sLGAppIconGlasses = [NSHashTable weakObjectsHashTable];
        [sLGAppIconGlasses addObject:glass];
    }
    if (glass.superview != imageView.superview) [imageView.superview insertSubview:glass belowSubview:imageView];
    if (!CGRectEqualToRect(glass.frame, imageView.frame)) glass.frame = imageView.frame;
    CGFloat radius = CGRectGetWidth(imageView.frame) * 0.225;
    if (fabs(glass.layer.cornerRadius - radius) > 0.01) glass.layer.cornerRadius = radius;
    LGUpdateAppIconRendering(glass);
}

static void LGAppIconStateChanged(id iconView) {
    LGUpdateAppIconGlass(LGFindDescendantNamed(iconView, @"SBIconImageView"));
}

%hook SBIconImageView
- (void)didMoveToWindow {
    %orig;
    LGUpdateAppIconGlass((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    LGUpdateAppIconGlass((UIView *)self);
}
%end

%hook SBIconView
- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    %orig;
    LGAppIconStateChanged(self);
}
- (void)setHighlighted:(BOOL)highlighted {
    %orig;
    LGAppIconStateChanged(self);
}
- (void)setTouchDown:(BOOL)touchDown {
    %orig;
    LGAppIconStateChanged(self);
}
- (void)setCrossfadeFraction:(CGFloat)fraction {
    %orig;
    objc_setAssociatedObject(self, kLGAppIconCrossfadeKey, @(fraction > 0.001), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LGAppIconStateChanged(self);
}
- (void)setMorphingFraction:(CGFloat)fraction {
    %orig;
    objc_setAssociatedObject(self, kLGAppIconMorphingKey, @(fraction > 0.001), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LGAppIconStateChanged(self);
}
- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
    %orig;
    LGAppIconStateChanged(self);
}
- (void)setEditing:(BOOL)editing {
    %orig;
    LGAppIconStateChanged(self);
}
%end

%hook SBHIconManager
- (void)iconTapped:(id)iconView {
    static NSUInteger latest;
    NSUInteger generation = ++latest;
    sLGAppIconLaunchTransition = YES;
    for (LGLiveBackdropView *glass in sLGAppIconGlasses.allObjects) LGUpdateAppIconRendering(glass);
    %orig;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (generation != latest) return;
        sLGAppIconLaunchTransition = NO;
        for (LGLiveBackdropView *glass in sLGAppIconGlasses.allObjects) LGUpdateAppIconRendering(glass);
    });
}
%end
