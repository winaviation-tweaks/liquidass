#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"

@interface UIKeyboard : UIView
+ (UIKeyboard *)activeKeyboard;
+ (UIKeyboard *)activeKeyboardForScreen:(UIScreen *)screen;
- (BOOL)showPredictionBar;
- (void)updateLayout;
@end

@interface UIKBBackdropView : UIView
@end

@interface UIKBVisualEffectView : UIView
@end

@interface UIKBEdgeEffect : NSObject
- (NSUInteger)edges;
@end

@interface UIKBRenderGeometry : NSObject
@property (nonatomic) CGFloat roundRectRadius;
@end

@interface UIKeyboardLayoutStar : UIView
@end

static BOOL gLGKeyboardPredictionStateKnown;
static BOOL gLGKeyboardHasPredictionStrip;
static BOOL gLGKeyboardKeyplaneRefreshScheduled;
static __thread NSUInteger gLGKeyboardSizingDepth;
static const void *kLGKeyboardGlassKey = &kLGKeyboardGlassKey;
static const void *kLGKeyboardRequestedHiddenKey = &kLGKeyboardRequestedHiddenKey;
static NSHashTable<UIView *> *gLGKeyboardBackdrops;
static NSHashTable<UIView *> *gLGKeyboardVisualEffects;

static CGFloat LGKeyboardTopOverhang(void) {
    return fmin(60.0, fmax(0.0, LG_prefFloat(@"Keyboard.Overhang", LGKeyboardDefaultOverhang)));
}

static BOOL LGIsRemoteKeyboardWindow(UIWindow *window) {
    return [window isKindOfClass:NSClassFromString(@"UIRemoteKeyboardWindow")];
}

static id LGKeyboardSendObject(id target, NSString *name) {
    SEL selector = NSSelectorFromString(name);
    return [target respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(target, selector) : nil;
}

static UIKeyboard *LGActiveKeyboardForScreen(UIScreen *screen) {
    Class keyboardClass = NSClassFromString(@"UIKeyboard");
    if (screen && [keyboardClass respondsToSelector:@selector(activeKeyboardForScreen:)]) return [keyboardClass activeKeyboardForScreen:screen];
    return LGKeyboardSendObject(keyboardClass, @"activeKeyboard");
}

// the prediction strip already has enough room
static CGFloat LGKeyboardTopReserve(void) {
    if (!lgHostEnabled(@"Keyboard")) return 0.0;
    BOOL hasStrip = gLGKeyboardHasPredictionStrip;
    if (!gLGKeyboardPredictionStateKnown) {
        UIKeyboard *keyboard = LGActiveKeyboardForScreen(LGMainScreen());
        hasStrip = ![keyboard respondsToSelector:@selector(showPredictionBar)] || [keyboard showPredictionBar];
    }
    return hasStrip ? 0.0 : LGKeyboardTopOverhang();
}

// these call each other so only the outermost one adds it
static CGSize LGKeyboardSize(CGSize (^stock)(void)) {
    BOOL outermost = gLGKeyboardSizingDepth++ == 0;
    CGSize size = stock();
    gLGKeyboardSizingDepth--;
    if (outermost && size.height > 1.0) size.height += LGKeyboardTopReserve();
    return size;
}

static void LGKeyboardApplyLayoutOffset(UIView *layout) {
    CGFloat targetY = LGKeyboardTopReserve() * 0.5;
    CGRect frame = layout.frame;
    if (CGAffineTransformIsIdentity(layout.transform) && fabs(frame.origin.y - targetY) < 0.01) return;
    layout.transform = CGAffineTransformIdentity;
    frame.origin.y = targetY;
    layout.frame = frame;
}

static void LGKeyboardScheduleKeyplaneRefresh(void) {
    if (gLGKeyboardKeyplaneRefreshScheduled) return;
    gLGKeyboardKeyplaneRefreshScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gLGKeyboardKeyplaneRefreshScheduled = NO;
        Class implClass = NSClassFromString(@"UIKeyboardImpl");
        id impl = LGKeyboardSendObject(implClass, @"activeInstance") ?: LGKeyboardSendObject(implClass, @"sharedInstance");
        UIView *layout = LGKeyboardSendObject(impl, @"activeLayout");
        if ([layout isKindOfClass:UIView.class]) LGKeyboardApplyLayoutOffset(layout);
    });
}

