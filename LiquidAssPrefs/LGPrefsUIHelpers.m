#import "LGPrefs.h"
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"
#import <notify.h>
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
static void *kLGSliderAnimatorKey = &kLGSliderAnimatorKey;
@interface LGSliderResetAnimator : NSObject
@property(nonatomic, weak) UISlider *slider;
@property(nonatomic, weak) UILabel *valueLabel;
@property(nonatomic, strong) CADisplayLink *displayLink;
@property(nonatomic, assign) CFTimeInterval startTime;
@property(nonatomic, assign) CGFloat startValue;
@property(nonatomic, assign) CGFloat targetValue;
@property(nonatomic, assign) NSInteger decimals;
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
    self.valueLabel.text = LGFormatSliderValue(value, self.decimals);
    if (t >= 1.0) {
        [self.displayLink invalidate];
        self.displayLink = nil;
        objc_setAssociatedObject(self.slider, kLGSliderAnimatorKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }
}
@end

#pragma mark - view building

UILabel *LGMakeLabel(NSString *text, CGFloat size, UIFontWeight weight, UIColor *color, NSInteger lines) {
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.numberOfLines = lines;
    return label;
}
UIStackView *LGMakeStack(UILayoutConstraintAxis axis, CGFloat spacing, NSArray<UIView *> *views) {
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:views];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = axis;
    stack.spacing = spacing;
    return stack;
}
UIImageView *LGMakeSymbol(NSString *name, UIImageSymbolConfiguration *configuration, UIColor *color) {
    UIImageView *view = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:name withConfiguration:configuration]];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    view.tintColor = color;
    view.contentMode = UIViewContentModeScaleAspectFit;
    return view;
}
void LGSize(UIView *view, CGFloat width, CGFloat height) {
    [view.widthAnchor constraintEqualToConstant:width].active = YES;
    [view.heightAnchor constraintEqualToConstant:height].active = YES;
}
void LGPin(UIView *view, UIView *container, CGFloat top, CGFloat side, CGFloat bottom) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.topAnchor constraintEqualToAnchor:container.topAnchor constant:top],
        [view.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:side],
        [view.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-side],
        [view.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-bottom],
    ]];
}
UIView *LGMakeControlBody(NSArray<UIView *> *views) {
    UIView *body = [UIView new];
    LGPin(LGMakeStack(UILayoutConstraintAxisVertical, 9.0, views), body, 13.0, 14.0, 13.0);
    return body;
}
UILabel *LGMakeControlSubtitle(NSString *text) {
    return LGMakeLabel(text, 13.0, UIFontWeightRegular, UIColor.secondaryLabelColor, 0);
}
// first accessory goes on the outside
UIView *LGMakeControlHeader(NSString *title, NSArray<UIView *> *accessories, CGFloat spacing) {
    UIView *row = [UIView new];
    UILabel *label = LGMakeLabel(title, 17.0, UIFontWeightSemibold, UIColor.labelColor, 1);
    [row addSubview:label];
    [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor].active = YES;
    [label.topAnchor constraintEqualToAnchor:row.topAnchor].active = YES;
    [label.bottomAnchor constraintEqualToAnchor:row.bottomAnchor].active = YES;
    NSLayoutXAxisAnchor *edge = row.trailingAnchor;
    CGFloat gap = 0.0;
    for (UIView *accessory in accessories) {
        [row addSubview:accessory];
        accessory.translatesAutoresizingMaskIntoConstraints = NO;
        [accessory.centerYAnchor constraintEqualToAnchor:label.centerYAnchor].active = YES;
        [accessory.trailingAnchor constraintEqualToAnchor:edge constant:-gap].active = YES;
        edge = accessory.leadingAnchor;
        gap = spacing;
    }
    [label.trailingAnchor constraintLessThanOrEqualToAnchor:edge constant:-gap].active = YES;
    return row;
}
static UIColor *LGOverlayColor(CGFloat white, CGFloat alpha, CGFloat darkAlpha) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return LGTraitsAreDark(traits) ? [UIColor colorWithWhite:1.0 alpha:darkAlpha] : [UIColor colorWithWhite:white alpha:alpha];
    }];
}
static UIButton *LGMakeFilledButton(NSString *titleKey, UIColor *titleColor, UIColor *background, CGFloat fontSize, CGFloat radius) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setTitle:LGLocalized(titleKey) forState:UIControlStateNormal];
    [button setTitleColor:titleColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:fontSize weight:UIFontWeightSemibold];
    button.backgroundColor = background;
    button.layer.cornerRadius = radius;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    button.layer.masksToBounds = YES;
    return button;
}
void LGApplyNavigationBarAppearance(UINavigationItem *navigationItem) {
    UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
    [appearance configureWithTransparentBackground];
    appearance.backgroundColor = UIColor.clearColor;
    appearance.shadowColor = UIColor.clearColor;
    navigationItem.standardAppearance = appearance;
    navigationItem.scrollEdgeAppearance = appearance;
    navigationItem.compactAppearance = appearance;
    if (@available(iOS 15.0, *)) { navigationItem.compactScrollEdgeAppearance = appearance; }
}
void LGInstallScrollableStack(UIViewController *controller, CGFloat topInset, CGFloat stackSpacing, UIScrollView *__strong *scrollViewOut, UIStackView *__strong *stackViewOut) {
    UIScrollView *scrollView = [[UIScrollView alloc] initWithFrame:controller.view.bounds];
    scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [controller.view addSubview:scrollView];
    UIStackView *stackView = LGMakeStack(UILayoutConstraintAxisVertical, stackSpacing, @[]);
    [scrollView addSubview:stackView];
    [NSLayoutConstraint activateConstraints:@[
        [stackView.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor constant:topInset],
        [stackView.leadingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.leadingAnchor constant:16.0],
        [stackView.trailingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.trailingAnchor constant:-16.0],
        [stackView.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor constant:-112.0],
    ]];
    *scrollViewOut = scrollView;
    *stackViewOut = stackView;
}

#pragma mark - apply bar

