static NSString *const LGClockLegacyStyleKey = @"Clock.Legacy.Style";
static NSString *const LGClockLegacyProgressKey = @"Clock.Legacy.ResizeProgress";

@interface LGClockLiteState : LGClockEditorState
@end
@implementation LGClockLiteState
- (void)stageProgress {
    gLGClockSavedProgress = @(MIN(1.0, MAX(0.0, self.progress)));
    gLGClockSavedStyle = @{@"modern": @YES, @"weight": @(self.weight), @"softness": @(self.softness)};
    LGClockScheduleLayout();
}
- (void)persistProgress {}
@end

@interface UISheetPresentationControllerDetent (LGClockLiteSizing)
+ (instancetype)_detentWithIdentifier:(NSString *)identifier constant:(CGFloat)height;
@end

NSString *LGLocalized(NSString *key) {
#if TARGET_OS_SIMULATOR
    NSBundle *base = [NSBundle bundleWithPath:@"/opt/simject/PreferenceBundles/LiquidAssPrefs.bundle"];
#else
    NSBundle *base = [NSBundle bundleWithPath:jbroot(@"/Library/PreferenceBundles/LiquidAssPrefs.bundle")];
#endif
    id code = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("LGPrefsLanguage"), CFSTR("com.apple.Preferences")));
    if (![code isKindOfClass:NSString.class] || ![code length]) {
        code = @"en";
        for (NSString *language in NSLocale.preferredLanguages)
            if ([language hasPrefix:@"he"] || [language hasPrefix:@"iw"]) { code = @"he"; break; }
    }
    if ([code isEqualToString:@"iw"]) code = @"he";
    NSString *localized = nil;
    if (![code isEqualToString:@"en"]) {
        NSString *path = [base pathForResource:code ofType:@"lproj"];
        if (!path && [code isEqualToString:@"he"]) path = [base pathForResource:@"iw" ofType:@"lproj"];
        localized = [[NSBundle bundleWithPath:path] localizedStringForKey:key value:nil table:nil];
    }
    if (!localized.length || [localized isEqualToString:key]) localized = [base localizedStringForKey:key value:key table:nil];
    return localized;
}

static UIFont *LGClockLiteFooterFont(void) { return [UIFont systemFontOfSize:13 weight:UIFontWeightRegular]; }
static CGFloat LGClockLiteFooterHeight(NSString *text, CGFloat width) {
    return ceil([text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin
        attributes:@{NSFontAttributeName: LGClockLiteFooterFont()} context:nil].size.height);
}

@interface LGClockLiteFontController : UIViewController
@property (nonatomic, strong) LGClockLiteState *state;
@property (nonatomic, strong) LGClockFontPanel *panel;
@property (nonatomic, strong) UILabel *footer;
@end
@implementation LGClockLiteFontController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIVisualEffectView *background = [[UIVisualEffectView alloc] initWithEffect:
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
    background.frame = self.view.bounds;
    background.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:background];
    self.panel = [[LGClockFontPanel alloc] initWithPicker:self state:self.state];
    self.panel.mode.hidden = YES;
    self.additionalSafeAreaInsets = UIEdgeInsetsMake(17, 0, 0, 0);
    self.footer = [UILabel new];
    self.footer.font = LGClockLiteFooterFont();
    self.footer.textColor = UIColor.secondaryLabelColor;
    self.footer.numberOfLines = 0;
    self.footer.text = LGLocalized(@"prefs.clock_editor.color_footer");
    [self.view addSubview:self.footer];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self.panel layout];
    CGFloat width = CGRectGetWidth(self.panel.weightPanel.frame) - 28;
    self.footer.frame = CGRectMake(CGRectGetMinX(self.panel.weightPanel.frame) + 14,
        CGRectGetMaxY(self.panel.weightPanel.frame) + 8, width, LGClockLiteFooterHeight(self.footer.text, width));
}
@end

@interface LGClockLiteEditorController : UIViewController
@property (nonatomic, weak) UIView *timeView;
@property (nonatomic, strong) LGClockLiteState *state;
@property (nonatomic, copy) NSDictionary *previousStyle;
@property (nonatomic, strong) NSNumber *previousProgress;
@property (nonatomic, strong) UIButton *box;
@property (nonatomic, strong) LGClockResizeHandle *handle;
@property (nonatomic, strong) LGButtonView *cancelButton;
@property (nonatomic, strong) LGButtonView *doneButton;
@property (nonatomic, strong) NSMapTable<UIView *, NSNumber *> *hiddenViews;
@property (nonatomic, strong) NSMapTable<UIGestureRecognizer *, NSNumber *> *gestures;
@property (nonatomic) CGFloat scrollTravel;
@property (nonatomic) BOOL closing;
- (void)updateClockBox;
- (void)cancel;
@end
static LGClockLiteEditorController *gLGClockLiteEditor;

