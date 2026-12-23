static void *kLGSettingsSearchFooterKey = &kLGSettingsSearchFooterKey;
static void *kLGSettingsSearchReferenceKey = &kLGSettingsSearchReferenceKey;
static void *kLGSettingsSearchInsetsKey = &kLGSettingsSearchInsetsKey;
static void *kLGSettingsSearchPinnedKey = &kLGSettingsSearchPinnedKey;
static NSHashTable *sLGSettingsSearchFooters;

@class LGSettingsSearchFooter;
static UIImage *LGSettingsSearchIcon(NSString *name, CGFloat size) {
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightRegular];
    return [[UIImage systemImageNamed:name withConfiguration:config] imageWithTintColor:UIColor.blackColor
        renderingMode:UIImageRenderingModeAlwaysOriginal];
}

static NSString *LGUIKitString(NSString *key) {
    return [[NSBundle bundleForClass:UISearchBar.class] localizedStringForKey:key value:nil table:nil];
}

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
- (void)hide;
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
    [searchBar setImage:LGSettingsSearchIcon(@"magnifyingglass", 20.0)
        forSearchBarIcon:UISearchBarIconSearch state:UIControlStateNormal];
    Class dictationClass = NSClassFromString(@"UIDictationController");
    if ([dictationClass respondsToSelector:NSSelectorFromString(@"sharedInstance")] &&
        [dictationClass instancesRespondToSelector:NSSelectorFromString(@"startDictation")]) {
        searchBar.showsBookmarkButton = YES;
        [searchBar setImage:LGSettingsSearchIcon(@"mic", 20.0)
            forSearchBarIcon:UISearchBarIconBookmark state:UIControlStateNormal];
        searchBar.searchTextField.rightView.accessibilityLabel = LGUIKitString(@"Dictate");
    }
    self.pill = [[LGSearchPillView alloc] initWithSearchBar:searchBar];
    self.closeButton = [[LGButtonView alloc] initWithFrame:CGRectMake(0.0, 0.0, 48.0, 48.0)
        symbolName:@"xmark"];
    LGLiveBackdropView *closeGlass = [[LGLiveBackdropView alloc] initWithFrame:self.closeButton.bounds
        groupName:nil filterType:LGFilterTypeForHostPrefix(@"Spotlight")];
    if (closeGlass) {
        closeGlass.layer.cornerRadius = 24.0;
        closeGlass.layer.cornerCurve = kCACornerCurveCircular;
        [self.closeButton.lgView removeFromSuperview];
        self.closeButton.lgView = closeGlass;
        [self.closeButton.backgroundContainer insertSubview:closeGlass atIndex:0];
    }
    self.closeButton.isAccessibilityElement = YES;
    self.closeButton.accessibilityTraits = UIAccessibilityTraitButton;
    self.closeButton.accessibilityLabel = LGUIKitString(@"Cancel");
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
            self.pill.searchBar.searchTextField.rightView.accessibilityLabel = LGUIKitString(@"Dictate");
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
- (void)hide {
    self.pill.hidden = YES;
    self.fade.hidden = YES;
    self.closeButton.hidden = YES;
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
    BOOL pinned = gLGSettingsControlsEnabled && owner.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad;
    if (pinned && !originalPinned)
        objc_setAssociatedObject(owner, kLGSettingsSearchPinnedKey,
            @(owner.navigationItem.hidesSearchBarWhenScrolling), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    else if (!pinned && originalPinned) {
        owner.navigationItem.hidesSearchBarWhenScrolling = originalPinned.boolValue;
        objc_setAssociatedObject(owner, kLGSettingsSearchPinnedKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }
    if (pinned || !gLGSettingsControlsEnabled) {
        objc_setAssociatedObject(owner, kLGSettingsSearchFooterKey, nil, OBJC_ASSOCIATION_ASSIGN);
        [footer restore];
        if (pinned) owner.navigationItem.hidesSearchBarWhenScrolling = NO;
        return;
    }
    if (!footer) {
        UISearchController *controller = owner.navigationItem.searchController;
        if (!isExactClass(controller.searchBar, @"PSKeyboardNavigationSearchBar")) return;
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