@implementation LGApplyBar {
    LGLiveBackdropView *_glass;
    UILabel *_title, *_subtitle;
    UIStackView *_buttons, *_savingStack;
    UIActivityIndicatorView *_spinner;
}
+ (instancetype)installInController:(UIViewController *)controller {
    LGApplyBar *bar = [[self alloc] initWithTarget:controller];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    [controller.view addSubview:bar];
    UILayoutGuide *guide = controller.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [bar.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor constant:16.0],
        [bar.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor constant:-16.0],
        [bar.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor constant:-12.0],
    ]];
    return bar;
}
- (instancetype)initWithTarget:(id)target {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.layer.cornerRadius = 26.0;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.masksToBounds = YES;
    self.alpha = 0.0;
    self.hidden = YES;
    self.transform = CGAffineTransformMakeTranslation(0.0, 10.0);
    _glass = [[LGLiveBackdropView alloc] initWithFrame:CGRectZero groupName:nil filterType:LGFilterTypeForHostPrefix(@"PrefsButton")];
    _glass.userInteractionEnabled = NO;
    _glass.layer.cornerRadius = 26.0;
    LGPin(_glass, self, 0.0, 0.0, 0.0);
    UIView *tint = [UIView new];
    tint.userInteractionEnabled = NO;
    tint.backgroundColor = LGOverlayColor(0.0, 0.01, 0.04);
    LGPin(tint, self, 0.0, 0.0, 0.0);

    _title = LGMakeLabel(LGLocalized(@"prefs.apply_bar.title"), 16.0, UIFontWeightSemibold, UIColor.labelColor, 1);
    _subtitle = LGMakeLabel(LGLocalized(@"prefs.apply_bar.subtitle"), 13.0, UIFontWeightRegular, UIColor.secondaryLabelColor, 2);
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.color = UIColor.labelColor;
    _savingStack = LGMakeStack(UILayoutConstraintAxisHorizontal, 8.0, @[
        _spinner, LGMakeLabel(LGLocalized(@"prefs.apply_bar.saving"), 15.0, UIFontWeightSemibold, UIColor.labelColor, 1) ]);
    _savingStack.alignment = UIStackViewAlignmentCenter;
    _savingStack.hidden = YES;
    _savingStack.alpha = 0.0;
    UIButton *yes = LGMakeFilledButton(@"prefs.button.yes", UIColor.whiteColor, UIColor.systemBlueColor, 15.0, 14.0);
    [yes addTarget:target action:@selector(handleApplyPressed) forControlEvents:UIControlEventTouchUpInside];
    UIButton *no = LGMakeFilledButton(@"prefs.button.no", UIColor.secondaryLabelColor, LGOverlayColor(0.0, 0.06, 0.10), 15.0, 14.0);
    [no addTarget:target action:@selector(handleDiscardPressed) forControlEvents:UIControlEventTouchUpInside];
    _buttons = LGMakeStack(UILayoutConstraintAxisVertical, 7.0, @[ yes, no ]);
    for (UIView *view in @[ _title, _subtitle, _buttons, _savingStack ]) [self addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [_title.topAnchor constraintEqualToAnchor:self.topAnchor constant:18.0],
        [_title.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16.0],
        [_title.trailingAnchor constraintLessThanOrEqualToAnchor:_buttons.leadingAnchor constant:-12.0],
        [_subtitle.topAnchor constraintEqualToAnchor:_title.bottomAnchor constant:4.0],
        [_subtitle.leadingAnchor constraintEqualToAnchor:_title.leadingAnchor],
        [_subtitle.trailingAnchor constraintLessThanOrEqualToAnchor:_buttons.leadingAnchor constant:-12.0],
        [_subtitle.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-18.0],
        [_buttons.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_buttons.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16.0],
        [_buttons.widthAnchor constraintEqualToConstant:76.0],
        [yes.widthAnchor constraintEqualToConstant:68.0],
        [yes.heightAnchor constraintEqualToConstant:28.0],
        [no.widthAnchor constraintEqualToConstant:68.0],
        [no.heightAnchor constraintEqualToConstant:28.0],
        [_savingStack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_savingStack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    [self refreshGlass];
    return self;
}
- (void)refreshGlass {
    [_glass applyFilters];
}
- (void)scheduleGlassRefresh {
    [self refreshGlass];
    for (NSNumber *delay in @[ @0.0, @0.05, @0.18, @0.35 ])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self refreshGlass]; });
}
- (void)setSaving:(BOOL)saving animated:(BOOL)animated {
    if (_saving == saving) return;
    _saving = saving;
    LGLog(@"[prefs-apply-ui] saving=%d", saving);
    if (saving) {
        [_spinner startAnimating];
        _savingStack.alpha = 0.0;
    } else {
        [_spinner stopAnimating];
    }
    _savingStack.hidden = NO;
    _buttons.userInteractionEnabled = NO;
    void (^changes)(void) = ^{
        for (UIView *view in @[ self->_title, self->_subtitle, self->_buttons ]) view.alpha = saving ? 0.0 : 1.0;
        self->_savingStack.alpha = saving ? 1.0 : 0.0;
    };
    void (^completion)(BOOL) = ^(__unused BOOL finished) {
        if (self.saving) return;
        self->_savingStack.hidden = YES;
        self->_buttons.userInteractionEnabled = YES;
    };
    if (animated) {
        [UIView animateWithDuration:saving ? 0.2 : 0.18 animations:changes completion:completion];
    } else {
        changes();
        completion(YES);
    }
}
- (void)setVisible:(BOOL)visible animated:(BOOL)animated {
    UIView *host = self.superview;
    [self refreshGlass];
    if (_saving) {
        if (!visible) return [self scheduleGlassRefresh];
        [self setSaving:NO animated:YES];
    }
    BOOL changed = visible == self.hidden || self.alpha != (visible ? 1.0 : 0.0);
    if (changed && visible) self.hidden = NO;
    void (^changes)(void) = ^{
        if (changed) {
            self.alpha = visible ? 1.0 : 0.0;
            self.transform = visible ? CGAffineTransformIdentity : CGAffineTransformMakeTranslation(0.0, 10.0);
        }
        [host layoutIfNeeded];
    };
    void (^completion)(BOOL) = ^(BOOL finished) {
        if (visible) [self refreshGlass];
        else if (finished && self.alpha == 0.0) self.hidden = YES;
    };
    if (animated) {
        [UIView animateWithDuration:changed && !visible ? 0.18 : 0.22 animations:changes completion:completion];
    } else {
        changes();
        completion(YES);
    }
    if (visible) [self scheduleGlassRefresh];
}
@end

