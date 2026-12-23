#import "LGSharedDefs.h"
#import "LGSharedUI.h"
#import <mach/mach_time.h>

@interface LGClockRefractionView : LGLiveBackdropView
@end
@implementation LGClockRefractionView
+ (Class)layerClass {
    return NSClassFromString(@"CABackdropLayer") ?: CALayer.class;
}
@end

static CGFloat LGClockSetting(NSString *key, CGFloat fallback, CGFloat maximum) {
    id configured = LGGlassPreferenceValue(key);
    CGFloat value = [configured respondsToSelector:@selector(doubleValue)] ? [configured doubleValue] : fallback;
    return MIN(maximum, MAX(0.0, isfinite(value) ? value : fallback));
}

static CGFloat LGClockBezelWidth(void) {
    return LGClockSetting(@"Clock.BezelWidth", kLGHostRegistry[LGHostIdentifierClock].bezelWidthPoints, 100.0);
}

// filled, or just the inner outline if outlineWidth is set
static NSMutableData *LGClockDrawGlyphs(CGPathRef path, uint32_t width, uint32_t height, CGFloat scale, CGFloat outlineWidth) {
    NSMutableData *pixels = [NSMutableData dataWithLength:(size_t)width * height];
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, width, height, 8, width, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!context) return nil;
    CGContextTranslateCTM(context, 0.0, height);
    CGContextScaleCTM(context, scale, -scale);
    CGContextAddPath(context, path);
    if (outlineWidth > 0.0) {
        CGContextClip(context);
        CGContextAddPath(context, path);
        CGContextSetLineWidth(context, outlineWidth);
        CGContextSetGrayStrokeColor(context, 1.0, 1.0);
        CGContextStrokePath(context);
    } else {
        CGContextSetGrayFillColor(context, 1.0, 1.0);
        CGContextFillPath(context);
    }
    CGContextRelease(context);
    return pixels;
}

// brighter towards the middle
static CGFloat LGClockBloomFactor(int x, int width) {
    static const CGFloat locations[] = {0.0, 0.05, 0.18, 0.31, 0.41, 0.50, 0.59, 0.69, 0.82, 0.95, 1.0};
    static const CGFloat alphas[] = {0.0, 0.0, 0.37, 0.70, 0.92, 1.0, 0.92, 0.70, 0.37, 0.0, 0.0};
    if (width <= 1) return 1.0;
    CGFloat t = (CGFloat)x / (CGFloat)(width - 1);
    int i = 1;
    while (i < 10 && t > locations[i]) i++;
    return alphas[i - 1] + (alphas[i] - alphas[i - 1]) * ((t - locations[i - 1]) / (locations[i] - locations[i - 1]));
}

