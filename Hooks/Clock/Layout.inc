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
        // only views starting below the clock can push it up
        // a scrolled up list header would squash it to nothing at boot
        if (rect.size.width > timeView.bounds.size.width * 0.5 &&
            rect.size.height >= 24.0 && CGRectGetMinY(rect) > top &&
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
        (availableHeight / screenScale - kLGClockMinimumHeight) / (kLGClockMaximumHeight - kLGClockMinimumHeight)));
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

static void LGClockLogColorProbe(UIView *view, NSString *stage, NSString *details) {
    // always logged, once per view
    static NSSet<NSString *> *decisions;
    static dispatch_once_t decisionsOnce;
    dispatch_once(&decisionsOnce, ^{
        decisions = [NSSet setWithArray:@[@"skip", @"defer-height", @"missing-source", @"owner-missing", @"no-glass"]];
    });
    BOOL decision = [decisions containsObject:stage];
    if (!decision && !LGDebugLoggingEnabled()) return;
    static NSMapTable<UIView *, NSMutableDictionary<NSString *, NSString *> *> *states;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ states = [NSMapTable weakToStrongObjectsMapTable]; });
    NSMutableDictionary *viewStates = [states objectForKey:view];
    if (!viewStates) {
        viewStates = [NSMutableDictionary dictionary];
        [states setObject:viewStates forKey:view];
    }
    if ([viewStates[stage] isEqualToString:details]) return;
    viewStates[stage] = details;
    (decision ? LGLogAlways : LGLog)(@"[ClockColor] probe process=%@ view=%p class=%@ stage=%@ %@",
        NSProcessInfo.processInfo.processName, view, NSStringFromClass(view.class), stage, details);
}

static NSString *LGClockViewChain(UIView *view, NSUInteger limit) {
    NSMutableArray<NSString *> *chain = [NSMutableArray array];
    for (UIView *ancestor = view; ancestor && chain.count < limit; ancestor = ancestor.superview)
        [chain addObject:[NSString stringWithFormat:@"%@(h=%d,a=%.2f)", NSStringFromClass(ancestor.class), ancestor.hidden, ancestor.alpha]];
    return [chain componentsJoinedByString:@" < "];
}

static void LGClockAppendLabels(NSMutableString *out, UIView *root, NSUInteger depth, NSUInteger *remaining) {
    if (!root || depth > 12 || *remaining == 0) return;
    if ([root isKindOfClass:UILabel.class]) {
        --*remaining;
        UILabel *label = (UILabel *)root;
        NSString *text = label.attributedText.string.length ? label.attributedText.string : label.text;
        UIFont *font = label.attributedText.length ? [label.attributedText attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] : label.font;
        [out appendFormat:@"\n  label=%@ text=%@ attr=%lu frame=%@ hidden=%d alpha=%.2f font=%@/%.1f color=%@",
            NSStringFromClass(label.class), text ?: @"", (unsigned long)label.attributedText.length,
            NSStringFromCGRect(label.frame), label.hidden, label.alpha,
            font.fontName ?: @"(nil)", font.pointSize, label.textColor];
    }
    for (UIView *child in root.subviews)
        LGClockAppendLabels(out, child, depth + 1, remaining);
}

