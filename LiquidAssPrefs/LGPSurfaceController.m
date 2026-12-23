#import "LGPrefs.h"
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/runtime.h>
#import <notify.h>
#ifndef LG_PACKAGE_VERSION
#define LG_PACKAGE_VERSION @""
#endif
static void *kLGPanelItemKey = &kLGPanelItemKey;                 // row or panel -> its item
static void *kLGPanelControllersKey = &kLGPanelControllersKey;   // panel -> {enable key: default}
static void *kLGDefaultValueKey = &kLGDefaultValueKey;
static void *kLGValueLabelKey = &kLGValueLabelKey;
static void *kLGSliderKey = &kLGSliderKey;
static void *kLGInfoButtonKey = &kLGInfoButtonKey;
static NSString *const kLGCustomRulePrefix = @"CustomViewRule:";
static NSString *LGCustomViewRuleName(NSString *ruleID) {
    NSString *name = LGReadPreferenceObject([NSString stringWithFormat:@"CustomViews.Rule.%@.Name", ruleID], @"");
    return name.length ? name : @"Rule";
}
static void LGAnimate(BOOL animated, NSTimeInterval duration, void (^changes)(void)) {
    if (!animated) return changes();
    [UIView animateWithDuration:duration delay:0.0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:changes completion:nil];
}
static UIImageView *LGMakeChevron(void) {
    UIImageView *chevron = LGMakeSymbol(@"chevron.right", nil, UIColor.tertiaryLabelColor);
    LGSize(chevron, 12.0, 20.0);
    return chevron;
}
static void LGSetMenuButtonTitle(UIButton *button, NSString *title, UIColor *color) {
    UIImage *image = [UIImage systemImageNamed:@"chevron.down"];
    if (@available(iOS 15.0, *)) {
        UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
        config.title = title;
        config.image = image;
        config.imagePlacement = NSDirectionalRectEdgeTrailing;
        config.imagePadding = 6.0;
        config.baseForegroundColor = color;
        config.background.backgroundColor = UIColor.clearColor;
        config.contentInsets = NSDirectionalEdgeInsetsMake(4.0, 8.0, 4.0, 8.0);
        button.configuration = config;
    } else {
        [button setTitle:title forState:UIControlStateNormal];
        [button setImage:image forState:UIControlStateNormal];
        button.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    }
}
@interface LGPreferenceResetRow : UIView <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIView *contentView;
@property (nonatomic, copy) void (^willSwipe)(LGPreferenceResetRow *row);
@property (nonatomic, copy) void (^reset)(LGPreferenceResetRow *row);
- (void)closeAnimated:(BOOL)animated;
- (void)resetTapped;
@end

@implementation LGPreferenceResetRow {
    UIButton *_resetButton;
    UITapGestureRecognizer *_closeTap;
    CGFloat _actionWidth;
    CGFloat _swipeStart;
    CGFloat _reveal;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.clipsToBounds = YES;
    self.translatesAutoresizingMaskIntoConstraints = NO;

    _resetButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_resetButton setTitle:LGLocalized(@"prefs.button.reset") forState:UIControlStateNormal];
    [_resetButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _resetButton.backgroundColor = UIColor.systemRedColor;
    _resetButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    _resetButton.translatesAutoresizingMaskIntoConstraints = NO;
    _actionWidth = MAX(80.0, _resetButton.intrinsicContentSize.width + 24.0);
    [_resetButton addTarget:self action:@selector(resetTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_resetButton];
    [NSLayoutConstraint activateConstraints:@[
        [_resetButton.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_resetButton.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_resetButton.leftAnchor constraintEqualToAnchor:self.rightAnchor],
        [_resetButton.widthAnchor constraintEqualToConstant:_actionWidth],
    ]];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleSwipe:)];
    pan.maximumNumberOfTouches = 1;
    pan.delegate = self;
    [self addGestureRecognizer:pan];
    _closeTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(closeOnTap)];
    _closeTap.delegate = self;
    [self addGestureRecognizer:_closeTap];
    [self closeAnimated:NO];
    return self;
}

- (void)setContentView:(UIView *)contentView {
    [_contentView removeFromSuperview];
    _contentView = contentView;
    contentView.transform = _resetButton.transform;
    contentView.userInteractionEnabled = !_closeTap.enabled;
    LGPin(contentView, self, 0.0, 0.0, 0.0);
    [self bringSubviewToFront:_resetButton];
}

- (void)setReveal:(CGFloat)reveal {
    _reveal = MIN(MAX(reveal, 0.0), _actionWidth);
    CGAffineTransform offset = CGAffineTransformMakeTranslation(-_reveal, 0.0);
    _contentView.transform = offset;
    _resetButton.transform = offset;
}

- (void)setOpen:(BOOL)open animated:(BOOL)animated {
    _contentView.userInteractionEnabled = !open;
    _resetButton.userInteractionEnabled = open;
    _resetButton.accessibilityElementsHidden = !open;
    _closeTap.enabled = open;
    void (^update)(void) = ^{ [self setReveal:open ? self->_actionWidth : 0.0]; };
    LGAnimate(animated, 0.20, update);
}

- (void)closeAnimated:(BOOL)animated {
    [self setOpen:NO animated:animated];
}

- (void)closeOnTap {
    [self closeAnimated:YES];
}

- (void)resetTapped {
    if (self.reset) self.reset(self);
    [self closeAnimated:YES];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    for (UIView *view = touch.view; view && view != self; view = view.superview) {
        if (view == _resetButton) return NO;
        if ([view isKindOfClass:UISlider.class] || [view isKindOfClass:UISwitch.class] ||
            [view isKindOfClass:UISegmentedControl.class]) return NO;
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    if (![recognizer isKindOfClass:UIPanGestureRecognizer.class]) return YES;
    CGPoint velocity = [(UIPanGestureRecognizer *)recognizer velocityInView:self];
    return fabs(velocity.x) > fabs(velocity.y) && (velocity.x < 0.0 || _reveal > 0.0);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)other {
    if (![recognizer isKindOfClass:UIPanGestureRecognizer.class] || ![other.view isKindOfClass:UIScrollView.class]) return NO;
    return other == ((UIScrollView *)other.view).panGestureRecognizer;
}

- (void)handleSwipe:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        CALayer *layer = _contentView.layer.presentationLayer;
        _swipeStart = layer ? -layer.affineTransform.tx : _reveal;
        [_contentView.layer removeAnimationForKey:@"transform"];
        [_resetButton.layer removeAnimationForKey:@"transform"];
        [self setReveal:_swipeStart];
        if (self.willSwipe) self.willSwipe(self);
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        [self setReveal:_swipeStart - [pan translationInView:self].x];
    } else if (pan.state == UIGestureRecognizerStateEnded) {
        CGFloat velocity = [pan velocityInView:self].x;
        BOOL open = _reveal > 0.0 && (velocity < -250.0 || (velocity <= 250.0 && _reveal >= _actionWidth * 0.5));
        [self setOpen:open animated:YES];
    } else if (pan.state == UIGestureRecognizerStateCancelled || pan.state == UIGestureRecognizerStateFailed) {
        [self closeAnimated:YES];
    }
}
@end

