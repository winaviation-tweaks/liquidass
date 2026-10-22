#import "LGClockGlassView.h"
#import "LGClockField.h"
#import "LGFramework.h"
#import "LGHostRegistry.h"
#import <mach/mach_time.h>
#import <objc/message.h>

@interface LGClockRefractionView : LGLiveBackdropView
@end
@implementation LGClockRefractionView
+ (Class)layerClass {
    return NSClassFromString(@"CABackdropLayer") ?: CALayer.class;
}
@end

static CGImageRef LGClockGenerateSpecularImageForPath(CGPathRef path, CGSize size, CGFloat bezelWidth, CGFloat scale) {
    if (!path || size.width <= 0.0 || size.height <= 0.0) return NULL;

    if (scale < 2.0) scale = 2.0;
    uint32_t width = (uint32_t)ceil(size.width * scale);
    uint32_t height = (uint32_t)ceil(size.height * scale);
    size_t totalPixels = (size_t)width * height;
    if (!totalPixels) return NULL;

    if (width > 6144 || height > 6144) return NULL;
    NSMutableData *alpha = [NSMutableData dataWithLength:totalPixels];
    NSMutableData *specular = [NSMutableData dataWithLength:totalPixels * sizeof(uint32_t)];
    uint8_t *s_alphaBuf = alpha.mutableBytes;
    uint32_t *s_specularBuf = specular.mutableBytes;

    CGRect pathBox = CGPathGetBoundingBox(path);
    if (CGRectIsEmpty(pathBox)) return NULL;

    int radius = (int)ceil(scale);
    int pad = (int)ceil(fmaxf(4.0f, (float)(bezelWidth * scale / 4.0f)));
    int minX = MAX(radius, (int)floor(pathBox.origin.x * scale) - pad);
    int maxX = MIN((int)width - radius - 1, (int)ceil(CGRectGetMaxX(pathBox) * scale) + pad);
    int minY = MAX(radius, (int)floor(pathBox.origin.y * scale) - pad);
    int maxY = MIN((int)height - radius - 1, (int)ceil(CGRectGetMaxY(pathBox) * scale) + pad);

    CGContextRef context = CGBitmapContextCreate(s_alphaBuf, width, height, 8, width, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!context) return NULL;

    CGContextSetAllowsAntialiasing(context, true);
    CGContextSetShouldAntialias(context, true);

    CGContextTranslateCTM(context, 0.0, height);
    CGContextScaleCTM(context, scale, -scale);
    CGContextAddPath(context, path);
    CGContextSetGrayFillColor(context, 1.0, 1.0);
    CGContextFillPath(context);
    CGContextRelease(context);

    NSMutableData *band = [NSMutableData dataWithLength:totalPixels];
    CGContextRef bandContext = CGBitmapContextCreate(band.mutableBytes, width, height, 8, width, NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!bandContext) return NULL;
    CGContextTranslateCTM(bandContext, 0.0, height);
    CGContextScaleCTM(bandContext, scale, -scale);
    CGContextAddPath(bandContext, path);
    CGContextClip(bandContext);
    CGContextAddPath(bandContext, path);
    CGContextSetLineWidth(bandContext, 2.0);
    CGContextSetGrayStrokeColor(bandContext, 1.0, 1.0);
    CGContextStrokePath(bandContext);
    CGContextRelease(bandContext);
    const uint8_t *coverage = band.bytes;

    float bezelFactor = (bezelWidth > 0.0 ? bezelWidth / 12.0 : 1.0) * 1.35;
    int keyWeight = (int)(195.0f * bezelFactor);
    int fillWeight = (int)(55.0f * bezelFactor);

    if (minX <= maxX && minY <= maxY) {
        for (int y = minY; y <= maxY; y++) {
            const uint8_t *pAbove = s_alphaBuf + (y - radius) * width;
            const uint8_t *pCurr  = s_alphaBuf + y * width;
            const uint8_t *pBelow = s_alphaBuf + (y + radius) * width;
            uint32_t *pSpec       = s_specularBuf + y * width;

            for (int x = minX; x <= maxX; x++) {
                uint8_t c = coverage[(size_t)y * width + x];
                if (c == 0) continue;

                int tl = pAbove[x - radius], t = pAbove[x], tr = pAbove[x + radius];
                int l  = pCurr[x - radius],                 r  = pCurr[x + radius];
                int bl = pBelow[x - radius], b = pBelow[x], br = pBelow[x + radius];

                int gx = (tr + (r << 1) + br) - (tl + (l << 1) + bl);

                int gy = (bl + (b << 1) + br) - (tl + (t << 1) + tr);

                if (gx == 0 && gy == 0) continue;

                int dirProj = gx + gy;
                int val = (dirProj > 0) ? ((dirProj * keyWeight) >> 10) : (((-dirProj) * fillWeight) >> 10);

                if (val > 0) {

                    val = (val * (int)c) >> 8;
                    uint32_t h = (uint32_t)MIN(255, val);
                    pSpec[x] = (h << 24) | (h << 16) | (h << 8) | h;
                }
            }
        }
    }

    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef outCtx = CGBitmapContextCreate(s_specularBuf, width, height, 8, width * 4,
                                                colorSpace,
                                                kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(colorSpace);
    if (!outCtx) return NULL;

    CGImageRef result = CGBitmapContextCreateImage(outCtx);
    CGContextRelease(outCtx);
    return result;
}

static dispatch_queue_t LGClockFieldQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("dylv.liquidglass.clock-field", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

static void LGClockChamferTransform(float *distance, uint32_t width, uint32_t height) {
    const float diagonal = 1.41421356f;
    for (uint32_t y = 0; y < height; y++) {
        for (uint32_t x = 0; x < width; x++) {
            size_t i = (size_t)y * width + x;
            float value = distance[i];
            // all seeds are nonnegative and each step needs >=1
            if (value <= 1.0f) continue;
            if (x) value = fminf(value, distance[i - 1] + 1.0f);
            if (y) {
                value = fminf(value, distance[i - width] + 1.0f);
                if (x) value = fminf(value, distance[i - width - 1] + diagonal);
                if (x + 1 < width) value = fminf(value, distance[i - width + 1] + diagonal);
            }
            distance[i] = value;
        }
    }
    for (uint32_t y = height; y-- > 0;) {
        for (uint32_t x = width; x-- > 0;) {
            size_t i = (size_t)y * width + x;
            float value = distance[i];
            // all seeds are nonnegative and each step needs >=1
            if (value <= 1.0f) continue;
            if (x + 1 < width) value = fminf(value, distance[i + 1] + 1.0f);
            if (y + 1 < height) {
                value = fminf(value, distance[i + width] + 1.0f);
                if (x) value = fminf(value, distance[i + width - 1] + diagonal);
                if (x + 1 < width) value = fminf(value, distance[i + width + 1] + diagonal);
            }
            distance[i] = value;
        }
    }
}

static NSData *LGClockMakeField(CGPathRef path, CGSize size, uint32_t *widthOut, uint32_t *heightOut) {
    if (!path || !isfinite(size.width) || !isfinite(size.height) ||
        size.width <= 0 || size.height <= 0 || size.width > 2048 || size.height > 2048) return nil;
    CGFloat scale = MIN(1.0, 1024.0 / MAX(size.width, size.height));
    uint32_t width = (uint32_t)ceil(size.width * scale);
    uint32_t height = (uint32_t)ceil(size.height * scale);
    size_t count = (size_t)width * height;
    NSMutableData *alpha = [NSMutableData dataWithLength:count];
    CGContextRef context = CGBitmapContextCreate(alpha.mutableBytes, width, height, 8, width,
                                                  NULL, (CGBitmapInfo)kCGImageAlphaOnly);
    if (!context) return nil;
    CGContextTranslateCTM(context, 0, height);
    CGContextScaleCTM(context, scale, -scale);
    CGContextSetGrayFillColor(context, 1, 1);
    CGContextAddPath(context, path);
    CGContextFillPath(context);
    CGContextRelease(context);
    const uint8_t *coverage = alpha.bytes;
    NSMutableData *field = [NSMutableData dataWithLength:count * sizeof(float)];
    float *distance = field.mutableBytes;
    NSMutableData *insideField = [NSMutableData dataWithLength:count * sizeof(float)];
    float *insideDistance = insideField.mutableBytes;
    for (size_t index = 0; index < count; index++) {
        float alpha = coverage[index] / 255.0f;
        float outside = fmaxf(0, alpha - 0.5f);
        float inside = fmaxf(0, 0.5f - alpha);
        distance[index] = coverage[index] == 255 ? 1e12f : outside;
        insideDistance[index] = coverage[index] == 0 ? 1e12f : inside;
    }
    LGClockChamferTransform(distance, width, height);
    LGClockChamferTransform(insideDistance, width, height);
    for (size_t index = 0; index < count; index++) {
        distance[index] = (insideDistance[index] - distance[index]) / scale;
    }
    *widthOut = width;
    *heightOut = height;
    return field;
}

static BOOL LGClockPosterSlots[LG_CLOCK_POSTER_SLOTS];

@implementation LGClockGlassView {
    LGClockFieldHeader *_mapping;
    uint64_t _producer;
    uint64_t _firstGeneration;
    CGPathRef _pendingPath;
    CGSize _pendingSize;
    BOOL _pendingDeferred;
    NSUInteger _fieldEpoch;
    BOOL _busy;
    BOOL _invalidated;
    NSUInteger _publishedCount;
    LGVibranceView *_vibrance;
    UIView *_material;
    CAShapeLayer *_glyphMask;
    LGBlurView *_blur;
    LGLiveBackdropView *_glass;
    BOOL _editor;
    NSInteger _posterSlot;
    CAShapeLayer *_clockSpecular;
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
    _blur = [[LGBlurView alloc] initWithFrame:self.bounds
        blurRadius:kLGHostRegistry[LGHostIdentifierClock].blur];
    _blur.followsSurfaceLiquidity = YES;
    @try { [_blur.layer setValue:@1.0 forKey:@"scale"]; }
    @catch (__unused NSException *exception) {}
    [_material addSubview:_blur];
    _vibrance = [[LGVibranceView alloc] initWithFrame:self.bounds saturation:1.95 contrast:1.06];
    _vibrance.brightness = 0.12;
    _vibrance.layer.cornerRadius = 0.0;
    [_material addSubview:_vibrance];
    _editor = ![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"];
    _posterSlot = -1;
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.PosterBoard"]) {
        for (unsigned slot = 0; slot < LG_CLOCK_POSTER_SLOTS; slot++) {
            if (LGClockPosterSlots[slot]) continue;
            LGClockPosterSlots[slot] = YES;
            _posterSlot = slot;
            break;
        }
    }
    NSString *filterType = _editor ? @"dylv.liquidglass.clockeditor" : @"dylv.liquidglass.clock";
    if (_posterSlot >= 0) filterType = [filterType stringByAppendingFormat:@".poster%ld", (long)_posterSlot];
    _glass = [[LGClockRefractionView alloc] initWithFrame:self.bounds groupName:nil
        filterType:filterType];
    _glass.lgNativeBlurRadiusOverride = @0;
    _glass.lgSpecularEnabledOverride = @NO;
    [_material addSubview:_glass];
    [self refreshAppearance];
    _clockSpecular = [CAShapeLayer layer];
    _clockSpecular.fillColor = UIColor.clearColor.CGColor;
    _clockSpecular.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    _clockSpecular.lineWidth = 1.0;
    _clockSpecular.contentsGravity = kCAGravityResize;
    _clockSpecular.contentsScale = UIScreen.mainScreen.scale;
    _clockSpecular.opacity = 1.0;
    _clockSpecular.shadowColor = UIColor.whiteColor.CGColor;
    _clockSpecular.shadowOpacity = 0.55;
    _clockSpecular.shadowRadius = 2.5;
    _clockSpecular.shadowOffset = CGSizeZero;
    [self.layer addSublayer:_clockSpecular];
    _mapping = _editor ? LGClockEditorFieldMap(true) : LGClockFieldMap(true);
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.PosterBoard"])
        _mapping = _posterSlot >= 0 ? LGClockPosterFieldMap(true, (unsigned)_posterSlot) : NULL;
    _producer = mach_absolute_time();
    if (_editor && _posterSlot < 0) {
        static uint64_t editorProducer;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ editorProducer = mach_absolute_time(); });
        _producer = editorProducer;
    }
    LGClockFieldHeader *mapping = _mapping;
    uint64_t producer = _producer;
    if (mapping) dispatch_sync(LGClockFieldQueue(), ^{
        if (mapping->producer == producer) return;
        uint64_t sequence = __atomic_load_n(&mapping->sequence, __ATOMIC_RELAXED);
        uint64_t writing = (sequence + 1) | 1;
        __atomic_store_n(&mapping->sequence, writing, __ATOMIC_RELEASE);
        mapping->magic = LG_CLOCK_FIELD_MAGIC;
        mapping->version = 2;
        __atomic_store_n(&mapping->orientation, 1, __ATOMIC_RELEASE);
        __atomic_store_n(&mapping->producer, producer, __ATOMIC_RELEASE);
        mapping->generation = 0;
        __atomic_store_n(&mapping->consumedGeneration, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&mapping->sequence, writing + 1, __ATOMIC_RELEASE);
    });
    return self;
}

