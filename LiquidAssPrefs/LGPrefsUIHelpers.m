#import "LGPrefsUIHelpers.h"
#import "../Shared/LGLegacyCompat.h"
#import "LGPrefsDataSupport.h"
#import "../Shared/LGLiveBackdropView.h"
#import "../Shared/LGSharedSupport.h"
#import "../Shared/LGFramework.h"
#import "LGAppListController.h"
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

void * const kLGDefaultValueKey = (void *)&kLGDefaultValueKey;
void * const kLGValueLabelKey = (void *)&kLGValueLabelKey;
void * const kLGDecimalsKey = (void *)&kLGDecimalsKey;
void * const kLGSliderAnimatorKey = (void *)&kLGSliderAnimatorKey;
void * const kLGSliderKey = (void *)&kLGSliderKey;
void * const kLGPreferenceKeyKey = (void *)&kLGPreferenceKeyKey;
void * const kLGMinValueKey = (void *)&kLGMinValueKey;
void * const kLGMaxValueKey = (void *)&kLGMaxValueKey;
void * const kLGControlTitleKey = (void *)&kLGControlTitleKey;
void * const kLGControlSubtitleKey = (void *)&kLGControlSubtitleKey;
void * const kLGControlledByEnabledKey = (void *)&kLGControlledByEnabledKey;

static NSURL *LGTemporaryPreferencesExportURL(void) {
    NSString *filename = [NSString stringWithFormat:@"liquidass-preferences-%@.json",
                          NSUUID.UUID.UUIDString.lowercaseString];
    return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:filename]];
}

@interface LGSliderResetAnimator : NSObject
@property (nonatomic, weak) UISlider *slider;
@property (nonatomic, weak) UILabel *valueLabel;
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic, assign) CFTimeInterval startTime;
@property (nonatomic, assign) CGFloat startValue;
@property (nonatomic, assign) CGFloat targetValue;
@property (nonatomic, assign) NSInteger decimals;
@end

@implementation LGSliderResetAnimator

- (void)tick:(CADisplayLink *)link {
    if (!self.slider) {
        [self.displayLink invalidate];
        self.displayLink = nil;
        return;
    }
    CFTimeInterval elapsed = CACurrentMediaTime() - self.startTime;
    CGFloat t = MIN(MAX(elapsed / 0.42, 0.0), 1.0);
    CGFloat eased = 1.0 - pow(1.0 - t, 3.0);
    CGFloat value = self.startValue + ((self.targetValue - self.startValue) * eased);
    self.slider.value = value;
    if (self.valueLabel) {
        self.valueLabel.text = LGFormatSliderValue(value, self.decimals);
    }
    if (t >= 1.0) {
        [self.displayLink invalidate];
        self.displayLink = nil;
        objc_setAssociatedObject(self.slider, kLGSliderAnimatorKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }
}

@end

static UIView *LGMakeApplyBar(id target, SEL applyAction, SEL discardAction);
static void *kLGApplyBarGlassViewKey = &kLGApplyBarGlassViewKey;
static void *kLGApplyBarTintViewKey = &kLGApplyBarTintViewKey;
static void *kLGApplyBarSavingKey = &kLGApplyBarSavingKey;
static void *kLGApplyBarTitleKey = &kLGApplyBarTitleKey;
static void *kLGApplyBarSubtitleKey = &kLGApplyBarSubtitleKey;
static void *kLGApplyBarButtonStackKey = &kLGApplyBarButtonStackKey;
static void *kLGApplyBarSavingStackKey = &kLGApplyBarSavingStackKey;
static NSNumber *LGParseLocalizedDecimalString(NSString *rawText);
static void LGDismissOverlayPanel(UIView *overlay, UIView *panel);

static void LGPerformSoftHaptic(void) {
    if (@available(iOS 13.0, *)) {
        UIImpactFeedbackGenerator *generator =
            [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleSoft];
        [generator prepare];
        [generator impactOccurred];
    }
}

@interface LGLiveGlassBarButton : UIView
- (instancetype)initWithTarget:(id)target action:(SEL)action symbolName:(NSString *)symbolName;
- (void)setPrimaryMenu:(UIMenu *)menu;
- (void)refreshGlass;
@end

@implementation LGLiveGlassBarButton {
    LGLiveBackdropView *_glass;
    UIView *_tint;
    UIButton *_button;
    UIImageView *_glyph;
    UIViewPropertyAnimator *_pressAnimator;
}

- (instancetype)initWithTarget:(id)target action:(SEL)action symbolName:(NSString *)symbolName {
    self = [super initWithFrame:CGRectMake(0.0, 0.0, 44.0, 44.0)];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    [self.widthAnchor constraintEqualToConstant:44.0].active = YES;
    [self.heightAnchor constraintEqualToConstant:44.0].active = YES;

    _glass = [[LGLiveBackdropView alloc] initWithFrame:self.bounds groupName:nil
                                             filterType:LGFilterTypeForHostPrefix(@"PrefsButton")];
    _glass.layer.cornerRadius = 22.0;
    _glass.layer.cornerCurve = kCACornerCurveContinuous;
    _glass.layer.masksToBounds = YES;
    [self addSubview:_glass];

    _tint = [[UIView alloc] initWithFrame:self.bounds];
    _tint.userInteractionEnabled = NO;
    _tint.layer.cornerRadius = 22.0;
    _tint.layer.cornerCurve = kCACornerCurveContinuous;
    _tint.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
        return trait.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:1.0 alpha:0.06] : [UIColor colorWithWhite:1.0 alpha:0.12];
    }];
    [self addSubview:_tint];

    _button = [UIButton buttonWithType:UIButtonTypeCustom];
    _button.frame = self.bounds;
    [_button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    [_button addTarget:self action:@selector(setPressed:) forControlEvents:UIControlEventTouchDown];
    [_button addTarget:self action:@selector(clearPressed:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self addSubview:_button];

    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:22.0 weight:UIImageSymbolWeightSemibold];
    _glyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbolName withConfiguration:configuration]];
    _glyph.tintColor = UIColor.labelColor;
    _glyph.contentMode = UIViewContentModeCenter;
    _glyph.userInteractionEnabled = NO;
    [self addSubview:_glyph];
    return self;
}

- (CGSize)intrinsicContentSize { return CGSizeMake(44.0, 44.0); }
- (void)setPrimaryMenu:(UIMenu *)menu {
    LGSetButtonPrimaryMenu(_button, menu);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _glass.frame = self.bounds;
    _tint.frame = self.bounds;
    _button.frame = self.bounds;
    _glyph.frame = self.bounds;
    CGFloat radius = CGRectGetHeight(self.bounds) * 0.5;
    _glass.layer.cornerRadius = radius;
    _tint.layer.cornerRadius = radius;
}
- (void)lgAnimatePressed:(BOOL)pressed {
    CALayer *presentation = self.layer.presentationLayer;
    if (presentation) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.transform = CATransform3DGetAffineTransform(presentation.transform);
        [CATransaction commit];
    }
    [_pressAnimator stopAnimation:YES];

    CGFloat mass = 0.8;
    CGFloat stiffness = 300.0;
    CGFloat damping = pressed ? 18.0 : 12.0;
    CGFloat velocity = pressed ? 0.5 : 1.0;
    CGFloat duration = pressed ? 0.3 : 0.5;
    UISpringTimingParameters *timing = [[UISpringTimingParameters alloc]
        initWithMass:mass stiffness:stiffness damping:damping
     initialVelocity:CGVectorMake(velocity, velocity)];
    _pressAnimator = [[UIViewPropertyAnimator alloc] initWithDuration:duration timingParameters:timing];
    _pressAnimator.interruptible = YES;
    __weak LGLiveGlassBarButton *weakSelf = self;
    [_pressAnimator addAnimations:^{
        LGLiveGlassBarButton *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.transform = pressed ? CGAffineTransformMakeScale(1.16, 1.16) : CGAffineTransformIdentity;
    }];
    [_pressAnimator addCompletion:^(__unused UIViewAnimatingPosition position) {
        LGLiveGlassBarButton *strongSelf = weakSelf;
        if (strongSelf) strongSelf->_pressAnimator = nil;
    }];
    [_pressAnimator startAnimation];
}
- (void)setPressed:(id)sender {
    (void)sender;
    LGPerformSoftHaptic();
    [self lgAnimatePressed:YES];
}
- (void)clearPressed:(id)sender { (void)sender; [self lgAnimatePressed:NO]; }
- (void)refreshGlass { [_glass applyFilters]; }
@end

static UINavigationBarAppearance *LGMakePrefsTransparentNavigationAppearance(void) {
    UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
    [appearance configureWithTransparentBackground];
    appearance.backgroundColor = UIColor.clearColor;
    appearance.shadowColor = UIColor.clearColor;
    return appearance;
}

void LGApplyNavigationBarAppearance(UINavigationItem *navigationItem) {
    UINavigationBarAppearance *appearance = LGMakePrefsTransparentNavigationAppearance();
    navigationItem.standardAppearance = appearance;
    navigationItem.scrollEdgeAppearance = appearance;
    navigationItem.compactAppearance = appearance;
    if (@available(iOS 15.0, *)) {
        navigationItem.compactScrollEdgeAppearance = appearance;
    }
}

void LGInstallScrollableStack(UIViewController *controller,
                              CGFloat topInset,
                              CGFloat stackSpacing,
                              UIScrollView *__strong *scrollViewOut,
                              UIStackView *__strong *stackViewOut) {
    UIScrollView *scrollView = [[UIScrollView alloc] initWithFrame:controller.view.bounds];
    scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [controller.view addSubview:scrollView];

    UIStackView *stackView = [[UIStackView alloc] initWithFrame:CGRectZero];
    stackView.axis = UILayoutConstraintAxisVertical;
    stackView.spacing = stackSpacing;
    stackView.translatesAutoresizingMaskIntoConstraints = NO;
    [scrollView addSubview:stackView];

    [NSLayoutConstraint activateConstraints:@[
        [stackView.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor constant:topInset],
        [stackView.leadingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.leadingAnchor constant:16.0],
        [stackView.trailingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.trailingAnchor constant:-16.0],
        [stackView.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor constant:-112.0],
    ]];

    if (scrollViewOut) *scrollViewOut = scrollView;
    if (stackViewOut) *stackViewOut = stackView;
}

void LGInstallBottomApplyBar(UIViewController *controller, UIView *__strong *applyBarOut) {
    UIView *applyBar = LGMakeApplyBar(controller, @selector(handleApplyPressed), @selector(handleDiscardPressed));
    [controller.view addSubview:applyBar];
    UILayoutGuide *guide = controller.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [applyBar.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor constant:16.0],
        [applyBar.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor constant:-16.0],
        [applyBar.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor constant:-12.0],
    ]];
    if (applyBarOut) *applyBarOut = applyBar;
}