@implementation LGClockLiteEditorController
- (void)hideView:(UIView *)view {
    if (!view) return;
    if (![self.hiddenViews objectForKey:view]) [self.hiddenViews setObject:@(view.hidden) forKey:view];
    view.hidden = YES;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    self.hiddenViews = NSMapTable.weakToStrongObjectsMapTable;
    self.gestures = NSMapTable.weakToStrongObjectsMapTable;
    self.previousStyle = gLGClockSavedStyle;
    self.previousProgress = gLGClockSavedProgress;
    self.state = [LGClockLiteState new];
    self.state.modern = YES;
    self.state.controller = self;
    self.state.progress = gLGClockSavedProgress ? gLGClockSavedProgress.doubleValue : 1.0;
    self.state.weight = gLGClockSavedStyle ? [gLGClockSavedStyle[@"weight"] doubleValue] : 750;
    self.state.softness = gLGClockSavedStyle ? [gLGClockSavedStyle[@"softness"] doubleValue] : 60;
    gLGClockLiteState = self.state;
    UIScrollView *scroll = [(id)gLGClockLegacyNotificationController notificationListScrollView];
    self.scrollTravel = scroll.bounds.origin.y + scroll.contentInset.top;
    [scroll setContentOffset:CGPointMake(scroll.bounds.origin.x, -scroll.contentInset.top) animated:NO];
    [self hideView:gLGClockLegacyNotificationController.viewIfLoaded];
    NSMutableArray *views = [NSMutableArray arrayWithObject:self.timeView.window];
    NSUInteger remaining = 1200;
    while (views.count && remaining--) {
        UIView *view = views.lastObject; [views removeLastObject];
        NSString *name = NSStringFromClass(view.class);
        if ([name isEqualToString:@"SBUICallToActionLabel"] || [name isEqualToString:@"CSQuickActionsView"])
            [self hideView:view];
        for (UIGestureRecognizer *gesture in view.gestureRecognizers)
            if ([gesture isKindOfClass:UIPanGestureRecognizer.class] || [gesture isKindOfClass:UISwipeGestureRecognizer.class]) {
                [self.gestures setObject:@(gesture.enabled) forKey:gesture]; gesture.enabled = NO;
            }
        [views addObjectsFromArray:view.subviews];
    }
    self.box = [UIButton buttonWithType:UIButtonTypeCustom];
    self.box.layer.cornerRadius = 23.25;
    self.box.layer.cornerCurve = kCACornerCurveContinuous;
    self.box.layer.borderWidth = 1.0;
    self.box.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.45].CGColor;
    self.box.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.04];
    self.box.accessibilityLabel = @"Clock font and appearance";
    [self.box addTarget:self action:@selector(showFontPanel) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.box];
    self.handle = [[LGClockResizeHandle alloc] initWithFrame:CGRectMake(0, 0, 48, 48)];
    [self.handle addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(resize:)]];
    __weak LGClockLiteEditorController *weakSelf = self;
    self.handle.adjust = ^(CGFloat change) {
        LGClockLiteEditorController *editor = weakSelf;
        editor.state.progress = MIN(1.0, MAX(0.0, editor.state.progress + change));
        [editor.state stageProgress];
    };
    [self.view addSubview:self.handle];
    self.cancelButton = [[LGButtonView alloc] initWithFrame:CGRectZero title:@"Cancel"];
    self.doneButton = [[LGButtonView alloc] initWithFrame:CGRectZero title:@"Done"];
    self.cancelButton.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightRegular];
    self.doneButton.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    self.cancelButton.actionHandler = ^{ [weakSelf cancel]; };
    self.doneButton.actionHandler = ^{ [weakSelf done]; };
    self.cancelButton.accessibilityLabel = @"Cancel clock changes";
    self.doneButton.accessibilityLabel = @"Save clock changes";
    [self.view addSubview:self.cancelButton]; [self.view addSubview:self.doneButton];
    [self.state stageProgress];
    LGClockUpdateTime(self.timeView);
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat top = self.view.safeAreaInsets.top + 8;
    [self.cancelButton updateLayoutWithFrame:CGRectMake(16, top, 80, 44)];
    [self.doneButton updateLayoutWithFrame:CGRectMake(self.view.bounds.size.width - 88, top, 72, 44)];
    [self updateClockBox];
}
- (void)updateClockBox {
    if (self.closing || !self.isViewLoaded) return;
    for (UIView *view in self.hiddenViews.keyEnumerator) view.hidden = YES;
    LGClockReplacementTimeView *replacement = objc_getAssociatedObject(self.timeView, kLGClockReplacementTimeKey);
    if (!replacement) return;
    CGRect clock = [replacement convertRect:CGRectMake(0, replacement.renderedTop,
        replacement.bounds.size.width, replacement.renderedHeight) toView:self.view];
    CGRect box = CGRectInset(clock, -8, -8);
    [UIView performWithoutAnimation:^{
        self.box.frame = box;
        self.handle.frame = CGRectMake(CGRectGetMaxX(box) - 32, CGRectGetMaxY(box) - 32, 48, 48);
    }];
    if (!self.state.resizing) {
        CGFloat scale = self.timeView.window.bounds.size.width / 430.0;
        self.state.maximumHeight = MAX(1.0, MIN(kLGClockMaximumHeight * scale,
            self.view.bounds.size.height - CGRectGetMinY(clock) - 96.0));
        self.state.minimumHeight = MIN(self.state.maximumHeight, kLGClockMinimumHeight * scale);
    }
    self.handle.accessibilityValue = [NSString stringWithFormat:@"%.0f percent", self.state.progress * 100];
}
- (void)resize:(UIPanGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.state.startProgress = self.state.progress;
        self.state.resizing = YES;
    }
    self.state.progress = MIN(1.0, MAX(0.0, self.state.startProgress +
        [gesture translationInView:self.view].y / MAX(1.0, self.state.maximumHeight - self.state.minimumHeight)));
    if (gesture.state == UIGestureRecognizerStateCancelled) self.state.progress = self.state.startProgress;
    if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled)
        self.state.resizing = NO;
    [self.state stageProgress];
}
- (void)showFontPanel {
    if (self.presentedViewController || self.state.resizing) return;
    LGClockLiteFontController *picker = [LGClockLiteFontController new];
    picker.state = self.state;
    picker.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0, *)) {
        UISheetPresentationControllerDetent *detent = UISheetPresentationControllerDetent.mediumDetent;
        NSString *identifier = UISheetPresentationControllerDetentIdentifierMedium;
        // theres no public contentheight detent on ios 15 so keep the native sheet interaction
        if ([UISheetPresentationControllerDetent respondsToSelector:@selector(_detentWithIdentifier:constant:)]) {
            identifier = @"LGClockLiteFont";
            CGFloat footer = LGClockLiteFooterHeight(LGLocalized(@"prefs.clock_editor.color_footer"),
                CGRectGetWidth(self.view.bounds) - 48 - 28);
            detent = [UISheetPresentationControllerDetent _detentWithIdentifier:identifier constant:24 + 208 + 8 + footer + 16];
        }
        picker.sheetPresentationController.detents = @[detent];
        picker.sheetPresentationController.largestUndimmedDetentIdentifier = identifier;
        picker.sheetPresentationController.prefersGrabberVisible = YES;
        picker.sheetPresentationController.preferredCornerRadius = 23.25;
    }
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)done {
    NSError *error = nil;
    BOOL saved = LGPerformPreferencesTransaction(^BOOL(NSError **failure) {
        return LGCommitPreferencesLocked(@{LGClockLegacyStyleKey: gLGClockSavedStyle,
            LGClockLegacyProgressKey: gLGClockSavedProgress}, nil, failure);
    }, &error);
    if (!saved) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Couldn't save clock"
            message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [(self.presentedViewController ?: self) presentViewController:alert animated:YES completion:nil];
        return;
    }
    [self finish];
    notify_post(LGPrefsChangedNotificationCString);
}
- (void)cancel {
    if (self.closing) return;
    gLGClockSavedStyle = self.previousStyle;
    gLGClockSavedProgress = self.previousProgress;
    [self finish];
}
- (void)finish {
    if (self.closing) return;
    self.closing = YES;
    if (self.presentedViewController) [self dismissViewControllerAnimated:NO completion:nil];
    for (UIView *view in self.hiddenViews.keyEnumerator) view.hidden = [[self.hiddenViews objectForKey:view] boolValue];
    for (UIGestureRecognizer *gesture in self.gestures.keyEnumerator) gesture.enabled = [[self.gestures objectForKey:gesture] boolValue];
    gLGClockLiteState = nil;
    LGClockUpdateTime(self.timeView);
    LGClockUpdateLegacyNotificationInsets();
    UIScrollView *scroll = [(id)gLGClockLegacyNotificationController notificationListScrollView];
    [scroll setContentOffset:CGPointMake(scroll.bounds.origin.x, self.scrollTravel - scroll.contentInset.top) animated:NO];
    LGClockUpdateTime(self.timeView);
    [self willMoveToParentViewController:nil]; [self.view removeFromSuperview]; [self removeFromParentViewController];
    gLGClockLiteEditor = nil;
    LGClockScheduleLayout();
}
@end