- (void)ensureFieldOwnership {
    [self updateFieldOrientation];
    if (!_editor || _invalidated || !_mapping || !_glyphMask.path ||
        __atomic_load_n(&_mapping->producer, __ATOMIC_ACQUIRE) == _producer) return;
    LGClockFieldHeader *mapping = _mapping;
    uint64_t producer = _producer;
    dispatch_sync(LGClockFieldQueue(), ^{
        uint64_t writing = (__atomic_load_n(&mapping->sequence, __ATOMIC_RELAXED) + 1) | 1;
        __atomic_store_n(&mapping->sequence, writing, __ATOMIC_RELEASE);
        __atomic_store_n(&mapping->producer, producer, __ATOMIC_RELEASE);
        mapping->generation = 0;
        __atomic_store_n(&mapping->consumedGeneration, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&mapping->sequence, writing + 1, __ATOMIC_RELEASE);
    });
    _firstGeneration = 0;
    [self updateFieldOrientation];
    if (_pendingPath) CGPathRelease(_pendingPath);
    _pendingPath = CGPathCreateCopy(_glyphMask.path);
    _pendingSize = _glyphMask.bounds.size;
    _pendingDeferred = NO;
    ++_fieldEpoch;
    [self publishPendingField];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self updateFieldOrientation];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _material.frame = self.bounds;
    _glyphMask.frame = self.bounds;
    _blur.frame = self.bounds;
    _glass.frame = self.bounds;
    _vibrance.frame = self.bounds;
    _clockSpecular.frame = self.bounds;
    [CATransaction commit];
}