void LGRefreshApplyBarGlass(UIView *applyBar) {
    if (!applyBar) return;
    UIView *glassView = objc_getAssociatedObject(applyBar, kLGApplyBarGlassViewKey);
    UIView *tintView = objc_getAssociatedObject(applyBar, kLGApplyBarTintViewKey);
    tintView.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull trait) {
        if (trait.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [[UIColor whiteColor] colorWithAlphaComponent:0.04];
        }
        return [[UIColor blackColor] colorWithAlphaComponent:0.01];
    }];
    glassView.hidden = NO;
    if ([glassView isKindOfClass:[LGLiveBackdropView class]]) {
        [(LGLiveBackdropView *)glassView applyFilters];
    }
}

void LGScheduleApplyBarGlassRefresh(UIView *applyBar) {
    if (!applyBar) return;
    LGRefreshApplyBarGlass(applyBar);
    dispatch_async(dispatch_get_main_queue(), ^{
        LGRefreshApplyBarGlass(applyBar);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        LGRefreshApplyBarGlass(applyBar);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        LGRefreshApplyBarGlass(applyBar);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        LGRefreshApplyBarGlass(applyBar);
    });
}

BOOL LGApplyBarIsSaving(UIView *applyBar) {
    return [objc_getAssociatedObject(applyBar, kLGApplyBarSavingKey) boolValue];
}

void LGUpdateApplyBarVisibility(UIView *applyBar, BOOL visible, BOOL animated, UIView *layoutView) {
    if (!applyBar) return;
    LGRefreshApplyBarGlass(applyBar);
    if (visible && LGApplyBarIsSaving(applyBar)) LGApplyBarShowEditing(applyBar);
    if (!visible && LGApplyBarIsSaving(applyBar)) {
        LGScheduleApplyBarGlassRefresh(applyBar);
        return;
    }
    if (visible == !applyBar.hidden && applyBar.alpha == (visible ? 1.0 : 0.0)) {
        if (animated) [UIView animateWithDuration:0.22 animations:^{ [layoutView layoutIfNeeded]; }];
        else [layoutView layoutIfNeeded];
        if (visible) LGScheduleApplyBarGlassRefresh(applyBar);
        return;
    }
    if (visible) {
        applyBar.hidden = NO;
        LGRefreshApplyBarGlass(applyBar);
    }
    void (^changes)(void) = ^{
        applyBar.alpha = visible ? 1.0 : 0.0;
        applyBar.transform = visible ? CGAffineTransformIdentity : CGAffineTransformMakeTranslation(0.0, 10.0);
        [layoutView layoutIfNeeded];
    };
    void (^completion)(BOOL) = ^(BOOL finished) {
        if (visible) LGRefreshApplyBarGlass(applyBar);
        else if (finished && applyBar.alpha == 0.0) applyBar.hidden = YES;
    };
    if (animated) [UIView animateWithDuration:visible ? 0.22 : 0.18 animations:changes completion:completion];
    else { changes(); completion(YES); }
    if (visible) LGScheduleApplyBarGlassRefresh(applyBar);
}

UIView *LGMakeSectionHeader(NSString *title, NSString *subtitle) {
    UIView *section = [[UIView alloc] initWithFrame:CGRectZero];
    section.backgroundColor = UIColor.clearColor;
    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectZero];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 3.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    titleLabel.text = title;
    titleLabel.font = [UIFont systemFontOfSize:22.0 weight:UIFontWeightBold];
    [stack addArrangedSubview:titleLabel];
    if (subtitle.length) {
        UILabel *subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        subtitleLabel.text = subtitle;
        subtitleLabel.numberOfLines = 0;
        subtitleLabel.textColor = UIColor.secondaryLabelColor;
        subtitleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
        [stack addArrangedSubview:subtitleLabel];
    }
    [section addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:section.topAnchor constant:4.0],
        [stack.leadingAnchor constraintEqualToAnchor:section.leadingAnchor constant:2.0],
        [stack.trailingAnchor constraintEqualToAnchor:section.trailingAnchor constant:-2.0],
        [stack.bottomAnchor constraintEqualToAnchor:section.bottomAnchor constant:-1.0],
    ]];
    return section;
}

UIView *LGMakeGroupedCard(UIStackView *__strong *stackOut) {
    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.backgroundColor = LGSubpageCardBackgroundColor();
    card.layer.cornerRadius = 23.25;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.masksToBounds = YES;
    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectZero];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 0.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
    ]];
    if (stackOut) *stackOut = stack;
    return card;
}

UIView *LGMakeCardDividerRow(CGFloat leadingInset) {
    UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *divider = LGMakeSectionDivider();
    [row addSubview:divider];
    [NSLayoutConstraint activateConstraints:@[
        [divider.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:leadingInset],
        [divider.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-14.0],
        [divider.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
    ]];
    return row;
}

UIView *LGMakeGroupedPanel(NSArray<UIView *> *rows) {
    UIStackView *stack = nil;
    UIView *card = LGMakeGroupedCard(&stack);
    for (NSUInteger index = 0; index < rows.count; index++) {
        [stack addArrangedSubview:rows[index]];
        if (index + 1 < rows.count) [stack addArrangedSubview:LGMakeCardDividerRow(14.0)];
    }
    return card;
}

void LGApplyBarBeginSaving(UIView *applyBar) {
    if (!applyBar || LGApplyBarIsSaving(applyBar)) return;
    LGLog(@"[prefs-apply-ui] saving state shown");
    objc_setAssociatedObject(applyBar, kLGApplyBarSavingKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UILabel *title = objc_getAssociatedObject(applyBar, kLGApplyBarTitleKey);
    UILabel *subtitle = objc_getAssociatedObject(applyBar, kLGApplyBarSubtitleKey);
    UIView *buttonStack = objc_getAssociatedObject(applyBar, kLGApplyBarButtonStackKey);
    UIView *savingStack = objc_getAssociatedObject(applyBar, kLGApplyBarSavingStackKey);
    UIActivityIndicatorView *spinner = savingStack.subviews.firstObject;
    savingStack.hidden = NO;
    savingStack.alpha = 0.0;
    buttonStack.userInteractionEnabled = NO;
    if ([spinner isKindOfClass:[UIActivityIndicatorView class]]) [spinner startAnimating];
    [UIView animateWithDuration:0.2 animations:^{
        title.alpha = 0.0;
        subtitle.alpha = 0.0;
        buttonStack.alpha = 0.0;
        savingStack.alpha = 1.0;
    } completion:nil];
}

void LGApplyBarFinishSaving(UIView *applyBar) {
    if (!applyBar || !LGApplyBarIsSaving(applyBar)) return;
    LGLog(@"[prefs-apply-ui] saving state finished");
    objc_setAssociatedObject(applyBar, kLGApplyBarSavingKey, @NO,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UILabel *title = objc_getAssociatedObject(applyBar, kLGApplyBarTitleKey);
    UILabel *subtitle = objc_getAssociatedObject(applyBar, kLGApplyBarSubtitleKey);
    UIView *buttonStack = objc_getAssociatedObject(applyBar, kLGApplyBarButtonStackKey);
    UIStackView *savingStack = objc_getAssociatedObject(applyBar, kLGApplyBarSavingStackKey);
    UIActivityIndicatorView *spinner = savingStack.subviews.firstObject;
    if ([spinner isKindOfClass:[UIActivityIndicatorView class]]) [spinner stopAnimating];
    title.alpha = 1.0;
    subtitle.alpha = 1.0;
    buttonStack.alpha = 1.0;
    buttonStack.userInteractionEnabled = YES;
    savingStack.alpha = 0.0;
    savingStack.hidden = YES;
}

void LGApplyBarShowEditing(UIView *applyBar) {
    if (!applyBar || !LGApplyBarIsSaving(applyBar)) return;
    LGLog(@"[prefs-apply-ui] pending edit returned to Yes/No");
    objc_setAssociatedObject(applyBar, kLGApplyBarSavingKey, @NO,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UILabel *title = objc_getAssociatedObject(applyBar, kLGApplyBarTitleKey);
    UILabel *subtitle = objc_getAssociatedObject(applyBar, kLGApplyBarSubtitleKey);
    UIView *buttonStack = objc_getAssociatedObject(applyBar, kLGApplyBarButtonStackKey);
    UIStackView *savingStack = objc_getAssociatedObject(applyBar, kLGApplyBarSavingStackKey);
    UIActivityIndicatorView *spinner = savingStack.subviews.firstObject;
    if ([spinner isKindOfClass:[UIActivityIndicatorView class]]) [spinner stopAnimating];
    savingStack.hidden = NO;
    [UIView animateWithDuration:0.18 animations:^{
        title.alpha = 1.0;
        subtitle.alpha = 1.0;
        buttonStack.alpha = 1.0;
        savingStack.alpha = 0.0;
    } completion:^(__unused BOOL finished) {
        savingStack.hidden = YES;
        buttonStack.userInteractionEnabled = YES;
    }];
}

void LGPresentSliderValuePrompt(UIViewController *controller,
                                UILabel *valueLabel,
                                void (^commitBlock)(CGFloat value)) {
    if (![valueLabel isKindOfClass:[UILabel class]]) return;

    UISlider *slider = objc_getAssociatedObject(valueLabel, kLGSliderKey);
    NSString *preferenceKey = objc_getAssociatedObject(valueLabel, kLGPreferenceKeyKey);
    NSNumber *minNumber = objc_getAssociatedObject(valueLabel, kLGMinValueKey);
    NSNumber *maxNumber = objc_getAssociatedObject(valueLabel, kLGMaxValueKey);
    NSNumber *decimalsNumber = objc_getAssociatedObject(valueLabel, kLGDecimalsKey);
    NSString *controlTitle = objc_getAssociatedObject(valueLabel, kLGControlTitleKey);
    if (!slider || !preferenceKey.length || !minNumber || !maxNumber || !decimalsNumber) return;

    NSInteger decimals = decimalsNumber.integerValue;
    CGFloat minValue = minNumber.doubleValue;
    CGFloat maxValue = maxNumber.doubleValue;
    NSString *message = [NSString stringWithFormat:LGLocalized(@"prefs.value_prompt.message"),
                         LGFormatSliderValue(minValue, decimals),
                         LGFormatSliderValue(maxValue, decimals)];

    LGPresentTextInputSheet(controller,
                            (controlTitle.length ? controlTitle : LGLocalized(@"prefs.value_prompt.title")),
                            message,
                            LGFormatSliderValue(slider.value, decimals),
                            LGFormatSliderValue(slider.value, decimals),
                            UIKeyboardTypeDecimalPad,
                            NO,
                            ^(NSString *text) {
        NSNumber *parsedNumber = LGParseLocalizedDecimalString(text ?: @"");
        if (!parsedNumber) return;

        CGFloat rawValue = parsedNumber.doubleValue;
        CGFloat sliderValue = MIN(MAX(rawValue, minValue), maxValue);
        slider.value = sliderValue;
        valueLabel.text = LGFormatSliderValue(rawValue, decimals);
        LGWritePreference(preferenceKey, @(rawValue));
        if (commitBlock) commitBlock(sliderValue);
    });
}

void LGAnimateSliderToDefault(UISlider *slider, CGFloat targetValue, UILabel *valueLabel, NSInteger decimals) {
    LGSliderResetAnimator *existing = objc_getAssociatedObject(slider, kLGSliderAnimatorKey);
    if (existing.displayLink) {
        [existing.displayLink invalidate];
        existing.displayLink = nil;
    }

    LGSliderResetAnimator *animator = [LGSliderResetAnimator new];
    animator.slider = slider;
    animator.valueLabel = valueLabel;
    animator.startValue = slider.value;
    animator.targetValue = targetValue;
    animator.decimals = decimals;
    animator.startTime = CACurrentMediaTime();
    animator.displayLink = [CADisplayLink displayLinkWithTarget:animator selector:@selector(tick:)];
    [animator.displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    objc_setAssociatedObject(slider, kLGSliderAnimatorKey, animator, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

UIView *LGMakeNavCardGlyphView(NSString *symbolName, UIColor *tintColor) {
    UIView *container = [[UIView alloc] initWithFrame:CGRectZero];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [container.widthAnchor constraintEqualToConstant:20.0],
        [container.heightAnchor constraintEqualToConstant:20.0],
    ]];

    if ([symbolName isEqualToString:@"lg.lockscreen.stacked"]) {
        UIImageSymbolConfiguration *phoneConfig =
            [UIImageSymbolConfiguration configurationWithPointSize:17.0 weight:UIImageSymbolWeightSemibold];
        UIImageView *phoneGlyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"iphone" withConfiguration:phoneConfig]];
        phoneGlyph.translatesAutoresizingMaskIntoConstraints = NO;
        phoneGlyph.tintColor = tintColor;
        phoneGlyph.contentMode = UIViewContentModeScaleAspectFit;

        UIView *lockBadge = [[UIView alloc] initWithFrame:CGRectZero];
        lockBadge.translatesAutoresizingMaskIntoConstraints = NO;
        lockBadge.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        lockBadge.layer.cornerRadius = 7.0;
        lockBadge.layer.cornerCurve = kCACornerCurveContinuous;

        UIImageSymbolConfiguration *lockConfig =
            [UIImageSymbolConfiguration configurationWithPointSize:8.0 weight:UIImageSymbolWeightBold];
        UIImageView *lockGlyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"lock.fill" withConfiguration:lockConfig]];
        lockGlyph.translatesAutoresizingMaskIntoConstraints = NO;
        lockGlyph.tintColor = tintColor;
        lockGlyph.contentMode = UIViewContentModeScaleAspectFit;

        [container addSubview:phoneGlyph];
        [container addSubview:lockBadge];
        [lockBadge addSubview:lockGlyph];
        [NSLayoutConstraint activateConstraints:@[
            [phoneGlyph.centerXAnchor constraintEqualToAnchor:container.centerXAnchor constant:-1.0],
            [phoneGlyph.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
            [phoneGlyph.widthAnchor constraintEqualToConstant:15.0],
            [phoneGlyph.heightAnchor constraintEqualToConstant:15.0],
            [lockBadge.widthAnchor constraintEqualToConstant:14.0],
            [lockBadge.heightAnchor constraintEqualToConstant:14.0],
            [lockBadge.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
            [lockBadge.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
            [lockGlyph.centerXAnchor constraintEqualToAnchor:lockBadge.centerXAnchor],
            [lockGlyph.centerYAnchor constraintEqualToAnchor:lockBadge.centerYAnchor],
        ]];
        return container;
    }

    UIImageSymbolConfiguration *symbolConfig =
        [UIImageSymbolConfiguration configurationWithPointSize:16.0 weight:UIImageSymbolWeightSemibold];
    UIImageView *glyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbolName withConfiguration:symbolConfig]];
    glyph.translatesAutoresizingMaskIntoConstraints = NO;
    glyph.tintColor = tintColor;
    glyph.contentMode = UIViewContentModeScaleAspectFit;
    [container addSubview:glyph];
    [NSLayoutConstraint activateConstraints:@[
        [glyph.centerXAnchor constraintEqualToAnchor:container.centerXAnchor],
        [glyph.centerYAnchor constraintEqualToAnchor:container.centerYAnchor],
    ]];
    return container;
}

UIColor *LGSubpageCardBackgroundColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull trait) {
        if (trait.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [[UIColor whiteColor] colorWithAlphaComponent:0.07];
        }
        return [[UIColor whiteColor] colorWithAlphaComponent:0.76];
    }];
}