static void LGClockLogDiagnostic(UIView *timeView, UILabel *label, NSString *text,
                                 BOOL legacy, BOOL editor, BOOL poster, BOOL eligible) {
    static NSMapTable<UIView *, NSString *> *states;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ states = [NSMapTable weakToStrongObjectsMapTable]; });
    static NSUInteger count;
    if (count >= 30) return;

    NSMutableString *out = [NSMutableString stringWithFormat:
        @"marker=clock-diag os=%@ process=%@ bundle=%@ timeView=%@ super=%@ window=%@ frame=%@ bounds=%@ hidden=%d alpha=%.2f legacy=%d editor=%d poster=%d eligible=%d host=%d posterBoard=%d posterProvider=%d",
        UIDevice.currentDevice.systemVersion, NSProcessInfo.processInfo.processName,
        NSBundle.mainBundle.bundleIdentifier ?: @"(nil)", NSStringFromClass(timeView.class),
        NSStringFromClass(timeView.superview.class), NSStringFromClass(timeView.window.class),
        NSStringFromCGRect(timeView.frame), NSStringFromCGRect(timeView.bounds),
        timeView.hidden, timeView.alpha, legacy, editor, poster, eligible,
        lgHostEnabled(@"Clock"), gLGClockPosterBoard, gLGClockPosterProcess];
    [out appendFormat:@"\n chain=%@", LGClockViewChain(timeView, 12)];
    for (NSString *ivar in @[@"_textLabel", @"_lookasideLabel", @"_timeLabel"]) {
        id value = LGClockObjectIvar(timeView, ivar.UTF8String);
        NSString *valueText = @"";
        if ([value isKindOfClass:UILabel.class]) {
            UILabel *valueLabel = (UILabel *)value;
            valueText = valueLabel.attributedText.string.length ? valueLabel.attributedText.string : valueLabel.text;
        }
        [out appendFormat:@"\n  ivar=%@ class=%@ text=%@", ivar,
            value ? NSStringFromClass([value class]) : @"(nil)", valueText ?: @""];
    }
    UIFont *prototype = LGClockPrototypeFont();
    [out appendFormat:@"\n  selectedLabel=%@ text=%@ attr=%lu prototypeFont=%@/%.1f",
        label ? NSStringFromClass(label.class) : @"(nil)", text ?: @"", (unsigned long)text.length,
        prototype.fontName ?: @"(nil)", prototype.pointSize];
    NSUInteger remaining = 32;
    [out appendString:@"\n labels:"];
    LGClockAppendLabels(out, timeView, 0, &remaining);
    UIView *owner = timeView;
    while (owner && ![NSStringFromClass(owner.class) isEqualToString:@"SBFLockScreenDateView"] &&
           ![NSStringFromClass(owner.class) isEqualToString:@"CSProminentDisplayView"])
        owner = owner.superview;
    if (owner && owner != timeView) {
        [out appendFormat:@"\n owner=%@ frame=%@ chain=%@ labels:",
            NSStringFromClass(owner.class), NSStringFromCGRect(owner.frame), LGClockViewChain(owner, 8)];
        remaining = 32;
        LGClockAppendLabels(out, owner, 0, &remaining);
    }
    NSString *signature = [out copy];
    if ([[states objectForKey:timeView] isEqualToString:signature]) return;
    [states setObject:signature forKey:timeView];
    count++;
    LGLog(@"[ClockDiag] %@", out);
}

static UILabel *LGClockDateLabel(UIView *view, UILabel *timeLabel, NSUInteger *remaining) {
    if (!view || !*remaining) return nil;
    --*remaining;
    if ([view isKindOfClass:UILabel.class] && view != timeLabel) {
        UILabel *label = (UILabel *)view;
        NSString *text = label.attributedText.string.length ? label.attributedText.string : label.text;
        if (text.length) return label;
    }
    for (UIView *child in view.subviews) {
        UILabel *match = LGClockDateLabel(child, timeLabel, remaining);
        if (match) return match;
    }
    return nil;
}

@protocol LGClockVibrancyHost
@property (nonatomic, readonly) UIView *vibrancyEffectView;
@end

static UIView *LGClockVibrancyViewForClock(UIView *timeView) {
    for (UIView *view = timeView; view; view = view.superview) {
        if ([NSStringFromClass(view.class) isEqualToString:@"BSUIVibrancyEffectView"]) return view;
        if ([view respondsToSelector:@selector(vibrancyEffectView)]) {
            UIView *candidate = [(id<LGClockVibrancyHost>)view vibrancyEffectView];
            if ([NSStringFromClass(candidate.class) isEqualToString:@"BSUIVibrancyEffectView"])
                return candidate;
        }
    }
    return nil;
}

static UIColor *LGClockVibrancyColor(UIView *vibrancy) {
    if (!vibrancy) return nil;
    id configuration = [vibrancy respondsToSelector:@selector(configuration)]
        ? [(id)vibrancy configuration] : LGClockObjectIvar(vibrancy, "_configuration");
    UIColor *color = LGClockObjectIvar(configuration, "_color");
    if (![color isKindOfClass:UIColor.class]) color = LGClockObjectIvar(configuration, "color");
    return [color isKindOfClass:UIColor.class] ? color : nil;
}

