#pragma once

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

#import "LGSharedDefs.h"

// formerly LGSharedSupport.h
BOOL LGViewIsCarPlay(UIView *view);
// doesnt count the view itself
id LGAncestorOfClass(UIView *view, Class cls);
// return NO from the block to visit everything
UIView *LGFindDescendant(UIView *root, BOOL (^match)(UIView *view));
UIView *LGFindDescendantNamed(UIView *root, NSString *className);
BOOL LGViewIsRTL(UIView *view);
// always in front
CAShapeLayer *LGUpdateOutline(UIView *view, CGFloat cornerRadius);
BOOL LGViewIsInLiquidAssPrefs(UIView *view);
BOOL LGColorLooksTooDarkForAccent(UIColor *color);
UIColor *LGColorFromRGBAHex(NSString *hex);

// formerly LGLiquidMotion.h
#import <CoreGraphics/CoreGraphics.h>
#import <math.h>

static inline CGFloat LGLiquidBoundsProgress(CFTimeInterval elapsed, CFTimeInterval delay) {
    CGFloat t = MAX(0.0, elapsed - delay);
    if (t >= 0.30) return 1.0;
    CGFloat phase = 25.0 * t;
    return 1.0 - (1.0 + phase) * exp(-phase);
}

typedef struct {
    CGFloat centerX;
    CGFloat width;
    CGFloat height;
} LGLiquidRenderedState;

static inline LGLiquidRenderedState LGLiquidRenderedStateMake(CGFloat centerX, CGSize size) {
    LGLiquidRenderedState state;
    state.centerX = centerX;
    state.width = size.width;
    state.height = size.height;
    return state;
}

static inline void LGLiquidTapShape(CGFloat elapsed, CGFloat distance, CGFloat *values) {
    static const struct {
        CGFloat time;
        CGFloat values[6];
    } samples[] = {
        {0.00, {1.000, 1.000, 0.000, 1.000, 1.000, 1.000}},
        {0.05, {0.993, 1.005, 0.141, 0.859, 0.995, 1.004}},
        {0.10, {0.918, 1.061, 0.560, 0.440, 0.908, 1.068}},
        {0.15, {0.836, 1.118, 0.805, 0.195, 0.838, 1.121}},
        {0.20, {0.881, 1.060, 0.940, 0.060, 0.861, 1.093}},
        {0.25, {0.988, 0.930, 0.977, 0.023, 0.945, 1.003}},
        {0.28, {1.055, 0.855, 1.000, 0.011, 0.995, 0.954}},
        {0.33, {1.099, 0.816, 0.642, 0.361, 1.032, 0.930}},
        {0.37, {1.076, 0.859, 0.381, 0.621, 1.031, 0.941}},
        {0.45, {0.942, 1.037, 0.079, 0.922, 0.993, 1.002}},
        {0.55, {0.869, 1.148, 0.000, 0.990, 0.970, 1.036}},
        {0.75, {0.962, 1.053, 0.000, 1.000, 0.991, 1.011}},
        {0.95, {1.000, 1.000, 0.000, 1.000, 1.000, 1.000}},
        {1.10, {1.000, 1.000, 0.000, 1.000, 1.000, 1.000}},
    };
    const NSUInteger count = sizeof(samples) / sizeof(samples[0]);
    CGFloat blend = fmin(fmax((distance - 0.25) / 0.75, 0.0), 1.0);
    CGFloat interpolated[6];
    for (NSUInteger component = 0; component < 6; component++) {
        CGFloat sampleTime = component == 2 || component == 3
            ? elapsed * 0.28 / (0.25 + 0.03 * blend) : elapsed;
        NSUInteger index = 0;
        while (index + 2 < count && sampleTime > samples[index + 1].time) index++;
        NSUInteger previous = index > 0 ? index - 1 : index;
        NSUInteger following = MIN(index + 2, count - 1);
        CGFloat duration = samples[index + 1].time - samples[index].time;
        CGFloat progress = fmin(fmax((sampleTime - samples[index].time) / duration, 0.0), 1.0);
        CGFloat squared = progress * progress;
        CGFloat cubed = squared * progress;
        CGFloat start = samples[index].values[component];
        CGFloat end = samples[index + 1].values[component];
        CGFloat startSlope = index == 0 ? 0.0 :
            (end - samples[previous].values[component]) /
            (samples[index + 1].time - samples[previous].time);
        CGFloat endSlope = following == index + 1 ? 0.0 :
            (samples[following].values[component] - start) /
            (samples[following].time - samples[index].time);
        interpolated[component] = (2.0 * cubed - 3.0 * squared + 1.0) * start +
            (cubed - 2.0 * squared + progress) * duration * startSlope +
            (-2.0 * cubed + 3.0 * squared) * end +
            (cubed - squared) * duration * endSlope;
    }
    values[0] = interpolated[4] + (interpolated[0] - interpolated[4]) * blend;
    values[1] = interpolated[5] + (interpolated[1] - interpolated[5]) * blend;
    values[2] = fmin(fmax(interpolated[2], 0.0), 1.0);
    values[3] = fmin(fmax(interpolated[3], 0.0), 1.0);
}