UIView *LGMakeSectionDivider(void) {
    UIView *divider = [[UIView alloc] initWithFrame:CGRectZero];
    divider.translatesAutoresizingMaskIntoConstraints = NO;
    divider.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull trait) {
        if (trait.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [[UIColor whiteColor] colorWithAlphaComponent:0.08];
        }
        return [[UIColor blackColor] colorWithAlphaComponent:0.08];
    }];
    divider.layer.cornerRadius = 0.5;
    [NSLayoutConstraint activateConstraints:@[
        [divider.heightAnchor constraintEqualToConstant:1.0]
    ]];
    return divider;
}

UIBarButtonItem *LGMakeMenuItem(id target, SEL respringAction, SEL resetAction, NSString *resetTitle) {
    __weak id weakTarget = target;
    UIAction *respring = [UIAction actionWithTitle:LGLocalized(@"prefs.button.respring")
                                           image:[UIImage systemImageNamed:@"arrow.counterclockwise"]
                                      identifier:nil
                                         handler:^(__kindof UIAction *action) {
        (void)action;
        id strongTarget = weakTarget;
        if (strongTarget && [strongTarget respondsToSelector:respringAction]) {
            ((void (*)(id, SEL))objc_msgSend)(strongTarget, respringAction);
        }
    }];
    UIAction *reset = [UIAction actionWithTitle:(resetTitle.length ? resetTitle : LGLocalized(@"prefs.button.reset"))
                                           image:[UIImage systemImageNamed:@"arrow.counterclockwise"]
                                      identifier:nil
                                         handler:^(__kindof UIAction *action) {
        (void)action;
        id strongTarget = weakTarget;
        if (strongTarget && [strongTarget respondsToSelector:resetAction]) {
            ((void (*)(id, SEL))objc_msgSend)(strongTarget, resetAction);
        }
    }];
    UIMenu *menu = [UIMenu menuWithTitle:@"" children:@[ respring, reset ]];
    if (@available(iOS 14.0, *)) {
        UIImage *image = [UIImage systemImageNamed:@"line.3.horizontal"];
        UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithImage:image style:UIBarButtonItemStylePlain target:nil action:nil];
        item.menu = menu;
        item.accessibilityLabel = LGLocalized(@"prefs.button.more");
        return item;
    }
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:@"line.3.horizontal"] forState:UIControlStateNormal];
    [button sizeToFit];
    LGSetButtonPrimaryMenu(button, menu);
    button.accessibilityLabel = LGLocalized(@"prefs.button.more");
    return [[UIBarButtonItem alloc] initWithCustomView:button];
}

static NSNumber *LGParseLocalizedDecimalString(NSString *rawText) {
    NSString *trimmed = [rawText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmed.length) return nil;

    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    formatter.locale = [NSLocale currentLocale];
    NSNumber *parsedNumber = [formatter numberFromString:trimmed];
    if (parsedNumber) return parsedNumber;

    NSString *normalized = [trimmed stringByReplacingOccurrencesOfString:@"," withString:@"."];
    return @([normalized doubleValue]);
}

static void LGDismissOverlayPanel(UIView *overlay, UIView *panel) {
    [UIView animateWithDuration:0.22 animations:^{
        overlay.alpha = 0.0;
        panel.transform = CGAffineTransformMakeScale(0.96, 0.96);
    } completion:^(__unused BOOL finished) {
        [overlay removeFromSuperview];
    }];
}

void LGPresentResetConfirmation(UIViewController *controller) {
    LGPresentResetConfirmationWithBody(controller, LGLocalized(@"prefs.reset_confirm.body"), NSSelectorFromString(@"performAnimatedPreferenceReset"));
}

void LGPresentResetConfirmationWithBody(UIViewController *controller, NSString *body, SEL resetSelector) {
    if (!controller.view.window) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:LGLocalized(@"prefs.reset_confirm.title")
                         message:(body.length ? body : LGLocalized(@"prefs.reset_confirm.body"))
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
        actionWithTitle:LGLocalized(@"prefs.button.cancel")
                  style:UIAlertActionStyleCancel
                handler:nil]];
    [alert addAction:[UIAlertAction
        actionWithTitle:LGLocalized(@"prefs.button.reset")
                  style:UIAlertActionStyleDestructive
                handler:^(__unused UIAlertAction *action) {
        if (resetSelector && [controller respondsToSelector:resetSelector]) {
            ((void (*)(id, SEL))objc_msgSend)(controller, resetSelector);
        } else {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(0.67 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                LGResetAllPreferences();
            });
        }
    }]];
    [controller presentViewController:alert animated:YES completion:nil];
}

void LGPresentRespringConfirmation(UIViewController *controller) {
    if (!controller.view.window) return;
    LGLog(@"[prefs-respring] confirmation presented");
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:LGLocalized(@"prefs.respring_confirm.title")
                         message:LGLocalized(@"prefs.respring_confirm.body")
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
        actionWithTitle:LGLocalized(@"prefs.button.later")
                  style:UIAlertActionStyleCancel
                handler:nil]];
    [alert addAction:[UIAlertAction
        actionWithTitle:LGLocalized(@"prefs.button.respring")
                  style:UIAlertActionStyleDefault
                handler:^(__unused UIAlertAction *action) {
        LGLog(@"[prefs-respring] user confirmed; posting %s", LGPrefsRespringNotificationCString);
        notify_post(LGPrefsRespringNotificationCString);
    }]];
    [controller presentViewController:alert animated:YES completion:nil];
}

void LGPresentReopenSettingsConfirmation(UIViewController *controller) {
    if (!controller.view.window) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:LGLocalized(@"prefs.reopen_settings.title")
                         message:LGLocalized(@"prefs.reopen_settings.body")
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
        actionWithTitle:LGLocalized(@"prefs.button.later")
                  style:UIAlertActionStyleCancel
                handler:nil]];
    [alert addAction:[UIAlertAction
        actionWithTitle:LGLocalized(@"prefs.button.reopen_settings")
                  style:UIAlertActionStyleDefault
                handler:^(__unused UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            LGForceSynchronizePreferencesWithCompletion(^(NSError *error) {
                if (error) LGPresentInfoSheet(controller, LGLocalized(@"prefs.save.error.title"), error.localizedDescription);
                else exit(0);
            });
        });
    }]];
    [controller presentViewController:alert animated:YES completion:nil];
}

void LGPresentInfoSheet(UIViewController *controller, NSString *title, NSString *message) {
    if (!controller.view.window) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:(title.length ? title : LGLocalized(@"prefs.info.title"))
                         message:(message.length ? message : @"")
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
        actionWithTitle:LGLocalized(@"prefs.button.ok")
                  style:UIAlertActionStyleDefault
                handler:nil]];
    [controller presentViewController:alert animated:YES completion:nil];
}

