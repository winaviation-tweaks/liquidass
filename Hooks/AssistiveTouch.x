#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"


static UIImage *CreateExposureGlowImage(CGFloat diameter) {
    NSArray *colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.95].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.65].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.25].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.00].CGColor
    ];
    CGFloat locations[] = {0.0, 0.28, 0.65, 1.0};
    return LGCreateRadialGlowImage(diameter, colors, locations);
}

@interface ASSHeldGlassView : UIView
@property (nonatomic, strong) UIView *backgroundContainer;
@property (nonatomic, strong) LGBlurView *blurView;
@property (nonatomic, strong) LGLiveBackdropView *lgView;
@property (nonatomic, strong) UIView *darkTintView;
@property (nonatomic, strong) UIImageView *exposureGlowView;
- (void)updateShapeForBounds:(CGRect)bounds;
- (void)updateShapeWithScale:(CGFloat)baseScale stretchX:(CGFloat)stretchX stretchY:(CGFloat)stretchY shiftX:(CGFloat)shiftX shiftY:(CGFloat)shiftY;
@end

@implementation ASSHeldGlassView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.clipsToBounds = NO;
        self.alpha = 0.0;

        self.backgroundContainer = [[UIView alloc] initWithFrame:self.bounds];
        self.backgroundContainer.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.20];
        [self addSubview:self.backgroundContainer];
        CGRect bounds = self.backgroundContainer.bounds;
        self.blurView = [[LGBlurView alloc] initWithFrame:bounds blurRadius:1.0];
        self.blurView.followsSurfaceLiquidity = YES;
        self.blurView.qualityScale = 0.75;
        self.lgView = [[LGLiveBackdropView alloc] initWithFrame:bounds groupName:nil
                                                     filterType:@"dylv.liquidglass.assistivetouch"];
        self.darkTintView = [[UIView alloc] initWithFrame:bounds];
        self.darkTintView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.35];
        for (UIView *view in @[self.backgroundContainer, self.blurView, self.lgView, self.darkTintView]) {
            view.clipsToBounds = YES;
            view.layer.cornerRadius = frame.size.height / 2.0;
            view.layer.cornerCurve = kCACornerCurveContinuous;
            if (view != self.backgroundContainer) [self.backgroundContainer addSubview:view];
        }

        CGFloat glowSize = frame.size.width * 1.55;
        self.exposureGlowView = [[UIImageView alloc] initWithImage:CreateExposureGlowImage(glowSize)];
        self.exposureGlowView.frame = CGRectMake(0, 0, glowSize, glowSize);
        self.exposureGlowView.center = CGPointMake(self.backgroundContainer.bounds.size.width / 2.0, self.backgroundContainer.bounds.size.height / 2.0);
        self.exposureGlowView.alpha = 0.0;
        [self.backgroundContainer addSubview:self.exposureGlowView];

        for (NSNumber *delay in @[@0.5, @1.5, @3.0, @5.0]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self.lgView applyFilters];
                [self.lgView lgInvalidateFilterContents];
            });
        }
    }
    return self;
}

- (void)updateShapeForBounds:(CGRect)bounds {
    self.frame = bounds;
    [self updateShapeWithScale:1.0 stretchX:1.0 stretchY:1.0 shiftX:0 shiftY:0];
}

- (void)updateShapeWithScale:(CGFloat)baseScale stretchX:(CGFloat)stretchX stretchY:(CGFloat)stretchY shiftX:(CGFloat)shiftX shiftY:(CGFloat)shiftY {
    CGFloat newW = self.bounds.size.width * baseScale * stretchX;
    CGFloat newH = self.bounds.size.height * baseScale * stretchY;
    CGFloat newRadius = newH / 2.0;

    CGRect newBounds = CGRectMake(0, 0, newW, newH);
    CGPoint center = CGPointMake(self.bounds.size.width / 2.0 + shiftX, self.bounds.size.height / 2.0 + shiftY);

    self.backgroundContainer.bounds = newBounds;
    self.backgroundContainer.center = center;
    self.backgroundContainer.layer.cornerRadius = newRadius;

    for (UIView *view in @[self.blurView, self.lgView, self.darkTintView]) {
        view.frame = newBounds;
        view.layer.cornerRadius = newRadius;
    }
    self.exposureGlowView.center = CGPointMake(newW / 2.0, newH / 2.0);
}

@end