- (void)updateFieldOrientation {
    if (!_mapping || _invalidated || !self.window ||
        __atomic_load_n(&_mapping->producer, __ATOMIC_ACQUIRE) != _producer) return;
    id<UICoordinateSpace> fixedSpace = self.window.screen.fixedCoordinateSpace;
    CGPoint origin = [self convertPoint:self.bounds.origin toCoordinateSpace:fixedSpace];
    CGPoint xEnd = [self convertPoint:CGPointMake(CGRectGetMaxX(self.bounds), CGRectGetMinY(self.bounds))
                    toCoordinateSpace:fixedSpace];
    CGPoint xAxis = CGPointMake(xEnd.x - origin.x, xEnd.y - origin.y);
    uint32_t orientation = fabs(xAxis.x) >= fabs(xAxis.y)
        ? (xAxis.x < 0 ? 2 : 1) : (xAxis.y > 0 ? 3 : 4);
    if (__atomic_exchange_n(&_mapping->orientation, orientation, __ATOMIC_ACQ_REL) != orientation)
        [_glass lgInvalidateFilterContents];
}

- (void)refreshAppearance {
    id configured = LGGlassPreferenceValue(@"Clock.Blur");
    CGFloat radius = [configured respondsToSelector:@selector(doubleValue)]
        ? [configured doubleValue] : kLGHostRegistry[LGHostIdentifierClock].blur;
    if (!isfinite(radius)) radius = kLGHostRegistry[LGHostIdentifierClock].blur;
    _blur.blurRadius = MIN(50.0, MAX(0.0, radius));
    _blur.hidden = _blur.blurRadius <= 0.0;
    [_blur applyFilters];
    [_glass applyFilters];
}