void LGPresentConfirmationSheet(UIViewController *controller,
                                NSString *title,
                                NSString *message,
                                NSString *cancelTitle,
                                NSString *confirmTitle,
                                BOOL destructive,
                                void (^confirmBlock)(void)) {
    if (!controller.view.window) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:(title.length ? title : @"")
                         message:(message.length ? message : @"")
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction
        actionWithTitle:(cancelTitle.length ? cancelTitle : LGLocalized(@"prefs.button.cancel"))
                  style:UIAlertActionStyleCancel
                handler:nil]];
    [alert addAction:[UIAlertAction
        actionWithTitle:(confirmTitle.length ? confirmTitle : LGLocalized(@"prefs.button.ok"))
                  style:(destructive ? UIAlertActionStyleDestructive
                                     : UIAlertActionStyleDefault)
                handler:^(__unused UIAlertAction *action) {
        if (confirmBlock) confirmBlock();
    }]];
    [controller presentViewController:alert animated:YES completion:nil];
}

void LGPresentTextInputSheet(UIViewController *controller,
                             NSString *title,
                             NSString *message,
                             NSString *initialText,
                             NSString *placeholder,
                             UIKeyboardType keyboardType,
                             BOOL monospaced,
                             void (^applyBlock)(NSString *text)) {
    if (!controller.view.window) return;
    UIView *existing = [controller.view viewWithTag:0x1AD6];
    if (existing) [existing removeFromSuperview];

    UIView *overlay = [[UIView alloc] initWithFrame:controller.view.bounds];
    overlay.tag = 0x1AD6;
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    overlay.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.24];
    overlay.alpha = 0.0;

    UIControl *dismissControl = [[UIControl alloc] initWithFrame:overlay.bounds];
    dismissControl.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [overlay addSubview:dismissControl];

    UIVisualEffectView *panel =
        [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    panel.layer.cornerRadius = 32.0;
    panel.layer.cornerCurve = kCACornerCurveContinuous;
    panel.layer.masksToBounds = YES;
    panel.transform = CGAffineTransformMakeScale(0.96, 0.96);

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.text = title.length ? title : @"";
    titleLabel.font = [UIFont systemFontOfSize:24.0 weight:UIFontWeightBold];
    titleLabel.numberOfLines = 0;

    UILabel *bodyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    bodyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    bodyLabel.text = message.length ? message : @"";
    bodyLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    bodyLabel.textColor = [UIColor secondaryLabelColor];
    bodyLabel.numberOfLines = 0;

    UIView *textContainer = [[UIView alloc] initWithFrame:CGRectZero];
    textContainer.translatesAutoresizingMaskIntoConstraints = NO;
    textContainer.backgroundColor = [UIColor tertiarySystemFillColor];
    textContainer.layer.cornerRadius = 18.0;
    textContainer.layer.cornerCurve = kCACornerCurveContinuous;
    textContainer.layer.masksToBounds = YES;

    UITextField *textField = [[UITextField alloc] initWithFrame:CGRectZero];
    textField.translatesAutoresizingMaskIntoConstraints = NO;
    textField.backgroundColor = UIColor.clearColor;
    textField.font = monospaced ? [UIFont monospacedSystemFontOfSize:15.0 weight:UIFontWeightMedium] : [UIFont systemFontOfSize:17.0 weight:UIFontWeightMedium];
    textField.textColor = [UIColor labelColor];
    textField.text = initialText ?: @"";
    textField.placeholder = placeholder ?: @"";
    textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    textField.keyboardType = keyboardType;
    textField.autocorrectionType = UITextAutocorrectionTypeNo;
    textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    textField.smartDashesType = UITextSmartDashesTypeNo;
    textField.smartQuotesType = UITextSmartQuotesTypeNo;
    textField.smartInsertDeleteType = UITextSmartInsertDeleteTypeNo;
    textField.spellCheckingType = UITextSpellCheckingTypeNo;

    UIButton *cancelButton = [UIButton buttonWithType:UIButtonTypeSystem];
    cancelButton.translatesAutoresizingMaskIntoConstraints = NO;
    [cancelButton setTitle:LGLocalized(@"prefs.button.cancel") forState:UIControlStateNormal];
    [cancelButton setTitleColor:[UIColor secondaryLabelColor] forState:UIControlStateNormal];
    cancelButton.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    cancelButton.backgroundColor = [UIColor tertiarySystemFillColor];
    cancelButton.layer.cornerRadius = 23.0;
    cancelButton.layer.cornerCurve = kCACornerCurveContinuous;
    cancelButton.layer.masksToBounds = YES;

    UIButton *applyButton = [UIButton buttonWithType:UIButtonTypeSystem];
    applyButton.translatesAutoresizingMaskIntoConstraints = NO;
    [applyButton setTitle:LGLocalized(@"prefs.button.apply") forState:UIControlStateNormal];
    [applyButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    applyButton.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    applyButton.backgroundColor = [UIColor systemBlueColor];
    applyButton.layer.cornerRadius = 23.0;
    applyButton.layer.cornerCurve = kCACornerCurveContinuous;
    applyButton.layer.masksToBounds = YES;

    UIStackView *buttonRow = [[UIStackView alloc] initWithArrangedSubviews:@[cancelButton, applyButton]];
    buttonRow.translatesAutoresizingMaskIntoConstraints = NO;
    buttonRow.axis = UILayoutConstraintAxisHorizontal;
    buttonRow.spacing = 12.0;
    buttonRow.distribution = UIStackViewDistributionFillEqually;

    [overlay addSubview:panel];
    [panel.contentView addSubview:titleLabel];
    [panel.contentView addSubview:bodyLabel];
    [panel.contentView addSubview:textContainer];
    [textContainer addSubview:textField];
    [panel.contentView addSubview:buttonRow];

    NSLayoutConstraint *panelCenterYConstraint = [panel.centerYAnchor constraintEqualToAnchor:overlay.centerYAnchor];

    [NSLayoutConstraint activateConstraints:@[
        [panel.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
        panelCenterYConstraint,
        [panel.leadingAnchor constraintGreaterThanOrEqualToAnchor:overlay.leadingAnchor constant:20.0],
        [panel.trailingAnchor constraintLessThanOrEqualToAnchor:overlay.trailingAnchor constant:-20.0],
        [panel.widthAnchor constraintEqualToConstant:320.0],
        [titleLabel.topAnchor constraintEqualToAnchor:panel.contentView.topAnchor constant:22.0],
        [titleLabel.leadingAnchor constraintEqualToAnchor:panel.contentView.leadingAnchor constant:18.0],
        [titleLabel.trailingAnchor constraintEqualToAnchor:panel.contentView.trailingAnchor constant:-18.0],
        [bodyLabel.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:10.0],
        [bodyLabel.leadingAnchor constraintEqualToAnchor:panel.contentView.leadingAnchor constant:18.0],
        [bodyLabel.trailingAnchor constraintEqualToAnchor:panel.contentView.trailingAnchor constant:-18.0],
        [textContainer.topAnchor constraintEqualToAnchor:bodyLabel.bottomAnchor constant:16.0],
        [textContainer.leadingAnchor constraintEqualToAnchor:panel.contentView.leadingAnchor constant:16.0],
        [textContainer.trailingAnchor constraintEqualToAnchor:panel.contentView.trailingAnchor constant:-16.0],
        [textContainer.heightAnchor constraintEqualToConstant:48.0],
        [textField.topAnchor constraintEqualToAnchor:textContainer.topAnchor],
        [textField.leadingAnchor constraintEqualToAnchor:textContainer.leadingAnchor constant:14.0],
        [textField.trailingAnchor constraintEqualToAnchor:textContainer.trailingAnchor constant:-14.0],
        [textField.bottomAnchor constraintEqualToAnchor:textContainer.bottomAnchor],
        [buttonRow.topAnchor constraintEqualToAnchor:textContainer.bottomAnchor constant:20.0],
        [buttonRow.leadingAnchor constraintEqualToAnchor:panel.contentView.leadingAnchor constant:16.0],
        [buttonRow.trailingAnchor constraintEqualToAnchor:panel.contentView.trailingAnchor constant:-16.0],
        [buttonRow.bottomAnchor constraintEqualToAnchor:panel.contentView.bottomAnchor constant:-16.0],
        [cancelButton.heightAnchor constraintEqualToConstant:46.0],
        [applyButton.heightAnchor constraintEqualToConstant:46.0],
    ]];

    __block id keyboardWillChangeObserver = nil;
    __block id keyboardWillHideObserver = nil;
    __weak UIView *weakOverlay = overlay;
    __weak UIVisualEffectView *weakPanel = panel;
    __weak UIViewController *weakController = controller;
    __weak UITextField *weakTextField = textField;

    void (^cleanupObservers)(void) = ^{
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        if (keyboardWillChangeObserver) {
            [center removeObserver:keyboardWillChangeObserver];
            keyboardWillChangeObserver = nil;
        }
        if (keyboardWillHideObserver) {
            [center removeObserver:keyboardWillHideObserver];
            keyboardWillHideObserver = nil;
        }
    };

    keyboardWillChangeObserver =
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillChangeFrameNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
        UIView *strongOverlay = weakOverlay;
        UIVisualEffectView *strongPanel = weakPanel;
        UIViewController *strongController = weakController;
        if (!strongOverlay || !strongPanel || !strongController) return;

        CGRect keyboardFrameScreen = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
        CGRect keyboardFrame = [strongController.view convertRect:keyboardFrameScreen fromView:nil];
        NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
        UIViewAnimationOptions options = (([note.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue] << 16) & UIViewAnimationOptionCurveEaseInOut);

        [strongOverlay layoutIfNeeded];
        CGRect panelFrame = [strongPanel.superview convertRect:strongPanel.frame toView:strongController.view];
        CGFloat overlap = CGRectGetMaxY(panelFrame) - CGRectGetMinY(keyboardFrame) + 18.0;
        panelCenterYConstraint.constant = overlap > 0.0 ? -(overlap + 8.0) : 0.0;

        [UIView animateWithDuration:duration
                              delay:0.0
                            options:options | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            [strongOverlay layoutIfNeeded];
        } completion:nil];
    }];

    keyboardWillHideObserver =
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillHideNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
        UIView *strongOverlay = weakOverlay;
        if (!strongOverlay) return;
        NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
        UIViewAnimationOptions options = (([note.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue] << 16) & UIViewAnimationOptionCurveEaseInOut);
        panelCenterYConstraint.constant = 0.0;
        [UIView animateWithDuration:duration
                              delay:0.0
                            options:options | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            [strongOverlay layoutIfNeeded];
        } completion:nil];
    }];

    LGAddControlHandler(dismissControl, UIControlEventTouchUpInside, ^(__kindof UIControl * _Nonnull _) {
        [weakTextField resignFirstResponder];
        cleanupObservers();
        LGDismissOverlayPanel(overlay, panel);
    });
    LGAddControlHandler(cancelButton, UIControlEventTouchUpInside, ^(__kindof UIControl * _Nonnull _) {
        [weakTextField resignFirstResponder];
        cleanupObservers();
        LGDismissOverlayPanel(overlay, panel);
    });
    LGAddControlHandler(applyButton, UIControlEventTouchUpInside, ^(__kindof UIControl * _Nonnull _) {
        [weakTextField resignFirstResponder];
        cleanupObservers();
        if (applyBlock) applyBlock(textField.text ?: @"");
        LGDismissOverlayPanel(overlay, panel);
    });

    [controller.view addSubview:overlay];
    [UIView animateWithDuration:0.22 animations:^{
        overlay.alpha = 1.0;
        panel.transform = CGAffineTransformIdentity;
    } completion:^(__unused BOOL finished) {
        [textField becomeFirstResponder];
    }];
}