static BOOL LGClockDeviceUnlocked(void) {
    Class cls = NSClassFromString(@"SBLockStateAggregator");
    id aggregator = cls ? ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance)) : nil;
    if (![aggregator respondsToSelector:@selector(lockState)]) return NO;
    return !(((unsigned long long (*)(id, SEL))objc_msgSend)(aggregator, @selector(lockState)) & 2);
}

@interface LGClockLiteEntry : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIWindow *window;
- (void)hold:(UILongPressGestureRecognizer *)gesture;
@end
@implementation LGClockLiteEntry
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    if (gLGClockLiteEditor || !lgHostEnabled(@"Clock") || !LGClockDeviceUnlocked()) return NO;
    for (UIView *view = touch.view; view && view != self.window; view = view.superview) {
        NSString *name = NSStringFromClass(view.class);
        if ([view isKindOfClass:UIControl.class] || ([name isEqualToString:@"NCNotificationListCell"] ||
             [name hasPrefix:@"NCNotificationShortLook"] || [name hasPrefix:@"NCNotificationLongLook"] ||
             [name hasPrefix:@"NCNotificationListHeader"] || [name hasPrefix:@"NCNotificationListSectionHeader"]) ||
            [name hasPrefix:@"CSQuickActions"] || [name hasPrefix:@"CSAdjunct"] ||
            [name isEqualToString:@"SBUICallToActionLabel"]) return NO;
    }
    UIView *timeView = LGClockLegacyTimeView(gLGClockLegacyNotificationController);
    LGClockReplacementTimeView *replacement = objc_getAssociatedObject(timeView, kLGClockReplacementTimeKey);
    if (!replacement || timeView.window != self.window || timeView.hidden || timeView.alpha <= 0.01) return NO;
    CGPathRef path = ((CAShapeLayer *)replacement.layer).path;
    return path && CGRectContainsPoint(CGPathGetPathBoundingBox(path), [touch locationInView:replacement]);
}
- (void)hold:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || gLGClockLiteEditor || self.window.hidden ||
        !LGClockDeviceUnlocked()) return;
    UIView *timeView = LGClockLegacyTimeView(gLGClockLegacyNotificationController);
    LGClockReplacementTimeView *replacement = objc_getAssociatedObject(timeView, kLGClockReplacementTimeKey);
    if (!replacement || !self.window.rootViewController) return;
    LGClockLiteEditorController *editor = [LGClockLiteEditorController new];
    editor.timeView = timeView;
    gLGClockLiteEditor = editor;
    UIViewController *root = self.window.rootViewController;
    [root addChildViewController:editor];
    editor.view.frame = root.view.bounds;
    editor.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [root.view addSubview:editor.view];
    [editor didMoveToParentViewController:root];
}
@end