UIView *LGMakeSectionHeader(NSString *title, NSString *subtitle) {
    UIView *section = [UIView new];
    UIStackView *stack = LGMakeStack(UILayoutConstraintAxisVertical, 3.0, @[]);
    if (title.length) [stack addArrangedSubview:LGMakeLabel(title, 22.0, UIFontWeightBold, UIColor.labelColor, 1)];
    if (subtitle.length) [stack addArrangedSubview:LGMakeLabel(subtitle, 13.0, UIFontWeightMedium, UIColor.secondaryLabelColor, 0)];
    LGPin(stack, section, 4.0, 2.0, 1.0);
    return section;
}
UIView *LGMakeGroupedCard(UIStackView *stack) {
    UIView *card = [UIView new];
    card.backgroundColor = LGSubpageCardBackgroundColor();
    card.layer.cornerRadius = 23.25;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.masksToBounds = YES;
    LGPin(stack, card, 0.0, 0.0, 0.0);
    return card;
}
static UIView *LGMakeCardDividerRow(CGFloat leadingInset) {
    UIView *row = [UIView new];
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
    UIStackView *stack = LGMakeStack(UILayoutConstraintAxisVertical, 0.0, @[]);
    for (UIView *row in rows) {
        if (row != rows.firstObject) [stack addArrangedSubview:LGMakeCardDividerRow(14.0)];
        [stack addArrangedSubview:row];
    }
    return LGMakeGroupedCard(stack);
}
static NSNumber *LGParseLocalizedDecimalString(NSString *rawText) {
    NSString *trimmed = [rawText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmed.length) return nil;
    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    NSNumber *parsedNumber = [formatter numberFromString:trimmed];
    if (parsedNumber) return parsedNumber;
    NSString *normalized = [trimmed stringByReplacingOccurrencesOfString:@"," withString:@"."];
    return @([normalized doubleValue]);
}
void LGPresentSliderValuePrompt(UIViewController *controller, UILabel *valueLabel, UISlider *slider, NSDictionary *item) {
    if (!slider || ![item[@"key"] length]) return;
    NSInteger decimals = [item[@"decimals"] integerValue];
    NSString *(^format)(CGFloat) = ^(CGFloat value) { return LGFormatSliderValue(value, decimals); };
    NSString *message = [NSString stringWithFormat:LGLocalized(@"prefs.value_prompt.message"), format([item[@"min"] doubleValue]), format([item[@"max"] doubleValue])];
    LGPresentTextInputSheet(controller, [item[@"title"] length] ? item[@"title"] : LGLocalized(@"prefs.value_prompt.title"), message, format(slider.value), format(slider.value), UIKeyboardTypeDecimalPad, NO, ^(NSString *text) {
        NSNumber *parsed = LGParseLocalizedDecimalString(text);
        if (!parsed) return;
        // slider clamps, the label and saved value dont
        slider.value = parsed.doubleValue;
        valueLabel.text = format(parsed.doubleValue);
        LGWritePreferenceObject(item[@"key"], @(parsed.doubleValue));
    });
}
void LGAnimateSliderToDefault(UISlider *slider, CGFloat targetValue, UILabel *valueLabel, NSInteger decimals) {
    LGSliderResetAnimator *existing = objc_getAssociatedObject(slider, kLGSliderAnimatorKey);
    [existing.displayLink invalidate];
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
    UIView *container = [UIView new];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    LGSize(container, 20.0, 20.0);
    BOOL stacked = [symbolName isEqualToString:@"lg.lockscreen.stacked"];
    UIImageView *glyph = LGMakeSymbol(stacked ? @"iphone" : symbolName, [UIImageSymbolConfiguration configurationWithPointSize:stacked ? 17.0 : 16.0 weight:UIImageSymbolWeightSemibold], tintColor);
    [container addSubview:glyph];
    [glyph.centerXAnchor constraintEqualToAnchor:container.centerXAnchor constant:stacked ? -1.0 : 0.0].active = YES;
    [glyph.centerYAnchor constraintEqualToAnchor:container.centerYAnchor].active = YES;
    if (!stacked) return container;

    LGSize(glyph, 15.0, 15.0);
    UIView *badge = [UIView new];
    badge.translatesAutoresizingMaskIntoConstraints = NO;
    badge.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    badge.layer.cornerRadius = 7.0;
    badge.layer.cornerCurve = kCACornerCurveContinuous;
    LGSize(badge, 14.0, 14.0);
    UIImageView *lock = LGMakeSymbol(@"lock.fill", [UIImageSymbolConfiguration configurationWithPointSize:8.0 weight:UIImageSymbolWeightBold], tintColor);
    [container addSubview:badge];
    [badge addSubview:lock];
    [NSLayoutConstraint activateConstraints:@[
        [badge.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [badge.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
        [lock.centerXAnchor constraintEqualToAnchor:badge.centerXAnchor],
        [lock.centerYAnchor constraintEqualToAnchor:badge.centerYAnchor],
    ]];
    return container;
}
UIColor *LGSubpageCardBackgroundColor(void) {
    return LGOverlayColor(1.0, 0.76, 0.07);
}
UIView *LGMakeSectionDivider(void) {
    UIView *divider = [UIView new];
    divider.translatesAutoresizingMaskIntoConstraints = NO;
    divider.backgroundColor = LGOverlayColor(0.0, 0.08, 0.08);
    divider.layer.cornerRadius = 0.5;
    [divider.heightAnchor constraintEqualToConstant:1.0].active = YES;
    return divider;
}
NSArray<UIBarButtonItem *> *LGMakeMenuItems(id target) {
    UIBarButtonItem *respring = [[UIBarButtonItem alloc] initWithTitle:LGLocalized(@"prefs.button.respring") style:UIBarButtonItemStylePlain
                                                                target:target action:@selector(handleRespringPressed)];
    UIBarButtonItem *reset = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.counterclockwise"] style:UIBarButtonItemStylePlain
                                                             target:target action:@selector(handleResetPressed)];
    reset.accessibilityLabel = LGLocalized(@"prefs.button.reset");
    return @[ respring, reset ];
}
void LGPresentConfirmation(UIViewController *controller, NSString *title, NSString *message, NSString *cancelTitle, NSString *confirmTitle, BOOL destructive, void (^confirmBlock)(void)) {
    if (!controller.view.window) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:cancelTitle style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:confirmTitle
                                              style:destructive ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) { confirmBlock(); }]];
    [controller presentViewController:alert animated:YES completion:nil];
}
void LGPresentResetConfirmation(UIViewController *controller, NSString *body, void (^reset)(void)) {
    LGPresentConfirmation(controller, LGLocalized(@"prefs.reset_confirm.title"), body, LGLocalized(@"prefs.button.cancel"), LGLocalized(@"prefs.button.reset"), YES, reset);
}
void LGPresentRespringConfirmation(UIViewController *controller) {
    LGPresentConfirmation(controller, LGLocalized(@"prefs.respring_confirm.title"), LGLocalized(@"prefs.respring_confirm.body"), LGLocalized(@"prefs.button.later"), LGLocalized(@"prefs.button.respring"), NO, ^{
        LGLog(@"[prefs-respring] user confirmed; posting %s", LGPrefsRespringNotificationCString);
        notify_post(LGPrefsRespringNotificationCString);
    });
}
void LGPresentReopenSettingsConfirmation(UIViewController *controller) {
    LGPresentConfirmation(controller, LGLocalized(@"prefs.reopen_settings.title"), LGLocalized(@"prefs.reopen_settings.body"), LGLocalized(@"prefs.button.later"), LGLocalized(@"prefs.button.reopen_settings"), NO, ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            LGForceSynchronizePreferencesWithCompletion(^(NSError *error) {
                if (error)
                    LGPresentInfoSheet(controller, LGLocalized(@"prefs.save.error.title"), error.localizedDescription);
                else
                    exit(0);
            });
        });
    });
}
void LGPresentInfoSheet(UIViewController *controller, NSString *title, NSString *message) {
    if (!controller.view.window) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:(title.length ? title : LGLocalized(@"prefs.info.title")) message:(message.length ? message : @"")preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:LGLocalized(@"prefs.button.ok") style:UIAlertActionStyleDefault handler:nil]];
    [controller presentViewController:alert animated:YES completion:nil];
}
static void LGAnimateOverlayForKeyboard(UIView *overlay, UIView *panel, NSLayoutConstraint *centerY, NSNotification *note) {
    if (!overlay) return;
    CGFloat overlap = 0.0;
    if (![note.name isEqualToString:UIKeyboardWillHideNotification]) {
        [overlay layoutIfNeeded];
        CGRect keyboard = [overlay convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
        overlap = CGRectGetMaxY(panel.frame) - CGRectGetMinY(keyboard) + 18.0;
    }
    centerY.constant = overlap > 0.0 ? -(overlap + 8.0) : 0.0;
    [UIView animateWithDuration:[note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue] delay:0.0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{ [overlay layoutIfNeeded]; } completion:nil];
}
// dimmed card with cancel/apply
static void LGPresentInputSheet(UIViewController *controller, NSString *title, NSString *message, UIView *container, CGFloat height, UIView<UITextInputTraits> *input, void (^textChanged)(void), void (^applyBlock)(NSString *text)) {
    static const NSInteger kTag = 0x1AD6;
    [[controller.view viewWithTag:kTag] removeFromSuperview];
    input.backgroundColor = UIColor.clearColor;
    input.autocorrectionType = UITextAutocorrectionTypeNo;
    input.autocapitalizationType = UITextAutocapitalizationTypeNone;
    input.smartDashesType = UITextSmartDashesTypeNo;
    input.smartQuotesType = UITextSmartQuotesTypeNo;
    input.smartInsertDeleteType = UITextSmartInsertDeleteTypeNo;
    input.spellCheckingType = UITextSpellCheckingTypeNo;
    container.translatesAutoresizingMaskIntoConstraints = NO;
    container.backgroundColor = UIColor.tertiarySystemFillColor;
    container.layer.cornerCurve = kCACornerCurveContinuous;
    container.layer.masksToBounds = YES;

    UIView *overlay = [[UIView alloc] initWithFrame:controller.view.bounds];
    overlay.tag = kTag;
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    overlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.24];
    overlay.alpha = 0.0;
    // sibling of the card so tapping the card doesnt close it
    UIControl *backdrop = [[UIControl alloc] initWithFrame:overlay.bounds];
    backdrop.autoresizingMask = overlay.autoresizingMask;
    [overlay addSubview:backdrop];
    UIVisualEffectView *panel = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    panel.layer.cornerRadius = 32.0;
    panel.layer.cornerCurve = kCACornerCurveContinuous;
    panel.layer.masksToBounds = YES;
    panel.transform = CGAffineTransformMakeScale(0.96, 0.96);
    [overlay addSubview:panel];
    UILabel *titleLabel = LGMakeLabel(title, 24.0, UIFontWeightBold, UIColor.labelColor, 0);
    UILabel *bodyLabel = LGMakeLabel(message, 15.0, UIFontWeightMedium, UIColor.secondaryLabelColor, 0);
    UIButton *cancel = LGMakeFilledButton(@"prefs.button.cancel", UIColor.secondaryLabelColor, UIColor.tertiarySystemFillColor, 17.0, 23.0);
    UIButton *apply = LGMakeFilledButton(@"prefs.button.apply", UIColor.whiteColor, UIColor.systemBlueColor, 17.0, 23.0);
    UIStackView *buttons = LGMakeStack(UILayoutConstraintAxisHorizontal, 12.0, @[ cancel, apply ]);
    buttons.distribution = UIStackViewDistributionFillEqually;
    UIView *content = panel.contentView;
    for (UIView *view in @[ titleLabel, bodyLabel, container, buttons ]) [content addSubview:view];
    NSLayoutConstraint *centerY = [panel.centerYAnchor constraintEqualToAnchor:overlay.centerYAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [panel.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
        centerY,
        [panel.leadingAnchor constraintGreaterThanOrEqualToAnchor:overlay.leadingAnchor constant:20.0],
        [panel.trailingAnchor constraintLessThanOrEqualToAnchor:overlay.trailingAnchor constant:-20.0],
        [panel.widthAnchor constraintEqualToConstant:320.0],
        [titleLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:22.0],
        [titleLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:18.0],
        [titleLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-18.0],
        [bodyLabel.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:10.0],
        [bodyLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:18.0],
        [bodyLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-18.0],
        [container.topAnchor constraintEqualToAnchor:bodyLabel.bottomAnchor constant:16.0],
        [container.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16.0],
        [container.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16.0],
        [container.heightAnchor constraintEqualToConstant:height],
        [buttons.topAnchor constraintEqualToAnchor:container.bottomAnchor constant:20.0],
        [buttons.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16.0],
        [buttons.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16.0],
        [buttons.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-16.0],
        [cancel.heightAnchor constraintEqualToConstant:46.0],
        [apply.heightAnchor constraintEqualToConstant:46.0],
    ]];

    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    NSMutableArray *observers = [NSMutableArray array];
    __weak UIView *weakOverlay = overlay;
    __weak UIView *weakPanel = panel;
    __weak UIView *weakInput = input;
    for (NSNotificationName name in @[ UIKeyboardWillChangeFrameNotification, UIKeyboardWillHideNotification ])
        [observers addObject:[center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            LGAnimateOverlayForKeyboard(weakOverlay, weakPanel, centerY, note);
        }]];
    if (textChanged)
        [observers addObject:[center addObserverForName:UITextViewTextDidChangeNotification object:input queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) { textChanged(); }]];
    void (^close)(BOOL) = ^(BOOL applying) {
        UIView *sheet = weakOverlay, *card = weakPanel;
        [weakInput resignFirstResponder];
        for (id observer in observers) [center removeObserver:observer];
        [observers removeAllObjects];
        if (applying) applyBlock([(id)weakInput text] ?: @"");
        [UIView animateWithDuration:0.22 animations:^{
            sheet.alpha = 0.0;
            card.transform = CGAffineTransformMakeScale(0.96, 0.96);
        } completion:^(__unused BOOL finished) { [sheet removeFromSuperview]; }];
    };
    LGAddControlHandler(backdrop, UIControlEventTouchUpInside, ^(__unused UIControl *sender) { close(NO); });
    LGAddControlHandler(cancel, UIControlEventTouchUpInside, ^(__unused UIControl *sender) { close(NO); });
    LGAddControlHandler(apply, UIControlEventTouchUpInside, ^(__unused UIControl *sender) { close(YES); });
    [controller.view addSubview:overlay];
    [UIView animateWithDuration:0.22 animations:^{
        overlay.alpha = 1.0;
        panel.transform = CGAffineTransformIdentity;
    } completion:^(__unused BOOL finished) { [input becomeFirstResponder]; }];
}
void LGPresentTextInputSheet(UIViewController *controller, NSString *title, NSString *message, NSString *initialText, NSString *placeholder, UIKeyboardType keyboardType, BOOL monospaced, void (^applyBlock)(NSString *text)) {
    if (!controller.view.window) return;
    UITextField *field = [UITextField new];
    field.font = monospaced ? [UIFont monospacedSystemFontOfSize:15.0 weight:UIFontWeightMedium] : [UIFont systemFontOfSize:17.0 weight:UIFontWeightMedium];
    field.textColor = UIColor.labelColor;
    field.text = initialText;
    field.placeholder = placeholder;
    field.clearButtonMode = UITextFieldViewModeWhileEditing;
    field.keyboardType = keyboardType;
    UIView *container = [UIView new];
    container.layer.cornerRadius = 18.0;
    LGPin(field, container, 0.0, 14.0, 0.0);
    LGPresentInputSheet(controller, title, message, container, 48.0, field, nil, applyBlock);
}
static void LGPresentMultilineTextInputSheet(UIViewController *controller, NSString *title, NSString *message, NSString *initialText, NSString *placeholder, void (^applyBlock)(NSString *text)) {
    if (!controller.view.window) return;
    UITextView *textView = [UITextView new];
    textView.font = [UIFont monospacedSystemFontOfSize:13.0 weight:UIFontWeightMedium];
    textView.textColor = UIColor.labelColor;
    textView.textContainerInset = UIEdgeInsetsMake(12.0, 10.0, 12.0, 10.0);
    textView.keyboardType = UIKeyboardTypeASCIICapable;
    textView.text = initialText;
    UILabel *placeholderLabel = LGMakeLabel(placeholder, 13.0, UIFontWeightMedium, UIColor.tertiaryLabelColor, 0);
    placeholderLabel.font = textView.font;
    placeholderLabel.hidden = textView.text.length > 0;
    UIView *container = [UIView new];
    container.layer.cornerRadius = 20.0;
    LGPin(textView, container, 0.0, 0.0, 0.0);
    [container addSubview:placeholderLabel];
    [NSLayoutConstraint activateConstraints:@[
        [placeholderLabel.topAnchor constraintEqualToAnchor:container.topAnchor constant:12.0],
        [placeholderLabel.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:14.0],
        [placeholderLabel.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-14.0],
    ]];
    __weak UITextView *weakTextView = textView;
    LGPresentInputSheet(controller, title, message, container, 158.0, textView, ^{
        placeholderLabel.hidden = weakTextView.text.length > 0;
    }, applyBlock);
}
NSString *LGRGBAHexFromColor(UIColor *color) {
    CGFloat red = 1.0, green = 1.0, blue = 1.0, alpha = 0.0;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha]) return @"#FFFFFF00";
    return [NSString stringWithFormat:@"#%02X%02X%02X%02X", (int)lrint(red * 255.0), (int)lrint(green * 255.0), (int)lrint(blue * 255.0), (int)lrint(alpha * 255.0)];
}
static NSString *LGAboutChangelogMarkdownText(NSBundle *bundle, NSString *version) {
    NSString *path = version.length ? [bundle pathForResource:version ofType:@"md" inDirectory:@"changelogs"] : nil;
    return path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] : nil;
}
static UIView *LGMakeAboutMarkdownLine(NSString *line) {
    NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) {
        UIView *spacer = [UIView new];
        [spacer.heightAnchor constraintEqualToConstant:4.0].active = YES;
        return spacer;
    }
    NSUInteger heading = 0;
    while (heading < trimmed.length && [trimmed characterAtIndex:heading] == '#') heading++;
    if (heading > 0 && heading < trimmed.length && [trimmed characterAtIndex:heading] == ' ')
        return LGMakeLabel([[trimmed substringFromIndex:heading + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet],
                           heading == 1 ? 20.0 : 17.0, UIFontWeightBold, UIColor.labelColor, 0);
    if (![trimmed hasPrefix:@"- "] && ![trimmed hasPrefix:@"* "])
        return LGMakeLabel(trimmed, 15.0, UIFontWeightRegular, UIColor.labelColor, 0);
    UIView *row = [UIView new];
    UILabel *bullet = LGMakeLabel(@"•", 15.0, UIFontWeightSemibold, UIColor.secondaryLabelColor, 0);
    UILabel *label = LGMakeLabel([trimmed substringFromIndex:2], 15.0, UIFontWeightRegular, UIColor.labelColor, 0);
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
    return row;
}
UIButton *LGMakeRowButton(UIView *body) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    body.userInteractionEnabled = NO;
    LGPin(body, button, 0.0, 0.0, 0.0);
    return button;
}
static UIView *LGMakeDonationRow(UIViewController *controller, NSString *name, NSString *network, NSString *symbol, UIColor *color, NSString *address) {
    __weak UIViewController *weakController = controller;
    UIView *body = [UIView new];
    UIButton *button = LGMakeRowButton(body);
    LGAddControlHandler(button, UIControlEventTouchUpInside, ^(__unused UIControl *sender) {
        UIPasteboard.generalPasteboard.string = address;
        LGPresentInfoSheet(weakController, @"Copied", @"Wallet address copied to clipboard.");
    });
    UILabel *badge = LGMakeLabel(symbol, 13.0, UIFontWeightBold, UIColor.whiteColor, 1);
    badge.textAlignment = NSTextAlignmentCenter;
    badge.backgroundColor = color;
    badge.layer.cornerRadius = 14.0;
    badge.layer.cornerCurve = kCACornerCurveContinuous;
    badge.layer.masksToBounds = YES;
    LGSize(badge, 28.0, 28.0);
    UILabel *nameLabel = LGMakeLabel(name, 16.0, UIFontWeightSemibold, UIColor.labelColor, 0);
    UILabel *networkLabel = LGMakeLabel(network, 12.0, UIFontWeightMedium, UIColor.secondaryLabelColor, 0);
    UILabel *addressLabel = LGMakeLabel(address, 12.0, UIFontWeightRegular, UIColor.tertiaryLabelColor, 1);
    addressLabel.font = [UIFont monospacedSystemFontOfSize:12.0 weight:UIFontWeightRegular];
    addressLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    UIImageView *copyIcon = LGMakeSymbol(@"doc.on.doc", nil, UIColor.tertiaryLabelColor);
    LGSize(copyIcon, 18.0, 18.0);
    UIView *titleRow = [UIView new];
    [titleRow addSubview:nameLabel];
    [titleRow addSubview:networkLabel];
    UIStackView *textStack = LGMakeStack(UILayoutConstraintAxisVertical, 3.0, @[ titleRow, addressLabel ]);
    for (UIView *view in @[ badge, textStack, copyIcon ]) [body addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [badge.leadingAnchor constraintEqualToAnchor:body.leadingAnchor constant:14.0],
        [badge.centerYAnchor constraintEqualToAnchor:body.centerYAnchor],
        [copyIcon.trailingAnchor constraintEqualToAnchor:body.trailingAnchor constant:-14.0],
        [copyIcon.centerYAnchor constraintEqualToAnchor:body.centerYAnchor],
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
static UIView *LGMakeDonationCard(UIViewController *controller) {
    UIView *header = [UIView new];
    LGPin(LGMakeStack(UILayoutConstraintAxisVertical, 3.0, @[
        LGMakeLabel(@"Donate", 20.0, UIFontWeightBold, UIColor.labelColor, 0),
        LGMakeLabel(@"Crypto only for now. Tap a row to copy the address.", 13.0, UIFontWeightMedium, UIColor.secondaryLabelColor, 0),
    ]), header, 16.0, 16.0, 13.0);
    UIStackView *stack = LGMakeStack(UILayoutConstraintAxisVertical, 0.0, @[ header ]);
    NSArray<NSDictionary *> *methods = @[
        @{@"name" : @"BTC", @"network" : @"Bitcoin", @"symbol" : @"B", @"color" : UIColor.systemOrangeColor, @"address" : @"bc1qlv830emqsffqslns2e3kglkgcdnlag0nfnyj4k"},
        @{@"name" : @"ETH", @"network" : @"Ethereum", @"symbol" : @"E", @"color" : UIColor.systemIndigoColor, @"address" : @"0x6245EF47c749D1b5c2830b145cB943a8aD826bea"},
        @{@"name" : @"LTC", @"network" : @"Litecoin", @"symbol" : @"L", @"color" : UIColor.systemGrayColor, @"address" : @"ltc1q7j6vlgvymxdtwm46u0n22h7m4890cexfp22vfm"},
        @{@"name" : @"DOGE", @"network" : @"Dogecoin", @"symbol" : @"D", @"color" : UIColor.systemYellowColor, @"address" : @"D76nuR1HWSymSLhFYYhkfpc4JHg1HjvgWD"},
        @{@"name" : @"SOL", @"network" : @"Solana", @"symbol" : @"S", @"color" : UIColor.systemPurpleColor, @"address" : @"F1rH3PSMHFHXbGLGQiWXGLRaahfYoVULUwhsvrewM37W"},
        @{@"name" : @"TRX", @"network" : @"Tron", @"symbol" : @"T", @"color" : UIColor.systemRedColor, @"address" : @"TVuW2KcYBMcr2VAMhYVqYmoT15N3MbZ8eX"},
        @{@"name" : @"USDC", @"network" : @"Polygon", @"symbol" : @"U", @"color" : UIColor.systemBlueColor, @"address" : @"0x6245EF47c749D1b5c2830b145cB943a8aD826bea"},
        @{@"name" : @"USDT", @"network" : @"Tron TRC-20", @"symbol" : @"U", @"color" : UIColor.systemGreenColor, @"address" : @"TVuW2KcYBMcr2VAMhYVqYmoT15N3MbZ8eX"},
    ];
    for (NSDictionary *method in methods) {
        if (method != methods.firstObject) [stack addArrangedSubview:LGMakeCardDividerRow(54.0)];
        [stack addArrangedSubview:LGMakeDonationRow(controller, method[@"name"], method[@"network"], method[@"symbol"], method[@"color"], method[@"address"])];
    }
    return LGMakeGroupedCard(stack);
}
static UIButton *LGMakeCreditRow(NSString *name, NSString *githubUser, NSString *role) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.isAccessibilityElement = YES;
    button.accessibilityLabel = name;
    button.accessibilityValue = role;
    button.accessibilityTraits = UIAccessibilityTraitLink;
    NSURL *url = [NSURL URLWithString:[@"https://github.com/" stringByAppendingString:githubUser]];
    LGAddControlHandler(button, UIControlEventTouchUpInside, ^(__unused __kindof UIControl *control) {
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
    });

    UILabel *nameLabel = LGMakeLabel(name, 16.0, UIFontWeightSemibold, UIColor.labelColor, 0);
    nameLabel.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody] scaledFontForFont:nameLabel.font];
    nameLabel.adjustsFontForContentSizeCategory = YES;
    UIStackView *labels = LGMakeStack(UILayoutConstraintAxisVertical, 2.0, @[ nameLabel ]);
    if (role.length) {
        UILabel *roleLabel = LGMakeLabel(role, 13.0, UIFontWeightRegular, UIColor.secondaryLabelColor, 0);
        roleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        roleLabel.adjustsFontForContentSizeCategory = YES;
        [labels addArrangedSubview:roleLabel];
    }

    UIImageView *arrow = LGMakeSymbol(@"arrow.up.right", nil, UIColor.secondaryLabelColor);
    LGSize(arrow, 14.0, 14.0);
    UIStackView *row = LGMakeStack(UILayoutConstraintAxisHorizontal, 12.0, @[ labels, arrow ]);
    row.alignment = UIStackViewAlignmentCenter;
    row.layoutMarginsRelativeArrangement = YES;
    row.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(10.0, 16.0, 10.0, 16.0);
    row.userInteractionEnabled = NO;
    row.accessibilityElementsHidden = YES;
    LGPin(row, button, 0.0, 0.0, 0.0);
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44.0].active = YES;
    return button;
}