// rim highlight, sobel over the glyphs
static id LGClockSpecularImage(CGPathRef path, CGSize size, CGFloat bezelWidth, CGFloat scale) {
    if (!path || size.width <= 0.0 || size.height <= 0.0) return nil;
    CGRect box = CGPathGetBoundingBox(path);
    if (CGRectIsEmpty(box)) return nil;
    scale = MAX(scale, 2.0);
    uint32_t width = (uint32_t)ceil(size.width * scale), height = (uint32_t)ceil(size.height * scale);
    if (width > 6144 || height > 6144) return nil;
    NSData *glyphs = LGClockDrawGlyphs(path, width, height, scale, 0.0);
    NSData *band = LGClockDrawGlyphs(path, width, height, scale, 2.0);
    if (!glyphs || !band) return nil;
    NSMutableData *specular = [NSMutableData dataWithLength:(size_t)width * height * sizeof(uint32_t)];

    int radius = (int)ceil(scale);
    int pad = (int)ceil(fmaxf(4.0f, (float)(bezelWidth * scale / 4.0f)));
    int minX = MAX(radius, (int)floor(box.origin.x * scale) - pad);
    int maxX = MIN((int)width - radius - 1, (int)ceil(CGRectGetMaxX(box) * scale) + pad);
    int minY = MAX(radius, (int)floor(box.origin.y * scale) - pad);
    int maxY = MIN((int)height - radius - 1, (int)ceil(CGRectGetMaxY(box) * scale) + pad);
    float bezelFactor = (bezelWidth > 0.0 ? bezelWidth / 12.0 : 1.0) * 1.35;
    int keyWeight = (int)(195.0f * bezelFactor), fillWeight = (int)(55.0f * bezelFactor);

    for (int y = minY; y <= maxY; y++) {
        size_t row = (size_t)y * width;
        const uint8_t *here = (const uint8_t *)glyphs.bytes + row, *coverage = (const uint8_t *)band.bytes + row;
        const uint8_t *above = here - (size_t)radius * width, *below = here + (size_t)radius * width;
        uint32_t *output = (uint32_t *)specular.mutableBytes + row;
        for (int x = minX; x <= maxX; x++) {
            if (!coverage[x]) continue;
            int l = x - radius, r = x + radius;
            int gx = (above[r] + 2 * here[r] + below[r]) - (above[l] + 2 * here[l] + below[l]);
            int gy = (below[l] + 2 * below[x] + below[r]) - (above[l] + 2 * above[x] + above[r]);
            int slope = gx + gy;
            int value = (slope > 0 ? slope * keyWeight : -slope * fillWeight) >> 10;
            if (value <= 0) continue;
            value = (value * coverage[x]) >> 8;
            output[x] = (uint32_t)MIN(255.0, value * (1.0 + 1.2 * LGClockBloomFactor(x, (int)width))) * 0x01010101u;
        }
    }

    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(specular.mutableBytes, width, height, 8, width * 4, colorSpace,
                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(colorSpace);
    if (!context) return nil;
    id image = CFBridgingRelease(CGBitmapContextCreateImage(context));
    CGContextRelease(context);
    return image;
}

// distance to the nearest seed, two passes
static void LGClockChamferTransform(float *distance, uint32_t width, uint32_t height) {
    const float diagonal = 1.41421356f;
    size_t count = (size_t)width * height;
    for (int direction = 1; direction >= -1; direction -= 2) {
        ptrdiff_t back = -direction, up = back * (ptrdiff_t)width;
        float *cell = direction > 0 ? distance : distance + count - 1;
        for (uint32_t y = 0; y < height; y++) {
            for (uint32_t x = 0; x < width; x++, cell += direction) {
                float value = *cell;
                if (value <= 1.0f) continue; // cant get smaller
                if (x) value = fminf(value, cell[back] + 1.0f);
                if (y) {
                    value = fminf(value, cell[up] + 1.0f);
                    if (x) value = fminf(value, cell[up + back] + diagonal);
                    if (x + 1 < width) value = fminf(value, cell[up - back] + diagonal);
                }
                *cell = value;
            }
        }
    }
}

// points, negative inside
static NSData *LGClockMakeField(CGPathRef path, CGSize size, uint32_t *widthOut, uint32_t *heightOut) {
    if (!path || !isfinite(size.width) || !isfinite(size.height) ||
        size.width <= 0 || size.height <= 0 || size.width > 2048 || size.height > 2048) return nil;
    CGFloat scale = MIN(1.0, 1024.0 / MAX(size.width, size.height));
    uint32_t width = (uint32_t)ceil(size.width * scale), height = (uint32_t)ceil(size.height * scale);
    size_t count = (size_t)width * height;
    NSData *glyphs = LGClockDrawGlyphs(path, width, height, scale, 0.0);
    if (!glyphs) return nil;
    const uint8_t *coverage = glyphs.bytes;
    NSMutableData *field = [NSMutableData dataWithLength:count * sizeof(float)];
    NSMutableData *insideField = [NSMutableData dataWithLength:count * sizeof(float)];
    float *distance = field.mutableBytes, *insideDistance = insideField.mutableBytes;
    for (size_t i = 0; i < count; i++) {
        float alpha = coverage[i] / 255.0f;
        distance[i] = coverage[i] == 255 ? 1e12f : fmaxf(0, alpha - 0.5f);
        insideDistance[i] = coverage[i] == 0 ? 1e12f : fmaxf(0, 0.5f - alpha);
    }
    LGClockChamferTransform(distance, width, height);
    LGClockChamferTransform(insideDistance, width, height);
    for (size_t i = 0; i < count; i++) distance[i] = (insideDistance[i] - distance[i]) / scale;
    *widthOut = width;
    *heightOut = height;
    return field;
}

static dispatch_queue_t LGClockFieldQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("dylv.liquidglass.clock-field", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

// backboardd retries if sequence is odd or changed
static void LGClockWriteField(LGClockFieldHeader *mapping, dispatch_block_t write) {
    uint64_t writing = (__atomic_load_n(&mapping->sequence, __ATOMIC_RELAXED) + 1) | 1;
    __atomic_store_n(&mapping->sequence, writing, __ATOMIC_RELEASE);
    write();
    __atomic_store_n(&mapping->sequence, writing + 1, __ATOMIC_RELEASE);
}

static void LGClockClaimField(LGClockFieldHeader *mapping, uint64_t producer, BOOL resetOrientation) {
    if (mapping) dispatch_sync(LGClockFieldQueue(), ^{
        if (mapping->producer == producer) return;
        LGClockWriteField(mapping, ^{
            mapping->magic = LG_CLOCK_FIELD_MAGIC;
            mapping->version = 2;
            if (resetOrientation) __atomic_store_n(&mapping->orientation, 1, __ATOMIC_RELEASE);
            __atomic_store_n(&mapping->producer, producer, __ATOMIC_RELEASE);
            mapping->generation = 0;
            __atomic_store_n(&mapping->consumedGeneration, 0, __ATOMIC_RELEASE);
        });
    });
}

static NSString *LGClockDescribeLayer(NSString *name, CALayer *layer) {
    CALayer *shown = layer.presentationLayer;
    return [NSString stringWithFormat:@" %@ layer=%p class=%@ parent=%p frame=%@ bounds=%@ position=%@ anchor=%@ transform=%@ opacity=%g hidden=%d masks=%d mask=%p contentsScale=%g contentsRect=%@ filters=%@ presentationFrame=%@ presentationBounds=%@ presentationPosition=%@ presentationTransform=%@\n", name, layer, layer.class, layer.superlayer, NSStringFromCGRect(layer.frame), NSStringFromCGRect(layer.bounds), NSStringFromCGPoint(layer.position), NSStringFromCGPoint(layer.anchorPoint), [NSValue valueWithCATransform3D:layer.transform], layer.opacity, layer.hidden, layer.masksToBounds, layer.mask, layer.contentsScale, NSStringFromCGRect(layer.contentsRect), layer.filters, NSStringFromCGRect(shown.frame), NSStringFromCGRect(shown.bounds), NSStringFromCGPoint(shown.position), [NSValue valueWithCATransform3D:shown.transform]];
}

// digit wipe, sampled from ios 26
typedef struct { double time, height; } LGClockWipeSample;
static const LGClockWipeSample kLGClockWipeOut[] = {
    {0, 1.5}, {0.02421, 1.5}, {0.03389, 1.4990845}, {0.06611, 1.414155}, {0.10043, 1.1030216}, {0.13361, 0}
};
static const LGClockWipeSample kLGClockWipeIn[] = {
    {0, 1.5}, {0.06611, 1.5}, {0.10043, 1.2717433}, {0.20029, 0.8919396}, {0.36625, 0.5674996}, {0.53374, 0.3677359},
    {0.69897, 0.2317529}, {0.86647, 0.1371188}, {1.03332, 0.0723925}, {1.19865, 0.0307417}, {1.36632, 0.007669},
    {1.53336, 0.0000229}, {1.566, 0}
};

static CALayer *LGClockWipeMask(CGRect frame, BOOL appearing, CFTimeInterval beginTime) {
    const LGClockWipeSample *samples = appearing ? kLGClockWipeIn : kLGClockWipeOut;
    NSUInteger count = appearing ? sizeof(kLGClockWipeIn) / sizeof(*samples) : sizeof(kLGClockWipeOut) / sizeof(*samples);
    NSMutableArray *keyTimes = [NSMutableArray array], *starts = [NSMutableArray array], *ends = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) {
        [keyTimes addObject:@(samples[i].time / samples[count - 1].time)];
        [starts addObject:[NSValue valueWithCGPoint:CGPointMake(0, samples[i].height)]];
        [ends addObject:[NSValue valueWithCGPoint:CGPointMake(0, samples[i].height - 0.5)]];
    }
    CAGradientLayer *wipe = [CAGradientLayer layer];
    wipe.frame = frame;
    wipe.startPoint = CGPointZero;
    wipe.endPoint = CGPointMake(0, -0.5);
    wipe.colors = @[(id)(appearing ? UIColor.whiteColor : UIColor.clearColor).CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.5].CGColor,
        (id)(appearing ? UIColor.clearColor : UIColor.whiteColor).CGColor];
    wipe.locations = @[@0, @0.5, @1];
    CAKeyframeAnimation *start = [CAKeyframeAnimation animationWithKeyPath:@"startPoint"];
    start.values = starts;
    start.keyTimes = keyTimes;
    start.beginTime = beginTime;
    start.duration = samples[count - 1].time;
    start.calculationMode = kCAAnimationLinear;
    start.fillMode = kCAFillModeBoth;
    start.removedOnCompletion = NO;
    [wipe addAnimation:start forKey:@"digitWipeStart"];
    CAKeyframeAnimation *end = [start copy];
    end.keyPath = @"endPoint";
    end.values = ends;
    [wipe addAnimation:end forKey:@"digitWipeEnd"];
    return wipe;
}