- (BOOL)fieldReady {
    return _mapping && _firstGeneration &&
        __atomic_load_n(&_mapping->producer, __ATOMIC_ACQUIRE) == _producer &&
        __atomic_load_n(&_mapping->consumedGeneration, __ATOMIC_ACQUIRE) >= _firstGeneration &&
        _glass.lgFilterAttached;
}

- (void)invalidateField {
    if (_invalidated) return;
    _invalidated = YES;
    self.hidden = YES;
    if (_editor) return;
    LGClockFieldHeader *mapping = _mapping;
    uint64_t producer = _producer;
    if (mapping) dispatch_async(LGClockFieldQueue(), ^{
        if (mapping->producer != producer) return;
        uint64_t writing = (__atomic_load_n(&mapping->sequence, __ATOMIC_RELAXED) + 1) | 1;
        __atomic_store_n(&mapping->sequence, writing, __ATOMIC_RELEASE);
        mapping->generation = 0;
        __atomic_store_n(&mapping->sequence, writing + 1, __ATOMIC_RELEASE);
    });
}

- (void)dealloc {
    if (_posterSlot >= 0) LGClockPosterSlots[_posterSlot] = NO;
    if (_pendingPath) CGPathRelease(_pendingPath);
}

- (void)setGlyphPath:(CGPathRef)path canvasSize:(CGSize)size deferRendering:(BOOL)deferRendering {
    ++_digitTransition;
    if (deferRendering && !_glyphMask.sublayers.count && _mapping && !_invalidated && path) {
        if (_pendingPath) CGPathRelease(_pendingPath);
        _pendingPath = CGPathCreateCopy(path);
        _pendingSize = size;
        _pendingDeferred = YES;
        [self publishPendingField];
        return;
    }
    ++_fieldEpoch;
    [_glyphMask.sublayers makeObjectsPerformSelector:@selector(removeFromSuperlayer)];
    [_clockSpecular.sublayers makeObjectsPerformSelector:@selector(removeFromSuperlayer)];
    CGFloat screenScale = self.window.screen.scale ?: UIScreen.mainScreen.scale;
    id configuredBezel = LGGlassPreferenceValue(@"Clock.BezelWidth");
    CGFloat bezel = [configuredBezel respondsToSelector:@selector(doubleValue)]
        ? [configuredBezel doubleValue] : kLGHostRegistry[LGHostIdentifierClock].bezelWidthPoints;
    if (!isfinite(bezel)) bezel = kLGHostRegistry[LGHostIdentifierClock].bezelWidthPoints;
    bezel = MIN(100.0, MAX(0.0, bezel));
    CGImageRef specularImage = LGClockGenerateSpecularImageForPath(path, size, bezel, screenScale);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _vibrance.frame = (CGRect){CGPointZero, size};
    _material.frame = (CGRect){CGPointZero, size};
    _glyphMask.frame = (CGRect){CGPointZero, size};
    _glyphMask.path = path;
    if (!_blur.hidden) {
        @try { [_blur.layer setValue:NSUUID.UUID.UUIDString forKey:@"groupName"]; }
        @catch (__unused NSException *exception) {}
    }
    _blur.frame = (CGRect){CGPointZero, size};
    _glass.frame = (CGRect){CGPointZero, size};
    _clockSpecular.frame = (CGRect){CGPointZero, size};
    _clockSpecular.contents = specularImage ? (__bridge id)specularImage : nil;
    _clockSpecular.path = specularImage ? NULL : path;
    [CATransaction commit];
    if (specularImage) CGImageRelease(specularImage);
    if (_invalidated || !_mapping || !path) return;
    if (_pendingPath) CGPathRelease(_pendingPath);
    _pendingPath = CGPathCreateCopy(path);
    _pendingSize = size;
    _pendingDeferred = NO;
    [self publishPendingField];
}

