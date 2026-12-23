#import "LGLiquidGlass.h"
#import "LGSharedUI.h"
#import "LGSharedDefs.h"

#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

NSString * const LGLiquidGlassErrorDomain = @"dylv.liquidass.liquid-glass";

extern BOOL LGCVRegister(NSString *identifier, NSDictionary *configuration, BOOL nonRemovable, BOOL hiddenFromPrefs, NSError **error);

@interface LGLiquidGlassView ()
@property (nonatomic, strong, readwrite) LGLiveBackdropView *glass;
@property (nonatomic, copy, readwrite) NSDictionary<NSString *, id> *lgParameters;
@property (nonatomic, copy, readwrite) NSString *lgIdentifier;
@end

@implementation LGLiquidGlassView {
    BOOL _retryScheduled;
    NSMutableArray<CALayer *> *_radiusObservedLayers;
}

- (CGFloat)lgResolvedRadius {
    if (_lgCornerRadius > 0.0) return _lgCornerRadius;
    if (self.layer.cornerRadius > 0.0) return self.layer.cornerRadius;
    return self.superview.layer.cornerRadius;
}

- (CALayerCornerCurve)lgResolvedCornerCurve {
    if (_lgCornerRadius > 0.0 || self.layer.cornerRadius > 0.0) return self.layer.cornerCurve;
    return self.superview.layer.cornerCurve;
}

+ (nullable instancetype)glassWithFrame:(CGRect)frame
                             identifier:(NSString *)identifier
                             parameters:(nullable NSDictionary<NSString *, id> *)parameters
                                  error:(NSError **)error {
    NSMutableDictionary *merged = [LGCustomViewDefaultConfiguration(@"") mutableCopy];
    for (NSString *key in @[ @"BezelWidth", @"GlassThickness", @"RefractionScale", @"RefractiveIndex", @"DispersionEnabled",
                             @"DispersionStrength", @"SpecularOpacity", @"Blur", @"LightTintColor", @"DarkTintColor" ])
        if (parameters[key]) merged[key] = parameters[key];

    if (!LGCVRegister(identifier, merged, NO, NO, error)) return nil;

    LGLiquidGlassView *view = [[self alloc] initWithFrame:frame];
    if (!view) return nil;
    view.lgIdentifier = identifier;
    view.lgParameters = merged;
    [view attachGlass];
    __weak LGLiquidGlassView *weakView = view;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakView attachGlass]; });
    return view;
}

- (void)attachGlass {
    NSString *filterType = [@"dylv.liquidglass.custom." stringByAppendingString:self.lgIdentifier];

    if (!self.glass) {
        self.glass = [[LGLiveBackdropView alloc] initWithFrame:self.bounds
                                                     groupName:nil
                                                    filterType:filterType];
        self.glass.userInteractionEnabled = NO;
        [self addSubview:self.glass];
    }
    if (![self.glass.lgFilterType isEqualToString:filterType])
        self.glass.lgFilterType = filterType;
    self.glass.frame = self.bounds;
    self.glass.layer.cornerRadius = [self lgResolvedRadius];
    self.glass.layer.cornerCurve = [self lgResolvedCornerCurve];
    self.glass.layer.masksToBounds = YES;
    [self.glass applyFilters];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self attachGlass];
}

- (void)lgUpdateRadiusObservation {
    NSMutableArray<CALayer *> *want = [NSMutableArray array];
    if (self.layer) [want addObject:self.layer];
    if (self.superview.layer) [want addObject:self.superview.layer];
    if ([want isEqualToArray:_radiusObservedLayers]) return;

    for (CALayer *layer in _radiusObservedLayers) {
        [layer removeObserver:self forKeyPath:@"cornerRadius"];
        [layer removeObserver:self forKeyPath:@"cornerCurve"];
    }
    _radiusObservedLayers = [want mutableCopy];
    for (CALayer *layer in _radiusObservedLayers) {
        [layer addObserver:self forKeyPath:@"cornerRadius"
                   options:NSKeyValueObservingOptionNew context:NULL];
        [layer addObserver:self forKeyPath:@"cornerCurve"
                   options:NSKeyValueObservingOptionNew context:NULL];
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary *)change context:(void *)context {
    if (object == self.layer || object == self.superview.layer) {
        self.glass.layer.cornerRadius = [self lgResolvedRadius];
        self.glass.layer.cornerCurve = [self lgResolvedCornerCurve];
        [self.glass applyFilters];
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)dealloc {
    for (CALayer *layer in _radiusObservedLayers) {
        [layer removeObserver:self forKeyPath:@"cornerRadius"];
        [layer removeObserver:self forKeyPath:@"cornerCurve"];
    }
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) return;
    [self lgUpdateRadiusObservation];
    [self attachGlass];
    if (_retryScheduled) return;
    _retryScheduled = YES;
    __weak LGLiquidGlassView *weakSelf = self;
    for (NSNumber *delay in @[ @0.25, @1.0, @3.0 ]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [weakSelf attachGlass];
        });
    }
}

#pragma mark - Properties

- (void)setLgCornerRadius:(CGFloat)radius {
    _lgCornerRadius = radius;
    self.layer.cornerRadius = radius;
    self.glass.layer.cornerRadius = radius;
    [self.glass applyFilters];
}

- (void)setLgSpecularEnabled:(BOOL)enabled {
    _lgSpecularEnabled = enabled;
    self.glass.lgSpecularEnabledOverride = @(enabled);
    [self.glass applyFilters];
}

- (void)setLgSpecularOpacity:(CGFloat)opacity {
    _lgSpecularOpacity = opacity;
    self.glass.lgSpecularOpacityOverride = @(opacity);
    [self.glass applyFilters];
}

- (void)setLgBackdropZoom:(CGFloat)zoom {
    _lgBackdropZoom = zoom;
    self.glass.lgBackdropZoom = zoom;
    [self.glass applyFilters];
}

- (void)lgRefresh {
    [self attachGlass];
}

@end

__attribute__((visibility("default")))
UIView *LGLiquidGlassViewCreate(CGRect frame, NSString *identifier,
                                NSDictionary<NSString *, id> *parameters,
                                NSError **error) {
    return [LGLiquidGlassView glassWithFrame:frame
                                  identifier:identifier
                                  parameters:parameters
                                       error:error];
}