static void LGClockInstallLiteEditor(UIWindow *window) {
    if (@available(iOS 15.0, *)) {} else return;
    if (!window || ![NSStringFromClass(window.class) isEqualToString:@"SBCoverSheetWindow"]) return;
    static void *entryKey = &entryKey;
    if (objc_getAssociatedObject(window, entryKey)) return;
    static dispatch_once_t lockOnce;
    dispatch_once(&lockOnce, ^{
        int token;
        notify_register_dispatch("com.apple.springboard.lockstate", &token, dispatch_get_main_queue(), ^(int t) {
            if (gLGClockLiteEditor && !LGClockDeviceUnlocked()) [gLGClockLiteEditor cancel];
        });
        notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &token, dispatch_get_main_queue(), ^(int t) {
            [gLGClockLiteEditor cancel];
        });
    });
    LGClockLiteEntry *entry = [LGClockLiteEntry new]; entry.window = window;
    UILongPressGestureRecognizer *press = [[UILongPressGestureRecognizer alloc] initWithTarget:entry action:@selector(hold:)];
    press.minimumPressDuration = 0.6; press.allowableMovement = 8; press.delegate = entry;
    press.cancelsTouchesInView = NO;
    [window addGestureRecognizer:press];
    objc_setAssociatedObject(window, entryKey, entry, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void LGClockUpdateLiteEditor(void) { [gLGClockLiteEditor updateClockBox]; }
static void LGClockLoadLegacyPreferences(void) {
    if (NSClassFromString(@"CSProminentTimeView")) return;
    if (gLGClockLiteEditor) {
        if (!lgHostEnabled(@"Clock")) [gLGClockLiteEditor cancel];
        else return;
    }
    gLGClockSavedStyle = LGClockValidatedStyle(LGGlassPreferenceValue(LGClockLegacyStyleKey));
    gLGClockSavedProgress = LGClockValidatedProgress(LGGlassPreferenceValue(LGClockLegacyProgressKey));
}
