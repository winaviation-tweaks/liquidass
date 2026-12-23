#import <UIKit/UIKit.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGFadeColor.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <float.h>
#import <string.h>
#import "../LiquidAssPrefs/LGPrefs.h"
#import "../Shared/LGSharedDefs.h"

static void *kLGSettingsSwitchOverlayKey = &kLGSettingsSwitchOverlayKey;
static void *kLGBarButtonStackContentKey = &kLGBarButtonStackContentKey;
static void *kLGSettingsSliderOverlayKey = &kLGSettingsSliderOverlayKey;
static void *kLGSettingsSliderVisualHostKey = &kLGSettingsSliderVisualHostKey;
static void *kLGSettingsBarButtonGlassKey = &kLGSettingsBarButtonGlassKey;
static void *kLGSettingsBarButtonStackGlassKey = &kLGSettingsBarButtonStackGlassKey;
static void *kLGSettingsBarButtonGroupsKey = &kLGSettingsBarButtonGroupsKey;
static void *kLGSafariBarButtonGeometryLogKey = &kLGSafariBarButtonGeometryLogKey;
static void *kLGSettingsBarBackgroundStateKey =
    &kLGSettingsBarBackgroundStateKey;
static void *kLGNavigationBackgroundAncestorKey = &kLGNavigationBackgroundAncestorKey;
static void *kLGNavigationFadeRefreshPendingKey = &kLGNavigationFadeRefreshPendingKey;
static void *kLGNavigationTopFadeKey = &kLGNavigationTopFadeKey;
static void *kLGNavigationSeparatorHiddenKey = &kLGNavigationSeparatorHiddenKey;
static void *kLGNavigationUndoRedoKey = &kLGNavigationUndoRedoKey;

static void *kLGBarButtonGroupingDisabledKey = &kLGBarButtonGroupingDisabledKey;

static const CGFloat kLGBarButtonGlassSpacing = 8.0;

// 26Files and 26Safari dlsym this, dont remove
void LGSetBarButtonGroupingEnabled(UIView *view, BOOL enabled) {
    if (!view) return;
    objc_setAssociatedObject(view, kLGBarButtonGroupingDisabledKey,
                             enabled ? nil : @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (UIView *node = view; node; node = node.superview) [node setNeedsLayout];
}
static BOOL gLGSettingsControlsEnabled = NO;
static BOOL gLGTextButtonsEnabled = NO;
static BOOL gLGNavigationTopFadeEnabled = NO;
typedef struct { CGFloat compact, large, largeSearch; } LGNavigationBarHeights;
static BOOL gLGSwitchControlsEnabled = NO;
static BOOL gLGSliderControlsEnabled = NO;
static BOOL gLGSegmentControlsEnabled = NO;

static BOOL LGProcessIsExcluded(NSString *key) {
    id list = LGGlassPreferenceValue(key) ?: LGGlassPreferenceValue(@"GlobalControls.Exclusions");
    return LGProcessMatchesExclusionList(list ?: @"NewTerm\nFilza\nTikTok\nDiscord\ncom.spotify.client");
}

static void LGRefreshGlobalControlEnablement(void) {
    gLGSettingsControlsEnabled = lgHostEnabled(@"SettingsControls");
    BOOL allowed = gLGSettingsControlsEnabled && !LGProcessIsExcluded(@"GlobalControls.Exclusions");
    BOOL navigationAllowed = LG_globalEnabled() && !LGProcessIsExcluded(@"NavigationBar.Exclusions");
    id topFade = LGGlassPreferenceValue(@"NavigationBar.TopFade.Enabled");
    gLGNavigationTopFadeEnabled = navigationAllowed &&
        (![topFade respondsToSelector:@selector(boolValue)] || [topFade boolValue]);
    gLGTextButtonsEnabled = navigationAllowed && lgHostEnabled(@"PrefsButton");
    gLGSwitchControlsEnabled = allowed && lgHostEnabled(@"PrefsSwitch");
    gLGSliderControlsEnabled = allowed && lgHostEnabled(@"PrefsSlider");
    gLGSegmentControlsEnabled = allowed && lgHostEnabled(@"PrefsSegment");
}

static const CGFloat kLGNavigationTopFadeBlurRadius = 2.15; // 2.0 measured 1.88pt
static const CGFloat kLGNavigationTopFadeClearAlpha = 0.60;
static const CGFloat kLGNavigationTopFadeLightDarkenAlpha = 0.25;
static const CGFloat kLGNavigationTopFadeTaper = 54.8;     // below the bar
static const CGFloat kLGNavigationTopFadeRampTail = 64.8;  // ramp center to the bottom of the view
static const CGFloat kLGNavigationTopFadeSigma = 18.0;
static const CGFloat kLGBottomFadeSigma = 24.0;
static const CGFloat kLGBottomFadeLead = 74.8;
static const NSUInteger kLGNavigationTopFadeStops = 33;

static CGFloat LGNavigationTopFadeAlpha(CGFloat y, CGFloat height, BOOL bottom) {
    if (bottom) return 0.5 * erfc((kLGBottomFadeLead - y) / (kLGBottomFadeSigma * M_SQRT2));
    return 0.5 * erfc((y - (height - kLGNavigationTopFadeRampTail)) / (kLGNavigationTopFadeSigma * M_SQRT2));
}

static UIColor *LGNavigationTopFadeTint(void) {
    return ((UIColor *(*)(Class, SEL))objc_msgSend)(UIColor.class, NSSelectorFromString(@"groupTableViewBackgroundColor"));
}

@interface LGNavigationTopFadeView : UIView
@property (nonatomic, strong) UIColor *lg_tintColor;
@property (nonatomic, weak) UIView *lg_bar;
@property (nonatomic) BOOL lg_bottom;
@property (nonatomic, copy) UIColor *(^lg_tintProvider)(void);
- (void)lg_lumaChanged:(double)luma;
- (void)lg_applyState;
@end

@interface LGNavigationTopFadeLumaObserver : NSObject
@property (nonatomic, weak) LGNavigationTopFadeView *fade;
@end
@implementation LGNavigationTopFadeLumaObserver
- (void)backdropLayer:(CALayer *)layer didChangeLuma:(double)luma {
    dispatch_async(dispatch_get_main_queue(), ^{ [self.fade lg_lumaChanged:luma]; });
}
- (id<CAAction>)actionForLayer:(CALayer *)layer forKey:(NSString *)key {
    return (id)[NSNull null];
}
@end


@implementation LGNavigationTopFadeView {
    LGBlurView *_blur;
    CAGradientLayer *_mask;
    CAGradientLayer *_tint;     // background replay
    CAGradientLayer *_darken;
    CALayer *_luma;
    LGNavigationTopFadeLumaObserver *_lumaObserver;
    CGFloat _rampHeight;
    BOOL _flipped;
    BOOL _overrodeBar;
    UIColor *_rampColor;
}
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.userInteractionEnabled = NO;
    _blur = [[LGBlurView alloc] initWithFrame:self.bounds blurRadius:kLGNavigationTopFadeBlurRadius];
    [self addSubview:_blur];
    _blur.layer.mask = _mask = [CAGradientLayer layer];
    _tint = [CAGradientLayer layer];
    _tint.opacity = kLGNavigationTopFadeDeepAlpha;
    [self.layer addSublayer:_tint];
    _darken = [CAGradientLayer layer];
    _darken.opacity = 0.0;
    [self.layer addSublayer:_darken];
    Class backdrop = NSClassFromString(@"CABackdropLayer");
    if ([backdrop instancesRespondToSelector:NSSelectorFromString(@"setTracksLuma:")]) {
        _luma = [backdrop layer];
        [_luma setValue:@0.0625 forKey:@"scale"];
        [_luma setValue:@YES forKey:@"tracksLuma"];
        [_luma setValue:@YES forKey:@"captureOnly"];
        _lumaObserver = [LGNavigationTopFadeLumaObserver new];
        _lumaObserver.fade = self;
        _luma.delegate = (id)_lumaObserver;
        [self.layer insertSublayer:_luma atIndex:0];
    }
    return self;
}
- (BOOL)lg_isLight {
    return !LGTraitsAreDark((self.window ?: self.superview).traitCollection);
}
- (void)lg_lumaChanged:(double)luma {
    if (self.lg_tintProvider) self.lg_tintColor = self.lg_tintProvider();
    BOOL light = [self lg_isLight];
    BOOL flipped = light ? (_flipped ? luma < 0.9 : luma < 0.7) : (_flipped ? luma > 0.1 : luma > 0.3);
    if (flipped == _flipped) return;
    _flipped = flipped;
    [self lg_applyState];
}
- (void)lg_applyState {
    BOOL light = [self lg_isLight];
    UIColor *color = self.lg_tintColor ?: LGNavigationTopFadeTint();
    color = [color resolvedColorWithTraitCollection:(self.window ?: self).traitCollection];
    if (![color isEqual:_rampColor]) {
        _rampColor = color;
        [self lg_updateRamp];
    }
    float opacity = light ? (_flipped ? 0.0 : kLGNavigationTopFadeDeepAlpha)
                          : (_flipped ? kLGNavigationTopFadeClearAlpha : kLGNavigationTopFadeDeepAlpha);
    float darken = light && _flipped ? kLGNavigationTopFadeLightDarkenAlpha : 0.0;
    if (_tint.opacity != opacity || _darken.opacity != darken) {
        [CATransaction begin];
        [CATransaction setAnimationDuration:0.3];
        _tint.opacity = opacity;
        _darken.opacity = darken;
        [CATransaction commit];
    }
    UIView *bar = self.lg_bar;
    BOOL darkItems = light && _flipped && self.alpha > 0.01 && !self.lg_bottom;
    if (darkItems == _overrodeBar ||
        (darkItems && bar.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified)) return;
    _overrodeBar = darkItems;
    [UIView transitionWithView:bar duration:0.3 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
        bar.overrideUserInterfaceStyle = darkItems ? UIUserInterfaceStyleDark : UIUserInterfaceStyleUnspecified;
    } completion:nil];
}
- (void)lg_updateRamp {
    CGFloat height = CGRectGetHeight(self.bounds);
    _rampHeight = height;
    UIColor *color = _rampColor ?: UIColor.clearColor;
    NSMutableArray *maskColors = [NSMutableArray array];
    NSMutableArray *tintColors = [NSMutableArray array];
    NSMutableArray *darkenColors = [NSMutableArray array];
    for (NSUInteger index = 0; index < kLGNavigationTopFadeStops; index++) {
        CGFloat alpha = LGNavigationTopFadeAlpha(height * index / (CGFloat)(kLGNavigationTopFadeStops - 1), height,
                                                 self.lg_bottom);
        [maskColors addObject:(__bridge id)[UIColor.blackColor
            colorWithAlphaComponent:fmin(fmax(alpha * 1.25 - 0.25, 0.0), 1.0)].CGColor];
        [tintColors addObject:(__bridge id)[color colorWithAlphaComponent:alpha].CGColor];
        [darkenColors addObject:(__bridge id)[UIColor.blackColor colorWithAlphaComponent:alpha].CGColor];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _mask.colors = maskColors;
    _tint.colors = tintColors;
    _darken.colors = darkenColors;
    [CATransaction commit];
}
- (void)setLg_bottom:(BOOL)bottom {
    _lg_bottom = bottom;
    _blur.hidden = bottom;
    _rampHeight = 0.0;
    [self setNeedsLayout];
}
- (void)setLg_tintColor:(UIColor *)color {
    if (color == _lg_tintColor || [color isEqual:_lg_tintColor]) return;
    _lg_tintColor = color;
    [self lg_applyState];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self lg_applyState];
}
- (void)willMoveToSuperview:(UIView *)superview {
    if (!superview && _overrodeBar) {
        _overrodeBar = NO;
        self.lg_bar.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
    }
    [super willMoveToSuperview:superview];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _blur.frame = self.bounds;
    _mask.frame = self.bounds;
    _tint.frame = self.bounds;
    _darken.frame = self.bounds;
    _luma.frame = self.bounds;
    if (fabs(_rampHeight - CGRectGetHeight(self.bounds)) > 0.5) [self lg_updateRamp];
}
@end

static UINavigationBar *LGNavigationBarInTree(UIView *root, UIView *skip) {
    for (UIView *subview in root.subviews) {
        if (subview == skip) continue;
        if ([subview isKindOfClass:UINavigationBar.class]) return (UINavigationBar *)subview;
        UINavigationBar *found = LGNavigationBarInTree(subview, skip);
        if (found) return found;
    }
    return nil;
}

static UINavigationBar *LGNavigationBarForWrapper(UIView *wrapper) {
    UIView *child = wrapper;
    for (UIView *node = wrapper; node; child = node, node = node.superview) {
        UINavigationBar *found = LGNavigationBarInTree(node, child);
        if (found && found.window == wrapper.window) return found;
    }
    return nil;
}

static UIView *LGNavigationBarDirectBackground(UINavigationBar *bar) {
    Class backgroundClass = NSClassFromString(@"_UIBarBackground");
    for (UIView *subview in bar.subviews)
        if (backgroundClass && [subview isKindOfClass:backgroundClass]) return subview;
    return nil;
}

static UINavigationBar *LGNavigationBarOwner(UIView *view) {
    return LGAncestorOfClass(view, UINavigationBar.class);
}

static UIView *LGSafariUnifiedBarButtonHost(UIView *view) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobilesafari"])
        return nil;
    for (UIView *ancestor = view; ancestor; ancestor = ancestor.superview)
        if ([NSStringFromClass(ancestor.class) isEqualToString:@"SFUnifiedBarButtonView"])
            return ancestor;
    return nil;
}

static BOOL LGSafariUnifiedBarButtonContainer(UIView *view) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobilesafari"])
        return NO;
    for (UIView *subview in view.subviews)
        if ([NSStringFromClass(subview.class) isEqualToString:@"SFUnifiedBarButtonView"])
            return YES;
    return NO;
}

static UIView *LGNavigationSidebarHost(UINavigationBar *bar) {
    return [objc_getAssociatedObject(bar, NSSelectorFromString(@"lg_sidebarContentHost")) anyObject];
}

static UIView *LGNavigationTopFadeForBar(UINavigationBar *bar) {
    UIView *fade = objc_getAssociatedObject(bar, kLGNavigationTopFadeKey);
    if (fade.superview) return fade;
    Class fadeClass = NSClassFromString(@"LGNavigationTopFadeView");
    for (UIView *subview in bar.subviews)
        if (fadeClass && [subview isKindOfClass:fadeClass]) return subview;
    return nil;
}

static BOOL LGNavigationBarBackgroundIsAtTop(UIView *background) {
    UIWindow *window = background.window;
    if (!window) return NO;
    CGRect frame = [background convertRect:background.bounds toView:window];
    CGFloat top = CGRectGetMinY(window.bounds);
    return CGRectGetMinY(frame) <= top + 1.0 && CGRectGetMaxY(frame) > top;
}

