#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <TargetConditionals.h>
#import <notify.h>
#import "../Shared/LGSharedSupport.h"
#import "../Shared/LGClockGlassView.h"
#import "../Shared/LGGlassKit.h"
#import "../Shared/LGFramework.h"
#import "../LiquidAssPrefs/LGPrefsLiquidSlider.h"

@interface LGClockReplacementTimeView : UIView
@property (nonatomic, weak) UILabel *stockLabel;
@property (nonatomic) BOOL stockHidden;
@property (nonatomic, copy) NSString *renderedText;
@property (nonatomic) CGFloat renderedHeight;
@property (nonatomic) CGFloat renderedWidth;
@property (nonatomic) CGFloat renderedTop;
@property (nonatomic) CGFloat renderedWeight;
@property (nonatomic) CGFloat renderedSoftness;
@property (nonatomic, strong) LGClockGlassView *glass;
@end

@implementation LGClockReplacementTimeView
+ (Class)layerClass { return CAShapeLayer.class; }
- (void)dealloc {
    [self.glass invalidateField];
    [self.glass removeFromSuperview];
    self.stockLabel.hidden = self.stockHidden;
}
@end

static UIFont *LGClockPrototypeFont(void) {
    static UIFont *font;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
#if TARGET_OS_SIMULATOR
        NSString *path = @"/opt/simject/PreferenceBundles/LiquidAssPrefs.bundle/SFAdaptiveSoftNumeric-VF.otf";
#else
        NSString *path = jbroot(@"/Library/PreferenceBundles/LiquidAssPrefs.bundle/SFAdaptiveSoftNumeric-VF.otf");
#endif
        NSData *data = [NSData dataWithContentsOfFile:path];
        CGDataProviderRef provider = data.length
            ? CGDataProviderCreateWithCFData((__bridge CFDataRef)data) : NULL;
        CGFontRef graphics = provider ? CGFontCreateWithDataProvider(provider) : NULL;
        if (provider) CGDataProviderRelease(provider);
        if (!graphics) return;
        CTFontRef base = CTFontCreateWithGraphicsFont(graphics, 130.0, NULL, NULL);
        CGFontRelease(graphics);
        if (!base) return;
        NSArray *axes = CFBridgingRelease(CTFontCopyVariationAxes(base));
        NSDictionary *values = @{ @((uint32_t)'wght'): @750, @((uint32_t)'SOFT'): @60,
                                  @((uint32_t)'HGHT'): @100, @((uint32_t)'wdth'): @100 };
        NSMutableDictionary *variation = [NSMutableDictionary dictionary];
        for (NSDictionary *axis in axes) {
            NSNumber *identifier = axis[(id)kCTFontVariationAxisIdentifierKey];
            NSNumber *value = values[identifier];
            if (value) variation[identifier] = @(MIN(MAX(value.doubleValue,
                [axis[(id)kCTFontVariationAxisMinimumValueKey] doubleValue]),
                [axis[(id)kCTFontVariationAxisMaximumValueKey] doubleValue]));
        }
        if (variation.count == values.count) {
            CTFontDescriptorRef descriptor = CTFontDescriptorCreateWithAttributes(
                (__bridge CFDictionaryRef)@{(id)kCTFontVariationAttribute: variation});
            font = CFBridgingRelease(CTFontCreateCopyWithAttributes(base, 130.0, NULL, descriptor));
            CFRelease(descriptor);
        }
        CFRelease(base);
    });
    return font;
}

static void *kLGClockReplacementTimeKey = &kLGClockReplacementTimeKey;
static void *kLGClockEditorStateKey = &kLGClockEditorStateKey;
static void *kLGClockEditorFrameKey = &kLGClockEditorFrameKey;
static void *kLGClockEditorHandleKey = &kLGClockEditorHandleKey;
static void *kLGClockEditorMaterialHeightKey = &kLGClockEditorMaterialHeightKey;
static void *kLGClockCropHintCenterYKey = &kLGClockCropHintCenterYKey;
static BOOL gLGClockPosterProcess;
static BOOL gLGClockPosterBoard;
static void *kLGClockPosterInfoKey = &kLGClockPosterInfoKey;
static void *kLGClockPosterConfigurationKey = &kLGClockPosterConfigurationKey;
static NSString *const LGClockPosterProgressKey = @"dylv.liquidass.clock.resizeProgress";
static void *kLGClockPendingProgressKey = &kLGClockPendingProgressKey;
static void *kLGClockSourceUserInfoKey = &kLGClockSourceUserInfoKey;
static NSNumber *gLGClockSavedProgress;
static NSString *const LGClockPosterStyleKey = @"dylv.liquidass.clock.style";
static void *kLGClockPendingStyleKey = &kLGClockPendingStyleKey;
static NSString *const LGClockPosterWidgetPositionKey = @"dylv.liquidass.clock.widgetsAtTop";
static void *kLGClockPendingWidgetPositionKey = &kLGClockPendingWidgetPositionKey;
static NSDictionary *gLGClockSavedStyle;
static const char *LGClockWidgetLayoutNotification = "dylv.liquidass.clock.widget-layout";
static const char *LGClockWidgetAddNotification = "dylv.liquidass.clock.widget-add";
static const char *LGClockWidgetDragNotification = "dylv.liquidass.clock.widget-drag";
static int gLGClockWidgetDragToken = -1;

static void LGClockPublishWidgetFrame(CGRect frame, CGFloat upperTop, BOOL active) {
    static int token;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ notify_register_check(LGClockWidgetLayoutNotification, &token); });
    uint64_t value = active ? (1ULL << 63) |
        ((uint64_t)llround(MIN(2047.9375, MAX(0.0, upperTop)) * 16) << 48) |
        ((uint64_t)llround(MAX(0, frame.origin.y) * 16) << 24) |
        (uint64_t)llround(MAX(0, frame.size.height) * 16) : 0;
    static uint64_t previous = UINT64_MAX;
    if (value == previous) return;
    previous = value;
    notify_set_state(token, value);
    notify_post(LGClockWidgetLayoutNotification);
}

static CFTimeInterval LGClockWidgetPickerStart(BOOL publish) {
    static int token = -1;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ notify_register_check("dylv.liquidass.clock.widget-animation", &token); });
    CFTimeInterval now = CACurrentMediaTime();
    if (publish) {
        notify_set_state(token, (uint64_t)llround(now * 1000000.0));
        return now;
    }
    uint64_t value = 0;
    if (notify_get_state(token, &value) != NOTIFY_STATUS_OK) return now;
    CFTimeInterval start = value / 1000000.0;
    return start <= now && now - start < 0.5 ? start : now;
}

static void LGClockAnimateWidgetMove(UIView *view, CGPoint from, CFTimeInterval start) {
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:@"position"];
    move.fromValue = [NSValue valueWithCGPoint:from];
    move.toValue = [NSValue valueWithCGPoint:view.layer.position];
    move.beginTime = [view.layer convertTime:start fromLayer:nil];
    move.duration = 0.42;
    move.timingFunction = [CAMediaTimingFunction functionWithControlPoints:1.0 / 3.0 :1.0 :2.0 / 3.0 :1.0];
    [view.layer addAnimation:move forKey:@"lgWidgetPickerMove"];
}

static NSDictionary *LGClockValidatedStyle(id value) {
    if (![value isKindOfClass:NSDictionary.class]) return nil;
    NSNumber *mode = value[@"modern"], *weight = value[@"weight"];
    if (![mode isKindOfClass:NSNumber.class] || ![weight isKindOfClass:NSNumber.class] ||
        !isfinite(weight.doubleValue) || weight.doubleValue < 100 || weight.doubleValue > 1000) return nil;
    NSNumber *softness = value[@"softness"] ?: @60;
    if (![softness isKindOfClass:NSNumber.class] || !isfinite(softness.doubleValue) ||
        softness.doubleValue < 0 || softness.doubleValue > 100) return nil;
    return @{@"modern": @(mode.boolValue), @"weight": weight, @"softness": softness};
}

@interface NSObject (LGClockPosterConfiguration)
- (id)environment;
- (id)sourceContents;
- (id)targetConfiguration;
- (NSDictionary *)loadUserInfoWithError:(NSError **)error;
- (BOOL)storeUserInfo:(NSDictionary *)info error:(NSError **)error;
- (void)setHasUpdatedLookProperties:(BOOL)updated;
- (void)graphicComplicationContainerViewControllerDidTapAdd:(id)controller;
- (void)_updateAddComplicationsTapGestureAllowed;
- (BOOL)isFocused;
- (UIViewController *)presentedComplicationsGallery;
- (NSInteger)focusedElement;
@end

static id LGClockObjectIvar(id object, const char *name) {
    if (!object) return nil;
    Ivar variable = class_getInstanceVariable(object_getClass(object), name);
    return variable ? object_getIvar(object, variable) : nil;
}

static NSNumber *LGClockValidatedProgress(id value) {
    if (![value isKindOfClass:NSNumber.class]) return nil;
    double progress = [value doubleValue];
    return isfinite(progress) && progress >= 0.0 && progress <= 1.0 ? value : nil;
}

static NSNumber *LGClockValidatedWidgetPosition(id value) {
    if (![value isKindOfClass:NSNumber.class]) return nil;
    double position = [value doubleValue];
    return position == 0.0 || position == 1.0 ? value : nil;
}

static NSDictionary *LGClockConfigurationUserInfo(id configuration) {
    if (![configuration respondsToSelector:@selector(loadUserInfoWithError:)]) return nil;
    NSDictionary *info = [configuration loadUserInfoWithError:NULL];
    return [info isKindOfClass:NSDictionary.class] ? info : nil;
}

static UIView *LGClockPosterCell(UIView *view) {
    if (!gLGClockPosterBoard) return nil;
    while (view && ![NSStringFromClass(view.class) isEqualToString:@"PosterBoard.LockScreenPosterCollectionViewCell"])
        view = view.superview;
    return view;
}