static inline CGFloat LGLiquidSpringStep(CGFloat current,
                                         CGFloat target,
                                         CGFloat *velocity,
                                         CGFloat response,
                                         CGFloat dampingRatio,
                                         CGFloat dt) {
    CGFloat remaining = fmin(fmax(dt, 0.0), 1.0 / 30.0);
    while (remaining > 0.0) {
        CGFloat step = fmin(remaining, 1.0 / 120.0);
        CGFloat omega = 2.0 * M_PI / response;
        CGFloat acceleration =
            (target - current) * omega * omega -
            2.0 * dampingRatio * omega * (*velocity);
        *velocity += acceleration * step;
        current += *velocity * step;
        remaining -= step;
    }
    return current;
}

static inline CGFloat LGLensSpringStep(CGFloat current, CGFloat target, CGFloat *velocity, CGFloat dt) {
    CGFloat omega = 2.0 * M_PI / 0.25;
    CGFloat damping = 0.54;
    CGFloat decay = damping * omega;
    CGFloat dampedOmega = omega * sqrt(1.0 - damping * damping);
    CGFloat y = current - target;
    CGFloat c = (*velocity + decay * y) / dampedOmega;
    CGFloat t = fmin(fmax(dt, 0.0), 1.0 / 30.0);
    CGFloat angle = dampedOmega * t;
    CGFloat envelope = exp(-decay * t);
    CGFloat cosine = cos(angle), sine = sin(angle);
    CGFloat shape = y * cosine + c * sine;
    *velocity = envelope * (-decay * shape - y * dampedOmega * sine + c * dampedOmega * cosine);
    return target + envelope * shape;
}

static inline BOOL LGTraitsAreDark(UITraitCollection *traits) {
    return traits.userInterfaceStyle == UIUserInterfaceStyleDark;
}

// formerly LGLiveBackdropView.h
id LGGlassPreferenceValue(NSString *key);
void LGInvalidateGlassPreferenceCache(void);
NSString *LGFilterTypeForHostPrefix(NSString *prefix);

typedef NS_ENUM(NSInteger, LGGlassRimMode) {
    LGGlassRimModeNone,
    LGGlassRimModeBorder,
    LGGlassRimModeGlass,
};

LGGlassRimMode LGGlassRimModeForFilterType(NSString *filterType);

@interface LGLiveBackdropView : UIView

@property (nonatomic, copy) NSString *lgFilterType;
@property (nonatomic, readonly) CALayer *lgBackdropLayer;

@property (nonatomic) BOOL lgDefaultsToNoSpecular;
@property (nonatomic, copy) NSNumber *lgSpecularEnabledOverride;
@property (nonatomic, copy) NSNumber *lgSpecularOpacityOverride;
@property (nonatomic, copy) NSNumber *lgNativeBlurRadiusOverride;

- (instancetype)initWithFrame:(CGRect)frame groupName:(NSString *)groupName;

- (instancetype)initWithFrame:(CGRect)frame groupName:(NSString *)groupName
                   filterType:(NSString *)filterType;