static UIImage *CreateRadialGlowImage(CGFloat diameter) {
    NSArray *colors = @[(id)[UIColor colorWithWhite:1.0 alpha:0.40].CGColor,
                        (id)[UIColor colorWithWhite:1.0 alpha:0.16].CGColor,
                        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor];
    CGFloat locations[] = {0.0, 0.45, 1.0};
    return LGCreateRadialGlowImage(diameter, colors, locations);
}

@interface ASSMenuInnerGlowView : UIView
@property (nonatomic, strong) UIImageView *glowImageView;
@property (nonatomic, assign) BOOL isTrackingTouch;
- (void)handleTouchDownAtPoint:(CGPoint)pt;
- (void)handleTouchMovedToPoint:(CGPoint)pt;
- (void)handleTouchEnded;
- (void)resetGlowImmediately;
- (void)updateLayoutWithBounds:(CGRect)bounds;
@end

@implementation ASSMenuInnerGlowView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        self.clipsToBounds = YES;
        self.layer.cornerRadius = 28.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.masksToBounds = YES;

        CGFloat diameter = 360.0;
        self.glowImageView = [[UIImageView alloc] initWithImage:CreateRadialGlowImage(diameter)];
        self.glowImageView.frame = CGRectMake(0, 0, diameter, diameter);
        self.glowImageView.center = CGPointMake(frame.size.width / 2.0, frame.size.height / 2.0);
        self.glowImageView.alpha = 0.0;
        [self addSubview:self.glowImageView];
    }
    return self;
}

- (void)updateLayoutWithBounds:(CGRect)bounds {
    self.frame = bounds;
}

- (void)fadeGlowTo:(CGFloat)alpha duration:(NSTimeInterval)duration {
    [UIView animateWithDuration:duration delay:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut animations:^{
        self.glowImageView.alpha = alpha;
    } completion:nil];
}

- (void)handleTouchDownAtPoint:(CGPoint)pt {
    self.isTrackingTouch = YES;
    self.glowImageView.center = pt;
    [self fadeGlowTo:0.55 duration:0.12];
}

- (void)handleTouchMovedToPoint:(CGPoint)pt {
    self.glowImageView.center = pt;
    if (!self.isTrackingTouch || self.glowImageView.alpha < 0.50) {
        self.isTrackingTouch = YES;
        [self fadeGlowTo:0.55 duration:0.10];
    }
}

- (void)handleTouchEnded {
    self.isTrackingTouch = NO;
    [self fadeGlowTo:0.0 duration:0.65];
}

- (void)resetGlowImmediately {
    self.isTrackingTouch = NO;
    [self.glowImageView.layer removeAllAnimations];
    self.glowImageView.alpha = 0.0;
}

@end

@interface HNDRocker : UIView
@property (nonatomic, assign) BOOL isFullMenuVisible;
- (void)ass_handleTouchDownAtPoint:(CGPoint)pt;
- (void)ass_handleTouchMovedToPoint:(CGPoint)pt;
- (void)ass_handleTouchEnded;
- (void)ass_enforceCircularShape;
- (ASSHeldGlassView *)ass_glassView;
- (LGVibranceView *)ass_vibranceView;
- (ASSMenuInnerGlowView *)ass_menuGlowView;
- (UIImageView *)ass_nubbitForeground;
- (UIVisualEffectView *)ass_backdropView;
- (void)ass_playMenuBounceAnimation;
- (void)ass_triggerMotionBlurForDuration:(CGFloat)duration peakRadius:(CGFloat)peak;
@end

static float sTransitionSpeedMultiplier = 1.0f;

%group LGAssistiveTouchHooks

%hook CALayer

- (void)addAnimation:(CAAnimation *)anim forKey:(NSString *)key {
    if (sTransitionSpeedMultiplier > 1.01f && anim) {
        float currentSpeed = anim.speed;
        anim.speed = (currentSpeed > 0.0f) ? (currentSpeed * sTransitionSpeedMultiplier) : sTransitionSpeedMultiplier;
    }
    %orig(anim, key);
}

%end

%hook CATransaction

+ (void)setAnimationDuration:(NSTimeInterval)dur {
    if (sTransitionSpeedMultiplier > 1.01f && dur > 0.0) {
        dur = dur / (NSTimeInterval)sTransitionSpeedMultiplier;
    }
    %orig(dur);
}

%end