static UIView *LGMakeCreditsView(void) {
    NSArray<NSArray<NSString *> *> *contributors = @[
        @[ @"ngkhoi", @"ngkoi" ],
        @[ @"Feitan Eger", @"supremeinspirit" ],
        @[ @"dnullptr", @"dnullptr" ],
        @[ @"Nouvborne", @"nouvborne" ],
        @[ @"bluzetX", @"bluzetX" ],
        @[ @"brkr1", @"brkr1" ],
        @[ @"TrollStoreX", @"TrollStoreX" ],
        @[ @"andyajhs", @"andyajhs" ],
        @[ @"navfish", @"navfish" ],
        @[ @"AD-iOS", @"AD-iOS" ],
        @[ @"ExoCore-Kernel", @"ExoCore-Kernel" ],
        @[ @"OaksTheAwesome", @"OaksTheAwesome" ],
        @[ @"LF-Repo", @"LF-Repo" ],
        @[ @"xiangfeidexiaohuo", @"xiangfeidexiaohuo" ],
    ];
    NSMutableArray<UIView *> *rows = [NSMutableArray arrayWithCapacity:contributors.count];
    for (NSArray<NSString *> *person in contributors) [rows addObject:LGMakeCreditRow(person[0], person[1], nil)];

    UIView *author = LGMakeGroupedPanel(@[ LGMakeCreditRow(@"dylv", @"winaviation", LGLocalized(@"prefs.about.credits.author")) ]);
    UIStackView *stack = LGMakeStack(UILayoutConstraintAxisVertical, 6.0, @[
        LGMakeSectionHeader(LGLocalized(@"prefs.about.credits.title"), nil),
        author,
        LGMakeSectionHeader(nil, LGLocalized(@"prefs.about.credits.contributors")),
        LGMakeGroupedPanel(rows),
    ]);
    [stack setCustomSpacing:12.0 afterView:author];
    return stack;
}

