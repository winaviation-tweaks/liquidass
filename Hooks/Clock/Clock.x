#include "Common.inc"
#include "Editor.inc"
#include "LegacyNotifications.inc"
#include "Artwork.inc"
#include "Layout.inc"
#include "FontPanel.inc"
#include "LiteEditor.inc"
#include "PosterBoard.inc"
#include "SokoCompatibility.inc"
#include "SavedWidgets.inc"

%group LGClockStageOne

%hook CSProminentSubtitleDateView
- (void)layoutSubviews {
    %orig;
    LGClockUpdateDate((UIView *)self);
}
%end

%hook CSProminentTimeView
- (void)layoutSubviews {
    %orig;
    if (gLGClockPosterBoard) LGClockUpdateTime((UIView *)self);
    LGClockScheduleLayout();
}
- (void)setAlpha:(CGFloat)alpha {
    %orig;
    UIView *timeView = (UIView *)self;
    BOOL coverSheet = [NSStringFromClass(timeView.window.class) isEqualToString:@"SBCoverSheetWindow"];
    if (gLGClockPosterBoard || coverSheet) {
        LGClockUpdateTime(timeView);
        LGClockScheduleLayout();
    }
}
- (void)setHidden:(BOOL)hidden {
    %orig;
    UIView *timeView = (UIView *)self;
    if (gLGClockPosterBoard || [NSStringFromClass(timeView.window.class) isEqualToString:@"SBCoverSheetWindow"])
        LGClockUpdateTime(timeView);
}
- (void)didMoveToWindow {
    %orig;
    LGClockUpdateTime((UIView *)self);
}
- (void)setDate:(NSDate *)date {
    %orig(date);
    LGClockUpdateTime((UIView *)self);
}
%end

%hook SBFLockScreenDateView
- (void)didMoveToWindow {
    %orig;
    if (LGClockIsLegacyDateView((UIView *)self)) LGClockUpdateTime((UIView *)self);
    LGClockScheduleLayout();
}
- (void)layoutSubviews {
    %orig;
    if (LGClockIsLegacyDateView((UIView *)self)) LGClockUpdateTime((UIView *)self);
    LGClockScheduleLayout();
}
- (void)setDate:(NSDate *)date {
    %orig(date);
    if (LGClockIsLegacyDateView((UIView *)self)) LGClockUpdateTime((UIView *)self);
}
%end

%hook SBFLockScreenDateSubtitleDateView
- (void)layoutSubviews {
    %orig;
    UIView *parent = ((UIView *)self).superview;
    if (LGClockIsLegacyDateView(parent)) LGClockUpdateTime(parent);
}
%end

%hook NCNotificationListView
- (void)layoutSubviews {
    %orig;
    ((UIScrollView *)self).showsVerticalScrollIndicator = NO;
    ((UIScrollView *)self).showsHorizontalScrollIndicator = NO;
    LGClockScheduleLayout();
}
- (void)setContentOffset:(CGPoint)offset {
    %orig(offset);
    LGClockScheduleLayout();
}
- (void)setFrame:(CGRect)frame {
	%orig;

	CGRect restoredFrame;
	if (![[LGClockSavedDockCoordinator activeCoordinator].notificationList getRestoredFrame:&restoredFrame forListView:self]) return;

	void (*setScrollViewFrame)(id, SEL, CGRect) = (void (*)(id, SEL, CGRect))[UIScrollView instanceMethodForSelector:_cmd];
	setScrollViewFrame(self, _cmd, restoredFrame);
	if ([self respondsToSelector:@selector(hasPerformedFirstLayout)] && self.hasPerformedFirstLayout) [self layoutIfNeeded];
}

%end

%hook CSScrollView
- (void)layoutSubviews {
    %orig;
    ((UIScrollView *)self).showsVerticalScrollIndicator = NO;
    ((UIScrollView *)self).showsHorizontalScrollIndicator = NO;
}
%end

%hook NCNotificationListHeaderTitleView
- (void)didMoveToWindow {
    %orig;
    LGClockScheduleLayout();
}
- (void)layoutSubviews {
    %orig;
    LGClockScheduleLayout();
}
%end

%hook NCNotificationListSectionRevealHintView
- (void)didMoveToWindow {
    %orig;
    LGClockScheduleLayout();
}
- (void)layoutSubviews {
    %orig;
    LGClockScheduleLayout();
}
%end

%end

%group LGClockLegacyNotifications

%hook CSCombinedListViewController
- (void)scrollViewDidScroll:(UIScrollView *)scroll {
    BOOL previous = gLGClockReadingLegacyScroll;
    gLGClockReadingLegacyScroll = (id)self == gLGClockLegacyNotificationController &&
        scroll == [(id)self notificationListScrollView];
    @try { %orig(scroll); } @finally { gLGClockReadingLegacyScroll = previous; }
    LGClockScheduleLayout();
}
- (UIEdgeInsets)_listViewDefaultContentInsets {
    UIEdgeInsets insets = %orig;
    insets.top += LGClockLegacyExtraHeight((UIViewController *)self);
    return insets;
}
- (void)viewDidLayoutSubviews {
    %orig;
    if (gLGClockLegacyNotificationController != (UIViewController *)self) {
        gLGClockLegacyNotificationController = (UIViewController *)self;
        gLGClockLegacyNotificationPadding = -1.0;
    }
    LGClockUpdateLegacyNotificationInsets();
}
%end

%hook SBCoverSheetWindow
- (void)setHidden:(BOOL)hidden {
    if (hidden) [gLGClockLiteEditor cancel];
    %orig(hidden);
    if (!hidden) LGClockInstallLiteEditor((UIWindow *)self);
}
- (void)setAlpha:(CGFloat)alpha {
    if (alpha <= 0.01) [gLGClockLiteEditor cancel];
    %orig(alpha);
}
%end

%hook NCNotificationListView
- (CGPoint)contentOffset {
    CGPoint offset = %orig;
    UIScrollView *scroll = (id)self;
    if (gLGClockReadingLegacyScroll && scroll == [(id)gLGClockLegacyNotificationController notificationListScrollView]) {
        // eat the first bit of the drag to resize the clock
        CGFloat travel = MAX(0.0, offset.y + scroll.contentInset.top);
        if (gLGClockLiteState) offset.y = -scroll.contentInset.top;
        else offset.y -= MIN(travel, LGClockLegacyCollapseRange());
    }
    return offset;
}
%end