static void LGKeyboardRefreshReportedGeometry(UIScreen *screen) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIKeyboard *keyboard = LGActiveKeyboardForScreen(screen);
        if (!keyboard) return;
        [keyboard invalidateIntrinsicContentSize];
        [keyboard setNeedsLayout];
        [keyboard.superview setNeedsLayout];
        [keyboard.window setNeedsLayout];
        if ([keyboard respondsToSelector:@selector(updateLayout)]) [keyboard updateLayout];
        [keyboard.window layoutIfNeeded];
        LGKeyboardScheduleKeyplaneRefresh();
    });
}

// font comes with the settings bundle
static NSString *LGKeyboardCompactFontName(void) {
    static NSString *postScriptName;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *file = @"PreferenceBundles/LiquidAssPrefs.bundle/SF-Compact-Display-Regular.otf";
        NSMutableArray<NSString *> *candidates = [NSMutableArray array];
        Dl_info info = {0};
        if (dladdr((const void *)&LGKeyboardCompactFontName, &info) && info.dli_fname) {
            NSString *folder = @(info.dli_fname).stringByDeletingLastPathComponent;
            for (; folder.length > 1 && candidates.count < 16; folder = folder.stringByDeletingLastPathComponent) {
                [candidates addObject:[folder stringByAppendingPathComponent:file]];
                [candidates addObject:[[folder stringByAppendingPathComponent:@"Library"] stringByAppendingPathComponent:file]];
            }
        }
        [candidates addObject:jbroot(@"/Library/PreferenceBundles/LiquidAssPrefs.bundle/SF-Compact-Display-Regular.otf")];
        NSString *fontPath = nil;
        for (NSString *candidate in candidates)
            if ([NSFileManager.defaultManager fileExistsAtPath:candidate]) { fontPath = candidate; break; }
        NSData *data = fontPath ? [NSData dataWithContentsOfFile:fontPath] : nil;
        CGDataProviderRef provider = data ? CGDataProviderCreateWithCFData((__bridge CFDataRef)data) : NULL;
        CGFontRef font = provider ? CGFontCreateWithDataProvider(provider) : NULL; // stays registered so no release
        CGDataProviderRelease(provider);
        if (font) {
            postScriptName = CFBridgingRelease(CGFontCopyPostScriptName(font));
            CTFontManagerRegisterGraphicsFont(font, NULL);
        }
        LGLog(@"[keyboard] compact font path=%@ font=%@", fontPath ?: @"(unavailable)", postScriptName ?: @"(unavailable)");
    });
    return postScriptName;
}

// so the setHidden: hook knows its us
static __unsafe_unretained UIView *sLGKeyboardOwnHide;

static void LGKeyboardSetStockHidden(UIView *stock, BOOL hidden) {
    sLGKeyboardOwnHide = stock;
    stock.hidden = hidden;
    sLGKeyboardOwnHide = nil;
}

static BOOL LGKeyboardRequestedHidden(UIView *stock) {
    return [objc_getAssociatedObject(stock, kLGKeyboardRequestedHiddenKey) boolValue];
}

static void LGRemoveKeyboardGlass(UIView *stock) {
    [(UIView *)objc_getAssociatedObject(stock, kLGKeyboardGlassKey) removeFromSuperview];
    objc_setAssociatedObject(stock, kLGKeyboardGlassKey, nil, OBJC_ASSOCIATION_ASSIGN);
    LGKeyboardSetStockHidden(stock, LGKeyboardRequestedHidden(stock));
}

