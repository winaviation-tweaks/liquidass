#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <float.h>
#import <string.h>
#import <stdio.h>
#import "../LiquidAssPrefs/LGPrefsLiquidSlider.h"
#import "../LiquidAssPrefs/LGPrefsLiquidSwitch.h"
#pragma clang diagnostic ignored "-Wunused-function"
#import "../Shared/LGSharedSupport.h"
#import "../Shared/LGLiveBackdropView.h"
#import "../Shared/LGFramework.h"
#import "../Shared/LGGlassKit.h"
#import "../Shared/LGLiquidMotion.h"
#import "../Shared/LGLensRectState.h"

static void *kLGSettingsBackButtonKey = &kLGSettingsBackButtonKey;
static void *kLGSettingsStockBackStateKey = &kLGSettingsStockBackStateKey;
static void *kLGSettingsBackTransitionKey = &kLGSettingsBackTransitionKey;
static void *kLGLiquidAssEntryFooterKey = &kLGLiquidAssEntryFooterKey;
static BOOL gLGSettingsControlsEnabled = NO;
static void LGRefreshSettingsSearchFooters(void);
static id LGPreferenceSpecifierProperty(id specifier, NSString *key) {
    SEL selector = NSSelectorFromString(@"propertyForKey:");
    if (!specifier || ![specifier respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL, NSString *))objc_msgSend)(specifier, selector, key);
}

static BOOL LGIsLiquidAssPreferenceLoaderCell(UITableViewCell *cell) {
    id specifier = nil;
    if ([cell respondsToSelector:NSSelectorFromString(@"specifier")]) {
        specifier = ((id (*)(id, SEL))objc_msgSend)(cell,
                                                    NSSelectorFromString(@"specifier"));
    }
    for (NSString *key in @[@"lazy-bundle", @"bundle", @"bundlePath"]) {
        id value = LGPreferenceSpecifierProperty(specifier, key);
        if ([[value description] containsString:@"LiquidAssPrefs"]) return YES;
    }

    NSString *title = cell.textLabel.text ?: LGPreferenceSpecifierProperty(specifier, @"label");
    id detail = LGPreferenceSpecifierProperty(specifier, @"detail");
    return [title isEqualToString:@"Liquid (Gl)ass"] &&
           [[detail description] containsString:@"LGPRootListController"];
}

static void LGUpdateLiquidAssEntryFooter(UITableViewCell *cell) {
    UILabel *footer = objc_getAssociatedObject(cell, kLGLiquidAssEntryFooterKey);
    if (!gLGSettingsControlsEnabled) {
        footer.hidden = YES;
        return;
    }
    if (!LGIsLiquidAssPreferenceLoaderCell(cell)) {
        footer.hidden = YES;
        return;
    }
    if (!footer) {
        footer = [[UILabel alloc] initWithFrame:CGRectZero];
        footer.text = @"dylv";
        footer.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightRegular];
        footer.textColor = UIColor.tertiaryLabelColor;
        footer.textAlignment = NSTextAlignmentRight;
        footer.userInteractionEnabled = NO;
        footer.accessibilityElementsHidden = YES;
        [cell.contentView addSubview:footer];
        objc_setAssociatedObject(cell, kLGLiquidAssEntryFooterKey, footer,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    footer.hidden = NO;
    [cell.contentView bringSubviewToFront:footer];
    CGFloat width = MIN(120.0, CGRectGetWidth(cell.contentView.bounds) * 0.42);
    footer.frame = CGRectMake(CGRectGetWidth(cell.contentView.bounds) - width - 8.0,
                              CGRectGetHeight(cell.contentView.bounds) - 14.0,
                              width, 12.0);
}

static const CGFloat kLGSidebarBorderWidth = 1.0;
static const CGFloat kLGSidebarBorderAlpha = 0.65;
static const CGFloat kLGSidebarBorderWhiteDark = 0.32;
static const CGFloat kLGSidebarTintAlpha = 0.88;

static UIColor *LGSidebarBorderColor(UIView *view) {
    BOOL dark = view.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    return dark ? [UIColor colorWithWhite:kLGSidebarBorderWhiteDark
                                    alpha:kLGSidebarBorderAlpha]
                : [UIColor.whiteColor colorWithAlphaComponent:kLGSidebarBorderAlpha];
}

static UIColor *LGSidebarTintBaseColor(void) {
    UIColor *base = nil;
    SEL selector = NSSelectorFromString(@"tableCellGroupedBackgroundColor");
    if ([UIColor respondsToSelector:selector]) {
        base = ((UIColor *(*)(Class, SEL))objc_msgSend)(UIColor.class, selector);
    }
    if (!base) {
        if (@available(iOS 13.0, *)) base = UIColor.secondarySystemGroupedBackgroundColor;
    }
    return base ?: UIColor.whiteColor;
}

static BOOL LGSettingsFeatureEnabled(void) {
    id settings = LGGlassPreferenceValue(@"SettingsControls.Enabled");

    return ![settings respondsToSelector:@selector(boolValue)] ||
           [settings boolValue];
}

static void LGRefreshGlobalControlEnablement(void) {
    gLGSettingsControlsEnabled = LGSettingsFeatureEnabled();
    LGRefreshSettingsSearchFooters();
}

static void *kLGSettingsSearchFooterKey = &kLGSettingsSearchFooterKey;
static void *kLGSettingsSearchReferenceKey = &kLGSettingsSearchReferenceKey;
static void *kLGSettingsSearchInsetsKey = &kLGSettingsSearchInsetsKey;
static void *kLGSettingsSearchPinnedKey = &kLGSettingsSearchPinnedKey;
static NSHashTable *sLGSettingsSearchFooters;

@class LGSettingsSearchFooter;
@interface LGSettingsSearchReference : NSObject
@property (nonatomic, weak) LGSettingsSearchFooter *footer;
@end
@implementation LGSettingsSearchReference
@end

static UIScrollView *LGSettingsSearchScrollView(UIView *view, NSUInteger depth) {
    if ([view isKindOfClass:UIScrollView.class]) return (UIScrollView *)view;
    if (depth >= 4) return nil;
    for (UIView *child in view.subviews) {
        UIScrollView *scroll = LGSettingsSearchScrollView(child, depth + 1);
        if (scroll) return scroll;
    }
    return nil;
}

@interface LGSettingsSearchFooter : NSObject <UISearchBarDelegate>
@property (nonatomic, weak) UIViewController *owner;
@property (nonatomic, strong) UISearchController *controller;
@property (nonatomic, strong) LGSearchPillView *pill;
@property (nonatomic, strong) LGButtonView *closeButton;
@property (nonatomic, strong) UIView *fade;
@property (nonatomic, weak) UIWindow *window;
@property (nonatomic, strong) NSHashTable<UIScrollView *> *scrollViews;
@property (nonatomic, assign) CGRect keyboardFrame;
@property (nonatomic, assign) BOOL originalSearchHidden;
@property (nonatomic, assign) BOOL originalSearchInteraction;
@property (nonatomic, assign) CGRect columnFrame;
@property (nonatomic, assign) UIEdgeInsets safeAreaInsets;
@property (nonatomic, assign) BOOL updating;
@property (nonatomic, assign) BOOL pendingUpdate;
- (void)update;
- (void)queueUpdate;
- (void)restore;
- (void)finishSearch;
@end

@implementation LGSettingsSearchFooter
- (instancetype)initWithOwner:(UIViewController *)owner controller:(UISearchController *)controller {
    self = [super init];
    if (!self) return nil;
    self.owner = owner;
    self.controller = controller;
    self.originalSearchHidden = controller.searchBar.hidden;
    self.originalSearchInteraction = controller.searchBar.userInteractionEnabled;
    self.keyboardFrame = CGRectNull;
    self.scrollViews = [NSHashTable weakObjectsHashTable];
    UISearchBar *searchBar = [[UISearchBar alloc] initWithFrame:CGRectZero];
    searchBar.placeholder = controller.searchBar.placeholder;
    searchBar.text = controller.searchBar.text;
    searchBar.delegate = self;
    Class dictationClass = NSClassFromString(@"UIDictationController");
    if ([dictationClass respondsToSelector:NSSelectorFromString(@"sharedInstance")] &&
        [dictationClass instancesRespondToSelector:NSSelectorFromString(@"startDictation")]) {
        searchBar.showsBookmarkButton = YES;
        [searchBar setImage:[UIImage systemImageNamed:@"mic" withConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:20.0 weight:UIImageSymbolWeightRegular]]
            forSearchBarIcon:UISearchBarIconBookmark state:UIControlStateNormal];
        searchBar.searchTextField.rightView.accessibilityLabel =
            [[NSBundle bundleForClass:UISearchBar.class] localizedStringForKey:@"Dictate" value:nil table:nil];
    }
    self.pill = [[LGSearchPillView alloc] initWithSearchBar:searchBar];
    self.closeButton = [[LGButtonView alloc] initWithFrame:CGRectMake(0.0, 0.0, 48.0, 48.0)
        symbolName:@"xmark" blurRadius:2.0];
    self.closeButton.glyphImageView.image = [UIImage systemImageNamed:@"xmark" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:21.0 weight:UIImageSymbolWeightRegular]];
    LGLiveBackdropView *closeGlass = [[LGLiveBackdropView alloc] initWithFrame:self.closeButton.bounds
        groupName:nil filterType:LGFilterTypeForHostPrefix(@"Spotlight")];
    if (closeGlass) {
        closeGlass.layer.cornerRadius = 24.0;
        closeGlass.layer.cornerCurve = kCACornerCurveCircular;
        closeGlass.tag = 998;
        [self.closeButton.lgView removeFromSuperview];
        self.closeButton.lgView = closeGlass;
        [self.closeButton.backgroundContainer insertSubview:closeGlass atIndex:0];
        self.closeButton.darkTintView.hidden = YES;
    }
    self.closeButton.isAccessibilityElement = YES;
    self.closeButton.accessibilityTraits = UIAccessibilityTraitButton;
    self.closeButton.accessibilityLabel = [[NSBundle bundleForClass:UISearchBar.class]
        localizedStringForKey:@"Cancel" value:nil table:nil];
    __weak typeof(self) weakSelf = self;
    self.closeButton.actionHandler = ^{
        LGSettingsSearchFooter *footer = weakSelf;
        [footer searchBarCancelButtonClicked:footer.pill.searchBar];
    };
    Class fadeClass = NSClassFromString(@"LGNavigationTopFadeView");
    if (fadeClass && [fadeClass isSubclassOfClass:UIView.class]) {
        self.fade = [[fadeClass alloc] initWithFrame:CGRectZero];
        self.fade.transform = CGAffineTransformMakeScale(1.0, -1.0);
        self.fade.userInteractionEnabled = NO;
    }
    LGSettingsSearchReference *reference = [LGSettingsSearchReference new];
    reference.footer = self;
    objc_setAssociatedObject(controller.searchBar, kLGSettingsSearchReferenceKey, reference,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    controller.searchBar.hidden = YES;
    controller.searchBar.userInteractionEnabled = NO;
    owner.navigationItem.searchController = nil;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:)
        name:UIKeyboardWillChangeFrameNotification object:nil];
    return self;
}
- (void)searchBarTextDidBeginEditing:(UISearchBar *)searchBar {
    self.owner.navigationItem.searchController = self.controller;
    self.controller.searchBar.hidden = YES;
    [self queueUpdate];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        LGSettingsSearchFooter *footer = weakSelf;
        if (!footer.pill.searchBar.searchTextField.isFirstResponder) return;
        [footer.owner.navigationController.view layoutIfNeeded];
        footer.controller.active = YES;
        [footer queueUpdate];
    });
}
- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    self.controller.searchBar.text = searchText;
    [self.controller.searchResultsUpdater updateSearchResultsForSearchController:self.controller];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}