%end

static void LGClockLabelDidChange(UILabel *label) {
    if (LGAncestorOfClass(label, NSClassFromString(@"CSProminentTimeView") ?: NSClassFromString(@"SBFLockScreenDateView")))
        LGClockScheduleLayout();
}

static void LGClockRelayoutEditor(id controller) {
    LGClockLayoutEditor(controller);
    LGClockScheduleLayout();
}

static BOOL LGClockIsActiveEditor(UIViewController *controller) {
    return LGClockEditorController(controller.view) == controller;
}

%group LGClockPosterEditor

%hook PREditingFontAndColorPickerViewController
- (void)viewDidLayoutSubviews {
    %orig;
    if (!lgHostEnabled(@"Clock")) return;
    LGClockFontPanel *panel = objc_getAssociatedObject(self, kLGClockFontPanelKey);
    BOOL added = NO;
    if (!panel) {
        panel = [[LGClockFontPanel alloc] initWithPicker:(UIViewController *)self];
        objc_setAssociatedObject(self, kLGClockFontPanelKey, panel, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        added = panel != nil;
    }
    [panel layout];
    if (added && panel.componentStack) [panel updateDetents];
}
- (CGFloat)desiredDetent {
    CGFloat native = %orig;
    if (!lgHostEnabled(@"Clock")) return native;
    LGClockFontPanel *panel = objc_getAssociatedObject(self, kLGClockFontPanelKey);
    if (panel.componentStack) return [panel desiredDetentFromNative:native];
    UIViewController *picker = (UIViewController *)self;
    UIViewController *root = picker.viewIfLoaded.window.rootViewController;
    LGClockEditorState *state = root ? objc_getAssociatedObject(root, kLGClockEditorStateKey) : nil;
    if (state && !state.modern) return native + 60.0;
    return MAX(56.0, picker.viewIfLoaded.safeAreaInsets.top) + 7.0 + 208.0 + 16.0 + 32.0 + 16.0 +
        picker.viewIfLoaded.safeAreaInsets.bottom;
}
%end

%hook BSUIVibrancyView
- (void)setConfiguration:(id)configuration {
    %orig;
    if (LGAncestorOfClass((UIView *)self, NSClassFromString(@"CSProminentDisplayView"))) LGClockScheduleLayout();
}
%end

%hook UILabel
- (void)setTextColor:(UIColor *)color {
    BOOL changed = ![self.textColor isEqual:color];
    %orig;
    if (changed) LGClockLabelDidChange(self);
}
- (void)setAttributedText:(NSAttributedString *)text {
    BOOL changed = ![self.attributedText isEqualToAttributedString:text];
    %orig;
    if (changed) LGClockLabelDidChange(self);
}
- (void)setFrame:(CGRect)frame {
    NSNumber *centerY = objc_getAssociatedObject(self, kLGClockCropHintCenterYKey);
    if (centerY) frame.origin.y = centerY.doubleValue - frame.size.height * 0.5;
    %orig(frame);
}
- (void)setCenter:(CGPoint)center {
    NSNumber *centerY = objc_getAssociatedObject(self, kLGClockCropHintCenterYKey);
    if (centerY) center.y = centerY.doubleValue;
    %orig(center);
}
%end

%hook PRMutablePosterConfiguration
- (BOOL)storeUserInfo:(NSDictionary *)info error:(NSError **)error {
    NSNumber *progress = LGClockValidatedProgress(objc_getAssociatedObject(self, kLGClockPendingProgressKey));
    NSDictionary *style = LGClockValidatedStyle(objc_getAssociatedObject(self, kLGClockPendingStyleKey));
    NSNumber *position = LGClockValidatedWidgetPosition(objc_getAssociatedObject(self, kLGClockPendingWidgetPositionKey));
    if (!progress && !style && !position) return %orig(info, error);
    if (info && ![info isKindOfClass:NSDictionary.class]) return %orig(info, error);
    NSDictionary *source = objc_getAssociatedObject(self, kLGClockSourceUserInfoKey);
    NSMutableDictionary *merged = [(info ?: source ?: @{}) mutableCopy];
    if (progress) merged[LGClockPosterProgressKey] = progress;
    if (style) merged[LGClockPosterStyleKey] = style;
    if (position) merged[LGClockPosterWidgetPositionKey] = position;
    return %orig(merged, error);
}
- (BOOL)storeConfiguredProperties:(id)properties error:(NSError **)error {
    if (!%orig(properties, error)) return NO;
    NSNumber *progress = LGClockValidatedProgress(objc_getAssociatedObject(self, kLGClockPendingProgressKey));
    NSNumber *position = LGClockValidatedWidgetPosition(objc_getAssociatedObject(self, kLGClockPendingWidgetPositionKey));
    if (!progress && !objc_getAssociatedObject(self, kLGClockPendingStyleKey) && !position) return YES;
    NSDictionary *info = LGClockConfigurationUserInfo(self) ?:
        objc_getAssociatedObject(self, kLGClockSourceUserInfoKey);
    BOOL saved = [(id)self storeUserInfo:info error:error];
    LGLog(@"[ClockPoster] target save progress=%.4f success=%d", progress.doubleValue, saved);
    return saved;
}
%end

%hook PREditingReticleView
- (void)setAlpha:(CGFloat)alpha {
    %orig;
    UIView *handle = objc_getAssociatedObject(self, kLGClockEditorHandleKey);
    handle.alpha = alpha;
}
- (void)setHidden:(BOOL)hidden {
    %orig;
    UIView *handle = objc_getAssociatedObject(self, kLGClockEditorHandleKey);
    handle.hidden = hidden;
}
- (void)setFrame:(CGRect)frame {
    NSValue *desired = objc_getAssociatedObject(self, kLGClockEditorFrameKey);
    %orig(desired ? desired.CGRectValue : frame);
}
- (void)setBounds:(CGRect)bounds {
    NSValue *desired = objc_getAssociatedObject(self, kLGClockEditorFrameKey);
    if (desired) bounds.size = desired.CGRectValue.size;
    %orig(bounds);
}
- (void)setCenter:(CGPoint)center {
    NSValue *desired = objc_getAssociatedObject(self, kLGClockEditorFrameKey);
    if (desired) center = CGPointMake(CGRectGetMidX(desired.CGRectValue), CGRectGetMidY(desired.CGRectValue));
    %orig(center);
}
- (void)layoutSubviews {
    %orig;
    if (objc_getAssociatedObject(self, kLGClockEditorFrameKey)) {
        UIView *reticle = (UIView *)self;
        for (UIView *outline in reticle.subviews) outline.frame = reticle.bounds;
    }
}
%end

%hook BSUIVibrancyEffectView
- (void)setFrame:(CGRect)frame {
    NSNumber *height = objc_getAssociatedObject(self, kLGClockEditorMaterialHeightKey);
    NSValue *desired = objc_getAssociatedObject(self, kLGClockEditorFrameKey);
    if (height && desired) {
        frame.origin = desired.CGRectValue.origin;
        frame.size.height = height.doubleValue;
    } else if (desired) frame = desired.CGRectValue;
    %orig(frame);
}
- (void)setBounds:(CGRect)bounds {
    NSNumber *height = objc_getAssociatedObject(self, kLGClockEditorMaterialHeightKey);
    if (height) bounds.size.height = height.doubleValue;
    else {
        NSValue *desired = objc_getAssociatedObject(self, kLGClockEditorFrameKey);
        if (desired) bounds.size = desired.CGRectValue.size;
    }
    %orig(bounds);
}
- (void)setCenter:(CGPoint)center {
    NSValue *desired = objc_getAssociatedObject(self, kLGClockEditorFrameKey);
    if (desired) center = CGPointMake(CGRectGetMidX(desired.CGRectValue), CGRectGetMidY(desired.CGRectValue));
    %orig(center);
}
%end

%hook PREditorRootViewController
- (void)setPresentingModalViewController:(BOOL)presenting {
    %orig;
    if (LGClockIsActiveEditor((UIViewController *)self)) LGClockRelayoutEditor(self);
}
- (void)setFocusedComplicationElement:(NSInteger)element {
    %orig;
    if (LGClockIsActiveEditor((UIViewController *)self)) LGClockRelayoutEditor(self);
}
%end

%hook PREditorCombinedRootViewController
- (void)viewDidLayoutSubviews {
    %orig;
    LGClockRelayoutEditor(self);
}
- (void)updateReticlesIfNeeded {
    %orig;
    LGClockRelayoutEditor(self);
}
%end

%hook PREditorSeparatedRootViewController
- (void)viewDidLayoutSubviews {
    %orig;
    LGClockRelayoutEditor(self);
}
- (void)updateReticlesIfNeeded {
    %orig;
    LGClockRelayoutEditor(self);
}
%end

%end

%group LGClockPosterSelection

%hook PBUIPosterViewController
- (void)viewDidLoad {
    %orig;
    LGClockUsePosterConfiguration(LGClockObjectIvar(self, "_configuration"));
}
- (void)updateConfiguration:(id)configuration {
    %orig(configuration);
    LGClockUsePosterConfiguration(LGClockObjectIvar(self, "_configuration"));
}
%end

%end

%group LGClockPosterWidgets

%hook PosterBoardLockScreenPosterCollectionViewCell
- (void)descriptorsDidChangeForDescriptorProvider:(id)provider {
    %orig;
    objc_setAssociatedObject(self, kLGClockPosterConfigurationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSUInteger remaining = 128;
    LGClockRegisterEditorTimes((UIView *)self, &remaining);
    LGClockRefreshSavedWidgets();
    LGClockScheduleLayout();
}
%end

%hook PREditingSceneViewController
- (void)setFocusedElement:(NSInteger)element {
    if (element == 2 && [(id)self focusedElement] != 2 && LGClockActiveWidgetLayout()) LGClockWidgetPickerStart(YES);
    %orig;
}
- (void)_presentComplicationGallery {
    if (LGClockActiveWidgetLayout() && [(id)self presentedComplicationsGallery]) return;
    %orig;
}
- (BOOL)_shouldAllowAddComplicationsTapGesture {
    return LGClockActiveWidgetLayout() ? NO : %orig;
}
- (BOOL)_shouldAllowAddComplicationsTapGestureForLocation:(NSInteger)location {
    return location == 0 && LGClockActiveWidgetLayout() ? NO : %orig;
}
- (void)viewDidLayoutSubviews {
    %orig;
    [gLGClockWidgetControllers addObject:(UIViewController *)self];
    LGClockApplyWidgetFrame((UIViewController *)self);
}
%end

%hook PRGraphicComplicationContainerViewController
- (void)setFocused:(BOOL)focused animationSettings:(id)settings {
    %orig;
    UIViewController *container = ((UIViewController *)self).parentViewController;
    if (!container || ![(id)container usesEditingLayout]) return;
    UIView *graphic = ((UIViewController *)self).view;
    if (!focused) [graphic.layer removeAnimationForKey:@"lgWidgetPickerMove"];
    LGClockApplyWidgetFrame(container);
    uint64_t layout = focused ? LGClockActiveWidgetLayout() : 0;
    if (!layout) return;
    CGFloat upperTop = LGClockWidgetLayoutUpperTop(layout), height = LGClockWidgetLayoutHeight(layout);
    if (height <= 0 || upperTop + height > CGRectGetHeight(container.view.bounds) + 1 ||
        [graphic.layer animationForKey:@"lgWidgetPickerMove"]) return;
    CALayer *presented = graphic.layer.presentationLayer;
    CGPoint from = presented ? presented.position : graphic.center;
    CGPoint target = [container.view convertPoint:CGPointMake(0, upperTop + height * 0.5)
                                         toView:graphic.superview];
    target.x = graphic.center.x;
    if (fabs(from.y - target.y) <= 1.0) return;
    [UIView performWithoutAnimation:^{ graphic.center = target; }];
    LGClockAnimateWidgetMove(graphic, from, LGClockWidgetPickerStart(NO));
    [CATransaction flush];
}
- (void)_tapGestureRecognized:(UITapGestureRecognizer *)gesture {
    uint64_t layout = LGClockActiveWidgetLayout();
    if (layout) {
        if (!((UIViewController *)self).view.subviews.count) return;
        UIViewController *container = ((UIViewController *)self).parentViewController;
        if (container && [(id)container usesEditingLayout]) {
            CGFloat top = LGClockWidgetLayoutTop(layout), height = LGClockWidgetLayoutHeight(layout);
            CGFloat touchY = [gesture locationInView:container.view].y;
            if (height <= 0 || touchY < top || touchY > top + height) return;
        }
    }
    %orig;
}
%end

%hook PRComplicationContainerViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *controller = (UIViewController *)self;
    if (!lgHostEnabled(@"Clock") || ![(id)self usesEditingLayout]) return;
    id child = LGClockObjectIvar(self, "_graphicComplicationContainerViewController");
    if (![child isKindOfClass:UIViewController.class]) return;
    UIView *graphic = ((UIViewController *)child).view;
    if (!objc_getAssociatedObject(graphic, kLGClockOriginalGraphicFrameKey))
        objc_setAssociatedObject(graphic, kLGClockOriginalGraphicFrameKey,
            [NSValue valueWithCGRect:graphic.frame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [gLGClockWidgetControllers addObject:controller];
    LGClockApplyWidgetFrame(controller);
}
%end

%end

%group LGClockArtworkRemote
%hook LGClockArtworkController
- (void)setArtworkVisible:(BOOL)visible {
    %orig(visible);
    LGClockPublishArtworkVisibility(visible);
}
- (void)dealloc {
    LGClockPublishArtworkVisibility(NO);
    %orig;
}
%end
%end

// adapted from Soko (GPLv3), see NOTICES.md in project root
@interface FBSSceneSettings (LGClockSavedAstronomy)
@property (nonatomic, readonly) CGRect frame;
- (BOOL)pr_usesEditingLayout;
@end

@interface PRPosterEnvironmentImpl : NSObject
- (CGRect)contentCutoutBounds;
- (CGRect)floatingObscurableBounds;
@end

@protocol LGClockSavedAstronomyEnvironmentSource <NSObject>
@property (nonatomic, readonly) id environment;
@end

@interface LGClockSavedAegirRenderingController : NSObject
- (void)renderer:(id)renderer didInitializeWithEnvironment:(id)environment;
- (void)renderer:(id)renderer didUpdateEnvironment:(id)environment withTransition:(id)transition;
- (void)rendererDidInvalidate:(id)renderer;
@end

%group LGClockSavedDock

%hook CSCoverSheetViewController

- (void)viewDidLoad {
	%orig;

	gLGClockSavedCoverSheetViewController = self;
	[[LGClockSavedDockCoordinator coordinatorForCoverSheetViewController:self] setEnabled:gLGClockSavedActivePosterUsesBottomLayout];
}

- (void)_updateComplicationsContainerView {
	%orig;

	[[LGClockSavedDockCoordinator coordinatorForCoverSheetView:self.viewIfLoaded].notificationList updateLayout];
}

- (double)listMinY {
	double listMinY = %orig;

	LGClockSavedNotificationList *notificationList = [LGClockSavedDockCoordinator coordinatorForCoverSheetView:self.viewIfLoaded].notificationList;
	return notificationList ? [notificationList listMinYByAdjustingListMinY:listMinY] : listMinY;
}

%end

%hook CSCoverSheetView

- (void)layoutSubviews {
	%orig;

	[[LGClockSavedDockCoordinator coordinatorForCoverSheetView:self] coverSheetViewDidLayout];
}

- (void)_layoutDateView {
	%orig;

	[[LGClockSavedDockCoordinator coordinatorForCoverSheetView:self] coverSheetViewDidLayout];
}

%end

%hook CSComplicationManager

- (void)_updateComplicationsForActivePosterConfiguration {
	%orig;

	PRSWallpaperObserverState *state = LGClockSavedIvarObject(self, "_wallpaperState");
	PRSPosterConfiguration *configuration = [state respondsToSelector:@selector(activeLock)] ? state.activeLock : nil;
	LGClockUsePosterConfiguration(configuration);
}

%end

%hook CSProminentDisplayViewController

- (void)_updateViewColors {
	%orig;

	LGClockSavedPost(LGClockSavedProminentDisplayVibrancyDidChangeNotification, self);
}

- (void)setVibrancyContentType:(long long)contentType {
	%orig;

	LGClockSavedPost(LGClockSavedProminentDisplayVibrancyDidChangeNotification, self);
}

- (void)interactiveTransition:(id)transition didUpdate:(double)progress {
	%orig;

	LGClockSavedPost(LGClockSavedProminentDisplayVibrancyDidChangeNotification, self);
}

- (void)setContentAlpha:(double)alpha forElements:(unsigned long long)elements {
	%orig;

	if (elements & kLGClockSavedComplicationRowElement) LGClockSavedPost(LGClockSavedProminentDisplayContentAlphaDidChangeNotification, self);
}

%end

%end

%group LGClockSavedDockListFooter

%hook NCNotificationListView

- (void)_layoutOverlayFooterViewIfNecessary {
	%orig;

	LGClockSavedMoveFooter(self.overlayFooterView, self, NULL);
}

%end

%end

%group LGClockSavedDockContainerFooter

%hook NCNotificationStructuredListView

- (void)layoutSubviews {
	%orig;

	CGFloat centerY;
	if (!LGClockSavedMoveFooter(self.footerView, self, &centerY)) return;

	id<NCNotificationStructuredListViewDelegate> delegate = self.delegate;
	if ([delegate respondsToSelector:@selector(notificationStructuredListView:didChangeFooterCenterY:)]) {
		[delegate notificationStructuredListView:self didChangeFooterCenterY:centerY];
	}
}

%end

%end

%group LGClockSavedDockWidgetDescriptors

%hook CSComplicationContainerViewController

- (void)setWidgetDescriptors:(NSArray *)widgetDescriptors {
	%orig;

	LGClockSavedRefreshDockSoon();
}

%end

%end

%group LGClockSavedDockWidgetGrid

%hook CSWidgetGridViewController

- (void)setComplicationDescriptors:(NSArray *)complicationDescriptors iconLayout:(id)iconLayout {
	%orig;

	LGClockSavedRefreshDockSoon();
}

%end

%end

%group LGClockSavedDockFooterInsets

%hook CSCombinedListViewController

- (UIEdgeInsets)notificationStructuredListViewControllerRequestsEdgeInsetsForOverlayFooterView:(id)structuredListViewController {
	UIEdgeInsets insets = %orig;

	return LGClockSavedAdjustedFooterInsets(insets, self);
}

%end

%end

%group LGClockSavedDockFooterInsetsForOrientation

%hook CSCombinedListViewController

- (UIEdgeInsets)notificationStructuredListViewControllerRequestsEdgeInsetsForOverlayFooterView:(id)structuredListViewController forOrientation:(long long)orientation {
	UIEdgeInsets insets = %orig;

	return LGClockSavedAdjustedFooterInsets(insets, self);
}

%end

%end

%group LGClockSavedSavedDepthEffect

%hook FBSSceneSettings

- (BOOL)pr_isDepthEffectDisallowed {
	return gLGClockSavedWallpaperDepthQuerySettings == (__bridge const void *)self ? NO : %orig;
}

%end

%hook PBUIPosterLockViewController

- (id)portalSourceForReplicaView:(UIView *)replica {
	NSString *reason = LGClockSavedIvarObject(replica, "_reason");
	if (![LGClockSavedCoordinator() allowsWallpaperDepthEffect] ||
		![reason isKindOfClass:[NSString class]] || ![reason isEqualToString:@"CSCoverSheetViewController"]) return %orig;

	FBScene *scene = LGClockSavedIvarObject(self, "_scene");
	FBSSceneSettings *settings = [scene respondsToSelector:@selector(settings)] ? scene.settings : nil;
	if (!settings) return %orig;
	[LGClockSavedCoordinator() registerWallpaperDepthScene:scene forReplica:replica];

	// get the native source while the scene fix goes out, depth pref stays as is
	const void *previous = gLGClockSavedWallpaperDepthQuerySettings;
	gLGClockSavedWallpaperDepthQuerySettings = (__bridge const void *)settings;
	@try {
		return %orig;
	}
	@finally {
		gLGClockSavedWallpaperDepthQuerySettings = previous;
	}
}

%end

%end

%group LGClockSavedSavedDepthSettings

%hook PBUIPosterViewController

- (void)scene:(FBScene *)scene willUpdateSettings:(FBSMutableSceneSettings *)settings withTransitionContext:(id)context {
	%orig;
	if (scene == LGClockSavedIvarObject(self, "_scene")) {
		[LGClockSavedCoordinator() prepareWallpaperDepthScene:scene settings:settings];
	}
}

%end

%end

static __thread const void *gLGClockSavedEditorDepthQueryController;

static BOOL LGClockSavedEditsLockScreen(PREditingSceneViewController *controller) {
	return lgHostEnabled(@"Clock") && (![controller respondsToSelector:@selector(posterRole)] ||
		[controller.posterRole isEqualToString:@"PRPosterRoleLockScreen"]);
}

static BOOL LGClockSavedEditorDepthDisallowed(PREditingSceneViewController *controller) {
	if ([controller _shouldDepthEffectBeDisallowed]) return YES;

	if (![controller respondsToSelector:@selector(configuredProperties)]) return NO;
	PRPosterConfiguredProperties *properties = controller.configuredProperties;
	if (![properties respondsToSelector:@selector(titleStyleConfiguration)]) return NO;
	id titleStyle = properties.titleStyleConfiguration;
	return [titleStyle respondsToSelector:@selector(prefersVerticalTitleLayout)] &&
		[titleStyle prefersVerticalTitleLayout];
}

%group LGClockSavedEditorDepthEffect

%hook PREditingSceneViewController

- (BOOL)_hasGraphicComplications {
	if (gLGClockSavedEditorDepthQueryController == (__bridge const void *)self) return NO;
	return %orig;
}

- (BOOL)_shouldDepthEffectBeDisallowed {
	if (!LGClockSavedEditsLockScreen(self)) return %orig;

	const void *previous = gLGClockSavedEditorDepthQueryController;
	gLGClockSavedEditorDepthQueryController = (__bridge const void *)self;
	@try {
		return %orig;
	}
	@finally {
		gLGClockSavedEditorDepthQueryController = previous;
	}
}

- (void)viewDidLayoutSubviews {
	%orig;

	if (!LGClockSavedEditsLockScreen(self)) return;
	FBScene *scene = LGClockSavedIvarObject(self, "_scene");
	if (![scene respondsToSelector:@selector(updateSettingsWithBlock:)] || ![scene.settings respondsToSelector:@selector(pr_isDepthEffectDisallowed)]) return;

	BOOL disallowed = LGClockSavedEditorDepthDisallowed(self);
	if ([scene.settings pr_isDepthEffectDisallowed] == disallowed) return;
	[scene updateSettingsWithBlock:^(FBSMutableSceneSettings *settings) {
		[settings pr_setDepthEffectDisallowed:disallowed];
	}];
}

%end

%end

%group LGClockSavedEditorDepthEffectDisallowed

%hook PREditingSceneViewController

- (BOOL)_depthEffectDisallowed {
	BOOL disallowed = %orig;
	if (!disallowed || !LGClockSavedEditsLockScreen(self)) return disallowed;

	return LGClockSavedEditorDepthDisallowed(self);
}

%end

%end

void LGClockSavedEditorDepthEffectInstallHooks(void) {
	%init(LGClockSavedEditorDepthEffect);
	if ([%c(PREditingSceneViewController) instancesRespondToSelector:@selector(_depthEffectDisallowed)]) {
		%init(LGClockSavedEditorDepthEffectDisallowed);
	}
}

#if defined(__arm64__)
#import <ptrauth.h>

static const uint32_t kLGClockSavedBranchLinkMask = 0xFC000000;
static const uint32_t kLGClockSavedBranchLinkOpcode = 0x94000000;
static const uint32_t kLGClockSavedReturnInstruction = 0xD65F03C0;
static const uint32_t kLGClockSavedReturnAAInstruction = 0xD65F0BFF;
static const uint32_t kLGClockSavedReturnABInstruction = 0xD65F0FFF;
static const NSUInteger kLGClockSavedMaximumScannedInstructions = 64;

static uintptr_t gLGClockSavedRendererDepthPredicateStart;
static uintptr_t gLGClockSavedRendererDepthPredicateEnd;

static BOOL LGClockSavedIsReturnInstruction(uint32_t instruction) {
	return instruction == kLGClockSavedReturnInstruction || instruction == kLGClockSavedReturnAAInstruction || instruction == kLGClockSavedReturnABInstruction;
}

static BOOL LGClockSavedLocateRendererDepthPredicate(void) {
	IMP floatingView = class_getMethodImplementation(objc_getClass("PRRenderer"), @selector(floatingView));
	if (!floatingView) return NO;

	const uint32_t *code = ptrauth_strip((const uint32_t *)floatingView, ptrauth_key_function_pointer);
	const uint32_t *predicate = NULL;
	for (NSUInteger i = 0; i < kLGClockSavedMaximumScannedInstructions && !predicate; i++) {
		if (LGClockSavedIsReturnInstruction(code[i])) return NO;
		if ((code[i] & kLGClockSavedBranchLinkMask) != kLGClockSavedBranchLinkOpcode) continue;
		int32_t offset = (int32_t)(code[i] << 6) >> 6;
		predicate = code + i + offset;
	}
	if (!predicate) return NO;

	for (NSUInteger i = 0; i < kLGClockSavedMaximumScannedInstructions; i++) {
		if (!LGClockSavedIsReturnInstruction(predicate[i])) continue;
		gLGClockSavedRendererDepthPredicateStart = (uintptr_t)predicate;
		gLGClockSavedRendererDepthPredicateEnd = (uintptr_t)(predicate + i);
		return YES;
	}
	return NO;
}

%group LGClockSavedRendererDepthEffect

%hook FBSSceneSettings

- (BOOL)pui_isComplicationRowConfigured {
	uintptr_t caller = (uintptr_t)ptrauth_strip(__builtin_return_address(0), ptrauth_key_return_address);
	if (lgHostEnabled(@"Clock") && caller > gLGClockSavedRendererDepthPredicateStart && caller < gLGClockSavedRendererDepthPredicateEnd) return NO;
	return %orig;
}

%end

%end

void LGClockSavedRendererDepthEffectInstallHooks(void) {
	if (!LGClockSavedLocateRendererDepthPredicate()) return;
	%init(LGClockSavedRendererDepthEffect);
}
#endif

%group LGClockSavedPosterPreview

%hook LGClockSavedLockScreenPosterCollectionViewCell

- (void)layoutSubviews {
	%orig;
	[LGClockSavedPosterLayout updateDepthMaskForPosterCell:self];
}

- (void)prepareForReuse {
	%orig;
	[LGClockSavedPosterLayout clearDepthMaskForPosterCell:self];
}

%end

%end

%group LGClockSavedLiquidAssPoster

%hook CSProminentLayoutController

- (CGRect)_frameForElement:(unsigned long long)element withBoundingRect:(CGRect)rect variant:(unsigned long long)variant {
	CGRect frame = %orig;

	return [LGClockSavedPosterLayout frameByAdjustingFrame:frame forElement:element boundingRect:rect variant:variant layoutController:self];
}

%end

%hook PRComplicationContainerViewController

- (void)viewDidLoad {
	%orig;

	[LGClockSavedPosterLayout registerComplicationContainerViewController:self];
}

%end

%end

static __thread BOOL gLGClockSavedAstronomyPositioningWithoutRow;
static NSMapTable<LGClockSavedAegirRenderingController *, id<LGClockSavedAstronomyEnvironmentSource>> *gLGClockSavedAstronomyRenderers;

static CGRect LGClockSavedAstronomyBounds(id environment, CGRect (^original)(void)) {
	FBSSceneSettings *settings = LGClockSavedIvarObject(environment, "_settings");
	if (!settings || !LGClockSavedIsPortrait(settings.frame)) return original();
	if ([settings pr_usesEditingLayout] || !lgHostEnabled(@"Clock")) return original();
	BOOL bottom = LGClockSavedDockActiveUsesBottomLayout();
	if (!bottom || isnan(LGClockSavedDockGeometryBottomInset())) return original();

	// only astronomy gets the no top row bounds, everything else sees the real state
	BOOL previous = gLGClockSavedAstronomyPositioningWithoutRow;
	gLGClockSavedAstronomyPositioningWithoutRow = YES;
	@try {
		return original();
	}
	@finally {
		gLGClockSavedAstronomyPositioningWithoutRow = previous;
	}
}

%group LGClockSavedAstronomy

%hook FBSSceneSettings

- (BOOL)pr_isComplicationRowConfigured {
	return gLGClockSavedAstronomyPositioningWithoutRow ? NO : %orig;
}

%end

%hook PRPosterEnvironmentImpl

- (CGRect)contentCutoutBounds {
	return LGClockSavedAstronomyBounds(self, ^{
		return %orig;
	});
}

- (CGRect)floatingObscurableBounds {
	return LGClockSavedAstronomyBounds(self, ^{
		return %orig;
	});
}

%end

%hook LGClockSavedAegirRenderingController

- (void)renderer:(id)renderer didInitializeWithEnvironment:(id)environment {
	[gLGClockSavedAstronomyRenderers setObject:renderer forKey:self];
	%orig;
}

- (void)renderer:(id)renderer didUpdateEnvironment:(id)environment withTransition:(id)transition {
	[gLGClockSavedAstronomyRenderers setObject:renderer forKey:self];
	%orig;
}

- (void)rendererDidInvalidate:(id)renderer {
	[gLGClockSavedAstronomyRenderers removeObjectForKey:self];
	%orig;
}

%end

%end

void LGClockSavedAstronomyInstallHooks(void) {
	Class rendererClass = NSClassFromString(@"AegirPoster.AegirRenderingController") ?: NSClassFromString(@"_TtC11AegirPoster24AegirRenderingController");
	Class environmentClass = NSClassFromString(@"PRPosterEnvironmentImpl");
	Class settingsClass = NSClassFromString(@"FBSSceneSettings");
	if (![rendererClass instancesRespondToSelector:@selector(renderer:didInitializeWithEnvironment:)] ||
		![rendererClass instancesRespondToSelector:@selector(renderer:didUpdateEnvironment:withTransition:)] ||
		![rendererClass instancesRespondToSelector:@selector(rendererDidInvalidate:)] ||
		![environmentClass instancesRespondToSelector:@selector(contentCutoutBounds)] ||
		![environmentClass instancesRespondToSelector:@selector(floatingObscurableBounds)] ||
		![settingsClass instancesRespondToSelector:@selector(pr_usesEditingLayout)] ||
		![settingsClass instancesRespondToSelector:@selector(pr_isComplicationRowConfigured)] ||
		![settingsClass instancesRespondToSelector:@selector(frame)]) return;

	gLGClockSavedAstronomyRenderers = [NSMapTable weakToWeakObjectsMapTable];

	LGClockSavedDockGeometryReload();
	%init(LGClockSavedAstronomy, LGClockSavedAegirRenderingController = rendererClass);

	LGClockSavedDockGeometryObserve(^{
		// these recalculate the crop on their own
		// aegir ignores the transition arg on 16.3.1
		for (LGClockSavedAegirRenderingController *controller in gLGClockSavedAstronomyRenderers.keyEnumerator.allObjects) {
			id<LGClockSavedAstronomyEnvironmentSource> renderer = [gLGClockSavedAstronomyRenderers objectForKey:controller];
			id environment = renderer.environment;
			if (environment) [controller renderer:renderer didUpdateEnvironment:environment withTransition:nil];
		}
	});
}

static void LGClockSavedInitDock(void) {
	if (![LGClockSavedDockCoordinator isSupported]) return;

	%init(LGClockSavedDock);
	if ([objc_getClass("FBSSceneSettings") instancesRespondToSelector:@selector(pr_isDepthEffectDisallowed)] &&
		[objc_getClass("PBUIPosterLockViewController") instancesRespondToSelector:@selector(portalSourceForReplicaView:)]) {
		%init(LGClockSavedSavedDepthEffect);
		if ([objc_getClass("PBUIPosterViewController") instancesRespondToSelector:@selector(scene:willUpdateSettings:withTransitionContext:)]) {
			%init(LGClockSavedSavedDepthSettings);
		}
	}

	if ([objc_getClass("NCNotificationListView") instancesRespondToSelector:@selector(_layoutOverlayFooterViewIfNecessary)]) {
		%init(LGClockSavedDockListFooter);
	} else if ([objc_getClass("NCNotificationStructuredListView") instancesRespondToSelector:@selector(footerView)]) {
		%init(LGClockSavedDockContainerFooter);
	}

	if ([objc_getClass("CSComplicationContainerViewController") instancesRespondToSelector:@selector(setWidgetDescriptors:)]) {
		%init(LGClockSavedDockWidgetDescriptors);
	} else if ([objc_getClass("CSWidgetGridViewController") instancesRespondToSelector:@selector(setComplicationDescriptors:iconLayout:)]) {
		%init(LGClockSavedDockWidgetGrid);
	}

	Class combinedListClass = objc_getClass("CSCombinedListViewController");
	if ([combinedListClass instancesRespondToSelector:@selector(notificationStructuredListViewControllerRequestsEdgeInsetsForOverlayFooterView:forOrientation:)]) {
		%init(LGClockSavedDockFooterInsetsForOrientation);
	} else if ([combinedListClass instancesRespondToSelector:@selector(notificationStructuredListViewControllerRequestsEdgeInsetsForOverlayFooterView:)]) {
		%init(LGClockSavedDockFooterInsets);
	}
}

static BOOL LGClockSavedInitPosterPreview(void) {
	static BOOL initialized;
	if (initialized) return YES;
	Class posterCellClass = NSClassFromString(@"PosterBoard.LockScreenPosterCollectionViewCell") ?: NSClassFromString(@"_TtC11PosterBoard34LockScreenPosterCollectionViewCell");
	if (posterCellClass) {
		%init(LGClockSavedPosterPreview, LGClockSavedLockScreenPosterCollectionViewCell = posterCellClass);
		initialized = YES;
	}
	return initialized;
}

static id gLGClockSavedPosterPreviewLaunchObserver;
static void LGClockInstallSavedWidgets(void) {
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        LGClockSavedInitDock();
    } else if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.NanoUniverse.AegirProxyApp.AegirPoster"]) {
        LGClockSavedAstronomyInstallHooks();
    } else if ([LGClockSavedPosterLayout isSupported]) {
#if defined(__arm64__)
        if (@available(iOS 18.0, *)) {
            if ([objc_getClass("PRRenderer") instancesRespondToSelector:@selector(floatingView)] &&
                [objc_getClass("FBSSceneSettings") instancesRespondToSelector:@selector(pui_isComplicationRowConfigured)])
                LGClockSavedRendererDepthEffectInstallHooks();
        }
#endif
        Class editor = objc_getClass("PREditingSceneViewController");
        if ([editor instancesRespondToSelector:@selector(_hasGraphicComplications)] &&
            [editor instancesRespondToSelector:@selector(_shouldDepthEffectBeDisallowed)])
            LGClockSavedEditorDepthEffectInstallHooks();
        %init(LGClockSavedLiquidAssPoster);
        LGClockSavedDockGeometryObserve(^{ [LGClockSavedPosterLayout relayoutAnimated:YES]; });
        if (gLGClockPosterBoard && !LGClockSavedInitPosterPreview()) {
            gLGClockSavedPosterPreviewLaunchObserver = [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification
                object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                    LGClockSavedInitPosterPreview();
                    [NSNotificationCenter.defaultCenter removeObserver:gLGClockSavedPosterPreviewLaunchObserver];
                    gLGClockSavedPosterPreviewLaunchObserver = nil;
                }];
        }
    }
}