static const void *kAssGlassViewKey = &kAssGlassViewKey;
static const void *kAssVibranceViewKey = &kAssVibranceViewKey;
static const void *kAssMenuGlowViewKey = &kAssMenuGlowViewKey;
static const void *kAssIsHeldKey = &kAssIsHeldKey;
static const void *kAssStartPointKey = &kAssStartPointKey;
static __weak HNDRocker *sCurrentActiveRocker = nil;

static id ASSIvarOrSubview(UIView *view, const char *name, Class fallback) {
    Ivar ivar = class_getInstanceVariable(view.class, name);
    if (ivar) return object_getIvar(view, ivar);
    for (UIView *subview in view.subviews)
        if ([subview isKindOfClass:fallback]) return subview;
    return nil;
}

static BOOL ASSIsHeld(HNDRocker *rocker) {
    return [objc_getAssociatedObject(rocker, kAssIsHeldKey) boolValue];
}

static void ASSSetHeld(HNDRocker *rocker, BOOL held) {
    objc_setAssociatedObject(rocker, kAssIsHeldKey, @(held), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static CGPoint ASSCenter(UIView *view) {
    return CGPointMake(view.bounds.size.width / 2.0, view.bounds.size.height / 2.0);
}

static CGPoint ASSMenuPoint(HNDRocker *rocker, CGPoint point) {
    UIVisualEffectView *backdrop = [rocker ass_backdropView];
    return backdrop ? [rocker convertPoint:point toView:backdrop.contentView] : point;
}

static ASSMenuInnerGlowView *ASSLayoutMenuGlow(HNDRocker *rocker, UIVisualEffectView *backdrop) {
    if (!backdrop) return nil;
    ASSMenuInnerGlowView *glow = [rocker ass_menuGlowView];
    if (!glow) {
        glow = [[ASSMenuInnerGlowView alloc] initWithFrame:backdrop.bounds];
        objc_setAssociatedObject(rocker, kAssMenuGlowViewKey, glow, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [backdrop.contentView insertSubview:glow atIndex:0];
    }
    [glow updateLayoutWithBounds:backdrop.bounds];
    return glow;
}

static void ASSSyncShape(HNDRocker *rocker) {
    [[rocker ass_glassView] updateShapeForBounds:rocker.bounds];
    LGVibranceView *vibe = [rocker ass_vibranceView];
    [vibe updateShapeForBounds:rocker.bounds];
    if (vibe) [rocker bringSubviewToFront:vibe];
    [rocker ass_enforceCircularShape];
}

static void ASSFadeIdleEffects(HNDRocker *rocker) {
    if (!ASSIsHeld(rocker)) {
        [rocker ass_glassView].alpha = 0.0;
        [rocker ass_vibranceView].alpha = 0.0;
    }
    [rocker ass_enforceCircularShape];
}

static void ASSHideEffects(HNDRocker *rocker) {
    ASSHeldGlassView *glass = [rocker ass_glassView];
    glass.exposureGlowView.alpha = 0.0;
    for (int i = 0; i < 2; i++) {
        UIView *view = i ? [rocker ass_vibranceView] : glass;
        [view.layer removeAllAnimations];
        view.alpha = 0.0;
        view.hidden = YES;
    }
}

static void ASSResetForeground(UIImageView *foreground) {
    foreground.transform = CGAffineTransformIdentity;
    foreground.layer.shadowOpacity = 0.0;
    foreground.layer.filters = nil;
}

static void ASSCloseMenu(HNDRocker *rocker) {
    [rocker ass_triggerMotionBlurForDuration:0.18 peakRadius:3.6];
    [[rocker ass_menuGlowView] resetGlowImmediately];
    UIVisualEffectView *backdrop = [rocker ass_backdropView];
    [backdrop.layer removeAllAnimations];
    backdrop.transform = CGAffineTransformIdentity;
}

%hook HNDRocker

- (BOOL)_usesCircularNubbit {
    return YES;
}

%new
- (void)ass_playMenuBounceAnimation {
    if (![self isFullMenuVisible]) return;
    if ([self.layer animationForKey:@"ass_menuBounce"]) return;

    CAKeyframeAnimation *anim = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    CAMediaTimingFunction *easeInOut = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    anim.duration = 0.62;
    anim.values = @[@1.0, @1.036, @0.990, @1.004, @1.0];
    anim.keyTimes = @[@0.0, @0.30, @0.62, @0.82, @1.0];
    anim.timingFunctions = @[[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
                             easeInOut, easeInOut, easeInOut];
    [self.layer addAnimation:anim forKey:@"ass_menuBounce"];
}

%new
- (void)ass_triggerMotionBlurForDuration:(CGFloat)duration peakRadius:(CGFloat)peak {
    Class filterCls = NSClassFromString(@"CAFilter");
    if (!filterCls) return;

    CALayer *layer = self.layer;
    NSArray *filters = layer.filters ?: @[];
    BOOL installed = NO;
    for (id filter in filters)
        if ([filter respondsToSelector:@selector(name)] &&
            [((NSString *(*)(id, SEL))objc_msgSend)(filter, @selector(name)) isEqualToString:@"ass_motionBlur"]) installed = YES;
    if (!installed) {
        id blurFilter = ((id (*)(Class, SEL, NSString *))objc_msgSend)(
            filterCls, NSSelectorFromString(@"filterWithType:"), @"gaussianBlur");
        if (!blurFilter) return;
        @try {
            [blurFilter setValue:@"ass_motionBlur" forKey:@"name"];
            [blurFilter setValue:@(0.0) forKey:@"inputRadius"];
        } @catch (...) {}
        layer.filters = [filters arrayByAddingObject:blurFilter];
    }

    [layer removeAnimationForKey:@"ass_motionBlurAnim"];
    CAKeyframeAnimation *anim = [CAKeyframeAnimation animationWithKeyPath:@"filters.ass_motionBlur.inputRadius"];
    CAMediaTimingFunction *easeOut = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    anim.duration = duration;
    anim.values = @[@0.0, @(peak), @(peak * 0.35), @0.0];
    anim.keyTimes = @[@0.0, @0.25, @0.60, @1.0];
    anim.timingFunctions = @[[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn], easeOut, easeOut];
    [layer addAnimation:anim forKey:@"ass_motionBlurAnim"];
}

- (void)_loadInitialMenuItems { %orig; [self ass_playMenuBounceAnimation]; }
- (void)_loadMoreMenuItems { %orig; [self ass_playMenuBounceAnimation]; }
- (void)_loadGesturesMenuItems { %orig; [self ass_playMenuBounceAnimation]; }
- (void)_loadRotateMenuItems { %orig; [self ass_playMenuBounceAnimation]; }
- (void)_loadScrollMenuItems { %orig; [self ass_playMenuBounceAnimation]; }
- (void)_loadHardwareMenuItems { %orig; [self ass_playMenuBounceAnimation]; }
- (void)_loadFavoritesMenuItems { %orig; [self ass_playMenuBounceAnimation]; }
- (void)_loadDwellMenuItems { %orig; [self ass_playMenuBounceAnimation]; }
- (void)_loadSecureIntentMenuItems { %orig; [self ass_playMenuBounceAnimation]; }

- (void)performPress:(int)button type:(int)type source:(int)source {
    %orig(button, type, source);
    [self ass_playMenuBounceAnimation];
}

- (void)setFullMenuVisible:(BOOL)visible atPoint:(CGPoint)point {
    sTransitionSpeedMultiplier = visible ? 2.0f : 1.25f;
    %orig(visible, point);
    sTransitionSpeedMultiplier = 1.0f;
    if (visible) [self ass_triggerMotionBlurForDuration:0.15 peakRadius:4.5];
    else ASSCloseMenu(self);
}

- (void)_menuExited {
    sTransitionSpeedMultiplier = 1.25f;
    ASSCloseMenu(self);
    %orig;
    sTransitionSpeedMultiplier = 1.0f;
}

- (void)didMoveToWindow {
    %orig;
    if (!self.window) return;
    sCurrentActiveRocker = self;
    ASSHeldGlassView *glass = [self ass_glassView];
    if (!glass) {
        glass = [[ASSHeldGlassView alloc] initWithFrame:self.bounds];
        objc_setAssociatedObject(self, kAssGlassViewKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self insertSubview:glass atIndex:1];
    }
    LGVibranceView *vibe = [self ass_vibranceView];
    if (!vibe) {
        vibe = [[LGVibranceView alloc] initWithFrame:self.bounds saturation:5.00 contrast:1.22];
        objc_setAssociatedObject(self, kAssVibranceViewKey, vibe, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self addSubview:vibe];
    }
    ASSSyncShape(self);
    glass.alpha = vibe.alpha = 0.0;
    glass.hidden = vibe.hidden = YES;
}

- (void)layoutSubviews {
    %orig;
    BOOL menuVisible = [self isFullMenuVisible];
    if (menuVisible) ASSLayoutMenuGlow(self, [self ass_backdropView]);
    else [self ass_enforceCircularShape];
    LGVibranceView *vibe = [self ass_vibranceView];
    if (!vibe) return;
    if (!menuVisible && !ASSIsHeld(self)) {
        [vibe updateShapeForBounds:self.bounds];
        vibe.alpha = 0.0;
        vibe.hidden = YES;
    }
    [self bringSubviewToFront:vibe];
}

- (void)setFrame:(CGRect)frame { %orig(frame); ASSSyncShape(self); }
- (void)setBounds:(CGRect)bounds { %orig(bounds); ASSSyncShape(self); }
- (void)fadeNubbit { %orig; ASSFadeIdleEffects(self); }
- (void)_updateNubbitFadedProperties { %orig; ASSFadeIdleEffects(self); }

- (void)handleRealDownEvent:(CGPoint)point {
    %orig(point);
    if ([self isFullMenuVisible]) [[self ass_menuGlowView] handleTouchDownAtPoint:ASSMenuPoint(self, point)];
    else [self ass_handleTouchDownAtPoint:point];
}

- (void)handleRealMoveEvent:(CGPoint)point maxOrb:(double)maxOrb currentForce:(double)currentForce {
    %orig(point, maxOrb, currentForce);
    if ([self isFullMenuVisible]) [[self ass_menuGlowView] handleTouchMovedToPoint:ASSMenuPoint(self, point)];
    else [self ass_handleTouchMovedToPoint:point];
}

- (void)handleRealUpEvent:(CGPoint)point maxOrb:(double)maxOrb {
    %orig(point, maxOrb);
    if ([self isFullMenuVisible]) {
        [self ass_playMenuBounceAnimation];
        [[self ass_menuGlowView] handleTouchEnded];
    } else {
        [self ass_handleTouchEnded];
    }
}

- (void)_updateSelectedButtonWithPoint:(CGPoint)point {
    %orig(point);
    if ([self isFullMenuVisible]) [[self ass_menuGlowView] handleTouchMovedToPoint:ASSMenuPoint(self, point)];
}

- (void)showNubbitPressedState:(BOOL)pressed {
    %orig(pressed);
    if ([self isFullMenuVisible]) return;
    if (pressed) [self ass_handleTouchDownAtPoint:ASSCenter(self)];
    else [self ass_handleTouchEnded];
}

- (void)transitionNubbitToMenu:(CGPoint)point concurrentAnimation:(id)block1 animationCompleted:(id)block2 {
    sTransitionSpeedMultiplier = 2.0f;
    ASSSetHeld(self, NO);
    ASSHideEffects(self);
    %orig(point, block1, block2);
    sTransitionSpeedMultiplier = 1.0f;
    [self ass_triggerMotionBlurForDuration:0.15 peakRadius:4.5];

    UIVisualEffectView *backdrop = [self ass_backdropView];
    backdrop.alpha = 1.0;
    backdrop.layer.cornerRadius = 28.0;
    backdrop.layer.cornerCurve = kCACornerCurveContinuous;
    backdrop.layer.masksToBounds = YES;
    [ASSLayoutMenuGlow(self, backdrop) resetGlowImmediately];
}

- (void)transitionMenuToNubbit:(CGPoint)point changeAlpha:(BOOL)changeAlpha animate:(BOOL)animate {
    sTransitionSpeedMultiplier = 1.25f;
    ASSSetHeld(self, NO);
    [self ass_triggerMotionBlurForDuration:0.18 peakRadius:3.6];
    [[self ass_menuGlowView] resetGlowImmediately];
    ASSHideEffects(self);
    UIImageView *fg = [self ass_nubbitForeground];
    [fg.layer removeAllAnimations];
    ASSResetForeground(fg);
    LGVibranceView *vibe = [self ass_vibranceView];

    %orig(point, changeAlpha, animate);
    sTransitionSpeedMultiplier = 1.0f;

    [vibe updateShapeForBounds:self.bounds];
    vibe.alpha = 0.0;
    vibe.hidden = YES;
    [self ass_enforceCircularShape];
}

%new
- (void)ass_enforceCircularShape {
    if ([self isFullMenuVisible]) return;

    UIVisualEffectView *backdrop = [self ass_backdropView];
    backdrop.layer.cornerRadius = self.bounds.size.height / 2.0;
    backdrop.layer.cornerCurve = kCACornerCurveContinuous;
    backdrop.clipsToBounds = YES;
}

%new
- (ASSHeldGlassView *)ass_glassView {
    return objc_getAssociatedObject(self, kAssGlassViewKey);
}

%new
- (LGVibranceView *)ass_vibranceView {
    return objc_getAssociatedObject(self, kAssVibranceViewKey);
}

%new
- (ASSMenuInnerGlowView *)ass_menuGlowView {
    return objc_getAssociatedObject(self, kAssMenuGlowViewKey);
}

%new
- (UIImageView *)ass_nubbitForeground {
    return ASSIvarOrSubview(self, "_nubbitForeground", UIImageView.class);
}

%new
- (UIVisualEffectView *)ass_backdropView {
    return ASSIvarOrSubview(self, "_backdropView", UIVisualEffectView.class);
}

%new
- (void)ass_handleTouchDownAtPoint:(CGPoint)pt {
    if ([self isFullMenuVisible]) return;

    ASSSetHeld(self, YES);
    objc_setAssociatedObject(self, kAssStartPointKey, [NSValue valueWithCGPoint:pt], OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    ASSHeldGlassView *glass = [self ass_glassView];
    LGVibranceView *vibe = [self ass_vibranceView];
    UIImageView *fg = [self ass_nubbitForeground];
    UIVisualEffectView *backdrop = [self ass_backdropView];

    [glass.lgView applyFilters];
    [glass.lgView lgInvalidateFilterContents];
    if (vibe) [self bringSubviewToFront:vibe];
    [vibe applyFilters];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    glass.hidden = vibe.hidden = NO;
    glass.alpha = vibe.alpha = 1.0;
    [CATransaction commit];

    [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.76 initialSpringVelocity:0.1 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        [glass updateShapeWithScale:1.35 stretchX:1.0 stretchY:1.0 shiftX:0 shiftY:0];
        [vibe updateShapeWithScale:1.35 stretchX:1.0 stretchY:1.0 shiftX:0 shiftY:0];
        glass.hidden = vibe.hidden = NO;
        glass.alpha = vibe.alpha = 1.0;
        glass.exposureGlowView.alpha = 0.55;

        fg.alpha = 1.0;
        fg.transform = CGAffineTransformMakeScale(1.35, 1.35);
        fg.layer.shadowColor = UIColor.whiteColor.CGColor;
        fg.layer.shadowRadius = 10.0;
        fg.layer.shadowOpacity = 1.0;
        fg.layer.shadowOffset = CGSizeZero;
        Class filterCls = NSClassFromString(@"CAFilter");
        id fgBright = filterCls ? ((id (*)(Class, SEL, NSString *))objc_msgSend)(
            filterCls, NSSelectorFromString(@"filterWithType:"), @"colorBrightness") : nil;
        if (fgBright) {
            @try { [fgBright setValue:@(0.48) forKey:@"inputAmount"]; } @catch (...) {}
            fg.layer.filters = @[fgBright];
        }
        backdrop.alpha = 0.0;
    } completion:nil];
}

%new
- (void)ass_handleTouchMovedToPoint:(CGPoint)pt {
    if (!ASSIsHeld(self) || [self isFullMenuVisible]) return;

    NSValue *startVal = objc_getAssociatedObject(self, kAssStartPointKey);
    CGPoint startPt = startVal ? [startVal CGPointValue] : pt;

    CGFloat dx = pt.x - startPt.x;
    CGFloat dy = pt.y - startPt.y;
    CGFloat dist = sqrt(dx * dx + dy * dy);

    CGFloat stretchX = 1.0;
    CGFloat stretchY = 1.0;
    CGFloat shiftX = 0;
    CGFloat shiftY = 0;

    if (dist > 0.001) {
        CGFloat maxEffect = 40.0;
        CGFloat effectDist = MIN(dist * 0.40, maxEffect);

        CGFloat effectX = (dx / dist) * effectDist;
        CGFloat effectY = (dy / dist) * effectDist;

        stretchX = 1.0 + (fabs(effectX) * 0.0035);
        stretchY = 1.0 + (fabs(effectY) * 0.0070);

        shiftX = effectX * 0.45;
        shiftY = effectY * 0.45;
    }

    [[self ass_glassView] updateShapeWithScale:1.35 stretchX:stretchX stretchY:stretchY shiftX:shiftX shiftY:shiftY];
    [[self ass_vibranceView] updateShapeWithScale:1.35 stretchX:stretchX stretchY:stretchY shiftX:shiftX shiftY:shiftY];
    [self ass_nubbitForeground].transform = CGAffineTransformConcat(CGAffineTransformMakeScale(1.35 * stretchX, 1.35 * stretchY), CGAffineTransformMakeTranslation(shiftX, shiftY));
}

%new
- (void)ass_handleTouchEnded {
    if (!ASSIsHeld(self)) return;
    ASSSetHeld(self, NO);

    ASSHeldGlassView *glass = [self ass_glassView];
    LGVibranceView *vibe = [self ass_vibranceView];
    UIImageView *fg = [self ass_nubbitForeground];
    UIVisualEffectView *backdrop = [self ass_backdropView];

    [UIView animateWithDuration:0.65 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:0.1 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        [glass updateShapeWithScale:1.0 stretchX:1.0 stretchY:1.0 shiftX:0 shiftY:0];
        [vibe updateShapeWithScale:1.0 stretchX:1.0 stretchY:1.0 shiftX:0 shiftY:0];
        glass.alpha = vibe.alpha = 0.0;
        glass.exposureGlowView.alpha = 0.0;
        fg.alpha = 1.0;
        ASSResetForeground(fg);
        backdrop.alpha = 0.30;
    } completion:^(BOOL finished) {
        if (finished) {
            if (glass.alpha == 0.0) glass.hidden = YES;
            if (vibe.alpha == 0.0) vibe.hidden = YES;
        }
    }];
}

%end

@interface HNDDisplayManager : NSObject
- (HNDRocker *)rocker;
@end

%hook HNDDisplayManager

- (void)showMenu:(BOOL)arg1 {
    sTransitionSpeedMultiplier = 2.0f;
    %orig(arg1);
    sTransitionSpeedMultiplier = 1.0f;
}

- (void)showCircleMenu:(BOOL)arg1 {
    sTransitionSpeedMultiplier = 2.0f;
    %orig(arg1);
    sTransitionSpeedMultiplier = 1.0f;
}

- (void)setNubbitMoving:(BOOL)moving {
    %orig(moving);
    HNDRocker *rocker = sCurrentActiveRocker;
    if (moving) [rocker ass_handleTouchDownAtPoint:ASSCenter(rocker)];
    else [rocker ass_handleTouchEnded];
}

- (void)_repositionNubbitAfterLift:(CGPoint)point {
    %orig(point);
    [sCurrentActiveRocker ass_handleTouchEnded];
}

%end

@interface HNDRockerButton : UIView
@end

%hook HNDRockerButton

- (void)setHighlighted:(BOOL)highlighted {
    %orig(highlighted);
    HNDRocker *rocker = sCurrentActiveRocker;
    if (![rocker isFullMenuVisible]) return;
    if (highlighted) {
        UIVisualEffectView *backdrop = [rocker ass_backdropView];
        if (backdrop) [[rocker ass_menuGlowView] handleTouchDownAtPoint:
            [self convertPoint:ASSCenter(self) toView:backdrop.contentView]];
    } else {
        [rocker ass_playMenuBounceAnimation];
        [[rocker ass_menuGlowView] handleTouchEnded];
    }
}

- (void)performPress:(BOOL)sender {
    %orig(sender);
    [sCurrentActiveRocker ass_playMenuBounceAnimation];
}

%end

%end

%ctor {
    if (strcmp(NSProcessInfo.processInfo.processName.UTF8String, "assistivetouchd") != 0) return;

    LGObserveDarwin(CFSTR("dylv.liquidassprefs/RestartAssistiveTouch"), ^{ exit(0); });
    if (!lgHostEnabled(@"AssistiveTouch")) return;

    %init(LGAssistiveTouchHooks);

    LGObserveDarwin(LGPrefsChangedNotification, ^{
        LGInvalidateGlassPreferenceCache();
        if (lgHostEnabled(@"AssistiveTouch")) return;
        ASSHeldGlassView *glass = [sCurrentActiveRocker ass_glassView];
        glass.hidden = YES;
        glass.alpha = 0.0;
    });
}