static BOOL LGClockPosterSlots[LG_CLOCK_POSTER_SLOTS];

@implementation LGClockGlassView {
    LGClockFieldHeader *_mapping;
    uint64_t _producer;
    uint64_t _firstGeneration;
    id _pendingPath;
    CGSize _pendingSize;
    BOOL _pendingDeferred;
    NSUInteger _fieldEpoch;
    BOOL _busy;
    BOOL _invalidated;
    NSUInteger _publishedCount;
    LGVibranceView *_vibrance;
    UIView *_material;
    UIView *_colorTint;
    CFTimeInterval _lastGeometryTrace;
    NSUInteger _geometryTraceCount;
    CAShapeLayer *_glyphMask;
    LGBlurView *_blur;
    LGLiveBackdropView *_glass;
    BOOL _editor;
    NSInteger _posterSlot;
    CAShapeLayer *_clockSpecular;
    LGVibranceView *_specularVibrance;
    NSArray *_digitPaths;
    NSString *_digitText;
    NSUInteger _digitTransition;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.userInteractionEnabled = NO;
    self.backgroundColor = UIColor.clearColor;
    self.opaque = NO;
    _material = [[UIView alloc] initWithFrame:self.bounds];
    _glyphMask = [CAShapeLayer layer];
    _material.layer.mask = _glyphMask;
    [self addSubview:_material];
    _blur = [[LGBlurView alloc] initWithFrame:self.bounds blurRadius:kLGHostRegistry[LGHostIdentifierClock].blur];
    _blur.followsSurfaceLiquidity = YES;
    @try { [_blur.layer setValue:@1.0 forKey:@"scale"]; }
    @catch (__unused NSException *exception) {}
    [_material addSubview:_blur];
    _vibrance = [[LGVibranceView alloc] initWithFrame:self.bounds saturation:1.95 contrast:1.06];
    _vibrance.brightness = 0.12;
    _vibrance.layer.cornerRadius = 0.0;
    [_material addSubview:_vibrance];

    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    BOOL posterBoard = [bundle isEqualToString:@"com.apple.PosterBoard"];
    _editor = ![bundle isEqualToString:@"com.apple.springboard"];
    _posterSlot = -1;
    for (int slot = 0; posterBoard && _posterSlot < 0 && slot < LG_CLOCK_POSTER_SLOTS; slot++)
        if (!LGClockPosterSlots[slot]) _posterSlot = slot;
    NSString *filterType = _editor ? @"dylv.liquidglass.clockeditor" : @"dylv.liquidglass.clock";
    if (_posterSlot >= 0) {
        LGClockPosterSlots[_posterSlot] = YES;
        filterType = [filterType stringByAppendingFormat:@".poster%ld", (long)_posterSlot];
    }
    _glass = [[LGClockRefractionView alloc] initWithFrame:self.bounds groupName:nil filterType:filterType];
    _glass.lgNativeBlurRadiusOverride = @0;
    _glass.lgSpecularEnabledOverride = @NO;
    [_material addSubview:_glass];
    _colorTint = [[UIView alloc] initWithFrame:self.bounds];
    [_material addSubview:_colorTint];
    [self refreshAppearance];

    _clockSpecular = [CAShapeLayer layer];
    _clockSpecular.fillColor = UIColor.clearColor.CGColor;
    _clockSpecular.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    _clockSpecular.lineWidth = 1.0;
    _clockSpecular.contentsScale = LGMainScreen().scale;
    _specularVibrance = [[LGVibranceView alloc] initWithFrame:self.bounds saturation:1.10 contrast:1.0];
    _specularVibrance.brightness = 0.24;
    _specularVibrance.clipsToBounds = NO;
    _specularVibrance.layer.cornerRadius = 0;
    _specularVibrance.layer.mask = _clockSpecular;
    [self addSubview:_specularVibrance];

    if (posterBoard) _mapping = _posterSlot >= 0 ? LGClockPosterFieldMap(true, (unsigned)_posterSlot) : NULL;
    else _mapping = _editor ? LGClockEditorFieldMap(true) : LGClockFieldMap(true);
    // editor clocks all share one field
    static uint64_t editorProducer;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ editorProducer = mach_absolute_time(); });
    _producer = _editor && _posterSlot < 0 ? editorProducer : mach_absolute_time();
    LGClockClaimField(_mapping, _producer, YES);
    return self;
}

