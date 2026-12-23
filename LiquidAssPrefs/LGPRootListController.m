#import "LGPrefs.h"
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <notify.h>
@interface LGPRootListController () <UIScrollViewDelegate>
@property(nonatomic, strong) UIScrollView *lg_scrollView;
@property(nonatomic, strong) UIStackView *lg_stackView;
@property(nonatomic, strong) UIButton *lg_surfacesButton;
@property(nonatomic, strong) LGApplyBar *lg_applyBar;
@property(nonatomic, strong) UISwitch *lg_globalToggle;
@property(nonatomic, strong) LGPSurfaceController *lg_liquidityControls;
@property(nonatomic, strong) UIButton *lg_safeModeButton;
@property(nonatomic, assign) CFTimeInterval lg_lastFloatingGlassScrollRefreshTime;
@end
@implementation LGPRootListController
- (void)reloadRootLocalizedContent {
    for (UIView *subview in [self.lg_stackView.arrangedSubviews copy]) {
        [self.lg_stackView removeArrangedSubview:subview];
        [subview removeFromSuperview];
    }
    self.title = LGPrefsAppName();
    [self.lg_stackView addArrangedSubview:[self heroCard]];
    [self.lg_stackView addArrangedSubview:LGMakeSectionDivider()];
    self.lg_surfacesButton = [self navRowForSurface:LGPrefsSurfaceSurfaces symbolName:@"square.grid.2x2.fill" color:UIColor.systemBlueColor action:@selector(openSurfaces)];
    self.lg_safeModeButton = [self navRowWithTitle:LGLocalized(@"prefs.misc.exit_safe_mode.title") subtitle:LGLocalized(@"prefs.misc.exit_safe_mode.subtitle")
        color:UIColor.systemRedColor symbolName:@"exclamationmark.circle.fill" image:nil action:@selector(handleExitSafeModePressed)];
    NSArray<UIView *> *views = @[
        LGMakeSectionHeader(LGLocalized(@"prefs.section.main.title"), nil),
        [self globalToggleCard],
        LGMakeGroupedPanel(@[ [self liquidityControl], self.lg_surfacesButton ]),
        LGMakeSectionHeader(LGLocalized(@"prefs.section.misc.title"), nil),
        LGMakeGroupedPanel(@[
            [self navRowForSurface:LGPrefsSurfaceMoreOptions symbolName:@"ellipsis.circle.fill" color:UIColor.systemIndigoColor action:@selector(openMoreOptions)],
            [self navRowWithTitle:LGLocalized(@"prefs.misc.respring.title") subtitle:LGLocalized(@"prefs.misc.respring.subtitle")
                color:UIColor.systemOrangeColor symbolName:@"arrow.counterclockwise.circle.fill" image:nil action:@selector(handleRespringPressed)],
            self.lg_safeModeButton,
            [self navRowForSurface:LGPrefsSurfaceSettings symbolName:@"info.circle.fill" color:UIColor.systemGrayColor action:@selector(openPrefsSettings)],
        ]),
        LGMakeGroupedPanel(@[ [self navRowWithTitle:LGLocalized(@"prefs.misc.support.title") subtitle:LGLocalized(@"prefs.misc.support.subtitle")
            color:[UIColor colorWithRed:0.345 green:0.396 blue:0.949 alpha:1.0] symbolName:nil image:[self discordIcon] action:@selector(handleSupportPressed)] ]),
    ];
    for (UIView *view in views) [self.lg_stackView addArrangedSubview:view];
    [self updateMenuAvailability];
    [self updateSafeModeAvailability];
}
- (NSArray *)specifiers {
    return @[];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = LGPrefsAppName();
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    if ([self respondsToSelector:@selector(table)] && self.table) self.table.hidden = YES;
    self.navigationItem.rightBarButtonItems = LGMakeMenuItems(self);
    LGApplyNavigationBarAppearance(self.navigationItem);
    LGInstallScrollableStack(self, 32.0, 14.0, &_lg_scrollView, &_lg_stackView);
    self.lg_scrollView.delegate = self;
    self.lg_applyBar = [LGApplyBar installInController:self];
    [self reloadRootLocalizedContent];
    LGObservePrefsNotifications(self);
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(handleLanguageChanged:) name:kLGPrefsLanguageChangedNotification object:nil];
    [self updateApplyBarAnimated:NO];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    LGApplyNavigationBarAppearance(self.navigationItem);
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.lg_globalToggle setOn:[self isGlobalEnabled] animated:NO];
    [self updateMenuAvailability];
    [self updateSafeModeAvailability];
    [self updateApplyBarAnimated:NO];
    [self.lg_applyBar scheduleGlassRefresh];
}
- (BOOL)isGlobalEnabled {
    return [LGReadPreference(@"Global.Enabled", @(LGDefaultGlobalEnabled)) boolValue];
}
- (void)updateMenuAvailability {
    BOOL enabled = [self isGlobalEnabled];
    self.lg_surfacesButton.alpha = enabled ? 1.0 : 0.42;
    self.lg_surfacesButton.userInteractionEnabled = enabled;
}
- (void)updateSafeModeAvailability {
    BOOL active = LGBackboardSafeModeActive();
    self.lg_safeModeButton.enabled = active;
    self.lg_safeModeButton.userInteractionEnabled = active;
    self.lg_safeModeButton.alpha = active ? 1.0 : 0.42;
}
- (void)handlePrefsUIRefresh:(NSNotification *)notification {
    if (!self.isViewLoaded) return;
    BOOL enabled = [self isGlobalEnabled];
    [self.lg_globalToggle setOn:enabled animated:YES];
    [self updateMenuAvailability];
    [self updateApplyBarAnimated:YES];
}
- (void)handlePendingPreferencesChanged:(NSNotification *)notification {
    [self updateApplyBarAnimated:YES];
}
- (void)handlePendingPreferencesDiscarded:(NSNotification *)notification {
    if (!self.isViewLoaded) return;
    [self reloadRootLocalizedContent];
}
- (void)handleLanguageChanged:(NSNotification *)notification {
    if (!self.isViewLoaded) return;
    [self reloadRootLocalizedContent];
    [self updateApplyBarAnimated:NO];
}
- (void)updateApplyBarAnimated:(BOOL)animated {
    [self.lg_applyBar setVisible:LGHasPendingPreferences() animated:animated];
}
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    CFTimeInterval now = CACurrentMediaTime();
    if (now - self.lg_lastFloatingGlassScrollRefreshTime < (1.0 / 30.0)) return;
    self.lg_lastFloatingGlassScrollRefreshTime = now;
    [self.lg_applyBar refreshGlass];
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (!decelerate) [self.lg_applyBar refreshGlass];
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    [self.lg_applyBar refreshGlass];
}
- (UIView *)globalToggleCard {
    UISwitch *toggle = [[LGPrefsSwitchClass() alloc] initWithFrame:CGRectZero];
    toggle.onTintColor = UIColor.systemBlueColor;
    toggle.on = [self isGlobalEnabled];
    self.lg_globalToggle = toggle;
    LGAddControlHandler(toggle, UIControlEventValueChanged, ^(UISwitch *sender) {
        LGWritePreferenceObject(@"Global.Enabled", @(sender.isOn));
        [self updateMenuAvailability];
        [self updateApplyBarAnimated:YES];
    });
    return LGMakeGroupedPanel(@[ LGMakeControlBody(@[
        LGMakeControlHeader(LGLocalized(@"prefs.control.enabled"), @[ toggle ], 12.0),
        LGMakeControlSubtitle(LGLocalized(@"prefs.subtitle.global_enabled")),
    ]) ]);
}
- (UIView *)heroCard {
    UILabel *eyebrow = LGMakeLabel(LGLocalized(@"prefs.hero.eyebrow"), 13.0, UIFontWeightSemibold, UIColor.secondaryLabelColor, 1);
    UILabel *title = LGMakeLabel(LGPrefsAppName(), 34.0, UIFontWeightBlack, UIColor.labelColor, 1);
    UILabel *subtitle = LGMakeLabel(LGLocalized(@"prefs.hero.subtitle"), 15.0, UIFontWeightMedium, UIColor.secondaryLabelColor, 0);
    UIStackView *stack = LGMakeStack(UILayoutConstraintAxisVertical, 10.0, @[ eyebrow, title, subtitle ]);
    [stack setCustomSpacing:12.0 afterView:title];
    UIView *card = [UIView new];
    LGPin(stack, card, 22.0, 20.0, 22.0);
    return card;
}
- (UIView *)liquidityControl {
    NSDictionary *item = LGLiquiditySetting();
    self.lg_liquidityControls = [[LGPSurfaceController alloc] initWithTitle:@"" subtitle:@"" identifier:@"" items:@[ item ]];
    self.lg_liquidityControls.controlPresenter = self;
    return [self.lg_liquidityControls controlBodyForItem:item];
}
- (UIButton *)navRowForSurface:(NSString *)surface symbolName:(NSString *)symbolName color:(UIColor *)color action:(SEL)action {
    return [self navRowWithTitle:LGPrefsSurfaceTitle(surface) subtitle:LGPrefsSurfaceSubtitle(surface) color:color
                      symbolName:symbolName image:nil action:action];
}
- (UIButton *)navRowWithTitle:(NSString *)title subtitle:(NSString *)subtitle color:(UIColor *)color symbolName:(NSString *)symbolName image:(UIImage *)image action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    UIView *chip = [UIView new];
    chip.translatesAutoresizingMaskIntoConstraints = NO;
    chip.backgroundColor = [color colorWithAlphaComponent:0.14];
    chip.layer.cornerRadius = 18.0;
    chip.layer.cornerCurve = kCACornerCurveContinuous;
    UIView *glyph = image ? [[UIImageView alloc] initWithImage:image] : LGMakeNavCardGlyphView(symbolName, color);
    if (image) {
        glyph.translatesAutoresizingMaskIntoConstraints = NO;
        glyph.contentMode = UIViewContentModeScaleAspectFit;
        glyph.layer.cornerRadius = 4.0;
        glyph.layer.masksToBounds = YES;
        LGSize(glyph, 20.0, 20.0);
    }
    [chip addSubview:glyph];
    UIImageView *chevron = LGMakeSymbol(@"chevron.right", nil, UIColor.tertiaryLabelColor);
    UIStackView *textStack = LGMakeStack(UILayoutConstraintAxisVertical, 3.0, @[
        LGMakeLabel(title, 18.0, UIFontWeightSemibold, UIColor.labelColor, 1),
        LGMakeLabel(subtitle, 13.0, UIFontWeightRegular, UIColor.secondaryLabelColor, 0),
    ]);
    textStack.userInteractionEnabled = NO;
    [button addSubview:chip];
    [button addSubview:textStack];
    [button addSubview:chevron];
    [NSLayoutConstraint activateConstraints:@[
        [button.heightAnchor constraintGreaterThanOrEqualToConstant:82.0],
        [chip.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:14.0],
        [chip.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
        [chip.widthAnchor constraintEqualToConstant:34.0],
        [chip.heightAnchor constraintEqualToConstant:34.0],
        [glyph.centerXAnchor constraintEqualToAnchor:chip.centerXAnchor],
        [glyph.centerYAnchor constraintEqualToAnchor:chip.centerYAnchor],
        [textStack.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
        [textStack.topAnchor constraintGreaterThanOrEqualToAnchor:button.topAnchor constant:14.0],
        [textStack.bottomAnchor constraintLessThanOrEqualToAnchor:button.bottomAnchor constant:-14.0],
        [textStack.leadingAnchor constraintEqualToAnchor:chip.trailingAnchor constant:12.0],
        [textStack.trailingAnchor constraintEqualToAnchor:chevron.leadingAnchor constant:-10.0],
        [chevron.widthAnchor constraintEqualToConstant:12.0],
        [chevron.heightAnchor constraintEqualToConstant:20.0],
        [chevron.trailingAnchor constraintEqualToAnchor:button.trailingAnchor constant:-14.0],
        [chevron.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
    ]];
    return button;
}
- (UIImage *)discordIcon {
    SEL selector = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    UIApplication *application = UIApplication.sharedApplication;
    UIImage *icon = [application respondsToSelector:selector] ? ((UIImage * (*)(id, SEL, NSString *, NSInteger, CGFloat)) objc_msgSend)(application, selector, @"com.hammerandchisel.discord", 2, LGMainScreen().scale) : nil;
    NSBundle *bundle = [NSBundle bundleForClass:self.class];
    return icon ?: [UIImage imageNamed:@"discord" inBundle:bundle compatibleWithTraitCollection:nil];
}
- (void)pushSurfaceWithIdentifier:(NSString *)identifier {
    LGPSurfaceController *controller = [[LGPSurfaceController alloc] initWithTitle:LGPrefsSurfaceTitle(identifier) subtitle:LGPrefsSurfaceSubtitle(identifier) identifier:identifier items:LGPrefsSurfaceItems(identifier)];
    [self.navigationController pushViewController:controller animated:YES];
}
- (void)openSurfaces {
    [self pushSurfaceWithIdentifier:LGPrefsSurfaceSurfaces];
}
- (void)openPrefsSettings {
    [self pushSurfaceWithIdentifier:LGPrefsSurfaceSettings];
}
- (void)openMoreOptions {
    [self pushSurfaceWithIdentifier:LGPrefsSurfaceMoreOptions];
}
- (void)handleResetPressed {
    LGPresentResetConfirmation(self, LGLocalized(@"prefs.reset_confirm.body"), ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.67 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ LGResetAllPreferences(); });
    });
}
- (void)handleApplyPressed {
    LGLog(@"[prefs-apply-ui] root Yes tapped");
    [self.lg_applyBar setSaving:YES animated:YES];
    __weak typeof(self) weakSelf = self;
    LGForceSynchronizePreferencesWithCompletion(^(NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf.lg_applyBar.saving) return;
        [strongSelf.lg_applyBar setSaving:NO animated:NO];
        [strongSelf updateApplyBarAnimated:YES];
        if (error) LGPresentInfoSheet(strongSelf, LGLocalized(@"prefs.save.error.title"), error.localizedDescription);
    });
}
- (void)handleRespringPressed {
    LGLog(@"[prefs-respring] menu activated");
    LGPresentRespringConfirmation(self);
}
- (void)handleExitSafeModePressed {
    if (!LGBackboardSafeModeActive()) {
        [self updateSafeModeAvailability];
        return;
    }
    LGClearBackboardSafeMode();
    notify_post(LGPrefsRespringNotificationCString);
}
- (void)handleSupportPressed {
    if (!self.view.window || self.presentedViewController) return;
    LGPresentConfirmation(self, LGLocalized(@"prefs.misc.support.warning.title"), LGLocalized(@"prefs.misc.support.warning.body"), LGLocalized(@"prefs.button.cancel"), LGLocalized(@"prefs.button.ok"), NO, ^{
        [UIApplication.sharedApplication openURL:[NSURL URLWithString:@"https://discord.gg/YWp5DVb4kC"] options:@{} completionHandler:nil];
    });
}
- (void)handleDiscardPressed {
    LGDiscardPendingPreferences();
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}
@end
