#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <TargetConditionals.h>
#import <notify.h>
#import "../../Shared/LGSharedDefs.h"
#import "../../Shared/LGSharedUI.h"
#import "../../LiquidAssPrefs/LGPrefs.h"

// sizes are for a 430pt wide phone, narrower screens scale down
// never scale up or the ipad clock gets huge
static const CGFloat kLGClockReferenceWidth = 430.0;

// clock height on a 430pt phone, collapsed and full
static const CGFloat kLGClockMinimumHeight = 94.70703125, kLGClockMaximumHeight = 381.373046875;

static inline CGFloat LGClockReferenceScale(CGFloat screenWidth) {
    return MIN(screenWidth, kLGClockReferenceWidth) / kLGClockReferenceWidth;
}

@interface LGClockReplacementTimeView : UIView
@property (nonatomic, weak) UILabel *stockLabel;
@property (nonatomic) BOOL stockHidden;
@property (nonatomic, weak) UIView *stockTimeView;
@property (nonatomic) BOOL stockTimeHidden;
@property (nonatomic, weak) UIView *stockDateView;
@property (nonatomic) CGRect stockDateFrame;
- (void)restoreStockContent;
- (void)showStockContent;
@property (nonatomic, copy) NSString *renderedText;
@property (nonatomic) CGFloat renderedHeight;
@property (nonatomic) CGFloat renderedMaximumHeight;
@property (nonatomic) CGFloat renderedWidth;
@property (nonatomic) CGFloat renderedTop;
@property (nonatomic) CGFloat renderedWeight;
@property (nonatomic) CGFloat renderedSoftness;
@property (nonatomic, strong) LGClockGlassView *glass;
@end

@implementation LGClockReplacementTimeView
+ (Class)layerClass { return CAShapeLayer.class; }
- (void)restoreStockContent {
    self.stockLabel.hidden = self.stockHidden;
    self.stockTimeView.hidden = self.stockTimeHidden;
    self.stockDateView.frame = self.stockDateFrame;
}
- (void)showStockContent {
    [self restoreStockContent];
    self.hidden = YES;
    self.glass.hidden = YES;
}
- (void)dealloc {
    [self.glass invalidateField];
    [self.glass removeFromSuperview];
    [self restoreStockContent];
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
        if (!data.length) {
            LGLog(@"[ClockInject] font missing path=%@ process=%@ os=%@", path,
                NSProcessInfo.processInfo.processName, UIDevice.currentDevice.systemVersion);
            return;
        }
        CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
        CGFontRef graphics = CGFontCreateWithDataProvider(provider);
        CGDataProviderRelease(provider);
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
static BOOL gLGClockLocationWidgetTap;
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
static void LGClockRefreshSavedWidgets(void);
static void LGClockSetActiveWidgetInfo(NSDictionary *info);
@class LGClockEditorState;
static LGClockEditorState *gLGClockLiteState;
static void LGClockUpdateLiteEditor(void);
static void LGClockInstallLiteEditor(UIWindow *window);
static void LGClockLoadLegacyPreferences(void);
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

// widget row from LGClockPublishWidgetFrame, 0 if none
static int gLGClockWidgetLayoutToken;
static uint64_t LGClockActiveWidgetLayout(void) {
    uint64_t value = 0;
    if (!lgHostEnabled(@"Clock") || notify_get_state(gLGClockWidgetLayoutToken, &value) != NOTIFY_STATUS_OK) return 0;
    return value & (1ULL << 63) ? value : 0;
}
static CGFloat LGClockWidgetLayoutUpperTop(uint64_t layout) { return ((layout >> 48) & 0x7FFF) / 16.0; }
static CGFloat LGClockWidgetLayoutTop(uint64_t layout) { return ((layout >> 24) & 0xFFFFFF) / 16.0; }
static CGFloat LGClockWidgetLayoutHeight(uint64_t layout) { return (layout & 0xFFFFFF) / 16.0; }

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

static NSArray *LGClockColorComponents(UIColor *color, UITraitCollection *traits) {
    UIColor *resolved = [color resolvedColorWithTraitCollection:traits ?: LGMainScreen().traitCollection];
    CGFloat red, green, blue, alpha;
    if (![resolved getRed:&red green:&green blue:&blue alpha:&alpha]) return nil;
    return @[@(red), @(green), @(blue), @(alpha)];
}

@interface NSObject (LGClockPosterConfiguration)
- (CGFloat)estimatedHeight;
- (id)environment;
- (id)sourceContents;
- (id)targetConfiguration;
- (NSDictionary *)loadUserInfoWithError:(NSError **)error;
- (BOOL)storeUserInfo:(NSDictionary *)info error:(NSError **)error;
- (void)setHasUpdatedLookProperties:(BOOL)updated;
- (void)graphicComplicationContainerViewControllerDidTapAdd:(id)controller;
- (void)_updateAddComplicationsTapGestureAllowed;
- (void)_presentComplicationGallery;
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
        if (LGDebugLoggingEnabled()) {
            static NSString *lastColorLoad;
            NSString *signature = [NSString stringWithFormat:@"config=%p keys=%@", configuration, info.allKeys];
            if (![lastColorLoad isEqualToString:signature]) {
                lastColorLoad = signature;
                LGLog(@"[ClockColor] poster-load process=%@ %@", NSProcessInfo.processInfo.processName, signature);
            }
        }
        gLGClockSavedProgress = progress;
        gLGClockSavedStyle = style;
        LGClockSetActiveWidgetInfo(configuration ? (info ?: @{}) : nil);
        LGClockScheduleLayout();
    };
    if (NSThread.isMainThread) update();
    else dispatch_async(dispatch_get_main_queue(), update);
}

static BOOL LGClockIsLegacyDateView(UIView *view) {
    return !NSClassFromString(@"CSProminentTimeView") &&
        [view isKindOfClass:NSClassFromString(@"SBFLockScreenDateView")];
}