- (void)transitionDigits:(NSArray *)paths text:(NSString *)text animated:(BOOL)animated {
    NSArray *oldPaths = _digitPaths;
    NSString *oldText = _digitText;
    _digitPaths = [paths copy];
    _digitText = [text copy];
    if (!animated || !self.window || oldText.length != text.length ||
        oldPaths.count != text.length || paths.count != text.length ||
        [oldText isEqualToString:text]) return;

    NSUInteger transition = _digitTransition;
    CGPathRef finalPath = CGPathCreateCopy(_glyphMask.path);
    id finalSpecular = _clockSpecular.contents;
    CGPathRef finalSpecularPath = _clockSpecular.path ? CGPathCreateCopy(_clockSpecular.path) : NULL;
    CGFloat scale = self.window.screen.scale;
    id configured = LGGlassPreferenceValue(@"Clock.BezelWidth");
    CGFloat bezel = [configured respondsToSelector:@selector(doubleValue)]
        ? [configured doubleValue] : kLGHostRegistry[LGHostIdentifierClock].bezelWidthPoints;
    if (!isfinite(bezel)) bezel = kLGHostRegistry[LGHostIdentifierClock].bezelWidthPoints;
    bezel = MIN(100.0, MAX(0.0, bezel));
    CFTimeInterval now = [_glyphMask convertTime:CACurrentMediaTime() fromLayer:nil];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _glyphMask.path = NULL;
    _clockSpecular.path = NULL;
    _clockSpecular.contents = nil;
    for (NSUInteger i = 0; i < paths.count; i++) {
        BOOL changed = [oldText characterAtIndex:i] != [text characterAtIndex:i];
        for (NSUInteger phase = changed ? 0 : 1; phase < 2; phase++) {
            CGPathRef path = (__bridge CGPathRef)(phase ? paths[i] : oldPaths[i]);
            if (CGPathIsEmpty(path)) continue;
            CAShapeLayer *mask = [CAShapeLayer layer];
            mask.frame = self.bounds;
            mask.path = path;
            mask.fillColor = UIColor.whiteColor.CGColor;
            [_glyphMask addSublayer:mask];
            CAShapeLayer *spec = [CAShapeLayer layer];
            spec.frame = self.bounds;
            spec.contentsScale = scale;
            CGImageRef image = LGClockGenerateSpecularImageForPath(path, self.bounds.size, bezel, scale);
            spec.contents = image ? (__bridge id)image : nil;
            if (image) CGImageRelease(image);
            if (!image) {
                spec.path = path;
                spec.fillColor = UIColor.clearColor.CGColor;
                spec.strokeColor = _clockSpecular.strokeColor;
                spec.lineWidth = _clockSpecular.lineWidth;
            }
            [_clockSpecular addSublayer:spec];
            if (!changed) continue;
            NSArray<NSNumber *> *times = phase
                ? @[@0, @0.06611, @0.10043, @0.20029, @0.36625, @0.53374, @0.69897,
                    @0.86647, @1.03332, @1.19865, @1.36632, @1.53336, @1.566]
                : @[@0, @0.02421, @0.03389, @0.06611, @0.10043, @0.13361];
            NSArray<NSNumber *> *heights = phase
                ? @[@1.5, @1.5, @1.2717433, @0.8919396, @0.5674996, @0.3677359,
                    @0.2317529, @0.1371188, @0.0723925, @0.0307417, @0.007669,
                    @0.0000229, @0]
                : @[@1.5, @1.5, @1.4990845, @1.414155, @1.1030216, @0];
            NSCAssert(times.count == heights.count, @"Clock wipe samples must have matching times and positions");
            CFTimeInterval duration = times.lastObject.doubleValue;
            NSMutableArray *keyTimes = [NSMutableArray arrayWithCapacity:times.count];
            NSMutableArray *starts = [NSMutableArray arrayWithCapacity:times.count];
            NSMutableArray *ends = [NSMutableArray arrayWithCapacity:times.count];
            for (NSUInteger sample = 0; sample < times.count; sample++) {
                [keyTimes addObject:@(times[sample].doubleValue / duration)];
                [starts addObject:[NSValue valueWithCGPoint:CGPointMake(0, heights[sample].doubleValue)]];
                [ends addObject:[NSValue valueWithCGPoint:CGPointMake(0, heights[sample].doubleValue - 0.5)]];
            }
            for (CALayer *layer in @[mask, spec]) {
                CAGradientLayer *wipe = [CAGradientLayer layer];
                wipe.frame = CGPathGetPathBoundingBox(path);
                wipe.startPoint = CGPointZero;
                wipe.endPoint = CGPointMake(0, -0.5);
                wipe.colors = @[(id)(phase ? UIColor.whiteColor : UIColor.clearColor).CGColor,
                    (id)[UIColor colorWithWhite:1.0 alpha:0.5].CGColor,
                    (id)(phase ? UIColor.clearColor : UIColor.whiteColor).CGColor];
                wipe.locations = @[@0, @0.5, @1];
                layer.mask = wipe;
                CAKeyframeAnimation *start = [CAKeyframeAnimation animationWithKeyPath:@"startPoint"];
                start.values = starts;
                start.keyTimes = keyTimes;
                start.beginTime = now;
                start.duration = duration;
                start.calculationMode = kCAAnimationLinear;
                start.fillMode = kCAFillModeBoth;
                start.removedOnCompletion = NO;
                [wipe addAnimation:start forKey:@"digitWipeStart"];
                CAKeyframeAnimation *end = [start copy];
                end.keyPath = @"endPoint";
                end.values = ends;
                [wipe addAnimation:end forKey:@"digitWipeEnd"];
            }
        }
    }
    [CATransaction commit];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (transition == self->_digitTransition) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            [self->_glyphMask.sublayers makeObjectsPerformSelector:@selector(removeFromSuperlayer)];
            [self->_clockSpecular.sublayers makeObjectsPerformSelector:@selector(removeFromSuperlayer)];
            self->_glyphMask.path = finalPath;
            self->_clockSpecular.contents = finalSpecular;
            self->_clockSpecular.path = finalSpecularPath;
            [CATransaction commit];
        }
        CGPathRelease(finalPath);
        if (finalSpecularPath) CGPathRelease(finalSpecularPath);
    });
}