static NSDictionary *LGClockPosterInfo(UIView *cell) {
    id pair = LGClockObjectIvar(cell, "posterPair");
    id configuration = LGClockObjectIvar(pair, "configuration");
    if (!configuration) return nil;
    if (objc_getAssociatedObject(cell, kLGClockPosterConfigurationKey) != configuration) {
        objc_setAssociatedObject(cell, kLGClockPosterConfigurationKey, configuration, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(cell, kLGClockPosterInfoKey,
            LGClockConfigurationUserInfo(configuration) ?: @{}, OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
    return objc_getAssociatedObject(cell, kLGClockPosterInfoKey);
}

@interface UIViewController (LGClockEditorLayout)
- (CGFloat)desiredDetent;
- (BOOL)isComplicationsRowConfigured;
- (NSInteger)focusedComplicationElement;
- (BOOL)isPresentingModalViewController;
- (BOOL)usesEditingLayout;
- (UIView *)timeReticleView;
- (UIView *)inlineComplicationReticleView;
- (UIView *)graphicComplicationsReticleView;
- (UIView *)graphicComplicationsEmptyView;
- (UIView *)timeGestureView;
- (UIScrollView *)scrollView;
@end

static void LGClockUpdateTime(UIView *timeView);
static void LGClockScheduleLayout(void);
static void LGClockLayoutEditor(UIViewController *controller);

static void LGClockUsePosterConfiguration(id configuration) {
    NSDictionary *info = LGClockConfigurationUserInfo(configuration);
    NSNumber *progress = LGClockValidatedProgress(info[LGClockPosterProgressKey]);
    NSDictionary *style = LGClockValidatedStyle(info[LGClockPosterStyleKey]);
    dispatch_block_t update = ^{
        gLGClockSavedProgress = progress;
        gLGClockSavedStyle = style;
        LGClockScheduleLayout();
    };
    if (NSThread.isMainThread) update();
    else dispatch_async(dispatch_get_main_queue(), update);
}

@interface LGClockResizeHandle : LGButtonView
@property (nonatomic, copy) void (^adjust)(CGFloat change);
@end

@implementation LGClockResizeHandle
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame title:@"" blurRadius:3.0];
    if (!self) return nil;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = @"Clock size";
    self.accessibilityTraits = UIAccessibilityTraitAdjustable;
    return self;
}
- (void)commonInitWithBlurRadius:(CGFloat)blurRadius {
    self.backgroundContainer = [[UIView alloc] initWithFrame:self.bounds];
    self.backgroundContainer.userInteractionEnabled = NO;
    [self addSubview:self.backgroundContainer];
    UIBezierPath *path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(14, 14)
        radius:16 startAngle:0 endAngle:M_PI_2 clockwise:YES];
    CGPathRef outline = CGPathCreateCopyByStrokingPath(path.CGPath, NULL, 12.0,
        kCGLineCapRound, kCGLineJoinRound, 0.0);
    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.path = outline;
    CALayer *arcMask = [CALayer layer];
    arcMask.frame = self.bounds;
    [arcMask addSublayer:mask];
    self.backgroundContainer.layer.mask = arcMask;
    LGBlurView *blur = [[LGBlurView alloc] initWithFrame:self.bounds blurRadius:blurRadius];
    [self.backgroundContainer addSubview:blur];
    LGVibranceView *vibrance = [[LGVibranceView alloc] initWithFrame:self.bounds saturation:2.2 contrast:1.08];
    vibrance.brightness = 0.30;
    [self.backgroundContainer addSubview:vibrance];
    self.innerGlowView = [[LGVibranceGlowView alloc] initWithFrame:self.bounds];
    self.innerGlowView.brightness = 0.30;
    self.innerGlowView.diameter = 150.0;
    [self.backgroundContainer addSubview:self.innerGlowView];
    CAShapeLayer *edge = [CAShapeLayer layer];
    edge.path = outline;
    edge.fillColor = UIColor.clearColor.CGColor;
    edge.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    edge.lineWidth = 0.5;
    [self.backgroundContainer.layer addSublayer:edge];
    CGPathRelease(outline);
}
- (void)unclipHierarchy {
    self.clipsToBounds = NO;
    self.layer.masksToBounds = NO;
}
- (void)updateShapeWithTransform:(CGAffineTransform)transform shiftX:(CGFloat)shiftX shiftY:(CGFloat)shiftY {
    self.backgroundContainer.transform = CGAffineTransformIdentity;
}
- (void)accessibilityIncrement { if (self.adjust) self.adjust(0.1); }
- (void)accessibilityDecrement { if (self.adjust) self.adjust(-0.1); }
@end

@interface LGClockEditorState : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIViewController *controller;
@property (nonatomic, strong) LGClockResizeHandle *handle;
@property (nonatomic) CGRect originalTimeFrame;
@property (nonatomic) CGRect originalInlineFrame;
@property (nonatomic) CGRect originalWidgetsFrame;
@property (nonatomic) CGRect originalGestureFrame;
@property (nonatomic, weak) UIView *originalEmptySuperview;
@property (nonatomic, weak) UIView *reticleMaterial;
@property (nonatomic) CGRect originalMaterialFrame;
@property (nonatomic) CGFloat leadingInset;
@property (nonatomic) CGFloat trailingInset;
@property (nonatomic, weak) UILabel *cropHint;
@property (nonatomic) CGRect originalCropHintFrame;
@property (nonatomic) BOOL installed;
@property (nonatomic) BOOL applying;
@property (nonatomic) BOOL scrollingEnabled;
@property (nonatomic) BOOL resizing;
@property (nonatomic, strong) UIPanGestureRecognizer *widgetPan;
@property (nonatomic, strong) UITapGestureRecognizer *widgetTap;
@property (nonatomic) CGRect widgetsFrame;
@property (nonatomic) BOOL widgetsAtTop;
@property (nonatomic) BOOL widgetPickerLayout;
@property (nonatomic) BOOL draggingWidgets;
@property (nonatomic) BOOL remoteWidgetDragging;
@property (nonatomic) CGFloat widgetDragTop;
@property (nonatomic) CGFloat widgetStartTop;
@property (nonatomic) BOOL widgetShrankClock;
@property (nonatomic) BOOL widgetAnimating;
@property (nonatomic) CGFloat widgetAnimationFrom;
@property (nonatomic) CGFloat widgetAnimationTarget;
@property (nonatomic) CFTimeInterval widgetAnimationStart;
@property (nonatomic) NSTimeInterval widgetAnimationDuration;
@property (nonatomic) CGFloat progress;
@property (nonatomic) BOOL clockAnimating;
@property (nonatomic) CGFloat clockAnimationFrom;
@property (nonatomic) CFTimeInterval clockAnimationStart;
@property (nonatomic) CGFloat startProgress;
@property (nonatomic) CGFloat minimumHeight;
@property (nonatomic) CGFloat maximumHeight;
@property (nonatomic, weak) id targetConfiguration;
@property (nonatomic) BOOL modern;
@property (nonatomic) CGFloat weight;
@property (nonatomic) CGFloat softness;
- (void)stageProgress;
- (void)stageWidgetPosition;
- (void)persistProgress;
- (void)drag:(UIPanGestureRecognizer *)gesture;
- (void)dragWidgetsWithState:(UIGestureRecognizerState)phase translation:(CGFloat)translation;
@end