static UIColor *LGClockPreferenceTintColor(UITraitCollection *traits) {
    UITraitCollection *resolved = traits ?: LGMainScreen().traitCollection;
    BOOL dark = resolved.userInterfaceStyle == UIUserInterfaceStyleDark;
    const LGHostDefinition *host = &kLGHostRegistry[LGHostIdentifierClock];
    NSString *key = dark ? @"Clock.DarkTintColor" : @"Clock.LightTintColor";
    NSString *hex = LG_prefString(key, nil);
    UIColor *color = LGColorFromRGBAHex(hex);
    if (!color) color = LGColorFromRGBAHex([NSString stringWithUTF8String:dark ? host->darkTintHex : host->lightTintHex]);
    return color;
}

static void LGClockCenterLabel(UIView *label) {
    for (id view in label ? @[ label, label.superview ?: label ] : @[])
        if ([view respondsToSelector:@selector(setTextAlignment:)] && [view textAlignment] != NSTextAlignmentCenter)
            [view setTextAlignment:NSTextAlignmentCenter];
}

// one path per character
static NSArray *LGClockGlyphPaths(NSString *text, UIFont *font) {
    NSMutableArray *paths = [NSMutableArray arrayWithCapacity:text.length];
    for (NSUInteger i = 0; i < text.length; i++) [paths addObject:CFBridgingRelease(CGPathCreateMutable())];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)
        [[NSAttributedString alloc] initWithString:text attributes:@{NSFontAttributeName: font}]);
    for (id entry in (__bridge NSArray *)CTLineGetGlyphRuns(line)) {
        CTRunRef run = (__bridge CTRunRef)entry;
        CTFontRef runFont = (__bridge CTFontRef)((__bridge NSDictionary *)CTRunGetAttributes(run))[(id)kCTFontAttributeName];
        for (CFIndex index = 0; index < CTRunGetGlyphCount(run); index++) {
            CGGlyph glyph;
            CGPoint position;
            CFIndex character;
            CTRunGetGlyphs(run, CFRangeMake(index, 1), &glyph);
            CTRunGetPositions(run, CFRangeMake(index, 1), &position);
            CTRunGetStringIndices(run, CFRangeMake(index, 1), &character);
            CGPathRef outline = CTFontCreatePathForGlyph(runFont, glyph, NULL);
            if (!outline) continue;
            CGAffineTransform transform = CGAffineTransformMake(1, 0, 0, -1, position.x, -position.y);
            if (character >= 0 && (NSUInteger)character < paths.count)
                CGPathAddPath((__bridge CGMutablePathRef)paths[character], &transform, outline);
            CGPathRelease(outline);
        }
    }
    CFRelease(line);
    return paths;
}

static CGPathRef LGClockCreateJoinedPath(NSArray *paths, const CGAffineTransform *transform) {
    CGMutablePathRef joined = CGPathCreateMutable();
    for (id path in paths) CGPathAddPath(joined, transform, (__bridge CGPathRef)path);
    return joined;
}