@implementation LGPSurfaceController {
    NSString *_screenTitle;
    NSString *_screenSubtitle;
    NSString *_screenIdentifier;
    UIColor *_accentColor;
    NSArray<NSDictionary *> *_items;
    UIScrollView *_scrollView;
    UIStackView *_contentStack;
    NSMutableDictionary<NSString *, UIView *> *_sectionViews;
    NSMutableArray<UIView *> *_orderedSectionViews;
    LGApplyBar *_applyBar;
    UIView *_scrollTopButton;
    LGLiveBackdropView *_scrollTopGlass;
    NSLayoutConstraint *_scrollTopBottomConstraint;
    BOOL _scrollTopButtonVisible;
    CGSize _lastBackdropLayoutSize;
    CFTimeInterval _lastFloatingGlassScrollRefreshTime;
    UILabel *_heroTitleLabel;
    __weak LGPreferenceResetRow *_swipedPreferenceRow;
}
- (void)updateVisibleValueControlledItemsAnimated:(BOOL)animated {
    for (UIView *panel in _contentStack.arrangedSubviews) {
        NSDictionary *sectionItem = objc_getAssociatedObject(panel, kLGPanelItemKey);
        if (sectionItem) {
            panel.hidden = !LGPrefsItemIsVisible(sectionItem);
            continue;
        }
        UIStackView *stack = nil;
        for (UIView *subview in panel.subviews)
            if ([subview isKindOfClass:UIStackView.class]) { stack = (UIStackView *)subview; break; }

        // separator only between two visible rows
        BOOL hasRows = NO, anyVisible = NO, previousVisible = NO;
        UIView *separator = nil;
        for (UIView *row in stack.arrangedSubviews) {
            NSDictionary *item = objc_getAssociatedObject(row, kLGPanelItemKey);
            if (!item) {
                separator = row;
                continue;
            }
            BOOL visible = LGPrefsItemIsVisible(item);
            LGAnimate(animated, 0.16, ^{
                row.hidden = !visible;
                row.alpha = visible ? 1.0 : 0.0;
            });
            separator.hidden = !(previousVisible && visible);
            previousVisible = visible;
            hasRows = YES;
            anyVisible |= visible;
        }
        if (hasRows) panel.hidden = !anyVisible;
    }
}
- (NSString *)customRuleID {
    return [_screenIdentifier hasPrefix:kLGCustomRulePrefix] ? [_screenIdentifier substringFromIndex:kLGCustomRulePrefix.length] : nil;
}
- (void)reloadContent {
    NSString *ruleID = [self customRuleID];
    if (ruleID) {
        _screenTitle = LGCustomViewRuleName(ruleID);
        _screenSubtitle = nil;
        _items = LGCustomViewRuleItems(ruleID);
    } else if (LGPrefsSurfaceIsKnown(_screenIdentifier)) {
        _screenTitle = LGPrefsSurfaceTitle(_screenIdentifier);
        _screenSubtitle = LGPrefsSurfaceSubtitle(_screenIdentifier);
        _items = LGPrefsSurfaceItems(_screenIdentifier);
    }
    self.title = _screenTitle;
    [self reloadVisibleSettings];
}
- (instancetype)initWithTitle:(NSString *)title subtitle:(NSString *)subtitle identifier:(NSString *)identifier items:(NSArray<NSDictionary *> *)items {
    self = [super init];
    if (!self) return nil;
    _screenTitle = [title copy];
    _screenSubtitle = [subtitle copy];
    _screenIdentifier = [identifier copy];
    _accentColor = UIColor.systemBlueColor;
    _items = [items copy];
    self.title = title;
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.navigationItem.rightBarButtonItems = LGMakeMenuItems(self);
    LGApplyNavigationBarAppearance(self.navigationItem);
    LGInstallScrollableStack(self, 23.25, 12.0, &_scrollView, &_contentStack);
    _scrollView.delegate = self;
    _applyBar = [LGApplyBar installInController:self];
    _scrollTopButton = [self makeScrollTopButton];
    [self.view addSubview:_scrollTopButton];
    UILayoutGuide *guide = self.view.safeAreaLayoutGuide;
    _scrollTopBottomConstraint = [_scrollTopButton.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor constant:-12.0];
    [NSLayoutConstraint activateConstraints:@[
        [_scrollTopButton.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor constant:-16.0],
        _scrollTopBottomConstraint,
    ]];
    [self reloadVisibleSettings];
    LGObservePrefsNotifications(self);
    [self updateApplyBarAnimated:NO];
    [self updateScrollTopButtonAnimated:NO];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(handleLanguageChanged:) name:kLGPrefsLanguageChangedNotification object:nil];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    LGApplyNavigationBarAppearance(self.navigationItem);
    if ([_screenIdentifier isEqualToString:LGPrefsSurfaceCustomViews] || [self customRuleID]) {
        [self reloadContent];
    }
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    UINavigationController *navigation = self.navigationController;
    if (navigation.viewControllers.count > 1) {
        UIGestureRecognizer *edgePop = navigation.interactivePopGestureRecognizer;
        edgePop.delegate = nil;
        edgePop.enabled = YES;
    }
    [self refreshScrollTopButtonBackdrop];
    [_applyBar scheduleGlassRefresh];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_swipedPreferenceRow closeAnimated:NO];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize layoutSize = self.view.bounds.size;
    if (CGSizeEqualToSize(layoutSize, _lastBackdropLayoutSize)) return;
    _lastBackdropLayoutSize = layoutSize;
    [_applyBar refreshGlass];
    [self refreshScrollTopButtonBackdrop];
}
- (void)handleResetPressed {
    NSString *scope = _screenTitle.length ? _screenTitle.lowercaseString : LGLocalized(@"prefs.button.reset");
    LGPresentResetConfirmation(self, [NSString stringWithFormat:LGLocalized(@"prefs.reset_confirm.surface_body_format"), scope], ^{
        [self performAnimatedSurfacePreferenceReset];
    });
}
static void LGRestartAssistiveTouchDaemon(void) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR("dylv.liquidassprefs/RestartAssistiveTouch"), NULL, NULL, YES);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0),
                   ^{ LGTerminateProcesses(@[ @"assistivetouchd" ]); });
}
- (void)handleApplyPressed {
    LGLog(@"[prefs-apply-ui] surface Yes tapped id=%@", _screenIdentifier);
    [_applyBar setSaving:YES animated:YES];
    if ([_screenIdentifier isEqualToString:LGPrefsSurfaceAssistiveTouch]) {
        LGRemovePreference(@"AssistiveTouch.LightTintColor");
        LGRemovePreference(@"AssistiveTouch.DarkTintColor");
        UIImpactFeedbackGenerator *generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [generator prepare];
        [generator impactOccurred];
    }
    __weak typeof(self) weakSelf = self;
    LGForceSynchronizePreferencesWithCompletion(^(NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_applyBar.saving) return;
        [strongSelf->_applyBar setSaving:NO animated:NO];
        [strongSelf updateApplyBarAnimated:YES];
        if (error)
            LGPresentInfoSheet(strongSelf, LGLocalized(@"prefs.save.error.title"), error.localizedDescription);
        else if ([strongSelf->_screenIdentifier isEqualToString:LGPrefsSurfaceAssistiveTouch])
            LGRestartAssistiveTouchDaemon();
    });
}
- (void)commitLivePreference:(NSString *)key value:(id)value {
    NSError *error = nil;
    BOOL saved = LGPerformPreferencesTransaction(^BOOL(NSError **failure) { return LGCommitPreferencesLocked(@{key : value}, nil, failure); }, &error);
    if (!saved) {
        [self updateApplyBarAnimated:YES];
        LGPresentInfoSheet(self, LGLocalized(@"prefs.save.error.title"), error.localizedDescription);
        return;
    }
    notify_post(LGPrefsChangedNotificationCString);
}
- (void)addPreferenceKeysFromItems:(NSArray<NSDictionary *> *)items toOrderedSet:(NSMutableOrderedSet<NSString *> *)keys {
    for (NSDictionary *item in items) {
        NSString *key = item[@"key"];
        if (key.length) [keys addObject:key];
        [keys addObjectsFromArray:item[@"keys"] ?: @[]];
        NSString *surfaceIdentifier = item[@"surface_identifier"];
        if (surfaceIdentifier.length) { [self addPreferenceKeysFromItems:LGPrefsSurfaceItems(surfaceIdentifier) toOrderedSet:keys]; }
    }
}
- (NSArray<NSString *> *)currentPreferenceKeys {
    if ([_screenIdentifier isEqualToString:LGPrefsSurfaceCustomViews]) return LGAllCustomViewPreferenceKeys();
    NSMutableOrderedSet<NSString *> *keys = [NSMutableOrderedSet orderedSet];
    [self addPreferenceKeysFromItems:_items toOrderedSet:keys];
    return keys.array;
}
- (void)performAnimatedSurfacePreferenceReset {
    if ([_screenIdentifier isEqualToString:@"PrefsSettings"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ LGSetCurrentPrefsLanguageCode(@"en"); });
        return;
    }
    [self animateVisibleControlsToDefaults];
    NSArray<NSString *> *keys = [self currentPreferenceKeys];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.67 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ LGResetPreferencesForKeys(keys); });
}
- (void)handleRespringPressed {
    LGLog(@"[prefs-respring] menu activated");
    LGPresentRespringConfirmation(self);
}
- (void)handleDiscardPressed {
    LGDiscardPendingPreferences();
}
- (void)exportPreferences {
    LGPresentPreferencesExport(self);
}
- (void)exportLogs:(UIButton *)sender {
    LGPresentDiagnosticsExport(self, sender, nil);
}
- (void)pushCustomViewRule:(NSString *)ruleID {
    if (!ruleID.length) return;
    LGPSurfaceController *controller = [[LGPSurfaceController alloc] initWithTitle:LGCustomViewRuleName(ruleID) subtitle:nil identifier:[kLGCustomRulePrefix stringByAppendingString:ruleID] items:LGCustomViewRuleItems(ruleID)];
    [self.navigationController pushViewController:controller animated:YES];
}
- (void)openCustomViewRule:(UIButton *)sender {
    [self pushCustomViewRule:objc_getAssociatedObject(sender, kLGPanelItemKey)[@"rule_id"]];
}
- (void)addCustomViewRule:(UIButton *)sender {
    NSString *ruleID = LGCreateCustomViewRule();
    [self reloadContent];
    [self pushCustomViewRule:ruleID];
}
- (void)deleteCustomViewRule {
    NSString *ruleID = [self customRuleID];
    if (!ruleID) return;
    __weak typeof(self) weakSelf = self;
    LGPresentConfirmation(self, LGLocalized(@"prefs.custom_views.delete_rule.title"), LGLocalized(@"prefs.custom_views.delete_rule.confirm"), LGLocalized(@"prefs.button.cancel"), LGLocalized(@"prefs.custom_views.delete_rule.title"), YES, ^{
        LGDeleteCustomViewRule(ruleID);
        [weakSelf.navigationController popViewControllerAnimated:YES];
    });
}
- (void)importPreferences {
    UIDocumentPickerViewController *picker = LGMakeJSONOpenPicker();
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)editThirdPartyAppRWB {
    LGPresentThirdPartyRWBEditor(self);
}
- (void)editGlobalControlsExclusions {
    LGPresentGlobalControlsAppList(self);
}
- (void)editTabBarExclusions {
    LGPresentTabBarAppList(self);
}
- (void)editNavigationBarExclusions {
    LGPresentNavigationBarAppList(self);
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!LGImportPreferencesFromURL(self, url)) return;
    [self reloadContent];
    [self updateApplyBarAnimated:NO];
    LGPresentInfoSheet(self, LGLocalized(@"prefs.misc.import_prefs.title"), LGLocalized(@"prefs.import_prefs.success"));
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}
- (void)handlePrefsUIRefresh:(NSNotification *)notification {
    if (!self.isViewLoaded) return;
    [self animateVisibleControlsToDefaults];
}
- (void)handlePendingPreferencesChanged:(NSNotification *)notification {
    [self updateApplyBarAnimated:YES];
}
- (void)handlePendingPreferencesDiscarded:(NSNotification *)notification {
    if (!self.isViewLoaded) return;
    [self reloadContent];
}
- (void)handleLanguageChanged:(NSNotification *)notification {
    if (!self.isViewLoaded) return;
    [self reloadContent];
    [self updateApplyBarAnimated:NO];
}
- (void)updateApplyBarAnimated:(BOOL)animated {
    BOOL visible = LGHasPendingPreferences();
    _scrollTopBottomConstraint.constant = visible ? -105.0 : -12.0;
    [_applyBar setVisible:visible animated:animated];
}
- (UIView *)makeScrollTopButton {
    UIView *container = [UIView new];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    container.hidden = YES;
    container.alpha = 0.0;
    container.transform = CGAffineTransformMakeTranslation(0.0, 10.0);
    container.layer.cornerRadius = 22.0;
    container.layer.cornerCurve = kCACornerCurveContinuous;
    container.layer.masksToBounds = YES;
    LGSize(container, 124.0, 44.0);
    _scrollTopGlass = [[LGLiveBackdropView alloc] initWithFrame:CGRectZero groupName:nil filterType:LGFilterTypeForHostPrefix(@"PrefsButton")];
    _scrollTopGlass.userInteractionEnabled = NO;
    _scrollTopGlass.layer.cornerRadius = 22.0;
    LGPin(_scrollTopGlass, container, 0.0, 0.0, 0.0);
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:14.0 weight:UIImageSymbolWeightSemibold];
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:LGLocalized(@"prefs.button.go_to_top") forState:UIControlStateNormal];
    [button setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [button setImage:[UIImage systemImageNamed:@"chevron.up" withConfiguration:config] forState:UIControlStateNormal];
    button.tintColor = [UIColor labelColor];
    button.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    button.contentEdgeInsets = UIEdgeInsetsMake(0.0, 12.0, 0.0, 12.0);
    button.imageEdgeInsets = UIEdgeInsetsMake(0.0, 6.0, 0.0, -6.0);
#pragma clang diagnostic pop
    [button addTarget:self action:@selector(handleScrollTopPressed) forControlEvents:UIControlEventTouchUpInside];
    LGPin(button, container, 0.0, 0.0, 0.0);
    return container;
}
- (void)refreshScrollTopButtonBackdrop {
    if (!_scrollTopButton.hidden && _scrollTopButton.window && !CGRectIsEmpty(_scrollTopButton.bounds)) [_scrollTopGlass applyFilters];
}
- (CGFloat)scrollTopRevealThreshold {
    UIView *target = _orderedSectionViews.count > 1 ? _orderedSectionViews[1] : _orderedSectionViews.firstObject;
    if (!target) return 220.0;
    CGRect rect = [_contentStack convertRect:target.frame toView:_scrollView];
    return MAX(120.0, CGRectGetMinY(rect) - _scrollView.adjustedContentInset.top - 24.0);
}
- (void)updateScrollTopButtonAnimated:(BOOL)animated {
    if (!_scrollTopButton || !_scrollView) return;
    BOOL shouldShow = _scrollView.contentOffset.y >= [self scrollTopRevealThreshold];
    if (shouldShow == _scrollTopButtonVisible) return;
    _scrollTopButtonVisible = shouldShow;
    if (shouldShow) {
        _scrollTopButton.hidden = NO;
        [self refreshScrollTopButtonBackdrop];
        void (^showBlock)(void) = ^{
            _scrollTopButton.alpha = 1.0;
            _scrollTopButton.transform = CGAffineTransformIdentity;
            [self.view layoutIfNeeded];
            [self refreshScrollTopButtonBackdrop];
        };
        if (animated) {
            _scrollTopButton.transform = CGAffineTransformMakeTranslation(0.0, 8.0);
            [UIView animateWithDuration:0.22 delay:0.0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut animations:showBlock completion:^(__unused BOOL finished) { [self refreshScrollTopButtonBackdrop]; }];
        } else {
            showBlock();
        }
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshScrollTopButtonBackdrop]; });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self refreshScrollTopButtonBackdrop]; });
    } else {
        void (^hideBlock)(void) = ^{
            _scrollTopButton.alpha = 0.0;
            _scrollTopButton.transform = CGAffineTransformMakeTranslation(0.0, 8.0);
            [self.view layoutIfNeeded];
        };
        void (^completion)(BOOL) = ^(BOOL finished) {
            if (!_scrollTopButtonVisible) _scrollTopButton.hidden = YES;
        };
        if (animated) {
            [UIView animateWithDuration:0.20 delay:0.0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseInOut animations:hideBlock completion:completion];
        } else {
            hideBlock();
            completion(YES);
        }
    }
}
- (void)handleScrollTopPressed {
    CGFloat topInset = _scrollView.adjustedContentInset.top;
    [_scrollView setContentOffset:CGPointMake(0.0, -topInset) animated:YES];
}
- (void)reloadVisibleSettings {
    _sectionViews = [NSMutableDictionary dictionary];
    _orderedSectionViews = [NSMutableArray array];
    for (UIView *subview in [_contentStack.arrangedSubviews copy]) {
        [_contentStack removeArrangedSubview:subview];
        [subview removeFromSuperview];
    }
    [_contentStack addArrangedSubview:[self heroCard]];
    [_contentStack addArrangedSubview:LGMakeSectionDivider()];
    UIView *jumpView = [self jumpToViewIfNeeded];
    if (jumpView) [_contentStack addArrangedSubview:jumpView];

    // rows between two headers = one group
    NSMutableArray<NSDictionary *> *group = [NSMutableArray array];
    void (^flushGroup)(void) = ^{
        if (group.count) [self appendSurfaceGroupItems:[group copy]];
        [group removeAllObjects];
    };
    for (NSDictionary *item in _items) {
        BOOL about = [item[@"type"] isEqualToString:@"about_content"];
        if (!about && ![item[@"type"] isEqualToString:@"section"]) {
            [group addObject:item];
            continue;
        }
        flushGroup();
        if (about) {
            [_contentStack addArrangedSubview:LGMakeAboutContentView(self, [NSBundle bundleForClass:self.class], [self currentPackageVersion])];
        } else if ([item[@"title"] length] || [item[@"subtitle"] length]) {
            [_contentStack addArrangedSubview:[self sectionViewForItem:item]];
        } else {
            NSNumber *height = item[@"height"], *afterSpacing = item[@"after_spacing"];
            UIView *spacer = [UIView new];
            [spacer.heightAnchor constraintEqualToConstant:height ? height.doubleValue : 18.0].active = YES;
            if (height) [_contentStack setCustomSpacing:0.0 afterView:_contentStack.arrangedSubviews.lastObject];
            [_contentStack addArrangedSubview:spacer];
            if (afterSpacing) [_contentStack setCustomSpacing:afterSpacing.doubleValue afterView:spacer];
        }
    }
    flushGroup();
    [self updateVisibleValueControlledItemsAnimated:NO];
    [self updateScrollTopButtonAnimated:NO];
}
- (void)updatePanelsControlledByEnabledKey:(NSString *)enabledKey enabled:(BOOL)enabled animated:(BOOL)animated {
    for (UIView *panel in _contentStack.arrangedSubviews) {
        NSDictionary<NSString *, id> *controllers = objc_getAssociatedObject(panel, kLGPanelControllersKey);
        if (!enabledKey || !controllers[enabledKey]) continue;
        BOOL panelEnabled = enabled;
        for (NSString *key in controllers)
            if (![key isEqualToString:enabledKey]) panelEnabled = panelEnabled && [LGReadPreference(key, controllers[key]) boolValue];
        panel.userInteractionEnabled = panelEnabled;
        LGAnimate(animated, 0.18, ^{ panel.alpha = panelEnabled ? 1.0 : 0.42; });
    }
}
- (void)animateVisibleControlsToDefaults {
    LGFindDescendant(_contentStack, ^BOOL(UIView *view) {
        id fallback = objc_getAssociatedObject(view, kLGDefaultValueKey);
        if (!fallback) return NO;
        if ([view isKindOfClass:UISwitch.class]) {
            NSDictionary *item = objc_getAssociatedObject(view, kLGPanelItemKey);
            if ([item[@"key"] isEqualToString:@"Global.Enabled"]) return NO;
            [(UISwitch *)view setOn:[fallback boolValue] animated:YES];
            if ([item[@"controls_following_panel"] boolValue]) [self updatePanelsControlledByEnabledKey:item[@"key"] enabled:[fallback boolValue] animated:YES];
        } else if ([view isKindOfClass:UISlider.class]) {
            LGAnimateSliderToDefault((UISlider *)view, [fallback floatValue], objc_getAssociatedObject(view, kLGValueLabelKey),
                                     [objc_getAssociatedObject(view, kLGPanelItemKey)[@"decimals"] integerValue]);
        } else if ([view isKindOfClass:UILabel.class]) {
            ((UILabel *)view).text = fallback;
        }
        return NO;
    });
}
- (UIView *)heroCard {
    UIView *card = [UIView new];
    _heroTitleLabel = LGMakeLabel(_screenTitle, 30.0, UIFontWeightBold, UIColor.labelColor, 1);
    UIStackView *stack = LGMakeStack(UILayoutConstraintAxisVertical, 8.0, @[ _heroTitleLabel ]);
    if (_screenSubtitle.length) [stack addArrangedSubview:LGMakeLabel(_screenSubtitle, 15.0, UIFontWeightMedium, UIColor.secondaryLabelColor, 0)];
    LGPin(stack, card, 36.0, 18.0, 18.0);
    UIView *accentBar = [UIView new];
    accentBar.translatesAutoresizingMaskIntoConstraints = NO;
    accentBar.backgroundColor = [_accentColor colorWithAlphaComponent:0.9];
    accentBar.layer.cornerRadius = 2.0;
    LGSize(accentBar, 36.0, 4.0);
    [card addSubview:accentBar];
    [accentBar.topAnchor constraintEqualToAnchor:card.topAnchor constant:18.0].active = YES;
    [accentBar.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18.0].active = YES;
    return card;
}
- (NSString *)currentPackageVersion {
    if (LG_PACKAGE_VERSION.length) return LG_PACKAGE_VERSION;
    NSBundle *bundle = [NSBundle bundleForClass:self.class];
    return [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: [bundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"";
}
- (UIView *)jumpToViewIfNeeded {
    NSArray<NSDictionary *> *sections = [_items filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *item, __unused NSDictionary *bindings) {
        return [item[@"type"] isEqualToString:@"section"] && [item[@"title"] length];
    }]];
    if (sections.count < 2) return nil;
    UIView *container = [UIView new];
    UILabel *titleLabel = LGMakeLabel(LGLocalized(@"prefs.jump_to.title"), 13.0, UIFontWeightSemibold, UIColor.secondaryLabelColor, 1);
    UIScrollView *scrollView = [UIScrollView new];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.showsHorizontalScrollIndicator = NO;
    scrollView.alwaysBounceHorizontal = YES;
    UIStackView *stack = LGMakeStack(UILayoutConstraintAxisHorizontal, 10.0, @[]);
    [scrollView addSubview:stack];
    [container addSubview:titleLabel];
    [container addSubview:scrollView];
    [NSLayoutConstraint activateConstraints:@[
        [titleLabel.topAnchor constraintEqualToAnchor:container.topAnchor],
        [titleLabel.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:2.0],
        [titleLabel.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-2.0],
        [scrollView.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:10.0],
        [scrollView.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
        [scrollView.heightAnchor constraintEqualToConstant:38.0],
        [stack.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor],
        [stack.heightAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.heightAnchor],
    ]];
    __weak typeof(self) weakSelf = self;
    for (NSDictionary *section in sections) {
        NSString *title = section[@"title"];
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setTitle:title forState:UIControlStateNormal];
        [button setTitleColor:_accentColor forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        button.backgroundColor = [_accentColor colorWithAlphaComponent:LGTraitsAreDark(self.traitCollection) ? 0.16 : 0.10];
        button.layer.cornerRadius = 19.0;
        button.layer.cornerCurve = kCACornerCurveContinuous;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        button.contentEdgeInsets = UIEdgeInsetsMake(0.0, 14.0, 0.0, 14.0);
#pragma clang diagnostic pop
        [button.heightAnchor constraintEqualToConstant:38.0].active = YES;
        LGAddControlHandler(button, UIControlEventTouchUpInside, ^(__unused UIControl *sender) { [weakSelf jumpToSectionNamed:title]; });
        [stack addArrangedSubview:button];
    }
    return container;
}
- (void)handleSliderValueLabelTapped:(UITapGestureRecognizer *)gesture {
    UILabel *label = (UILabel *)gesture.view;
    LGPresentSliderValuePrompt(self.controlPresenter ?: self, label, objc_getAssociatedObject(label, kLGSliderKey), objc_getAssociatedObject(label, kLGPanelItemKey));
}
- (void)jumpToSectionNamed:(NSString *)title {
    UIView *section = _sectionViews[title];
    if (!section) return;
    CGFloat y = CGRectGetMinY([_contentStack convertRect:section.frame toView:_scrollView]) - 12.0;
    [_scrollView setContentOffset:CGPointMake(0.0, MAX(-_scrollView.adjustedContentInset.top, y)) animated:YES];
}
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    [self updateScrollTopButtonAnimated:YES];
    CFTimeInterval now = CACurrentMediaTime();
    if (now - _lastFloatingGlassScrollRefreshTime < 1.0 / 30.0) return;
    _lastFloatingGlassScrollRefreshTime = now;
    [_applyBar refreshGlass];
    [self refreshScrollTopButtonBackdrop];
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    [_swipedPreferenceRow closeAnimated:YES];
}
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (!decelerate) [self refreshScrollTopButtonBackdrop];
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    [self refreshScrollTopButtonBackdrop];
}
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView {
    [self refreshScrollTopButtonBackdrop];
}
- (UIView *)sectionViewForItem:(NSDictionary *)item {
    UIView *sectionView = LGMakeSectionHeader(item[@"title"], item[@"subtitle"]);
    if ([item[@"visible_key"] length]) objc_setAssociatedObject(sectionView, kLGPanelItemKey, item, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSString *title = item[@"title"];
    if (title.length) {
        _sectionViews[title] = sectionView;
        [_orderedSectionViews addObject:sectionView];
    }
    return sectionView;
}
- (UISwitch *)configuredToggleForItem:(NSDictionary *)item {
    NSString *key = item[@"key"];
    UISwitch *toggle = [[LGPrefsSwitchClass() alloc] initWithFrame:CGRectZero];
    toggle.onTintColor = UIColor.systemGreenColor;
    toggle.on = [LGReadPreference(key, item[@"default"]) boolValue];
    objc_setAssociatedObject(toggle, kLGDefaultValueKey, item[@"default"], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(toggle, kLGPanelItemKey, item, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    void (^write)(BOOL) = ^(BOOL on) {
        LGWritePreferenceObject(key, @(on));
        if ([key isEqualToString:@"SettingsControls.Enabled"]) {
            LGPresentReopenSettingsConfirmation(self);
        } else if ([key hasPrefix:@"Preferences."]) {
            [self updateScrollTopButtonAnimated:YES];
            [self refreshScrollTopButtonBackdrop];
            [_applyBar refreshGlass];
        } else if ([key hasPrefix:@"Specular.Motion."] || [key hasSuffix:@".SpecularEnabled"]) {
            [self commitLivePreference:key value:@(on)];
        } else {
            [self updateApplyBarAnimated:YES];
        }
        if ([item[@"controls_following_panel"] boolValue]) [self updatePanelsControlledByEnabledKey:key enabled:on animated:YES];
    };
    LGAddControlHandler(toggle, UIControlEventValueChanged, ^(UISwitch *sender) {
        if (![key isEqualToString:@"AppIcons.Enabled"] || !sender.isOn) return write(sender.isOn);
        __weak UISwitch *weakSender = sender;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:LGLocalized(@"prefs.app_icons_warning.title") message:LGLocalized(@"prefs.app_icons_warning.body") preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:LGLocalized(@"prefs.button.cancel") style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action) { [weakSender setOn:NO animated:YES]; }]];
        [alert addAction:[UIAlertAction actionWithTitle:LGLocalized(@"prefs.app_icons_warning.confirm") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            if (!weakSender) return;
            [weakSender setOn:YES animated:YES];
            write(YES);
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
    return toggle;
}
- (void)configureMenuButton:(UIButton *)button item:(NSDictionary *)item {
    NSString *key = item[@"key"];
    BOOL isLanguage = [key isEqualToString:kLGPrefsLanguageKey];
    NSString *current = isLanguage ? LGCurrentPrefsLanguageCode() : [LGReadPreferenceObject(key, item[@"default"]) description];
    __weak typeof(self) weakSelf = self;
    __weak UIButton *weakButton = button;
    NSString *selectedTitle = nil, *defaultTitle = nil;
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    for (NSDictionary *choice in item[@"choices"]) {
        NSString *value = choice[@"value"], *title = choice[@"title"];
        if (!selectedTitle && [value isEqual:current]) selectedTitle = title;
        if (!defaultTitle && [value isEqual:item[@"default"]]) defaultTitle = title;
        if (!value.length || !title.length) continue;
        UIAction *action = [UIAction actionWithTitle:title image:nil identifier:nil handler:^(__unused UIAction *sender) {
            if (isLanguage) LGSetCurrentPrefsLanguageCode(value);
            else LGWritePreferenceObject(key, value);
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf || !weakButton) return;
            [strongSelf configureMenuButton:weakButton item:item];
            if ([item[@"reload_on_change"] boolValue]) [strongSelf updateVisibleValueControlledItemsAnimated:YES];
            [strongSelf updateApplyBarAnimated:YES];
        }];
        action.state = [value isEqualToString:current] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }
    LGSetMenuButtonTitle(button, selectedTitle ?: defaultTitle ?: @"", _accentColor);
    LGSetButtonPrimaryMenu(button, [UIMenu menuWithTitle:@"" children:actions]);
}
- (UIView *)menuControlBodyForItem:(NSDictionary *)item {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tintColor = _accentColor;
    button.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    button.contentEdgeInsets = UIEdgeInsetsMake(4.0, 8.0, 4.0, 8.0);
    button.imageEdgeInsets = UIEdgeInsetsMake(0.0, 6.0, 0.0, -6.0);
#pragma clang diagnostic pop
    [self configureMenuButton:button item:item];
    UIView *header = LGMakeControlHeader(item[@"title"], @[ button ], 12.0);
    return LGMakeControlBody([item[@"subtitle"] length] ? @[ header, LGMakeControlSubtitle(item[@"subtitle"]) ] : @[ header ]);
}
- (NSString *)segmentedSelectionValueForItem:(NSDictionary *)item {
    id stored = LGReadPreferenceObject(item[@"key"], nil);
    if ([stored isKindOfClass:NSString.class]) return stored;
    NSString *legacyKey = item[@"legacy_key"];
    id legacy = legacyKey.length ? LGReadPreferenceObject(legacyKey, nil) : nil;
    if ([legacy isKindOfClass:NSNumber.class] && ![legacy boolValue]) return @"none";
    return item[@"default"] ?: @"";
}
- (UIView *)segmentedControlBodyForItem:(NSDictionary *)item {
    NSArray<NSDictionary *> *choices = item[@"choices"];
    UISegmentedControl *segmented = [[UISegmentedControl alloc] initWithItems:[choices valueForKey:@"title"] ?: @[]];
    segmented.accessibilityIdentifier = item[@"key"];
    NSUInteger selected = [[choices valueForKey:@"value"] indexOfObject:[self segmentedSelectionValueForItem:item]];
    if (choices && selected != NSNotFound) segmented.selectedSegmentIndex = (NSInteger)selected;
    LGAddControlHandler(segmented, UIControlEventValueChanged, ^(UISegmentedControl *sender) {
        NSInteger index = sender.selectedSegmentIndex;
        if (index < 0 || ![choices[(NSUInteger)index][@"value"] length]) return;
        LGWritePreferenceObject(item[@"key"], choices[(NSUInteger)index][@"value"]);
        if ([item[@"reload_on_change"] boolValue]) [self updateVisibleValueControlledItemsAnimated:YES];
        [self updateApplyBarAnimated:YES];
    });
    NSMutableArray *views = [@[ LGMakeLabel(item[@"title"], 17.0, UIFontWeightSemibold, UIColor.labelColor, 1), segmented ] mutableCopy];
    if ([item[@"subtitle"] length]) [views addObject:LGMakeControlSubtitle(item[@"subtitle"])];
    return LGMakeControlBody(views);
}
- (UIView *)switchControlBodyForItem:(NSDictionary *)item {
    return LGMakeControlBody(@[
        LGMakeControlHeader(item[@"title"], @[ [self configuredToggleForItem:item] ], 12.0),
        LGMakeControlSubtitle(item[@"subtitle"]),
    ]);
}
// toggle_key adds a switch for the slider
- (UIView *)sliderControlBodyForItem:(NSDictionary *)item {
    NSString *key = item[@"key"];
    NSInteger decimals = [item[@"decimals"] integerValue];
    UISlider *slider = [[LGPrefsSliderClass() alloc] initWithFrame:CGRectZero];
    slider.minimumValue = [item[@"min"] doubleValue];
    slider.maximumValue = [item[@"max"] doubleValue];
    slider.value = [LGReadPreference(key, item[@"default"]) doubleValue];
    slider.minimumTrackTintColor = _accentColor;

    UILabel *valueLabel = LGMakeLabel(LGFormatSliderValue([LGReadPreference(key, item[@"default"]) doubleValue], decimals), 15.0, UIFontWeightSemibold, _accentColor, 1);
    valueLabel.font = [UIFont monospacedDigitSystemFontOfSize:15.0 weight:UIFontWeightSemibold];
    valueLabel.userInteractionEnabled = YES;
    [valueLabel addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleSliderValueLabelTapped:)]];
    objc_setAssociatedObject(slider, kLGDefaultValueKey, item[@"default"], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(slider, kLGPanelItemKey, item, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(slider, kLGValueLabelKey, valueLabel, OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(valueLabel, kLGSliderKey, slider, OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(valueLabel, kLGPanelItemKey, item, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UIButton *infoButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *infoConfig = [UIImageSymbolConfiguration configurationWithPointSize:14.0 weight:UIImageSymbolWeightSemibold];
    [infoButton setImage:[UIImage systemImageNamed:@"info.circle" withConfiguration:infoConfig] forState:UIControlStateNormal];
    infoButton.tintColor = UIColor.tertiaryLabelColor;
    objc_setAssociatedObject(infoButton, kLGInfoButtonKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LGSize(infoButton, 18.0, 18.0);
    __weak typeof(self) weakSelf = self;
    LGAddControlHandler(infoButton, UIControlEventTouchUpInside, ^(__unused UIControl *sender) {
        LGPresentInfoSheet(weakSelf.controlPresenter ?: weakSelf, item[@"title"], item[@"subtitle"]);
    });

    LGAddControlHandler(slider, UIControlEventValueChanged, ^(UISlider *sender) { valueLabel.text = LGFormatSliderValue(sender.value, decimals); });
    LGAddControlHandler(slider, UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel, ^(UISlider *sender) {
        valueLabel.text = LGFormatSliderValue(sender.value, decimals);
        LGWritePreferenceObject(key, @((CGFloat)sender.value));
        if ([key hasPrefix:@"Specular.Motion."] || [key hasSuffix:@".SpecularOpacity"]) [self commitLivePreference:key value:@((CGFloat)sender.value)];
    });

    NSMutableArray<UIView *> *accessories = [@[ valueLabel, infoButton ] mutableCopy];
    if (item[@"toggle_key"]) {
        NSMutableDictionary *toggleItem = [item mutableCopy];
        toggleItem[@"key"] = item[@"toggle_key"];
        toggleItem[@"default"] = item[@"toggle_default"];
        UISwitch *toggle = [self configuredToggleForItem:toggleItem];
        void (^applyEnabled)(BOOL) = ^(BOOL enabled) {
            slider.enabled = valueLabel.userInteractionEnabled = enabled;
            slider.alpha = valueLabel.alpha = enabled ? 1.0 : 0.35;
        };
        applyEnabled(toggle.isOn);
        LGAddControlHandler(toggle, UIControlEventValueChanged, ^(UISwitch *sender) { applyEnabled(sender.isOn); });
        [accessories insertObject:toggle atIndex:0];
    }
    return LGMakeControlBody(@[ LGMakeControlHeader(item[@"title"], accessories, 8.0), slider ]);
}
- (UIView *)colorControlBodyForItem:(NSDictionary *)item {
    NSString *key = item[@"key"];
    NSString *fallback = item[@"default"] ?: @"#FFFFFF00";
    id stored = LGReadPreferenceObject(key, fallback);
    UIView *well = LGMakeColorWell(LGColorFromRGBAHex([stored isKindOfClass:NSString.class] ? stored : fallback) ?: UIColor.clearColor, ^(UIColor *color) { LGWritePreferenceObject(key, LGRGBAHexFromColor(color)); });
    LGSize(well, 32.0, 32.0);
    return LGMakeControlBody(@[ LGMakeControlHeader(item[@"title"], @[ well ], 12.0), LGMakeControlSubtitle(item[@"subtitle"]) ]);
}
- (UIView *)stringControlBodyForItem:(NSDictionary *)item {
    NSString *key = item[@"key"], *fallback = item[@"default"];
    id stored = LGReadPreferenceObject(key, fallback);
    UILabel *valueLabel = LGMakeLabel([stored isKindOfClass:NSString.class] && [stored length] ? stored : fallback, 15.0, UIFontWeightSemibold, _accentColor, 1);
    valueLabel.font = [UIFont monospacedSystemFontOfSize:15.0 weight:UIFontWeightSemibold];
    valueLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [valueLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [valueLabel.widthAnchor constraintLessThanOrEqualToConstant:150.0].active = YES;
    objc_setAssociatedObject(valueLabel, kLGDefaultValueKey, fallback, OBJC_ASSOCIATION_COPY_NONATOMIC);

    UIView *header = LGMakeControlHeader(item[@"title"], @[ LGMakeChevron(), valueLabel ], 8.0);
    UIButton *button = LGMakeRowButton(LGMakeControlBody([item[@"subtitle"] length] ? @[ header, LGMakeControlSubtitle(item[@"subtitle"]) ] : @[ header ]));
    __weak typeof(self) weakSelf = self;
    __weak UILabel *weakValueLabel = valueLabel;
    LGAddControlHandler(button, UIControlEventTouchUpInside, ^(__unused UIControl *sender) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        NSString *current = weakValueLabel.text.length ? weakValueLabel.text : fallback;
        LGPresentTextInputSheet(strongSelf, item[@"title"], item[@"subtitle"], current, item[@"placeholder"], UIKeyboardTypeASCIICapable, YES, ^(NSString *input) {
            NSString *text = [input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!text.length) text = fallback ?: @"";
            weakValueLabel.text = text;
            LGWritePreferenceObject(key, text);
            NSString *ruleID = [strongSelf customRuleID];
            if (ruleID && [key hasSuffix:@".Name"])
                strongSelf->_screenTitle = strongSelf.title = strongSelf->_heroTitleLabel.text = LGCustomViewRuleName(ruleID);
        });
    });
    return button;
}
- (UIView *)navControlBodyForItem:(NSDictionary *)item {
    UIView *header = LGMakeControlHeader(item[@"title"], @[ LGMakeChevron() ], 12.0);
    UIButton *button = LGMakeRowButton(LGMakeControlBody([item[@"subtitle"] length] ? @[ header, LGMakeControlSubtitle(item[@"subtitle"]) ] : @[ header ]));
    objc_setAssociatedObject(button, kLGPanelItemKey, item, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    SEL action = [item[@"surface_identifier"] length] ? @selector(openSurfaceForNavigationButton:) : NSSelectorFromString(item[@"action"] ?: @"");
    if ([self respondsToSelector:action]) [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}
- (void)openSurfaceForNavigationButton:(UIButton *)button {
    NSDictionary *item = objc_getAssociatedObject(button, kLGPanelItemKey);
    NSString *identifier = item[@"surface_identifier"];
    if (!LGPrefsSurfaceIsKnown(identifier)) return;
    LGPSurfaceController *controller = [[LGPSurfaceController alloc] initWithTitle:LGPrefsSurfaceTitle(identifier) subtitle:LGPrefsSurfaceSubtitle(identifier) identifier:identifier items:LGPrefsSurfaceItems(identifier)];
    [self.navigationController pushViewController:controller animated:YES];
}
- (UIView *)preferenceControlBodyForItem:(NSDictionary *)item {
    NSString *type = item[@"type"];
    if ([type isEqualToString:@"nav"]) return [self navControlBodyForItem:item];
    if ([type isEqualToString:@"menu"]) return [self menuControlBodyForItem:item];
    if ([type isEqualToString:@"segmented"]) return [self segmentedControlBodyForItem:item];
    if ([type isEqualToString:@"switch"]) return [self switchControlBodyForItem:item];
    if ([type isEqualToString:@"color"]) return [self colorControlBodyForItem:item];
    if ([type isEqualToString:@"string"]) return [self stringControlBodyForItem:item];
    return [self sliderControlBodyForItem:item]; // slider and scale_override
}

- (void)setContentForResetRow:(LGPreferenceResetRow *)row item:(NSDictionary *)item {
    UIView *body = [self preferenceControlBodyForItem:item];
    row.contentView = body;
    __weak LGPreferenceResetRow *weakRow = row;
    UIAccessibilityCustomAction *reset = [[UIAccessibilityCustomAction alloc] initWithName:LGLocalized(@"prefs.button.reset") actionHandler:^BOOL(__unused UIAccessibilityCustomAction *action) {
        LGPreferenceResetRow *target = weakRow;
        if (!target || !target.reset) return NO;
        [target resetTapped];
        return YES;
    }];
    BOOL (^addReset)(UIView *) = ^BOOL(UIView *view) {
        if ([view isKindOfClass:UIControl.class] && !objc_getAssociatedObject(view, kLGInfoButtonKey))
            view.accessibilityCustomActions = [(view.accessibilityCustomActions ?: @[]) arrayByAddingObject:reset];
        return NO;
    };
    if ([body isKindOfClass:UIControl.class]) addReset(body);
    else LGFindDescendant(body, addReset);
}

- (void)resetPreferenceRow:(LGPreferenceResetRow *)row item:(NSDictionary *)item {
    NSString *key = item[@"key"];
    if ([key isEqualToString:kLGPrefsLanguageKey]) {
        LGSetCurrentPrefsLanguageCode(item[@"default"]);
        return;
    }
    for (NSString *ownedKey in [@[ key ] arrayByAddingObjectsFromArray:item[@"keys"] ?: @[]]) {
        if (LGReadPreferenceObject(ownedKey, nil)) LGRemovePreference(ownedKey);
    }
    [self setContentForResetRow:row item:item];
    if ([item[@"type"] isEqualToString:@"switch"]) {
        [self updatePanelsControlledByEnabledKey:key enabled:[LGReadPreference(key, item[@"default"]) boolValue] animated:YES];
    }
    [self updateVisibleValueControlledItemsAnimated:YES];
    if (self.isViewLoaded) [self updateApplyBarAnimated:YES];
}

- (UIView *)controlBodyForItem:(NSDictionary *)item {
    if (![item[@"key"] length]) return [self preferenceControlBodyForItem:item];

    LGPreferenceResetRow *row = [[LGPreferenceResetRow alloc] initWithFrame:CGRectZero];
    __weak typeof(self) weakSelf = self;
    row.willSwipe = ^(LGPreferenceResetRow *swiped) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (strongSelf->_swipedPreferenceRow != swiped) [strongSelf->_swipedPreferenceRow closeAnimated:YES];
        strongSelf->_swipedPreferenceRow = swiped;
    };
    row.reset = ^(LGPreferenceResetRow *swiped) { [weakSelf resetPreferenceRow:swiped item:item]; };
    [self setContentForResetRow:row item:item];
    return row;
}

- (UIView *)groupedPanelForItems:(NSArray<NSDictionary *> *)items {
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:items.count];
    for (NSDictionary *item in items) {
        UIView *body = [self controlBodyForItem:item];
        objc_setAssociatedObject(body, kLGPanelItemKey, item, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [rows addObject:body];
    }
    return LGMakeGroupedPanel(rows);
}
- (void)appendPanelForItems:(NSArray<NSDictionary *> *)items controllers:(NSDictionary<NSString *, id> *)controllers {
    UIView *panel = [self groupedPanelForItems:items];
    BOOL enabled = YES;
    for (NSString *key in controllers) enabled = enabled && [LGReadPreference(key, controllers[key]) boolValue];
    if (controllers.count) objc_setAssociatedObject(panel, kLGPanelControllersKey, controllers, OBJC_ASSOCIATION_COPY_NONATOMIC);
    panel.alpha = enabled ? 1.0 : 0.42;
    panel.userInteractionEnabled = enabled;
    [_contentStack addArrangedSubview:panel];
}
// fps slider, enable switch and scale get their own panels
- (void)appendSurfaceGroupItems:(NSArray<NSDictionary *> *)items {
    NSMutableArray<NSDictionary *> *rest = [items mutableCopy];
    NSMutableDictionary<NSString *, id> *controllers = [NSMutableDictionary dictionary];
    void (^addController)(NSMutableDictionary *, NSString *, id) = ^(NSMutableDictionary *into, NSString *key, id fallback) {
        if (key.length && !into[key]) into[key] = fallback ?: @YES;
    };
    NSDictionary *item = rest.firstObject;
    if ([item[@"type"] isEqualToString:@"slider"] && [item[@"key"] hasSuffix:@".FPS"]) {
        [self appendPanelForItems:@[ item ] controllers:nil];
        [rest removeObjectAtIndex:0];
        item = rest.firstObject;
    }
    if ([item[@"type"] isEqualToString:@"switch"] && [item[@"controls_following_panel"] boolValue]) {
        NSMutableDictionary *parent = [NSMutableDictionary dictionary];
        addController(parent, item[@"enabled_key"], item[@"enabled_default"]);
        [self appendPanelForItems:@[ item ] controllers:parent];
        addController(controllers, item[@"key"], item[@"default"]);
        [rest removeObjectAtIndex:0];
        item = rest.firstObject;
    }
    if ([item[@"type"] isEqualToString:@"scale_override"]) {
        [self appendPanelForItems:@[ item ] controllers:controllers];
        [rest removeObjectAtIndex:0];
        item = rest.firstObject;
    }
    if (!item) return;
    addController(controllers, item[@"enabled_key"], item[@"enabled_default"]);
    [self appendPanelForItems:rest controllers:controllers];
}
@end
