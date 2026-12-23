#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "../LiquidAssPrefs/LGPrefs.h"
#import "../Shared/LGSharedDefs.h"
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGFadeColor.h"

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
    SEL selector = NSSelectorFromString(@"specifier");
    id specifier = [cell respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(cell, selector) : nil;
    for (NSString *key in @[@"lazy-bundle", @"bundle", @"bundlePath"])
        if ([[LGPreferenceSpecifierProperty(specifier, key) description] containsString:@"LiquidAssPrefs"]) return YES;
    NSString *title = cell.textLabel.text ?: LGPreferenceSpecifierProperty(specifier, @"label");
    return [title isEqualToString:@"Liquid (Gl)ass"] &&
           [[LGPreferenceSpecifierProperty(specifier, @"detail") description] containsString:@"LGPRootListController"];
}

static void LGUpdateLiquidAssEntryFooter(UITableViewCell *cell) {
    UILabel *footer = objc_getAssociatedObject(cell, kLGLiquidAssEntryFooterKey);
    if (!gLGSettingsControlsEnabled || !LGIsLiquidAssPreferenceLoaderCell(cell)) {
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

// exact class, direct subviews only
static UIView *LGChildNamed(UIView *view, NSString *className) {
    for (UIView *child in view.subviews)
        if (isExactClass(child, className)) return child;
    return nil;
}

static void *kLGStockHiddenKey = &kLGStockHiddenKey;
static void LGSetStockViewHidden(UIView *view, BOOL hidden) {
    if (!view) return;
    NSNumber *original = objc_getAssociatedObject(view, kLGStockHiddenKey);
    if (hidden && !original) objc_setAssociatedObject(view, kLGStockHiddenKey, @(view.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    view.hidden = hidden || original.boolValue;
}

static void *kLGDatePickerContentKey = &kLGDatePickerContentKey;

static UIColor *LGDatePickerFadeColor(UIView *view) {
    UIResponder *owner = view.nextResponder;
    while (owner && ![owner isKindOfClass:UIViewController.class]) owner = owner.nextResponder;
    UIViewController *controller = (UIViewController *)owner;
    UINavigationBar *bar = controller.navigationController.navigationBar;
    UIView *edge = bar.window ? bar : view;
    UIColor *color = LGContentBackgroundColor(controller, [edge convertRect:edge.bounds toView:nil]);
    return [color resolvedColorWithTraitCollection:(view.window ?: view).traitCollection];
}

@interface LGDatePickerContentView : UIView
@property (nonatomic, strong) LGBlurView *blur;
@property (nonatomic, strong) CAGradientLayer *tint;
@property (nonatomic, strong) NSArray<NSDictionary *> *controls;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *originalConstraints;
@property (nonatomic, assign) CGFloat originalWidth;
@property (nonatomic, assign) BOOL originalClipsToBounds;
@end

@implementation LGDatePickerContentView
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    CGRect band = CGRectZero;
    for (NSDictionary *state in self.controls) {
        UIView *control = state[@"view"];
        CGRect frame = [state[@"frame"] CGRectValue];
        if ([control isKindOfClass:UILabel.class]) {
            frame.size.width = MIN(MAX(0.0, width - 132.0), control.intrinsicContentSize.width);
            frame.origin.x = (width - frame.size.width) * 0.5;
            band = CGRectMake(0, CGRectGetMinY(frame) - 40, width, CGRectGetHeight(frame) + 80);
        } else if (CGRectGetMidX(frame) > self.originalWidth * 0.5) {
            frame.origin.x += width - self.originalWidth;
        }
        control.frame = frame;
    }
    self.blur.frame = band;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.blur.layer.mask.frame = self.blur.bounds;
    self.tint.frame = band;
    [CATransaction commit];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) [self updateFade];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previous])
        [self updateFade];
}

- (void)updateFade {
    UIColor *color = LGDatePickerFadeColor(self);
    NSMutableArray *colors = [NSMutableArray arrayWithCapacity:21];
    NSMutableArray *maskColors = [NSMutableArray arrayWithCapacity:21];
    for (NSUInteger index = 0; index < 21; index++) {
        CGFloat position = index / 20.0;
        CGFloat fade = MIN(1.0, MIN(position, 1.0 - position) / 0.40);
        fade = fade * fade * (3.0 - 2.0 * fade);
        [maskColors addObject:(id)[UIColor.blackColor colorWithAlphaComponent:fade].CGColor];
        [colors addObject:(id)[color colorWithAlphaComponent:kLGNavigationTopFadeDeepAlpha * fade].CGColor];
    }
    ((CAGradientLayer *)self.blur.layer.mask).colors = maskColors;
    self.tint.colors = colors;
}
@end