- (void)dealloc {
    if (_posterSlot >= 0) LGClockPosterSlots[_posterSlot] = NO;
}

- (BOOL)ownsField {
    return _mapping && __atomic_load_n(&_mapping->producer, __ATOMIC_ACQUIRE) == _producer;
}

- (void)ensureFieldOwnership {
    [self updateFieldOrientation];
    if (!_editor || _invalidated || !_mapping || !_glyphMask.path || [self ownsField]) return;
    LGClockClaimField(_mapping, _producer, NO);
    _firstGeneration = 0;
    [self updateFieldOrientation];
    ++_fieldEpoch;
    [self publishPath:_glyphMask.path size:_glyphMask.bounds.size deferred:NO];
}

- (void)logClockGeometry:(NSString *)reason {
    if (!LGDebugLoggingEnabled()) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (_geometryTraceCount >= 80 || (now - _lastGeometryTrace < .5 && [reason isEqualToString:@"layout"])) return;
    _lastGeometryTrace = now;
    _geometryTraceCount++;
    LGClockFieldHeader field = _mapping ? *_mapping : (LGClockFieldHeader){0};
    LGLog(@"[ClockPosterField] reason=%@ process=%@ view=%p editor=%d slot=%ld mapping=%p owner=%llu currentProducer=%llu generation=%llu consumed=%llu valid=%d field=%ux%u points=%.3fx%.3f orientation=%u filter=%@ attached=%d", reason, NSProcessInfo.processInfo.processName, self, _editor, (long)_posterSlot, _mapping, _producer, field.producer, field.generation, field.consumedGeneration, LGClockFieldValid(&field), field.width, field.height, field.pointWidth, field.pointHeight, field.orientation, _glass.lgFilterType, _glass.lgFilterAttached);
    NSMutableString *out = [NSMutableString stringWithFormat:@"[CLOCK-GEOMETRY] %.6f reason=%@ view=%p os=%@ window=%p glyphBounds=%@ specularPathBounds=%@\n", now, reason, self, UIDevice.currentDevice.systemVersion, self.window, NSStringFromCGRect(_glyphMask.path ? CGPathGetBoundingBox(_glyphMask.path) : CGRectZero), NSStringFromCGRect(_clockSpecular.path ? CGPathGetBoundingBox(_clockSpecular.path) : CGRectZero)];
    NSArray *names = @[@"root", @"material", @"glyph-mask", @"blur", @"glass", @"vibrance", @"specular", @"specular-vibrance"];
    NSArray *layers = @[self.layer, _material.layer, _glyphMask, _blur.layer, _glass.layer, _vibrance.layer, _clockSpecular, _specularVibrance.layer];
    for (NSUInteger i = 0; i < layers.count; i++) [out appendString:LGClockDescribeLayer(names[i], layers[i])];
    NSMutableArray<CALayer *> *pending = [NSMutableArray arrayWithArray:self.layer.sublayers ?: @[]];
    for (NSUInteger seen = 0; pending.count && seen < 40; seen++) {
        CALayer *layer = pending.lastObject;
        [pending removeLastObject];
        [out appendString:LGClockDescribeLayer(@"internal", layer)];
        [pending addObjectsFromArray:layer.sublayers ?: @[]];
    }
    for (UIView *ancestor = self.superview; ancestor; ancestor = ancestor.superview)
        [out appendString:LGClockDescribeLayer(@"ancestor", ancestor.layer)];
    LGLog(@"%@", out);
}