@implementation LGClockEditorState
- (CGFloat)displayProgress {
    CGFloat target = self.widgetPickerLayout ? 0.0 : self.progress;
    if (!self.clockAnimating) return target;
    CGFloat time = MIN(1.0, MAX(0.0, (CACurrentMediaTime() - self.clockAnimationStart) / 0.42));
    if (time >= 1.0) self.clockAnimating = NO;
    CGFloat remaining = 1.0 - time;
    return target + (self.clockAnimationFrom - target) * remaining * remaining * remaining;
}
- (void)shrinkClock {
    self.clockAnimationFrom = [self displayProgress];
    self.clockAnimationStart = CACurrentMediaTime();
    self.clockAnimating = !UIAccessibilityIsReduceMotionEnabled() && self.clockAnimationFrom > 0.0;
    self.progress = 0.0;
    [self stageProgress];
    LGClockScheduleLayout();
}
- (void)layoutWidgetsWithDuration:(NSTimeInterval)duration {
    if (self.widgetAnimating && self.widgetAnimationDuration != duration) {
        self.widgetAnimationFrom = CGRectGetMinY(self.widgetsFrame);
        self.widgetAnimationStart = CACurrentMediaTime();
    }
    self.widgetAnimationDuration = duration;
    LGClockLayoutEditor(self.controller);
    LGClockScheduleLayout();
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (gesture == self.widgetTap && (self.controller.focusedComplicationElement == 2 ||
        self.controller.isPresentingModalViewController)) return NO;
    return CGRectContainsPoint(self.widgetsFrame, [touch locationInView:self.controller.view]);
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture {
    if (gesture == self.widgetTap) return !self.resizing && !self.draggingWidgets;
    CGPoint velocity = [(UIPanGestureRecognizer *)gesture velocityInView:self.controller.view];
    return !self.resizing && fabs(velocity.y) > fabs(velocity.x);
}
- (void)tapWidgets:(UITapGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateRecognized && self.modern)
        notify_post(LGClockWidgetAddNotification);
}
- (void)dragWidgets:(UIPanGestureRecognizer *)gesture {
    [self dragWidgetsWithState:gesture.state translation:[gesture translationInView:self.controller.view].y];
}
- (void)dragWidgetsWithState:(UIGestureRecognizerState)phase translation:(CGFloat)translation {
    UIViewController *controller = self.controller;
    if (!controller) return;
    if (phase == UIGestureRecognizerStateBegan) {
        self.draggingWidgets = YES;
        self.widgetShrankClock = NO;
        self.widgetStartTop = CGRectGetMinY(self.widgetsFrame);
        self.scrollingEnabled = controller.scrollView.scrollEnabled;
        controller.scrollView.scrollEnabled = NO;
    }
    self.widgetDragTop = self.widgetStartTop + translation;
    if (phase == UIGestureRecognizerStateEnded || phase == UIGestureRecognizerStateCancelled) {
        if (phase != UIGestureRecognizerStateCancelled && fabs(translation) >= 32.0)
            self.widgetsAtTop = translation < 0.0;
        if (self.widgetsAtTop && phase != UIGestureRecognizerStateCancelled) {
            if (self.progress > 0.0) [self shrinkClock];
            self.widgetShrankClock = YES;
        }
        if (phase == UIGestureRecognizerStateEnded) [self stageWidgetPosition];
        if (self.widgetShrankClock || phase == UIGestureRecognizerStateEnded) [self persistProgress];
        self.draggingWidgets = NO;
        controller.scrollView.scrollEnabled = self.scrollingEnabled;
        [self layoutWidgetsWithDuration:0.42];
    } else {
        [self layoutWidgetsWithDuration:0.26];
    }
    LGClockScheduleLayout();
}
- (void)persistProgress {
    id target = self.targetConfiguration;
    if (![target respondsToSelector:@selector(storeUserInfo:error:)]) return;
    NSError *error = nil;
    NSDictionary *info = [target loadUserInfoWithError:&error];
    if (error && !([error.domain isEqualToString:NSCocoaErrorDomain] &&
        (error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError))) {
        LGLog(@"[ClockPoster] cannot read target user info: %@", error);
        return;
    }
    if (info && ![info isKindOfClass:NSDictionary.class]) return;
    BOOL saved = [target storeUserInfo:info error:&error];
    LGLog(@"[ClockPoster] staged target progress=%.4f success=%d error=%@", self.progress, saved, error);
}
- (void)stageProgress {
    if (self.progress > 0.0) {
        self.clockAnimating = NO;
        if (self.widgetsAtTop) {
            self.widgetsAtTop = NO;
            [self layoutWidgetsWithDuration:0.42];
        }
    }
    if (!self.targetConfiguration) return;
    objc_setAssociatedObject(self.targetConfiguration, kLGClockPendingProgressKey,
        @(self.progress), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSDictionary *style = @{@"modern": @(self.modern), @"weight": @(self.weight), @"softness": @(self.softness)};
    NSCAssert(LGClockValidatedStyle(style), @"Clock editor style must stay within the font axes");
    objc_setAssociatedObject(self.targetConfiguration, kLGClockPendingStyleKey,
        style, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [self stageWidgetPosition];
}
- (void)stageWidgetPosition {
    if (!self.targetConfiguration) return;
    objc_setAssociatedObject(self.targetConfiguration, kLGClockPendingWidgetPositionKey,
        @(self.widgetsAtTop), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    id editor = LGClockObjectIvar(self.controller, "_editor");
    if ([editor respondsToSelector:@selector(setHasUpdatedLookProperties:)])
        [editor setHasUpdatedLookProperties:YES];
}
- (void)drag:(UIPanGestureRecognizer *)gesture {
    UIViewController *controller = self.controller;
    if (!controller) return;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.resizing = YES;
        self.progress = [self displayProgress];
        self.clockAnimating = NO;
        self.startProgress = self.progress;
        self.scrollingEnabled = controller.scrollView.scrollEnabled;
        controller.scrollView.scrollEnabled = NO;
    }
    CGFloat translation = [gesture translationInView:controller.view].y;
    self.progress = MIN(1.0, MAX(0.0, self.startProgress + translation /
        MAX(1.0, self.maximumHeight - self.minimumHeight)));
    [self stageProgress];
    if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled) {
        self.resizing = NO;
        controller.scrollView.scrollEnabled = self.scrollingEnabled;
        [self persistProgress];
    }
    LGClockLayoutEditor(controller);
    LGClockScheduleLayout();
}
@end

static UIViewController *LGClockEditorController(UIView *view) {
    if (!gLGClockPosterProcess) return nil;
    UIViewController *root = view.window.rootViewController;
    Class editor = NSClassFromString(@"PREditorCombinedRootViewController");
    return editor && [root isKindOfClass:editor] && root.usesEditingLayout ? root : nil;
}

static LGClockEditorState *LGClockEditorStateForController(UIViewController *controller) {
    LGClockEditorState *state = objc_getAssociatedObject(controller, kLGClockEditorStateKey);
    if (!state) {
        state = [LGClockEditorState new];
        state.controller = controller;
        objc_setAssociatedObject(controller, kLGClockEditorStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!state.targetConfiguration) {
        id editor = LGClockObjectIvar(controller, "_editor");
        id environment = [editor respondsToSelector:@selector(environment)] ? [editor environment] : nil;
        id source = [environment respondsToSelector:@selector(sourceContents)] ? [environment sourceContents] : nil;
        NSDictionary *info = LGClockConfigurationUserInfo(source);
        id target = [environment respondsToSelector:@selector(targetConfiguration)] ? [environment targetConfiguration] : nil;
        NSNumber *progress = LGClockValidatedProgress(objc_getAssociatedObject(target, kLGClockPendingProgressKey)) ?:
            LGClockValidatedProgress(info[LGClockPosterProgressKey]);
        state.progress = progress.doubleValue;
        NSNumber *position = LGClockValidatedWidgetPosition(objc_getAssociatedObject(target, kLGClockPendingWidgetPositionKey)) ?:
            LGClockValidatedWidgetPosition(info[LGClockPosterWidgetPositionKey]);
        state.widgetsAtTop = position.boolValue;
        NSDictionary *style = LGClockValidatedStyle(objc_getAssociatedObject(target, kLGClockPendingStyleKey)) ?:
            LGClockValidatedStyle(info[LGClockPosterStyleKey]);
        state.modern = style ? [style[@"modern"] boolValue] : YES;
        state.weight = style ? [style[@"weight"] doubleValue] : 750;
        state.softness = style ? [style[@"softness"] doubleValue] : 60;
        state.targetConfiguration = target;
        if (target) {
            objc_setAssociatedObject(target, kLGClockSourceUserInfoKey, info, OBJC_ASSOCIATION_COPY_NONATOMIC);
            objc_setAssociatedObject(target, kLGClockPendingProgressKey, progress, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(target, kLGClockPendingStyleKey, style, OBJC_ASSOCIATION_COPY_NONATOMIC);
            objc_setAssociatedObject(target, kLGClockPendingWidgetPositionKey, position, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    return state;
}

static NSHashTable<UIView *> *LGClockTimeViews(void) {
    static NSHashTable *views;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ views = NSHashTable.weakObjectsHashTable; });
    return views;
}

static UIView *LGClockFindView(UIView *root, Class target, NSUInteger *remaining) {
    if (!root || !target || !*remaining) return nil;
    --*remaining;
    if ([root isKindOfClass:target]) return root;
    for (UIView *child in root.subviews) {
        UIView *match = LGClockFindView(child, target, remaining);
        if (match) return match;
    }
    return nil;
}

static void LGClockRegisterEditorTimes(UIView *view, NSUInteger *remaining) {
    if (!view || !*remaining) return;
    --*remaining;
    if ([NSStringFromClass(view.class) isEqualToString:@"CSProminentTimeView"])
        [LGClockTimeViews() addObject:view];
    for (UIView *child in view.subviews) LGClockRegisterEditorTimes(child, remaining);
}

static void LGClockLayoutEditor(UIViewController *controller) {
    LGClockEditorState *state = LGClockEditorStateForController(controller);
    if (state.applying) return;
    state.applying = YES;
    UIView *timeBox = controller.timeReticleView;
    UIView *widgetsBox = controller.graphicComplicationsReticleView;
    if (!lgHostEnabled(@"Clock") || !controller.usesEditingLayout || !state.modern) {
        LGClockPublishWidgetFrame(CGRectZero, 0.0, NO);
        state.clockAnimating = NO;
        state.widgetPickerLayout = NO;
        state.widgetAnimating = NO;
        state.widgetsFrame = CGRectZero;
        if (state.remoteWidgetDragging) controller.scrollView.scrollEnabled = state.scrollingEnabled;
        state.remoteWidgetDragging = NO;
        state.draggingWidgets = NO;
        state.resizing = NO;
        if (state.installed) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            objc_setAssociatedObject(timeBox, kLGClockEditorFrameKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(timeBox, kLGClockEditorHandleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(controller.inlineComplicationReticleView, kLGClockEditorFrameKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(widgetsBox, kLGClockEditorFrameKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(state.reticleMaterial, kLGClockEditorMaterialHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(state.reticleMaterial, kLGClockEditorFrameKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            timeBox.frame = state.originalTimeFrame;
            controller.inlineComplicationReticleView.frame = state.originalInlineFrame;
            objc_setAssociatedObject(state.cropHint, kLGClockCropHintCenterYKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            state.cropHint.frame = state.originalCropHintFrame;
            [widgetsBox.layer removeAnimationForKey:@"lgWidgetPickerMove"];
            [controller.graphicComplicationsEmptyView.layer removeAnimationForKey:@"lgWidgetPickerMove"];
            widgetsBox.frame = state.originalWidgetsFrame;
            state.reticleMaterial.frame = state.originalMaterialFrame;
            timeBox.superview.frame = state.reticleMaterial.bounds;
            controller.timeGestureView.frame = state.originalGestureFrame;
            UIView *empty = controller.graphicComplicationsEmptyView;
            objc_setAssociatedObject(empty, kLGClockEditorFrameKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [state.originalEmptySuperview addSubview:empty];
            [state.handle removeFromSuperview];
            [controller.view removeGestureRecognizer:state.widgetPan];
            [controller.view removeGestureRecognizer:state.widgetTap];
            state.installed = NO;
            [CATransaction commit];
        }
        UIView *empty = controller.graphicComplicationsEmptyView;
        if (lgHostEnabled(@"Clock") && controller.usesEditingLayout &&
            state.originalEmptySuperview && empty.superview && widgetsBox.superview) {
            CGRect widgetFrame = [widgetsBox convertRect:widgetsBox.bounds toView:empty.superview];
            CGRect emptyFrame = (CGRect){CGPointMake(CGRectGetMidX(widgetFrame) - CGRectGetWidth(empty.bounds) * 0.5,
                CGRectGetMidY(widgetFrame) - CGRectGetHeight(empty.bounds) * 0.5), empty.bounds.size};
            objc_setAssociatedObject(empty, kLGClockEditorFrameKey, [NSValue valueWithCGRect:emptyFrame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [UIView performWithoutAnimation:^{ empty.frame = emptyFrame; }];
        } else objc_setAssociatedObject(empty, kLGClockEditorFrameKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        state.applying = NO;
        return;
    }
    if (!timeBox || !widgetsBox || !controller.inlineComplicationReticleView) {
        state.applying = NO;
        return;
    }
    if (!state.installed) {
        UIView *material = timeBox.superview.superview;
        if (![NSStringFromClass(material.class) isEqualToString:@"BSUIVibrancyEffectView"] ||
            !material.window || CGRectGetMinY(material.frame) <= 0.0 ||
            CGRectGetWidth(timeBox.bounds) <= 0.0) {
            state.applying = NO;
            return;
        }
        state.originalTimeFrame = timeBox.frame;
        state.originalInlineFrame = controller.inlineComplicationReticleView.frame;
        state.originalWidgetsFrame = widgetsBox.frame;
        state.originalGestureFrame = controller.timeGestureView.frame;
        state.originalEmptySuperview = controller.graphicComplicationsEmptyView.superview;
        state.reticleMaterial = material;
        state.originalMaterialFrame = state.reticleMaterial.frame;
        UIView *inlineBox = controller.inlineComplicationReticleView;
        CGRect inlineRect = [inlineBox convertRect:inlineBox.bounds toView:controller.view];
        state.leadingInset = CGRectGetMinX(inlineRect) - CGRectGetMinX(controller.view.bounds);
        state.trailingInset = CGRectGetMaxX(controller.view.bounds) - CGRectGetMaxX(inlineRect);
        state.handle = [[LGClockResizeHandle alloc] initWithFrame:CGRectMake(0, 0, 48, 48)];
        objc_setAssociatedObject(timeBox, kLGClockEditorHandleKey, state.handle, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        state.handle.alpha = timeBox.alpha;
        state.handle.hidden = timeBox.hidden;
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:state action:@selector(drag:)];
        pan.cancelsTouchesInView = NO;
        [state.handle addGestureRecognizer:pan];
        __weak LGClockEditorState *weakState = state;
        state.handle.adjust = ^(CGFloat change) {
            LGClockEditorState *current = weakState;
            if (!current) return;
            current.progress = MIN(1.0, MAX(0.0, current.progress + change));
            [current stageProgress];
            [current persistProgress];
            LGClockLayoutEditor(current.controller);
            LGClockScheduleLayout();
        };
        [controller.view addSubview:state.handle];
        state.widgetPan = [[UIPanGestureRecognizer alloc] initWithTarget:state action:@selector(dragWidgets:)];
        state.widgetPan.delegate = state;
        [controller.view addGestureRecognizer:state.widgetPan];
        state.widgetTap = [[UITapGestureRecognizer alloc] initWithTarget:state action:@selector(tapWidgets:)];
        state.widgetTap.delegate = state;
        [state.widgetTap requireGestureRecognizerToFail:state.widgetPan];
        [controller.view addGestureRecognizer:state.widgetTap];
        state.installed = YES;
    }
    BOOL pickerOpen = controller.focusedComplicationElement == 2 ||
        (state.widgetPickerLayout && controller.isPresentingModalViewController);
    BOOL pickerLayout = pickerOpen && !state.widgetsAtTop;
    BOOL openingPicker = pickerLayout && !state.widgetPickerLayout;
    CFTimeInterval pickerStart = openingPicker ? LGClockWidgetPickerStart(NO) : 0;
    CALayer *presentedWidgets = widgetsBox.layer.presentationLayer;
    CGPoint widgetsFrom = presentedWidgets ? presentedWidgets.position : widgetsBox.layer.position;
    if (!pickerLayout) [widgetsBox.layer removeAnimationForKey:@"lgWidgetPickerMove"];
    if (pickerLayout != state.widgetPickerLayout) {
        CGFloat current = [state displayProgress];
        state.widgetPickerLayout = pickerLayout;
        state.clockAnimationFrom = current;
        state.clockAnimationStart = openingPicker ? pickerStart : CACurrentMediaTime();
        state.clockAnimating = !UIAccessibilityIsReduceMotionEnabled() &&
            fabs(current - (pickerLayout ? 0.0 : state.progress)) > 0.001;
        state.widgetAnimationDuration = 0.42;
    }
    CGRect bounds = controller.view.bounds;
    UIView *inlineBox = controller.inlineComplicationReticleView;
    CGRect inlineRect = [inlineBox convertRect:inlineBox.bounds toView:controller.view];
    inlineRect.origin.x = CGRectGetMinX(bounds) + state.leadingInset;
    inlineRect.size.width = MAX(0.0, CGRectGetWidth(bounds) - state.leadingInset - state.trailingInset);
    CGFloat scale = CGRectGetWidth(bounds) / 430.0;
    CGFloat widgetHeight = MAX(86.0, state.originalWidgetsFrame.size.height);
    CGFloat widgetTop = CGRectGetMaxY(bounds) - controller.view.safeAreaInsets.bottom - 96.0 - widgetHeight;
    CGFloat clockTop = CGRectGetMaxY(inlineRect) + 5.0;
    state.minimumHeight = 94.70703125 * scale;
    state.maximumHeight = MAX(state.minimumHeight,
        MIN(381.373046875 * scale, widgetTop - clockTop - 30.0));
    if (!state.cropHint && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.PhotosUIPrivate.PhotosPosterProvider"]) {
        NSUInteger remaining = 16;
        UIView *overlay = LGClockObjectIvar(controller, "_contentOverlayView");
        state.cropHint = (UILabel *)LGClockFindView(overlay, UILabel.class, &remaining);
        state.originalCropHintFrame = state.cropHint.frame;
    }
    if (state.cropHint) {
        CGFloat hintY = (clockTop + state.maximumHeight + 20.0 + widgetTop) * 0.5;
        CGPoint center = [controller.view convertPoint:CGPointMake(CGRectGetMidX(bounds), hintY) toView:state.cropHint.superview];
        objc_setAssociatedObject(state.cropHint, kLGClockCropHintCenterYKey, @(center.y), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        state.cropHint.center = center;
    }
    CGFloat height = state.minimumHeight + [state displayProgress] * (state.maximumHeight - state.minimumHeight);
    CGRect clockRect = CGRectMake(inlineRect.origin.x, clockTop, inlineRect.size.width, height + 20.0);
    CGRect widgetsRect = CGRectMake(inlineRect.origin.x, widgetTop, inlineRect.size.width, widgetHeight);
    CGFloat upperWidgetTop = MIN(widgetTop, clockTop + state.minimumHeight + 20.0 + 8.0 * scale);
    if (state.draggingWidgets) widgetsRect.origin.y = MIN(widgetTop, MAX(upperWidgetTop, state.widgetDragTop));
    else if (state.widgetsAtTop || state.widgetPickerLayout) widgetsRect.origin.y = upperWidgetTop;
    CGRect widgetsDestination = widgetsRect;
    if (fabs(state.widgetAnimationTarget - widgetsRect.origin.y) > 0.001) {
        state.widgetAnimationFrom = CGRectGetMinY(state.widgetsFrame);
        state.widgetAnimationTarget = widgetsRect.origin.y;
        state.widgetAnimationStart = openingPicker ? pickerStart : CACurrentMediaTime();
        state.widgetAnimating = !CGRectIsEmpty(state.widgetsFrame) &&
            state.widgetAnimationDuration > 0.0 && !UIAccessibilityIsReduceMotionEnabled();
    }
    if (state.widgetAnimating) {
        CGFloat time = MIN(1.0, MAX(0.0, (CACurrentMediaTime() - state.widgetAnimationStart) / state.widgetAnimationDuration));
        CGFloat remaining = 1.0 - time;
        widgetsRect.origin.y += (state.widgetAnimationFrom - state.widgetAnimationTarget) * remaining * remaining * remaining;
        if (time >= 1.0) state.widgetAnimating = NO;
    }
    if (state.draggingWidgets && state.widgetDragTop < state.widgetStartTop &&
        state.progress > 0.0 && widgetsRect.origin.y <= CGRectGetMaxY(clockRect) + 4.0) {
        [state shrinkClock];
        state.widgetShrankClock = YES;
    }
    state.widgetsFrame = widgetsRect;
    LGClockPublishWidgetFrame(widgetsRect, upperWidgetTop, YES);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    UIView *material = state.reticleMaterial;
    CGRect materialFrame = material.frame;
    materialFrame.origin = state.originalMaterialFrame.origin;
    objc_setAssociatedObject(material, kLGClockEditorFrameKey, [NSValue valueWithCGRect:materialFrame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    material.frame = materialFrame;
    timeBox.superview.frame = material.bounds;
    CGRect localClock = [controller.view convertRect:clockRect toView:timeBox.superview];
    CGRect localInline = [controller.view convertRect:inlineRect toView:inlineBox.superview];
    CGRect renderedWidgets = state.widgetPickerLayout ? widgetsDestination : widgetsRect;
    CGRect localWidgets = [controller.view convertRect:renderedWidgets toView:widgetsBox.superview];
    objc_setAssociatedObject(timeBox, kLGClockEditorFrameKey, [NSValue valueWithCGRect:localClock], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(inlineBox, kLGClockEditorFrameKey, [NSValue valueWithCGRect:localInline], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(widgetsBox, kLGClockEditorFrameKey, [NSValue valueWithCGRect:localWidgets], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGFloat materialHeight = MAX(state.originalMaterialFrame.size.height, CGRectGetMaxY(localWidgets));
    if (state.widgetPickerLayout && state.widgetAnimating) {
        CGRect from = widgetsDestination;
        from.origin.y = state.widgetAnimationFrom;
        materialHeight = MAX(materialHeight,
            CGRectGetMaxY([controller.view convertRect:from toView:widgetsBox.superview]));
    }
    objc_setAssociatedObject(material, kLGClockEditorMaterialHeightKey, @(materialHeight), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    materialFrame.size.height = materialHeight;
    objc_setAssociatedObject(material, kLGClockEditorFrameKey, [NSValue valueWithCGRect:materialFrame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    material.frame = materialFrame;
    timeBox.superview.frame = material.bounds;
    timeBox.frame = localClock;
    inlineBox.frame = localInline;
    widgetsBox.frame = localWidgets;
    for (UIView *box in @[inlineBox, timeBox, widgetsBox]) {
        for (UIView *outline in box.subviews) outline.frame = box.bounds;
    }
    controller.timeGestureView.frame = clockRect;
    UIView *empty = controller.graphicComplicationsEmptyView;
    if (empty) {
        CALayer *presented = empty.layer.presentationLayer;
        CGPoint from = presented ? presented.position : empty.layer.position;
        from = [empty.superview convertPoint:from toView:controller.view];
        if (!pickerLayout) [empty.layer removeAnimationForKey:@"lgWidgetPickerMove"];
        if (empty.superview != controller.view) [controller.view addSubview:empty];
        CGRect emptyFrame = (CGRect){CGPointMake(CGRectGetMidX(renderedWidgets) - CGRectGetWidth(empty.bounds) * 0.5,
            CGRectGetMidY(renderedWidgets) - CGRectGetHeight(empty.bounds) * 0.5), empty.bounds.size};
        objc_setAssociatedObject(empty, kLGClockEditorFrameKey, [NSValue valueWithCGRect:emptyFrame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        empty.frame = emptyFrame;
        if (openingPicker) LGClockAnimateWidgetMove(empty, from, pickerStart);
    }
    if (openingPicker) LGClockAnimateWidgetMove(widgetsBox, widgetsFrom, pickerStart);
    CGRect handleFrame = CGRectMake(CGRectGetMaxX(clockRect) - 32.0,
                                    CGRectGetMaxY(clockRect) - 32.0, 48.0, 48.0);
    [UIView performWithoutAnimation:^{ state.handle.frame = handleFrame; }];
    [controller.view bringSubviewToFront:state.handle];
    [CATransaction commit];
    NSUInteger remaining = 350;
    LGClockRegisterEditorTimes(controller.view, &remaining);
    state.applying = NO;
    for (UIView *timeView in LGClockTimeViews().allObjects) LGClockUpdateTime(timeView);
}

static CGRect LGClockPresentedRect(UIView *view, UIView *target) {
    CALayer *source = view.layer.presentationLayer;
    CALayer *destination = target.layer.presentationLayer;
    if (source && destination)
        return [destination convertRect:source.bounds fromLayer:source];
    return [view convertRect:view.bounds toView:target];
}

static void LGClockUpdateDate(UIView *subtitle) {
    NSUInteger remaining = 16;
    UILabel *label = (UILabel *)LGClockFindView(subtitle, UILabel.class, &remaining);
    if (!label) return;
    static void *originalKey = &originalKey;
    static void *customKey = &customKey;
    NSString *lastCustom = objc_getAssociatedObject(label, customKey);
    if (label.text.length && ![label.text isEqualToString:lastCustom])
        objc_setAssociatedObject(label, originalKey, label.attributedText ?: label.text,
                                 OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (!lgHostEnabled(@"Clock") || !LG_prefBool(@"Lockscreen.Clock.DateFormat.Enabled", YES)) {
        if (lastCustom && [label.text isEqualToString:lastCustom]) {
            id original = objc_getAssociatedObject(label, originalKey);
            if ([original isKindOfClass:NSAttributedString.class]) label.attributedText = original;
            else if ([original isKindOfClass:NSString.class]) label.text = original;
        }
        objc_setAssociatedObject(label, customKey, nil, OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ formatter = [NSDateFormatter new]; });
    formatter.locale = NSLocale.autoupdatingCurrentLocale;
    formatter.timeZone = NSTimeZone.localTimeZone;
    NSString *format = LG_prefString(@"Lockscreen.Clock.DateFormat.Format", nil);
    formatter.dateFormat = format.length ? format :
        [NSDateFormatter dateFormatFromTemplate:@"EEE MMM d" options:0 locale:formatter.locale];
    NSString *text = [[formatter stringFromDate:NSDate.date] stringByReplacingOccurrencesOfString:@"," withString:@""];
    if (![label.text isEqualToString:text]) label.text = text;
    objc_setAssociatedObject(label, customKey, text, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

static void LGClockFindObstacles(UIView *root, UIView *timeView, BOOL visible,
                                CGFloat top, CGFloat *bottom, NSUInteger *remaining) {
    if (!root || !*remaining) return;
    --*remaining;
    CALayer *presented = root.layer.presentationLayer;
    visible = visible && !root.hidden && (presented ? presented.opacity : root.alpha) > 0.01;
    if (!visible) return;
    NSString *name = NSStringFromClass(root.class);
    if ([name isEqualToString:@"NCNotificationListCell"] ||
        [name isEqualToString:@"CSAdjunctItemView"] ||
        [name isEqualToString:@"NCNotificationListHeaderTitleView"] ||
        [name isEqualToString:@"NCNotificationListSectionRevealHintView"]) {
        CGRect rect = LGClockPresentedRect(root, timeView);
        if (rect.size.width > timeView.bounds.size.width * 0.5 &&
            rect.size.height >= 24.0 && CGRectGetMaxY(rect) > top &&
            CGRectGetMaxX(rect) > 0.0 && CGRectGetMinX(rect) < timeView.bounds.size.width) {
            *bottom = MIN(*bottom, CGRectGetMinY(rect) - 12.0);
        }
        return;
    }
    for (UIView *child in root.subviews)
        LGClockFindObstacles(child, timeView, visible, top, bottom, remaining);
}

static UIFont *LGClockSizedFont(CGFloat size, CGFloat height, CGFloat width, CGFloat weight, CGFloat softness) {
    UIFont *base = LGClockPrototypeFont();
    if (!base) return nil;
    NSDictionary *variation = @{ @((uint32_t)'wght'): @(weight), @((uint32_t)'SOFT'): @(softness),
        @((uint32_t)'HGHT'): @(height), @((uint32_t)'wdth'): @(width) };
    CTFontDescriptorRef descriptor = CTFontDescriptorCreateWithAttributes(
        (__bridge CFDictionaryRef)@{(id)kCTFontVariationAttribute: variation});
    UIFont *font = CFBridgingRelease(CTFontCreateCopyWithAttributes(
        (__bridge CTFontRef)base, size, NULL, descriptor));
    CFRelease(descriptor);
    return font;
}

static CGFloat LGClockAdvance(NSString *text, UIFont *font) {
    NSAttributedString *string = [[NSAttributedString alloc] initWithString:text
        attributes:@{NSFontAttributeName: font}];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)string);
    CGFloat advance = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CFRelease(line);
    return advance;
}

static UIFont *LGClockAdaptiveFont(NSString *text, CGFloat availableHeight,
                                  CGFloat availableWidth, CGFloat screenScale, CGFloat weight, CGFloat softness) {
    static const CGFloat samples[][3] = {
        {123.779297, 130.0, 100.0}, {139.666667, 133.08839, 114.5335},
        {168.0, 139.07511, 138.2346}, {269.666667, 162.79664, 207.4169},
        {299.666667, 167.13432, 227.559}, {337.666667, 170.27895, 254.8835},
        {367.666667, 171.50405, 277.9167}, {397.333333, 171.97152, 301.749},
        {407.869922, 172.0, 310.0}
    };
    CGFloat progress = MIN(1.0, MAX(0.0,
        (availableHeight / screenScale - 94.70703125) / (381.373046875 - 94.70703125)));
    CGFloat requested = 123.779297 + progress * (407.869922 - 123.779297);
    CGFloat size = 130.0, height = 100.0;
    for (NSUInteger index = 1; index < sizeof(samples) / sizeof(samples[0]); index++) {
        if (requested > samples[index][0]) continue;
        CGFloat fraction = (requested - samples[index - 1][0]) /
                           (samples[index][0] - samples[index - 1][0]);
        size = samples[index - 1][1] + fraction * (samples[index][1] - samples[index - 1][1]);
        height = samples[index - 1][2] + fraction * (samples[index][2] - samples[index - 1][2]);
        break;
    }
    static NSCache<NSString *, NSArray<NSNumber *> *> *widths;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ widths = [NSCache new]; widths.countLimit = 32; });
    NSString *key = [NSString stringWithFormat:@"%@|%.4f|%.4f|%.2f|%.2f", text, availableWidth, screenScale, weight, softness];
    NSArray<NSNumber *> *endpoints = [widths objectForKey:key];
    if (!endpoints) {
        CGFloat minimumAdvance = LGClockAdvance(text, LGClockSizedFont(130.0 * screenScale, 100.0, 100.0, weight, softness));
        NSMutableArray<NSNumber *> *solved = [NSMutableArray arrayWithCapacity:2];
        for (NSUInteger endpoint = 0; endpoint < 2; endpoint++) {
            CGFloat pointSize = endpoint ? 172.0 : 130.0;
            CGFloat axisHeight = endpoint ? 310.0 : 100.0;
            CGFloat targetWidth = endpoint ? availableWidth : MIN(availableWidth, minimumAdvance);
            CGFloat low = 60.0, high = 100.0;
            for (NSUInteger iteration = 0; iteration < 7; iteration++) {
                CGFloat width = (low + high) * 0.5;
                UIFont *font = LGClockSizedFont(pointSize * screenScale, axisHeight, width, weight, softness);
                if (LGClockAdvance(text, font) > targetWidth) high = width;
                else low = width;
            }
            [solved addObject:@((low + high) * 0.5)];
        }
        endpoints = solved;
        [widths setObject:endpoints forKey:key];
    }
    CGFloat widthProgress = (size - 130.0) / 42.0;
    CGFloat width = endpoints[0].doubleValue + widthProgress *
        (endpoints[1].doubleValue - endpoints[0].doubleValue);
    return LGClockSizedFont(size * screenScale, height, width, weight, softness);
}

static void LGClockUpdateTime(UIView *timeView) {
    LGClockReplacementTimeView *replacement =
        objc_getAssociatedObject(timeView, kLGClockReplacementTimeKey);
    UIViewController *editor = LGClockEditorController(timeView);
    UIView *posterCell = LGClockPosterCell(timeView);
    NSDictionary *posterInfo = posterCell ? LGClockPosterInfo(posterCell) : nil;
    NSDictionary *style = posterCell ? LGClockValidatedStyle(posterInfo[LGClockPosterStyleKey]) : gLGClockSavedStyle;
    NSNumber *progress = posterCell ? LGClockValidatedProgress(posterInfo[LGClockPosterProgressKey]) : gLGClockSavedProgress;
    BOOL eligible = editor || posterCell || [NSStringFromClass(timeView.window.class) isEqualToString:@"SBCoverSheetWindow"];
    BOOL attached = eligible;
    LGClockEditorState *editorState = editor ? LGClockEditorStateForController(editor) : nil;
    BOOL modern = editor ? editorState.modern : (!style || [style[@"modern"] boolValue]);
    CGFloat weight = editor ? editorState.weight : (style ? [style[@"weight"] doubleValue] : 750);
    CGFloat softness = editor ? editorState.softness : (style ? [style[@"softness"] doubleValue] : 60);
    if (editorState.resizing || editorState.clockAnimating) {
        CGRect onScreen = [timeView convertRect:timeView.bounds toView:timeView.window];
        if (!CGRectIntersectsRect(onScreen, timeView.window.bounds)) return;
    }
    if (eligible) [LGClockTimeViews() addObject:timeView];
    else [LGClockTimeViews() removeObject:timeView];
    if (!attached || !lgHostEnabled(@"Clock") || !modern) {
        [replacement.glass invalidateField];
        [replacement.glass removeFromSuperview];
        replacement.stockLabel.hidden = replacement.stockHidden;
        [replacement removeFromSuperview];
        objc_setAssociatedObject(timeView, kLGClockReplacementTimeKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    CALayer *presentedTimeLayer = timeView.layer.presentationLayer;
    CGFloat nativeAlpha = presentedTimeLayer ? presentedTimeLayer.opacity : timeView.alpha;
    if (!editor && (timeView.hidden || nativeAlpha <= 0.01)) {
        replacement.hidden = YES;
        replacement.glass.hidden = YES;
        return;
    }
    [LGClockTimeViews() addObject:timeView];
    Ivar labelIvar = class_getInstanceVariable(timeView.class, "_textLabel");
    id candidate = labelIvar ? object_getIvar(timeView, labelIvar) : nil;
    UILabel *label = [candidate isKindOfClass:UILabel.class] ? candidate : nil;
    NSString *text = label.attributedText.string.length ? label.attributedText.string : label.text;
    if (!label || !text.length || !LGClockPrototypeFont() || CGRectIsEmpty(timeView.bounds)) {
        replacement.stockLabel.hidden = replacement.stockHidden;
        replacement.hidden = YES;
        replacement.glass.hidden = YES;
        return;
    }
    UIView *dateOwner = timeView;
    NSString *ownerClass = (editor || posterCell) ? @"CSProminentDisplayView" : @"SBFLockScreenDateView";
    while (dateOwner && ![NSStringFromClass(dateOwner.class) isEqualToString:ownerClass])
        dateOwner = dateOwner.superview;
    NSUInteger remaining = 128;
    UIView *subtitle = LGClockFindView(dateOwner, NSClassFromString(@"CSProminentSubtitleDateView"), &remaining);
    LGClockUpdateDate(subtitle);
    remaining = 16;
    UIView *dateLabel = LGClockFindView(subtitle, UILabel.class, &remaining);
    CGFloat top = dateLabel ? CGRectGetMaxY(LGClockPresentedRect(dateLabel, timeView)) + 8.0 : 8.0;
    top = MAX(0.0, top);
    CGFloat screenScale = timeView.window.bounds.size.width / 430.0;
    CGFloat bottom = top + 381.373046875 * screenScale;
    UIView *viewport = posterCell ? dateOwner : timeView.window;
    CGRect windowRect = [timeView convertRect:viewport.bounds fromView:viewport];
    bottom = MIN(bottom, CGRectGetMaxY(windowRect) - 96.0);
    remaining = 400;
    if (!posterCell) LGClockFindObstacles(timeView.window, timeView, YES, top, &bottom, &remaining);
    CGFloat availableHeight = MAX(1.0, bottom - top);
    if (!editor && progress) {
        CGFloat minimum = 94.70703125 * screenScale;
        CGFloat maximum = 381.373046875 * screenScale;
        availableHeight = MIN(availableHeight,
            minimum + progress.doubleValue * (maximum - minimum));
    }
    if (editor) {
        LGClockEditorState *state = LGClockEditorStateForController(editor);
        top = CGRectGetMinY([editor.timeReticleView convertRect:editor.timeReticleView.bounds toView:timeView]) + 10.0;
        top = MAX(0.0, top);
        CGFloat minimum = state.minimumHeight > 0.0 ? state.minimumHeight : 94.70703125 * screenScale;
        CGFloat maximum = state.maximumHeight > 0.0 ? state.maximumHeight : 381.373046875 * screenScale;
        availableHeight = minimum + [state displayProgress] * (maximum - minimum);
    }
    CGFloat availableWidth = CGRectGetWidth(timeView.bounds);
    CGSize canvas = CGSizeMake(availableWidth, ceil(381.373046875 * screenScale + MAX(top, 32.0) + 16.0));
    if (!replacement) {
        replacement = [[LGClockReplacementTimeView alloc] initWithFrame:timeView.bounds];
        replacement.userInteractionEnabled = NO;
        replacement.stockLabel = label;
        replacement.stockHidden = label.hidden;
        [(dateOwner ?: timeView) addSubview:replacement];
        objc_setAssociatedObject(timeView, kLGClockReplacementTimeKey, replacement,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL canvasChanged = !CGSizeEqualToSize(replacement.bounds.size, canvas);
    if (!replacement.glass && dateOwner) {
        replacement.glass = [[LGClockGlassView alloc] initWithFrame:(CGRect){CGPointZero, canvas}];
        [dateOwner addSubview:replacement.glass];
    }
    CAShapeLayer *shape = (CAShapeLayer *)replacement.layer;
    BOOL textChanged = ![replacement.renderedText isEqualToString:text];
    BOOL geometryChanged = fabs(replacement.renderedHeight - availableHeight) > 1.0 / 64.0 ||
        fabs(replacement.renderedWidth - availableWidth) > 1.0 / 64.0 ||
        fabs(replacement.renderedTop - top) > 1.0 / 64.0 || canvasChanged;
    if (textChanged || geometryChanged || replacement.renderedWeight != weight || replacement.renderedSoftness != softness) {
        UIFont *font = LGClockAdaptiveFont(text, availableHeight, availableWidth, screenScale, weight, softness);
        NSAttributedString *string = [[NSAttributedString alloc] initWithString:text
            attributes:@{NSFontAttributeName: font}];
        CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)string);
        CGMutablePathRef path = CGPathCreateMutable();
        NSMutableArray *digitPaths = [NSMutableArray arrayWithCapacity:text.length];
        for (NSUInteger i = 0; i < text.length; i++)
            [digitPaths addObject:CFBridgingRelease(CGPathCreateMutable())];
        NSArray *runs = (__bridge NSArray *)CTLineGetGlyphRuns(line);
        for (id entry in runs) {
            CTRunRef run = (__bridge CTRunRef)entry;
            NSDictionary *attributes = (__bridge NSDictionary *)CTRunGetAttributes(run);
            CTFontRef runFont = (__bridge CTFontRef)attributes[(id)kCTFontAttributeName];
            for (CFIndex index = 0; index < CTRunGetGlyphCount(run); index++) {
                CGGlyph glyph;
                CGPoint position;
                CTRunGetGlyphs(run, CFRangeMake(index, 1), &glyph);
                CTRunGetPositions(run, CFRangeMake(index, 1), &position);
                CGPathRef outline = CTFontCreatePathForGlyph(runFont, glyph, NULL);
                if (outline) {
                    CGAffineTransform transform = CGAffineTransformMake(1, 0, 0, -1,
                                                                        position.x, -position.y);
                    CGPathAddPath(path, &transform, outline);
                    CFIndex character;
                    CTRunGetStringIndices(run, CFRangeMake(index, 1), &character);
                    if (character >= 0 && (NSUInteger)character < digitPaths.count)
                        CGPathAddPath((__bridge CGMutablePathRef)digitPaths[character], &transform, outline);
                    CGPathRelease(outline);
                }
            }
        }
        CGRect ink = CGPathGetPathBoundingBox(path);
        if (CGRectIsEmpty(ink) || CGRectIsInfinite(ink)) {
            CGPathRelease(path);
            CFRelease(line);
            label.hidden = replacement.stockHidden;
            replacement.hidden = YES;
            replacement.glass.hidden = YES;
            return;
        }
        CGFloat scale = MIN(1.0, MIN(availableWidth / ink.size.width,
                                    availableHeight / ink.size.height));
        CGAffineTransform placement = CGAffineTransformMake(scale, 0, 0, scale,
            (availableWidth - ink.size.width * scale) * 0.5 - ink.origin.x * scale,
            top - ink.origin.y * scale);
        CGPathRef placed = CGPathCreateCopyByTransformingPath(path, &placement);
        NSMutableArray *placedDigits = [NSMutableArray arrayWithCapacity:digitPaths.count];
        for (id digit in digitPaths)
            [placedDigits addObject:CFBridgingRelease(CGPathCreateCopyByTransformingPath(
                (__bridge CGPathRef)digit, &placement))];
        [replacement.glass setGlyphPath:placed canvasSize:canvas deferRendering:!textChanged];
        [replacement.glass transitionDigits:placedDigits text:text animated:
            textChanged && !geometryChanged && replacement.renderedWeight == weight &&
            replacement.renderedSoftness == softness &&
            !replacement.glass.hidden && replacement.glass.alpha > 0.01 &&
            !UIAccessibilityIsReduceMotionEnabled()];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [shape removeAnimationForKey:@"clockHeight"];
        shape.path = placed;
        [CATransaction commit];
        CGPathRelease(placed);
        CGPathRelease(path);
        CFRelease(line);
        replacement.renderedText = text;
        replacement.renderedHeight = availableHeight;
        replacement.renderedWidth = availableWidth;
        replacement.renderedTop = top;
        replacement.renderedWeight = weight;
        replacement.renderedSoftness = softness;
        if (textChanged)
            NSLog(@"[LGClockStage3] replacement=%p top=%.2f available=%.2f ink=%@ font=%.2f",
                  replacement, top, availableHeight, NSStringFromCGRect(CGPathGetPathBoundingBox(shape.path)), font.pointSize);
    }
    CGRect ink = shape.path ? CGPathGetPathBoundingBox(shape.path) : CGRectZero;
    if (CGRectIsEmpty(ink) || CGRectIsInfinite(ink)) {
        label.hidden = replacement.stockHidden;
        replacement.hidden = YES;
        replacement.glass.hidden = YES;
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    replacement.transform = CGAffineTransformIdentity;
    CGRect glassRect = LGClockPresentedRect(timeView, dateOwner ?: timeView);
    CGFloat scaleX = glassRect.size.width / timeView.bounds.size.width;
    CGFloat scaleY = glassRect.size.height / timeView.bounds.size.height;
    replacement.bounds = (CGRect){CGPointZero, canvas};
    replacement.center = CGPointMake(glassRect.origin.x + canvas.width * scaleX * 0.5,
                                     glassRect.origin.y + canvas.height * scaleY * 0.5);
    replacement.transform = CGAffineTransformMakeScale(scaleX, scaleY);
    replacement.glass.bounds = (CGRect){CGPointZero, canvas};
    replacement.glass.center = CGPointMake(glassRect.origin.x + canvas.width * scaleX * 0.5,
                                            glassRect.origin.y + canvas.height * scaleY * 0.5);
    replacement.glass.transform = CGAffineTransformMakeScale(scaleX, scaleY);
    replacement.glass.hidden = NO;
    if (!editor) {
        replacement.hidden = timeView.hidden;
        replacement.alpha = nativeAlpha;
        replacement.glass.hidden = timeView.hidden;
        replacement.glass.alpha = nativeAlpha;
    }
    [replacement.glass ensureFieldOwnership];
    shape.fillColor = replacement.glass.fieldReady ? UIColor.clearColor.CGColor
        : [UIColor colorWithWhite:1.0 alpha:0.25].CGColor;
    if (editor) replacement.hidden = NO;
    label.hidden = YES;
    [CATransaction commit];
}

@interface LGClockLayoutDriver : NSObject
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic) CFTimeInterval deadline;
- (void)start;
@end

@implementation LGClockLayoutDriver
- (void)start {
    self.deadline = CACurrentMediaTime() + 0.35;
    if (self.displayLink) return;
    self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    NSInteger maximum = MIN(UIScreen.mainScreen.maximumFramesPerSecond,
        MAX(1, LG_prefInteger(@"Clock.FPS", UIScreen.mainScreen.maximumFramesPerSecond)));
    self.displayLink.preferredFramesPerSecond = maximum;
    if (@available(iOS 15.0, *))
        self.displayLink.preferredFrameRateRange = CAFrameRateRangeMake(maximum, maximum, maximum);
    [self.displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)tick:(CADisplayLink *)link {
    BOOL visible = NO;
    BOOL animating = NO;
    NSMutableSet *editors = [NSMutableSet set];
    for (UIView *timeView in LGClockTimeViews().allObjects) {
        UIViewController *editor = LGClockEditorController(timeView);
        if (!editor || [editors containsObject:editor]) continue;
        [editors addObject:editor];
        LGClockEditorState *state = LGClockEditorStateForController(editor);
        if (state.clockAnimating || state.widgetAnimating) {
            LGClockLayoutEditor(editor);
            animating |= state.clockAnimating || state.widgetAnimating;
        }
    }
    for (UIView *timeView in LGClockTimeViews().allObjects) {
        if (!timeView.window || timeView.window.hidden) continue;
        visible = YES;
        LGClockUpdateTime(timeView);
    }
    if (!visible || (!animating && link.timestamp >= self.deadline)) {
        [self.displayLink invalidate];
        self.displayLink = nil;
    }
}
@end

static void LGClockScheduleLayout(void) {
    if (!LGClockTimeViews().count) return;
    static LGClockLayoutDriver *driver;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ driver = [LGClockLayoutDriver new]; });
    [driver start];
}

@interface LGClockFontPanel : NSObject
@property (nonatomic, weak) UIViewController *picker;
@property (nonatomic, weak) LGClockEditorState *state;
@property (nonatomic, strong) UISegmentedControl *mode;
@property (nonatomic, strong) UIView *weightPanel;
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) UIButton *valueButton;
@property (nonatomic, strong) UISlider *softnessSlider;
@property (nonatomic, strong) UILabel *softnessLabel;
@property (nonatomic, strong) UIButton *softnessValueButton;
- (void)layout;
@end

@implementation LGClockFontPanel
- (instancetype)initWithPicker:(UIViewController *)picker {
    self = [super init];
    if (!self) return nil;
    UIViewController *root = picker.view.window.rootViewController;
    if (![root isKindOfClass:NSClassFromString(@"PREditorCombinedRootViewController")]) return nil;
    self.picker = picker;
    self.state = LGClockEditorStateForController(root);
    self.mode = [[UISegmentedControl alloc] initWithItems:@[@"Stock", @"iOS 26"]];
    self.mode.selectedSegmentIndex = self.state.modern ? 1 : 0;
    [self.mode addTarget:self action:@selector(changeMode:) forControlEvents:UIControlEventValueChanged];
    [picker.view addSubview:self.mode];
    self.weightPanel = [UIView new];
    self.weightPanel.layer.cornerRadius = 23.25;
    self.weightPanel.layer.cornerCurve = kCACornerCurveContinuous;
    self.weightPanel.clipsToBounds = YES;
    LGVibranceView *background = [[LGVibranceView alloc] initWithFrame:CGRectZero saturation:1.0 contrast:1.0];
    background.brightness = 0.1;
    background.userInteractionEnabled = NO;
    background.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.weightPanel addSubview:background];
    self.label = [UILabel new];
    self.label.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    self.label.textColor = UIColor.labelColor;
    self.label.text = @"Weight";
    [self.weightPanel addSubview:self.label];
    self.valueButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.valueButton.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:15.0 weight:UIFontWeightSemibold];
    self.valueButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    self.valueButton.accessibilityLabel = @"Edit clock weight";
    [self.valueButton addTarget:self action:@selector(editWeight:) forControlEvents:UIControlEventTouchUpInside];
    [self.weightPanel addSubview:self.valueButton];
    self.slider = [LGPrefsLiquidSlider new];
    self.slider.minimumValue = 100;
    self.slider.maximumValue = 1000;
    self.slider.value = self.state.weight;
    self.slider.accessibilityLabel = @"Clock weight";
    [self.slider addTarget:self action:@selector(changeWeight:) forControlEvents:UIControlEventValueChanged];
    [self.slider addTarget:self action:@selector(saveWeight:) forControlEvents:
        UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self.weightPanel addSubview:self.slider];
    self.softnessLabel = [UILabel new];
    self.softnessLabel.font = self.label.font;
    self.softnessLabel.textColor = UIColor.labelColor;
    self.softnessLabel.text = @"Softness";
    [self.weightPanel addSubview:self.softnessLabel];
    self.softnessValueButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.softnessValueButton.titleLabel.font = self.valueButton.titleLabel.font;
    self.softnessValueButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    self.softnessValueButton.accessibilityLabel = @"Edit clock softness";
    [self.softnessValueButton addTarget:self action:@selector(editWeight:) forControlEvents:UIControlEventTouchUpInside];
    [self.weightPanel addSubview:self.softnessValueButton];
    self.softnessSlider = [LGPrefsLiquidSlider new];
    self.softnessSlider.minimumValue = 0;
    self.softnessSlider.maximumValue = 100;
    self.softnessSlider.value = self.state.softness;
    self.softnessSlider.accessibilityLabel = @"Clock softness";
    [self.softnessSlider addTarget:self action:@selector(changeWeight:) forControlEvents:UIControlEventValueChanged];
    [self.softnessSlider addTarget:self action:@selector(saveWeight:) forControlEvents:
        UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self.weightPanel addSubview:self.softnessSlider];
    [picker.view addSubview:self.weightPanel];
    [self layout];
    return self;
}
- (void)layout {
    UIView *view = self.picker.view;
    UIView *native = LGClockObjectIvar(self.picker, "_rootStackView");
    native.hidden = self.state.modern;
    self.weightPanel.hidden = !self.state.modern;
    CGFloat width = CGRectGetWidth(view.bounds) - 48;
    self.mode.frame = CGRectMake(24, CGRectGetHeight(view.bounds) - view.safeAreaInsets.bottom - 48, width, 32);
    self.weightPanel.frame = CGRectMake(24, view.safeAreaInsets.top + 7, width, 208);
    self.weightPanel.subviews.firstObject.frame = self.weightPanel.bounds;
    self.label.frame = CGRectMake(14, 13, width - 108, 28);
    self.valueButton.frame = CGRectMake(width - 86, 5, 72, 44);
    NSString *value = [NSString stringWithFormat:@"%.0f", self.state.weight];
    if (![self.valueButton.currentTitle isEqualToString:value]) {
        [UIView performWithoutAnimation:^{
            [self.valueButton setTitle:value forState:UIControlStateNormal];
            [self.valueButton layoutIfNeeded];
        }];
    }
    self.valueButton.accessibilityValue = value;
    self.slider.frame = CGRectMake(14, 50, width - 28, 41);
    self.softnessLabel.frame = CGRectOffset(self.label.frame, 0, 104);
    self.softnessValueButton.frame = CGRectOffset(self.valueButton.frame, 0, 104);
    self.softnessSlider.frame = CGRectOffset(self.slider.frame, 0, 104);
    NSString *softness = [NSString stringWithFormat:@"%.0f", self.state.softness];
    if (![self.softnessValueButton.currentTitle isEqualToString:softness]) {
        [UIView performWithoutAnimation:^{
            [self.softnessValueButton setTitle:softness forState:UIControlStateNormal];
            [self.softnessValueButton layoutIfNeeded];
        }];
    }
    self.softnessValueButton.accessibilityValue = softness;
}
- (void)editWeight:(UIButton *)sender {
    UISlider *slider = sender == self.softnessValueButton ? self.softnessSlider : self.slider;
    UIAlertController *prompt = [UIAlertController alertControllerWithTitle:sender == self.softnessValueButton ? @"Softness" : @"Weight"
        message:[NSString stringWithFormat:@"Enter a value from %.0f to %.0f.", slider.minimumValue, slider.maximumValue]
        preferredStyle:UIAlertControllerStyleAlert];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.keyboardType = UIKeyboardTypeDecimalPad;
        field.text = [NSString stringWithFormat:@"%.0f", slider.value];
        field.accessibilityLabel = slider.accessibilityLabel;
    }];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak LGClockFontPanel *weakSelf = self;
    __weak UIAlertController *weakPrompt = prompt;
    [prompt addAction:[UIAlertAction actionWithTitle:@"Apply" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        LGClockFontPanel *panel = weakSelf;
        NSNumberFormatter *formatter = [NSNumberFormatter new];
        formatter.numberStyle = NSNumberFormatterDecimalStyle;
        NSNumber *number = [formatter numberFromString:weakPrompt.textFields.firstObject.text];
        if (!panel || !number || !isfinite(number.doubleValue)) return;
        slider.value = MIN(slider.maximumValue, MAX(slider.minimumValue, number.doubleValue));
        [panel changeWeight:slider];
        [panel saveWeight:slider];
    }]];
    [self.picker presentViewController:prompt animated:YES completion:nil];
}
- (void)changeMode:(UISegmentedControl *)sender {
    self.state.modern = sender.selectedSegmentIndex == 1;
    [self.state stageProgress];
    [self.state persistProgress];
    LGClockLayoutEditor(self.state.controller);
    LGClockScheduleLayout();
    [self layout];
    if (@available(iOS 16.0, *)) {
        UISheetPresentationController *sheet = self.picker.navigationController.sheetPresentationController;
        __weak UIViewController *picker = self.picker;
        NSString *identifier = sheet.detents.firstObject.identifier ?: @"LGClockFontPicker";
        UISheetPresentationControllerDetent *detent = [UISheetPresentationControllerDetent
            customDetentWithIdentifier:identifier resolver:^CGFloat(id<UISheetPresentationControllerDetentResolutionContext> context) {
                return MIN(context.maximumDetentValue, [picker desiredDetent]);
            }];
        [UIView performWithoutAnimation:^{
            sheet.detents = @[detent];
            [sheet invalidateDetents];
            [picker.view.window layoutIfNeeded];
        }];
    }
}
- (void)changeWeight:(UISlider *)sender {
    if (sender == self.softnessSlider) self.state.softness = round(sender.value);
    else self.state.weight = round(sender.value);
    sender.accessibilityValue = [NSString stringWithFormat:@"%.0f", round(sender.value)];
    [self.state stageProgress];
    LGClockScheduleLayout();
    [self layout];
}
- (void)saveWeight:(UISlider *)sender {
    [self.state persistProgress];
}
@end

static void *kLGClockFontPanelKey = &kLGClockFontPanelKey;

%group LGClockStageOne

%hook CSProminentSubtitleDateView
- (void)layoutSubviews {
    %orig;
    LGClockUpdateDate((UIView *)self);
}
%end

%hook CSProminentTimeView
- (void)layoutSubviews {
    %orig;
    if (gLGClockPosterBoard) LGClockUpdateTime((UIView *)self);
    LGClockScheduleLayout();
}
- (void)setAlpha:(CGFloat)alpha {
    %orig;
    UIView *timeView = (UIView *)self;
    BOOL coverSheet = [NSStringFromClass(timeView.window.class) isEqualToString:@"SBCoverSheetWindow"];
    if (gLGClockPosterBoard || coverSheet) {
        LGClockUpdateTime(timeView);
        LGClockScheduleLayout();
    }
}
- (void)setHidden:(BOOL)hidden {
    %orig;
    UIView *timeView = (UIView *)self;
    if (gLGClockPosterBoard || [NSStringFromClass(timeView.window.class) isEqualToString:@"SBCoverSheetWindow"])
        LGClockUpdateTime(timeView);
}
- (void)didMoveToWindow {
    %orig;
    LGClockUpdateTime((UIView *)self);
}
- (void)setDate:(NSDate *)date {
    %orig(date);
    LGClockUpdateTime((UIView *)self);
}
%end

%hook SBFLockScreenDateView
- (void)didMoveToWindow {
    %orig;
    LGClockScheduleLayout();
}
- (void)layoutSubviews {
    %orig;
    LGClockScheduleLayout();
}
%end

%hook NCNotificationListView
- (void)layoutSubviews {
    %orig;
    LGClockScheduleLayout();
}
- (void)setContentOffset:(CGPoint)offset {
    %orig(offset);
    LGClockScheduleLayout();
}
%end

%hook NCNotificationListHeaderTitleView
- (void)didMoveToWindow {
    %orig;
    LGClockScheduleLayout();
}
- (void)layoutSubviews {
    %orig;
    LGClockScheduleLayout();
}
%end

%hook NCNotificationListSectionRevealHintView
- (void)didMoveToWindow {
    %orig;
    LGClockScheduleLayout();
}
- (void)layoutSubviews {
    %orig;
    LGClockScheduleLayout();
}
%end

%end

%group LGClockPosterEditor

%hook PREditingFontAndColorPickerViewController
- (void)viewDidLayoutSubviews {
    %orig;
    if (!lgHostEnabled(@"Clock")) return;
    LGClockFontPanel *panel = objc_getAssociatedObject(self, kLGClockFontPanelKey);
    if (!panel) {
        panel = [[LGClockFontPanel alloc] initWithPicker:(UIViewController *)self];
        objc_setAssociatedObject(self, kLGClockFontPanelKey, panel, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [panel layout];
}
- (CGFloat)desiredDetent {
    CGFloat native = %orig;
    if (!lgHostEnabled(@"Clock")) return native;
    UIViewController *picker = (UIViewController *)self;
    UIViewController *root = picker.viewIfLoaded.window.rootViewController;
    LGClockEditorState *state = root ? objc_getAssociatedObject(root, kLGClockEditorStateKey) : nil;
    if (state && !state.modern) return native + 60.0;
    return MAX(56.0, picker.viewIfLoaded.safeAreaInsets.top) + 7.0 + 208.0 + 16.0 + 32.0 + 16.0 +
        picker.viewIfLoaded.safeAreaInsets.bottom;
}
%end

%hook UILabel
- (void)setFrame:(CGRect)frame {
    NSNumber *centerY = objc_getAssociatedObject(self, kLGClockCropHintCenterYKey);
    if (centerY) frame.origin.y = centerY.doubleValue - frame.size.height * 0.5;
    %orig(frame);
}
- (void)setCenter:(CGPoint)center {
    NSNumber *centerY = objc_getAssociatedObject(self, kLGClockCropHintCenterYKey);
    if (centerY) center.y = centerY.doubleValue;
    %orig(center);
}
%end

%hook PRMutablePosterConfiguration
- (BOOL)storeUserInfo:(NSDictionary *)info error:(NSError **)error {
    NSNumber *progress = LGClockValidatedProgress(objc_getAssociatedObject(self, kLGClockPendingProgressKey));
    NSDictionary *style = LGClockValidatedStyle(objc_getAssociatedObject(self, kLGClockPendingStyleKey));
    NSNumber *position = LGClockValidatedWidgetPosition(objc_getAssociatedObject(self, kLGClockPendingWidgetPositionKey));
    if (!progress && !style && !position) return %orig(info, error);
    if (info && ![info isKindOfClass:NSDictionary.class]) return %orig(info, error);
    NSDictionary *source = objc_getAssociatedObject(self, kLGClockSourceUserInfoKey);
    NSMutableDictionary *merged = [(info ?: source ?: @{}) mutableCopy];
    if (progress) merged[LGClockPosterProgressKey] = progress;
    if (style) merged[LGClockPosterStyleKey] = style;
    if (position) merged[LGClockPosterWidgetPositionKey] = position;
    return %orig(merged, error);
}
- (BOOL)storeConfiguredProperties:(id)properties error:(NSError **)error {
    if (!%orig(properties, error)) return NO;
    NSNumber *progress = LGClockValidatedProgress(objc_getAssociatedObject(self, kLGClockPendingProgressKey));
    NSNumber *position = LGClockValidatedWidgetPosition(objc_getAssociatedObject(self, kLGClockPendingWidgetPositionKey));
    if (!progress && !objc_getAssociatedObject(self, kLGClockPendingStyleKey) && !position) return YES;
    NSDictionary *info = LGClockConfigurationUserInfo(self) ?:
        objc_getAssociatedObject(self, kLGClockSourceUserInfoKey);
    BOOL saved = [(id)self storeUserInfo:info error:error];
    LGLog(@"[ClockPoster] target save progress=%.4f success=%d", progress.doubleValue, saved);
    return saved;
}
%end

%hook PREditingReticleView
- (void)setAlpha:(CGFloat)alpha {
    %orig;
    UIView *handle = objc_getAssociatedObject(self, kLGClockEditorHandleKey);
    handle.alpha = alpha;
}
- (void)setHidden:(BOOL)hidden {
    %orig;
    UIView *handle = objc_getAssociatedObject(self, kLGClockEditorHandleKey);
    handle.hidden = hidden;
}
- (void)setFrame:(CGRect)frame {
    NSValue *desired = objc_getAssociatedObject(self, kLGClockEditorFrameKey);
    %orig(desired ? desired.CGRectValue : frame);
}
- (void)setBounds:(CGRect)bounds {
    NSValue *desired = objc_getAssociatedObject(self, kLGClockEditorFrameKey);
    if (desired) bounds.size = desired.CGRectValue.size;
    %orig(bounds);
}
- (void)setCenter:(CGPoint)center {
    NSValue *desired = objc_getAssociatedObject(self, kLGClockEditorFrameKey);
    if (desired) center = CGPointMake(CGRectGetMidX(desired.CGRectValue), CGRectGetMidY(desired.CGRectValue));
    %orig(center);
}
- (void)layoutSubviews {
    %orig;
    if (objc_getAssociatedObject(self, kLGClockEditorFrameKey)) {
        UIView *reticle = (UIView *)self;
        for (UIView *outline in reticle.subviews) outline.frame = reticle.bounds;
    }
}
%end

%hook BSUIVibrancyEffectView
- (void)setFrame:(CGRect)frame {
    NSNumber *height = objc_getAssociatedObject(self, kLGClockEditorMaterialHeightKey);
    NSValue *desired = objc_getAssociatedObject(self, kLGClockEditorFrameKey);
    if (height && desired) {
        frame.origin = desired.CGRectValue.origin;
        frame.size.height = height.doubleValue;
    } else if (desired) frame = desired.CGRectValue;
    %orig(frame);
}
- (void)setBounds:(CGRect)bounds {
    NSNumber *height = objc_getAssociatedObject(self, kLGClockEditorMaterialHeightKey);
    if (height) bounds.size.height = height.doubleValue;
    else {
        NSValue *desired = objc_getAssociatedObject(self, kLGClockEditorFrameKey);
        if (desired) bounds.size = desired.CGRectValue.size;
    }
    %orig(bounds);
}
- (void)setCenter:(CGPoint)center {
    NSValue *desired = objc_getAssociatedObject(self, kLGClockEditorFrameKey);
    if (desired) center = CGPointMake(CGRectGetMidX(desired.CGRectValue), CGRectGetMidY(desired.CGRectValue));
    %orig(center);
}
%end

%hook PREditorRootViewController
- (void)setPresentingModalViewController:(BOOL)presenting {
    %orig;
    if (LGClockEditorController(((UIViewController *)self).view) == (UIViewController *)self) {
        LGClockLayoutEditor((UIViewController *)self);
        LGClockScheduleLayout();
    }
}
- (void)setFocusedComplicationElement:(NSInteger)element {
    %orig;
    if (LGClockEditorController(((UIViewController *)self).view) == (UIViewController *)self) {
        LGClockLayoutEditor((UIViewController *)self);
        LGClockScheduleLayout();
    }
}
%end

%hook PREditorCombinedRootViewController
- (void)viewDidLayoutSubviews {
    %orig;
    LGClockLayoutEditor((UIViewController *)self);
    LGClockScheduleLayout();
}
- (void)updateReticlesIfNeeded {
    %orig;
    LGClockLayoutEditor((UIViewController *)self);
    LGClockScheduleLayout();
}
%end

%end

%group LGClockPosterSelection

%hook PBUIPosterViewController
- (void)viewDidLoad {
    %orig;
    LGClockUsePosterConfiguration(LGClockObjectIvar(self, "_configuration"));
}
- (void)updateConfiguration:(id)configuration {
    %orig(configuration);
    LGClockUsePosterConfiguration(LGClockObjectIvar(self, "_configuration"));
}
%end

%end

static NSHashTable<UIViewController *> *gLGClockWidgetControllers;
static int gLGClockWidgetLayoutToken;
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
    if ([addGestureView isKindOfClass:UIView.class]) {
        [(id)controller _updateAddComplicationsTapGestureAllowed];
        return;
    }
    UIViewController *child = LGClockObjectIvar(controller, "_graphicComplicationContainerViewController");
    if (![child isKindOfClass:UIViewController.class]) return;
    UIView *graphic = child.view;
    NSValue *original = objc_getAssociatedObject(graphic, kLGClockOriginalGraphicFrameKey);
    LGClockWidgetDragRelay *relay = objc_getAssociatedObject(graphic, kLGClockWidgetDragRelayKey);
    if (!(value & (1ULL << 63)) || !lgHostEnabled(@"Clock")) {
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
    CGFloat top = ((value >> 24) & 0xFFFFFF) / 16.0;
    CGFloat height = (value & 0xFFFFFF) / 16.0;
    if (height <= 0 || top + height > CGRectGetHeight(controller.view.bounds) + 1) return;
    CGRect frame = graphic.frame;
    CGPoint center = [controller.view convertPoint:CGPointMake(0, top + height * 0.5) toView:graphic.superview];
    frame.origin.y = center.y - CGRectGetHeight(frame) * 0.5;
    [UIView performWithoutAnimation:^{
        if (!CGRectEqualToRect(frame, graphic.frame)) graphic.frame = frame;
    }];
}

%group LGClockPosterWidgets

%hook PosterBoardLockScreenPosterCollectionViewCell
- (void)descriptorsDidChangeForDescriptorProvider:(id)provider {
    %orig;
    objc_setAssociatedObject(self, kLGClockPosterConfigurationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSUInteger remaining = 128;
    LGClockRegisterEditorTimes((UIView *)self, &remaining);
    LGClockScheduleLayout();
}
%end

%hook PREditingSceneViewController
- (void)setFocusedElement:(NSInteger)element {
    uint64_t value = 0;
    if (element == 2 && [(id)self focusedElement] != 2 && lgHostEnabled(@"Clock") &&
        notify_get_state(gLGClockWidgetLayoutToken, &value) == NOTIFY_STATUS_OK &&
        (value & (1ULL << 63))) LGClockWidgetPickerStart(YES);
    %orig;
}
- (void)_presentComplicationGallery {
    uint64_t value = 0;
    if (lgHostEnabled(@"Clock") &&
        notify_get_state(gLGClockWidgetLayoutToken, &value) == NOTIFY_STATUS_OK &&
        (value & (1ULL << 63)) && [(id)self presentedComplicationsGallery]) return;
    %orig;
}
- (BOOL)_shouldAllowAddComplicationsTapGesture {
    uint64_t value = 0;
    if (lgHostEnabled(@"Clock") &&
        notify_get_state(gLGClockWidgetLayoutToken, &value) == NOTIFY_STATUS_OK &&
        (value & (1ULL << 63))) return NO;
    return %orig;
}
- (void)viewDidLayoutSubviews {
    %orig;
    [gLGClockWidgetControllers addObject:(UIViewController *)self];
    LGClockApplyWidgetFrame((UIViewController *)self);
}
%end

%hook PRGraphicComplicationContainerViewController
- (void)setFocused:(BOOL)focused animationSettings:(id)settings {
    %orig;
    UIViewController *container = ((UIViewController *)self).parentViewController;
    if (!container || ![(id)container usesEditingLayout]) return;
    UIView *graphic = ((UIViewController *)self).view;
    if (!focused) [graphic.layer removeAnimationForKey:@"lgWidgetPickerMove"];
    LGClockApplyWidgetFrame(container);
    uint64_t value = 0;
    if (!focused || !lgHostEnabled(@"Clock") ||
        notify_get_state(gLGClockWidgetLayoutToken, &value) != NOTIFY_STATUS_OK ||
        !(value & (1ULL << 63))) return;
    CGFloat upperTop = ((value >> 48) & 0x7FFF) / 16.0;
    CGFloat height = (value & 0xFFFFFF) / 16.0;
    if (height <= 0 || upperTop + height > CGRectGetHeight(container.view.bounds) + 1 ||
        [graphic.layer animationForKey:@"lgWidgetPickerMove"]) return;
    CALayer *presented = graphic.layer.presentationLayer;
    CGPoint from = presented ? presented.position : graphic.center;
    CGPoint target = [container.view convertPoint:CGPointMake(0, upperTop + height * 0.5)
                                         toView:graphic.superview];
    target.x = graphic.center.x;
    if (fabs(from.y - target.y) <= 1.0) return;
    [UIView performWithoutAnimation:^{ graphic.center = target; }];
    LGClockAnimateWidgetMove(graphic, from, LGClockWidgetPickerStart(NO));
    [CATransaction flush];
}
- (void)_tapGestureRecognized:(UITapGestureRecognizer *)gesture {
    uint64_t value = 0;
    if (lgHostEnabled(@"Clock") &&
        notify_get_state(gLGClockWidgetLayoutToken, &value) == NOTIFY_STATUS_OK &&
        (value & (1ULL << 63))) {
        if (!((UIViewController *)self).view.subviews.count) return;
        UIViewController *container = ((UIViewController *)self).parentViewController;
        if (container && [(id)container usesEditingLayout]) {
            CGFloat top = ((value >> 24) & 0xFFFFFF) / 16.0;
            CGFloat height = (value & 0xFFFFFF) / 16.0;
            CGFloat touchY = [gesture locationInView:container.view].y;
            if (height <= 0 || touchY < top || touchY > top + height) return;
        }
    }
    %orig;
}
%end

%hook PRComplicationContainerViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *controller = (UIViewController *)self;
    if (!lgHostEnabled(@"Clock") || ![(id)self usesEditingLayout]) return;
    id child = LGClockObjectIvar(self, "_graphicComplicationContainerViewController");
    if (![child isKindOfClass:UIViewController.class]) return;
    UIView *graphic = ((UIViewController *)child).view;
    if (!objc_getAssociatedObject(graphic, kLGClockOriginalGraphicFrameKey))
        objc_setAssociatedObject(graphic, kLGClockOriginalGraphicFrameKey,
            [NSValue valueWithCGRect:graphic.frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [gLGClockWidgetControllers addObject:controller];
    LGClockApplyWidgetFrame(controller);
}
%end

%end

%ctor {
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    gLGClockPosterBoard = [bundle isEqualToString:@"com.apple.PosterBoard"];
    if (gLGClockPosterBoard) {
        notify_register_check(LGClockWidgetDragNotification, &gLGClockWidgetDragToken);
        gLGClockWidgetControllers = NSHashTable.weakObjectsHashTable;
        notify_register_dispatch(LGClockWidgetLayoutNotification, &gLGClockWidgetLayoutToken,
            dispatch_get_main_queue(), ^(int token) {
                for (UIViewController *controller in gLGClockWidgetControllers.allObjects)
                    LGClockApplyWidgetFrame(controller);
            });
        static int addToken;
        notify_register_dispatch(LGClockWidgetAddNotification, &addToken,
            dispatch_get_main_queue(), ^(int token) {
                if (!lgHostEnabled(@"Clock")) return;
                uint64_t value = 0;
                if (notify_get_state(gLGClockWidgetLayoutToken, &value) != NOTIFY_STATUS_OK ||
                    !(value & (1ULL << 63))) return;
                for (UIViewController *controller in gLGClockWidgetControllers.allObjects) {
                    if (!controller.view.window || controller.view.window.hidden || ![(id)controller usesEditingLayout]) continue;
                    id child = LGClockObjectIvar(controller, "_graphicComplicationContainerViewController");
                    if (child && [controller respondsToSelector:@selector(graphicComplicationContainerViewControllerDidTapAdd:)]) {
                        [(id)controller graphicComplicationContainerViewControllerDidTapAdd:child];
                        break;
                    }
                }
            });
        %init(LGClockPosterWidgets, PosterBoardLockScreenPosterCollectionViewCell = NSClassFromString(@"PosterBoard.LockScreenPosterCollectionViewCell"));
    }
    NSDictionary *extension = NSBundle.mainBundle.infoDictionary[@"NSExtension"];
    gLGClockPosterProcess = [extension[@"NSExtensionPointIdentifier"] isEqualToString:@"com.apple.posterkit.provider"];
    if (![bundle isEqualToString:@"com.apple.springboard"] && !gLGClockPosterProcess && !gLGClockPosterBoard) return;
    %init(LGClockStageOne);
    if (gLGClockPosterProcess) {
        %init(LGClockPosterEditor);
        notify_register_dispatch(LGClockWidgetDragNotification, &gLGClockWidgetDragToken,
            dispatch_get_main_queue(), ^(int token) {
                uint64_t value = 0;
                if (notify_get_state(token, &value) != NOTIFY_STATUS_OK) return;
                UIGestureRecognizerState phase = (UIGestureRecognizerState)(value >> 32);
                CGFloat translation = (int32_t)(uint32_t)value / 16.0;
                if (phase < UIGestureRecognizerStateBegan || phase > UIGestureRecognizerStateCancelled) return;
                for (UIView *timeView in LGClockTimeViews().allObjects) {
                    UIViewController *controller = LGClockEditorController(timeView);
                    if (!controller || controller.view.window.hidden) continue;
                    LGClockEditorState *state = objc_getAssociatedObject(controller, kLGClockEditorStateKey);
                    if (!state.installed || !state.modern ||
                        fabs(translation) > CGRectGetHeight(controller.view.bounds) * 4.0) continue;
                    if (phase == UIGestureRecognizerStateBegan && state.remoteWidgetDragging) {
                        [state dragWidgetsWithState:UIGestureRecognizerStateCancelled translation:0];
                        state.remoteWidgetDragging = NO;
                    }
                    if (!state.remoteWidgetDragging) {
                        if (state.draggingWidgets || phase == UIGestureRecognizerStateCancelled) return;
                        state.remoteWidgetDragging = YES;
                        [state dragWidgetsWithState:UIGestureRecognizerStateBegan translation:0];
                    }
                    if (phase != UIGestureRecognizerStateBegan)
                        [state dragWidgetsWithState:phase translation:translation];
                    if (phase == UIGestureRecognizerStateEnded || phase == UIGestureRecognizerStateCancelled)
                        state.remoteWidgetDragging = NO;
                    break;
                }
            });
    }
    else if (!gLGClockPosterBoard) { %init(LGClockPosterSelection); }
    LGObservePreferenceChanges(^{
        for (UIView *timeView in LGClockTimeViews().allObjects) {
            LGClockUpdateTime(timeView);
            LGClockReplacementTimeView *replacement = objc_getAssociatedObject(timeView, kLGClockReplacementTimeKey);
            [replacement.glass refreshAppearance];
        }
        LGClockScheduleLayout();
    });
    [NSNotificationCenter.defaultCenter addObserverForName:@"LGLiveBackdropViewFilterDidAttach"
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if ([note.object isKindOfClass:LGLiveBackdropView.class] &&
                ([((LGLiveBackdropView *)note.object).lgFilterType isEqualToString:@"dylv.liquidglass.clock"] ||
                 [((LGLiveBackdropView *)note.object).lgFilterType hasPrefix:@"dylv.liquidglass.clockeditor"]))
                LGClockScheduleLayout();
        }];
}