UIView *LGMakeAboutContentView(UIViewController *controller, NSBundle *bundle, NSString *packageVersion) {
    UIImage *icon = [UIImage imageNamed:@"original" inBundle:bundle compatibleWithTraitCollection:nil] ?:
        [UIImage imageNamed:@"icon" inBundle:bundle compatibleWithTraitCollection:nil];
    UIImageView *iconView = [[UIImageView alloc] initWithImage:icon];
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    iconView.layer.cornerRadius = 19.0;
    iconView.layer.cornerCurve = kCACornerCurveContinuous;
    iconView.layer.masksToBounds = YES;
    LGSize(iconView, 82.0, 82.0);
    UILabel *nameLabel = LGMakeLabel(LGLocalized(@"prefs.app_name"), 28.0, UIFontWeightBold, UIColor.labelColor, 0);
    UILabel *subtitleLabel = LGMakeLabel(LGLocalized(@"prefs.hero.subtitle"), 15.0, UIFontWeightMedium, UIColor.secondaryLabelColor, 0);
    nameLabel.textAlignment = subtitleLabel.textAlignment = NSTextAlignmentCenter;

    UIStackView *changelog = LGMakeStack(UILayoutConstraintAxisVertical, 7.0, @[]);
    NSString *markdown = LGAboutChangelogMarkdownText(bundle, packageVersion);
    for (NSString *line in [markdown componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet])
        [changelog addArrangedSubview:LGMakeAboutMarkdownLine(line)];
    if (!markdown.length)
        [changelog addArrangedSubview:LGMakeLabel([NSString stringWithFormat:@"No changelog found for %@.", packageVersion], 15.0, UIFontWeightRegular, UIColor.secondaryLabelColor, 0)];
    UIView *changelogRow = [UIView new];
    LGPin(changelog, changelogRow, 16.0, 16.0, 16.0);
    UIView *changelogCard = LGMakeGroupedPanel(@[ changelogRow ]);

    UIView *credits = LGMakeCreditsView(), *donations = LGMakeDonationCard(controller);
    UIStackView *stack = LGMakeStack(UILayoutConstraintAxisVertical, 7.0, @[ iconView, nameLabel, subtitleLabel, changelogCard, credits, donations ]);
    stack.alignment = UIStackViewAlignmentCenter;
    [stack setCustomSpacing:18.0 afterView:subtitleLabel];
    [stack setCustomSpacing:12.0 afterView:changelogCard];
    [stack setCustomSpacing:12.0 afterView:credits];
    UIView *container = [UIView new];
    LGPin(stack, container, 8.0, 0.0, 8.0);
    [nameLabel.widthAnchor constraintEqualToAnchor:stack.widthAnchor constant:-36.0].active = YES;
    [subtitleLabel.widthAnchor constraintEqualToAnchor:stack.widthAnchor constant:-44.0].active = YES;
    for (UIView *view in @[ changelogCard, credits, donations ])
        [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    return container;
}
void LGPresentThirdPartyRWBEditor(UIViewController *controller) {
    id storedValue = LGReadPreferenceObject(@"RWB.ThirdPartyBundleIDs", LGRWBDefaultWidgetBundleIDsText());
    NSString *existing = [storedValue isKindOfClass:[NSString class]] ? storedValue : LGRWBDefaultWidgetBundleIDsText();
    LGPresentMultilineTextInputSheet(controller, LGLocalized(@"prefs.misc.rwb_third_party.title"), LGLocalized(@"prefs.misc.rwb_third_party.editor_body"), existing, LGLocalized(@"prefs.misc.rwb_third_party.placeholder"), ^(NSString *text) {
        NSMutableOrderedSet<NSString *> *lines = [NSMutableOrderedSet orderedSet];
        for (NSString *rawLine in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            NSString *line = [rawLine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (line.length) [lines addObject:line];
        }
        LGWritePreferenceObject(@"RWB.ThirdPartyBundleIDs", [lines.array componentsJoinedByString:@"\n"]);
    });
}
static void LGPresentAppList(UIViewController *controller, NSString *key, NSString *title, NSArray<NSString *> *defaults) {
    LGAppListController *list = [[LGAppListController alloc] initWithPreferenceKey:key title:title defaults:defaults];
    [controller.navigationController pushViewController:list animated:YES];
}
static NSArray<NSString *> *LGDefaultControlsExclusions(void) {
    return @[ @"ws.hbang.Terminal", @"com.tigisoftware.Filza", @"com.zhiliaoapp.musically", @"com.hammerandchisel.discord", @"com.spotify.client" ];
}
void LGPresentGlobalControlsAppList(UIViewController *controller) {
    LGPresentAppList(controller, @"GlobalControls.Exclusions", LGLocalized(@"prefs.global_controls.exclusions.title"), LGDefaultControlsExclusions());
}
void LGPresentTabBarAppList(UIViewController *controller) {
    LGPresentAppList(controller, @"TabBar.Exclusions", LGLocalized(@"prefs.tab_bar.exclusions.title"), @[ @"com.zhiliaoapp.musically" ]);
}
void LGPresentNavigationBarAppList(UIViewController *controller) {
    id existing = LGReadPreferenceObject(@"NavigationBar.Exclusions", LGReadPreferenceObject(@"GlobalControls.Exclusions", nil));
    NSArray *defaults = [existing isKindOfClass:NSArray.class] ? existing : LGDefaultControlsExclusions();
    LGPresentAppList(controller, @"NavigationBar.Exclusions", LGLocalized(@"prefs.navigation_bar.exclusions.title"), defaults);
}
void LGPresentPreferencesExport(UIViewController *controller) {
    NSString *jsonString = LGExportPreferencesJSONString();
    if (!jsonString.length) {
        LGPresentInfoSheet(controller, LGLocalized(@"prefs.misc.export_prefs.title"), LGLocalized(@"prefs.export_prefs.error"));
        return;
    }
    NSError *writeError = nil;
    NSString *filename = [NSString stringWithFormat:@"liquidass-preferences-%@.json", NSUUID.UUID.UUIDString.lowercaseString];
    NSURL *exportURL = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:filename]];
    if (![jsonString writeToURL:exportURL atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
        LGPresentInfoSheet(controller, LGLocalized(@"prefs.misc.export_prefs.title"), writeError.localizedDescription ?: LGLocalized(@"prefs.export_prefs.error"));
        return;
    }
    UIActivityViewController *activityController = [[UIActivityViewController alloc] initWithActivityItems:@[ exportURL ] applicationActivities:nil];
    UIPopoverPresentationController *popover = activityController.popoverPresentationController;
    popover.sourceView = controller.view;
    popover.sourceRect = CGRectMake(CGRectGetMidX(controller.view.bounds), CGRectGetMidY(controller.view.bounds), 1.0, 1.0);
    [controller presentViewController:activityController animated:YES completion:nil];
}
BOOL LGImportPreferencesFromURL(UIViewController *controller, NSURL *url) {
    if (!url) return NO;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSError *readError = nil;
    NSString *jsonString = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&readError];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (!jsonString.length) {
        LGPresentInfoSheet(controller, LGLocalized(@"prefs.misc.import_prefs.title"), readError.localizedDescription ?: LGLocalized(@"prefs.import_prefs.error_read"));
        return NO;
    }
    NSError *importError = nil;
    if (!LGImportPreferencesJSONString(jsonString, &importError)) {
        LGPresentInfoSheet(controller, LGLocalized(@"prefs.misc.import_prefs.title"), importError.localizedDescription ?: LGLocalized(@"prefs.import_prefs.error_invalid"));
        return NO;
    }
    return YES;
}