void LGPresentMultilineTextInputSheet(UIViewController *controller,
                                      NSString *title,
                                      NSString *message,
                                      NSString *initialText,
                                      NSString *placeholder,
                                      void (^applyBlock)(NSString *text)) {
    if (!controller.view.window) return;
    UIView *existing = [controller.view viewWithTag:0x1AD4];
    if (existing) [existing removeFromSuperview];

    UIView *overlay = [[UIView alloc] initWithFrame:controller.view.bounds];
    overlay.tag = 0x1AD4;
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    overlay.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.24];
    overlay.alpha = 0.0;

    UIControl *dismissControl = [[UIControl alloc] initWithFrame:overlay.bounds];
    dismissControl.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [overlay addSubview:dismissControl];

    UIVisualEffectView *panel =
        [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    panel.layer.cornerRadius = 32.0;
    panel.layer.cornerCurve = kCACornerCurveContinuous;
    panel.layer.masksToBounds = YES;
    panel.transform = CGAffineTransformMakeScale(0.96, 0.96);

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.text = title.length ? title : @"";
    titleLabel.font = [UIFont systemFontOfSize:24.0 weight:UIFontWeightBold];
    titleLabel.numberOfLines = 0;

    UILabel *bodyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    bodyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    bodyLabel.text = message.length ? message : @"";
    bodyLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    bodyLabel.textColor = [UIColor secondaryLabelColor];
    bodyLabel.numberOfLines = 0;

    UIView *textContainer = [[UIView alloc] initWithFrame:CGRectZero];
    textContainer.translatesAutoresizingMaskIntoConstraints = NO;
    textContainer.backgroundColor = [UIColor tertiarySystemFillColor];
    textContainer.layer.cornerRadius = 20.0;
    textContainer.layer.cornerCurve = kCACornerCurveContinuous;
    textContainer.layer.masksToBounds = YES;

    UITextView *textView = [[UITextView alloc] initWithFrame:CGRectZero];
    textView.translatesAutoresizingMaskIntoConstraints = NO;
    textView.backgroundColor = UIColor.clearColor;
    textView.font = [UIFont monospacedSystemFontOfSize:13.0 weight:UIFontWeightMedium];
    textView.textColor = [UIColor labelColor];
    textView.textContainerInset = UIEdgeInsetsMake(12.0, 10.0, 12.0, 10.0);
    textView.autocorrectionType = UITextAutocorrectionTypeNo;
    textView.autocapitalizationType = UITextAutocapitalizationTypeNone;
    textView.smartDashesType = UITextSmartDashesTypeNo;
    textView.smartQuotesType = UITextSmartQuotesTypeNo;
    textView.smartInsertDeleteType = UITextSmartInsertDeleteTypeNo;
    textView.spellCheckingType = UITextSpellCheckingTypeNo;
    textView.keyboardType = UIKeyboardTypeASCIICapable;
    textView.text = initialText ?: @"";

    UILabel *placeholderLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    placeholderLabel.translatesAutoresizingMaskIntoConstraints = NO;
    placeholderLabel.text = placeholder.length ? placeholder : @"";
    placeholderLabel.font = [UIFont monospacedSystemFontOfSize:13.0 weight:UIFontWeightMedium];
    placeholderLabel.textColor = [UIColor tertiaryLabelColor];
    placeholderLabel.numberOfLines = 0;
    placeholderLabel.userInteractionEnabled = NO;
    placeholderLabel.hidden = textView.text.length > 0;

    [textContainer addSubview:textView];
    [textContainer addSubview:placeholderLabel];

    UIButton *cancelButton = [UIButton buttonWithType:UIButtonTypeSystem];
    cancelButton.translatesAutoresizingMaskIntoConstraints = NO;
    [cancelButton setTitle:LGLocalized(@"prefs.button.cancel") forState:UIControlStateNormal];
    [cancelButton setTitleColor:[UIColor secondaryLabelColor] forState:UIControlStateNormal];
    cancelButton.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    cancelButton.backgroundColor = [UIColor tertiarySystemFillColor];
    cancelButton.layer.cornerRadius = 23.0;
    cancelButton.layer.cornerCurve = kCACornerCurveContinuous;
    cancelButton.layer.masksToBounds = YES;

    UIButton *applyButton = [UIButton buttonWithType:UIButtonTypeSystem];
    applyButton.translatesAutoresizingMaskIntoConstraints = NO;
    [applyButton setTitle:LGLocalized(@"prefs.button.apply") forState:UIControlStateNormal];
    [applyButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    applyButton.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    applyButton.backgroundColor = [UIColor systemBlueColor];
    applyButton.layer.cornerRadius = 23.0;
    applyButton.layer.cornerCurve = kCACornerCurveContinuous;
    applyButton.layer.masksToBounds = YES;

    UIStackView *buttonRow = [[UIStackView alloc] initWithArrangedSubviews:@[cancelButton, applyButton]];
    buttonRow.translatesAutoresizingMaskIntoConstraints = NO;
    buttonRow.axis = UILayoutConstraintAxisHorizontal;
    buttonRow.spacing = 12.0;
    buttonRow.distribution = UIStackViewDistributionFillEqually;

    [overlay addSubview:panel];
    [panel.contentView addSubview:titleLabel];
    [panel.contentView addSubview:bodyLabel];
    [panel.contentView addSubview:textContainer];
    [panel.contentView addSubview:buttonRow];

    NSLayoutConstraint *panelCenterYConstraint = [panel.centerYAnchor constraintEqualToAnchor:overlay.centerYAnchor];

    [NSLayoutConstraint activateConstraints:@[
        [panel.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
        panelCenterYConstraint,
        [panel.leadingAnchor constraintGreaterThanOrEqualToAnchor:overlay.leadingAnchor constant:20.0],
        [panel.trailingAnchor constraintLessThanOrEqualToAnchor:overlay.trailingAnchor constant:-20.0],
        [panel.widthAnchor constraintEqualToConstant:320.0],
        [titleLabel.topAnchor constraintEqualToAnchor:panel.contentView.topAnchor constant:22.0],
        [titleLabel.leadingAnchor constraintEqualToAnchor:panel.contentView.leadingAnchor constant:18.0],
        [titleLabel.trailingAnchor constraintEqualToAnchor:panel.contentView.trailingAnchor constant:-18.0],
        [bodyLabel.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:10.0],
        [bodyLabel.leadingAnchor constraintEqualToAnchor:panel.contentView.leadingAnchor constant:18.0],
        [bodyLabel.trailingAnchor constraintEqualToAnchor:panel.contentView.trailingAnchor constant:-18.0],
        [textContainer.topAnchor constraintEqualToAnchor:bodyLabel.bottomAnchor constant:16.0],
        [textContainer.leadingAnchor constraintEqualToAnchor:panel.contentView.leadingAnchor constant:16.0],
        [textContainer.trailingAnchor constraintEqualToAnchor:panel.contentView.trailingAnchor constant:-16.0],
        [textContainer.heightAnchor constraintEqualToConstant:158.0],
        [textView.topAnchor constraintEqualToAnchor:textContainer.topAnchor],
        [textView.leadingAnchor constraintEqualToAnchor:textContainer.leadingAnchor],
        [textView.trailingAnchor constraintEqualToAnchor:textContainer.trailingAnchor],
        [textView.bottomAnchor constraintEqualToAnchor:textContainer.bottomAnchor],
        [placeholderLabel.topAnchor constraintEqualToAnchor:textContainer.topAnchor constant:12.0],
        [placeholderLabel.leadingAnchor constraintEqualToAnchor:textContainer.leadingAnchor constant:14.0],
        [placeholderLabel.trailingAnchor constraintEqualToAnchor:textContainer.trailingAnchor constant:-14.0],
        [buttonRow.topAnchor constraintEqualToAnchor:textContainer.bottomAnchor constant:20.0],
        [buttonRow.leadingAnchor constraintEqualToAnchor:panel.contentView.leadingAnchor constant:16.0],
        [buttonRow.trailingAnchor constraintEqualToAnchor:panel.contentView.trailingAnchor constant:-16.0],
        [buttonRow.bottomAnchor constraintEqualToAnchor:panel.contentView.bottomAnchor constant:-16.0],
        [cancelButton.heightAnchor constraintEqualToConstant:46.0],
        [applyButton.heightAnchor constraintEqualToConstant:46.0],
    ]];

    void (^syncPlaceholder)(void) = ^{
        placeholderLabel.hidden = textView.text.length > 0;
    };
    syncPlaceholder();

    __block id textDidChangeObserver = nil;
    __block id keyboardWillChangeObserver = nil;
    __block id keyboardWillHideObserver = nil;
    __weak UIView *weakOverlay = overlay;
    __weak UIVisualEffectView *weakPanel = panel;
    __weak UIViewController *weakController = controller;
    __weak UITextView *weakTextView = textView;

    void (^cleanupObservers)(void) = ^{
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        if (textDidChangeObserver) {
            [center removeObserver:textDidChangeObserver];
            textDidChangeObserver = nil;
        }
        if (keyboardWillChangeObserver) {
            [center removeObserver:keyboardWillChangeObserver];
            keyboardWillChangeObserver = nil;
        }
        if (keyboardWillHideObserver) {
            [center removeObserver:keyboardWillHideObserver];
            keyboardWillHideObserver = nil;
        }
    };

    textDidChangeObserver =
        [[NSNotificationCenter defaultCenter] addObserverForName:UITextViewTextDidChangeNotification
                                                          object:textView
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
        syncPlaceholder();
    }];

    keyboardWillChangeObserver =
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillChangeFrameNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
        UIView *strongOverlay = weakOverlay;
        UIVisualEffectView *strongPanel = weakPanel;
        UIViewController *strongController = weakController;
        if (!strongOverlay || !strongPanel || !strongController) return;

        CGRect keyboardFrameScreen = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
        CGRect keyboardFrame = [strongController.view convertRect:keyboardFrameScreen fromView:nil];
        NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
        UIViewAnimationOptions options = (([note.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue] << 16) & UIViewAnimationOptionCurveEaseInOut);

        [strongOverlay layoutIfNeeded];
        CGRect panelFrame = [strongPanel.superview convertRect:strongPanel.frame toView:strongController.view];
        CGFloat overlap = CGRectGetMaxY(panelFrame) - CGRectGetMinY(keyboardFrame) + 18.0;
        panelCenterYConstraint.constant = overlap > 0.0 ? -(overlap + 8.0) : 0.0;

        [UIView animateWithDuration:duration
                              delay:0.0
                            options:options | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            [strongOverlay layoutIfNeeded];
        } completion:nil];
    }];

    keyboardWillHideObserver =
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillHideNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
        UIView *strongOverlay = weakOverlay;
        if (!strongOverlay) return;
        NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
        UIViewAnimationOptions options = (([note.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue] << 16) & UIViewAnimationOptionCurveEaseInOut);
        panelCenterYConstraint.constant = 0.0;
        [UIView animateWithDuration:duration
                              delay:0.0
                            options:options | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            [strongOverlay layoutIfNeeded];
        } completion:nil];
    }];
    LGAddControlHandler(dismissControl, UIControlEventTouchUpInside, ^(__kindof UIControl * _Nonnull _) {
        [weakTextView resignFirstResponder];
        cleanupObservers();
        LGDismissOverlayPanel(overlay, panel);
    });

    LGAddControlHandler(cancelButton, UIControlEventTouchUpInside, ^(__kindof UIControl * _Nonnull _) {
        [weakTextView resignFirstResponder];
        cleanupObservers();
        LGDismissOverlayPanel(overlay, panel);
    });

    LGAddControlHandler(applyButton, UIControlEventTouchUpInside, ^(__kindof UIControl * _Nonnull _) {
        [weakTextView resignFirstResponder];
        cleanupObservers();
        if (applyBlock) applyBlock(textView.text ?: @"");
        LGDismissOverlayPanel(overlay, panel);
    });

    [controller.view addSubview:overlay];
    [UIView animateWithDuration:0.22 animations:^{
        overlay.alpha = 1.0;
        panel.transform = CGAffineTransformIdentity;
    } completion:^(__unused BOOL finished) {
        [textView becomeFirstResponder];
    }];
}