static LGDatePickerContentView *LGMakeDatePickerContent(UIView *bar) {
    NSMutableArray *controls = [NSMutableArray array];
    NSMutableArray *constraints = [NSMutableArray array];
    for (UIView *control in bar.subviews) {
        if (![control isKindOfClass:UILabel.class] && ![control isKindOfClass:UIButton.class]) continue;
        if (CGRectIsEmpty(control.bounds)) return nil;
        [controls addObject:@{@"view": control, @"frame": [NSValue valueWithCGRect:control.frame],
                              @"translates": @(control.translatesAutoresizingMaskIntoConstraints)}];
        for (NSLayoutConstraint *constraint in bar.constraints)
            if ((constraint.firstItem == control || constraint.secondItem == control) &&
                ![constraints containsObject:constraint]) [constraints addObject:constraint];
    }
    if (!controls.count) return nil;
    LGDatePickerContentView *content = [[LGDatePickerContentView alloc] initWithFrame:bar.bounds];
    content.controls = controls;
    content.originalConstraints = constraints;
    content.originalWidth = CGRectGetWidth(bar.bounds);
    content.originalClipsToBounds = bar.clipsToBounds;
    content.blur = [[LGBlurView alloc] initWithFrame:CGRectZero blurRadius:5.0];
    content.blur.layer.mask = [CAGradientLayer layer];
    [content addSubview:content.blur];
    content.tint = [CAGradientLayer layer];
    [content.layer addSublayer:content.tint];
    bar.clipsToBounds = NO;
    [NSLayoutConstraint deactivateConstraints:constraints];
    for (NSDictionary *state in controls) {
        UIView *control = state[@"view"];
        [content addSubview:control];
        control.translatesAutoresizingMaskIntoConstraints = YES;
        control.frame = [state[@"frame"] CGRectValue];
    }
    return content;
}