- (void)searchBarBookmarkButtonClicked:(UISearchBar *)searchBar {
    [searchBar becomeFirstResponder];
    __weak UISearchBar *weakSearchBar = searchBar;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!weakSearchBar.searchTextField.isFirstResponder) return;
        Class dictationClass = NSClassFromString(@"UIDictationController");
        SEL shared = NSSelectorFromString(@"sharedInstance");
        SEL start = NSSelectorFromString(@"startDictation");
        if (![dictationClass respondsToSelector:shared]) return;
        id dictation = ((id (*)(id, SEL))objc_msgSend)(dictationClass, shared);
        if ([dictation respondsToSelector:start]) ((void (*)(id, SEL))objc_msgSend)(dictation, start);
    });
}
- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar {
    BOOL wasActive = self.controller.active;
    self.controller.active = NO;
    [self finishSearch];
    if (!wasActive) self.owner.navigationItem.searchController = nil;
    [self queueUpdate];
}
- (void)finishSearch {
    [self.pill.searchBar resignFirstResponder];
    self.pill.searchBar.text = @"";
    self.controller.searchBar.text = @"";
}
- (void)updateInsetsForScrollView:(UIScrollView *)scroll {
    if (!scroll.window) return;
    NSDictionary *saved = objc_getAssociatedObject(scroll, kLGSettingsSearchInsetsKey);
    UIEdgeInsets current = scroll.contentInset;
    UIEdgeInsets indicators = scroll.verticalScrollIndicatorInsets;
    UIEdgeInsets original = saved ? [saved[@"original"] UIEdgeInsetsValue] : current;
    UIEdgeInsets originalIndicators = saved ? [saved[@"indicators"] UIEdgeInsetsValue] : indicators;
    if (saved && current.bottom != [saved[@"applied"] doubleValue]) original.bottom = current.bottom;
    if (saved && indicators.bottom != [saved[@"appliedIndicators"] doubleValue]) originalIndicators.bottom = indicators.bottom;
    CGRect search = [self.pill convertRect:self.pill.bounds toView:scroll];
    CGFloat extra = LGSearchPillContentInset(scroll.bounds, search, scroll.safeAreaInsets.bottom);
    current.bottom = MAX(original.bottom, extra);
    indicators.bottom = MAX(originalIndicators.bottom, extra);
    objc_setAssociatedObject(scroll, kLGSettingsSearchInsetsKey,
        @{@"original": [NSValue valueWithUIEdgeInsets:original],
          @"indicators": [NSValue valueWithUIEdgeInsets:originalIndicators],
          @"applied": @(current.bottom), @"appliedIndicators": @(indicators.bottom)},
        OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self.scrollViews addObject:scroll];
    if (!UIEdgeInsetsEqualToEdgeInsets(scroll.contentInset, current)) scroll.contentInset = current;
    if (!UIEdgeInsetsEqualToEdgeInsets(scroll.verticalScrollIndicatorInsets, indicators)) scroll.verticalScrollIndicatorInsets = indicators;
}
- (void)update {
    if (self.updating) return;
    self.updating = YES;
    UIViewController *owner = self.owner;
    UINavigationController *navigation = owner.navigationController;
    UIWindow *window = navigation.view.window ?: self.controller.viewIfLoaded.window ?: self.window;
    BOOL visible = owner && gLGSettingsControlsEnabled && window && navigation.topViewController == owner &&
        (owner.viewIfLoaded.window || self.controller.active);
    UIViewController *presented = navigation.presentedViewController ?: owner.presentedViewController;
    if (presented && presented != self.controller) visible = NO;
    self.pill.hidden = !visible;
    self.fade.hidden = !visible;
    BOOL editing = self.controller.active || self.pill.searchBar.searchTextField.isFirstResponder;
    self.closeButton.hidden = !visible || !editing;
    if (visible) {
        self.window = window;
        UIView *host = self.controller.active && self.controller.viewIfLoaded.window == window
            ? self.controller.viewIfLoaded : window;
        if (self.fade.superview != host && self.fade) [host addSubview:self.fade];
        if (self.pill.superview != host) [host addSubview:self.pill];
        if (self.closeButton.superview != host) [host addSubview:self.closeButton];
        self.controller.searchBar.hidden = YES;
        if (navigation.view.window == window) {
            self.columnFrame = [navigation.view convertRect:navigation.view.bounds toView:window];
            self.safeAreaInsets = navigation.view.safeAreaInsets;
        } else if (CGRectIsEmpty(self.columnFrame)) {
            self.columnFrame = window.bounds;
            self.safeAreaInsets = window.safeAreaInsets;
        }
        CGRect column = self.columnFrame;
        CGRect keyboard = CGRectIsNull(self.keyboardFrame) ? CGRectNull :
            [window convertRect:self.keyboardFrame fromWindow:nil];
        CGRect search = LGSearchPillFrame(column, self.safeAreaInsets, keyboard);
        CGRect close = CGRectMake(CGRectGetMaxX(search) - 48.0, search.origin.y, 48.0, search.size.height);
        if (editing) search.size.width = MAX(0.0, search.size.width - 56.0);
        [self.closeButton updateLayoutWithFrame:[host convertRect:close fromView:window]];
        CGRect frame = [host convertRect:search fromView:window];
        if (!CGRectEqualToRect(self.pill.frame, frame)) self.pill.frame = frame;
        self.pill.glassEnabled = lgHostEnabled(@"Spotlight");
        self.closeButton.lgView.hidden = !self.pill.glassEnabled;
        self.closeButton.backgroundContainer.backgroundColor = self.pill.glassEnabled
            ? UIColor.clearColor : UIColor.secondarySystemGroupedBackgroundColor;
        [self.pill setNeedsLayout];
        if (self.pill.searchBar.showsBookmarkButton)
            self.pill.searchBar.searchTextField.rightView.accessibilityLabel =
                [[NSBundle bundleForClass:UISearchBar.class] localizedStringForKey:@"Dictate" value:nil table:nil];
        CGRect fade = [host convertRect:LGSearchPillBottomFadeFrame(column, search) fromView:window];
        self.fade.bounds = CGRectMake(0.0, 0.0, fade.size.width, fade.size.height);
        self.fade.center = CGPointMake(CGRectGetMidX(fade), CGRectGetMidY(fade));
        if (self.fade) [host bringSubviewToFront:self.fade];
        [host bringSubviewToFront:self.pill];
        [host bringSubviewToFront:self.closeButton];
        [self updateInsetsForScrollView:LGSettingsSearchScrollView(owner.viewIfLoaded, 0)];
        [self updateInsetsForScrollView:LGSettingsSearchScrollView(self.controller.searchResultsController.viewIfLoaded, 0)];
    }
    self.updating = NO;
}
- (void)queueUpdate {
    if (self.pendingUpdate) return;
    self.pendingUpdate = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        LGSettingsSearchFooter *footer = weakSelf;
        footer.pendingUpdate = NO;
        [footer update];
    });
}
- (void)keyboardChanged:(NSNotification *)notification {
    self.keyboardFrame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationOptions options = [notification.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16;
    [UIView animateWithDuration:duration delay:0.0 options:options | UIViewAnimationOptionBeginFromCurrentState
        animations:^{ [self update]; } completion:nil];
}
- (void)restore {
    [self.pill restoreAppearance];
    [self.pill.searchBar resignFirstResponder];
    self.pill.searchBar.delegate = nil;
    self.controller.active = NO;
    objc_setAssociatedObject(self.controller.searchBar, kLGSettingsSearchReferenceKey, nil, OBJC_ASSOCIATION_ASSIGN);
    self.controller.searchBar.hidden = self.originalSearchHidden;
    self.controller.searchBar.userInteractionEnabled = self.originalSearchInteraction;
    self.owner.navigationItem.searchController = self.controller;
    for (UIScrollView *scroll in self.scrollViews) {
        NSDictionary *saved = objc_getAssociatedObject(scroll, kLGSettingsSearchInsetsKey);
        UIEdgeInsets current = scroll.contentInset;
        UIEdgeInsets indicators = scroll.verticalScrollIndicatorInsets;
        if (saved && current.bottom == [saved[@"applied"] doubleValue])
            current.bottom = [saved[@"original"] UIEdgeInsetsValue].bottom;
        if (saved && indicators.bottom == [saved[@"appliedIndicators"] doubleValue])
            indicators.bottom = [saved[@"indicators"] UIEdgeInsetsValue].bottom;
        scroll.contentInset = current;
        scroll.verticalScrollIndicatorInsets = indicators;
        objc_setAssociatedObject(scroll, kLGSettingsSearchInsetsKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }
    [self.pill removeFromSuperview];
    [self.fade removeFromSuperview];
    [self.closeButton removeFromSuperview];
}
- (void)dealloc {
    [self.pill removeFromSuperview];
    [self.fade removeFromSuperview];
    [self.closeButton removeFromSuperview];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}
@end

static void LGUpdateSettingsSearchFooter(UIViewController *owner) {
    LGSettingsSearchFooter *footer = objc_getAssociatedObject(owner, kLGSettingsSearchFooterKey);
    NSNumber *originalPinned = objc_getAssociatedObject(owner, kLGSettingsSearchPinnedKey);
    BOOL pinned = gLGSettingsControlsEnabled &&
        owner.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad;
    if (pinned && !originalPinned)
        objc_setAssociatedObject(owner, kLGSettingsSearchPinnedKey,
            @(owner.navigationItem.hidesSearchBarWhenScrolling), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    else if (!pinned && originalPinned) {
        owner.navigationItem.hidesSearchBarWhenScrolling = originalPinned.boolValue;
        objc_setAssociatedObject(owner, kLGSettingsSearchPinnedKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }
    if (!gLGSettingsControlsEnabled || owner.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        objc_setAssociatedObject(owner, kLGSettingsSearchFooterKey, nil, OBJC_ASSOCIATION_ASSIGN);
        [footer restore];
        if (gLGSettingsControlsEnabled && owner.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad)
            owner.navigationItem.hidesSearchBarWhenScrolling = NO;
        return;
    }
    if (!footer) {
        UISearchController *controller = owner.navigationItem.searchController;
        if (!controller || ![NSStringFromClass(controller.searchBar.class) isEqualToString:@"PSKeyboardNavigationSearchBar"])
            return;
        footer = [[LGSettingsSearchFooter alloc] initWithOwner:owner controller:controller];
        objc_setAssociatedObject(owner, kLGSettingsSearchFooterKey, footer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!sLGSettingsSearchFooters) sLGSettingsSearchFooters = [NSHashTable weakObjectsHashTable];
        [sLGSettingsSearchFooters addObject:footer];
    }
    [footer update];
}

static void LGRefreshSettingsSearchFooters(void) {
    for (LGSettingsSearchFooter *footer in sLGSettingsSearchFooters.allObjects)
        LGUpdateSettingsSearchFooter(footer.owner);
}

static BOOL LGControllerContainsLiquidAssPrefs(UIViewController *controller) {
    if (!controller) return NO;
    if ([[NSBundle bundleForClass:controller.class].bundleIdentifier
         isEqualToString:@"dylv.liquidassprefs"] ||
        [NSStringFromClass(controller.class) hasPrefix:@"LG"]) return YES;
    for (UIViewController *child in controller.childViewControllers)
        if (LGControllerContainsLiquidAssPrefs(child)) return YES;
    return controller.presentedViewController &&
           LGControllerContainsLiquidAssPrefs(controller.presentedViewController);
}

static BOOL LGSettingsChromeEnabledForView(UIView *view) {
    if (gLGSettingsControlsEnabled) return YES;
    if (LGViewIsInLiquidAssPrefs(view)) return YES;
    return LGControllerContainsLiquidAssPrefs(view.window.rootViewController);
}

@interface LGSettingsBackButton : UIControl
@property (nonatomic, strong) LGButtonView *visual;
@property (nonatomic, weak) UINavigationController *navigationController;
@property (nonatomic, weak) UIView *stockButton;
@end

@implementation LGSettingsBackButton
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    _visual = [[LGButtonView alloc] initWithFrame:self.bounds
                                       symbolName:@"chevron.left"
                                       blurRadius:2.0];
    _visual.glyphImageView.image = [UIImage systemImageNamed:@"chevron.left" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:21.0 weight:UIImageSymbolWeightRegular]];
    _visual.userInteractionEnabled = NO;
    [self addSubview:_visual];
    [self addTarget:self action:@selector(lg_pop)
        forControlEvents:UIControlEventTouchUpInside];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [self.visual updateLayoutWithFrame:self.bounds];
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL tracking = [super beginTrackingWithTouch:touch withEvent:event];
    if (tracking) [self.visual handleTouchDownAtPoint:[touch locationInView:self.visual]];
    return tracking;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL tracking = [super continueTrackingWithTouch:touch withEvent:event];
    [self.visual handleTouchMovedToPoint:[touch locationInView:self.visual]];
    return tracking;
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    [self.visual handleTouchEnded];
    [super endTrackingWithTouch:touch withEvent:event];
}
- (void)cancelTrackingWithEvent:(UIEvent *)event {
    [self.visual handleTouchEnded];
    [super cancelTrackingWithEvent:event];
}
- (BOOL)lg_invokeView:(UIView *)view {
    if ([view isKindOfClass:UIControl.class] && ((UIControl *)view).allTargets.count) {
        [(UIControl *)view sendActionsForControlEvents:UIControlEventTouchUpInside];
        return YES;
    }
    for (UIGestureRecognizer *recognizer in view.gestureRecognizers) {
        NSArray *targets = nil;
        @try { targets = [recognizer valueForKey:@"_targets"]; }
        @catch (__unused NSException *exception) {}
        for (id targetAction in targets) {
            id target = nil;
            NSString *actionName = nil;
            @try {
                target = [targetAction valueForKey:@"target"];
                actionName = [targetAction valueForKey:@"action"];
            } @catch (__unused NSException *exception) {}
            SEL action = NSSelectorFromString(actionName);
            if (target && action && [target respondsToSelector:action]) {
                ((void (*)(id, SEL, id))objc_msgSend)(target, action, recognizer);
                return YES;
            }
        }
    }
    for (UIView *subview in view.subviews)
        if ([self lg_invokeView:subview]) return YES;
    return NO;
}
- (void)lg_pop {
    if (![self lg_invokeView:self.stockButton])
        [self.navigationController popViewControllerAnimated:YES];
}
@end

static UIView *LGSettingsDescendantNamed(UIView *root, NSString *name) {
    for (UIView *subview in root.subviews) {
        if ([NSStringFromClass(subview.class) isEqualToString:name]) return subview;
        UIView *found = LGSettingsDescendantNamed(subview, name);
        if (found) return found;
    }
    return nil;
}

static void LGRestoreSettingsStockBackButtons(UIView *content) {
    for (UIView *stock in content.subviews) {
        NSDictionary *original = objc_getAssociatedObject(stock, kLGSettingsStockBackStateKey);
        if (!original) continue;
        objc_setAssociatedObject(stock, kLGSettingsStockBackStateKey, nil, OBJC_ASSOCIATION_ASSIGN);
        stock.hidden = [original[@"hidden"] boolValue];
        stock.alpha = [original[@"alpha"] doubleValue];
        stock.userInteractionEnabled = [original[@"interaction"] boolValue];
    }
}

static void LGHideSettingsStockBackButtons(UIView *content) {
    for (UIView *candidate in content.subviews) {
        if (![NSStringFromClass(candidate.class) isEqualToString:@"_UIButtonBarButton"] ||
            !LGSettingsDescendantNamed(candidate, @"_UIBackButtonMaskView")) continue;
        if (!objc_getAssociatedObject(candidate, kLGSettingsStockBackStateKey))
            objc_setAssociatedObject(candidate, kLGSettingsStockBackStateKey,
                @{@"hidden": @(candidate.hidden), @"alpha": @(candidate.alpha),
                  @"interaction": @(candidate.userInteractionEnabled)}, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        candidate.hidden = YES;
        candidate.alpha = 0.0;
        candidate.userInteractionEnabled = NO;
    }
}

static void LGAnimateSettingsBackTransition(UIView *button, NSMutableDictionary *state) {
    if (!button || !state || [state[@"started"] boolValue]) return;
    state[@"started"] = @YES;
    state[@"button"] = button;
    state[@"filters"] = button.layer.filters ?: NSNull.null;
    state[@"alpha"] = @(button.alpha);
    BOOL popping = [state[@"popping"] boolValue];
    @try {
        Class filterClass = NSClassFromString(@"CAFilter");
        SEL selector = NSSelectorFromString(@"filterWithType:");
        id blur = [filterClass respondsToSelector:selector]
            ? ((id (*)(id, SEL, NSString *))objc_msgSend)(filterClass, selector, @"gaussianBlur") : nil;
        if (blur) {
            [blur setValue:@"lgBackExit" forKey:@"name"];
            [blur setValue:(popping ? @4.0 : @0.0) forKey:@"inputRadius"];
            button.layer.filters = [(button.layer.filters ?: @[]) arrayByAddingObject:blur];
            CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"filters.lgBackExit.inputRadius"];
            animation.fromValue = popping ? @0.0 : @4.0;
            animation.toValue = popping ? @4.0 : @0.0;
            animation.duration = 0.14;
            animation.beginTime = [button.layer convertTime:CACurrentMediaTime() fromLayer:nil] + (popping ? 0.0 : 0.04);
            animation.fillMode = kCAFillModeBackwards;
            animation.timingFunction = [CAMediaTimingFunction functionWithName:
                popping ? kCAMediaTimingFunctionEaseIn : kCAMediaTimingFunctionEaseOut];
            [button.layer addAnimation:animation forKey:@"lgBackExitBlur"];
        }
    } @catch (__unused NSException *exception) {}
    if (!popping) [UIView performWithoutAnimation:^{ button.alpha = 0.0; }];
    [UIView animateWithDuration:0.14 delay:popping ? 0.04 : 0.0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                            (popping ? UIViewAnimationOptionCurveEaseIn : UIViewAnimationOptionCurveEaseOut)
                     animations:^{ button.alpha = popping ? 0.0 : [state[@"alpha"] doubleValue]; }
                     completion:nil];
}

static void LGUpdateSettingsBackButton(UINavigationBar *bar) {
    if (!bar.window) return;
    BOOL insideLiquidAssPrefs = LGViewIsInLiquidAssPrefs(bar);
    UIView *content = nil;
    for (UIView *subview in bar.subviews)
        if ([NSStringFromClass(subview.class) isEqualToString:@"_UINavigationBarContentView"]) {
            content = subview;
            break;
        }
    if (!content) return;
    LGSettingsBackButton *installed =
        objc_getAssociatedObject(content, kLGSettingsBackButtonKey);
    if (!gLGSettingsControlsEnabled) {
        LGRestoreSettingsStockBackButtons(content);
        [installed removeFromSuperview];
        objc_setAssociatedObject(content, kLGSettingsBackButtonKey, nil,
                                 OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    UINavigationController *navigation = nil;
    for (UIResponder *responder = bar; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:UINavigationController.class]) {
            navigation = (UINavigationController *)responder;
            break;
        }
    }
    if (installed && objc_getAssociatedObject(bar, kLGSettingsBackTransitionKey)) {
        LGHideSettingsStockBackButtons(content);
        [content bringSubviewToFront:installed];
        return;
    }
    if (!navigation || navigation.viewControllers.count <= 1 || !bar.backItem) {
        LGRestoreSettingsStockBackButtons(content);
        [installed removeFromSuperview];
        objc_setAssociatedObject(content, kLGSettingsBackButtonKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    NSString *navigationClass = NSStringFromClass(navigation.class);
    if (insideLiquidAssPrefs || LGControllerContainsLiquidAssPrefs(navigation) ||
        [[NSBundle bundleForClass:navigation.class].bundleIdentifier
            isEqualToString:@"dylv.liquidassprefs"] ||
        [navigationClass hasPrefix:@"LG"]) {
        LGRestoreSettingsStockBackButtons(content);
        [installed removeFromSuperview];
        objc_setAssociatedObject(content, kLGSettingsBackButtonKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    UIView *stock = nil;
    for (UIView *candidate in content.subviews)
        if ([NSStringFromClass(candidate.class) isEqualToString:@"_UIButtonBarButton"] &&
            LGSettingsDescendantNamed(candidate, @"_UIBackButtonMaskView")) {
            stock = candidate;
            break;
        }
    if (!stock) return;
    LGSettingsBackButton *button = installed;
    if (!button) {
        button = [[LGSettingsBackButton alloc] initWithFrame:CGRectMake(16, 0, 44, 44)];
        [content addSubview:button];
        objc_setAssociatedObject(content, kLGSettingsBackButtonKey, button,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    button.navigationController = navigation;
    button.stockButton = stock;
    LGHideSettingsStockBackButtons(content);
    [UIView performWithoutAnimation:^{
        button.frame = CGRectMake(floor(MAX(16.0, bar.safeAreaInsets.left + 8.0)),
                                  floor(CGRectGetMidY(content.bounds) - 22.0), 44.0, 44.0);
        [button layoutIfNeeded];
    }];
    [content bringSubviewToFront:button];
    LGAnimateSettingsBackTransition(button, objc_getAssociatedObject(bar, kLGSettingsBackTransitionKey));
}

static void LGRefreshSettingsBackButtonForView(UIView *view) {
    for (UIView *ancestor = view.superview; ancestor; ancestor = ancestor.superview) {
        if (![ancestor isKindOfClass:UINavigationBar.class]) continue;
        LGUpdateSettingsBackButton((UINavigationBar *)ancestor);
        break;
    }
}

static NSDictionary *LGBeginSettingsBackTransition(UINavigationController *navigation,
                                                  BOOL animated, BOOL popping) {
    UINavigationBar *bar = navigation.navigationBar;
    if (!animated || !gLGSettingsControlsEnabled || !bar.window ||
        objc_getAssociatedObject(bar, kLGSettingsBackTransitionKey) ||
        LGViewIsInLiquidAssPrefs(bar) || LGControllerContainsLiquidAssPrefs(navigation)) return nil;
    LGUpdateSettingsBackButton(bar);
    UIView *button = LGSettingsDescendantNamed(bar, @"LGSettingsBackButton");
    NSMutableDictionary *state = [@{@"button": button ?: NSNull.null,
                            @"filters": button.layer.filters ?: NSNull.null,
                            @"alpha": @(button ? button.alpha : 1.0),
                            @"popping": @(popping)} mutableCopy];
    objc_setAssociatedObject(bar, kLGSettingsBackTransitionKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LGAnimateSettingsBackTransition(button, state);
    return state;
}

static void LGFinishSettingsBackTransition(UINavigationController *navigation, NSDictionary *state) {
    if (!state) return;
    UINavigationBar *bar = navigation.navigationBar;
    void (^finish)(void) = ^{
        if (objc_getAssociatedObject(bar, kLGSettingsBackTransitionKey) != state) return;
        objc_setAssociatedObject(bar, kLGSettingsBackTransitionKey, nil, OBJC_ASSOCIATION_ASSIGN);
        UIView *button = state[@"button"] == NSNull.null ? nil : state[@"button"];
        [button.layer removeAnimationForKey:@"lgBackExitBlur"];
        button.layer.filters = state[@"filters"] == NSNull.null ? nil : state[@"filters"];
        LGUpdateSettingsBackButton(bar);
        if (button.superview)
            [UIView animateWithDuration:0.12 animations:^{ button.alpha = [state[@"alpha"] doubleValue]; }];
    };
    BOOL registered = [navigation.transitionCoordinator animateAlongsideTransition:nil
        completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> context) { finish(); }];
    if (!registered) finish();
}


static BOOL LGSettingsShouldModifyCell(UIView *cell) {
    Class segmentCell = NSClassFromString(@"PSSegmentTableCell");
    Class sliderCell = NSClassFromString(@"PSSliderTableCell");
    return !(segmentCell && [cell isKindOfClass:segmentCell]) &&
           !(sliderCell && [cell isKindOfClass:sliderCell]);
}

static void LGUpdateSettingsCell(UITableViewCell *cell) {
    if (!gLGSettingsControlsEnabled) return;
    UIEdgeInsets inset = UIEdgeInsetsMake(0.0, 16.0, 0.0, 16.0);
    cell.separatorInset = inset;
    cell.layoutMargins = inset;
    cell.preservesSuperviewLayoutMargins = NO;
    if (!LGSettingsShouldModifyCell(cell)) return;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:cell];
    while (stack.count) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if (fabs(view.layer.cornerRadius - 10.0) <= 0.25 &&
            CGRectGetHeight(view.bounds) > 0.0)
            view.layer.cornerRadius = 27.0;
        [stack addObjectsFromArray:view.subviews];
    }
}


static const CGFloat kLGSidebarInset = 12.0;
static const CGFloat kLGSidebarCornerRadius = 24.0;
static const CGFloat kLGSidebarWidth = 340.0;
static const CGFloat kLGSettingsCellHeight = 52.0;

static const CGFloat kLGSidebarTopGap = 0.0;
static const CGFloat kLGSidebarBlurRadius = 8.0;
static const CGFloat kLGSidebarShadowOpacity = 0.08;
static const CGFloat kLGSidebarShadowRadius = 16.0;
static const CGFloat kLGSidebarShadowOffsetX = 5.0;
static void *kLGSidebarPanelKey = &kLGSidebarPanelKey;
static void *kLGSidebarLargeTitleKey = &kLGSidebarLargeTitleKey;
static void *kLGSidebarTitleViewKey = &kLGSidebarTitleViewKey;

static void LGUpdateSidebarTitle(UINavigationBar *bar, BOOL hidden) {
    for (UINavigationItem *item in bar.items) {
        NSDictionary *saved = objc_getAssociatedObject(item, kLGSidebarTitleViewKey);
        if (hidden && item == bar.topItem) {
            if (!saved) {
                UIView *empty = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 1.0, 1.0)];
                empty.userInteractionEnabled = NO;
                empty.accessibilityElementsHidden = YES;
                saved = @{@"original": item.titleView ?: NSNull.null, @"empty": empty};
                objc_setAssociatedObject(item, kLGSidebarTitleViewKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (item.titleView != saved[@"empty"]) item.titleView = saved[@"empty"];
        } else if (saved) {
            if (item.titleView == saved[@"empty"])
                item.titleView = saved[@"original"] == NSNull.null ? nil : saved[@"original"];
            objc_setAssociatedObject(item, kLGSidebarTitleViewKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
    }
}

static void LGClearBackground(UIView *view) {
    if (!view) return;
    UIColor *clear = [UIColor colorWithRed:0.0 green:0.0 blue:0.0 alpha:0.0];
    if (![view.backgroundColor isEqual:clear]) view.backgroundColor = clear;
}

static UITableView *LGSidebarTableView(UIView *transitionView, BOOL clearing) {
    if (clearing) LGClearBackground(transitionView);
    for (UIView *wrapper in transitionView.subviews) {
        if (!isExactClass(wrapper, @"UIViewControllerWrapperView")) continue;
        if (clearing) LGClearBackground(wrapper);
        for (UIView *controllerView in wrapper.subviews) {
            if (clearing) LGClearBackground(controllerView);
            for (UIView *sub in controllerView.subviews) {
                if ([sub isKindOfClass:UITableView.class]) return (UITableView *)sub;
            }
        }
    }
    return nil;
}

static BOOL LGViewIsColumnContainer(UIView *view) {
    if (!isExactClass(view, @"UILayoutContainerView")) return NO;
    for (UIView *sub in view.subviews) {
        if (isExactClass(sub, @"UINavigationTransitionView")) return YES;
    }
    return NO;
}

static BOOL LGIsSettingsSidebarContainer(UIView *view) {
    if (!LGViewIsColumnContainer(view)) return NO;
    UIView *parent = view.superview;
    if (!isExactClass(parent, @"UILayoutContainerView")) return NO;

    BOOL sawOtherColumn = NO;
    for (UIView *sibling in parent.subviews) {
        if (sibling == view || !LGViewIsColumnContainer(sibling)) continue;
        sawOtherColumn = YES;
        if (CGRectGetWidth(sibling.bounds) <= CGRectGetWidth(view.bounds)) return NO;
    }
    return sawOtherColumn;
}

static void *kLGSidebarAppliedKey = &kLGSidebarAppliedKey;

static void LGUpdateSidebarFadeForScroll(UIScrollView *scroll) {
    if (!gLGSettingsControlsEnabled || !scroll.window) return;
    UIView *column = scroll.superview;
    while (column && !LGIsSettingsSidebarContainer(column)) column = column.superview;
    if (!column) return;
    for (UIView *child in column.subviews) {
        if (![child isKindOfClass:UINavigationBar.class]) continue;
        UINavigationBar *bar = (UINavigationBar *)child;
        SEL measurementKey = NSSelectorFromString(@"lg_sidebarTitleCollapseMeasurement");
        NSDictionary *measurement = objc_getAssociatedObject(bar, measurementKey);
        CGFloat width = CGRectGetWidth(bar.bounds);
        NSString *category = bar.traitCollection.preferredContentSizeCategory;
        if (!measurement || fabs([measurement[@"width"] doubleValue] - width) > 0.5 ||
            ![measurement[@"category"] isEqual:category]) {
            UINavigationBar *probe = [[UINavigationBar alloc] initWithFrame:bar.bounds];
            UINavigationItem *item = [[UINavigationItem alloc] initWithTitle:bar.topItem.title ?: @""];
            item.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;
            probe.prefersLargeTitles = YES;
            [probe setItems:@[item]];
            CGFloat expandedHeight = [probe sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height;
            item.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
            probe.prefersLargeTitles = NO;
            CGFloat collapsedHeight = [probe sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height;
            CGFloat distance = expandedHeight - collapsedHeight;
            if (distance <= 0.0) distance = [UIFont preferredFontForTextStyle:UIFontTextStyleLargeTitle].lineHeight;
            measurement = @{@"width": @(width), @"category": category ?: @"",
                            @"distance": @(distance)};
            objc_setAssociatedObject(bar, measurementKey, measurement, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        BOOL expanded = scroll.contentOffset.y + scroll.adjustedContentInset.top <
                        [measurement[@"distance"] doubleValue] - 0.5;
        SEL expandedKey = NSSelectorFromString(@"lg_sidebarVirtualLargeTitleExpanded");
        NSNumber *previous = objc_getAssociatedObject(bar, expandedKey);
        if (!previous || previous.boolValue != expanded) {
            objc_setAssociatedObject(bar, expandedKey, @(expanded), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [bar setNeedsLayout];
        }
    }
}


static const CGFloat kLGSidebarPressScale = 1.01;
static const CGFloat kLGSidebarGlowDiameterScale = 2.2;
static const NSInteger kLGSidebarGlowTag = 3;
static void *kLGSidebarPressHandlerKey = &kLGSidebarPressHandlerKey;

@interface LGSidebarPressHandler : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *panel;
@end

@implementation LGSidebarPressHandler

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}

- (void)lg_handlePress:(UILongPressGestureRecognizer *)gesture {
    CGPoint location = [gesture locationInView:self.panel];
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
            [self lg_setGlowVisible:YES at:location];
            [self lg_setPressed:YES];
            break;
        case UIGestureRecognizerStateChanged:
            [self lg_moveGlowTo:location];
            break;
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            [self lg_setGlowVisible:NO at:location];
            [self lg_setPressed:NO];
            break;
        default:
            break;
    }
}

- (void)lg_moveGlowTo:(CGPoint)point {
    UIView *container = self.panel;
    UIView *panel = objc_getAssociatedObject(container, kLGSidebarPanelKey);
    if (!panel) return;
    UIView *host = nil;
    for (UIView *sub in panel.subviews) {
        if (sub.tag == kLGSidebarGlowTag) { host = sub; break; }
    }
    if (![host isKindOfClass:LGVibranceGlowView.class]) return;

    CGPoint centre = [host convertPoint:point fromView:container];
    CGFloat diameter = CGRectGetWidth(panel.bounds) * kLGSidebarGlowDiameterScale;
    ((LGVibranceGlowView *)host).diameter = diameter;
    [(LGVibranceGlowView *)host moveToPoint:centre];
}

- (void)lg_setGlowVisible:(BOOL)visible at:(CGPoint)point {
    UIView *container = self.panel;
    UIView *panel = objc_getAssociatedObject(container, kLGSidebarPanelKey);
    if (!panel) return;
    UIView *host = nil;
    for (UIView *sub in panel.subviews) {
        if (sub.tag == kLGSidebarGlowTag) { host = sub; break; }
    }
    if (![host isKindOfClass:LGVibranceGlowView.class]) return;
    if (visible) {
        [self lg_moveGlowTo:point];
        [(LGVibranceGlowView *)host showAtPoint:[host convertPoint:point fromView:container]];
    } else [(LGVibranceGlowView *)host hideGlow];
}

- (void)lg_setPressed:(BOOL)pressed {
    UIView *panel = self.panel;
    if (!panel) return;
    CALayer *layer = panel.layer;

    CGFloat scale = pressed ? kLGSidebarPressScale : 1.0;
    CATransform3D target = CATransform3DMakeScale(scale, scale, 1.0);

    CALayer *presentation = layer.presentationLayer;
    CATransform3D from = presentation ? presentation.sublayerTransform
                                      : layer.sublayerTransform;

    CASpringAnimation *spring =
        [CASpringAnimation animationWithKeyPath:@"sublayerTransform"];
    spring.mass = pressed ? 0.7 : 0.9;
    spring.stiffness = pressed ? 420.0 : 300.0;
    spring.damping = pressed ? 26.0 : 13.0;
    spring.initialVelocity = pressed ? 0.4 : 0.0;
    spring.fromValue = [NSValue valueWithCATransform3D:from];
    spring.toValue = [NSValue valueWithCATransform3D:target];
    spring.duration = spring.settlingDuration;
    spring.removedOnCompletion = YES;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.sublayerTransform = target;
    [CATransaction commit];
    [layer addAnimation:spring forKey:@"lgSidebarPress"];
}

@end

static void LGEnsureSidebarPressGesture(UIView *container) {
    if (objc_getAssociatedObject(container, kLGSidebarPressHandlerKey)) return;
    LGSidebarPressHandler *handler = [LGSidebarPressHandler new];
    handler.panel = container;
    UILongPressGestureRecognizer *gesture =
        [[UILongPressGestureRecognizer alloc] initWithTarget:handler
                                                      action:@selector(lg_handlePress:)];
    gesture.minimumPressDuration = 0.0;
    gesture.cancelsTouchesInView = NO;
    gesture.delaysTouchesBegan = NO;
    gesture.delaysTouchesEnded = NO;
    gesture.delegate = handler;
    [container addGestureRecognizer:gesture];
    objc_setAssociatedObject(container, kLGSidebarPressHandlerKey, handler,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static UIView *LGEnsureSidebarPanel(UIView *container) {
    UIView *panel = objc_getAssociatedObject(container, kLGSidebarPanelKey);
    if (panel) return panel;

    panel = [[UIView alloc] initWithFrame:CGRectZero];
    panel.userInteractionEnabled = NO;
    panel.backgroundColor = UIColor.clearColor;
    panel.layer.masksToBounds = NO;
    panel.layer.shadowColor = UIColor.blackColor.CGColor;
    panel.layer.shadowOpacity = (float)kLGSidebarShadowOpacity;
    panel.layer.shadowRadius = kLGSidebarShadowRadius;
    panel.layer.shadowOffset = CGSizeMake(kLGSidebarShadowOffsetX, 0.0);

    LGBlurView *blur =
        [[LGBlurView alloc] initWithFrame:CGRectZero
                                         blurRadius:kLGSidebarBlurRadius];
    blur.tag = 1;
    [panel addSubview:blur];

    UIView *tint = [[UIView alloc] initWithFrame:CGRectZero];
    tint.userInteractionEnabled = NO;
    tint.backgroundColor =
        [LGSidebarTintBaseColor() colorWithAlphaComponent:kLGSidebarTintAlpha];
    tint.tag = 2;
    [panel addSubview:tint];

    LGVibranceGlowView *glowHost = [[LGVibranceGlowView alloc] initWithFrame:CGRectZero];
    glowHost.brightness = 0.10;
    glowHost.userInteractionEnabled = NO;
    glowHost.backgroundColor = UIColor.clearColor;
    glowHost.tag = kLGSidebarGlowTag;
    [panel addSubview:glowHost];

    [container insertSubview:panel atIndex:0];
    objc_setAssociatedObject(container, kLGSidebarPanelKey, panel,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return panel;
}

static void LGLayoutSidebarPanel(UIView *panel, CGRect frame) {
    if (!CGRectEqualToRect(panel.frame, frame)) panel.frame = frame;
    CGFloat radius = kLGSidebarCornerRadius;
    CGRect bounds = CGRectMake(0.0, 0.0, CGRectGetWidth(frame), CGRectGetHeight(frame));
    panel.layer.shadowPath =
        [UIBezierPath bezierPathWithRoundedRect:bounds
                                   cornerRadius:radius].CGPath;
    for (UIView *sub in panel.subviews) {
        if (!CGRectEqualToRect(sub.frame, bounds)) sub.frame = bounds;

        if (fabs(sub.layer.cornerRadius - radius) > 0.01) {
            sub.layer.cornerRadius = radius;
            if (@available(iOS 13.0, *))
                sub.layer.cornerCurve = kCACornerCurveContinuous;
        }
        if (!sub.layer.masksToBounds) sub.layer.masksToBounds = YES;
    }
}

static BOOL LGViewIsInsideSidebar(UIView *view) {
    for (UIView *node = view; node; node = node.superview) {
        if ([objc_getAssociatedObject(node, kLGSidebarAppliedKey) boolValue]) return YES;
    }
    return NO;
}

@interface LGSidebarPillView : UIView
@end
@implementation LGSidebarPillView
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat radius = CGRectGetHeight(self.bounds) * 0.5;
    if (fabs(self.layer.cornerRadius - radius) > 0.01) {
        self.layer.cornerRadius = radius;
        if (@available(iOS 13.0, *))
            self.layer.cornerCurve = kCACornerCurveContinuous;
    }
}
@end

static void *kLGSidebarLabelColorKey = &kLGSidebarLabelColorKey;
static void *kLGSidebarSelectedRowKey = &kLGSidebarSelectedRowKey;

static CGFloat LGSettingsCellHeightFor(__unused UIView *cell) {
    return kLGSettingsCellHeight;
}

static void LGClearSidebarCellBackground(UITableViewCell *cell) {
    if (!gLGSettingsControlsEnabled) return;
    if (!LGViewIsInsideSidebar((UIView *)cell)) return;
    UIColor *clear = [UIColor colorWithRed:0.0 green:0.0 blue:0.0 alpha:0.0];
    if (![cell.backgroundColor isEqual:clear]) cell.backgroundColor = clear;
    if (![cell.contentView.backgroundColor isEqual:clear])
        cell.contentView.backgroundColor = clear;
    if (cell.backgroundView && ![cell.backgroundView isKindOfClass:LGSidebarPillView.class] &&
        ![cell.backgroundView.backgroundColor isEqual:clear])
        cell.backgroundView.backgroundColor = clear;

    for (UIView *sub in cell.subviews) {
        if (![NSStringFromClass(sub.class)
                isEqualToString:@"_UITableViewCellSeparatorView"]) continue;
        if (!sub.hidden) sub.hidden = YES;
    }

    if (@available(iOS 13.0, *)) {
        if (![cell.selectedBackgroundView isKindOfClass:LGSidebarPillView.class]) {
            LGSidebarPillView *pill =
                [[LGSidebarPillView alloc] initWithFrame:cell.bounds];
            pill.backgroundColor = UIColor.systemGray5Color;
            cell.selectedBackgroundView = pill;
        }

    }

    UITableView *table = nil;
    for (UIView *node = cell.superview; node; node = node.superview) {
        if ([node isKindOfClass:UITableView.class]) { table = (UITableView *)node; break; }
    }
    NSIndexPath *indexPath = table ? [table indexPathForCell:cell] : nil;
    BOOL active = cell.selected || cell.highlighted ||
        (indexPath && ([indexPath isEqual:table.indexPathForSelectedRow] ||
                      [indexPath isEqual:objc_getAssociatedObject(table, kLGSidebarSelectedRowKey)]));
    cell.selectedBackgroundView.hidden = !active;
    if (![cell.backgroundView isKindOfClass:LGSidebarPillView.class])
        cell.backgroundView = [[LGSidebarPillView alloc] initWithFrame:cell.bounds];
    UIColor *backgroundColor = active ? UIColor.systemGray5Color : UIColor.clearColor;
    if (![cell.backgroundView.backgroundColor isEqual:backgroundColor])
        cell.backgroundView.backgroundColor = backgroundColor;
    cell.backgroundView.layer.cornerRadius = CGRectGetHeight(cell.bounds) * 0.5;
    cell.backgroundView.layer.masksToBounds = YES;
    UIColor *labelColor = [UIColor.systemBlueColor colorWithAlphaComponent:0.7];
    for (UIView *sub in cell.contentView.subviews) {
        if (![NSStringFromClass(sub.class) isEqualToString:@"UITableViewLabel"]) continue;
        UILabel *label = (UILabel *)sub;
        if (active) {
            if (!objc_getAssociatedObject(label, kLGSidebarLabelColorKey)) {
                objc_setAssociatedObject(label, kLGSidebarLabelColorKey,
                                         label.textColor ?: NSNull.null,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (![label.textColor isEqual:labelColor]) label.textColor = labelColor;
            if (![label.highlightedTextColor isEqual:labelColor])
                label.highlightedTextColor = labelColor;
        } else {
            id original = objc_getAssociatedObject(label, kLGSidebarLabelColorKey);
            if (original) {
                label.textColor = original == NSNull.null ? nil : original;
                objc_setAssociatedObject(label, kLGSidebarLabelColorKey, nil,
                                         OBJC_ASSOCIATION_ASSIGN);
            }
        }
    }
}

static void LGResetSettingsSidebar(UIView *container) {
    if (![objc_getAssociatedObject(container, kLGSidebarAppliedKey) boolValue]) return;
    objc_setAssociatedObject(container, kLGSidebarAppliedKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
    for (UIView *sub in container.subviews) {
        if (!isExactClass(sub, @"UINavigationTransitionView")) continue;
        sub.layer.cornerRadius = 0.0;
        sub.layer.masksToBounds = NO;
        sub.layer.borderWidth = 0.0;
        sub.frame = container.bounds;
        UITableView *table = LGSidebarTableView(sub, NO);
        if (table) {
            objc_setAssociatedObject(table, kLGSidebarSelectedRowKey, nil, OBJC_ASSOCIATION_ASSIGN);
            for (UITableViewCell *cell in table.visibleCells) {
                if ([cell.backgroundView isKindOfClass:LGSidebarPillView.class]) cell.backgroundView = nil;
                if ([cell.selectedBackgroundView isKindOfClass:LGSidebarPillView.class]) cell.selectedBackgroundView = nil;
            }
            table.backgroundColor = nil;
            table.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
        }
    }
    for (UIView *sub in container.subviews) {
        if (![sub isKindOfClass:UINavigationBar.class]) continue;
        UINavigationBar *bar = (UINavigationBar *)sub;
        NSNumber *original = objc_getAssociatedObject(bar, kLGSidebarLargeTitleKey);
        LGUpdateSidebarTitle(bar, NO);
        objc_setAssociatedObject(bar, NSSelectorFromString(@"lg_sidebarContentHost"), nil,
                                 OBJC_ASSOCIATION_ASSIGN);
        objc_setAssociatedObject(bar, NSSelectorFromString(@"lg_sidebarVirtualLargeTitleExpanded"), nil,
                                 OBJC_ASSOCIATION_ASSIGN);
        objc_setAssociatedObject(bar, NSSelectorFromString(@"lg_sidebarTitleCollapseMeasurement"), nil,
                                 OBJC_ASSOCIATION_ASSIGN);
        [bar setNeedsLayout];
        if (original) {
            if (@available(iOS 11.0, *)) bar.prefersLargeTitles = original.boolValue;
            objc_setAssociatedObject(bar, kLGSidebarLargeTitleKey, nil,
                                     OBJC_ASSOCIATION_ASSIGN);
        }
        for (UIView *child in sub.subviews) {
            if ([NSStringFromClass(child.class)
                    isEqualToString:@"_UINavigationBarLargeTitleView"]) child.hidden = NO;
        }
    }
    LGSidebarPressHandler *pressHandler =
        objc_getAssociatedObject(container, kLGSidebarPressHandlerKey);
    if (pressHandler) {
        for (UIGestureRecognizer *gesture in [container.gestureRecognizers copy]) {
            if (gesture.delegate == (id)pressHandler)
                [container removeGestureRecognizer:gesture];
        }
        objc_setAssociatedObject(container, kLGSidebarPressHandlerKey, nil,
                                 OBJC_ASSOCIATION_ASSIGN);
        [container.layer removeAnimationForKey:@"lgSidebarPress"];
        container.layer.sublayerTransform = CATransform3DIdentity;
    }
    [(UIView *)objc_getAssociatedObject(container, kLGSidebarPanelKey)
        removeFromSuperview];
    objc_setAssociatedObject(container, kLGSidebarPanelKey, nil,
                             OBJC_ASSOCIATION_ASSIGN);
}


static void *kLGSidebarProbeKey = &kLGSidebarProbeKey;

static void LGProbeAppend(NSMutableString *out, UIView *view, NSUInteger depth,
                          NSUInteger maxDepth) {
    if (depth > maxDepth) return;
    NSString *pad = [@"" stringByPaddingToLength:depth * 2
                                      withString:@" " startingAtIndex:0];
    [out appendFormat:@"\n%@%@ f=%@ hidden=%d alpha=%.2f clips=%d radius=%.1f bg=%@",
        pad, NSStringFromClass(view.class), NSStringFromCGRect(view.frame),
        view.hidden, view.alpha, view.clipsToBounds, view.layer.cornerRadius,
        view.backgroundColor ? @"set" : @"nil"];
    if ([view isKindOfClass:UITableView.class]) {
        UITableView *table = (UITableView *)view;
        [out appendFormat:@" | contentInset=%@ contentSize=%@ header=%@%@ separator=%ld",
            NSStringFromUIEdgeInsets(table.contentInset),
            NSStringFromCGSize(table.contentSize),
            table.tableHeaderView ? NSStringFromClass(table.tableHeaderView.class) : @"(nil)",
            table.tableHeaderView ? NSStringFromCGRect(table.tableHeaderView.frame) : @"",
            (long)table.separatorStyle];
    }
    if ([view isKindOfClass:UINavigationBar.class]) {
        UINavigationBar *bar = (UINavigationBar *)view;
        BOOL prefersLarge = NO;
        id searchController = nil;
        UINavigationItemLargeTitleDisplayMode mode = 0;
        if (@available(iOS 11.0, *)) {
            prefersLarge = bar.prefersLargeTitles;
            searchController = bar.topItem.searchController;
            mode = bar.topItem.largeTitleDisplayMode;
        }
        [out appendFormat:@" | title=%@ prefersLargeTitles=%d largeTitleMode=%ld searchController=%@",
            bar.topItem.title, prefersLarge, (long)mode,
            searchController ? NSStringFromClass([searchController class]) : @"(nil)"];
    }
    for (UIView *sub in view.subviews) LGProbeAppend(out, sub, depth + 1, maxDepth);
}

static void LGProbeSidebar(UIView *container) {
    if (!LGDebugLoggingEnabled() || !container.window) return;

    NSMutableString *signature = [NSMutableString string];
    [signature appendFormat:@"%.0fx%.0f|", CGRectGetWidth(container.bounds),
                                           CGRectGetHeight(container.bounds)];
    for (UIView *child in container.subviews) {
        [signature appendFormat:@"%@(%lu)", NSStringFromClass(child.class),
                                (unsigned long)child.subviews.count];
    }
    NSString *previous = objc_getAssociatedObject(container, kLGSidebarProbeKey);
    if ([previous isEqualToString:signature]) return;
    objc_setAssociatedObject(container, kLGSidebarProbeKey, signature,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);

    UIWindow *window = container.window;
    NSMutableString *out = [NSMutableString stringWithFormat:
        @"[LGSIDEBARPROBE] ios=%@ idiom=%ld window=%@ safeArea=%@ scale=%.1f",
        UIDevice.currentDevice.systemVersion,
        (long)UIDevice.currentDevice.userInterfaceIdiom,
        NSStringFromCGRect(window.bounds),
        NSStringFromUIEdgeInsets(window.safeAreaInsets),
        window.screen.scale];

    for (UIResponder *responder = container; responder; responder = responder.nextResponder) {
        if (![responder isKindOfClass:UISplitViewController.class]) continue;
        UISplitViewController *split = (UISplitViewController *)responder;
        [out appendFormat:@"\n  split=%@ primary=%.1f min=%.1f max=%.1f collapsed=%d displayMode=%ld",
            NSStringFromClass(split.class), split.primaryColumnWidth,
            split.minimumPrimaryColumnWidth, split.maximumPrimaryColumnWidth,
            split.collapsed, (long)split.displayMode];
        break;
    }

    [out appendFormat:@"\n  --- sidebar container ---"];
    LGProbeAppend(out, container, 1, 6);

    [out appendString:@"\n  --- search ---"];
    for (NSString *name in @[@"PSKeyboardNavigationSearchBar",
                             @"PSKeyboardNavigationSearchController",
                             @"PSSearchController",
                             @"PSSearchResultsController"]) {
        [out appendFormat:@"\n    class %@ = %@", name,
            NSClassFromString(name) ? @"present" : @"ABSENT"];
    }

    for (UIResponder *responder = container; responder; responder = responder.nextResponder) {
        if (![responder isKindOfClass:UIViewController.class]) continue;
        NSString *controllerName = NSStringFromClass(responder.class);
        if (![controllerName hasPrefix:@"PS"]) continue;
        for (NSString *key in @[@"spotlightSearchController", @"searchController"]) {
            if (![responder respondsToSelector:NSSelectorFromString(key)]) continue;
            id value = nil;
            @try { value = [responder valueForKey:key]; }
            @catch (__unused NSException *exception) { continue; }
            [out appendFormat:@"\n    %@.%@ = %@", controllerName, key,
                value ? NSStringFromClass([value class]) : @"(nil)"];
            if ([value isKindOfClass:UISearchController.class]) {
                UISearchBar *bar = ((UISearchController *)value).searchBar;
                [out appendFormat:@" searchBar=%@ f=%@ active=%d",
                    bar ? NSStringFromClass(bar.class) : @"(nil)",
                    bar ? NSStringFromCGRect(bar.frame) : @"",
                    ((UISearchController *)value).active];
            }
        }
    }

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:window];
    NSUInteger found = 0;
    while (queue.count) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        [queue addObjectsFromArray:view.subviews];

        NSString *viewName = NSStringFromClass(view.class);
        BOOL isSearchBar = [view isKindOfClass:UISearchBar.class] ||
                           [viewName containsString:@"SearchBar"];
        if (!isSearchBar) continue;
        found++;

        NSMutableString *chain = [NSMutableString string];
        for (UIView *ancestor = view.superview; ancestor; ancestor = ancestor.superview)
            [chain appendFormat:@"%@ < ", NSStringFromClass(ancestor.class)];

        CGSize fits = CGSizeZero;
        @try { fits = [view sizeThatFits:CGSizeMake(CGRectGetWidth(window.bounds), 0.0)]; }
        @catch (__unused NSException *exception) {}

        [out appendFormat:@"\n    [%lu] %@ f=%@ bounds=%@ hidden=%d alpha=%.2f",
            (unsigned long)found, viewName, NSStringFromCGRect(view.frame),
            NSStringFromCGRect(view.bounds), view.hidden, view.alpha];
        [out appendFormat:@"\n        sizeThatFits=%@ intrinsic=%@ translatesAutoresizing=%d constraints=%lu",
            NSStringFromCGSize(fits),
            NSStringFromCGSize(view.intrinsicContentSize),
            view.translatesAutoresizingMaskIntoConstraints,
            (unsigned long)view.constraints.count];
        [out appendFormat:@"\n        under: %@", chain];
        LGProbeAppend(out, view, 4, 7);
    }
    if (!found) [out appendString:@"\n    no search bar anywhere in the window"];

    LGLog(@"%@", out);
}

static void LGWriteSettingsHierarchyLog(NSString *output) {
    NSData *data = [output dataUsingEncoding:NSUTF8StringEncoding];
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("dylv.settings.hierarchy", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(queue, ^{
        FILE *file = fopen("/tmp/lg-hie.log", "a");
        if (file) { fwrite(data.bytes, 1, data.length, file); fclose(file); }
    });
}

static void *kLGWideTransitionKey = &kLGWideTransitionKey;

@interface LGSettingsWideTransition : NSObject
@property (nonatomic, weak) UIView *column;
@property (nonatomic, weak) UIView *transition;
@property (nonatomic, weak) UIView *sidebar;
@property (nonatomic, assign) BOOL columnClips;
@property (nonatomic, assign) BOOL transitionClips;
@property (nonatomic, assign) CGFloat sidebarZ;
@property (nonatomic, strong) NSMapTable<UIView *, id> *dimmingColors;
- (void)restore;
@end

@implementation LGSettingsWideTransition
- (void)restore {
    if (objc_getAssociatedObject(self.column, kLGWideTransitionKey) != self) return;
    objc_setAssociatedObject(self.column, kLGWideTransitionKey, nil, OBJC_ASSOCIATION_ASSIGN);
    self.column.clipsToBounds = self.columnClips;
    self.transition.clipsToBounds = self.transitionClips;
    self.sidebar.layer.zPosition = self.sidebarZ;
    for (UIView *view in self.dimmingColors) {
        id color = [self.dimmingColors objectForKey:view];
        view.backgroundColor = color == NSNull.null ? nil : color;
    }
}
@end

static LGSettingsWideTransition *LGWideTransitionForView(UIView *view) {
    for (UIView *ancestor = view.superview; ancestor; ancestor = ancestor.superview) {
        LGSettingsWideTransition *state = objc_getAssociatedObject(ancestor, kLGWideTransitionKey);
        if (state) return state;
    }
    return nil;
}

static void LGClearWideTransitionDimming(UIView *view) {
    LGSettingsWideTransition *state = LGWideTransitionForView(view);
    if (!state) return;
    if (![state.dimmingColors objectForKey:view]) {
        [state.dimmingColors setObject:view.backgroundColor ?: NSNull.null forKey:view];
        LGWriteSettingsHierarchyLog([NSString stringWithFormat:
            @"[wide-dimming] view=%p class=%@ background=%@\n",
            view, NSStringFromClass(view.class), view.backgroundColor]);
    }
    view.layer.backgroundColor = UIColor.clearColor.CGColor;
}

static LGSettingsWideTransition *LGBeginSettingsWideTransition(UINavigationController *navigation,
                                                              BOOL animated) {
    UIView *column = navigation.viewIfLoaded;
    if (!animated || !column.window || !LGSettingsChromeEnabledForView(column) ||
        column.traitCollection.userInterfaceIdiom != UIUserInterfaceIdiomPad ||
        !LGViewIsColumnContainer(column) || LGIsSettingsSidebarContainer(column) ||
        objc_getAssociatedObject(column, kLGWideTransitionKey)) return nil;
    UIView *sidebar = nil;
    UIView *transition = nil;
    for (UIView *sibling in column.superview.subviews)
        if (LGIsSettingsSidebarContainer(sibling)) { sidebar = sibling; break; }
    for (UIView *child in column.subviews)
        if (isExactClass(child, @"UINavigationTransitionView")) { transition = child; break; }
    if (!sidebar || !transition || CGRectGetWidth(column.bounds) <= 0.0 ||
        CGRectGetWidth(column.bounds) >= CGRectGetWidth(column.window.bounds) - 0.5) return nil;
    LGSettingsWideTransition *state = [LGSettingsWideTransition new];
    state.column = column;
    state.transition = transition;
    state.sidebar = sidebar;
    state.columnClips = column.clipsToBounds;
    state.transitionClips = transition.clipsToBounds;
    state.sidebarZ = sidebar.layer.zPosition;
    state.dimmingColors = [NSMapTable weakToStrongObjectsMapTable];
    objc_setAssociatedObject(column, kLGWideTransitionKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    column.clipsToBounds = NO;
    transition.clipsToBounds = NO;
    sidebar.layer.zPosition = MAX(sidebar.layer.zPosition, column.layer.zPosition + 1.0);
    return state;
}

static void LGFinishSettingsWideTransition(UINavigationController *navigation,
                                           LGSettingsWideTransition *state) {
    if (!state) return;
    id<UIViewControllerTransitionCoordinator> coordinator = navigation.transitionCoordinator;
    BOOL registered = [coordinator animateAlongsideTransition:nil
        completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> context) {
            [state restore];
        }];
    if (!registered) [state restore];
}

@interface LGSettingsTransitionProbe : NSObject
@property (nonatomic, weak) UINavigationController *navigation;
@property (nonatomic, weak) UIViewController *source;
@property (nonatomic, weak) UIViewController *destination;
@property (nonatomic, weak) UIWindow *window;
@property (nonatomic, strong) NSHashTable<UIView *> *views;
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic, assign) CFTimeInterval started;
@property (nonatomic, assign) NSUInteger sequence;
@property (nonatomic, assign) NSUInteger frame;
- (void)collectViews;
@end

static LGSettingsTransitionProbe *sLGSettingsTransitionProbe;

@implementation LGSettingsTransitionProbe
- (void)collectViews {
    NSArray *roots = @[self.source.viewIfLoaded ?: NSNull.null,
        self.destination.viewIfLoaded ?: NSNull.null,
        self.navigation.transitionCoordinator.containerView ?: NSNull.null,
        self.navigation.viewIfLoaded ?: NSNull.null];
    for (id object in roots) {
        if (![object isKindOfClass:UIView.class]) continue;
        UIView *root = object;
        for (UIView *ancestor = root; ancestor && self.views.count < 32; ancestor = ancestor.superview)
            [self.views addObject:ancestor];
        NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:root];
        NSUInteger visited = 0;
        while (pending.count && visited++ < 100 && self.views.count < 32) {
            UIView *view = pending.lastObject;
            [pending removeLastObject];
            NSString *name = NSStringFromClass(view.class);
            if ([name containsString:@"Transition"] || [name containsString:@"Wrapper"] ||
                [name containsString:@"Container"] || [name containsString:@"Snapshot"] ||
                [view isKindOfClass:UINavigationBar.class]) [self.views addObject:view];
            for (UIView *child in view.subviews) {
                if (pending.count >= 100) break;
                [pending addObject:child];
            }
        }
    }
}
- (void)tick:(CADisplayLink *)link {
    CFTimeInterval elapsed = CACurrentMediaTime() - self.started;
    if (self.frame == 1 || self.frame == 4) [self collectViews];
    id<UIViewControllerTransitionCoordinator> coordinator = self.navigation.transitionCoordinator;
    NSMutableString *output = [NSMutableString stringWithFormat:
        @"\n[navigation-frame] session=%lu frame=%lu elapsed=%.5f nav=%p source=%p destination=%p coordinator=%p container=%p interactive=%d progress=%.4f duration=%.4f cancelled=%d\n",
        (unsigned long)self.sequence, (unsigned long)self.frame++, elapsed, self.navigation,
        self.source, self.destination, coordinator, coordinator.containerView,
        coordinator.isInteractive, coordinator.percentComplete, coordinator.transitionDuration,
        coordinator.isCancelled];
    CALayer *windowLayer = self.window.layer.presentationLayer ?: self.window.layer;
    for (UIView *view in self.views) {
        CALayer *layer = view.layer;
        CALayer *presentation = layer.presentationLayer;
        CGRect presented = presentation && windowLayer
            ? [presentation convertRect:presentation.bounds toLayer:windowLayer] : CGRectNull;
        [output appendFormat:@"view=%p parent=%p class=%@ bounds=%@ world=%@ presented=%@ position=%@ anchor=%@ transform=%@ sublayerTransform=%@ presentationTransform=%@ clips=%d layerClips=%d mask=%p hidden=%d alpha=%.3f z=%.3f safe=%@ animations=%@\n",
            view, view.superview, NSStringFromClass(view.class), NSStringFromCGRect(view.bounds),
            NSStringFromCGRect([view convertRect:view.bounds toView:self.window]),
            NSStringFromCGRect(presented), NSStringFromCGPoint(layer.position),
            NSStringFromCGPoint(layer.anchorPoint), [NSValue valueWithCATransform3D:layer.transform],
            [NSValue valueWithCATransform3D:layer.sublayerTransform],
            [NSValue valueWithCATransform3D:presentation ? presentation.transform : CATransform3DIdentity],
            view.clipsToBounds, layer.masksToBounds, layer.mask, view.hidden, view.alpha,
            layer.zPosition, NSStringFromUIEdgeInsets(view.safeAreaInsets), layer.animationKeys];
        if (self.frame == 3) {
            for (NSString *key in layer.animationKeys) {
                CAAnimation *animation = [layer animationForKey:key];
                [output appendFormat:@"animation view=%p key=%@ class=%@ duration=%.4f begin=%.5f speed=%.3f timing=%@ removed=%d fill=%@",
                    view, key, NSStringFromClass(animation.class), animation.duration,
                    animation.beginTime, animation.speed, animation.timingFunction,
                    animation.removedOnCompletion, animation.fillMode];
                if ([animation isKindOfClass:CABasicAnimation.class]) {
                    CABasicAnimation *basic = (CABasicAnimation *)animation;
                    [output appendFormat:@" path=%@ from=%@ to=%@ by=%@", basic.keyPath,
                        basic.fromValue, basic.toValue, basic.byValue];
                }
                [output appendString:@"\n"];
            }
        }
    }
    BOOL finished = elapsed >= 1.4 || !self.navigation.viewIfLoaded.window;
    if (finished) [output appendFormat:@"[navigation-end] session=%lu\n", (unsigned long)self.sequence];
    LGWriteSettingsHierarchyLog(output);
    if (finished) {
        [self.link invalidate];
        self.link = nil;
        sLGSettingsTransitionProbe = nil;
    }
}
@end

static void LGStartSettingsTransitionProbe(UINavigationController *navigation, NSString *operation,
                                          UIViewController *destination) {
    static NSUInteger sessions;
    if (!gLGSettingsControlsEnabled || sLGSettingsTransitionProbe || sessions >= 6 ||
        navigation.traitCollection.userInterfaceIdiom != UIUserInterfaceIdiomPad ||
        !navigation.viewIfLoaded.window) return;
    LGSettingsTransitionProbe *probe = [LGSettingsTransitionProbe new];
    probe.navigation = navigation;
    probe.source = navigation.topViewController;
    probe.destination = destination;
    probe.window = navigation.view.window;
    probe.views = [NSHashTable weakObjectsHashTable];
    probe.sequence = ++sessions;
    probe.started = CACurrentMediaTime();
    sLGSettingsTransitionProbe = probe;
    LGWriteSettingsHierarchyLog([NSString stringWithFormat:
        @"\n[navigation-start] session=%lu operation=%@ os=%@ nav=%p class=%@ parent=%@ split=%p splitFrame=%@ window=%@ navFrame=%@ stack=%@\n",
        (unsigned long)sessions, operation, NSProcessInfo.processInfo.operatingSystemVersionString,
        navigation, NSStringFromClass(navigation.class), NSStringFromClass(navigation.parentViewController.class),
        navigation.splitViewController, NSStringFromCGRect(navigation.splitViewController.viewIfLoaded.frame),
        NSStringFromCGRect(probe.window.bounds), NSStringFromCGRect(navigation.view.frame),
        [navigation.viewControllers valueForKey:@"class"]]);
    [probe collectViews];
    [probe tick:nil];
    probe.link = [CADisplayLink displayLinkWithTarget:probe selector:@selector(tick:)];
    probe.link.preferredFramesPerSecond = 30;
    [probe.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

static void LGLogSettingsHierarchy(UIView *view) {
    UIWindow *window = view.window;
    if (!gLGSettingsControlsEnabled || !window ||
        view.traitCollection.userInterfaceIdiom != UIUserInterfaceIdiomPad) return;
    static NSUInteger captures;
    static CFTimeInterval lastCapture;
    CFTimeInterval now = CACurrentMediaTime();
    if (captures >= 12 || now - lastCapture < 2.0) return;
    captures++;
    lastCapture = now;
    if (captures == 1) {
        __weak UIWindow *weakWindow = window;
        for (NSNumber *delay in @[@2.5, @5.0]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{ LGLogSettingsHierarchy(weakWindow); });
        }
    }
    NSMutableString *output = [NSMutableString stringWithFormat:
        @"\n[hierarchy] capture=%lu time=%.3f trigger=%@ window=%@ safe=%@ searchStyle=inset-content-mic\n",
        (unsigned long)captures, now, NSStringFromClass(view.class),
        NSStringFromCGRect(window.bounds), NSStringFromUIEdgeInsets(window.safeAreaInsets)];
    NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:window];
    NSUInteger count = 0;
    while (pending.count && count < 400) {
        UIView *current = pending.lastObject;
        [pending removeLastObject];
        count++;
        [output appendFormat:@"%p parent=%p %@ frame=%@ world=%@ hidden=%d alpha=%.3f opacity=%.3f z=%.2f clips=%d bg=%@",
            (__bridge void *)current, (__bridge void *)current.superview,
            NSStringFromClass(current.class), NSStringFromCGRect(current.frame),
            NSStringFromCGRect([current convertRect:current.bounds toView:window]),
            current.hidden, current.alpha, current.layer.opacity, current.layer.zPosition,
            current.clipsToBounds, current.backgroundColor ?: @"nil"];
        if ([current isKindOfClass:UINavigationBar.class]) {
            UINavigationBar *bar = (UINavigationBar *)current;
            NSHashTable *hosts = objc_getAssociatedObject(bar, NSSelectorFromString(@"lg_sidebarContentHost"));
            [output appendFormat:@" title=%@ large=%d sidebarHost=%p search=%@",
                bar.topItem.title, bar.prefersLargeTitles, (__bridge void *)hosts.anyObject,
                bar.topItem.searchController];
        }
        if ([current isKindOfClass:UIScrollView.class]) {
            UIScrollView *scroll = (UIScrollView *)current;
            [output appendFormat:@" offset=%@ inset=%@ adjusted=%@",
                NSStringFromCGPoint(scroll.contentOffset), NSStringFromUIEdgeInsets(scroll.contentInset),
                NSStringFromUIEdgeInsets(scroll.adjustedContentInset)];
        }
        if ([current isKindOfClass:UITableViewCell.class]) {
            UITableViewCell *cell = (UITableViewCell *)current;
            [output appendFormat:@" [cell] sidebar=%d selected=%d highlighted=%d style=%ld selectedBackground=%@:%@ radius=%.2f content=%@",
                LGViewIsInsideSidebar(cell), cell.selected, cell.highlighted,
                (long)cell.selectionStyle, NSStringFromClass(cell.selectedBackgroundView.class),
                NSStringFromCGRect(cell.selectedBackgroundView.frame),
                cell.selectedBackgroundView.layer.cornerRadius, NSStringFromClass(cell.contentView.class)];
            if (@available(iOS 14.0, *))
                [output appendFormat:@" backgroundConfiguration=%@ automaticallyUpdatesBackground=%d contentConfiguration=%@",
                    cell.backgroundConfiguration, cell.automaticallyUpdatesBackgroundConfiguration,
                    cell.contentConfiguration];
        }
        if ([current isKindOfClass:UITableView.class]) {
            UITableView *table = (UITableView *)current;
            [output appendFormat:@" [table] selectedRows=%@", table.indexPathsForSelectedRows];
        }
        if ([current isKindOfClass:UILabel.class]) {
            UILabel *label = (UILabel *)current;
            [output appendFormat:@" [label] text=%@ color=%@ highlightedColor=%@ highlighted=%d",
                label.text, label.textColor, label.highlightedTextColor, label.highlighted];
        }
        if ([current isKindOfClass:UISearchBar.class]) {
            UISearchBar *search = (UISearchBar *)current;
            [output appendFormat:@" [search] bounds=%@ intrinsic=%@ style=%ld field=%p cancel=%d bookmark=%d constraints=%@",
                NSStringFromCGRect(search.bounds), NSStringFromCGSize(search.intrinsicContentSize),
                (long)search.searchBarStyle, (__bridge void *)search.searchTextField,
                search.showsCancelButton, search.showsBookmarkButton, search.constraints];
            for (UIView *ancestor = search.superview; ancestor && ancestor != window; ancestor = ancestor.superview)
                [output appendFormat:@" ancestor=%p:%@:%@", (__bridge void *)ancestor,
                    NSStringFromClass(ancestor.class), NSStringFromCGRect(ancestor.frame)];
        }
        if ([current isKindOfClass:UITextField.class]) {
            UITextField *field = (UITextField *)current;
            [output appendFormat:@" [field] font=%.1f border=%ld radius=%.2f firstResponder=%d left=%@ right=%@ constraints=%@",
                field.font.pointSize, (long)field.borderStyle, field.layer.cornerRadius,
                field.isFirstResponder, NSStringFromCGRect(field.leftView.frame),
                NSStringFromCGRect(field.rightView.frame), field.constraints];
        }
        if ([current isKindOfClass:UIVisualEffectView.class])
            [output appendFormat:@" [blur] effect=%@", ((UIVisualEffectView *)current).effect];
        [output appendString:@"\n"];
        for (UIView *child in current.subviews.reverseObjectEnumerator)
            [pending addObject:child];
    }
    [output appendFormat:@"[hierarchy-end] views=%lu truncated=%d\n", (unsigned long)count, pending.count > 0];
    LGWriteSettingsHierarchyLog(output);
}

static void LGUpdateSettingsSidebar(UIView *container) {
    if (!LGIsSettingsSidebarContainer(container)) {
        if (LGViewIsColumnContainer(container)) LGResetSettingsSidebar(container);
        return;
    }
    objc_setAssociatedObject(container, kLGSidebarAppliedKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!container.window || !LGSettingsChromeEnabledForView(container)) return;

    UIView *page = container.superview;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    UIColor *pageColor = UIColor.groupTableViewBackgroundColor;
#pragma clang diagnostic pop
    if (![page.backgroundColor isEqual:pageColor]) page.backgroundColor = pageColor;

    container.clipsToBounds = NO;

    UIWindow *window = container.window;
    CGFloat safeTop = window.safeAreaInsets.top;
    CGFloat containerTop = [container convertPoint:CGPointZero toView:window].y;
    CGFloat top = MAX(kLGSidebarInset, safeTop - containerTop + kLGSidebarTopGap);

    LGProbeSidebar(container);
    LGEnsureSidebarPressGesture(container);

    for (UIView *sub in container.subviews) {
        if (![sub isKindOfClass:UINavigationBar.class]) continue;
        UINavigationBar *bar = (UINavigationBar *)sub;
        LGUpdateSidebarTitle(bar, YES);
        if (@available(iOS 11.0, *)) {
            if (!objc_getAssociatedObject(bar, kLGSidebarLargeTitleKey)) {
                objc_setAssociatedObject(bar, kLGSidebarLargeTitleKey,
                                         @(bar.prefersLargeTitles),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (bar.prefersLargeTitles) bar.prefersLargeTitles = NO;
            for (UINavigationItem *item in bar.items) {
                if (item.largeTitleDisplayMode != UINavigationItemLargeTitleDisplayModeNever)
                    item.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
            }
        }
        for (UIView *child in sub.subviews) {
            if (![NSStringFromClass(child.class)
                    isEqualToString:@"_UINavigationBarLargeTitleView"]) continue;
            if (!child.hidden) child.hidden = YES;
        }
    }

    CGRect bounds = container.bounds;
    CGRect inset = CGRectMake(CGRectGetMinX(bounds) + kLGSidebarInset,
                              CGRectGetMinY(bounds) + top,
                              CGRectGetWidth(bounds) - kLGSidebarInset * 2.0,
                              CGRectGetHeight(bounds) - top - kLGSidebarInset);
    for (UIView *sub in container.subviews) {
        if (!isExactClass(sub, @"UINavigationTransitionView")) continue;
        if (!CGRectEqualToRect(sub.frame, inset)) sub.frame = inset;
        CGFloat radius = kLGSidebarCornerRadius;
        if (fabs(sub.layer.cornerRadius - radius) > 0.01) {
            sub.layer.cornerRadius = radius;
            if (@available(iOS 13.0, *))
                sub.layer.cornerCurve = kCACornerCurveContinuous;
        }
        if (!sub.layer.masksToBounds) sub.layer.masksToBounds = YES;

        for (UIView *candidate in container.subviews) {
            if (![candidate isKindOfClass:UINavigationBar.class]) continue;
            NSHashTable *hosts = objc_getAssociatedObject(candidate,
                NSSelectorFromString(@"lg_sidebarContentHost"));
            if (hosts.anyObject != sub) {
                hosts = [NSHashTable weakObjectsHashTable];
                [hosts addObject:sub];
                objc_setAssociatedObject(candidate, NSSelectorFromString(@"lg_sidebarContentHost"), hosts,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [candidate setNeedsLayout];
            }
        }

        UIColor *border = LGSidebarBorderColor(container);
        if (fabs(sub.layer.borderWidth - kLGSidebarBorderWidth) > 0.01)
            sub.layer.borderWidth = kLGSidebarBorderWidth;
        if (!CGColorEqualToColor(sub.layer.borderColor, border.CGColor))
            sub.layer.borderColor = border.CGColor;

        UITableView *sidebarTable = LGSidebarTableView(sub, YES);
        LGUpdateSidebarFadeForScroll(sidebarTable);
        LGClearBackground(sidebarTable);
        for (UITableViewCell *cell in sidebarTable.visibleCells) LGClearSidebarCellBackground(cell);
        if (sidebarTable.separatorStyle != UITableViewCellSeparatorStyleNone)
            sidebarTable.separatorStyle = UITableViewCellSeparatorStyleNone;
        LGLayoutSidebarPanel(LGEnsureSidebarPanel(container), inset);
    }
    LGLogSettingsHierarchy(container);
}



%group LiquidAssPreferencesChrome

%hook UITableView
- (UIEdgeInsets)_sectionContentInset {
    UIEdgeInsets insets = %orig;
    if (gLGSettingsControlsEnabled &&
        self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad &&
        self.style != UITableViewStylePlain && !LGViewIsInsideSidebar((UIView *)self)) {
        insets.left = 20.0 + self.safeAreaInsets.left;
        insets.right = 20.0 + self.safeAreaInsets.right;
    }
    return insets;
}
- (void)layoutSubviews {
    %orig;
    if (gLGSettingsControlsEnabled && LGViewIsInsideSidebar((UIView *)self))
        for (UITableViewCell *cell in self.visibleCells) LGClearSidebarCellBackground(cell);
    LGUpdateSidebarFadeForScroll((UIScrollView *)self);
}
- (void)setContentOffset:(CGPoint)offset {
    %orig(offset);
    LGUpdateSidebarFadeForScroll((UIScrollView *)self);
    LGLogSettingsHierarchy((UIView *)self);
}
%end

%hook UITableViewCell
- (void)setSelectedBackgroundView:(UIView *)view {
    if (gLGSettingsControlsEnabled && LGViewIsInsideSidebar(self) &&
        ![view isKindOfClass:LGSidebarPillView.class]) {
        view = [[LGSidebarPillView alloc] initWithFrame:self.bounds];
        view.backgroundColor = UIColor.systemGray5Color;
    }
    %orig(view);
}
- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    %orig;
    if (!gLGSettingsControlsEnabled || !LGViewIsInsideSidebar(self)) return;
    if (selected) {
        for (UIView *ancestor = self.superview; ancestor; ancestor = ancestor.superview) {
            if (![ancestor isKindOfClass:UITableView.class]) continue;
            UITableView *table = (UITableView *)ancestor;
            NSIndexPath *indexPath = [table indexPathForCell:self];
            if (indexPath) objc_setAssociatedObject(table, kLGSidebarSelectedRowKey, indexPath,
                                                   OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            for (UITableViewCell *cell in table.visibleCells) LGClearSidebarCellBackground(cell);
            break;
        }
    }
    LGClearSidebarCellBackground(self);
}
%end

%hook UINavigationBar
- (void)didMoveToWindow {
    %orig;
    LGUpdateSettingsBackButton((UINavigationBar *)self);
}
- (void)layoutSubviews {
    LGUpdateSettingsBackButton((UINavigationBar *)self);
    %orig;
    LGUpdateSettingsBackButton((UINavigationBar *)self);
    NSHashTable *hosts = objc_getAssociatedObject(self, NSSelectorFromString(@"lg_sidebarContentHost"));
    LGUpdateSidebarTitle((UINavigationBar *)self, gLGSettingsControlsEnabled && hosts.anyObject != nil);
    LGLogSettingsHierarchy((UIView *)self);
}
%end

%hook _UIButtonBarButton
- (void)setHidden:(BOOL)hidden {
    %orig(gLGSettingsControlsEnabled && objc_getAssociatedObject(self, kLGSettingsStockBackStateKey)
        ? YES : hidden);
}
- (void)setAlpha:(CGFloat)alpha {
    %orig(gLGSettingsControlsEnabled && objc_getAssociatedObject(self, kLGSettingsStockBackStateKey)
        ? 0.0 : alpha);
}
- (void)didMoveToSuperview {
    %orig;
    LGRefreshSettingsBackButtonForView((UIView *)self);
}
- (void)didMoveToWindow {
    %orig;
    LGRefreshSettingsBackButtonForView((UIView *)self);
}
- (void)didAddSubview:(UIView *)view {
    %orig(view);
    LGRefreshSettingsBackButtonForView((UIView *)self);
}
%end

%end


%group LiquidAssPreferencesLayout

%hook UINavigationController
- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated {
    NSDictionary *backState = LGBeginSettingsBackTransition(self, animated, NO);
    LGSettingsWideTransition *state = LGBeginSettingsWideTransition(self, animated);
    LGStartSettingsTransitionProbe(self, @"push", controller);
    %orig(controller, animated);
    LGFinishSettingsWideTransition(self, state);
    LGFinishSettingsBackTransition(self, backState);
}
- (UIViewController *)popViewControllerAnimated:(BOOL)animated {
    NSDictionary *backState = LGBeginSettingsBackTransition(self, animated, YES);
    LGSettingsWideTransition *state = LGBeginSettingsWideTransition(self, animated);
    LGStartSettingsTransitionProbe(self, @"pop", self.viewControllers.count > 1
        ? self.viewControllers[self.viewControllers.count - 2] : nil);
    UIViewController *result = %orig(animated);
    LGFinishSettingsWideTransition(self, state);
    LGFinishSettingsBackTransition(self, backState);
    return result;
}
- (NSArray *)popToViewController:(UIViewController *)controller animated:(BOOL)animated {
    NSDictionary *backState = LGBeginSettingsBackTransition(self, animated, YES);
    LGSettingsWideTransition *state = LGBeginSettingsWideTransition(self, animated);
    LGStartSettingsTransitionProbe(self, @"popTo", controller);
    NSArray *result = %orig(controller, animated);
    LGFinishSettingsWideTransition(self, state);
    LGFinishSettingsBackTransition(self, backState);
    return result;
}
- (NSArray *)popToRootViewControllerAnimated:(BOOL)animated {
    NSDictionary *backState = LGBeginSettingsBackTransition(self, animated, YES);
    LGSettingsWideTransition *state = LGBeginSettingsWideTransition(self, animated);
    LGStartSettingsTransitionProbe(self, @"popToRoot", self.viewControllers.firstObject);
    NSArray *result = %orig(animated);
    LGFinishSettingsWideTransition(self, state);
    LGFinishSettingsBackTransition(self, backState);
    return result;
}
%end

%hook CALayer
- (void)addAnimation:(CAAnimation *)animation forKey:(NSString *)key {
    if ([animation isKindOfClass:CABasicAnimation.class] &&
        [self.delegate isKindOfClass:UIView.class]) {
        UIView *view = (UIView *)self.delegate;
        UIView *wrapper = view.superview;
        UIView *transition = wrapper.superview;
        LGSettingsWideTransition *state = objc_getAssociatedObject(transition.superview, kLGWideTransitionKey);
        CABasicAnimation *basic = (CABasicAnimation *)animation;
        if (state && state.transition == transition && isExactClass(wrapper, @"UIViewControllerWrapperView") &&
            [basic.keyPath isEqualToString:@"position"] && basic.additive && !basic.cumulative &&
            [basic.fromValue isKindOfClass:NSValue.class] && [basic.toValue isKindOfClass:NSValue.class] &&
            strcmp([basic.fromValue objCType], @encode(CGPoint)) == 0 &&
            strcmp([basic.toValue objCType], @encode(CGPoint)) == 0 &&
            fabs(CGRectGetWidth(view.bounds) - CGRectGetWidth(wrapper.bounds)) < 0.5) {
            CGPoint from = [basic.fromValue CGPointValue];
            CGPoint to = [basic.toValue CGPointValue];
            CGFloat travel = fabs(from.x - to.x);
            if (travel > 1.0 && view.window) {
                CGFloat ratio = CGRectGetWidth(view.window.bounds) / travel;
                CGFloat home = CGRectGetMinX(wrapper.bounds) + CGRectGetWidth(view.bounds) * self.anchorPoint.x;
                CGFloat correction = (self.position.x - home) * (ratio - 1.0);
                CABasicAnimation *adjusted = [basic copy];
                adjusted.fromValue = [NSValue valueWithCGPoint:CGPointMake(from.x * ratio + correction, from.y)];
                adjusted.toValue = [NSValue valueWithCGPoint:CGPointMake(to.x * ratio + correction, to.y)];
                animation = adjusted;
                LGWriteSettingsHierarchyLog([NSString stringWithFormat:
                    @"[wide-transition] view=%p ratio=%.5f modelDelta=%.4f from=%@ to=%@ adjustedFrom=%@ adjustedTo=%@\n",
                    view, ratio, self.position.x - home, basic.fromValue, basic.toValue,
                    adjusted.fromValue, adjusted.toValue]);
            }
        }
    }
    %orig(animation, key);
}
%end

%hook UINavigationTransitionView
- (void)setClipsToBounds:(BOOL)clips {
    LGSettingsWideTransition *state = objc_getAssociatedObject(((UIView *)self).superview, kLGWideTransitionKey);
    %orig(state.transition == (UIView *)self ? NO : clips);
}
%end

%hook _UIParallaxDimmingView
- (void)setBackgroundColor:(UIColor *)color {
    LGSettingsWideTransition *state = LGWideTransitionForView((UIView *)self);
    if (state) {
        [state.dimmingColors setObject:color ?: NSNull.null forKey:(UIView *)self];
        color = UIColor.clearColor;
    }
    %orig(color);
}
- (void)didMoveToSuperview {
    %orig;
    LGClearWideTransitionDimming((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    LGClearWideTransitionDimming((UIView *)self);
}
%end

%hook PSTableCell
- (CGSize)sizeThatFits:(CGSize)size {
    CGSize result = %orig;
    if (gLGSettingsControlsEnabled &&
        LGSettingsShouldModifyCell((UIView *)self) &&
        result.height >= 44.0 && result.height <= 55.0)
        result.height = LGSettingsCellHeightFor((UIView *)self);
    return result;
}
- (CGSize)systemLayoutSizeFittingSize:(CGSize)target
       withHorizontalFittingPriority:(UILayoutPriority)horizontal
             verticalFittingPriority:(UILayoutPriority)vertical {
    CGSize result = %orig;
    if (gLGSettingsControlsEnabled &&
        LGSettingsShouldModifyCell((UIView *)self) &&
        result.height >= 44.0 && result.height <= 55.0)
        result.height = LGSettingsCellHeightFor((UIView *)self);
    return result;
}
- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    %orig;
    LGClearSidebarCellBackground((UITableViewCell *)self);
}
- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    BOOL sidebar = gLGSettingsControlsEnabled &&
                   LGViewIsInsideSidebar((UIView *)self);
    %orig(sidebar ? NO : highlighted, animated);
    LGClearSidebarCellBackground((UITableViewCell *)self);
}
- (void)layoutSubviews {
    %orig;
    LGUpdateSettingsCell((UITableViewCell *)self);
    LGClearSidebarCellBackground((UITableViewCell *)self);
    LGUpdateLiquidAssEntryFooter((UITableViewCell *)self);
}
%end

%hook PSSliderTableCell
- (void)layoutSubviews {
    %orig;
    if (gLGSettingsControlsEnabled)
        ((UIView *)self).layer.cornerRadius = 24.5;
}
%end


%hook UISplitViewController

- (void)viewDidLayoutSubviews {
    %orig;
    if (!gLGSettingsControlsEnabled) return;

    CGFloat wanted = kLGSidebarWidth;
    if (self.minimumPrimaryColumnWidth > wanted)
        self.minimumPrimaryColumnWidth = wanted;
    if (fabs(self.maximumPrimaryColumnWidth - wanted) > 0.5)
        self.maximumPrimaryColumnWidth = wanted;
}

%end


@interface PSUIPrefsListController : UIViewController
@end

%hook PSUIPrefsListController
- (void)viewDidLayoutSubviews {
    %orig;
    LGUpdateSettingsSearchFooter((UIViewController *)self);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    LGUpdateSettingsSearchFooter((UIViewController *)self);
}
- (void)viewWillDisappear:(BOOL)animated {
    %orig(animated);
    LGSettingsSearchFooter *footer = objc_getAssociatedObject(self, kLGSettingsSearchFooterKey);
    if (!footer.controller.active || self.navigationController.topViewController != self) {
        footer.pill.hidden = YES;
        footer.fade.hidden = YES;
        footer.closeButton.hidden = YES;
    }
}
- (void)willPresentSearchController:(UISearchController *)controller {
    %orig(controller);
    LGSettingsSearchFooter *footer = objc_getAssociatedObject(self, kLGSettingsSearchFooterKey);
    [footer queueUpdate];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)controller {
    %orig(controller);
    LGSettingsSearchFooter *footer = objc_getAssociatedObject(self, kLGSettingsSearchFooterKey);
    [footer queueUpdate];
}
- (void)didDismissSearchController:(UISearchController *)controller {
    %orig(controller);
    LGSettingsSearchFooter *footer = objc_getAssociatedObject(self, kLGSettingsSearchFooterKey);
    [footer finishSearch];
    if (footer) self.navigationItem.searchController = nil;
    LGUpdateSettingsSearchFooter((UIViewController *)self);
}
%end

@interface PSKeyboardNavigationSearchBar : UISearchBar
@end

static void *kLGIPadSearchStyleKey = &kLGIPadSearchStyleKey;
static void *kLGIPadSearchBlurKey = &kLGIPadSearchBlurKey;

static CGRect LGIPadSearchFieldFrame(UITextField *field, CGRect frame, NSMutableDictionary *state) {
    if (!state[@"nativeWidth"] ||
        fabs(frame.size.width - [state[@"appliedWidth"] doubleValue]) > 0.01 ||
        fabs(frame.origin.x - [state[@"appliedX"] doubleValue]) > 0.01) {
        state[@"nativeWidth"] = @(frame.size.width);
        state[@"nativeX"] = @(frame.origin.x);
    }
    if (!state[@"nativeHeight"] || fabs(frame.size.height - [state[@"appliedHeight"] doubleValue]) > 0.01) {
        state[@"nativeHeight"] = @(frame.size.height);
        state[@"nativeY"] = @(frame.origin.y);
    }
    frame.size.height = [state[@"nativeHeight"] doubleValue] * 1.2;
    CGFloat inset = MIN(16.0, MAX(0.0, ([state[@"nativeWidth"] doubleValue] - 44.0) * 0.5));
    frame.origin.x = [state[@"nativeX"] doubleValue] + inset;
    frame.size.width = [state[@"nativeWidth"] doubleValue] - inset * 2.0;
    frame.origin.y = MAX(0.0, (CGRectGetHeight(field.superview.bounds) - frame.size.height) * 0.5);
    state[@"appliedHeight"] = @(frame.size.height);
    state[@"appliedWidth"] = @(frame.size.width);
    state[@"appliedX"] = @(frame.origin.x);
    return frame;
}

static void LGStyleIPadSearchBar(UISearchBar *search) {
    UITextField *field = search.searchTextField;
    NSMutableDictionary *state = objc_getAssociatedObject(field, kLGIPadSearchStyleKey);
    LGBlurView *blur = objc_getAssociatedObject(field, kLGIPadSearchBlurKey);
    BOOL enabled = gLGSettingsControlsEnabled &&
        search.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad;
    if (!enabled) {
        if (!state) return;
        CGRect frame = field.frame;
        if (fabs(frame.size.height - [state[@"appliedHeight"] doubleValue]) < 0.01) {
            frame.size.height = [state[@"nativeHeight"] doubleValue];
            frame.origin.y = [state[@"nativeY"] doubleValue];
        }
        if (state[@"nativeWidth"] &&
            fabs(frame.size.width - [state[@"appliedWidth"] doubleValue]) < 0.01 &&
            fabs(frame.origin.x - [state[@"appliedX"] doubleValue]) < 0.01) {
            frame.origin.x = [state[@"nativeX"] doubleValue];
            frame.size.width = [state[@"nativeWidth"] doubleValue];
        }
        if (!CGRectEqualToRect(field.frame, frame)) field.frame = frame;
        field.layer.cornerRadius = [state[@"radius"] doubleValue];
        field.clipsToBounds = [state[@"clips"] boolValue];
        search.searchTextPositionAdjustment = [state[@"textOffset"] UIOffsetValue];
        [search setPositionAdjustment:[state[@"iconOffset"] UIOffsetValue] forSearchBarIcon:UISearchBarIconSearch];
        if (field.rightView == state[@"mic"]) {
            field.rightView = state[@"rightView"] == NSNull.null ? nil : state[@"rightView"];
            field.rightViewMode = [state[@"rightMode"] integerValue];
        }
        for (UIView *background in (NSMapTable *)state[@"backgrounds"])
            background.hidden = [[state[@"backgrounds"] objectForKey:background] boolValue];
        [blur removeFromSuperview];
        objc_setAssociatedObject(field, kLGIPadSearchStyleKey, nil, OBJC_ASSOCIATION_ASSIGN);
        objc_setAssociatedObject(field, kLGIPadSearchBlurKey, nil, OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    if (CGRectGetHeight(field.bounds) <= 0.0) return;
    if (!state) {
        state = [@{@"radius": @(field.layer.cornerRadius), @"clips": @(field.clipsToBounds),
                   @"textOffset": [NSValue valueWithUIOffset:search.searchTextPositionAdjustment],
                   @"iconOffset": [NSValue valueWithUIOffset:[search positionAdjustmentForSearchBarIcon:UISearchBarIconSearch]],
                   @"rightView": field.rightView ?: NSNull.null, @"rightMode": @(field.rightViewMode),
                   @"backgrounds": [NSMapTable weakToStrongObjectsMapTable]} mutableCopy];
        objc_setAssociatedObject(field, kLGIPadSearchStyleKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect frame = LGIPadSearchFieldFrame(field, field.frame, state);
    if (!CGRectEqualToRect(field.frame, frame)) field.frame = frame;
    field.layer.cornerRadius = frame.size.height * 0.5;
    field.clipsToBounds = YES;
    CGFloat contentInset = search.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft
        ? -8.0 : 8.0;
    UIOffset textOffset = [state[@"textOffset"] UIOffsetValue];
    textOffset.horizontal += contentInset;
    if (!UIOffsetEqualToOffset(search.searchTextPositionAdjustment, textOffset))
        search.searchTextPositionAdjustment = textOffset;
    UIOffset iconOffset = [state[@"iconOffset"] UIOffsetValue];
    iconOffset.horizontal += contentInset;
    if (!UIOffsetEqualToOffset([search positionAdjustmentForSearchBarIcon:UISearchBarIconSearch], iconOffset))
        [search setPositionAdjustment:iconOffset forSearchBarIcon:UISearchBarIconSearch];
    UIView *mic = state[@"mic"];
    if (!mic) {
        mic = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 44.0, 24.0)];
        mic.translatesAutoresizingMaskIntoConstraints = NO;
        [NSLayoutConstraint activateConstraints:@[
            [mic.widthAnchor constraintEqualToConstant:44.0],
            [mic.heightAnchor constraintEqualToConstant:24.0]
        ]];
        UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"mic" withConfiguration:
            [UIImageSymbolConfiguration configurationWithPointSize:16.0 weight:UIImageSymbolWeightRegular]]];
        icon.frame = CGRectMake(12.0, 0.0, 20.0, 24.0);
        icon.contentMode = UIViewContentModeCenter;
        icon.tintColor = UIColor.secondaryLabelColor;
        [mic addSubview:icon];
        mic.userInteractionEnabled = NO;
        mic.accessibilityElementsHidden = YES;
        state[@"mic"] = mic;
    }
    if (field.rightView != mic) field.rightView = mic;
    if (field.rightViewMode != UITextFieldViewModeUnlessEditing)
        field.rightViewMode = UITextFieldViewModeUnlessEditing;
    NSMapTable *backgrounds = state[@"backgrounds"];
    for (UIView *background in field.subviews) {
        if (![NSStringFromClass(background.class) isEqualToString:@"_UISearchBarSearchFieldBackgroundView"])
            continue;
        if (![backgrounds objectForKey:background]) [backgrounds setObject:@(background.hidden) forKey:background];
        background.hidden = YES;
    }
    if (!blur) {
        blur = [[LGBlurView alloc] initWithFrame:field.bounds blurRadius:14.0];
        blur.userInteractionEnabled = NO;
        blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        blur.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
            return traits.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor colorWithWhite:1.0 alpha:0.06]
                : [UIColor colorWithWhite:0.0 alpha:0.035];
        }];
        [field insertSubview:blur atIndex:0];
        objc_setAssociatedObject(field, kLGIPadSearchBlurKey, blur, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    blur.frame = field.bounds;
    blur.cornerRadius = field.layer.cornerRadius;
    [field sendSubviewToBack:blur];
}

@interface UISearchBarTextField : UITextField
@end

static void LGStyleIPadSearchField(UITextField *field) {
    for (UIView *ancestor = field.superview; ancestor; ancestor = ancestor.superview) {
        if (![ancestor isKindOfClass:UISearchBar.class]) continue;
        if ([ancestor isKindOfClass:NSClassFromString(@"PSKeyboardNavigationSearchBar")])
            LGStyleIPadSearchBar((UISearchBar *)ancestor);
        break;
    }
}

%hook UISearchBarTextField
- (void)setFrame:(CGRect)frame {
    NSMutableDictionary *state = objc_getAssociatedObject(self, kLGIPadSearchStyleKey);
    if (state && gLGSettingsControlsEnabled &&
        ((UIView *)self).traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad &&
        frame.size.height > 0.0) {
        frame = LGIPadSearchFieldFrame((UITextField *)self, frame, state);
    }
    %orig(frame);
}
- (void)layoutSubviews {
    %orig;
    LGStyleIPadSearchField((UITextField *)self);
}
- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) LGStyleIPadSearchField((UITextField *)self);
}
%end

%hook PSKeyboardNavigationSearchBar
- (void)layoutSubviews {
    %orig;
    LGStyleIPadSearchBar((UISearchBar *)self);
    LGLogSettingsHierarchy((UIView *)self);
    LGSettingsSearchReference *reference = objc_getAssociatedObject(self, kLGSettingsSearchReferenceKey);
    if (reference.footer) {
        self.hidden = YES;
        self.userInteractionEnabled = NO;
    }
}
%end

@interface PSKeyboardNavigationSearchController : UISearchController
@end

%hook PSKeyboardNavigationSearchController
- (void)viewDidAppear:(BOOL)animated {
    %orig(animated);
    LGSettingsSearchReference *reference = objc_getAssociatedObject(self.searchBar, kLGSettingsSearchReferenceKey);
    if (reference.footer && self.active) {
        [reference.footer update];
        [reference.footer.pill.searchBar becomeFirstResponder];
    }
}
%end

%hook UILayoutContainerView


- (void)layoutSubviews {
    %orig;
    LGUpdateSettingsSidebar((UIView *)self);
    if (objc_getAssociatedObject(self, kLGWideTransitionKey)) ((UIView *)self).clipsToBounds = NO;
}

- (void)didMoveToWindow {
    %orig;
    LGUpdateSettingsSidebar((UIView *)self);
}

%end

%end


%ctor {
    if (LGIsExcludedSystemProcess()) return;
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"]) return;
    LGRefreshGlobalControlEnablement();
    %init(LiquidAssPreferencesChrome);
    %init(LiquidAssPreferencesLayout);
    lgObservePreferenceReload(^{ LGRefreshGlobalControlEnablement(); });
}