- (void)setContentFrame:(CGRect)frame {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (UIView *view in @[_material, _colorTint, _blur, _glass, _vibrance, _specularVibrance]) view.frame = frame;
    _glyphMask.frame = frame;
    _clockSpecular.frame = frame;
    [CATransaction commit];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self updateFieldOrientation];
    [self setContentFrame:self.bounds];
    [self logClockGeometry:@"layout"];
}

- (void)updateFieldOrientation {
    if (_invalidated || !self.window || ![self ownsField]) return;
    id<UICoordinateSpace> fixedSpace = self.window.screen.fixedCoordinateSpace;
    CGPoint origin = [self convertPoint:self.bounds.origin toCoordinateSpace:fixedSpace];
    CGPoint xEnd = [self convertPoint:CGPointMake(CGRectGetMaxX(self.bounds), CGRectGetMinY(self.bounds)) toCoordinateSpace:fixedSpace];
    CGFloat dx = xEnd.x - origin.x, dy = xEnd.y - origin.y;
    uint32_t orientation = fabs(dx) >= fabs(dy) ? (dx < 0 ? 2 : 1) : (dy > 0 ? 3 : 4);
    if (__atomic_exchange_n(&_mapping->orientation, orientation, __ATOMIC_ACQ_REL) != orientation)
        [_glass lgInvalidateFilterContents];
}