static void LGUpdateDatePickerBar(UIView *bar) {
    if (!isExactClass(bar, @"STDatePickerBar")) return;
    LGDatePickerContentView *content = objc_getAssociatedObject(bar, kLGDatePickerContentKey);
    if (gLGSettingsControlsEnabled) {
        if (!bar.superview) return;
        if (!content) {
            content = LGMakeDatePickerContent(bar);
            if (!content) return;
            objc_setAssociatedObject(bar, kLGDatePickerContentKey, content, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        // screen time animates these when week/day scrolls away
        if (!content.superview) [bar addSubview:content];
        content.frame = bar.bounds;
        [content setNeedsLayout];
    } else {
        for (NSDictionary *state in content.controls) {
            UIView *control = state[@"view"];
            [bar addSubview:control];
            control.translatesAutoresizingMaskIntoConstraints = [state[@"translates"] boolValue];
            control.frame = [state[@"frame"] CGRectValue];
        }
        if (content) {
            [NSLayoutConstraint activateConstraints:content.originalConstraints];
            bar.clipsToBounds = content.originalClipsToBounds;
            [content removeFromSuperview];
            objc_setAssociatedObject(bar, kLGDatePickerContentKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
        [bar setNeedsDisplay];
    }
    UIView *effectView = nil, *separator = nil;
    for (UIView *subview in bar.subviews)
        if ([subview isKindOfClass:UIVisualEffectView.class]) effectView = subview;
        else if ([subview isKindOfClass:UIImageView.class] && CGRectGetHeight(subview.bounds) <= 1.0) separator = subview;
    LGSetStockViewHidden(effectView, gLGSettingsControlsEnabled);
    LGSetStockViewHidden(separator, gLGSettingsControlsEnabled);
}

static void LGRefreshGlobalControlEnablement(void) {
    gLGSettingsControlsEnabled = lgHostEnabled(@"SettingsControls");
    LGRefreshSettingsSearchFooters();
}

#include "SearchFooter.x"

#include "Navigation.x"

#include "Sidebar.x"

static void LGRefreshSidebarTitle(UINavigationBar *bar) {
    LGUpdateSidebarTitle(bar, gLGSettingsControlsEnabled && [objc_getAssociatedObject(bar, kLGSidebarContentHostKey) anyObject]);
}

static void LGAfterNavigationTransition(UINavigationController *navigation, dispatch_block_t finish) {
    BOOL registered = [navigation.transitionCoordinator animateAlongsideTransition:nil
        completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> context) { finish(); }];
    if (!registered) finish();
}

static void LGRunSettingsTransition(UINavigationController *navigation, BOOL animated, BOOL popping, dispatch_block_t change) {
    UINavigationBar *bar = navigation.navigationBar;
    NSMutableDictionary *back = LGBeginSettingsBackTransition(bar, animated, popping);
    LGSettingsWideTransition *wide = LGBeginSettingsWideTransition(navigation, animated);
    change();
    if (wide) LGAfterNavigationTransition(navigation, ^{ [wide restore]; });
    if (back) LGAfterNavigationTransition(navigation, ^{ LGFinishSettingsBackTransition(bar, back); });
}

static CGSize LGSettingsCellSize(UIView *cell, CGSize size) {
    if (gLGSettingsControlsEnabled && size.height >= 44.0 && size.height <= 55.0 && LGSettingsShouldModifyCell(cell))
        size.height = kLGSettingsCellHeight;
    return size;
}

static LGSettingsSearchFooter *LGSearchFooterFor(UIViewController *owner) {
    return objc_getAssociatedObject(owner, kLGSettingsSearchFooterKey);
}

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
    LGSettingsApplyGroupSpacing(self);
    if (gLGSettingsControlsEnabled && LGViewIsInsideSidebar((UIView *)self))
        for (UITableViewCell *cell in self.visibleCells) LGClearSidebarCellBackground(cell);
    LGUpdateSidebarFadeForScroll((UIScrollView *)self);
}
- (void)setContentOffset:(CGPoint)offset {
    %orig(offset);
    LGUpdateSidebarFadeForScroll((UIScrollView *)self);
}
%end

%hook UITableViewCell
- (void)setSelectedBackgroundView:(UIView *)view {
    if (gLGSettingsControlsEnabled && LGViewIsInsideSidebar(self) &&
        ![view isKindOfClass:LGSidebarPillView.class]) view = LGMakeSidebarPill(self);
    %orig(view);
}
- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    %orig;
    if (!gLGSettingsControlsEnabled || !LGViewIsInsideSidebar(self)) return;
    if (selected) {
        UITableView *table = LGAncestorOfClass(self, UITableView.class);
        NSIndexPath *indexPath = [table indexPathForCell:self];
        if (indexPath) objc_setAssociatedObject(table, kLGSidebarSelectedRowKey, indexPath, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        for (UITableViewCell *cell in table.visibleCells) LGClearSidebarCellBackground(cell);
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
    LGRefreshSidebarTitle(self);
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
    LGUpdateSettingsBackButton(LGAncestorOfClass((UIView *)self, UINavigationBar.class));
}
- (void)didMoveToWindow {
    %orig;
    LGUpdateSettingsBackButton(LGAncestorOfClass((UIView *)self, UINavigationBar.class));
}
- (void)didAddSubview:(UIView *)view {
    %orig(view);
    LGUpdateSettingsBackButton(LGAncestorOfClass((UIView *)self, UINavigationBar.class));
}
%end

%hook UIView
- (void)setFrame:(CGRect)frame {
    %orig(frame);
    LGUpdateDatePickerBar((UIView *)self);
}
- (void)didMoveToSuperview {
    %orig;
    LGUpdateDatePickerBar((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    LGUpdateDatePickerBar((UIView *)self);
}
%end

%hook UINavigationController
- (void)pushViewController:(UIViewController *)controller animated:(BOOL)animated {
    LGRunSettingsTransition(self, animated, NO, ^{ %orig(controller, animated); });
}
- (UIViewController *)popViewControllerAnimated:(BOOL)animated {
    __block UIViewController *result;
    LGRunSettingsTransition(self, animated, YES, ^{ result = %orig(animated); });
    return result;
}
- (NSArray *)popToViewController:(UIViewController *)controller animated:(BOOL)animated {
    __block NSArray *result;
    LGRunSettingsTransition(self, animated, YES, ^{ result = %orig(controller, animated); });
    return result;
}
- (NSArray *)popToRootViewControllerAnimated:(BOOL)animated {
    __block NSArray *result;
    LGRunSettingsTransition(self, animated, YES, ^{ result = %orig(animated); });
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
    return LGSettingsCellSize((UIView *)self, %orig);
}
- (CGSize)systemLayoutSizeFittingSize:(CGSize)target
       withHorizontalFittingPriority:(UILayoutPriority)horizontal
             verticalFittingPriority:(UILayoutPriority)vertical {
    return LGSettingsCellSize((UIView *)self, %orig);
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
- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    if (!LGSettingsClaimsGroupSpacing(table)) return %orig;
    return LGSettingsSectionIsEmpty(table, section) ? 0.0 : table.sectionHeaderHeight;
}
- (CGFloat)tableView:(UITableView *)table heightForFooterInSection:(NSInteger)section {
    if (!LGSettingsClaimsGroupSpacing(table)) return %orig;
    return LGSettingsSectionIsEmpty(table, section) ? 0.0 : table.sectionFooterHeight;
}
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
    LGSettingsSearchFooter *footer = LGSearchFooterFor(self);
    if (!footer.controller.active || self.navigationController.topViewController != self) [footer hide];
}
- (void)willPresentSearchController:(UISearchController *)controller {
    %orig(controller);
    [LGSearchFooterFor(self) queueUpdate];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)controller {
    %orig(controller);
    [LGSearchFooterFor(self) queueUpdate];
}
- (void)didDismissSearchController:(UISearchController *)controller {
    %orig(controller);
    LGSettingsSearchFooter *footer = LGSearchFooterFor(self);
    [footer finishSearch];
    if (footer) self.navigationItem.searchController = nil;
    LGUpdateSettingsSearchFooter((UIViewController *)self);
}
%end

@interface PSKeyboardNavigationSearchBar : UISearchBar
@end

static void *kLGIPadSearchStyleKey = &kLGIPadSearchStyleKey;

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
    LGBlurView *blur = state[@"blur"];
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
        [search setImage:state[@"searchIcon"] == NSNull.null ? nil : state[@"searchIcon"]
            forSearchBarIcon:UISearchBarIconSearch state:UIControlStateNormal];
        if (field.rightView == state[@"mic"]) {
            field.rightView = state[@"rightView"] == NSNull.null ? nil : state[@"rightView"];
            field.rightViewMode = [state[@"rightMode"] integerValue];
        }
        for (UIView *background in (NSMapTable *)state[@"backgrounds"])
            background.hidden = [[state[@"backgrounds"] objectForKey:background] boolValue];
        [blur removeFromSuperview];
        objc_setAssociatedObject(field, kLGIPadSearchStyleKey, nil, OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    if (CGRectGetHeight(field.bounds) <= 0.0) return;
    if (!state) {
        state = [@{@"radius": @(field.layer.cornerRadius), @"clips": @(field.clipsToBounds),
                   @"textOffset": [NSValue valueWithUIOffset:search.searchTextPositionAdjustment],
                   @"searchIcon": [search imageForSearchBarIcon:UISearchBarIconSearch state:UIControlStateNormal] ?: NSNull.null,
                   @"iconOffset": [NSValue valueWithUIOffset:[search positionAdjustmentForSearchBarIcon:UISearchBarIconSearch]],
                   @"rightView": field.rightView ?: NSNull.null, @"rightMode": @(field.rightViewMode),
                   @"backgrounds": [NSMapTable weakToStrongObjectsMapTable]} mutableCopy];
        objc_setAssociatedObject(field, kLGIPadSearchStyleKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [search setImage:LGSettingsSearchIcon(@"magnifyingglass", 16.0)
            forSearchBarIcon:UISearchBarIconSearch state:UIControlStateNormal];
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
        UIImageView *icon = [[UIImageView alloc] initWithImage:LGSettingsSearchIcon(@"mic", 16.0)];
        icon.frame = CGRectMake(12.0, 0.0, 20.0, 24.0);
        icon.contentMode = UIViewContentModeCenter;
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
        if (!isExactClass(background, @"_UISearchBarSearchFieldBackgroundView")) continue;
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
        state[@"blur"] = blur;
    }
    blur.frame = field.bounds;
    blur.cornerRadius = field.layer.cornerRadius;
    [field sendSubviewToBack:blur];
}

@interface UISearchBarTextField : UITextField
@end

static void LGStyleIPadSearchField(UITextField *field) {
    UISearchBar *search = LGAncestorOfClass(field, UISearchBar.class);
    if ([search isKindOfClass:NSClassFromString(@"PSKeyboardNavigationSearchBar")]) LGStyleIPadSearchBar(search);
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

static void LGRefreshSettingsChromeInView(UIView *view) {
    LGUpdateDatePickerBar(view);
    if (LGViewIsColumnContainer(view)) LGUpdateSettingsSidebar(view);
    if ([view isKindOfClass:UINavigationBar.class]) {
        LGUpdateSettingsBackButton((UINavigationBar *)view);
        LGRefreshSidebarTitle((UINavigationBar *)view);
    }
    if ([view isKindOfClass:NSClassFromString(@"PSKeyboardNavigationSearchBar")])
        LGStyleIPadSearchBar((UISearchBar *)view);
    for (UIView *subview in view.subviews) LGRefreshSettingsChromeInView(subview);
}

%ctor {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.Preferences"]) return;
    LGRefreshGlobalControlEnablement();
    %init;
    lgObservePreferenceReload(^{
        LGRefreshGlobalControlEnablement();
        for (UIWindow *window in UIApplication.sharedApplication.windows)
            LGRefreshSettingsChromeInView(window);
    });
}
