@interface LGClockResizeHandle : LGButtonView
@property (nonatomic, copy) void (^adjust)(CGFloat change);
@end

@implementation LGClockResizeHandle
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame title:@""];
    if (!self) return nil;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = @"Clock size";
    self.accessibilityTraits = UIAccessibilityTraitAdjustable;
    return self;
}
- (void)commonInit {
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
    LGBlurView *blur = [[LGBlurView alloc] initWithFrame:self.bounds blurRadius:3.0];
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
- (void)updateOutline {}
- (void)unclipHierarchy { self.clipsToBounds = NO; }
- (void)updateShapeWithTransform:(CGAffineTransform)transform {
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
    if (gesture.state == UIGestureRecognizerStateRecognized && lgHostEnabled(@"Clock"))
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
        if (self.modern && self.widgetsAtTop && phase != UIGestureRecognizerStateCancelled) {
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
    if (self.modern && self.progress > 0.0) {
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
    Class editor = NSClassFromString(@"PREditorRootViewController");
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
    if (!lgHostEnabled(@"Clock") || !controller.usesEditingLayout) {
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
    state.minimumHeight = kLGClockMinimumHeight * scale;
    state.maximumHeight = MAX(state.minimumHeight,
        MIN(kLGClockMaximumHeight * scale, widgetTop - clockTop - 30.0));
    if (!state.cropHint && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.PhotosUIPrivate.PhotosPosterProvider"]) {
        NSUInteger remaining = 16;
        UIView *overlay = LGClockObjectIvar(controller, "_contentOverlayView");
        state.cropHint = (UILabel *)LGClockFindView(overlay, UILabel.class, &remaining);
        state.originalCropHintFrame = state.cropHint.frame;
    }
    if (state.cropHint && !state.modern) {
        objc_setAssociatedObject(state.cropHint, kLGClockCropHintCenterYKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        state.cropHint.frame = state.originalCropHintFrame;
    }
    if (state.cropHint && state.modern) {
        CGFloat hintY = (clockTop + state.maximumHeight + 20.0 + widgetTop) * 0.5;
        CGPoint center = [controller.view convertPoint:CGPointMake(CGRectGetMidX(bounds), hintY) toView:state.cropHint.superview];
        objc_setAssociatedObject(state.cropHint, kLGClockCropHintCenterYKey, @(center.y), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        state.cropHint.center = center;
    }
    CGFloat height = state.minimumHeight + [state displayProgress] * (state.maximumHeight - state.minimumHeight);
    CGRect clockRect = CGRectMake(inlineRect.origin.x, clockTop, inlineRect.size.width, height + 20.0);
    CGRect widgetsRect = CGRectMake(inlineRect.origin.x, widgetTop, inlineRect.size.width, widgetHeight);
    CGFloat upperWidgetTop = MIN(widgetTop, clockTop + state.minimumHeight + 20.0 + 8.0 * scale);
    if (!state.modern) {
        clockRect = [timeBox.superview convertRect:state.originalTimeFrame toView:controller.view];
        upperWidgetTop = [widgetsBox.superview convertRect:state.originalWidgetsFrame toView:controller.view].origin.y;
    }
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
    if (state.modern && state.draggingWidgets && state.widgetDragTop < state.widgetStartTop &&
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
    CGRect localClock = state.modern ? [controller.view convertRect:clockRect toView:timeBox.superview] : state.originalTimeFrame;
    CGRect localInline = state.modern ? [controller.view convertRect:inlineRect toView:inlineBox.superview] : state.originalInlineFrame;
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
    state.handle.hidden = !state.modern || timeBox.hidden;
    [controller.view bringSubviewToFront:state.handle];
    [CATransaction commit];
    NSUInteger remaining = 350;
    LGClockRegisterEditorTimes(controller.view, &remaining);
    state.applying = NO;
    for (UIView *timeView in LGClockTimeViews().allObjects) LGClockUpdateTime(timeView);
}