- (void)setClockColor:(UIColor *)clockColor {
    if ([_clockColor isEqual:clockColor]) return;
    _clockColor = clockColor;
    CGFloat hue = 0, saturation = 0, brightness = 0, alpha = 1;
    [clockColor getHue:&hue saturation:&saturation brightness:&brightness alpha:&alpha];
    _colorTint.backgroundColor = [clockColor colorWithAlphaComponent:alpha * (.15 + .62 * sqrt(MAX(0.0, MIN(1.0, saturation))))];
    LGLog(@"[ClockColor] glass view=%p input=%@ alpha=%.3f saturation=%.3f overlay=%@", self, clockColor, alpha, saturation, _colorTint.backgroundColor);
}

- (void)refreshAppearance {
    _blur.blurRadius = LGClockSetting(@"Clock.Blur", kLGHostRegistry[LGHostIdentifierClock].blur, 50.0);
    _blur.hidden = _blur.blurRadius <= 0.0;
    [_blur applyFilters];
    [_glass applyFilters];
}

- (BOOL)fieldReady {
    return _firstGeneration && [self ownsField] && _glass.lgFilterAttached &&
        __atomic_load_n(&_mapping->consumedGeneration, __ATOMIC_ACQUIRE) >= _firstGeneration;
}

- (void)invalidateField {
    if (_invalidated) return;
    _invalidated = YES;
    self.hidden = YES;
    LGClockFieldHeader *mapping = _mapping;
    uint64_t producer = _producer;
    if (!_editor && mapping) dispatch_async(LGClockFieldQueue(), ^{
        if (mapping->producer == producer) LGClockWriteField(mapping, ^{ mapping->generation = 0; });
    });
}