static BOOL LGIsKeyboardBackdrop(UIView *view) {
    return isExactClass(view, @"UIKBBackdropView") && isExactClass(view.superview, @"UIKBInputBackdropView");
}

// one glass for the whole window, on the tallest backdrop
static void LGUpdateKeyboardGlass(UIView *stock) {
    if (!LGIsKeyboardBackdrop(stock)) return;
    if (!LGIsRemoteKeyboardWindow(stock.window) || !lgHostEnabled(@"Keyboard")) {
        LGRemoveKeyboardGlass(stock);
        return;
    }
    [gLGKeyboardBackdrops addObject:stock];
    NSMutableArray<UIView *> *backdrops = [NSMutableArray array];
    UIView *primary = stock;
    for (UIView *candidate in gLGKeyboardBackdrops.allObjects) {
        if (candidate.window != stock.window || !LGIsKeyboardBackdrop(candidate)) continue;
        [backdrops addObject:candidate];
        if (CGRectGetHeight(candidate.bounds) > CGRectGetHeight(primary.bounds)) primary = candidate;
    }
    UIView *container = primary.superview;
    BOOL hasPredictionStrip = NO;
    CGRect frame = CGRectNull;
    for (UIView *backdrop in backdrops) {
        if (backdrop != primary && CGRectGetHeight(backdrop.bounds) > 1.0) hasPredictionStrip = YES;
        frame = CGRectUnion(frame, [backdrop.superview convertRect:backdrop.frame toView:container]);
    }
    frame = CGRectIsEmpty(frame) ? primary.frame : CGRectIntegral(frame);
    if (!gLGKeyboardPredictionStateKnown || gLGKeyboardHasPredictionStrip != hasPredictionStrip) {
        gLGKeyboardPredictionStateKnown = YES;
        gLGKeyboardHasPredictionStrip = hasPredictionStrip;
        LGKeyboardRefreshReportedGeometry(stock.window.screen);
    }
    CGFloat keyboardHeight = CGRectGetHeight(LGActiveKeyboardForScreen(stock.window.screen).bounds);
    if (keyboardHeight > 1.0) frame.size.height += keyboardHeight + (hasPredictionStrip ? 0.0 : LGKeyboardTopOverhang());
    frame.size.height += 180.0;
    container.clipsToBounds = NO;
    if (!hasPredictionStrip) LGKeyboardScheduleKeyplaneRefresh();

    LGLiveBackdropView *glass = objc_getAssociatedObject(primary, kLGKeyboardGlassKey);
    if (!glass) {
        glass = LGCreateRegisteredGlass(frame, nil, @"Keyboard");
        if (!glass) return;
        glass.userInteractionEnabled = NO;
        objc_setAssociatedObject(primary, kLGKeyboardGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        lgTrackGlass(glass, @"Keyboard", nil);
    }
    if (glass.superview != container) [container addSubview:glass];
    CGFloat radius = fmin(60.0, fmax(0.0, LG_prefFloat(@"Keyboard.CornerRadius", LGKeyboardDefaultCornerRadius)));
    glass.frame = frame;
    glass.layer.cornerRadius = radius;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.clipsToBounds = YES;
    glass.lgShapeCornerRadius = radius;
    glass.lgShapeRect = glass.bounds;
    CALayer *outline = LGUpdateOutline(glass, radius);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    outline.hidden = LGGlassRimModeForFilterType(glass.lgFilterType) != LGGlassRimModeBorder;
    [CATransaction commit];
    glass.alpha = primary.alpha;
    glass.hidden = LGKeyboardRequestedHidden(primary);
    for (UIView *backdrop in backdrops) {
        if (backdrop != primary) LGRemoveKeyboardGlass(backdrop);
        LGKeyboardSetStockHidden(backdrop, YES);
    }
}

static void LGUpdateKeyboardVisualEffect(UIView *effectView) {
    if (effectView.window) LGKeyboardSetStockHidden(effectView, lgHostEnabled(@"Keyboard") || LGKeyboardRequestedHidden(effectView));
}

%group LGKeyboardHooks

%hook UIKBBackdropView
- (void)didMoveToWindow {
    %orig;
    if (LGIsRemoteKeyboardWindow(self.window)) {
        [gLGKeyboardBackdrops addObject:self];
        LGUpdateKeyboardGlass(self);
    } else {
        [gLGKeyboardBackdrops removeObject:self];
        LGRemoveKeyboardGlass(self);
    }
}
- (void)layoutSubviews {
    %orig;
    LGUpdateKeyboardGlass(self);
}
- (void)setFrame:(CGRect)frame {
    %orig;
    LGUpdateKeyboardGlass(self);
}
- (void)setBounds:(CGRect)bounds {
    %orig;
    LGUpdateKeyboardGlass(self);
}
- (void)setHidden:(BOOL)hidden {
    if (sLGKeyboardOwnHide == self) {
        %orig;
        return;
    }
    objc_setAssociatedObject(self, kLGKeyboardRequestedHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LGLiveBackdropView *glass = objc_getAssociatedObject(self, kLGKeyboardGlassKey);
    BOOL replaced = glass && lgHostEnabled(@"Keyboard") && LGIsRemoteKeyboardWindow(self.window);
    if (replaced) glass.hidden = hidden;
    %orig(replaced || hidden);
}
- (void)setAlpha:(CGFloat)alpha {
    %orig(alpha);
    ((UIView *)objc_getAssociatedObject(self, kLGKeyboardGlassKey)).alpha = alpha;
}
%end

%hook UIKBVisualEffectView
- (void)didMoveToWindow {
    %orig;
    [gLGKeyboardVisualEffects addObject:self];
    LGUpdateKeyboardVisualEffect(self);
}
- (void)layoutSubviews {
    %orig;
    LGUpdateKeyboardVisualEffect(self);
}
- (void)setHidden:(BOOL)hidden {
    if (sLGKeyboardOwnHide == self) {
        %orig;
        return;
    }
    objc_setAssociatedObject(self, kLGKeyboardRequestedHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig(hidden || lgHostEnabled(@"Keyboard"));
}
%end

%hook UIKBRenderer
- (void)renderEdgeEffect:(UIKBEdgeEffect *)effect withTraits:(id)traits {
    if (lgHostEnabled(@"Keyboard") && effect.edges == UIRectEdgeBottom) return;
    %orig(effect, traits);
}
- (void)renderBackgroundTraits:(id)traits allowCaching:(BOOL)allowCaching {
    UIKBRenderGeometry *geometry = nil;
    @try { geometry = [traits valueForKey:@"geometry"]; } @catch (__unused NSException *exception) {}
    BOOL changesRadius = lgHostEnabled(@"Keyboard") && [geometry respondsToSelector:@selector(roundRectRadius)] &&
        [geometry respondsToSelector:@selector(setRoundRectRadius:)];
    CGFloat stockRadius = changesRadius ? geometry.roundRectRadius : 0.0;
    if (changesRadius) geometry.roundRectRadius = fmin(23.0, fmax(0.0, LG_prefFloat(@"Keyboard.KeyRadius", LGKeyboardDefaultKeyRadius)));
    @try {
        %orig(traits, allowCaching);
    } @finally {
        if (changesRadius) geometry.roundRectRadius = stockRadius;
    }
}
%end

%hook UIKeyboard
- (void)layoutSubviews {
    %orig;
    LGKeyboardScheduleKeyplaneRefresh();
}
+ (CGSize)sizeForInterfaceOrientation:(NSInteger)orientation ignoreInputView:(BOOL)ignoreInputView {
    return LGKeyboardSize(^CGSize { return %orig(orientation, ignoreInputView); });
}
- (CGSize)intrinsicContentSize {
    return LGKeyboardSize(^CGSize { return %orig; });
}
%end

%hook UIKeyboardLayoutStar
- (void)layoutSubviews {
    %orig;
    LGKeyboardApplyLayoutOffset(self);
    LGKeyboardScheduleKeyplaneRefresh();
}
%end

%hook UIKBTextStyle
- (NSString *)fontName {
    NSString *stockName = %orig;
    if (!lgHostEnabled(@"Keyboard") || !LG_prefBool(@"Keyboard.CustomFont.Enabled", YES) ||
        [stockName rangeOfString:@"Keycaps" options:NSCaseInsensitiveSearch].location == NSNotFound) return stockName;
    return LGKeyboardCompactFontName() ?: stockName;
}
%end

%end

static void LGRefreshKeyboardImageCaches(void) {
    static NSArray *previous;
    NSArray *configuration = @[@(LG_globalEnabled()),
        @(LG_prefBool(@"Keyboard.Enabled", YES)),
        @(LG_prefFloat(@"Keyboard.KeyRadius", LGKeyboardDefaultKeyRadius)),
        @(LG_prefBool(@"Keyboard.CustomFont.Enabled", YES)),
        @"keycaps-without-bottom-edge"];
    BOOL changed = previous && ![previous isEqual:configuration];
    previous = configuration;
    void (^send)(id, NSString *) = ^(id target, NSString *name) {
        SEL selector = NSSelectorFromString(name);
        if ([target respondsToSelector:selector]) ((void (*)(id, SEL))objc_msgSend)(target, selector);
    };
    Class renderer = NSClassFromString(@"UIKBRenderer");
    if (changed) send(renderer, @"clearInternalCaches");
    if (!LGIsSpringBoardProcess()) return;
    NSString *statePath = jbroot(@"/var/mobile/Library/Caches/dylv.liquidass-keyboard-state.plist");
    if ([[NSArray arrayWithContentsOfFile:statePath] isEqual:configuration]) return;
    id cache = LGKeyboardSendObject(NSClassFromString(@"UIKeyboardCache"), @"sharedInstance");
    if (![cache respondsToSelector:NSSelectorFromString(@"purge")]) return;
    send(cache, @"purge");
    send(renderer, @"clearInternalCaches");
    BOOL saved = [configuration writeToFile:statePath atomically:YES];
    LGLog(@"[keyboard] key image cache purged configuration=%@ saved=%d", configuration, saved);
}

%ctor {
    NSString *extension = NSBundle.mainBundle.bundlePath.pathExtension;
    if (![@[ @"app", @"appex" ] containsObject:extension] && !LGIsSpringBoardProcess()) return;
    gLGKeyboardBackdrops = [NSHashTable weakObjectsHashTable];
    gLGKeyboardVisualEffects = [NSHashTable weakObjectsHashTable];
    %init(LGKeyboardHooks);
    dispatch_async(dispatch_get_main_queue(), ^{ LGRefreshKeyboardImageCaches(); });
    LGLog(@"[keyboard] ctor bundle=%@ backdrop=%d visualEffect=%d", NSBundle.mainBundle.bundleIdentifier ?: @"(nil)",
          NSClassFromString(@"UIKBBackdropView") != Nil, NSClassFromString(@"UIKBVisualEffectView") != Nil);
    lgObservePreferenceReload(^{
        static NSUInteger cacheGeneration;
        NSUInteger generation = ++cacheGeneration;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (generation == cacheGeneration) LGRefreshKeyboardImageCaches();
        });
        LGKeyboardRefreshReportedGeometry(LGMainScreen());
        for (UIView *stock in gLGKeyboardBackdrops.allObjects) LGUpdateKeyboardGlass(stock);
        for (UIView *effectView in gLGKeyboardVisualEffects.allObjects) LGUpdateKeyboardVisualEffect(effectView);
        LGKeyboardScheduleKeyplaneRefresh();
    });
}