static void LGClockUpdateTime(UIView *timeView) {
    LGClockArtworkState *artwork = objc_getAssociatedObject(timeView, kLGClockArtworkStateKey);
    [artwork restoreDate];
    BOOL legacy = LGClockIsLegacyDateView(timeView);
    LGClockReplacementTimeView *replacement =
        objc_getAssociatedObject(timeView, kLGClockReplacementTimeKey);
    UIViewController *editor = LGClockEditorController(timeView);
    UIView *posterCell = LGClockPosterCell(timeView);
    NSDictionary *posterInfo = posterCell ? LGClockPosterInfo(posterCell) : nil;
    NSDictionary *style = posterCell ? LGClockValidatedStyle(posterInfo[LGClockPosterStyleKey]) : gLGClockSavedStyle;
    NSNumber *progress = posterCell ? LGClockValidatedProgress(posterInfo[LGClockPosterProgressKey]) : gLGClockSavedProgress;
    if (posterCell && LGDebugLoggingEnabled()) {
        static NSMapTable<UIView *, NSString *> *lastPosterStyle;
        if (!lastPosterStyle) lastPosterStyle = [NSMapTable weakToStrongObjectsMapTable];
        NSString *signature = [NSString stringWithFormat:@"style=%@ progress=%@", style, progress];
        if (![[lastPosterStyle objectForKey:posterCell] isEqualToString:signature]) {
            [lastPosterStyle setObject:signature forKey:posterCell];
            LGLog(@"[ClockPosterStyle] cell=%p timeView=%p class=%@ editor=%d infoKeys=%@ perPoster=%@ savedStyle=%@ savedProgress=%@", posterCell, timeView, NSStringFromClass(timeView.class), editor != nil, posterInfo.allKeys, signature, gLGClockSavedStyle, gLGClockSavedProgress);
        }
    }
    BOOL eligible = editor || posterCell || [NSStringFromClass(timeView.window.class) isEqualToString:@"SBCoverSheetWindow"];
    LGClockLogColorProbe(timeView, @"enter", [NSString stringWithFormat:@"legacy=%d editor=%d poster=%d eligible=%d class=%@ super=%@ window=%@ bounds=%@",
        legacy, editor != nil, posterCell != nil, eligible, NSStringFromClass(timeView.class),
        NSStringFromClass(timeView.superview.class), NSStringFromClass(timeView.window.class), NSStringFromCGRect(timeView.bounds)]);
    if (legacy && eligible) LGClockInstallLiteEditor(timeView.window);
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
    if (!eligible || !lgHostEnabled(@"Clock") || !modern) {
        LGClockLogColorProbe(timeView, @"skip", [NSString stringWithFormat:@"attached=%d host=%d modern=%d",
            eligible, lgHostEnabled(@"Clock"), modern]);
        LGClockRestoreArtwork(timeView, @"skip-ineligible-or-nonmodern");
        [replacement.glass invalidateField];
        [replacement.glass removeFromSuperview];
        [replacement restoreStockContent];
        [replacement removeFromSuperview];
        objc_setAssociatedObject(timeView, kLGClockReplacementTimeKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    CALayer *presentedTimeLayer = timeView.layer.presentationLayer;
    CGFloat nativeAlpha = presentedTimeLayer ? presentedTimeLayer.opacity : timeView.alpha;
    if (!editor && (timeView.hidden || nativeAlpha <= 0.01)) {
        LGClockLogColorProbe(timeView, @"hidden", [NSString stringWithFormat:@"hidden=%d alpha=%.3f", timeView.hidden, nativeAlpha]);
        [artwork log:@"early-return hidden"];
        [artwork update:gLGClockArtworkVisible];
        replacement.hidden = YES;
        replacement.glass.hidden = YES;
        return;
    }
    UIView *nativeTime = legacy ? LGClockObjectIvar(timeView, "_timeLabel") : nil;
    id candidate = LGClockObjectIvar(legacy ? nativeTime : timeView,
                                   legacy ? "_lookasideLabel" : "_textLabel");
    UILabel *label = [candidate isKindOfClass:UILabel.class] ? candidate : nil;
    NSString *text = label.attributedText.string.length ? label.attributedText.string : label.text;
    LGClockLogColorProbe(timeView, @"text", [NSString stringWithFormat:@"text=%@ length=%lu label=%@ attributedLength=%lu",
        text ?: @"", (unsigned long)text.length, NSStringFromClass(label.class),
        (unsigned long)label.attributedText.length]);
    LGClockLogDiagnostic(timeView, label, text, legacy, editor != nil, posterCell != nil, eligible);
    if (!label || !text.length || !LGClockPrototypeFont() || CGRectIsEmpty(timeView.bounds)) {
        LGClockLogColorProbe(timeView, @"missing-source", [NSString stringWithFormat:@"label=%@ textLength=%lu font=%d bounds=%@",
            NSStringFromClass(candidate ? [candidate class] : Nil), (unsigned long)text.length,
            LGClockPrototypeFont() != nil, NSStringFromCGRect(timeView.bounds)]);
        [artwork log:@"early-return missing-source"];
        [replacement showStockContent];
        return;
    }
    UIView *dateOwner = timeView;
    NSString *ownerClass = (editor || posterCell) ? @"CSProminentDisplayView" : @"SBFLockScreenDateView";
    while (dateOwner && ![NSStringFromClass(dateOwner.class) isEqualToString:ownerClass])
        dateOwner = dateOwner.superview;
    BOOL legacyDateOwner = [NSStringFromClass(dateOwner.class) isEqualToString:@"SBFLockScreenDateView"];
    if (!dateOwner) {
        LGClockLogColorProbe(timeView, @"owner-missing", [NSString stringWithFormat:@"ownerClass=%@ window=%@ chain=%@",
            ownerClass, NSStringFromClass(timeView.window.class), LGClockViewChain(timeView, 12)]);
    }
    NSUInteger remaining = 128;
    UIView *subtitle = LGClockFindView(dateOwner, NSClassFromString(legacy
        ? @"SBFLockScreenDateSubtitleDateView" : @"CSProminentSubtitleDateView"), &remaining);
    LGClockUpdateDate(subtitle);
    remaining = 16;
    UIView *dateLabel = LGClockFindView(subtitle, UILabel.class, &remaining);
    if (!dateLabel) {
        remaining = 128;
        dateLabel = LGClockDateLabel(dateOwner, label, &remaining);
    }
    UIColor *labelClockColor = label.textColor;
    if (label.attributedText.length) {
        id foreground = [label.attributedText attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:NULL];
        if ([foreground isKindOfClass:UIColor.class]) labelClockColor = foreground;
    }
    UIColor *clockColor = labelClockColor;
    UIView *vibrancy = nil;
    UIColor *materialColor = nil;
    if (LGIsAtLeastiOS16()) {
        vibrancy = LGClockVibrancyViewForClock(timeView);
        materialColor = LGClockVibrancyColor(vibrancy);
        if (materialColor) clockColor = materialColor;
    } else {
        clockColor = LGClockPreferenceTintColor(timeView.traitCollection) ?: labelClockColor;
    }
    NSArray *materialComponents = LGClockColorComponents(materialColor, timeView.traitCollection);
    NSArray *appliedComponents = LGClockColorComponents(clockColor, timeView.traitCollection);
    LGClockLogColorProbe(timeView, @"source", [NSString stringWithFormat:@"legacy=%d legacyDateOwner=%d editor=%d poster=%d owner=%@ label=%@ vibrancy=%@ material=%@ applied=%@",
        legacy, legacyDateOwner, editor != nil, posterCell != nil, NSStringFromClass(dateOwner.class),
        LGClockColorComponents(labelClockColor, timeView.traitCollection), NSStringFromClass([vibrancy class]),
        materialComponents, appliedComponents]);
    CGRect nativeDateFrame = subtitle.frame;
    if (legacy && subtitle) {
        CGFloat dateOffset = -23.0;
        if (fabs(nativeDateFrame.origin.y - dateOffset) > 0.01) replacement.stockDateFrame = nativeDateFrame;
        CGRect frame = nativeDateFrame;
        CGFloat scale = timeView.contentScaleFactor ?: 1.0;
        frame.origin.x = round((CGRectGetWidth(timeView.bounds) - frame.size.width) * 0.5 * scale) / scale;
        frame.origin.y = dateOffset;
        LGClockCenterLabel(dateLabel);
        [UIView performWithoutAnimation:^{ subtitle.frame = frame; }];
    } else LGClockCenterLabel(dateLabel);
    CGFloat top = legacy ? (subtitle ? CGRectGetMaxY(subtitle.frame) : 0.0) + 8.0
        : (dateLabel ? CGRectGetMaxY(LGClockPresentedRect(dateLabel, timeView)) + 8.0 : 8.0);
    top = MAX(8.0, top);
    CGFloat screenScale = LGClockReferenceScale(timeView.window.bounds.size.width);
    CGFloat bottom = top + kLGClockMaximumHeight * screenScale;
    UIView *viewport = posterCell ? dateOwner : timeView.window;
    CGRect windowRect = [timeView convertRect:viewport.bounds fromView:viewport];
    bottom = MIN(bottom, CGRectGetMaxY(windowRect) - 96.0);
    remaining = 400;
    if (!posterCell && !legacy) LGClockFindObstacles(timeView.window, timeView, YES, top, &bottom, &remaining);
    CGFloat availableHeight = MAX(1.0, bottom - top);
    if (availableHeight < 20.0) {
        LGClockLogColorProbe(timeView, @"defer-height", [NSString stringWithFormat:@"top=%.2f bottom=%.2f windowRect=%@ screenScale=%.3f available=%.2f",
            top, bottom, NSStringFromCGRect(windowRect), screenScale, availableHeight]);
        [artwork log:@"early-return defer-height"];
        return;
    }
    CGFloat maximumHeight = availableHeight;
    if (!editor && progress) {
        CGFloat minimum = kLGClockMinimumHeight * screenScale;
        CGFloat maximum = kLGClockMaximumHeight * screenScale;
        availableHeight = MIN(availableHeight,
            minimum + progress.doubleValue * (maximum - minimum));
    }
    if (legacy) {
        maximumHeight = availableHeight;
        CGFloat minimum = MIN(maximumHeight, kLGClockMinimumHeight * screenScale);
        availableHeight = MAX(minimum, maximumHeight - (gLGClockLiteState ? 0.0 : LGClockLegacyScrollDistance(timeView)));
    }
    if (editor) {
        LGClockEditorState *state = LGClockEditorStateForController(editor);
        top = CGRectGetMinY([editor.timeReticleView convertRect:editor.timeReticleView.bounds toView:timeView]) + 10.0;
        top = MAX(0.0, top);
        CGFloat minimum = state.minimumHeight > 0.0 ? state.minimumHeight : kLGClockMinimumHeight * screenScale;
        CGFloat maximum = state.maximumHeight > 0.0 ? state.maximumHeight : kLGClockMaximumHeight * screenScale;
        availableHeight = minimum + [state displayProgress] * (maximum - minimum);
    }
    BOOL artworkEligible = !legacy && !editor && !posterCell && subtitle &&
        [dateLabel isKindOfClass:UILabel.class] &&
        [NSStringFromClass(timeView.window.class) isEqualToString:@"SBCoverSheetWindow"];
    if (!artworkEligible && artwork) {
        LGClockRestoreArtwork(timeView, @"ineligible");
        artwork = nil;
    }
    if (artworkEligible && (gLGClockArtworkVisible || artwork)) {
        if (!artwork) {
            artwork = [LGClockArtworkState new];
            artwork.subtitle = subtitle;
            artwork.dateTransform = CGAffineTransformIdentity;
            artwork.expandedHeight = availableHeight;
            objc_setAssociatedObject(timeView, kLGClockArtworkStateKey, artwork, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [artwork log:@"state-created"];
        }
        if (!artwork.compact && !artwork.animating) artwork.expandedHeight = availableHeight;
        [artwork update:gLGClockArtworkVisible];
        if (!artwork.compact && !artwork.animating) {
            LGClockRestoreArtwork(timeView, @"finished-expanded");
            artwork = nil;
        } else {
            CGFloat minimum = MIN(artwork.expandedHeight, kLGClockMinimumHeight * screenScale);
            availableHeight = artwork.expandedHeight + (minimum - artwork.expandedHeight) * artwork.shape;
        }
    }
    BOOL artworkSolid = artwork.compact;
    BOOL artworkMaterialChanged = artwork && artworkSolid != artwork.solidApplied;
    artwork.solidApplied = artworkSolid;
    CGFloat availableWidth = legacy ? MIN(CGRectGetWidth(timeView.bounds), MAX(1.0, timeView.window.bounds.size.width - 52.0))
        : CGRectGetWidth(timeView.bounds);
    CGSize canvas = CGSizeMake(availableWidth, ceil(kLGClockMaximumHeight * screenScale + MAX(top, 32.0) + 16.0));
    if (!replacement) {
        replacement = [[LGClockReplacementTimeView alloc] initWithFrame:timeView.bounds];
        replacement.userInteractionEnabled = NO;
        replacement.stockLabel = label;
        replacement.stockHidden = label.hidden;
        replacement.stockTimeView = nativeTime;
        replacement.stockTimeHidden = nativeTime.hidden;
        replacement.stockDateView = legacy ? subtitle : nil;
        replacement.stockDateFrame = nativeDateFrame;
        [(dateOwner ?: timeView) addSubview:replacement];
        objc_setAssociatedObject(timeView, kLGClockReplacementTimeKey, replacement,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    replacement.renderedMaximumHeight = maximumHeight;
    BOOL canvasChanged = !CGSizeEqualToSize(replacement.bounds.size, canvas);
    if (!replacement.glass && dateOwner) {
        replacement.glass = [[LGClockGlassView alloc] initWithFrame:(CGRect){CGPointZero, canvas}];
        [dateOwner addSubview:replacement.glass];
    }
    if (!replacement.glass) {
        LGClockLogColorProbe(timeView, @"no-glass", [NSString stringWithFormat:@"owner=%@ replacement=%p hidden=%d",
            NSStringFromClass(dateOwner.class), replacement, replacement.hidden]);
    }
    CAShapeLayer *shape = (CAShapeLayer *)replacement.layer;
    BOOL textChanged = ![replacement.renderedText isEqualToString:text];
    BOOL geometryChanged = fabs(replacement.renderedHeight - availableHeight) > 1.0 / 64.0 ||
        fabs(replacement.renderedWidth - availableWidth) > 1.0 / 64.0 ||
        fabs(replacement.renderedTop - top) > 1.0 / 64.0 || canvasChanged;
    if (textChanged || geometryChanged || artworkMaterialChanged || replacement.renderedWeight != weight || replacement.renderedSoftness != softness) {
        UIFont *font = LGClockAdaptiveFont(text, availableHeight, availableWidth, screenScale, weight, softness);
        NSArray *digitPaths = LGClockGlyphPaths(text, font);
        CGPathRef path = LGClockCreateJoinedPath(digitPaths, NULL);
        CGRect ink = CGPathGetPathBoundingBox(path);
        CGPathRelease(path);
        LGClockLogColorProbe(timeView, @"path", [NSString stringWithFormat:@"text=%@ length=%lu font=%@ size=%.2f ink=%@ available=%.1fx%.1f",
            text, (unsigned long)text.length, font.fontName, font.pointSize,
            NSStringFromCGRect(ink), availableWidth, availableHeight]);
        if (CGRectIsEmpty(ink) || CGRectIsInfinite(ink)) {
            [replacement showStockContent];
            return;
        }
        CGFloat scale = MIN(1.0, MIN(availableWidth / ink.size.width,
                                    availableHeight / ink.size.height));
        CGAffineTransform placement = CGAffineTransformMake(scale, 0, 0, scale,
            (availableWidth - ink.size.width * scale) * 0.5 - ink.origin.x * scale,
            top - ink.origin.y * scale);
        CGPathRef placed = LGClockCreateJoinedPath(digitPaths, &placement);
        NSMutableArray *placedDigits = [NSMutableArray arrayWithCapacity:digitPaths.count];
        for (id digit in digitPaths)
            [placedDigits addObject:CFBridgingRelease(CGPathCreateCopyByTransformingPath(
                (__bridge CGPathRef)digit, &placement))];
        if (!artworkSolid) [replacement.glass setGlyphPath:placed canvasSize:canvas deferRendering:!textChanged && !artworkMaterialChanged];
        if (!artworkSolid) [replacement.glass transitionDigits:placedDigits text:text animated:
            !artwork && textChanged && !geometryChanged && replacement.renderedWeight == weight &&
            replacement.renderedSoftness == softness &&
            !replacement.glass.hidden && replacement.glass.alpha > 0.01 &&
            !UIAccessibilityIsReduceMotionEnabled()];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [shape removeAnimationForKey:@"clockHeight"];
        shape.path = placed;
        [CATransaction commit];
        CGPathRelease(placed);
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
        [replacement showStockContent];
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    replacement.transform = CGAffineTransformIdentity;
    CGRect glassRect = LGClockPresentedRect(timeView, dateOwner ?: timeView);
    if (legacy) glassRect.origin.x += (CGRectGetWidth(timeView.bounds) - canvas.width) * 0.5;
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
        replacement.hidden = legacy || timeView.hidden;
        replacement.alpha = nativeAlpha;
        replacement.glass.hidden = timeView.hidden;
        replacement.glass.alpha = nativeAlpha;
    }
    if (artwork) {
        CGFloat compactScale = 22.0 / (130.0 * screenScale);
        CGFloat scale = 1.0 + (compactScale - 1.0) * artwork.root;
        UILabel *dateText = (UILabel *)dateLabel;
        CGRect dateRect = [dateOwner convertRect:dateText.bounds fromView:dateText];
        CGFloat dateWidth = MIN(CGRectGetWidth(dateRect), [dateText sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)].width);
        CGFloat dateLeft = CGRectGetMidX(dateRect) - dateWidth * 0.5;
        CGFloat clockWidth = LGClockAdvance(text, LGClockSizedFont(22, 100, 100, weight, softness));
        CGFloat groupLeft = (CGRectGetWidth(dateOwner.bounds) - clockWidth - 22.0 - dateWidth) * 0.5;
        CGFloat offset = groupLeft + clockWidth + 22.0 - dateLeft;
        CGPoint zero = [subtitle.superview convertPoint:CGPointZero fromView:dateOwner];
        CGPoint shifted = [subtitle.superview convertPoint:CGPointMake(offset * artwork.date, 0) fromView:dateOwner];
        CGAffineTransform dateTransform = CGAffineTransformConcat(artwork.dateTransform,
            CGAffineTransformMakeTranslation(shifted.x - zero.x, shifted.y - zero.y));
        [UIView performWithoutAnimation:^{ subtitle.transform = dateTransform; }];
        CGFloat targetY = CGRectGetMinY(dateRect) + (CGRectGetHeight(dateRect) - dateText.font.lineHeight) * 0.5 +
            dateText.font.ascender - dateText.font.capHeight * 0.5;
        CGPoint source = CGPointMake(replacement.center.x + (CGRectGetMidX(ink) - canvas.width * 0.5) * scaleX,
                                    replacement.center.y + (CGRectGetMidY(ink) - canvas.height * 0.5) * scaleY);
        CGPoint target = CGPointMake(groupLeft + clockWidth * 0.5, targetY);
        CGPoint center = CGPointMake(source.x + (target.x - source.x) * artwork.root,
                                     source.y + (target.y - source.y) * artwork.root);
        replacement.transform = CGAffineTransformMakeScale(scaleX * scale, scaleY * scale);
        replacement.center = CGPointMake(center.x - (CGRectGetMidX(ink) - canvas.width * 0.5) * scaleX * scale,
                                         center.y - (CGRectGetMidY(ink) - canvas.height * 0.5) * scaleY * scale);
        replacement.glass.transform = replacement.transform;
        replacement.glass.center = replacement.center;
        if (artworkSolid) {
            replacement.hidden = timeView.hidden;
            replacement.glass.hidden = YES;
        }
    }
    replacement.glass.clockColor = clockColor ?: UIColor.whiteColor;
    LGClockLogColorProbe(timeView, @"apply", [NSString stringWithFormat:@"clock=%@ glassHidden=%d fieldReady=%d",
        LGClockColorComponents(clockColor, timeView.traitCollection), replacement.glass.hidden, replacement.glass.fieldReady]);
    if (!artworkSolid) [replacement.glass ensureFieldOwnership];
    shape.fillColor = artworkSolid ? UIColor.whiteColor.CGColor : (replacement.glass.fieldReady
        ? UIColor.clearColor.CGColor : [UIColor colorWithWhite:1.0 alpha:0.25].CGColor);
    replacement.hidden = !artworkSolid || timeView.hidden;
    label.hidden = YES;
    if (legacy) nativeTime.hidden = YES;
    [CATransaction commit];
    if (legacy) LGClockUpdateLiteEditor();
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
    NSInteger screenFPS = LGMainScreen().maximumFramesPerSecond ?: 60;
    NSInteger maximum = MIN(screenFPS, MAX(1, LG_prefInteger(@"Clock.FPS", screenFPS)));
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
        LGClockArtworkState *artwork = objc_getAssociatedObject(timeView, kLGClockArtworkStateKey);
        animating |= artwork.animating;
    }
    LGClockUpdateLegacyNotificationInsets();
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