- (CGFloat)screenScale {
    return self.window.screen.scale ?: LGMainScreen().scale;
}

- (void)removeDigitLayers {
    [_glyphMask.sublayers makeObjectsPerformSelector:@selector(removeFromSuperlayer)];
    [_clockSpecular.sublayers makeObjectsPerformSelector:@selector(removeFromSuperlayer)];
}

- (void)showPath:(CGPathRef)path size:(CGSize)size specular:(id)specular {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self setContentFrame:(CGRect){CGPointZero, size}];
    _glyphMask.path = path;
    _clockSpecular.contents = specular;
    _clockSpecular.path = specular ? NULL : path;
    if (!_blur.hidden) {
        @try { [_blur.layer setValue:NSUUID.UUID.UUIDString forKey:@"groupName"]; }
        @catch (__unused NSException *exception) {}
    }
    [CATransaction commit];
}

// deferRendering keeps the old glyphs until the new field is done
- (void)setGlyphPath:(CGPathRef)path canvasSize:(CGSize)size deferRendering:(BOOL)deferRendering {
    ++_digitTransition;
    if (deferRendering && !_glyphMask.sublayers.count && _mapping && !_invalidated && path) {
        [self publishPath:path size:size deferred:YES];
        return;
    }
    ++_fieldEpoch;
    [self removeDigitLayers];
    [self showPath:path size:size specular:LGClockSpecularImage(path, size, LGClockBezelWidth(), self.screenScale)];
    [self logClockGeometry:@"glyph-update"];
    if (_geometryTraceCount < 4) {
        __weak LGClockGlassView *weakSelf = self;
        for (NSNumber *delay in @[@.1, @.5, @1.5])
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(),
                           ^{ [weakSelf logClockGeometry:@"settled"]; });
    }
    if (!_invalidated && _mapping && path) [self publishPath:path size:size deferred:NO];
}

- (void)transitionDigits:(NSArray *)paths text:(NSString *)text animated:(BOOL)animated {
    NSArray *oldPaths = _digitPaths;
    NSString *oldText = _digitText;
    _digitPaths = [paths copy];
    _digitText = [text copy];
    if (!animated || !self.window || oldText.length != text.length ||
        oldPaths.count != text.length || paths.count != text.length || [oldText isEqualToString:text]) return;

    NSUInteger transition = _digitTransition;
    id finalPath = CFBridgingRelease(CGPathCreateCopy(_glyphMask.path));
    id finalSpecular = _clockSpecular.contents;
    CGFloat scale = self.screenScale, bezel = LGClockBezelWidth();
    CFTimeInterval now = [_glyphMask convertTime:CACurrentMediaTime() fromLayer:nil];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _glyphMask.path = NULL;
    _clockSpecular.path = NULL;
    _clockSpecular.contents = nil;
    for (NSUInteger i = 0; i < paths.count; i++) {
        BOOL changed = [oldText characterAtIndex:i] != [text characterAtIndex:i];
        for (int appearing = changed ? 0 : 1; appearing < 2; appearing++) {
            CGPathRef path = (__bridge CGPathRef)(appearing ? paths[i] : oldPaths[i]);
            if (CGPathIsEmpty(path)) continue;
            CAShapeLayer *mask = [CAShapeLayer layer], *highlight = [CAShapeLayer layer];
            mask.path = path;
            mask.fillColor = UIColor.whiteColor.CGColor;
            [_glyphMask addSublayer:mask];
            highlight.contentsScale = scale;
            highlight.contents = LGClockSpecularImage(path, self.bounds.size, bezel, scale);
            if (!highlight.contents) {
                highlight.path = path;
                highlight.fillColor = UIColor.clearColor.CGColor;
                highlight.strokeColor = _clockSpecular.strokeColor;
                highlight.lineWidth = _clockSpecular.lineWidth;
            }
            [_clockSpecular addSublayer:highlight];
            for (CALayer *layer in @[mask, highlight]) {
                layer.frame = self.bounds;
                if (changed) layer.mask = LGClockWipeMask(CGPathGetPathBoundingBox(path), appearing, now);
            }
        }
    }
    [CATransaction commit];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (transition != self->_digitTransition) return;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self removeDigitLayers];
        self->_glyphMask.path = (__bridge CGPathRef)finalPath;
        self->_clockSpecular.contents = finalSpecular;
        self->_clockSpecular.path = finalSpecular ? NULL : (__bridge CGPathRef)finalPath;
        [CATransaction commit];
    });
}