- (void)publishPendingField {
    if (_busy || !_pendingPath || _invalidated) return;
    _busy = YES;
    CGPathRef path = _pendingPath;
    _pendingPath = NULL;
    CGSize size = _pendingSize;
    BOOL deferred = _pendingDeferred;
    NSUInteger epoch = _fieldEpoch;
    CGFloat scale = self.window.screen.scale ?: UIScreen.mainScreen.scale;
    id configured = LGGlassPreferenceValue(@"Clock.BezelWidth");
    CGFloat bezel = [configured respondsToSelector:@selector(doubleValue)]
        ? [configured doubleValue] : kLGHostRegistry[LGHostIdentifierClock].bezelWidthPoints;
    if (!isfinite(bezel)) bezel = kLGHostRegistry[LGHostIdentifierClock].bezelWidthPoints;
    bezel = MIN(100.0, MAX(0.0, bezel));
    LGClockFieldHeader *mapping = _mapping;
    uint64_t producer = _producer;
    __weak LGClockGlassView *weakSelf = self;
    dispatch_async(LGClockFieldQueue(), ^{
        @autoreleasepool {
            CFTimeInterval started = CACurrentMediaTime();
            __block uint32_t width = 0, height = 0;
            __block NSData *field;
            __block CGImageRef specular = NULL;
            if (deferred) {
                dispatch_apply(2, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t index) {
                    @autoreleasepool {
                        if (index == 0) field = LGClockMakeField(path, size, &width, &height);
                        else specular = LGClockGenerateSpecularImageForPath(path, size, bezel, scale);
                    }
                });
            } else {
                field = LGClockMakeField(path, size, &width, &height);
            }
            CFTimeInterval elapsed = CACurrentMediaTime() - started;
            dispatch_async(dispatch_get_main_queue(), ^{
                LGClockGlassView *view = weakSelf;
                if (view && !view->_invalidated) {
                    view->_busy = NO;
                    if (epoch == view->_fieldEpoch && field.length &&
                        field.length <= LG_CLOCK_FIELD_CAPACITY &&
                        __atomic_load_n(&mapping->producer, __ATOMIC_ACQUIRE) == producer) {
                        uint64_t generation = mach_absolute_time();
                        uint64_t writing = (__atomic_load_n(&mapping->sequence, __ATOMIC_RELAXED) + 1) | 1;
                        __atomic_store_n(&mapping->sequence, writing, __ATOMIC_RELEASE);
                        memcpy(mapping + 1, field.bytes, field.length);
                        mapping->width = width;
                        mapping->height = height;
                        mapping->pointWidth = size.width;
                        mapping->pointHeight = size.height;
                        mapping->generation = generation;
                        __atomic_store_n(&mapping->sequence, writing + 1, __ATOMIC_RELEASE);
                        if (!view->_firstGeneration) view->_firstGeneration = generation;
                        [CATransaction begin];
                        [CATransaction setDisableActions:YES];
                        if (deferred) {
                            CGRect bounds = (CGRect){CGPointZero, size};
                            view->_material.frame = bounds;
                            view->_glyphMask.frame = bounds;
                            view->_blur.frame = bounds;
                            view->_vibrance.frame = bounds;
                            view->_glass.frame = bounds;
                            view->_clockSpecular.frame = bounds;
                            view->_glyphMask.path = path;
                            view->_clockSpecular.contents = specular ? (__bridge id)specular : nil;
                            view->_clockSpecular.path = specular ? NULL : path;
                            if (!view->_blur.hidden) {
                                @try { [view->_blur.layer setValue:NSUUID.UUID.UUIDString forKey:@"groupName"]; }
                                @catch (__unused NSException *exception) {}
                            }
                        }
                        [view->_glass lgInvalidateFilterContents];
                        [CATransaction commit];
                        if (view->_publishedCount++ < 3)
                            LGLog(@"[ClockField] generation=%llu size=%ux%u cost=%.2fms deferred=%d", generation, width, height, elapsed * 1000, deferred);
                    }
                    [view publishPendingField];
                }
                if (specular) CGImageRelease(specular);
                CGPathRelease(path);
            });
        }
    });
}
@end