@property (nonatomic, assign) CGRect lgShapeRect;
@property (nonatomic, assign) CGFloat lgShapeCornerRadius;

- (void)applyFilters;
- (void)lgAnimateBoundsFromSize:(CGSize)size cornerRadius:(CGFloat)radius spring:(CASpringAnimation *)spring;
- (void)lgInvalidateFilterContents;
- (BOOL)lgFilterAttached;

@property (nonatomic, assign) CGFloat lgBackdropZoom;
@end

void LGInjectGlassIntoMaterialGroupType(UIView *materialView, const void *assocKey,
                                        UIEdgeInsets outset, CGFloat cornerRadius,
                                        NSString *groupName, NSString *filterType);

void LGResyncGlassGeometry(UIView *materialView, const void *assocKey);
void LGRemoveGlassFromMaterial(UIView *materialView, const void *assocKey);

BOOL LGMaterialHasGlass(UIView *materialView, const void *assocKey);

@interface LGSelectionLensView : LGLiveBackdropView
@property (nonatomic, strong) LGLiveBackdropView *zoomView;
- (void)syncZoom;
- (void)moveToFront;
@end

// formerly LGFramework.h
@class LGVibranceGlowView;

NSArray *LGVibranceFilters(CGFloat saturation, CGFloat contrast);
CGFloat LGBlurRadiusWithLiquidity(CGFloat radius);
CGAffineTransform LGButtonDragTransform(CGPoint delta, CGSize size);
CGAffineTransform LGSurfaceDragTransform(CGPoint delta, CGSize size);
void LGInstallSurfaceMotion(UIView *view, UIView *touchHost, BOOL (^enabled)(void));
void LGUpdateSurfaceMotion(UIView *view, UIGestureRecognizer *gesture);
void LGSetSurfaceGlow(UIView *view, LGVibranceGlowView *glow);
void LGSetSurfacePressScale(UIView *view, CGFloat scale);
void LGSetSurfacePressHandler(UIView *view, void (^handler)(BOOL pressed));
BOOL LGSurfaceMotionIsTracking(UIView *view);
LGLiveBackdropView *LGFindSurfaceGlass(UIView *view);
void LGRemoveSurfaceMotion(UIView *view);
UIImage *LGCreateRadialGlowImage(CGFloat diameter, NSArray *colors, const CGFloat *locations);
CGRect LGSearchPillFrame(CGRect column, UIEdgeInsets safeArea, CGRect keyboard);
CGRect LGSearchPillBottomFadeFrame(CGRect bounds, CGRect search);
CGFloat LGSearchPillContentInset(CGRect bounds, CGRect search, CGFloat safeBottom);

@interface LGVibranceView : UIView
@property (nonatomic, assign) CGFloat brightness;
@property (nonatomic, assign) CGFloat captureScale;
- (instancetype)initWithFrame:(CGRect)frame saturation:(CGFloat)saturation contrast:(CGFloat)contrast;
- (void)applyFilters;
- (void)updateShapeForBounds:(CGRect)bounds;
- (void)updateShapeWithScale:(CGFloat)baseScale stretchX:(CGFloat)stretchX stretchY:(CGFloat)stretchY
                    shiftX:(CGFloat)shiftX shiftY:(CGFloat)shiftY;
@end


@interface LGVibranceGlowView : UIView
@property (nonatomic, assign) CGFloat diameter;
@property (nonatomic, assign) CGFloat brightness;
@property (nonatomic, assign) BOOL spreadsOnRelease;
@property (nonatomic, readonly) CGPoint glowPoint;
- (void)moveToPoint:(CGPoint)point;
- (void)showAtPoint:(CGPoint)point;
- (void)hideGlow;
- (void)stopGlow;
@end

@interface LGSearchPillView : UIView
@property (nonatomic, strong, readonly) UISearchBar *searchBar;
@property (nonatomic, assign) BOOL glassEnabled;
- (instancetype)initWithSearchBar:(UISearchBar *)searchBar;
- (void)refreshAppearance;
- (void)restoreAppearance;
@end