- (void)publishPath:(CGPathRef)path size:(CGSize)size deferred:(BOOL)deferred {
    _pendingPath = CFBridgingRelease(CGPathCreateCopy(path));
    _pendingSize = size;
    _pendingDeferred = deferred;
    [self publishPendingField];
}

// one field at a time, only the newest path waits
- (void)publishPendingField {
    if (_busy || !_pendingPath || _invalidated) return;
    _busy = YES;
    id path = _pendingPath;
    _pendingPath = nil;
    CGSize size = _pendingSize;
    BOOL deferred = _pendingDeferred;
    NSUInteger epoch = _fieldEpoch;
    CGFloat scale = self.screenScale, bezel = LGClockBezelWidth();
    LGClockFieldHeader *mapping = _mapping;
    __weak LGClockGlassView *weakSelf = self;
    dispatch_async(LGClockFieldQueue(), ^{
        CFTimeInterval started = CACurrentMediaTime();
        __block uint32_t width = 0, height = 0;
        __block NSData *field;
        __block id specular;
        dispatch_apply(deferred ? 2 : 1, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t index) {
            @autoreleasepool {
                if (index) specular = LGClockSpecularImage((__bridge CGPathRef)path, size, bezel, scale);
                else field = LGClockMakeField((__bridge CGPathRef)path, size, &width, &height);
            }
        });
        CFTimeInterval elapsed = CACurrentMediaTime() - started;
        dispatch_async(dispatch_get_main_queue(), ^{
            LGClockGlassView *view = weakSelf;
            if (!view || view->_invalidated) return;
            view->_busy = NO;
            if (epoch == view->_fieldEpoch && field.length && field.length <= LG_CLOCK_FIELD_CAPACITY && [view ownsField]) {
                uint64_t generation = mach_absolute_time();
                LGClockWriteField(mapping, ^{
                    memcpy(mapping + 1, field.bytes, field.length);
                    mapping->width = width;
                    mapping->height = height;
                    mapping->pointWidth = size.width;
                    mapping->pointHeight = size.height;
                    mapping->generation = generation;
                });
                if (!view->_firstGeneration) view->_firstGeneration = generation;
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                if (deferred) [view showPath:(__bridge CGPathRef)path size:size specular:specular];
                [view->_glass lgInvalidateFilterContents];
                [CATransaction commit];
                if (view->_posterSlot >= 0 && view->_publishedCount < 10) [view logClockGeometry:@"poster-field-published"];
                if (view->_publishedCount++ < 3)
                    LGLog(@"[ClockField] generation=%llu size=%ux%u cost=%.2fms deferred=%d", generation, width, height, elapsed * 1000, deferred);
            }
            [view publishPendingField];
        });
    });
}
@end