static BOOL gLGHasNavigationBackgroundAncestors = NO;
static void LGMarkNavigationBackgroundAncestors(UIView *background) {
    gLGHasNavigationBackgroundAncestors = YES;
    for (UIView *view = background; view; view = view.superview)
        objc_setAssociatedObject(view, kLGNavigationBackgroundAncestorKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static NSArray<UIView *> *LGNavigationBarAnchoredBackgrounds(UINavigationBar *bar) {
    Class backgroundClass = NSClassFromString(@"_UIBarBackground");
    UIWindow *window = bar.window;
    if (!backgroundClass || !window) return @[];
    UIView *topBackground = LGNavigationBarDirectBackground(bar);
    if (topBackground && LGNavigationSidebarHost(bar)) return @[topBackground];
    if (!topBackground || !LGNavigationBarBackgroundIsAtTop(topBackground)) return @[];
    NSMutableArray<UIView *> *backgrounds = [NSMutableArray array];
    LGFindDescendant(window, ^BOOL(UIView *view) {
        if ([view isKindOfClass:backgroundClass] && (LGNavigationBarOwner(view) ?: bar) == bar) {
            [backgrounds addObject:view];
            LGMarkNavigationBackgroundAncestors(view);
        }
        return NO;
    });
    NSMutableArray<UIView *> *anchored = [NSMutableArray arrayWithObject:topBackground];
    CGRect frame = [topBackground convertRect:topBackground.bounds toView:window];
    BOOL changed = YES;
    while (changed) {
        changed = NO;
        for (UIView *background in backgrounds) {
            if ([anchored containsObject:background]) continue;
            CGRect candidate = [background convertRect:background.bounds toView:window];
            BOOL overlapsHorizontally = CGRectGetMinX(candidate) < CGRectGetMaxX(frame) &&
                                        CGRectGetMaxX(candidate) > CGRectGetMinX(frame);
            BOOL touchesVertically = CGRectGetMinY(candidate) <= CGRectGetMaxY(frame) + 1.0 &&
                                     CGRectGetMaxY(candidate) >= CGRectGetMinY(frame) - 1.0;
            if (!overlapsHorizontally || !touchesVertically) continue;
            [anchored addObject:background];
            frame = CGRectUnion(frame, candidate);
            changed = YES;
        }
    }
    return anchored;
}

static CGRect LGNavigationBarTopBackgroundFrame(UINavigationBar *bar) {
    CGRect frame = CGRectNull;
    for (UIView *background in LGNavigationBarAnchoredBackgrounds(bar))
        frame = CGRectUnion(frame, [background convertRect:background.bounds toView:bar.window]);
    return frame;
}

static BOOL LGNavigationBarHasVisibleLargeTitle(UINavigationBar *bar) {
    if (LGNavigationSidebarHost(bar)) {
        NSNumber *expanded = objc_getAssociatedObject(bar,
            NSSelectorFromString(@"lg_sidebarVirtualLargeTitleExpanded"));
        return expanded ? expanded.boolValue : YES;
    }
    Class titleClass = NSClassFromString(@"_UINavigationBarLargeTitleView");
    UIView *title = LGFindDescendant(bar, ^BOOL(UIView *view) { return [view isKindOfClass:titleClass]; });
    if (!title.window || title.hidden || title.alpha <= 0.01) return NO;
    CGRect visible = CGRectIntersection([title convertRect:title.bounds toView:title.window], title.window.bounds);
    return CGRectGetHeight(visible) > 1.0;
}

static void LGPositionNavigationTopFade(UINavigationBar *bar, UIView *fade) {
    UIView *sidebar = LGNavigationSidebarHost(bar);
    if (sidebar) {
        if (fade.superview != sidebar) [sidebar addSubview:fade];
        [sidebar bringSubviewToFront:fade];
        return;
    }
    UIView *background = LGNavigationBarDirectBackground(bar);
    if (!background || !fade) return;
    NSUInteger fadeIndex = [bar.subviews indexOfObjectIdenticalTo:fade];
    NSUInteger backgroundIndex = [bar.subviews indexOfObjectIdenticalTo:background];
    if (fade.superview != bar || fadeIndex != backgroundIndex + 1)
        [bar insertSubview:fade aboveSubview:background];
}

static void LGRevealNavigationTopFade(UIView *fade) {
    if (!fade || fade.alpha >= 0.999) return;
    [UIView animateWithDuration:0.2 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionCurveEaseOut
                     animations:^{ fade.alpha = 1.0; }
                     completion:nil];
}

static UIColor *LGNavigationContentBackgroundColor(UINavigationBar *bar) {
    return LGContentBackgroundColor([bar.delegate isKindOfClass:UINavigationController.class]
        ? ((UINavigationController *)bar.delegate).topViewController : nil,
        [bar convertRect:bar.bounds toView:nil]);
}

static const void *kLGTabBarBottomFadeKey = &kLGTabBarBottomFadeKey;
void LGUpdateTabBarBottomFade(UITabBar *bar, CGRect pill, BOOL enabled) {
    LGNavigationTopFadeView *fade = objc_getAssociatedObject(bar, kLGTabBarBottomFadeKey);
    UIView *host = bar.superview;
    if (!enabled || !host || CGRectIsEmpty(pill)) {
        [fade removeFromSuperview];
        objc_setAssociatedObject(bar, kLGTabBarBottomFadeKey, nil, OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    if (!fade) {
        fade = [[LGNavigationTopFadeView alloc] initWithFrame:CGRectZero];
        fade.lg_bottom = YES;
        objc_setAssociatedObject(bar, kLGTabBarBottomFadeKey, fade, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (fade.superview != host || [host.subviews indexOfObjectIdenticalTo:fade] + 1 !=
                                  [host.subviews indexOfObjectIdenticalTo:bar])
        [host insertSubview:fade belowSubview:bar];
    CGFloat edge = CGRectGetMinY([bar convertRect:pill toView:host]) + 10.0;
    CGFloat top = edge - kLGBottomFadeLead;
    CGRect frame = CGRectMake(CGRectGetMinX(host.bounds), top, CGRectGetWidth(host.bounds),
                              MAX(CGRectGetMaxY(host.bounds), CGRectGetMaxY(bar.frame)) - top);
    if (!CGRectEqualToRect(fade.frame, frame)) fade.frame = frame;
    fade.hidden = bar.hidden || bar.alpha < 0.01;
    fade.lg_bar = bar;
    __weak UITabBar *weakBar = bar;
    __weak LGNavigationTopFadeView *weakFade = fade;
    fade.lg_tintProvider = ^UIColor *{
        UITabBar *strongBar = weakBar;
        LGNavigationTopFadeView *strongFade = weakFade;
        UIViewController *selected = [strongBar.delegate isKindOfClass:UITabBarController.class]
            ? ((UITabBarController *)strongBar.delegate).selectedViewController : nil;
        return LGContentBackgroundColor(selected, [strongFade convertRect:strongFade.bounds toView:nil]);
    };
    fade.lg_tintColor = fade.lg_tintProvider();
    [fade lg_applyState];
}

static UIView *LGEnsureNavigationTopFadeForBar(UINavigationBar *bar, BOOL animated) {
    CGRect frame = LGNavigationBarTopBackgroundFrame(bar);
    if (CGRectIsNull(frame)) return nil;
    UIWindow *window = bar.window;
    UIView *fade = LGNavigationTopFadeForBar(bar);
    UIView *sidebar = LGNavigationSidebarHost(bar);
    UIView *host = sidebar ?: bar;
    BOOL animateFrame = animated && fade.superview == host;
    if (!fade) {
        fade = [[LGNavigationTopFadeView alloc] initWithFrame:CGRectZero];
        fade.alpha = 0.0;
        fade.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                UIViewAutoresizingFlexibleBottomMargin;
    }
    frame.size.height += kLGNavigationTopFadeTaper;
    if (!sidebar && bar.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad &&
        [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"]) {
        frame.origin.x = CGRectGetMinX(window.bounds);
        frame.size.width = CGRectGetWidth(window.bounds);
    }
    CGRect targetFrame = [host convertRect:frame fromView:window];
    if (sidebar) {
        targetFrame = CGRectMake(0.0, 0.0, CGRectGetWidth(sidebar.bounds),
                                MAX(0.0, CGRectGetMaxY(targetFrame)));
    }
    if (animateFrame && !CGRectEqualToRect(fade.frame, targetFrame)) {
        [UIView animateWithDuration:0.2 delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState |
                                    UIViewAnimationOptionCurveEaseInOut
                         animations:^{ fade.frame = targetFrame; }
                         completion:nil];
    } else {
        fade.frame = targetFrame;
    }
    LGPositionNavigationTopFade(bar, fade);
    if ([fade isKindOfClass:LGNavigationTopFadeView.class]) {
        ((LGNavigationTopFadeView *)fade).lg_bar = bar;
        ((LGNavigationTopFadeView *)fade).lg_tintColor = LGNavigationContentBackgroundColor(bar);
        [(LGNavigationTopFadeView *)fade lg_applyState];
    }
    objc_setAssociatedObject(bar, kLGNavigationTopFadeKey, fade, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return fade;
}


static void LGUpdateNavigationTopFadeForBar(UINavigationBar *bar, BOOL animated);

static void LGScheduleNavigationFadeRefresh(UIWindow *window) {
    if (!window || [objc_getAssociatedObject(window, kLGNavigationFadeRefreshPendingKey) boolValue])
        return;
    objc_setAssociatedObject(window, kLGNavigationFadeRefreshPendingKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    dispatch_async(dispatch_get_main_queue(), ^{
        objc_setAssociatedObject(window, kLGNavigationFadeRefreshPendingKey, nil,
                                 OBJC_ASSOCIATION_ASSIGN);
        LGFindDescendant(window, ^BOOL(UIView *view) {
            if ([view isKindOfClass:UINavigationBar.class])
                LGUpdateNavigationTopFadeForBar((UINavigationBar *)view, YES);
            return NO;
        });
    });
}

static void LGHideNavigationBarBackground(UINavigationBar *bar) {
    Class backgroundClass = NSClassFromString(@"_UIBarBackground");
    NSArray<UIView *> *anchored = LGNavigationBarAnchoredBackgrounds(bar);
    BOOL shouldHide = gLGNavigationTopFadeEnabled && anchored.count == 1 &&
                      (LGNavigationSidebarHost(bar) || !LGNavigationBarHasVisibleLargeTitle(bar));
    LGFindDescendant(bar.window, ^BOOL(UIView *view) {
        if (![view isKindOfClass:backgroundClass] || (LGNavigationBarOwner(view) ?: bar) != bar) return NO;
        NSDictionary *original = objc_getAssociatedObject(view, kLGSettingsBarBackgroundStateKey);
        if (shouldHide && [anchored containsObject:view]) {
            if (!original)
                objc_setAssociatedObject(view, kLGSettingsBarBackgroundStateKey,
                    [view dictionaryWithValuesForKeys:@[@"hidden", @"alpha", @"userInteractionEnabled"]],
                    OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            view.hidden = YES;
            view.alpha = 0.0;
            view.userInteractionEnabled = NO;
        } else if (original) {
            [view setValuesForKeysWithDictionary:original];
            objc_setAssociatedObject(view, kLGSettingsBarBackgroundStateKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
        return NO;
    });
}

static void LGUpdateNavigationTopFadeForBar(UINavigationBar *bar, BOOL animated) {
    for (UIView *view in bar.subviews) {
        NSNumber *original = objc_getAssociatedObject(view, kLGNavigationSeparatorHiddenKey);
        BOOL separator = (view.class == UIView.class || [view isKindOfClass:UIImageView.class]) &&
            CGRectGetHeight(view.bounds) > 0.0 && CGRectGetHeight(view.bounds) <= 1.0 &&
            CGRectGetWidth(view.bounds) >= CGRectGetWidth(bar.bounds) * 0.9 &&
            fabs(CGRectGetMaxY(view.frame) - CGRectGetHeight(bar.bounds)) <= 1.0;
        if (gLGNavigationTopFadeEnabled && separator) {
            if (!original)
                objc_setAssociatedObject(view, kLGNavigationSeparatorHiddenKey, @(view.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            view.hidden = YES;
        } else if (original) {
            view.hidden = original.boolValue;
            objc_setAssociatedObject(view, kLGNavigationSeparatorHiddenKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
    }
    if (!gLGNavigationTopFadeEnabled || LGNavigationBarAnchoredBackgrounds(bar).count != 1) {
        [LGNavigationTopFadeForBar(bar) removeFromSuperview];
    } else {
        UIView *fade = LGEnsureNavigationTopFadeForBar(bar, animated);
        if (LGNavigationBarHasVisibleLargeTitle(bar))
            fade.alpha = 0.0;
        else
            LGRevealNavigationTopFade(fade);
    }
    LGHideNavigationBarBackground(bar);
}


static void LGRemoveSettingsSwitchOverlay(UISwitch *owner) {
    UIView *overlay = objc_getAssociatedObject(owner, kLGSettingsSwitchOverlayKey);
    if (!overlay) return;
    [overlay removeFromSuperview];
    objc_setAssociatedObject(owner, kLGSettingsSwitchOverlayKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
    for (UIView *subview in owner.subviews) subview.alpha = 1.0;
}

static BOOL LGViewTreeHasSpeechRateEndpoints(UIView *root);

static void LGSetNativeSliderTreeSuppressed(UIView *view, BOOL preserve) {
    view.hidden = NO;
    view.userInteractionEnabled = NO;
    view.alpha = preserve ? 1.0 : 0.0;
    for (UIView *subview in view.subviews)
        LGSetNativeSliderTreeSuppressed(subview, preserve || [subview isKindOfClass:UILabel.class]);
}

static void LGSetNativeSliderSuppressed(UISlider *owner, UIView *overlay, BOOL suppressed) {
    UIView *root = objc_getAssociatedObject(owner, kLGSettingsSliderVisualHostKey) ?: owner;
    for (UIView *subview in root.subviews)
        if (subview != overlay)
            LGSetNativeSliderTreeSuppressed(subview, !suppressed || [subview isKindOfClass:UILabel.class]);
}

static CGRect LGSettingsSliderOverlayFrame(UISlider *owner, UIView *container) {
    UIView *host = objc_getAssociatedObject(owner, kLGSettingsSliderVisualHostKey);
    CGRect contentFrame = CGRectNull;
    CGRect labelFrame = CGRectNull;
    for (UIView *subview in host.subviews) {
        if (CGRectIsEmpty(subview.bounds)) continue;
        CGRect frame = [subview convertRect:subview.bounds toView:container];
        if ([subview isKindOfClass:UILabel.class]) labelFrame = CGRectUnion(labelFrame, frame);
        else contentFrame = CGRectUnion(contentFrame, frame);
    }
    if (CGRectIsEmpty(contentFrame)) contentFrame = [owner convertRect:owner.bounds toView:container];
    if (!CGRectIsNull(labelFrame)) {
        if (CGRectGetMinX(labelFrame) > CGRectGetMinX(contentFrame)) {
            CGFloat maximumX = CGRectGetMinX(labelFrame) - 6.0;
            if (maximumX > CGRectGetMinX(contentFrame))
                contentFrame.size.width = maximumX - CGRectGetMinX(contentFrame);
        } else if (CGRectGetMaxX(labelFrame) < CGRectGetMaxX(contentFrame)) {
            CGFloat minimumX = CGRectGetMaxX(labelFrame) + 6.0;
            if (minimumX < CGRectGetMaxX(contentFrame)) {
                CGFloat rightX = CGRectGetMaxX(contentFrame);
                contentFrame.origin.x = minimumX;
                contentFrame.size.width = rightX - minimumX;
            }
        }
    }
    return contentFrame;
}

static void LGInstallSettingsSwitch(UISwitch *owner) {
    if (!gLGSwitchControlsEnabled) {
        LGRemoveSettingsSwitchOverlay(owner);
        return;
    }
    if (!owner.window ||
        [owner isKindOfClass:LGPrefsLiquidSwitch.class] ||
        LGViewIsInLiquidAssPrefs(owner) ||
        LGViewIsCarPlay(owner)) return;

    LGPrefsLiquidSwitch *overlay =
        objc_getAssociatedObject(owner, kLGSettingsSwitchOverlayKey);
    if (!overlay) {
        overlay = [[LGPrefsLiquidSwitch alloc] initWithFrame:owner.bounds];
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                   UIViewAutoresizingFlexibleHeight;
        __weak UISwitch *weakOwner = owner;
        LGAddControlHandler(overlay, UIControlEventValueChanged, ^(UIControl *action) {
            UISwitch *strongOwner = weakOwner;
            LGPrefsLiquidSwitch *sender = (LGPrefsLiquidSwitch *)action;
            if (!strongOwner) return;
            [strongOwner setOn:sender.isOn animated:NO];
            [strongOwner sendActionsForControlEvents:UIControlEventValueChanged];
        });
        objc_setAssociatedObject(owner, kLGSettingsSwitchOverlayKey, overlay,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [owner addSubview:overlay];
    }

    owner.clipsToBounds = NO;
    owner.layer.masksToBounds = NO;
    overlay.frame = CGRectMake(-8.0, 0.0,
                               CGRectGetWidth(owner.bounds) + 8.0,
                               CGRectGetHeight(owner.bounds));
    if (overlay.isOn != owner.isOn) [overlay setOn:owner.isOn animated:NO];
    overlay.enabled = owner.enabled;
    for (UIView *subview in owner.subviews)
        if (subview != overlay) subview.alpha = 0.0;
    [owner bringSubviewToFront:overlay];
}

static BOOL LGSliderUsesStockArtwork(UISlider *slider) {
    static Class resizableImageClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        resizableImageClass = NSClassFromString(@"_UIResizableImage");
    });
    if (!resizableImageClass) return YES;
    UIImage *images[] = { slider.currentThumbImage,
                          slider.currentMinimumTrackImage,
                          slider.currentMaximumTrackImage };
    for (size_t i = 0; i < sizeof(images) / sizeof(images[0]); i++) {
        if (images[i] && ![images[i] isKindOfClass:resizableImageClass]) return NO;
    }
    UIColor *tints[] = { slider.thumbTintColor,
                         slider.minimumTrackTintColor,
                         slider.maximumTrackTintColor };
    for (size_t i = 0; i < sizeof(tints) / sizeof(tints[0]); i++) {
        if (tints[i] && CGColorGetAlpha(tints[i].CGColor) < 0.01) return NO;
    }
    return YES;
}

static void LGRemoveSettingsSliderOverlay(UISlider *owner) {
    UIView *overlay = objc_getAssociatedObject(owner, kLGSettingsSliderOverlayKey);
    if (!overlay) return;
    objc_setAssociatedObject(owner, kLGSettingsSliderOverlayKey, nil, OBJC_ASSOCIATION_ASSIGN);
    [overlay removeFromSuperview];
    LGSetNativeSliderSuppressed(owner, overlay, NO);
}

static const CGFloat kLGSegmentInset = 2.0;
static const void *kLGSegmentStateKey = &kLGSegmentStateKey;


static NSArray<UIView *> *LGSegmentViews(UISegmentedControl *control) {
    NSMutableArray *views = [NSMutableArray array];
    for (UIView *view in control.subviews)
        if ([NSStringFromClass(view.class) isEqualToString:@"UISegment"]) [views addObject:view];
    BOOL rtl = LGViewIsRTL(control);
    [views sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        CGFloat delta = CGRectGetMidX(a.frame) - CGRectGetMidX(b.frame);
        if (rtl) delta = -delta;
        return delta < 0 ? NSOrderedAscending : delta > 0 ? NSOrderedDescending : NSOrderedSame;
    }];
    return views;
}

static CGRect LGSegmentPillFrame(UISegmentedControl *control, UIView *segment) {
    CGRect frame = segment.frame;
    frame.origin.y = CGRectGetMinY(control.bounds);
    frame.size.height = CGRectGetHeight(control.bounds);
    return CGRectInset(frame, kLGSegmentInset, kLGSegmentInset);
}

@interface LGSegmentState : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UISegmentedControl *control;
@property (nonatomic, strong) UIView *background;
@property (nonatomic, strong) UIView *pill;
@property (nonatomic, strong) LGSelectionLensView *lens;
@property (nonatomic, strong) UILongPressGestureRecognizer *gesture;
@property (nonatomic, strong) NSMapTable<UIView *, NSNumber *> *stockHidden;
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic) CGFloat originalRadius;
@property (nonatomic, copy) NSString *originalCurve;
@property (nonatomic) BOOL originalClipping;
@property (nonatomic) BOOL updating;
@property (nonatomic) BOOL sampling;
@property (nonatomic) BOOL animatingRelease;
@property (nonatomic) NSUInteger generation;
@property (nonatomic) BOOL pressed;
@property (nonatomic) BOOL dragged;
@property (nonatomic) BOOL stationaryHold;
@property (nonatomic) CGFloat holdAmount;
@property (nonatomic) CGFloat releaseHoldAmount;
@property (nonatomic) CGFloat touchOffset;
@property (nonatomic) CGFloat startX;
@property (nonatomic) CGFloat lastX;
@property (nonatomic) CGFloat velocity;
@property (nonatomic) CFTimeInterval lastTime;
@property (nonatomic) CFTimeInterval frameTime;
@property (nonatomic) CFTimeInterval pressTime;
@property (nonatomic) CFTimeInterval collapseTime;
@property (nonatomic) CFTimeInterval releaseTime;
@property (nonatomic) CGFloat travel;
@property (nonatomic) CGSize restingSize;
@property (nonatomic) CGFloat centerVelocity;
@property (nonatomic) CGFloat widthVelocity, heightVelocity;
@property (nonatomic) CGFloat deformation, deformationVelocity;
@property (nonatomic) CGFloat shapeX, shapeY;
@property (nonatomic) CGFloat collapseDistance;
@property (nonatomic) CGFloat nudgeTarget, nudge;
@property (nonatomic) CGAffineTransform originalTransform;
@property (nonatomic) LGLiquidRenderedState rendered;
@property (nonatomic) LGLiquidRenderedState target;
- (void)update;
- (void)draw;
- (void)stop;
- (CGFloat)advanceToTime:(CFTimeInterval)now;
@end

@implementation LGSegmentState
- (void)stop {
    self.generation++;
    self.animatingRelease = NO;
    for (UIView *view in @[self.pill, self.lens, self.lens.zoomView]) {
        [view.layer removeAnimationForKey:@"lg.segmentRelease.transform"];
        [view.layer removeAnimationForKey:@"lg.segmentRelease.opacity"];
    }
    [self.control.layer removeAnimationForKey:@"lg.segmentRelease.transform"];
    [self.displayLink invalidate];
    self.displayLink = nil;
    self.control.transform = self.originalTransform;
    self.control.clipsToBounds = self.originalClipping;
}
- (void)start {
    if (self.displayLink) return;
    self.frameTime = CACurrentMediaTime();
    self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (CGRect)pillFrame {
    UISegmentedControl *control = self.control;
    CGRect frame = CGRectMake(self.rendered.centerX - self.rendered.width * 0.5,
        CGRectGetMidY(control.bounds) - self.rendered.height * 0.5,
        self.rendered.width, self.rendered.height);
    CGFloat deformation = self.deformation;
    frame.size.width *= (1 + deformation) * self.shapeX;
    frame.size.height *= (1 - deformation) * self.shapeY;
    frame.origin.x = self.rendered.centerX - frame.size.width * 0.5 -
        deformation * MAX(self.rendered.width - 16.0, 1.0) * (deformation >= 0 ? 0.25 : 0.18);
    frame.origin.y = CGRectGetMidY(control.bounds) - frame.size.height * 0.5;
    return frame;
}
- (void)draw {
    UISegmentedControl *control = self.control;
    CGRect frame = [self pillFrame];
    if (!isfinite(frame.origin.x) || !isfinite(frame.origin.y) ||
        !isfinite(frame.size.width) || !isfinite(frame.size.height) || CGRectIsEmpty(frame)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.pill.frame = frame;
    self.pill.layer.cornerRadius = CGRectGetHeight(frame) * 0.5;
    CGSize capture = CGSizeMake(CGRectGetWidth(frame) / 0.75, CGRectGetHeight(frame) / 0.48);
    CGPoint centre = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    UIWindow *window = control.window;
    if (window) {
        CGPoint inWindow = [control convertPoint:centre toView:window];
        CGFloat half = capture.width * 0.5;
        CGFloat lo = half, hi = CGRectGetWidth(window.bounds) - half;
        if (lo <= hi) {
            CGFloat clamped = MAX(lo, MIN(hi, inWindow.x));
            if (clamped != inWindow.x && isfinite(inWindow.x) && isfinite(inWindow.y)) {
                CGFloat localX = [control convertPoint:CGPointMake(clamped, inWindow.y) fromView:window].x;
                if (isfinite(localX)) centre.x = localX;
            }
        }
    }
    self.lens.bounds = (CGRect){CGPointZero, capture};
    self.lens.center = centre;
    self.lens.layer.cornerRadius = MIN(capture.width, capture.height) * 0.5;
    self.lens.clipsToBounds = NO;
    CGRect shape = [control convertRect:frame toView:self.lens];
    self.lens.lgShapeRect = shape;
    self.lens.lgShapeCornerRadius = CGRectGetHeight(frame) * 0.5;
    [self.lens syncZoom];
    [CATransaction commit];
    if (!self.sampling) {
        CGFloat zoomScale = MIN(1.0, MAX(0.1, CGRectGetHeight(control.bounds) / 49.0));
        LGLensRectWrite(LGLensRectSlotPrefsSegmentZoom, YES, 0, 0, zoomScale, 0);
        LGLensRectWrite(LGLensRectSlotPrefsSegment, YES,
            shape.origin.x / capture.width,  shape.origin.y / capture.height,
            shape.size.width / capture.width, shape.size.height / capture.height);
    }
}

- (void)tick:(CADisplayLink *)link {
    if (!self.control.window) { [self stop]; return; }
    [self advanceToTime:CACurrentMediaTime()];
}
- (CGFloat)advanceToTime:(CFTimeInterval)now {
    CGFloat dt = MIN(now - self.frameTime, 1.0 / 30.0);
    BOOL tapMotion = !self.dragged;
    BOOL active = self.pressed || (tapMotion && now < self.collapseTime);
    LGLiquidRenderedState next = self.rendered;
    next.centerX = LGLiquidSpringStep(self.rendered.centerX, self.target.centerX,
        &_centerVelocity, self.dragged ? 0.16 : 0.38, self.dragged ? 0.85 : 0.87, dt);
    CGFloat response = tapMotion && active ? 0.55 : 0.20;
    CGFloat damping = tapMotion || !active ? 1.0 : 0.8;
    next.width = LGLiquidSpringStep(self.rendered.width, self.target.width, &_widthVelocity, response, damping, dt);
    next.height = LGLiquidSpringStep(self.rendered.height, self.target.height, &_heightVelocity, response, damping, dt);
    if (now - self.lastTime > 0.025) self.velocity *= exp(-dt / 0.045);
    CGFloat velocity = active && self.dragged ? self.velocity : MAX(fabs(self.centerVelocity), fabs(self.velocity));
    CGFloat deformationTarget = MIN(MAX(velocity / 4700.0, -0.22), 0.16);
    self.deformation = LGLiquidSpringStep(self.deformation, deformationTarget,
        &_deformationVelocity, 0.32, 0.40, dt);
    self.deformation = MIN(MAX(self.deformation, -0.24), 0.17);
    CGFloat elapsed = now - self.pressTime;
    CGFloat phase = !self.pressed && now >= self.collapseTime
        ? 0.28 + now - self.collapseTime : MIN(elapsed, 0.28);
    CGFloat shape[4];
    LGLiquidTapShape(phase, MIN(fabs(self.travel) / MAX(self.restingSize.width * 3.6, 1), 1), shape);
    if (!self.dragged) {
        next.width = self.restingSize.width + 16.0 * shape[2];
        next.height = self.restingSize.height + 16.0 * shape[2];
        self.widthVelocity = self.heightVelocity = 0;
        self.deformation = self.deformationVelocity = 0;
    }
    self.shapeX = tapMotion ? shape[self.travel >= 0 ? 0 : 1] : 1;
    self.shapeY = tapMotion ? shape[self.travel >= 0 ? 1 : 0] : 1;
    if (self.stationaryHold && !self.dragged) {
        self.holdAmount = self.pressed
            ? LGLiquidBoundsProgress(elapsed, 0.1833)
            : self.releaseHoldAmount * (1.0 - LGLiquidBoundsProgress(now - self.releaseTime, 1.0 / 60.0));
        next.width = self.restingSize.width + 16.0 * self.holdAmount;
        next.height = self.restingSize.height + 16.0 * self.holdAmount;
        self.shapeX = self.shapeY = 1.0;
        self.deformation = self.deformationVelocity = 0;
        self.widthVelocity = self.heightVelocity = 0;
    }
    if (UIAccessibilityIsReduceMotionEnabled()) {
        next = self.target;
        self.deformation = 0;
        self.shapeX = self.shapeY = 1;
    }
    self.rendered = next;
    CGFloat remaining = hypot(next.width - self.target.width, next.height - self.target.height);
    CGFloat progress = self.collapseDistance > 0.001 ? 1 - remaining / self.collapseDistance : 1;
    progress = MIN(MAX(progress, 0), 1);
    CGFloat highlightAlpha = tapMotion ? shape[3] : (active ? 0 : progress * progress * (3 - 2 * progress));
    if (self.stationaryHold && !self.dragged) highlightAlpha = 1.0 - self.holdAmount;
    if (UIAccessibilityIsReduceMotionEnabled()) highlightAlpha = 1;
    if (!self.sampling) {
        self.pill.alpha = highlightAlpha;
        self.lens.alpha = 1 - highlightAlpha;
    }
    self.frameTime = now;
    CGFloat blend = 1 - exp(-dt / 0.06);
    self.nudge += (self.nudgeTarget - self.nudge) * blend;
    if (!self.sampling && !UIAccessibilityIsReduceMotionEnabled())
        self.control.transform = CGAffineTransformTranslate(self.originalTransform, self.nudge, 0);
    if (!self.sampling) [self draw];
    BOOL settled = (!tapMotion || (self.stationaryHold ? self.holdAmount <= 0.001 : phase >= 0.95) || UIAccessibilityIsReduceMotionEnabled()) &&
        fabs(next.centerX - self.target.centerX) < 0.75 &&
        fabs(next.width - self.target.width) < 0.75 && fabs(next.height - self.target.height) < 0.75 &&
        (UIAccessibilityIsReduceMotionEnabled() ||
         (fabs(self.centerVelocity) < 2 && fabs(self.widthVelocity) < 2 && fabs(self.heightVelocity) < 2 &&
          fabs(self.deformation) < 0.001 && fabs(self.deformationVelocity) < 0.02)) &&
        fabs(self.nudge) < 0.05;
    if (!self.sampling && !self.pressed && (settled || now - MAX(self.releaseTime, self.collapseTime) > 0.8)) {
        self.rendered = self.target;
        self.shapeX = self.shapeY = 1;
        self.deformation = 0;
        [self draw];
        [self stop];
        self.lens.alpha = 0;
        self.lens.hidden = YES;
        self.pill.alpha = 1;
        self.control.clipsToBounds = self.originalClipping;
    }
    return highlightAlpha;
}
- (void)animateRelease {
    if (UIAccessibilityIsReduceMotionEnabled()) { [self start]; return; }
    [self.displayLink invalidate];
    self.displayLink = nil;
    self.animatingRelease = YES;
    self.sampling = YES;
    NSUInteger generation = ++self.generation;
    NSMutableArray *frames = [NSMutableArray array];
    NSMutableArray *opacities = [NSMutableArray array];
    NSMutableArray *nudges = [NSMutableArray array];
    CFTimeInterval now = CACurrentMediaTime();
    self.frameTime = now;
    for (NSUInteger i = 0; i <= 120; i++) {
        CGFloat alpha = i ? [self advanceToTime:now + i / 120.0] : self.pill.alpha;
        [frames addObject:[NSValue valueWithCGRect:[self pillFrame]]];
        [opacities addObject:@(i == 120 ? 1 : alpha)];
        CGAffineTransform nudge = CGAffineTransformTranslate(self.originalTransform, self.nudge, 0);
        [nudges addObject:[NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(i == 120 ? self.originalTransform : nudge)]];
    }
    self.sampling = NO;
    self.rendered = self.target;
    self.shapeX = self.shapeY = 1;
    self.deformation = 0;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self draw];
    CGRect final = self.pill.frame;
    NSMutableArray *transforms = [NSMutableArray array];
    NSMutableArray *lensTransforms = [NSMutableArray array];
    NSMutableArray *inverse = [NSMutableArray array];
    for (NSUInteger i = 0; i < frames.count; i++) {
        CGRect frame = [frames[i] CGRectValue];
        CGAffineTransform motion = CGAffineTransformMakeTranslation(CGRectGetMidX(frame) - CGRectGetMidX(final), 0);
        motion = CGAffineTransformScale(motion, CGRectGetWidth(frame) / CGRectGetWidth(final), CGRectGetHeight(frame) / CGRectGetHeight(final));
        [transforms addObject:[NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(i == 120 ? CGAffineTransformIdentity : motion)]];
        motion.tx += (1.0 - motion.a) * (CGRectGetMidX(final) - self.lens.center.x);
        motion.ty += (1.0 - motion.d) * (CGRectGetMidY(final) - self.lens.center.y);
        [lensTransforms addObject:[NSValue valueWithCATransform3D:CATransform3DMakeAffineTransform(i == 120 ? CGAffineTransformIdentity : motion)]];
        [inverse addObject:@(1 - [opacities[i] doubleValue])];
    }
    [CATransaction setCompletionBlock:^{
        if (generation != self.generation) return;
        [self stop];
        self.lens.hidden = YES;
        [self update];
    }];
    for (UIView *view in @[self.pill, self.lens, self.lens.zoomView, self.control]) {
        CAKeyframeAnimation *motion = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
        motion.values = view == self.control ? nudges : view == self.pill ? transforms : lensTransforms;
        motion.duration = 1;
        view.layer.transform = view == self.control ? CATransform3DMakeAffineTransform(self.originalTransform) : CATransform3DIdentity;
        [view.layer addAnimation:motion forKey:@"lg.segmentRelease.transform"];
        if (view == self.control) continue;
        CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        fade.values = view == self.pill ? opacities : inverse;
        fade.duration = 1;
        view.layer.opacity = view == self.pill ? 1 : 0;
        [view.layer addAnimation:fade forKey:@"lg.segmentRelease.opacity"];
    }
    [CATransaction commit];
    [CATransaction flush];
}
- (void)update {
    UISegmentedControl *control = self.control;
    if (self.updating || !control.window || CGRectIsEmpty(control.bounds)) return;
    self.updating = YES;
    NSArray<UIView *> *segments = LGSegmentViews(control);
    for (UIView *view in control.subviews) {
        if (![view isKindOfClass:UIImageView.class] || [segments containsObject:view]) continue;
        if (![self.stockHidden objectForKey:view]) [self.stockHidden setObject:@(view.hidden) forKey:view];
        view.hidden = YES;
    }
    control.layer.cornerRadius = CGRectGetHeight(control.bounds) * 0.5;
    control.layer.cornerCurve = kCACornerCurveContinuous;
    control.clipsToBounds = (self.pressed || !self.lens.hidden) ? NO : self.originalClipping;
    self.background.clipsToBounds = YES;
    self.background.frame = control.bounds;
    self.background.layer.cornerRadius = control.layer.cornerRadius;
    self.background.backgroundColor = UIColor.tertiarySystemFillColor;
    self.pill.backgroundColor = control.selectedSegmentTintColor ?:
        (control.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? UIColor.tertiaryLabelColor : UIColor.whiteColor);
    [control insertSubview:self.background atIndex:0];
    [control insertSubview:self.pill aboveSubview:self.background];
    [control insertSubview:self.lens aboveSubview:self.pill];
    [self.lens syncZoom];
    for (UIView *segment in segments) [control bringSubviewToFront:segment];
    [self.lens moveToFront];
    BOOL selected = control.selectedSegmentIndex >= 0 && control.selectedSegmentIndex < (NSInteger)segments.count;
    if (!self.pressed && !self.displayLink && !self.animatingRelease) {
        self.pill.hidden = !selected;
        if (selected) {
            CGRect frame = LGSegmentPillFrame(control, segments[control.selectedSegmentIndex]);
            self.rendered = self.target = LGLiquidRenderedStateMake(CGRectGetMidX(frame), frame.size);
            [self draw];
        }
    }
    self.updating = NO;
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (!self.control.enabled || !gLGSegmentControlsEnabled ||
        !LGSegmentViews(self.control).count) return NO;
    CGPoint point = [recognizer locationInView:self.control];
    return CGRectContainsPoint(CGRectInset(self.control.bounds, -1.0, -1.0), point);
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    CGPoint point = [touch locationInView:self.control];
    return CGRectContainsPoint(CGRectInset(self.control.bounds, -1.0, -1.0), point);
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other { return YES; }
- (void)handle:(UILongPressGestureRecognizer *)gesture {
    UISegmentedControl *control = self.control;
    NSArray<UIView *> *segments = LGSegmentViews(control);
    if (!segments.count) return;
    CGPoint point = [gesture locationInView:control];
    NSInteger nearest = NSNotFound;
    CGFloat distance = CGFLOAT_MAX;
    for (NSUInteger i = 0; i < segments.count; i++) {
        if (![control isEnabledForSegmentAtIndex:i]) continue;
        CGFloat candidate = fabs(CGRectGetMidX(segments[i].frame) - point.x);
        if (candidate < distance) { nearest = i; distance = candidate; }
    }
    if (gesture.state == UIGestureRecognizerStateBegan && nearest != NSNotFound) {
        [self stop];
        self.pressed = YES;
        self.dragged = NO;
        self.stationaryHold = nearest == control.selectedSegmentIndex;
        self.holdAmount = self.releaseHoldAmount = 0;
        self.startX = self.lastX = point.x;
        self.lastTime = CACurrentMediaTime();
        self.pressTime = self.lastTime;
        self.collapseTime = self.pressTime + 0.28;
        self.centerVelocity = 0;
        self.widthVelocity = self.heightVelocity = 0;
        self.deformation = self.deformationVelocity = 0;
        self.nudge = self.nudgeTarget = 0;
        self.velocity = 0;
        CGRect frame = LGSegmentPillFrame(control, segments[nearest]);
        self.touchOffset = point.x - CGRectGetMidX(frame);
        self.target = LGLiquidRenderedStateMake(CGRectGetMidX(frame), frame.size);
        self.restingSize = frame.size;
        self.travel = self.target.centerX - self.rendered.centerX;
        self.target = LGLiquidRenderedStateMake(self.target.centerX, CGSizeMake(frame.size.width + 16, frame.size.height + 16));
        if (self.pill.hidden) self.rendered = self.target;
        self.lens.hidden = NO;
        self.pill.hidden = NO;
        [self.lens.layer removeAllAnimations];
        [self.pill.layer removeAllAnimations];
        control.clipsToBounds = NO;
        [self start];
    } else if (gesture.state == UIGestureRecognizerStateChanged && self.pressed && nearest != NSNotFound) {
        self.dragged |= fabs(point.x - self.startX) > 4.0;
        if (!self.dragged) return;
        CFTimeInterval now = CACurrentMediaTime();
        CGFloat dt = MAX(now - self.lastTime, 0.001);
        CGFloat rawVelocity = (point.x - self.lastX) / dt;
        self.velocity += (MIN(MAX(rawVelocity, -3000), 3000) - self.velocity) * (1 - exp(-dt / 0.03));
        self.lastX = point.x; self.lastTime = now;
        CGRect frame = LGSegmentPillFrame(control, segments[nearest]);
        CGFloat first = CGRectGetMidX(segments.firstObject.frame);
        CGFloat last = CGRectGetMidX(segments.lastObject.frame);
        CGFloat center = MIN(MAX(point.x - self.touchOffset, MIN(first, last) - 6), MAX(first, last) + 6);
        CGFloat overshoot = point.x - self.touchOffset - center;
        self.nudgeTarget = 8 * overshoot / (100 + fabs(overshoot));
        self.target = LGLiquidRenderedStateMake(center, CGSizeMake(frame.size.width + 16, frame.size.height + 16));
    } else if (self.pressed && (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled || gesture.state == UIGestureRecognizerStateFailed)) {
        BOOL commit = gesture.state == UIGestureRecognizerStateEnded && nearest != NSNotFound;
        self.pressed = NO;
        self.releaseHoldAmount = self.holdAmount;
        self.releaseTime = CACurrentMediaTime();
        self.nudgeTarget = 0;
        self.collapseTime = MAX(self.collapseTime, CACurrentMediaTime());
        BOOL changed = commit && (control.momentary || control.selectedSegmentIndex != nearest);
        if (changed) control.selectedSegmentIndex = nearest;
        NSInteger index = control.selectedSegmentIndex;
        if (index >= 0 && index < (NSInteger)segments.count) {
            CGRect frame = LGSegmentPillFrame(control, segments[index]);
            self.target = LGLiquidRenderedStateMake(CGRectGetMidX(frame), frame.size);
            self.restingSize = frame.size;
            self.collapseDistance = hypot(self.rendered.width - frame.size.width, self.rendered.height - frame.size.height);
        }
        if (control.momentary) {
            control.selectedSegmentIndex = UISegmentedControlNoSegment;
            self.pill.hidden = YES;
        }
        [self animateRelease];
        if (changed) [control sendActionsForControlEvents:UIControlEventValueChanged];
    }
}
@end

static void LGInstallSettingsSegment(UISegmentedControl *control) {
    LGSegmentState *state = objc_getAssociatedObject(control, kLGSegmentStateKey);
    if (!gLGSegmentControlsEnabled || !control.window) {
        if (!state) return;
        [state stop];
        [control removeGestureRecognizer:state.gesture];
        for (UIView *view in state.stockHidden) view.hidden = [[state.stockHidden objectForKey:view] boolValue];
        [state.lens removeFromSuperview]; [state.pill removeFromSuperview]; [state.background removeFromSuperview];
        control.layer.cornerRadius = state.originalRadius;
        control.layer.cornerCurve = state.originalCurve;
        control.clipsToBounds = state.originalClipping;
        objc_setAssociatedObject(control, kLGSegmentStateKey, nil, OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    if (LGViewIsCarPlay(control) || CGRectIsEmpty(control.bounds)) return;
    if (!state) {
        state = [LGSegmentState new];
        state.control = control;
        state.originalRadius = control.layer.cornerRadius;
        state.originalCurve = control.layer.cornerCurve;
        state.originalClipping = control.clipsToBounds;
        state.originalTransform = control.transform;
        state.shapeX = state.shapeY = 1;
        state.stockHidden = [NSMapTable weakToStrongObjectsMapTable];
        state.background = [UIView new]; state.pill = [UIView new];
        state.background.userInteractionEnabled = state.pill.userInteractionEnabled = NO;
        state.background.layer.cornerCurve = state.pill.layer.cornerCurve = kCACornerCurveContinuous;
        state.lens = [[LGSelectionLensView alloc] initWithFrame:CGRectZero groupName:nil
            filterType:LGFilterTypeForHostPrefix(@"PrefsSegment")];
        state.lens.hidden = YES; state.lens.alpha = 0;
        state.lens.lgSpecularEnabledOverride = @YES;
        lgTrackGlass(state.lens, @"PrefsSegment", nil);
        lgTrackGlass(state.lens.zoomView, @"PrefsSegment", nil);
        state.gesture = [[UILongPressGestureRecognizer alloc] initWithTarget:state action:@selector(handle:)];
        state.gesture.minimumPressDuration = 0;
        state.gesture.cancelsTouchesInView = YES;
        state.gesture.delegate = state;
        [control addGestureRecognizer:state.gesture];
        objc_setAssociatedObject(control, kLGSegmentStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [state update];
}

@class LGSettingsBarButtonPhysicsView;

static id LGSliderSpecifier(UISlider *owner) {
    for (UIView *candidate = owner; candidate; candidate = candidate.superview) {
        @try {
            if ([candidate respondsToSelector:NSSelectorFromString(@"specifier")])
                return [candidate valueForKey:@"specifier"];
        } @catch (__unused NSException *exception) {}
    }
    return nil;
}

static BOOL LGSliderIsStock(UISlider *owner) {
    return object_getClass(owner) == UISlider.class || LGSliderSpecifier(owner);
}

static void LGInstallSettingsSlider(UISlider *owner) {
    if (!gLGSliderControlsEnabled) {
        LGRemoveSettingsSliderOverlay(owner);
        return;
    }
    if (!owner.window ||
        [owner isKindOfClass:LGPrefsLiquidSlider.class] ||
        LGViewIsInLiquidAssPrefs(owner) ||
        LGViewIsCarPlay(owner)) return;
    if (!LGSliderIsStock(owner) || !LGSliderUsesStockArtwork(owner)) {
        LGRemoveSettingsSliderOverlay(owner);
        return;
    }
    for (UIView *candidate = owner; candidate; candidate = candidate.superview) {
        if (LGViewTreeHasSpeechRateEndpoints(candidate)) return;
        if ([candidate isKindOfClass:UITableViewCell.class]) break;
    }

    LGPrefsLiquidSlider *overlay =
        objc_getAssociatedObject(owner, kLGSettingsSliderOverlayKey);
    if (!overlay) {
        overlay = [[LGPrefsLiquidSlider alloc] initWithFrame:CGRectZero];
        __weak UISlider *weakOwner = owner;
        LGAddControlHandler(overlay, UIControlEventValueChanged, ^(UIControl *action) {
            UISlider *strongOwner = weakOwner;
            LGPrefsLiquidSlider *sender = (LGPrefsLiquidSlider *)action;
            if (!strongOwner) return;
            [strongOwner setValue:sender.value animated:NO];
            [strongOwner sendActionsForControlEvents:UIControlEventValueChanged];
        });
        objc_setAssociatedObject(owner, kLGSettingsSliderOverlayKey, overlay,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *container = owner.superview ?: owner;
    if (overlay.superview != container) [container addSubview:overlay];
    CGRect overlayFrame = LGSettingsSliderOverlayFrame(owner, container);
    if (!CGRectEqualToRect(overlay.frame, overlayFrame)) overlay.frame = overlayFrame;
    if (fabsf(overlay.minimumValue - owner.minimumValue) > FLT_EPSILON)
        overlay.minimumValue = owner.minimumValue;
    if (fabsf(overlay.maximumValue - owner.maximumValue) > FLT_EPSILON)
        overlay.maximumValue = owner.maximumValue;
    if (overlay.enabled != owner.enabled) overlay.enabled = owner.enabled;

    id specifier = LGSliderSpecifier(owner);
    BOOL segmented = NO;
    NSInteger segmentCount = 0;
    if (specifier) {
        @try {
            segmented = [[specifier propertyForKey:@"isSegmented"] boolValue] ||
                        [[specifier propertyForKey:@"locksToSegment"] boolValue] ||
                        [[specifier propertyForKey:@"snapsToSegment"] boolValue];
            segmentCount = [[specifier propertyForKey:@"segmentCount"] integerValue];
        } @catch (__unused NSException *exception) {}
    }
    float range = owner.maximumValue - owner.minimumValue;
    float roundedRange = roundf(range);
    if (segmented && segmentCount <= 0 &&
        fabsf(range - roundedRange) <= 0.001f &&
        roundedRange >= 1.0f && roundedRange <= 24.0f)
        segmentCount = (NSInteger)roundedRange;
    objc_setAssociatedObject(overlay, kLGPrefsSliderSegmentedKey, @(segmented),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(overlay, kLGPrefsSliderSegmentCountKey,
                             @(segmentCount), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIColor *minimumTint = segmented ? UIColor.clearColor :
        (owner.minimumTrackTintColor ?: owner.tintColor ?: UIColor.systemBlueColor);
    UIColor *maximumTint = segmented ? UIColor.clearColor : owner.maximumTrackTintColor;
    if (![overlay.minimumTrackTintColor isEqual:minimumTint])
        overlay.minimumTrackTintColor = minimumTint;
    if ((overlay.maximumTrackTintColor || maximumTint) &&
        ![overlay.maximumTrackTintColor isEqual:maximumTint])
        overlay.maximumTrackTintColor = maximumTint;

    CGRect track = [owner trackRectForBounds:owner.bounds];
    NSNumber *(^thumbCenter)(float) = ^NSNumber *(float value) {
        CGRect thumb = [owner thumbRectForBounds:owner.bounds trackRect:track value:value];
        return @([owner convertPoint:CGPointMake(CGRectGetMidX(thumb), CGRectGetMidY(thumb)) toView:overlay].x);
    };
    objc_setAssociatedObject(overlay, kLGPrefsSliderEndpointCentersKey,
                             @[thumbCenter(owner.minimumValue), thumbCenter(owner.maximumValue)],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSMutableArray *centers = segmented && segmentCount > 0 ? [NSMutableArray array] : nil;
    for (NSInteger index = 0; centers && index <= segmentCount; index++)
        [centers addObject:thumbCenter(owner.minimumValue + ((float)index / (float)segmentCount) * range)];
    objc_setAssociatedObject(overlay, kLGPrefsSliderSegmentCentersKey, centers, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (fabsf(overlay.value - owner.value) > FLT_EPSILON)
        [overlay setValue:owner.value animated:NO];
    LGSetNativeSliderSuppressed(owner, overlay, YES);
    [container bringSubviewToFront:overlay];
}

static LGSettingsBarButtonPhysicsView *LGAttachedBarButtonGlass(UIView *view) {
    return objc_getAssociatedObject(view, kLGSettingsBarButtonGlassKey) ?:
        objc_getAssociatedObject(view, kLGSettingsBarButtonStackGlassKey);
}

static UIView *LGVisibleBarButtonGlass(UIView *view) {
    UIView *glass = (UIView *)LGAttachedBarButtonGlass(view);
    return glass.superview && !glass.hidden ? glass : nil;
}

// frame without the transform
static CGRect LGUntransformedFrame(UIView *view) {
    CGSize size = view.bounds.size;
    return CGRectMake(view.center.x - size.width * 0.5, view.center.y - size.height * 0.5, size.width, size.height);
}

static UIColor *LGNavigationButtonColor(UIView *view) {
    for (UIView *parent = view; parent; parent = parent.superview)
        if ([parent isKindOfClass:UIControl.class] && !((UIControl *)parent).enabled)
            return UIColor.tertiaryLabelColor;
    return UIColor.labelColor;
}

static NSAttributedString *LGNavigationLabelText(NSAttributedString *text, UIView *view);

static void LGColorSettingsBarButtonLabels(UIView *view) {
    UIColor *color = LGNavigationButtonColor(view);
    if ([view isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)view;
        if (![button.tintColor isEqual:color]) button.tintColor = color;
        for (NSNumber *state in @[@(UIControlStateNormal), @(UIControlStateHighlighted)])
            if (![[button titleColorForState:state.unsignedIntegerValue] isEqual:color])
                [button setTitleColor:color forState:state.unsignedIntegerValue];
    }
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        if (![label.textColor isEqual:color]) label.textColor = color;
        if (label.attributedText.length) {
            NSAttributedString *text = LGNavigationLabelText(label.attributedText, view);
            if (![label.attributedText isEqualToAttributedString:text]) label.attributedText = text;
        }
    }
    if ([view isKindOfClass:UIImageView.class]) {
        UIImageView *iv = (UIImageView *)view;
        if (iv.image.renderingMode != UIImageRenderingModeAlwaysOriginal && ![iv.tintColor isEqual:color])
            iv.tintColor = color;
    }
    for (UIView *subview in view.subviews)
        LGColorSettingsBarButtonLabels(subview);
}

static BOOL LGBarButtonContainsText(UIView *view) {
    if ([view isKindOfClass:LGButtonView.class]) return NO;
    if ([view isKindOfClass:UIButton.class] &&
        (((UIButton *)view).currentTitle.length || ((UIButton *)view).currentAttributedTitle.length)) return YES;
    if ([view isKindOfClass:UILabel.class] &&
        (((UILabel *)view).text.length || ((UILabel *)view).attributedText.length)) return YES;
    for (UIView *subview in view.subviews)
        if (LGBarButtonContainsText(subview)) return YES;
    return NO;
}

static BOOL LGIsBarButtonWrapper(UIView *view);

static BOOL LGBarButtonHasOwnBackground(UIView *view) {
    if (LGIsBarButtonWrapper(view)) {
        for (UIView *child in view.subviews)
            if ([child isKindOfClass:UIButton.class] && LGBarButtonHasOwnBackground(child)) return YES;
        return NO;
    }
    if (view.backgroundColor && CGColorGetAlpha(view.backgroundColor.CGColor) > 0.01) return YES;
    if ([view isKindOfClass:UIButton.class]) return ((UIButton *)view).currentBackgroundImage != nil;
    for (UIView *child in view.subviews)
        if ([child isKindOfClass:UIImageView.class] && !child.hidden && ((UIImageView *)child).image &&
            CGRectGetWidth(child.bounds) >= 24.0 && CGRectGetHeight(child.bounds) >= 24.0) return YES;
    return NO;
}

static BOOL LGIsBarButtonWrapper(UIView *view) {
    Class adaptor = NSClassFromString(@"_UITAMICAdaptorView");
    Class selectable = NSClassFromString(@"VKSelectableBarButtonContainerView");
    return (adaptor && [view isKindOfClass:adaptor]) ||
           (selectable && [view isKindOfClass:selectable]);
}

@interface LGSettingsBarButtonPhysicsView : LGButtonView
@property (nonatomic, weak) UIView *nativeButton;
@property (nonatomic, strong) NSHashTable<UIView *> *nativeMembers;
@property (nonatomic, assign) CGPoint nativeContentOffset;
@property (nonatomic, assign) BOOL iconOnly;
@property (nonatomic, assign) BOOL membershipChanged;
@property (nonatomic, strong) NSMapTable<UIView *, NSNumber *> *nativeBackContents;
@end

static void LGUnclipBarButtonAncestors(UIView *view);

// scales around the glass center, not the view's
static CGAffineTransform LGTransformAroundOffset(CGAffineTransform transform, CGPoint offset) {
    transform.tx += offset.x * (transform.a - 1.0) + offset.y * transform.c;
    transform.ty += offset.x * transform.b + offset.y * (transform.d - 1.0);
    return transform;
}

@implementation LGSettingsBarButtonPhysicsView

- (void)unclipHierarchy {
    LGUnclipBarButtonAncestors(self);
}

- (void)lg_updateGlowAtPoint:(CGPoint)point
                      shiftX:(CGFloat)shiftX
                      shiftY:(CGFloat)shiftY
                       width:(CGFloat)width
                      height:(CGFloat)height {
    CGFloat deltaX = point.x - shiftX - CGRectGetMidX(self.bounds);
    CGFloat deltaY = point.y - shiftY - CGRectGetMidY(self.bounds);
    CGFloat radius = MAX(0.0, height * 0.5 - 2.0);
    CGFloat straightWidth = MAX(0.0, width * 0.5 - height * 0.5);
    deltaY = MAX(-radius, MIN(deltaY, radius));
    CGFloat capX = deltaX < -straightWidth ? deltaX + straightWidth
                 : deltaX > straightWidth ? deltaX - straightWidth : 0.0;
    if (capX != 0.0) {
        CGFloat distance = hypot(capX, deltaY);
        if (distance > radius && distance > 0.001) {
            deltaX = copysign(straightWidth, deltaX) + capX / distance * radius;
            deltaY = deltaY / distance * radius;
        }
    }
    CGPoint target = CGPointMake(width * 0.5 + deltaX, height * 0.5 + deltaY);
    CGPoint current = self.innerGlowView.glowPoint;
    [self.innerGlowView moveToPoint:CGPointMake(current.x + (target.x - current.x) * 0.20,
                                               current.y + (target.y - current.y) * 0.20)];
}

- (void)updateGlowPositionWithTouchPoint:(CGPoint)point
                                  shiftX:(CGFloat)shiftX
                                  shiftY:(CGFloat)shiftY {
    [self lg_updateGlowAtPoint:point shiftX:shiftX shiftY:shiftY
                         width:CGRectGetWidth(self.bounds) * 1.10
                        height:CGRectGetHeight(self.bounds) * 1.10];
}

- (void)lg_transformNativeContent:(CGAffineTransform)transform {
    if (self.nativeBackContents.count || (!self.nativeButton && !self.nativeMembers)) return;
    transform.tx += self.nativeContentOffset.x;
    transform.ty += self.nativeContentOffset.y;
    Class barButtonClass = NSClassFromString(@"_UIButtonBarButton");
    BOOL stackContent = self.nativeMembers != nil;
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithArray:
        stackContent ? self.nativeMembers.allObjects : self.nativeButton.subviews];
    while (views.count) {
        UIView *view = views.lastObject;
        [views removeLastObject];
        if ([view isKindOfClass:[LGSettingsBarButtonPhysicsView class]]) continue;
        if (stackContent &&
            ((barButtonClass && [view isKindOfClass:barButtonClass]) ||
             LGIsBarButtonWrapper(view) ||
             [view isKindOfClass:UIButton.class] ||
             LGSafariUnifiedBarButtonHost(view))) {
            view.transform = LGTransformAroundOffset(transform,
                CGPointMake(view.center.x + self.nativeContentOffset.x - self.center.x,
                            view.center.y + self.nativeContentOffset.y - self.center.y));
            continue;
        }
        if ([NSStringFromClass(view.class) isEqualToString:@"_UIModernBarButton"]) {
            CGAffineTransform contentTransform = transform;
            if (!self.iconOnly) {
                contentTransform = LGTransformAroundOffset(transform,
                    CGPointMake(view.center.x - self.center.x + self.nativeContentOffset.x, 0.0));
                contentTransform.ty += self.center.y - view.center.y - self.nativeContentOffset.y;
            }
            view.transform = contentTransform;
            continue;
        }
        if (self.iconOnly && LGIsBarButtonWrapper(self.nativeButton) &&
            [view isKindOfClass:UIButton.class]) {
            view.transform = transform;
            continue;
        }
        if ([view isKindOfClass:UILabel.class] || [view isKindOfClass:UIImageView.class])
            view.transform = transform;
        else
            [views addObjectsFromArray:view.subviews];
    }
}

- (void)updateShapeWithTransform:(CGAffineTransform)transform {
    transform.a = 1.0 + (transform.a - 1.0) * 0.85;
    transform.d = 1.0 + (transform.d - 1.0) * 0.85;
    [super updateShapeWithTransform:transform];
    [self lg_transformNativeContent:transform];
}

- (void)handleTouchMovedToPoint:(CGPoint)point {
    [super handleTouchMovedToPoint:point];
    CGAffineTransform transform = self.backgroundContainer.transform;
    if (!self.iconOnly)
        [self lg_updateGlowAtPoint:point shiftX:transform.tx shiftY:transform.ty
                             width:CGRectGetWidth(self.bounds) * transform.a
                            height:CGRectGetHeight(self.bounds) * transform.d];
}

@end

static BOOL LGBarButtonContainsVisibleImage(UIView *view) {
    if (view.hidden || view.alpha <= 0.01 || [view isKindOfClass:LGButtonView.class]) return NO;
    if ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image) return YES;
    for (UIView *child in view.subviews)
        if (LGBarButtonContainsVisibleImage(child)) return YES;
    return NO;
}

static CGRect LGBarButtonMarginFrame(UIView *view) {
    UINavigationBar *bar = LGNavigationBarOwner(view);
    if (bar) {
        CGRect margins = bar.layoutMarginsGuide.layoutFrame;
        UIViewController *controller = bar.window.rootViewController;
        if (controller) {
            NSDirectionalEdgeInsets minimum = controller.systemMinimumLayoutMargins;
            NSNumber *trailing = objc_getAssociatedObject(bar, NSSelectorFromString(@"lg_barButtonTrailingMargin"));
            if (trailing) minimum.trailing = trailing.doubleValue;
            BOOL rtl = bar.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
            CGRect safe = bar.safeAreaLayoutGuide.layoutFrame;
            CGFloat left = CGRectGetMinX(safe) + (rtl ? minimum.trailing : minimum.leading);
            CGFloat right = CGRectGetMaxX(safe) - (rtl ? minimum.leading : minimum.trailing);
            CGRect available = CGRectIntersection(margins, CGRectMake(left, CGRectGetMinY(margins),
                                                                       right - left, CGRectGetHeight(margins)));
            if (!CGRectIsEmpty(available)) margins = available;
        }
        return [bar convertRect:margins toView:view];
    }
    UIView *parent = view.superview;
    return parent ? [parent convertRect:CGRectInset(parent.bounds, 8.0, 0.0) toView:view]
                  : CGRectNull;
}

static CGFloat LGClampBarButtonGlassOrigin(UIView *button, CGFloat originX, CGFloat width) {
    Class buttonClass = NSClassFromString(@"_UIButtonBarButton");
    UIView *container = button.superview;
    if (container) {
        CGRect buttonFrame = LGUntransformedFrame(button);
        CGFloat minimumOrigin = -CGFLOAT_MAX;
        CGFloat maximumOrigin = CGFLOAT_MAX;
        for (UIView *sibling in container.subviews) {
            BOOL isSiblingButton = (buttonClass && [sibling isKindOfClass:buttonClass]) ||
                                   LGIsBarButtonWrapper(sibling);
            if (sibling == button || !isSiblingButton || sibling.hidden ||
                sibling.alpha <= 0.01) continue;
            CGRect siblingFrame = LGUntransformedFrame(sibling);
            if (CGRectIntersectsRect(buttonFrame, siblingFrame)) continue;
            UIView *siblingGlass = LGAttachedBarButtonGlass(sibling);
            CGRect neighborFrame = siblingGlass
                ? [siblingGlass convertRect:siblingGlass.bounds toView:container]
                : siblingFrame;
            if (CGRectGetMidX(siblingFrame) < CGRectGetMidX(buttonFrame)) {
                minimumOrigin = MAX(minimumOrigin,
                    CGRectGetMaxX(neighborFrame) + kLGBarButtonGlassSpacing - CGRectGetMinX(buttonFrame));
            } else {
                maximumOrigin = MIN(maximumOrigin,
                    CGRectGetMinX(neighborFrame) - kLGBarButtonGlassSpacing - width - CGRectGetMinX(buttonFrame));
            }
        }
        if (minimumOrigin <= maximumOrigin)
            originX = MAX(minimumOrigin, MIN(originX, maximumOrigin));
    }
    CGRect margins = LGBarButtonMarginFrame(button);
    if (!CGRectIsNull(margins) && width <= CGRectGetWidth(margins))
        originX = MAX(CGRectGetMinX(margins), MIN(originX, CGRectGetMaxX(margins) - width));
    return originX;
}

static CGFloat LGCompactBarGlassDrop(UIView *host, CGRect frame) {
    UIView *bar = LGNavigationBarOwner(host) ?: host;
    if (!host.window || CGRectGetHeight(bar.bounds) >= 44.0) return 0.0;
    return MAX(0.0, 6.0 - [host convertRect:frame toView:nil].origin.y);
}

static CGRect LGSettingsBarButtonGlassFrame(UIView *button, CGRect content, BOOL iconOnly) {
    CGRect bounds = button.bounds;
    BOOL backButton = LGFindDescendantNamed(button, @"_UIBackButtonMaskView") != nil;
    CGFloat width = 44.0, originX;
    if (!iconOnly) {
        width = MAX(width, CGRectGetWidth(content) +
            (!backButton && LGBarButtonContainsVisibleImage(button) ? 16.0 : 24.0));
        originX = round(CGRectGetMidX(content) - width * 0.5);
    } else if (backButton) {
        originX = button.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft
            ? CGRectGetMaxX(bounds) - width : CGRectGetMinX(bounds);
    } else {
        originX = round(CGRectGetMidX(bounds) - width * 0.5);
    }
    CGRect frame = CGRectMake(LGClampBarButtonGlassOrigin(button, originX, width),
                              round(CGRectGetMidY(bounds) - 22.0), width, 44.0);
    return CGRectOffset(frame, 0.0, LGCompactBarGlassDrop(button, frame));
}

static BOOL LGNavigationViewHasGlass(UIView *view, NSUInteger depth) {
    if (LGVisibleBarButtonGlass(view)) return YES;
    if (depth >= 8) return NO;
    for (UIView *child in view.subviews)
        if ([child isKindOfClass:LGButtonView.class] && child.window) return YES;
    for (UIView *child in view.subviews)
        if (LGNavigationViewHasGlass(child, depth + 1)) return YES;
    return NO;
}

static BOOL LGNavigationContentNeedsUnclipping(id view) {
    if (!gLGTextButtonsEnabled) return NO;
    static Class contentClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ contentClass = NSClassFromString(@"_UINavigationBarContentView"); });
    return contentClass && [view isKindOfClass:contentClass] &&
        LGNavigationViewHasGlass(view, 0);
}

static BOOL LGNavigationLabelHasGlass(UIView *label) {
    if (!gLGTextButtonsEnabled ||
        (!LGNavigationBarOwner(label) && !LGSafariUnifiedBarButtonHost(label))) return NO;
    for (UIView *parent = label; parent; parent = parent.superview)
        if (LGVisibleBarButtonGlass(parent)) return YES;
    return NO;
}

static NSAttributedString *LGNavigationLabelText(NSAttributedString *text, UIView *view) {
    if (!text.length) return text;
    NSMutableAttributedString *fixed = [text mutableCopy];
    [fixed addAttribute:NSForegroundColorAttributeName value:LGNavigationButtonColor(view)
                 range:NSMakeRange(0, fixed.length)];
    return fixed;
}

static CGRect LGNavigationGlassCaptureRect(UIView *root, UIView *view, CGRect rect, NSUInteger depth) {
    UIView *glass = LGVisibleBarButtonGlass(view);
    if ([glass isDescendantOfView:root])
        rect = CGRectUnion(rect, [glass convertRect:glass.bounds toView:root]);
    if (depth < 3)
        for (UIView *child in view.subviews)
            rect = LGNavigationGlassCaptureRect(root, child, rect, depth + 1);
    return rect;
}

static CGRect LGSettingsBarButtonContentFrame(UIView *button) {
    CGRect content = CGRectNull;
    if (LGSafariUnifiedBarButtonHost(button)) {
        NSMutableArray<UIView *> *views = [NSMutableArray arrayWithArray:button.subviews];
        while (views.count) {
            UIView *view = views.lastObject;
            [views removeLastObject];
            if (view.hidden) continue;
            if ([view isKindOfClass:UIImageView.class] && ((UIImageView *)view).image &&
                CGRectGetWidth(view.bounds) >= 4.0 && CGRectGetHeight(view.bounds) >= 4.0) {
                content = CGRectUnion(content, [view convertRect:view.bounds toView:button]);
            } else {
                [views addObjectsFromArray:view.subviews];
            }
        }
        if (!CGRectIsNull(content)) return content;
    }
    for (UIView *view in button.subviews) {
        NSString *cls = NSStringFromClass(view.class);
        BOOL directContent = [button isKindOfClass:UIButton.class] &&
            ([view isKindOfClass:UILabel.class] || [view isKindOfClass:UIImageView.class]);
        if ([cls isEqualToString:@"_UIModernBarButton"] || [view isKindOfClass:UIButton.class] || directContent) {
            if (view.hidden || CGRectGetWidth(view.bounds) < 4.0 ||
                CGRectGetHeight(view.bounds) < 4.0) continue;
            CGRect stableFrame = LGUntransformedFrame(view);
            if (LGIsBarButtonWrapper(button) && [view isKindOfClass:UIButton.class]) {
                CGRect glyph = LGSettingsBarButtonContentFrame(view);
                if (!CGRectIsNull(glyph))
                    stableFrame = CGRectOffset(glyph, CGRectGetMinX(stableFrame) - view.bounds.origin.x,
                                               CGRectGetMinY(stableFrame) - view.bounds.origin.y);
            }
            content = CGRectUnion(content, stableFrame);
        }
    }
    return content;
}

static void LGCenterSettingsBarButtonContent(LGSettingsBarButtonPhysicsView *glass, CGRect content) {
    if (glass.isPressed) return;
    glass.nativeContentOffset = CGPointMake(CGRectGetMidX(glass.frame) - CGRectGetMidX(content),
                                            CGRectGetMidY(glass.frame) - CGRectGetMidY(content));
    [glass lg_transformNativeContent:CGAffineTransformIdentity];
}

static BOOL LGIsNavigationContentBarButton(UIView *button) {
    if (LGSafariUnifiedBarButtonHost(button) || LGSafariUnifiedBarButtonContainer(button)) return YES;
    Class contentClass = NSClassFromString(@"_UINavigationBarContentView");
    return LGNavigationBarOwner(button) && contentClass &&
        ([button.superview isKindOfClass:contentClass] ||
         [button.superview.superview isKindOfClass:contentClass]);
}

static BOOL LGIsButtonBarStackView(UIView *view) {
    Class cls = NSClassFromString(@"_UIButtonBarStackView");
    return cls && [view isKindOfClass:cls];
}

static BOOL LGBarButtonAdaptorHasButton(UIView *view) {
    if (!LGIsBarButtonWrapper(view)) return YES;
    for (UIView *child in view.subviews)
        if ([child isKindOfClass:UIButton.class] ||
            (LGIsBarButtonWrapper(child) && LGBarButtonAdaptorHasButton(child))) return YES;
    return NO;
}

static void LGUpdateSettingsBarButtonGlass(UIView *button);

static void LGUnclipBarButtonAncestors(UIView *view) {
    for (UIView *cur = view; cur; cur = cur.superview) {
        cur.clipsToBounds = NO;
        cur.layer.masksToBounds = NO;
        if ([cur isKindOfClass:UINavigationBar.class] ||
            [NSStringFromClass(cur.class) isEqualToString:@"UnifiedBar"]) break;
    }
}

static void LGUpdateSettingsBarButtonStackGlass(UIView *stack) {
    BOOL safariStack = LGSafariUnifiedBarButtonContainer(stack);
    if (safariStack && (CGRectGetWidth(stack.bounds) <= 0.0 || CGRectGetHeight(stack.bounds) <= 0.0))
        return;
    Class barButtonClass = NSClassFromString(@"_UIButtonBarButton");
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    for (UIView *sub in [stack.subviews copy]) {
        objc_setAssociatedObject(sub, kLGSettingsBarButtonStackGlassKey, nil, OBJC_ASSOCIATION_ASSIGN);
        if (sub.hidden || sub.alpha <= 0.01) continue;
        if (safariStack) {
            if (LGSafariUnifiedBarButtonHost(sub)) {
                sub.transform = CGAffineTransformIdentity;
                [buttons addObject:sub];
            }
            continue;
        }
        if ([sub isKindOfClass:UIButton.class] ||
            (barButtonClass && [sub isKindOfClass:barButtonClass]) ||
            (LGIsBarButtonWrapper(sub) && LGBarButtonAdaptorHasButton(sub)))
            [buttons addObject:sub];
    }
    [buttons sortUsingComparator:^NSComparisonResult(UIView *left, UIView *right) {
        return [@(left.center.x) compare:@(right.center.x)];
    }];
    NSArray<LGSettingsBarButtonPhysicsView *> *oldGroups = objc_getAssociatedObject(stack, kLGSettingsBarButtonGroupsKey);
    NSMutableArray<NSArray<UIView *> *> *runs = [NSMutableArray array];
    NSMutableArray<UIView *> *symbols = [NSMutableArray array];
    NSMutableArray<UIView *> *individuals = [NSMutableArray array];
    void (^finishRun)(void) = ^{
        if (symbols.count > 1 || (symbols.count && safariStack))
            [runs addObject:[symbols copy]];
        else if (symbols.count) [individuals addObject:symbols.firstObject];
        [symbols removeAllObjects];
    };
    BOOL allowed = gLGTextButtonsEnabled && LGIsNavigationContentBarButton(stack) &&
        !objc_getAssociatedObject(stack, kLGBarButtonGroupingDisabledKey) &&
        !objc_getAssociatedObject(LGNavigationBarOwner(stack), kLGBarButtonGroupingDisabledKey);
    for (UIView *button in buttons) {
        BOOL standalone = objc_getAssociatedObject(button, kLGBarButtonGroupingDisabledKey) != nil;
        if (!allowed || button.hidden || LGBarButtonContainsText(button) ||
            LGBarButtonHasOwnBackground(button) || (standalone && !safariStack)) {
            finishRun();
            [individuals addObject:button];
        } else if (standalone) {
            finishRun();
            [runs addObject:@[button]];
        } else {
            if (symbols.count &&
                [objc_getAssociatedObject(symbols.lastObject, kLGNavigationUndoRedoKey) boolValue] !=
                [objc_getAssociatedObject(button, kLGNavigationUndoRedoKey) boolValue])
                finishRun();
            [symbols addObject:button];
        }
    }
    finishRun();
    NSMutableArray<LGSettingsBarButtonPhysicsView *> *groups = [NSMutableArray array];
    NSMutableDictionary<NSValue *, NSValue *> *targetFramesByGlass = [NSMutableDictionary dictionary];
    for (NSArray<UIView *> *run in runs) {
        NSSet *members = [NSSet setWithArray:run];
        LGSettingsBarButtonPhysicsView *glass = nil;
        for (LGSettingsBarButtonPhysicsView *candidate in oldGroups)
            if ([[NSSet setWithArray:candidate.nativeMembers.allObjects] isEqualToSet:members]) {
                glass = candidate;
                break;
            }
        if (!glass && safariStack && runs.count == 1)
            for (LGSettingsBarButtonPhysicsView *candidate in oldGroups)
                if (candidate.nativeButton == stack && ![groups containsObject:candidate]) {
                    glass = candidate;
                    break;
                }
        BOOL membersChanged = glass &&
            ![[NSSet setWithArray:glass.nativeMembers.allObjects] isEqualToSet:members];
        if (glass.isPressed) {
            for (UIView *button in run)
                objc_setAssociatedObject(button, kLGSettingsBarButtonStackGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [groups addObject:glass];
            continue;
        }
        CGRect bounds = CGRectNull;
        CGRect memberBounds = CGRectNull;
        CGRect singleMemberFrame = CGRectNull;
        for (UIView *button in run) {
            CGRect content = LGSettingsBarButtonContentFrame(button);
            if (LGIsBarButtonWrapper(button)) {
                UIView *host = button;
                while (host.subviews.count == 1 && LGIsBarButtonWrapper(host.subviews.firstObject))
                    host = host.subviews.firstObject;
                for (UIView *child in host.subviews) {
                    if (![child isKindOfClass:UIButton.class]) continue;
                    CGRect symbols = LGSettingsBarButtonContentFrame(child);
                    if (CGRectIsNull(symbols)) symbols = child.bounds;
                    content = [child convertRect:symbols toView:button];
                    break;
                }
            }
            if (CGRectIsNull(content)) content = button.bounds;
            CGRect memberFrame = LGSafariUnifiedBarButtonHost(button)
                ? [button convertRect:button.bounds toView:stack]
                : CGRectOffset(content, CGRectGetMinX(LGUntransformedFrame(button)) - button.bounds.origin.x,
                                        CGRectGetMinY(LGUntransformedFrame(button)) - button.bounds.origin.y);
            singleMemberFrame = [button convertRect:button.bounds toView:stack];
            memberBounds = CGRectUnion(memberBounds, singleMemberFrame);
            bounds = CGRectUnion(bounds, memberFrame);
        }
        CGFloat width = MAX(safariStack && run.count == 1 ? 44.0 : 0.0,
                            CGRectGetWidth(bounds) + 24.0);
        CGFloat originX = run.count == 1
            ? CGRectGetMidX(singleMemberFrame) - width * 0.5 : CGRectGetMinX(bounds) - 12.0;
        CGRect frame = CGRectMake(originX,
            round(CGRectGetMidY(memberBounds) - 22.0), width, 44.0);
        if (!glass) {
            glass = [[LGSettingsBarButtonPhysicsView alloc] initWithFrame:frame title:@""];
            glass.nativeButton = stack;
            glass.userInteractionEnabled = NO;
            glass.layer.zPosition = -1.0;
            [stack insertSubview:glass atIndex:0];
            LGUnclipBarButtonAncestors(stack);
        }
        targetFramesByGlass[[NSValue valueWithNonretainedObject:glass]] = [NSValue valueWithCGRect:frame];
        NSHashTable<UIView *> *oldMembers = glass.nativeMembers;
        for (UIView *button in oldMembers.allObjects)
            if (![members containsObject:button] &&
                objc_getAssociatedObject(button, kLGSettingsBarButtonStackGlassKey) == glass) {
                objc_setAssociatedObject(button, kLGSettingsBarButtonStackGlassKey, nil,
                                         OBJC_ASSOCIATION_ASSIGN);
                button.transform = CGAffineTransformIdentity;
            }
        glass.membershipChanged = membersChanged;
        glass.nativeMembers = [NSHashTable weakObjectsHashTable];
        glass.nativeContentOffset = CGPointZero;
        for (UIView *button in run) {
            [glass.nativeMembers addObject:button];
            LGSettingsBarButtonPhysicsView *individual = objc_getAssociatedObject(button, kLGSettingsBarButtonGlassKey);
            if (individual) {
                individual.nativeContentOffset = CGPointZero;
                [individual lg_transformNativeContent:CGAffineTransformIdentity];
                [individual removeFromSuperview];
                objc_setAssociatedObject(button, kLGSettingsBarButtonGlassKey, nil, OBJC_ASSOCIATION_ASSIGN);
            }
            objc_setAssociatedObject(button, kLGSettingsBarButtonStackGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            LGColorSettingsBarButtonLabels(button);
        }
        [glass lg_transformNativeContent:CGAffineTransformIdentity];
        [groups addObject:glass];
    }
    for (LGSettingsBarButtonPhysicsView *glass in oldGroups)
        if (![groups containsObject:glass]) {
            glass.nativeContentOffset = CGPointZero;
            [glass lg_transformNativeContent:CGAffineTransformIdentity];
            [glass removeFromSuperview];
        }
    objc_setAssociatedObject(stack, kLGSettingsBarButtonGroupsKey, groups, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (LGSettingsBarButtonPhysicsView *glass in groups) {
        if (glass.isPressed) continue;
        CGRect previousFrame = glass.frame;
        __block CGRect targetFrame = [targetFramesByGlass[[NSValue valueWithNonretainedObject:glass]] CGRectValue];
        CGRect frame = targetFrame;
        if (safariStack) {
            NSArray<UIView *> *members = glass.nativeMembers.allObjects;
            CGRect memberBounds = CGRectNull;
            for (UIView *member in members)
                memberBounds = CGRectUnion(memberBounds, [member convertRect:member.bounds toView:stack]);
            if (!CGRectIsNull(memberBounds)) {
                CGFloat top = round(CGRectGetMidY(memberBounds) - 22.0);
                frame = members.count == 1
                    ? CGRectMake(round(CGRectGetMidX(memberBounds) - 22.0), top, 44.0, 44.0)
                    : CGRectMake(CGRectGetMinX(memberBounds) - 12.0, top, CGRectGetWidth(memberBounds) + 24.0, 44.0);
            }
            targetFrame = frame;
        }
        UIView *edgeContainer = stack.superview ?: stack;
        if (safariStack) {
            for (UIView *ancestor = stack.superview; ancestor; ancestor = ancestor.superview)
                if ([NSStringFromClass(ancestor.class) isEqualToString:@"UnifiedBar"]) {
                    edgeContainer = ancestor;
                    break;
                }
        } else {
            CGRect margins = LGBarButtonMarginFrame(stack);
            __block CGFloat minimumOrigin = CGRectGetMinX(margins);
            __block CGFloat maximumOrigin = CGRectGetMaxX(margins) - CGRectGetWidth(frame);
            void (^avoid)(CGRect, CGFloat) = ^(CGRect other, CGFloat centerX) {
                if (centerX < CGRectGetMidX(targetFrame))
                    minimumOrigin = MAX(minimumOrigin, CGRectGetMaxX(other) + kLGBarButtonGlassSpacing);
                else
                    maximumOrigin = MIN(maximumOrigin,
                        CGRectGetMinX(other) - kLGBarButtonGlassSpacing - CGRectGetWidth(targetFrame));
            };
            for (UIView *neighbor in buttons) {
                if ([glass.nativeMembers containsObject:neighbor]) continue;
                UIView *neighborGlass = LGAttachedBarButtonGlass(neighbor);
                avoid(neighborGlass ? [neighborGlass convertRect:neighborGlass.bounds toView:stack] : neighbor.frame,
                      neighbor.center.x);
            }
            for (UIView *sibling in stack.superview.subviews) {
                if (sibling == stack || sibling.hidden || sibling.alpha <= 0.01 ||
                    ![sibling isKindOfClass:barButtonClass]) continue;
                UIView *siblingGlass = objc_getAssociatedObject(sibling, kLGSettingsBarButtonGlassKey);
                if (siblingGlass.superview)
                    avoid([siblingGlass convertRect:siblingGlass.bounds toView:stack],
                          [stack convertPoint:sibling.center fromView:stack.superview].x);
            }
            if (minimumOrigin <= maximumOrigin)
                frame.origin.x = MAX(minimumOrigin, MIN(frame.origin.x, maximumOrigin));
            else if (CGRectGetWidth(frame) <= CGRectGetWidth(margins))
                frame.origin.x = MAX(CGRectGetMinX(margins),
                                    MIN(frame.origin.x, CGRectGetMaxX(margins) - CGRectGetWidth(frame)));
            frame.origin.y += LGCompactBarGlassDrop(stack, frame);
        }
        if (safariStack && LGDebugLoggingEnabled()) {
            CGRect stackInBar = [stack convertRect:stack.bounds toView:edgeContainer];
            CGRect glassInBar = [stack convertRect:frame toView:edgeContainer];
            CGRect stackInWindow = stack.window ? [stack convertRect:stack.bounds toView:stack.window] : CGRectNull;
            NSMutableArray<NSString *> *memberDiagnostics = [NSMutableArray array];
            for (UIView *member in glass.nativeMembers.allObjects) {
                CGRect memberInStack = [member convertRect:member.bounds toView:stack];
                CGRect memberInWindow = stack.window
                    ? [member convertRect:member.bounds toView:stack.window] : CGRectNull;
                [memberDiagnostics addObject:[NSString stringWithFormat:
                    @"%@ id=%@ label=%@ value=%@ hidden=%d alpha=%.2f frame=%@ bounds=%@ inStack=%@ inWindow=%@",
                    NSStringFromClass(member.class), member.accessibilityIdentifier ?: @"-",
                    member.accessibilityLabel ?: @"-", member.accessibilityValue ?: @"-",
                    member.hidden, member.alpha, NSStringFromCGRect(member.frame),
                    NSStringFromCGRect(member.bounds), NSStringFromCGRect(memberInStack),
                    NSStringFromCGRect(memberInWindow)]];
            }
            NSString *diagnostic = [NSString stringWithFormat:
                @"stack=%p class=%@ bounds=%@ frame=%@ stackInUnifiedBar=%@ stackInWindow=%@ members=%lu previous=%@ target=%@ clamped=%@ glassNow=%@ glassInUnifiedBar=%@ buttons=[%@]",
                stack, NSStringFromClass(stack.class), NSStringFromCGRect(stack.bounds),
                NSStringFromCGRect(stack.frame), NSStringFromCGRect(stackInBar),
                NSStringFromCGRect(stackInWindow), (unsigned long)glass.nativeMembers.allObjects.count,
                NSStringFromCGRect(previousFrame), NSStringFromCGRect(targetFrame),
                NSStringFromCGRect(frame), NSStringFromCGRect(glass.frame),
                NSStringFromCGRect(glassInBar), [memberDiagnostics componentsJoinedByString:@"; "]];
            NSString *previous = objc_getAssociatedObject(stack, kLGSafariBarButtonGeometryLogKey);
            if (![previous isEqualToString:diagnostic]) {
                objc_setAssociatedObject(stack, kLGSafariBarButtonGeometryLogKey,
                                         diagnostic, OBJC_ASSOCIATION_COPY_NONATOMIC);
                LGLog(@"[SafariBarGeometry] %@", diagnostic);
            }
        }
        glass.nativeContentOffset = safariStack ? CGPointZero
            : CGPointMake(frame.origin.x - targetFrame.origin.x, frame.origin.y - targetFrame.origin.y);
        void (^layout)(void) = ^{
            if (!CGRectEqualToRect(glass.frame, frame)) [glass updateLayoutWithFrame:frame];
            [glass lg_transformNativeContent:CGAffineTransformIdentity];
        };
        if (glass.membershipChanged && !CGRectEqualToRect(glass.frame, frame))
            [UIView animateWithDuration:0.28 delay:0.0
                options:UIViewAnimationOptionBeginFromCurrentState |
                        UIViewAnimationOptionAllowUserInteraction |
                        UIViewAnimationOptionCurveEaseInOut
                animations:layout completion:nil];
        else
            layout();
        glass.membershipChanged = NO;
        [stack sendSubviewToBack:glass];
    }
    for (UIView *button in individuals) LGUpdateSettingsBarButtonGlass(button);
}

static void LGRestoreNativeBackContents(LGSettingsBarButtonPhysicsView *glass) {
    for (UIView *content in glass.nativeBackContents)
        content.layer.opacity = [[glass.nativeBackContents objectForKey:content] floatValue];
    glass.nativeBackContents = nil;
}

static void LGDetachSettingsBarButtonGlass(UIView *button, LGSettingsBarButtonPhysicsView *glass) {
    if (!glass) return;
    LGRestoreNativeBackContents(glass);
    glass.nativeContentOffset = CGPointZero;
    [glass lg_transformNativeContent:CGAffineTransformIdentity];
    [glass removeFromSuperview];
    objc_setAssociatedObject(button, kLGSettingsBarButtonGlassKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static CGRect LGShiftCustomNavigationTitle(CGRect frame, CGFloat leading, CGFloat trailing, BOOL rtl) {
    CGFloat latest = trailing - CGRectGetWidth(frame);
    frame.origin.x = latest >= leading ? MAX(leading, MIN(frame.origin.x, latest))
                                      : (rtl ? latest : leading);
    return frame;
}

static void LGUpdateSettingsBarButtonGlass(UIView *button) {
    LGSettingsBarButtonPhysicsView *glass =
        objc_getAssociatedObject(button, kLGSettingsBarButtonGlassKey);
    if (glass.isPressed) return;
    UIView *groupGlass = objc_getAssociatedObject(button, kLGSettingsBarButtonStackGlassKey);
    BOOL backButton = LGFindDescendantNamed(button, @"_UIBackButtonMaskView") != nil;
    if (!gLGTextButtonsEnabled || !LGBarButtonAdaptorHasButton(button) ||
        (groupGlass.superview && !LGBarButtonContainsText(button)) ||
        !LGIsNavigationContentBarButton(button) || LGBarButtonHasOwnBackground(button) ||
        (backButton && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"])) {
        LGDetachSettingsBarButtonGlass(button, glass);
        return;
    }
    CGRect content = LGSettingsBarButtonContentFrame(button);
    if (CGRectIsNull(content)) content = button.bounds;
    BOOL iconOnly = backButton || !LGBarButtonContainsText(button);
    CGRect frame = LGSettingsBarButtonGlassFrame(button, content, iconOnly);
    LGColorSettingsBarButtonLabels(button);
    if ([button respondsToSelector:NSSelectorFromString(@"setBackButtonMaskEnabled:")])
        ((void (*)(id, SEL, BOOL))objc_msgSend)(button,
            NSSelectorFromString(@"setBackButtonMaskEnabled:"), NO);
    if (!glass) {
        glass = [[LGSettingsBarButtonPhysicsView alloc] initWithFrame:frame title:@""];
        glass.nativeButton = button;
        glass.userInteractionEnabled = NO;
        glass.layer.zPosition = -1.0;
        [button insertSubview:glass atIndex:0];
        LGUnclipBarButtonAncestors(button);
        objc_setAssociatedObject(button, kLGSettingsBarButtonGlassKey, glass,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    glass.iconOnly = iconOnly;
    if (backButton) {
        if (!glass.glyphImageView) {
            glass.glyphImageView = [[UIImageView alloc] initWithFrame:glass.bounds];
            glass.glyphImageView.contentMode = UIViewContentModeCenter;
            glass.glyphImageView.userInteractionEnabled = NO;
            [glass addSubview:glass.glyphImageView];
        }
        if (!glass.nativeBackContents) glass.nativeBackContents = [NSMapTable weakToStrongObjectsMapTable];
        NSMutableArray<UIView *> *views = [NSMutableArray arrayWithArray:button.subviews];
        while (views.count) {
            UIView *content = views.lastObject;
            [views removeLastObject];
            if ([content isKindOfClass:LGButtonView.class]) continue;
            if ([NSStringFromClass(content.class) isEqualToString:@"_UIModernBarButton"]) {
                if (![glass.nativeBackContents objectForKey:content])
                    [glass.nativeBackContents setObject:@(content.layer.opacity) forKey:content];
                content.layer.opacity = 0.0;
                [content.layer removeAllAnimations];
            } else {
                [views addObjectsFromArray:content.subviews];
            }
        }
        NSString *symbol = button.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft
            ? @"chevron.right" : @"chevron.left";
        glass.glyphImageView.image = [UIImage systemImageNamed:symbol withConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:21.0 weight:UIImageSymbolWeightRegular]];
        glass.glyphImageView.hidden = NO;
        glass.glyphImageView.tintColor = UIColor.labelColor;
    } else {
        LGRestoreNativeBackContents(glass);
        glass.glyphImageView.image = nil;
    }
    LGColorSettingsBarButtonLabels(button);
    CGRect previousFrame = [glass convertRect:glass.bounds toView:button.superview];
    [glass updateLayoutWithFrame:frame];
    LGCenterSettingsBarButtonContent(glass, content);
    [glass layoutIfNeeded];
    [button sendSubviewToBack:glass];
    if (!CGRectEqualToRect(previousFrame, [glass convertRect:glass.bounds toView:button.superview]))
        for (UIView *sibling in button.superview.subviews)
            if (sibling != button && LGIsButtonBarStackView(sibling))
                LGUpdateSettingsBarButtonStackGlass(sibling);
}

static void LGLayoutNavigationTitleAroundGlass(UINavigationBar *bar) {
    if (!gLGTextButtonsEnabled || !bar.window) return;
    UIView *content = LGFindDescendantNamed(bar, @"_UINavigationBarContentView");
    if (!content) return;
    UINavigationItem *item = bar.topItem;
    BOOL custom = item.titleView != nil;
    if (!custom && !item.title.length) return;

    UIView *title = item.titleView;
    if (!title) title = LGFindDescendantNamed(content, @"_UINavigationBarTitleControl");
    if (!title) title = LGFindDescendantNamed(content, @"_UINavigationBarTitleView");
    if (!title) {
        for (UIView *view in content.subviews) {
            if ([view isKindOfClass:UILabel.class] &&
                [((UILabel *)view).text isEqualToString:item.title]) {
                title = view;
                break;
            }
        }
    }
    if (!title.superview || ![title isDescendantOfView:content] || title.hidden || title.alpha <= 0.01) return;

    UILabel *label = nil;
    NSMutableArray<UIView *> *views = [NSMutableArray array];
    if (!custom) [views addObject:title];
    while (views.count) {
        UIView *view = views.lastObject;
        [views removeLastObject];
        if (view.hidden || view.alpha <= 0.01) continue;
        if ([view isKindOfClass:UILabel.class] &&
            [((UILabel *)view).text isEqualToString:item.title]) {
            label = (UILabel *)view;
            break;
        }
        [views addObjectsFromArray:view.subviews];
    }
    if (!custom && !label) return;

    CGRect titleBand = [content convertRect:content.bounds toView:title.superview];
    CGFloat leading = CGRectGetMinX(titleBand);
    CGFloat trailing = CGRectGetMaxX(titleBand);
    CGFloat bandMidY = CGRectGetMidY(content.bounds);
    BOOL hasGlass = NO;
    [views removeAllObjects];
    [views addObjectsFromArray:content.subviews];
    while (views.count) {
        UIView *view = views.lastObject;
        [views removeLastObject];
        if (view == title || view.hidden || view.alpha <= 0.01) continue;
        UIView *attachedGlass = LGVisibleBarButtonGlass(view);
        if (attachedGlass.alpha > 0.01) view = attachedGlass;
        BOOL glass = [view isKindOfClass:LGSettingsBarButtonPhysicsView.class];
        NSString *name = NSStringFromClass(view.class);
        if (!glass && ![name isEqualToString:@"_UIButtonBarButton"] &&
            ![name isEqualToString:@"LGSettingsBackButton"]) {
            [views addObjectsFromArray:view.subviews];
            continue;
        }
        CGRect frame = [view convertRect:view.bounds toView:content];
        if (CGRectIsEmpty(frame) || !CGRectIntersectsRect(frame, content.bounds)) continue;
        if (CGRectGetMaxY(frame) < bandMidY - 34.0 ||
            CGRectGetMinY(frame) > bandMidY + 34.0) continue;
        hasGlass |= glass;
        CGRect buttonFrame = [view convertRect:view.bounds toView:title.superview];
        if (CGRectGetMidX(frame) > CGRectGetMidX(content.bounds)) {
            trailing = MIN(trailing, CGRectGetMinX(buttonFrame) - 8.0);
        } else {
            leading = MAX(leading, CGRectGetMaxX(buttonFrame) + 8.0);
        }
    }
    if (custom) {
        static char framesKey;
        CGRect current = title.frame;
        NSArray<NSValue *> *previous = objc_getAssociatedObject(title, &framesKey);
        CGRect native = previous && CGRectEqualToRect(current, previous[1].CGRectValue)
            ? previous[0].CGRectValue : current;
        BOOL rtl = bar.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        CGRect adjusted = hasGlass ? LGShiftCustomNavigationTitle(native, leading, trailing, rtl) : native;
        if (!CGRectEqualToRect(current, adjusted)) {
            objc_setAssociatedObject(title, &framesKey,
                CGRectEqualToRect(native, adjusted) ? nil : @[[NSValue valueWithCGRect:native], [NSValue valueWithCGRect:adjusted]],
                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [UIView performWithoutAnimation:^{ title.frame = adjusted; }];
        } else if (previous && !CGRectEqualToRect(current, previous[1].CGRectValue)) {
            objc_setAssociatedObject(title, &framesKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (!hasGlass) return;

    CGRect titleFrame = title.frame;
    CGFloat availableWidth = MAX(0.0, trailing - leading);
    CGFloat preferredWidth = label.intrinsicContentSize.width;
    titleFrame.size.width = MIN(MAX(0.0, preferredWidth), availableWidth);
    CGFloat centered = CGRectGetMidX(titleBand) - CGRectGetWidth(titleFrame) * 0.5;
    titleFrame.origin.x = MAX(leading, MIN(centered, trailing - CGRectGetWidth(titleFrame)));
    [UIView performWithoutAnimation:^{
        if (!CGRectEqualToRect(title.frame, titleFrame)) title.frame = titleFrame;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        if (label == title) return;
        CGRect labelFrame = label.frame;
        CGRect slot = [title convertRect:title.bounds toView:label.superview];
        labelFrame.origin.x = CGRectGetMinX(slot);
        labelFrame.size.width = CGRectGetWidth(slot);
        if (!CGRectEqualToRect(label.frame, labelFrame)) label.frame = labelFrame;
    }];
}

static BOOL LGViewTreeHasSpeechRateEndpoints(UIView *root) {
    __block NSInteger matches = 0;
    return LGFindDescendant(root, ^BOOL(UIView *view) {
        NSString *label = view.accessibilityLabel.lowercaseString;
        return ([label isEqualToString:@"increase speed"] || [label isEqualToString:@"decrease speed"]) && ++matches >= 2;
    }) != nil;
}

%group LiquidAssGlobalNavigationChrome

%hook _UINavigationBarVisualProviderModernIOS
- (LGNavigationBarHeights)layoutHeightsFittingWidth:(CGFloat)width {
    LGNavigationBarHeights heights = %orig;
    if (!gLGNavigationTopFadeEnabled || heights.compact < 44.0) return heights;
    heights.compact += 10.0;
    heights.large += 10.0;
    heights.largeSearch += 10.0;
    return heights;
}
%end

%hook _UINavigationBarTitleControl
- (void)layoutSubviews {
    %orig;
    LGLayoutNavigationTitleAroundGlass(LGNavigationBarOwner((UIView *)self));
}
%end

%hook _UINavigationBarContentView
- (void)setClipsToBounds:(BOOL)clips {
    %orig(LGNavigationContentNeedsUnclipping(self) ? NO : clips);
}
- (void)layoutSubviews {
    %orig;
    if (LGNavigationContentNeedsUnclipping(self)) ((UIView *)self).clipsToBounds = NO;
    LGLayoutNavigationTitleAroundGlass(LGNavigationBarOwner((UIView *)self));
}
%end

%hook CALayer
- (void)setMasksToBounds:(BOOL)masks {
    %orig(LGNavigationContentNeedsUnclipping(self.delegate) ? NO : masks);
}
%end

%hook UIViewControllerWrapperView
- (void)didMoveToWindow {
    %orig;
    LGUpdateNavigationTopFadeForBar(LGNavigationBarForWrapper((UIView *)self), NO);
}
- (void)layoutSubviews {
    %orig;
    LGUpdateNavigationTopFadeForBar(LGNavigationBarForWrapper((UIView *)self), NO);
}
%end

%hook UINavigationBar
- (void)setClipsToBounds:(BOOL)clips {
    %orig((gLGTextButtonsEnabled && LGNavigationViewHasGlass(self, 0)) ? NO : clips);
}
- (void)didMoveToWindow {
    %orig;
    LGUpdateNavigationTopFadeForBar((UINavigationBar *)self, NO);
}
- (void)layoutSubviews {
    %orig;
    if (gLGTextButtonsEnabled && LGNavigationViewHasGlass(self, 0)) {
        ((UIView *)self).clipsToBounds = NO;
        self.layer.masksToBounds = NO;
    }
    LGUpdateNavigationTopFadeForBar((UINavigationBar *)self, NO);
    LGLayoutNavigationTitleAroundGlass((UINavigationBar *)self);
}
%end

%hook UIView
- (void)setBounds:(CGRect)bounds {
    BOOL tracksNavigationBackground = gLGHasNavigationBackgroundAncestors &&
        [objc_getAssociatedObject(self, kLGNavigationBackgroundAncestorKey) boolValue];
    %orig;
    if (tracksNavigationBackground) LGScheduleNavigationFadeRefresh(self.window);
}
- (void)setFrame:(CGRect)frame {
    BOOL tracksNavigationBackground = gLGHasNavigationBackgroundAncestors &&
        [objc_getAssociatedObject(self, kLGNavigationBackgroundAncestorKey) boolValue];
    %orig;
    if (tracksNavigationBackground) LGScheduleNavigationFadeRefresh(self.window);
}
%end

%end

%group LiquidAssGlobalControls

static BOOL LGShouldSuppressModernSwitchElement(UIView *element) {
    UISwitch *owner = LGAncestorOfClass(element, UISwitch.class);
    if (!owner || !gLGSwitchControlsEnabled || LGViewIsCarPlay(owner)) return NO;
    return [owner isKindOfClass:LGPrefsLiquidSwitch.class] ||
        objc_getAssociatedObject(owner, kLGSettingsSwitchOverlayKey);
}

static void LGSuppressModernSwitchElementIfNeeded(UIView *element) {
    if (element.alpha != 0.0 && LGShouldSuppressModernSwitchElement(element)) element.alpha = 0.0;
}

static UISlider *LGAdoptSliderVisualElement(UIView *element) {
    UISlider *owner = LGAncestorOfClass(element, UISlider.class);
    if ([owner isKindOfClass:LGPrefsLiquidSlider.class] || LGViewIsCarPlay(owner)) return nil;
    if (owner) objc_setAssociatedObject(owner, kLGSettingsSliderVisualHostKey, element, OBJC_ASSOCIATION_ASSIGN);
    return owner;
}

%hook UISwitchModernVisualElement
- (void)didMoveToSuperview { %orig; LGSuppressModernSwitchElementIfNeeded((UIView *)self); }
- (void)didMoveToWindow { %orig; LGSuppressModernSwitchElementIfNeeded((UIView *)self); }
- (void)layoutSubviews { %orig; LGSuppressModernSwitchElementIfNeeded((UIView *)self); }
- (void)setAlpha:(CGFloat)alpha {
    %orig(LGShouldSuppressModernSwitchElement((UIView *)self) ? 0.0 : alpha);
}
%end

%hook UISwitch
- (void)didMoveToWindow { %orig; LGInstallSettingsSwitch((UISwitch *)self); }
- (void)layoutSubviews { %orig; LGInstallSettingsSwitch((UISwitch *)self); }
- (void)setOn:(BOOL)on animated:(BOOL)animated {
    %orig;
    LGPrefsLiquidSwitch *overlay = objc_getAssociatedObject(self, kLGSettingsSwitchOverlayKey);
    if (overlay && overlay.isOn != on) [overlay setOn:on animated:animated];
}
%end

%hook _UISlideriOSVisualElement
- (void)didMoveToWindow {
    %orig;
    UISlider *owner = LGAdoptSliderVisualElement((UIView *)self);
    if (owner && !objc_getAssociatedObject(owner, kLGSettingsSliderOverlayKey)) LGInstallSettingsSlider(owner);
}
- (void)layoutSubviews {
    %orig;
    UISlider *owner = LGAdoptSliderVisualElement((UIView *)self);
    if (owner) LGInstallSettingsSlider(owner);
}
%end

%hook UISegmentedControl
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    LGSegmentState *state = objc_getAssociatedObject(self, kLGSegmentStateKey);
    if (state && !CGRectContainsPoint(CGRectInset(self.bounds, -1.0, -1.0), point))
        return nil;
    return %orig;
}
- (void)didMoveToWindow { %orig; LGInstallSettingsSegment((UISegmentedControl *)self); }
- (void)layoutSubviews { %orig; LGInstallSettingsSegment((UISegmentedControl *)self); }
- (void)setSelectedSegmentIndex:(NSInteger)index { %orig; LGInstallSettingsSegment((UISegmentedControl *)self); }
%end

%hook UISlider
- (void)didMoveToWindow {
    %orig;
    if (!objc_getAssociatedObject(self, kLGSettingsSliderOverlayKey)) LGInstallSettingsSlider((UISlider *)self);
}
- (void)layoutSubviews { %orig; LGInstallSettingsSlider((UISlider *)self); }
- (void)setValue:(float)value animated:(BOOL)animated {
    %orig;
    LGPrefsLiquidSlider *overlay = objc_getAssociatedObject(self, kLGSettingsSliderOverlayKey);
    if (overlay && fabsf(overlay.value - value) > FLT_EPSILON)
        [overlay setValue:value animated:animated];
}
- (void)setMinimumValue:(float)value { %orig; LGInstallSettingsSlider((UISlider *)self); }
- (void)setMaximumValue:(float)value { %orig; LGInstallSettingsSlider((UISlider *)self); }
- (void)setEnabled:(BOOL)enabled { %orig; LGInstallSettingsSlider((UISlider *)self); }
- (void)setMinimumTrackTintColor:(UIColor *)color { %orig; LGInstallSettingsSlider((UISlider *)self); }
- (void)setMaximumTrackTintColor:(UIColor *)color { %orig; LGInstallSettingsSlider((UISlider *)self); }
%end

%end

%group LiquidAssGlobalTextButtons

static void LGReleaseDetachedBarButtonGlass(UIView *view) {
    if (view.window) return;
    LGSettingsBarButtonPhysicsView *individual = objc_getAssociatedObject(view, kLGSettingsBarButtonGlassKey);
    LGSettingsBarButtonPhysicsView *stack = objc_getAssociatedObject(view, kLGSettingsBarButtonStackGlassKey);
    if (individual.isPressed) [individual handleTouchEnded];
    if (stack.isPressed) [stack handleTouchEnded];
    for (LGSettingsBarButtonPhysicsView *group in objc_getAssociatedObject(view, kLGSettingsBarButtonGroupsKey))
        if (group.isPressed) [group handleTouchEnded];
}

static LGSettingsBarButtonPhysicsView *LGBarButtonTouchGlass(UIView *button) {
    LGSettingsBarButtonPhysicsView *stackGlass = LGIsButtonBarStackView(button.superview)
        ? objc_getAssociatedObject(button, kLGSettingsBarButtonStackGlassKey) : nil;
    return stackGlass ?: objc_getAssociatedObject(button, kLGSettingsBarButtonGlassKey);
}

static void LGEndBarButtonTouch(UIView *button) {
    [button setNeedsLayout];
    [button.superview setNeedsLayout];
    [LGBarButtonTouchGlass(button) handleTouchEnded];
}

%hook _UIButtonBarStackView
- (UIView *)resizableSnapshotViewFromRect:(CGRect)rect afterScreenUpdates:(BOOL)updates
                          withCapInsets:(UIEdgeInsets)insets {
    UIView *stack = (UIView *)self;
    if (!gLGTextButtonsEnabled || !LGIsNavigationContentBarButton(stack) ||
        !CGRectEqualToRect(rect, stack.bounds)) return %orig;
    CGRect capture = LGNavigationGlassCaptureRect(stack, stack, rect, 0);
    if (CGRectEqualToRect(capture, rect)) return %orig;
    UIView *snapshot = %orig(capture, updates, insets);
    if (!snapshot) return nil;
    UIView *wrapper = [[UIView alloc] initWithFrame:CGRectMake(0, 0, rect.size.width, rect.size.height)];
    wrapper.userInteractionEnabled = snapshot.userInteractionEnabled;
    wrapper.clipsToBounds = NO;
    snapshot.frame = CGRectOffset(capture, -CGRectGetMinX(rect), -CGRectGetMinY(rect));
    [wrapper addSubview:snapshot];
    return wrapper;
}
- (void)didMoveToWindow {
    %orig;
    LGReleaseDetachedBarButtonGlass((UIView *)self);
    LGUpdateSettingsBarButtonStackGlass((UIView *)self);
}
- (void)layoutSubviews {
    NSArray *groups = objc_getAssociatedObject(self, kLGSettingsBarButtonGroupsKey);
    for (LGSettingsBarButtonPhysicsView *glass in groups)
        if (glass.isPressed) {
            LGUpdateSettingsBarButtonStackGlass((UIView *)self);
            return;
        }
    for (LGSettingsBarButtonPhysicsView *glass in groups) {
        CGPoint offset = glass.nativeContentOffset;
        glass.nativeContentOffset = CGPointZero;
        [glass lg_transformNativeContent:CGAffineTransformIdentity];
        glass.nativeContentOffset = offset;
    }
    %orig;
    LGUpdateSettingsBarButtonStackGlass((UIView *)self);
}
%end

%hook _UIButtonBarButton
- (void)configureFromBarItem:(UIBarButtonItem *)item withAppearanceDelegate:(id)delegate {
    %orig;
    NSString *action = NSStringFromSelector(item.action).lowercaseString;
    objc_setAssociatedObject(self, kLGNavigationUndoRedoKey,
        @([action containsString:@"undo"] || [action containsString:@"redo"]),
        OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [((UIView *)self).superview setNeedsLayout];
}
- (void)setHighlighted:(BOOL)highlighted {
    %orig;
    LGSettingsBarButtonPhysicsView *glass =
        objc_getAssociatedObject(self, kLGSettingsBarButtonGlassKey);
    if (!glass.nativeBackContents.count) return;
    if (highlighted && !glass.isPressed)
        [glass handleTouchDownAtPoint:CGPointMake(CGRectGetMidX(glass.bounds), CGRectGetMidY(glass.bounds))];
    else if (!highlighted && glass.isPressed && ![(UIControl *)self isTracking])
        [glass handleTouchEnded];
}
- (void)setBackButtonMaskEnabled:(BOOL)enabled {
    %orig(gLGTextButtonsEnabled &&
          objc_getAssociatedObject(self, kLGSettingsBarButtonGlassKey) ? NO : enabled);
}
- (void)didMoveToWindow {
    %orig;
    LGReleaseDetachedBarButtonGlass((UIView *)self);
    LGUpdateSettingsBarButtonGlass((UIView *)self);
}
- (void)layoutSubviews {
    LGSettingsBarButtonPhysicsView *glass =
        objc_getAssociatedObject(self, kLGSettingsBarButtonGlassKey);
    if (glass.isPressed) return;
    %orig;
    LGUpdateSettingsBarButtonGlass((UIView *)self);
    if (objc_getAssociatedObject(self, kLGSettingsBarButtonStackGlassKey)) {
        NSValue *content = [NSValue valueWithCGRect:LGSettingsBarButtonContentFrame((UIView *)self)];
        if (![content isEqual:objc_getAssociatedObject(self, kLGBarButtonStackContentKey)]) {
            objc_setAssociatedObject(self, kLGBarButtonStackContentKey, content, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [((UIView *)self).superview setNeedsLayout];
        }
    }
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL tracking = %orig;
    LGSettingsBarButtonPhysicsView *glass = LGBarButtonTouchGlass((UIView *)self);
    if (tracking && glass && (glass.nativeMembers || !glass.isPressed))
        [glass handleTouchDownAtPoint:[touch locationInView:glass]];
    return tracking;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL tracking = %orig;
    LGSettingsBarButtonPhysicsView *glass = LGBarButtonTouchGlass((UIView *)self);
    if (glass) [glass handleTouchMovedToPoint:[touch locationInView:glass]];
    return tracking;
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event { %orig; LGEndBarButtonTouch((UIView *)self); }
- (void)cancelTrackingWithEvent:(UIEvent *)event { %orig; LGEndBarButtonTouch((UIView *)self); }
%end

%hook _UITAMICAdaptorView
- (void)didMoveToWindow {
    %orig;
    LGReleaseDetachedBarButtonGlass((UIView *)self);
    LGUpdateSettingsBarButtonGlass((UIView *)self);
}
- (void)layoutSubviews {
    LGSettingsBarButtonPhysicsView *glass =
        objc_getAssociatedObject(self, kLGSettingsBarButtonGlassKey);
    if (glass.isPressed) return;
    %orig;
    LGUpdateSettingsBarButtonGlass((UIView *)self);
}
- (void)_geometryChanged:(void *)changes forAncestor:(id)ancestor {
    LGSettingsBarButtonPhysicsView *glass =
        objc_getAssociatedObject(self, kLGSettingsBarButtonGlassKey);
    if (glass.isPressed) return;
    %orig;
}
%end

static LGSettingsBarButtonPhysicsView *LGNavigationButtonTouchGlass(UIButton *button) {
    if (!gLGTextButtonsEnabled) return nil;
    UIView *unifiedButton = LGSafariUnifiedBarButtonHost(button);
    if (unifiedButton) return LGAttachedBarButtonGlass(unifiedButton);
    if (!LGNavigationBarOwner(button)) return nil;
    UIView *host = LGIsButtonBarStackView(button.superview) ? button :
        LGIsBarButtonWrapper(button.superview) ? button.superview : nil;
    if (!host) return nil;
    return objc_getAssociatedObject(host, kLGSettingsBarButtonStackGlassKey) ?:
           objc_getAssociatedObject(host, kLGSettingsBarButtonGlassKey);
}

static void LGEndNavigationButtonTouch(UIButton *button) {
    LGSettingsBarButtonPhysicsView *glass = LGNavigationButtonTouchGlass(button);
    [glass handleTouchEnded];
    [glass.nativeButton.superview setNeedsLayout];
}

%hook UIControl
- (void)setEnabled:(BOOL)enabled {
    %orig;
    if (!gLGTextButtonsEnabled) return;
    UIView *host = LGIsBarButtonWrapper(self.superview) ? self.superview : (UIView *)self;
    if (!LGIsButtonBarStackView(host.superview) || !LGNavigationLabelHasGlass(host)) return;
    LGColorSettingsBarButtonLabels(host);
    [host.superview setNeedsLayout];
}
%end

%hook UIButton
- (void)layoutSubviews {
    LGSettingsBarButtonPhysicsView *glass =
        objc_getAssociatedObject(self, kLGSettingsBarButtonGlassKey);
    if (glass.isPressed && LGIsButtonBarStackView(self.superview)) return;
    BOOL centerContent = glass && !glass.isPressed && LGIsButtonBarStackView(self.superview);
    if (centerContent) {
        CGPoint offset = glass.nativeContentOffset;
        glass.nativeContentOffset = CGPointZero;
        [glass lg_transformNativeContent:CGAffineTransformIdentity];
        glass.nativeContentOffset = offset;
    }
    %orig;
    if (centerContent) {
        CGRect content = LGSettingsBarButtonContentFrame(self);
        if (!CGRectIsNull(content)) LGCenterSettingsBarButtonContent(glass, content);
    }
}
- (void)didMoveToWindow {
    %orig;
    LGReleaseDetachedBarButtonGlass((UIView *)self);
    if (LGIsButtonBarStackView(self.superview)) LGUpdateSettingsBarButtonStackGlass(self.superview);
    else if (LGIsBarButtonWrapper(self.superview) && LGIsButtonBarStackView(self.superview.superview))
        LGUpdateSettingsBarButtonStackGlass(self.superview.superview);
}
- (void)setTintColor:(UIColor *)color {
    %orig(LGNavigationLabelHasGlass((UIView *)self) ? LGNavigationButtonColor(self) : color);
}
- (void)setTitleColor:(UIColor *)color forState:(UIControlState)state {
    BOOL recolor = (state == UIControlStateNormal || state == UIControlStateHighlighted) &&
        LGNavigationLabelHasGlass((UIView *)self);
    %orig(recolor ? LGNavigationButtonColor(self) : color, state);
}
- (void)setAttributedTitle:(NSAttributedString *)title forState:(UIControlState)state {
    %orig(LGNavigationLabelHasGlass((UIView *)self) ? LGNavigationLabelText(title, self) : title, state);
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL tracking = %orig;
    LGSettingsBarButtonPhysicsView *glass = LGNavigationButtonTouchGlass((UIButton *)self);
    if (tracking && glass) [glass handleTouchDownAtPoint:[touch locationInView:glass]];
    return tracking;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL tracking = %orig;
    LGSettingsBarButtonPhysicsView *glass = LGNavigationButtonTouchGlass((UIButton *)self);
    if (glass) [glass handleTouchMovedToPoint:[touch locationInView:glass]];
    return tracking;
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event { %orig; LGEndNavigationButtonTouch((UIButton *)self); }
- (void)cancelTrackingWithEvent:(UIEvent *)event { %orig; LGEndNavigationButtonTouch((UIButton *)self); }
%end

%hook UIImageView
- (void)setTintColor:(UIColor *)color {
    BOOL recolor = self.image.renderingMode != UIImageRenderingModeAlwaysOriginal &&
        LGNavigationLabelHasGlass((UIView *)self);
    %orig(recolor ? LGNavigationButtonColor(self) : color);
}
%end

%hook _UIModernBarButton
- (void)layoutSubviews {
    %orig;
    for (UIView *parent = ((UIView *)self).superview; parent; parent = parent.superview) {
        LGSettingsBarButtonPhysicsView *glass =
            objc_getAssociatedObject(parent, kLGSettingsBarButtonGlassKey);
        if ([glass.nativeBackContents objectForKey:(UIView *)self]) {
            ((UIView *)self).layer.opacity = 0.0;
            break;
        }
        if (glass && !glass.isPressed) {
            [glass lg_transformNativeContent:CGAffineTransformIdentity];
            break;
        }
    }
}
%end

%hook UIButtonLabel
- (void)setAttributedText:(NSAttributedString *)text {
    %orig(LGNavigationLabelHasGlass((UIView *)self) ? LGNavigationLabelText(text, (UIView *)self) : text);
}
- (BOOL)_textColorFollowsTintColor {
    return LGNavigationLabelHasGlass((UIView *)self) ? YES : %orig;
}
- (void)_updateTextColorWithFallbackColorIfNeeded {
    %orig;
    static BOOL applyingColor = NO;
    UILabel *label = (UILabel *)self;
    if (applyingColor || !LGNavigationLabelHasGlass(label) ||
        [label.textColor isEqual:LGNavigationButtonColor(label)]) return;
    applyingColor = YES;
    @try { label.textColor = LGNavigationButtonColor(label); }
    @finally { applyingColor = NO; }
}
%end


%end

%group LiquidAssSafariUnifiedTextButtons
static void LGUpdateSafariUnifiedButton(UIView *button) {
    if (LGSafariUnifiedBarButtonContainer(button.superview))
        LGUpdateSettingsBarButtonStackGlass(button.superview);
    else
        LGUpdateSettingsBarButtonGlass(button);
}

%hook SFUnifiedBarButtonView
- (void)setEnabled:(BOOL)enabled {
    %orig;
    if ([((UIView *)self).accessibilityIdentifier isEqualToString:@"ForwardButton"])
        [((UIView *)self) setHidden:!enabled];
}
- (void)setHidden:(BOOL)hidden {
    %orig;
    UIView *container = ((UIView *)self).superview;
    if (LGSafariUnifiedBarButtonContainer(container))
        LGUpdateSettingsBarButtonStackGlass(container);
}
- (void)didMoveToWindow {
    %orig;
    LGReleaseDetachedBarButtonGlass((UIView *)self);
    LGUpdateSafariUnifiedButton((UIView *)self);
}
- (void)layoutSubviews {
    LGSettingsBarButtonPhysicsView *glass =
        objc_getAssociatedObject(self, kLGSettingsBarButtonGlassKey);
    if (glass.isPressed) return;
    %orig;
    LGUpdateSafariUnifiedButton((UIView *)self);
}
%end
%end

static void LGRefreshVisibleGlobalControlsInView(UIView *view, BOOL settingsControls) {
    Class barButtonClass = NSClassFromString(@"_UIButtonBarButton");
    Class stackClass = NSClassFromString(@"_UIButtonBarStackView");
    if (stackClass && [view isKindOfClass:stackClass]) {
        LGUpdateSettingsBarButtonStackGlass(view);
    } else if ((barButtonClass && [view isKindOfClass:barButtonClass]) ||
               LGIsBarButtonWrapper(view) ||
               ([view isKindOfClass:UIButton.class] && LGIsButtonBarStackView(view.superview))) {
        LGUpdateSettingsBarButtonGlass(view);
    } else if (settingsControls && [view isKindOfClass:UISwitch.class] &&
        ![view isKindOfClass:LGPrefsLiquidSwitch.class]) {
        LGInstallSettingsSwitch((UISwitch *)view);
    } else if (settingsControls && [view isKindOfClass:UISegmentedControl.class]) {
        LGInstallSettingsSegment((UISegmentedControl *)view);
    } else if (settingsControls && [view isKindOfClass:UISlider.class] &&
               ![view isKindOfClass:LGPrefsLiquidSlider.class]) {
        LGInstallSettingsSlider((UISlider *)view);
    }
    for (UIView *subview in view.subviews) {
        LGRefreshVisibleGlobalControlsInView(subview, settingsControls);
    }
}

%ctor {
    NSString *bundleIdentifier = NSBundle.mainBundle.bundleIdentifier ?: @"";
    LGRefreshGlobalControlEnablement();
    %init(LiquidAssGlobalNavigationChrome);
    %init(LiquidAssGlobalTextButtons);
    if ([bundleIdentifier isEqualToString:@"com.apple.mobilesafari"] &&
        NSClassFromString(@"SFUnifiedBarButtonView"))
        %init(LiquidAssSafariUnifiedTextButtons);
    BOOL springBoard = [bundleIdentifier isEqualToString:@"com.apple.springboard"];
    if (!springBoard) {
        LGLog(@"global controls ctor bundle=%s enabled=%d",
              bundleIdentifier.UTF8String, gLGSettingsControlsEnabled);
        %init(LiquidAssGlobalControls);
    }

    lgObservePreferenceReload(^{
        LGRefreshGlobalControlEnablement();
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            LGRefreshVisibleGlobalControlsInView(window, !springBoard);
            LGScheduleNavigationFadeRefresh(window);
        }
        LGLog(@"global controls reload bundle=%s enabled=%d",
              bundleIdentifier.UTF8String, gLGSettingsControlsEnabled);
    });
}