@interface LGBlurView : UIView
@property (nonatomic, assign) BOOL followsSurfaceLiquidity;
@property (nonatomic, assign) CGFloat cornerRadius;
@property (nonatomic, assign) CGFloat blurRadius;
@property (nonatomic, assign) CGFloat qualityScale;
- (instancetype)initWithFrame:(CGRect)frame blurRadius:(CGFloat)radius;
- (void)applyFilters;
@end

void LGSetBarButtonGroupingEnabled(UIView *view, BOOL enabled);

@interface LGButtonView : UIControl

@property (nonatomic, strong) UIView *backgroundContainer;
@property (nonatomic, strong) UIView *shadowPlate;
@property (nonatomic, strong) LGLiveBackdropView *lgView;
@property (nonatomic, strong) LGVibranceGlowView *innerGlowView;
@property (nonatomic, strong) UIImageView *glyphImageView;
@property (nonatomic, strong) UILabel *titleLabel;

@property (nonatomic, assign) BOOL isPressed;
@property (nonatomic, assign) CGPoint touchStartPoint;
@property (nonatomic, copy) void (^actionHandler)(void);

- (instancetype)initWithFrame:(CGRect)frame symbolName:(NSString *)symbolName;
- (instancetype)initWithFrame:(CGRect)frame title:(NSString *)title;
- (instancetype)initWithFrame:(CGRect)frame title:(NSString *)title blurRadius:(CGFloat)blurRadius;

- (void)updateLayoutWithFrame:(CGRect)frame;
- (void)updateShapeWithTransform:(CGAffineTransform)transform;
- (void)handleTouchDownAtPoint:(CGPoint)point;
- (void)handleTouchMovedToPoint:(CGPoint)point;
- (void)handleTouchEnded;

@end

void LGSetButtonPrimaryMenu(UIButton *button, UIMenu *menu);

void LGAddControlHandler(UIControl *control, UIControlEvents events,
                         void (^handler)(__kindof UIControl *sender));

UIView *LGMakeColorWell(UIColor *color, void (^changed)(UIColor *color));

UIDocumentPickerViewController *LGMakeJSONOpenPicker(void);

// formerly LGGlassKit.h
BOOL hasAncestorOfClassName(UIView *v, NSString *clsName);

BOOL isExactClass(UIView *v, NSString *name);

BOOL lgHostEnabled(NSString *prefix);

BOOL LGProcessMatchesExclusionList(id list);

void lgObservePreferenceReload(void (^handler)(void));

extern void *kGlassKey;

void lgTrackGlass(UIView *glass, NSString *prefix, UIView *material);

void lgSuppressStock(UIView *v, NSString *prefix, BOOL setHidden);

LGLiveBackdropView *LGCreateRegisteredGlass(CGRect frame,
                                             NSString *groupName,
                                             NSString *prefix);

LGLiveBackdropView *LGInstallRegisteredGlassInMaterial(UIView *material,
                                                        const void *associationKey,
                                                        NSString *prefix,
                                                        UIEdgeInsets outset,
                                                        CGFloat cornerRadius,
                                                        NSString *groupName);

typedef BOOL (^LGMaterialHostMatcher)(UIView *material);
typedef CGFloat (^LGMaterialHostCornerRadiusProvider)(UIView *material);
typedef void (^LGMaterialHostPostInstall)(UIView *material,
                                          LGLiveBackdropView *glass);
void LGRegisterMaterialHost(NSString *prefix,
                            NSInteger priority,
                            LGMaterialHostMatcher matcher,
                            UIEdgeInsets outset,
                            LGMaterialHostCornerRadiusProvider cornerRadiusProvider,
                            NSString *groupName,
                            LGMaterialHostPostInstall postInstall);

// LGClockGlassView
@interface LGClockGlassView : UIView
@property (nonatomic, readonly) BOOL fieldReady;
@property (nonatomic, strong) UIColor *clockColor;
- (void)setGlyphPath:(CGPathRef)path canvasSize:(CGSize)size deferRendering:(BOOL)deferRendering;
- (void)transitionDigits:(NSArray *)paths text:(NSString *)text animated:(BOOL)animated;
- (void)invalidateField;
- (void)refreshAppearance;
- (void)ensureFieldOwnership;
@end