%ctor {
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    Class artworkController = NSClassFromString(@"MediaRemoteUI.CoverSheetBackgroundViewController");
    if ([bundle isEqualToString:@"com.apple.MediaRemoteUI"] && artworkController) {
        LGClockPublishArtworkVisibility(NO);
        %init(LGClockArtworkRemote, LGClockArtworkController = artworkController);
    }
    if ([bundle isEqualToString:@"com.apple.springboard"]) LGClockObserveArtwork();
    gLGClockPosterBoard = [bundle isEqualToString:@"com.apple.PosterBoard"];
    if (gLGClockPosterBoard) {
        gLGClockLocationWidgetTap = [NSClassFromString(@"PREditingSceneViewController")
            instancesRespondToSelector:@selector(_shouldAllowAddComplicationsTapGestureForLocation:)];
        notify_register_check(LGClockWidgetDragNotification, &gLGClockWidgetDragToken);
        gLGClockWidgetControllers = NSHashTable.weakObjectsHashTable;
        notify_register_dispatch(LGClockWidgetLayoutNotification, &gLGClockWidgetLayoutToken,
            dispatch_get_main_queue(), ^(int token) {
                for (UIViewController *controller in gLGClockWidgetControllers.allObjects)
                    LGClockApplyWidgetFrame(controller);
            });
        static int addToken;
        notify_register_dispatch(LGClockWidgetAddNotification, &addToken,
            dispatch_get_main_queue(), ^(int token) {
                if (!LGClockActiveWidgetLayout()) return;
                for (UIViewController *controller in gLGClockWidgetControllers.allObjects) {
                    if (!controller.view.window || controller.view.window.hidden || ![(id)controller usesEditingLayout]) continue;
                    if (gLGClockLocationWidgetTap &&
                        [controller respondsToSelector:@selector(_presentComplicationGallery)]) {
                        [(id)controller _presentComplicationGallery];
                        break;
                    }
                    id child = LGClockObjectIvar(controller, "_graphicComplicationContainerViewController");
                    if (child && [controller respondsToSelector:@selector(graphicComplicationContainerViewControllerDidTapAdd:)]) {
                        [(id)controller graphicComplicationContainerViewControllerDidTapAdd:child];
                        break;
                    }
                }
            });
        %init(LGClockPosterWidgets, PosterBoardLockScreenPosterCollectionViewCell = NSClassFromString(@"PosterBoard.LockScreenPosterCollectionViewCell"));
    }
    NSDictionary *extension = NSBundle.mainBundle.infoDictionary[@"NSExtension"];
    gLGClockPosterProcess = [extension[@"NSExtensionPointIdentifier"] isEqualToString:@"com.apple.posterkit.provider"];
    LGLog(@"[ClockInject] ctor bundle=%@ process=%@ os=%@ poster=%d provider=%d prominentTime=%@ prominentDisplay=%@ legacyDate=%@ subtitle=%@ vibrancy=%@",
        bundle, NSProcessInfo.processInfo.processName, UIDevice.currentDevice.systemVersion,
        gLGClockPosterBoard, gLGClockPosterProcess,
        NSClassFromString(@"CSProminentTimeView"), NSClassFromString(@"CSProminentDisplayView"),
        NSClassFromString(@"SBFLockScreenDateView"), NSClassFromString(@"CSProminentSubtitleDateView"),
        NSClassFromString(@"BSUIVibrancyView"));
    if (![bundle isEqualToString:@"com.apple.springboard"] && !gLGClockPosterProcess && !gLGClockPosterBoard) return;
    %init(LGClockStageOne);
    LGClockInstallSokoBridge();
    _dyld_register_func_for_add_image(LGClockSokoImageAdded);
    if (!LGClockSokoLoaded()) LGClockInstallSavedWidgets();
    if (gLGClockPosterProcess) {
        // renamed on ios 17
        Class root = NSClassFromString(@"PREditorRootViewController");
        NSDictionary *accessors = @{
            @"timeReticleView": @"titleReticleView",
            @"graphicComplicationsReticleView": @"complicationRowReticleView",
            @"graphicComplicationsEmptyView": @"complicationRowEmptyStateView",
            @"timeGestureView": @"titleGestureView"
        };
        for (NSString *name in accessors) {
            SEL selector = NSSelectorFromString(name);
            Method method = class_getInstanceMethod(root, NSSelectorFromString(accessors[name]));
            if (!class_getInstanceMethod(root, selector) && method)
                class_addMethod(root, selector, method_getImplementation(method), method_getTypeEncoding(method));
        }
        Class fontPicker = NSClassFromString(@"PREditingFontAndContentStylePickerViewController") ?:
            NSClassFromString(@"PREditingFontAndColorPickerViewController");
        %init(LGClockPosterEditor, PREditingFontAndColorPickerViewController = fontPicker);
        notify_register_dispatch(LGClockWidgetDragNotification, &gLGClockWidgetDragToken,
            dispatch_get_main_queue(), ^(int token) {
                uint64_t value = 0;
                if (notify_get_state(token, &value) != NOTIFY_STATUS_OK) return;
                UIGestureRecognizerState phase = (UIGestureRecognizerState)(value >> 32);
                CGFloat translation = (int32_t)(uint32_t)value / 16.0;
                if (phase < UIGestureRecognizerStateBegan || phase > UIGestureRecognizerStateCancelled) return;
                for (UIView *timeView in LGClockTimeViews().allObjects) {
                    UIViewController *controller = LGClockEditorController(timeView);
                    if (!controller || controller.view.window.hidden) continue;
                    LGClockEditorState *state = objc_getAssociatedObject(controller, kLGClockEditorStateKey);
                    if (!state.installed ||
                        fabs(translation) > CGRectGetHeight(controller.view.bounds) * 4.0) continue;
                    if (phase == UIGestureRecognizerStateBegan && state.remoteWidgetDragging) {
                        [state dragWidgetsWithState:UIGestureRecognizerStateCancelled translation:0];
                        state.remoteWidgetDragging = NO;
                    }
                    if (!state.remoteWidgetDragging) {
                        if (state.draggingWidgets || phase == UIGestureRecognizerStateCancelled) return;
                        state.remoteWidgetDragging = YES;
                        [state dragWidgetsWithState:UIGestureRecognizerStateBegan translation:0];
                    }
                    if (phase != UIGestureRecognizerStateBegan)
                        [state dragWidgetsWithState:phase translation:translation];
                    if (phase == UIGestureRecognizerStateEnded || phase == UIGestureRecognizerStateCancelled)
                        state.remoteWidgetDragging = NO;
                    break;
                }
            });
    }
    else if (!gLGClockPosterBoard) {
        %init(LGClockPosterSelection);
        if (!NSClassFromString(@"CSProminentTimeView")) {
            LGClockLoadLegacyPreferences();
            %init(LGClockLegacyNotifications);
            dispatch_async(dispatch_get_main_queue(), ^{
                for (UIWindow *window in UIApplication.sharedApplication.windows) LGClockInstallLiteEditor(window);
            });
        }
    }
    LGObservePreferenceChanges(^{
        LGClockRefreshSavedWidgets();
        if (!gLGClockPosterProcess && !gLGClockPosterBoard) LGClockLoadLegacyPreferences();
        for (UIView *timeView in LGClockTimeViews().allObjects) {
            LGClockUpdateTime(timeView);
            LGClockReplacementTimeView *replacement = objc_getAssociatedObject(timeView, kLGClockReplacementTimeKey);
            [replacement.glass refreshAppearance];
        }
        LGClockScheduleLayout();
    });
    [NSNotificationCenter.defaultCenter addObserverForName:@"LGLiveBackdropViewFilterDidAttach"
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            NSString *type = [note.object isKindOfClass:LGLiveBackdropView.class] ? ((LGLiveBackdropView *)note.object).lgFilterType : nil;
            if ([type isEqualToString:@"dylv.liquidglass.clock"] || [type hasPrefix:@"dylv.liquidglass.clockeditor"]) LGClockScheduleLayout();
        }];
}