static UIView *LGMakeApplyBar(id target, SEL applyAction, SEL discardAction) {
    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.layer.cornerRadius = 26.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.masksToBounds = YES;
    card.alpha = 0.0;
    card.hidden = YES;
    card.transform = CGAffineTransformMakeTranslation(0.0, 10.0);

    LGLiveBackdropView *glassView = [[LGLiveBackdropView alloc]
        initWithFrame:CGRectZero groupName:nil
        filterType:LGFilterTypeForHostPrefix(@"PrefsButton")];
    glassView.translatesAutoresizingMaskIntoConstraints = NO;
    glassView.userInteractionEnabled = NO;
    glassView.layer.cornerRadius = 26.0;
    [card addSubview:glassView];
    objc_setAssociatedObject(card, kLGApplyBarGlassViewKey, glassView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UIView *tintView = [[UIView alloc] initWithFrame:CGRectZero];
    tintView.translatesAutoresizingMaskIntoConstraints = NO;
    tintView.userInteractionEnabled = NO;
    tintView.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull trait) {
        if (trait.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [[UIColor whiteColor] colorWithAlphaComponent:0.04];
        }
        return [[UIColor blackColor] colorWithAlphaComponent:0.01];
    }];
    [card addSubview:tintView];
    objc_setAssociatedObject(card, kLGApplyBarTintViewKey, tintView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.text = LGLocalized(@"prefs.apply_bar.title");
    titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];

    UILabel *subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    subtitleLabel.text = LGLocalized(@"prefs.apply_bar.subtitle");
    subtitleLabel.textColor = [UIColor secondaryLabelColor];
    subtitleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightRegular];
    subtitleLabel.numberOfLines = 2;

    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spinner.translatesAutoresizingMaskIntoConstraints = NO;
    spinner.color = [UIColor labelColor];
    UILabel *savingLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    savingLabel.translatesAutoresizingMaskIntoConstraints = NO;
    savingLabel.text = LGLocalized(@"prefs.apply_bar.saving");
    savingLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    UIStackView *savingStack = [[UIStackView alloc] initWithArrangedSubviews:@[spinner, savingLabel]];
    savingStack.translatesAutoresizingMaskIntoConstraints = NO;
    savingStack.axis = UILayoutConstraintAxisHorizontal;
    savingStack.spacing = 8.0;
    savingStack.alignment = UIStackViewAlignmentCenter;
    savingStack.hidden = YES;
    savingStack.alpha = 0.0;

    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setTitle:LGLocalized(@"prefs.button.yes") forState:UIControlStateNormal];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    button.backgroundColor = [UIColor systemBlueColor];
    button.layer.cornerRadius = 14.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    [button addTarget:target action:applyAction forControlEvents:UIControlEventTouchUpInside];

    UIButton *laterButton = [UIButton buttonWithType:UIButtonTypeSystem];
    laterButton.translatesAutoresizingMaskIntoConstraints = NO;
    [laterButton setTitle:LGLocalized(@"prefs.button.no") forState:UIControlStateNormal];
    [laterButton setTitleColor:[UIColor secondaryLabelColor] forState:UIControlStateNormal];
    laterButton.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    laterButton.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull trait) {
        if (trait.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [[UIColor whiteColor] colorWithAlphaComponent:0.10];
        }
        return [[UIColor blackColor] colorWithAlphaComponent:0.06];
    }];
    laterButton.layer.cornerRadius = 14.0;
    laterButton.layer.cornerCurve = kCACornerCurveContinuous;
    [laterButton addTarget:target action:discardAction forControlEvents:UIControlEventTouchUpInside];

    [NSLayoutConstraint activateConstraints:@[
        [glassView.topAnchor constraintEqualToAnchor:card.topAnchor],
        [glassView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [glassView.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [glassView.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
        [tintView.topAnchor constraintEqualToAnchor:card.topAnchor],
        [tintView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [tintView.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [tintView.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
    ]];

    UIStackView *buttonStack = [[UIStackView alloc] initWithFrame:CGRectZero];
    buttonStack.translatesAutoresizingMaskIntoConstraints = NO;
    buttonStack.axis = UILayoutConstraintAxisVertical;
    buttonStack.spacing = 7.0;
    [buttonStack addArrangedSubview:button];
    [buttonStack addArrangedSubview:laterButton];

    [card addSubview:titleLabel];
    [card addSubview:subtitleLabel];
    [card addSubview:buttonStack];
    [card addSubview:savingStack];
    objc_setAssociatedObject(card, kLGApplyBarTitleKey, titleLabel, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(card, kLGApplyBarSubtitleKey, subtitleLabel, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(card, kLGApplyBarButtonStackKey, buttonStack, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(card, kLGApplyBarSavingStackKey, savingStack, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [NSLayoutConstraint activateConstraints:@[
        [titleLabel.topAnchor constraintEqualToAnchor:card.topAnchor constant:18.0],
        [titleLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:buttonStack.leadingAnchor constant:-12.0],
        [subtitleLabel.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:4.0],
        [subtitleLabel.leadingAnchor constraintEqualToAnchor:titleLabel.leadingAnchor],
        [subtitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:buttonStack.leadingAnchor constant:-12.0],
        [subtitleLabel.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-18.0],
        [buttonStack.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
        [buttonStack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],
        [buttonStack.widthAnchor constraintEqualToConstant:76.0],
        [button.widthAnchor constraintEqualToConstant:68.0],
        [button.heightAnchor constraintEqualToConstant:28.0],
        [laterButton.widthAnchor constraintEqualToConstant:68.0],
        [laterButton.heightAnchor constraintEqualToConstant:28.0],
        [savingStack.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [savingStack.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
    ]];
    LGRefreshApplyBarGlass(card);
    return card;
}
NSString *LGRGBAHexFromColor(UIColor *color) {
    CGFloat red = 1.0, green = 1.0, blue = 1.0, alpha = 0.0;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha]) return @"#FFFFFF00";
    return [NSString stringWithFormat:@"#%02X%02X%02X%02X",
            (int)lrint(red * 255.0), (int)lrint(green * 255.0),
            (int)lrint(blue * 255.0), (int)lrint(alpha * 255.0)];
}

UILabel *LGMakeAboutMarkdownLabel(NSString *text, UIFont *font, UIColor *color) {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text;
    label.numberOfLines = 0;
    label.font = font;
    label.textColor = color;
    return label;
}

static NSString *LGLatestBundledChangelogPath(NSBundle *bundle) {
    NSString *directoryPath = [bundle pathForResource:@"changelogs" ofType:nil];
    if (!directoryPath.length) return nil;

    NSArray<NSString *> *filenames = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:directoryPath error:nil];
    NSMutableArray<NSString *> *markdownFilenames = [NSMutableArray array];
    for (NSString *filename in filenames) {
        if ([filename.pathExtension isEqualToString:@"md"]) [markdownFilenames addObject:filename];
    }
    if (!markdownFilenames.count) return nil;
    [markdownFilenames sortUsingComparator:^NSComparisonResult(NSString *first, NSString *second) {
        return [[first stringByDeletingPathExtension] localizedStandardCompare:[second stringByDeletingPathExtension]];
    }];
    return [directoryPath stringByAppendingPathComponent:markdownFilenames.lastObject];
}

NSString *LGAboutChangelogMarkdownText(NSBundle *bundle, NSString *version) {
    NSString *path = version.length ? [bundle pathForResource:version ofType:@"md" inDirectory:@"changelogs"] : nil;
    if (!path.length) path = LGLatestBundledChangelogPath(bundle);
    return path.length ? ([NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"") : @"";
}

void LGAppendAboutMarkdownLine(NSString *line, UIStackView *stack) {
    NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) {
        UIView *spacer = [[UIView alloc] initWithFrame:CGRectZero];
        spacer.translatesAutoresizingMaskIntoConstraints = NO;
        [spacer.heightAnchor constraintEqualToConstant:4.0].active = YES;
        [stack addArrangedSubview:spacer];
        return;
    }

    NSUInteger headingLevel = 0;
    while (headingLevel < trimmed.length && [trimmed characterAtIndex:headingLevel] == '#') headingLevel++;
    if (headingLevel > 0 && headingLevel < trimmed.length && [trimmed characterAtIndex:headingLevel] == ' ') {
        NSString *heading = [[trimmed substringFromIndex:headingLevel + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        [stack addArrangedSubview:LGMakeAboutMarkdownLabel(heading,
                                                            [UIFont systemFontOfSize:headingLevel == 1 ? 20.0 : 17.0 weight:UIFontWeightBold],
                                                            UIColor.labelColor)];
        return;
    }

    BOOL isBullet = [trimmed hasPrefix:@"- "] || [trimmed hasPrefix:@"* "];
    NSString *body = isBullet ? [trimmed substringFromIndex:2] : trimmed;
    if (!isBullet) {
        [stack addArrangedSubview:LGMakeAboutMarkdownLabel(body,
                                                            [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular],
                                                            UIColor.labelColor)];
        return;
    }

    UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *bullet = LGMakeAboutMarkdownLabel(@"•", [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold], UIColor.secondaryLabelColor);
    UILabel *label = LGMakeAboutMarkdownLabel(body, [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular], UIColor.labelColor);
    [row addSubview:bullet];
    [row addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [bullet.topAnchor constraintEqualToAnchor:row.topAnchor constant:1.0],
        [bullet.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [bullet.widthAnchor constraintEqualToConstant:18.0],
        [label.topAnchor constraintEqualToAnchor:row.topAnchor],
        [label.leadingAnchor constraintEqualToAnchor:bullet.trailingAnchor],
        [label.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [label.bottomAnchor constraintEqualToAnchor:row.bottomAnchor],
    ]];
    [stack addArrangedSubview:row];
}

UIView *LGMakeDonationRow(UIViewController *controller,
                          NSString *name,
                          NSString *network,
                          NSString *symbol,
                          UIColor *color,
                          NSString *address) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentFill;
    button.contentVerticalAlignment = UIControlContentVerticalAlignmentFill;
    button.contentEdgeInsets = UIEdgeInsetsZero;
    __weak UIViewController *weakController = controller;
    LGAddControlHandler(button, UIControlEventTouchUpInside, ^(__kindof UIControl * _Nonnull action) {
        (void)action;
        if (!address.length) return;
        UIPasteboard.generalPasteboard.string = address;
        LGPresentInfoSheet(weakController, @"Copied", @"Wallet address copied to clipboard.");
    });

    UIView *body = [[UIView alloc] initWithFrame:CGRectZero];
    body.userInteractionEnabled = NO;
    body.translatesAutoresizingMaskIntoConstraints = NO;
    [button addSubview:body];

    UILabel *badge = [[UILabel alloc] initWithFrame:CGRectZero];
    badge.translatesAutoresizingMaskIntoConstraints = NO;
    badge.text = symbol;
    badge.textAlignment = NSTextAlignmentCenter;
    badge.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold];
    badge.textColor = UIColor.whiteColor;
    badge.backgroundColor = color;
    badge.layer.cornerRadius = 14.0;
    badge.layer.cornerCurve = kCACornerCurveContinuous;
    badge.layer.masksToBounds = YES;

    UILabel *nameLabel = LGMakeAboutMarkdownLabel(name, [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold], UIColor.labelColor);
    UILabel *networkLabel = LGMakeAboutMarkdownLabel(network, [UIFont systemFontOfSize:12.0 weight:UIFontWeightMedium], UIColor.secondaryLabelColor);
    UILabel *addressLabel = LGMakeAboutMarkdownLabel(address, [UIFont monospacedSystemFontOfSize:12.0 weight:UIFontWeightRegular], UIColor.tertiaryLabelColor);
    addressLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    addressLabel.numberOfLines = 1;

    UIImageView *copyIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"doc.on.doc"]];
    copyIcon.translatesAutoresizingMaskIntoConstraints = NO;
    copyIcon.tintColor = UIColor.tertiaryLabelColor;
    copyIcon.contentMode = UIViewContentModeScaleAspectFit;

    UIView *titleRow = [[UIView alloc] initWithFrame:CGRectZero];
    titleRow.translatesAutoresizingMaskIntoConstraints = NO;
    [titleRow addSubview:nameLabel];
    [titleRow addSubview:networkLabel];
    UIStackView *textStack = [[UIStackView alloc] initWithArrangedSubviews:@[titleRow, addressLabel]];
    textStack.translatesAutoresizingMaskIntoConstraints = NO;
    textStack.axis = UILayoutConstraintAxisVertical;
    textStack.spacing = 3.0;
    [body addSubview:badge];
    [body addSubview:textStack];
    [body addSubview:copyIcon];

    [NSLayoutConstraint activateConstraints:@[
        [body.topAnchor constraintEqualToAnchor:button.topAnchor],
        [body.leadingAnchor constraintEqualToAnchor:button.leadingAnchor],
        [body.trailingAnchor constraintEqualToAnchor:button.trailingAnchor],
        [body.bottomAnchor constraintEqualToAnchor:button.bottomAnchor],
        [badge.leadingAnchor constraintEqualToAnchor:body.leadingAnchor constant:14.0],
        [badge.centerYAnchor constraintEqualToAnchor:body.centerYAnchor],
        [badge.widthAnchor constraintEqualToConstant:28.0],
        [badge.heightAnchor constraintEqualToConstant:28.0],
        [copyIcon.trailingAnchor constraintEqualToAnchor:body.trailingAnchor constant:-14.0],
        [copyIcon.centerYAnchor constraintEqualToAnchor:body.centerYAnchor],
        [copyIcon.widthAnchor constraintEqualToConstant:18.0],
        [copyIcon.heightAnchor constraintEqualToConstant:18.0],
        [nameLabel.topAnchor constraintEqualToAnchor:titleRow.topAnchor],
        [nameLabel.leadingAnchor constraintEqualToAnchor:titleRow.leadingAnchor],
        [nameLabel.bottomAnchor constraintEqualToAnchor:titleRow.bottomAnchor],
        [networkLabel.firstBaselineAnchor constraintEqualToAnchor:nameLabel.firstBaselineAnchor],
        [networkLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:nameLabel.trailingAnchor constant:8.0],
        [networkLabel.trailingAnchor constraintEqualToAnchor:titleRow.trailingAnchor],
        [textStack.topAnchor constraintEqualToAnchor:body.topAnchor constant:10.0],
        [textStack.leadingAnchor constraintEqualToAnchor:badge.trailingAnchor constant:12.0],
        [textStack.trailingAnchor constraintEqualToAnchor:copyIcon.leadingAnchor constant:-12.0],
        [textStack.bottomAnchor constraintEqualToAnchor:body.bottomAnchor constant:-10.0],
    ]];
    return button;
}

UIView *LGMakeDonationCard(UIViewController *controller) {
    UIStackView *stack = nil;
    UIView *card = LGMakeGroupedCard(&stack);
    card.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *header = [[UIView alloc] initWithFrame:CGRectZero];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *headerStack = [[UIStackView alloc] initWithFrame:CGRectZero];
    headerStack.axis = UILayoutConstraintAxisVertical;
    headerStack.spacing = 3.0;
    headerStack.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:headerStack];
    [headerStack addArrangedSubview:LGMakeAboutMarkdownLabel(@"Donate", [UIFont systemFontOfSize:20.0 weight:UIFontWeightBold], UIColor.labelColor)];
    [headerStack addArrangedSubview:LGMakeAboutMarkdownLabel(@"Crypto only for now. Tap a row to copy the address.", [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium], UIColor.secondaryLabelColor)];
    [stack addArrangedSubview:header];

    NSArray<NSDictionary *> *methods = @[
        @{@"name": @"BTC", @"network": @"Bitcoin", @"symbol": @"B", @"color": UIColor.systemOrangeColor, @"address": @"bc1qlv830emqsffqslns2e3kglkgcdnlag0nfnyj4k"},
        @{@"name": @"ETH", @"network": @"Ethereum", @"symbol": @"E", @"color": UIColor.systemIndigoColor, @"address": @"0x6245EF47c749D1b5c2830b145cB943a8aD826bea"},
        @{@"name": @"LTC", @"network": @"Litecoin", @"symbol": @"L", @"color": UIColor.systemGrayColor, @"address": @"ltc1q7j6vlgvymxdtwm46u0n22h7m4890cexfp22vfm"},
        @{@"name": @"DOGE", @"network": @"Dogecoin", @"symbol": @"D", @"color": UIColor.systemYellowColor, @"address": @"D76nuR1HWSymSLhFYYhkfpc4JHg1HjvgWD"},
        @{@"name": @"SOL", @"network": @"Solana", @"symbol": @"S", @"color": UIColor.systemPurpleColor, @"address": @"F1rH3PSMHFHXbGLGQiWXGLRaahfYoVULUwhsvrewM37W"},
        @{@"name": @"TRX", @"network": @"Tron", @"symbol": @"T", @"color": UIColor.systemRedColor, @"address": @"TVuW2KcYBMcr2VAMhYVqYmoT15N3MbZ8eX"},
        @{@"name": @"USDC", @"network": @"Polygon", @"symbol": @"U", @"color": UIColor.systemBlueColor, @"address": @"0x6245EF47c749D1b5c2830b145cB943a8aD826bea"},
        @{@"name": @"USDT", @"network": @"Tron TRC-20", @"symbol": @"U", @"color": UIColor.systemGreenColor, @"address": @"TVuW2KcYBMcr2VAMhYVqYmoT15N3MbZ8eX"},
    ];
    for (NSUInteger index = 0; index < methods.count; index++) {
        NSDictionary *method = methods[index];
        [stack addArrangedSubview:LGMakeDonationRow(controller, method[@"name"], method[@"network"], method[@"symbol"], method[@"color"], method[@"address"])];
        if (index + 1 == methods.count) continue;
        [stack addArrangedSubview:LGMakeCardDividerRow(54.0)];
    }
    [NSLayoutConstraint activateConstraints:@[
        [headerStack.topAnchor constraintEqualToAnchor:header.topAnchor constant:16.0],
        [headerStack.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16.0],
        [headerStack.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16.0],
        [headerStack.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-13.0],
    ]];
    return card;
}

UIView *LGMakeAboutContentView(UIViewController *controller, NSBundle *bundle, NSString *packageVersion) {
    UIView *container = [[UIView alloc] initWithFrame:CGRectZero];
    container.backgroundColor = UIColor.clearColor;
    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectZero];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 7.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:stack];

    UIImage *icon = [UIImage imageNamed:@"original" inBundle:bundle compatibleWithTraitCollection:nil];
    if (!icon) icon = [UIImage imageNamed:@"icon" inBundle:bundle compatibleWithTraitCollection:nil];
    UIImageView *iconView = [[UIImageView alloc] initWithImage:icon];
    iconView.translatesAutoresizingMaskIntoConstraints = NO;
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    iconView.layer.cornerRadius = 19.0;
    iconView.layer.cornerCurve = kCACornerCurveContinuous;
    iconView.layer.masksToBounds = YES;
    [iconView.widthAnchor constraintEqualToConstant:82.0].active = YES;
    [iconView.heightAnchor constraintEqualToConstant:82.0].active = YES;

    UILabel *nameLabel = LGMakeAboutMarkdownLabel(LGLocalized(@"prefs.app_name"), [UIFont systemFontOfSize:28.0 weight:UIFontWeightBold], UIColor.labelColor);
    nameLabel.textAlignment = NSTextAlignmentCenter;
    UILabel *subtitleLabel = LGMakeAboutMarkdownLabel(LGLocalized(@"prefs.hero.subtitle"), [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium], UIColor.secondaryLabelColor);
    subtitleLabel.textAlignment = NSTextAlignmentCenter;

    UIView *markdownCard = [[UIView alloc] initWithFrame:CGRectZero];
    markdownCard.translatesAutoresizingMaskIntoConstraints = NO;
    markdownCard.backgroundColor = LGSubpageCardBackgroundColor();
    markdownCard.layer.cornerRadius = 23.25;
    markdownCard.layer.cornerCurve = kCACornerCurveContinuous;
    markdownCard.layer.masksToBounds = YES;
    UIStackView *markdownStack = [[UIStackView alloc] initWithFrame:CGRectZero];
    markdownStack.axis = UILayoutConstraintAxisVertical;
    markdownStack.alignment = UIStackViewAlignmentFill;
    markdownStack.spacing = 7.0;
    markdownStack.translatesAutoresizingMaskIntoConstraints = NO;
    [markdownCard addSubview:markdownStack];

    NSString *markdownText = LGAboutChangelogMarkdownText(bundle, packageVersion);
    if (markdownText.length) {
        for (NSString *line in [markdownText componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            LGAppendAboutMarkdownLine(line, markdownStack);
        }
    } else {
        [markdownStack addArrangedSubview:LGMakeAboutMarkdownLabel([NSString stringWithFormat:@"No changelog found for %@.", packageVersion], [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular], UIColor.secondaryLabelColor)];
    }

    UIView *donationCard = LGMakeDonationCard(controller);
    [stack addArrangedSubview:iconView];
    [stack addArrangedSubview:nameLabel];
    [stack addArrangedSubview:subtitleLabel];
    [stack setCustomSpacing:18.0 afterView:subtitleLabel];
    [stack addArrangedSubview:markdownCard];
    [stack setCustomSpacing:12.0 afterView:markdownCard];
    [stack addArrangedSubview:donationCard];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:container.topAnchor constant:8.0],
        [stack.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-8.0],
        [nameLabel.leadingAnchor constraintEqualToAnchor:stack.leadingAnchor constant:18.0],
        [nameLabel.trailingAnchor constraintEqualToAnchor:stack.trailingAnchor constant:-18.0],
        [subtitleLabel.leadingAnchor constraintEqualToAnchor:stack.leadingAnchor constant:22.0],
        [subtitleLabel.trailingAnchor constraintEqualToAnchor:stack.trailingAnchor constant:-22.0],
        [markdownCard.leadingAnchor constraintEqualToAnchor:stack.leadingAnchor],
        [markdownCard.trailingAnchor constraintEqualToAnchor:stack.trailingAnchor],
        [donationCard.leadingAnchor constraintEqualToAnchor:stack.leadingAnchor],
        [donationCard.trailingAnchor constraintEqualToAnchor:stack.trailingAnchor],
        [markdownStack.topAnchor constraintEqualToAnchor:markdownCard.topAnchor constant:16.0],
        [markdownStack.leadingAnchor constraintEqualToAnchor:markdownCard.leadingAnchor constant:16.0],
        [markdownStack.trailingAnchor constraintEqualToAnchor:markdownCard.trailingAnchor constant:-16.0],
        [markdownStack.bottomAnchor constraintEqualToAnchor:markdownCard.bottomAnchor constant:-16.0],
    ]];
    return container;
}

void LGPresentThirdPartyRWBEditor(UIViewController *controller) {
    id storedValue = LGReadPreferenceObject(@"RWB.ThirdPartyBundleIDs", LGRWBDefaultWidgetBundleIDsText());
    NSString *existing = [storedValue isKindOfClass:[NSString class]]
        ? storedValue
        : LGRWBDefaultWidgetBundleIDsText();
    LGPresentMultilineTextInputSheet(controller,
                                     LGLocalized(@"prefs.misc.rwb_third_party.title"),
                                     LGLocalized(@"prefs.misc.rwb_third_party.editor_body"),
                                     existing,
                                     LGLocalized(@"prefs.misc.rwb_third_party.placeholder"),
                                     ^(NSString *text) {
        NSMutableOrderedSet<NSString *> *lines = [NSMutableOrderedSet orderedSet];
        [[text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] enumerateObjectsUsingBlock:^(NSString *rawLine, NSUInteger idx, BOOL *stop) {
            (void)idx;
            (void)stop;
            NSString *line = [rawLine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (line.length) [lines addObject:line];
        }];
        NSString *normalized = [lines.array componentsJoinedByString:@"\n"];

        LGWritePreferenceObject(@"RWB.ThirdPartyBundleIDs", normalized);
    });
}

static void LGPresentAppList(UIViewController *controller, NSString *key,
                             NSString *title, NSArray<NSString *> *defaults) {
    LGAppListController *list = [[LGAppListController alloc]
        initWithPreferenceKey:key title:title defaults:defaults];
    [controller.navigationController pushViewController:list animated:YES];
}

void LGPresentGlobalControlsAppList(UIViewController *controller) {
    LGPresentAppList(controller, @"GlobalControls.Exclusions",
                     LGLocalized(@"prefs.global_controls.exclusions.title"),
                     @[@"ws.hbang.Terminal", @"com.tigisoftware.Filza",
                       @"com.zhiliaoapp.musically", @"com.hammerandchisel.discord",
                       @"com.spotify.client"]);
}

void LGPresentTabBarAppList(UIViewController *controller) {
    LGPresentAppList(controller, @"TabBar.Exclusions",
                     LGLocalized(@"prefs.tab_bar.exclusions.title"),
                     @[@"com.zhiliaoapp.musically"]);
}

void LGPresentNavigationBarAppList(UIViewController *controller) {
    id existing = LGReadPreferenceObject(@"NavigationBar.Exclusions",
                                         LGReadPreferenceObject(@"GlobalControls.Exclusions", nil));
    NSArray *defaults = [existing isKindOfClass:NSArray.class] ? existing : @[
        @"ws.hbang.Terminal", @"com.tigisoftware.Filza",
        @"com.zhiliaoapp.musically", @"com.hammerandchisel.discord",
        @"com.spotify.client"
    ];
    LGPresentAppList(controller, @"NavigationBar.Exclusions",
                     LGLocalized(@"prefs.navigation_bar.exclusions.title"), defaults);
}

void LGPresentPreferencesExport(UIViewController *controller) {
    NSString *jsonString = LGExportPreferencesJSONString();
    if (!jsonString.length) {
        LGPresentInfoSheet(controller,
                           LGLocalized(@"prefs.misc.export_prefs.title"),
                           LGLocalized(@"prefs.export_prefs.error"));
        return;
    }

    NSError *writeError = nil;
    NSURL *exportURL = LGTemporaryPreferencesExportURL();
    if (![jsonString writeToURL:exportURL atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
        LGPresentInfoSheet(controller,
                           LGLocalized(@"prefs.misc.export_prefs.title"),
                           writeError.localizedDescription ?: LGLocalized(@"prefs.export_prefs.error"));
        return;
    }

    UIActivityViewController *activityController =
        [[UIActivityViewController alloc] initWithActivityItems:@[exportURL] applicationActivities:nil];
    UIPopoverPresentationController *popover = activityController.popoverPresentationController;
    if (popover) {
        popover.sourceView = controller.view;
        popover.sourceRect = CGRectMake(CGRectGetMidX(controller.view.bounds),
                                        CGRectGetMidY(controller.view.bounds), 1.0, 1.0);
    }
    [controller presentViewController:activityController animated:YES completion:nil];
}

static NSURL *LGRawLogExportURL(void) {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSArray<NSString *> *candidates = @[
        @"/var/mobile/Library/Accessibility/lg-backboardd.log",
        @"/var/mobile/Library/Accessibility/lg-springboard.log",
        @"/var/mobile/Library/Accessibility/liquidglass.log",
        [NSTemporaryDirectory() stringByAppendingPathComponent:@"lg-springboard.log"],
        @"/tmp/lg-springboard.log",
        @"/tmp/liquidglass.log",
    ];
    for (NSString *path in candidates) {
        if (![manager isReadableFileAtPath:path]) continue;
        NSNumber *size = [manager attributesOfItemAtPath:path error:nil][NSFileSize];
        if (size.unsignedLongLongValue == 0) continue;

        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.dateFormat = @"yyyyMMdd-HHmmss";
        NSString *name = [NSString stringWithFormat:@"LiquidAss-liquidglass-%@.log",
                                                    [formatter stringFromDate:NSDate.date]];
        NSString *destination =
            [NSTemporaryDirectory() stringByAppendingPathComponent:name];
        [manager removeItemAtPath:destination error:nil];
        if ([manager copyItemAtPath:path toPath:destination error:nil])
            return [NSURL fileURLWithPath:destination];
        return [NSURL fileURLWithPath:path];
    }
    return nil;
}

void LGPresentDiagnosticsExport(UIViewController *controller) {
    NSString *directory = @"/var/mobile/Documents";
    NSFileManager *manager = NSFileManager.defaultManager;
    NSString *newestPath = nil;
    NSDate *newestDate = nil;
    for (NSString *name in [manager contentsOfDirectoryAtPath:directory error:nil]) {
        if (![name hasPrefix:@"LiquidAss-Diagnostics-"] ||
            ![name.pathExtension.lowercaseString isEqualToString:@"zip"]) continue;
        NSString *path = [directory stringByAppendingPathComponent:name];
        NSDate *date = [manager attributesOfItemAtPath:path error:nil][NSFileModificationDate];
        if (!newestDate || [date compare:newestDate] == NSOrderedDescending) {
            newestDate = date;
            newestPath = path;
        }
    }
    NSURL *archiveURL = newestPath.length ? [NSURL fileURLWithPath:newestPath] : nil;
    NSURL *rawLogURL = LGRawLogExportURL();

    NSURL *exportURL = (!LGBackboardSafeModeActive() && rawLogURL)
        ? rawLogURL : archiveURL;
    if (!exportURL) exportURL = rawLogURL;
    if (!exportURL) {
        LGPresentInfoSheet(controller,
                           LGLocalized(@"prefs.misc.export_logs.title"),
                           LGLocalized(@"prefs.export_logs.none"));
        return;
    }

    UIActivityViewController *activityController = [[UIActivityViewController alloc]
        initWithActivityItems:@[exportURL]
        applicationActivities:nil];
    UIPopoverPresentationController *popover = activityController.popoverPresentationController;
    if (popover) {
        popover.sourceView = controller.view;
        popover.sourceRect = CGRectMake(CGRectGetMidX(controller.view.bounds),
                                        CGRectGetMidY(controller.view.bounds), 1.0, 1.0);
    }
    [controller presentViewController:activityController animated:YES completion:nil];
}

BOOL LGImportPreferencesFromURL(UIViewController *controller, NSURL *url) {
    if (!url) return NO;

    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSError *readError = nil;
    NSString *jsonString = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&readError];
    if (scoped) [url stopAccessingSecurityScopedResource];

    if (!jsonString.length) {
        LGPresentInfoSheet(controller,
                           LGLocalized(@"prefs.misc.import_prefs.title"),
                           readError.localizedDescription ?: LGLocalized(@"prefs.import_prefs.error_read"));
        return NO;
    }

    NSError *importError = nil;
    if (!LGImportPreferencesJSONString(jsonString, &importError)) {
        LGPresentInfoSheet(controller,
                           LGLocalized(@"prefs.misc.import_prefs.title"),
                           importError.localizedDescription ?: LGLocalized(@"prefs.import_prefs.error_invalid"));
        return NO;
    }
    return YES;
}
