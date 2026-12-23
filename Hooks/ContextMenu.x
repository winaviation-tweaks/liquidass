#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"
#import <objc/runtime.h>

static const CGFloat   kCtxRowHeight     = 42.0;
static const CGFloat   kCtxRowVerticalPadding = 19.0;
static const CGFloat   kCtxSelectionInset = 10.0;
static const CGFloat   kCtxSelectorLeadingInset = 40.0;
static const CGFloat   kCtxSelectorRowPadding = 18.0;
static const CGFloat   kCtxCornerRadius = 32.0;
static void *kCtxMenuKey = &kCtxMenuKey;                 // list -> LGCtxMenu
static void *kCtxOriginalsKey = &kCtxOriginalsKey;       // view -> {property: stock value}
static void *kCtxCellPillKey = &kCtxCellPillKey;         // collection view or submenu header -> its highlight
static void *kCtxStandInTitleKey = &kCtxStandInTitleKey; // view whose stock labels are drawn by our own label
static void *kCtxSubmenuDividerKey = &kCtxSubmenuDividerKey;
static void *kCtxOriginalSectionProviderKey = &kCtxOriginalSectionProviderKey;
static void *kCtxOriginalCellContentConstraintsKey = &kCtxOriginalCellContentConstraintsKey;
static void *kCtxLastRequestedCellHeightKey = &kCtxLastRequestedCellHeightKey;
static void *kCtxSubmenuCellKey = &kCtxSubmenuCellKey;
static void *kCtxWebSelectorCellKey = &kCtxWebSelectorCellKey;

typedef NSCollectionLayoutSection * (^LGContextMenuSectionProvider)(NSInteger, id<NSCollectionLayoutEnvironment>);

@interface UICollectionViewCompositionalLayout (LGContextMenuSectionProvider)
- (LGContextMenuSectionProvider)layoutSectionProvider;
- (void)setLayoutSectionProvider:(LGContextMenuSectionProvider)provider;
@end

@interface _UIContextMenuListView : UIView
@property (nonatomic, readonly) UICollectionView *collectionView;
- (UICollectionViewCell *)cellForElement:(UIMenuElement *)element;
- (UIMenuElement *)elementAtIndexPath:(NSIndexPath *)indexPath;
@end

@interface _UIContextMenuNode : NSObject
@property (nonatomic, readonly) _UIContextMenuListView *listView;
@property (nonatomic, readonly) UIMenu *menu;
@end

@interface _UIContextMenuView : UIView
@property (nonatomic, readonly) UIPresentationController *delegate;
@property (nonatomic, readonly) _UIContextMenuListView *currentListView;
- (CGRect)_rectOfNodeParentElement:(_UIContextMenuNode *)node;
@end

@interface _UIContextMenuStackedHierarchyLayout : NSObject
@property (nonatomic, readonly) _UIContextMenuView *menuView;
@end

@interface _UIContextMenuSubmenuTitleView : UICollectionReusableView
@property (nonatomic, readonly) BOOL highlighted;
@property (nonatomic, readonly) UIView *highlightedBgView;
@end

@interface _UIContextMenuCellContentView : UIView
@property (nonatomic, readonly) id layout;
@property (nonatomic, readonly) UIImageView *iconImageView;
@property (nonatomic, readonly) UIImageView *decorationImageView;
@property (nonatomic, readonly) UIStackView *labelStackView;
@end

static BOOL ctxIsCompactLayout(Class layoutClass) {
    return layoutClass && (layoutClass == NSClassFromString(@"_UIContextMenuSmallCellLayout") ||
                           layoutClass == NSClassFromString(@"_UIContextMenuMediumCellLayout"));
}

static BOOL ctxUsesCompactLayout(UIView *contentView) {
    if (![contentView respondsToSelector:@selector(layout)]) return NO;
    id layout = [(_UIContextMenuCellContentView *)contentView layout];
    return layout && ctxIsCompactLayout([layout class]);
}

@interface LGCtxMenu : NSObject
@property (nonatomic, strong) LGLiveBackdropView *glass;
@property (nonatomic, strong) LGVibranceGlowView *glow;
@property (nonatomic, strong) UIView *highlight;         // submenu row tint while opening/closing
@property (nonatomic, strong) UIView *fill;
@property (nonatomic) CGFloat collapsedHeight;           // > 0 while the submenu is still row sized
@property (nonatomic) BOOL webSelector;
@property (nonatomic, strong) NSObject *handoff;         // running close animation
@property (nonatomic, weak) UIView *hiddenRowContent;
@property (nonatomic) BOOL rowContentWasHidden;
@property (nonatomic) BOOL probed, probePending;
@end
@implementation LGCtxMenu
- (void)restoreRow {
    self.hiddenRowContent.hidden = self.rowContentWasHidden;
    self.hiddenRowContent = nil;
}
- (void)cancelHandoff {
    [self restoreRow];
    self.handoff = nil;
    [self.glass.layer removeAnimationForKey:@"lg.menu.collapseOpacity"];
    [self.highlight removeFromSuperview];
    [self.fill removeFromSuperview];
    self.highlight = self.fill = nil;
}
@end

static LGCtxMenu *ctxMenu(UIView *list) {
    LGCtxMenu *menu = objc_getAssociatedObject(list, kCtxMenuKey);
    if (!menu && list) {
        menu = [LGCtxMenu new];
        objc_setAssociatedObject(list, kCtxMenuKey, menu, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return menu;
}

// only saves the first time
static void ctxRemember(UIView *view, NSString *key) {
    if (!view) return;
    NSMutableDictionary *originals = objc_getAssociatedObject(view, kCtxOriginalsKey);
    if (!originals) {
        originals = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(view, kCtxOriginalsKey, originals, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!originals[key]) originals[key] = [view valueForKey:key] ?: NSNull.null;
}

static id ctxOriginal(UIView *view, NSString *key) {
    return ((NSDictionary *)objc_getAssociatedObject(view, kCtxOriginalsKey))[key];
}

static void ctxRememberVisibility(UIView *view) {
    if (ctxOriginal(view, @"alpha")) return;
    ctxRemember(view, @"alpha");
    ctxRemember(view, @"hidden");
}

static void ctxRestoreOriginals(UIView *view) {
    NSDictionary *originals = objc_getAssociatedObject(view, kCtxOriginalsKey);
    [originals enumerateKeysAndObjectsUsingBlock:^(NSString *key, id value, __unused BOOL *stop) {
        [view setValue:value == NSNull.null ? nil : value forKey:key];
    }];
    objc_setAssociatedObject(view, kCtxOriginalsKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static void ctxFadeOut(UIView *view) {
    if (view.alpha == 0.0) return;
    ctxRememberVisibility(view);
    view.alpha = 0.0;
}

static UIView *ctxFirstOfClass(UIView *root, Class cls) {
    return LGFindDescendant(root, ^BOOL(UIView *view) { return [view isKindOfClass:cls]; });
}

static NSString *ctxListClassName(void) {
    if (LGOSMajorVersion() == 13 &&
        !NSClassFromString(@"_UIContextMenuListView"))
        return @"_UIContextMenuActionsListView";
    return @"_UIContextMenuListView";
}

static UIView *ctxEnclosingList(UIView *view) {
    while (view && !isExactClass(view, ctxListClassName())) view = view.superview;
    return view;
}

static BOOL ctxIsWebSelector(UIView *view) {
    UIView *list = ctxEnclosingList(view);
    LGCtxMenu *state = objc_getAssociatedObject(list, kCtxMenuKey);
    if (state.webSelector) return YES;

    UIView *menu = list.superview;
    while (menu && !isExactClass(menu, @"_UIContextMenuView")) menu = menu.superview;
    if (![menu respondsToSelector:@selector(delegate)]) return NO;
    UIPresentationController *presentation = [(_UIContextMenuView *)menu delegate];
    if (![presentation isKindOfClass:UIPresentationController.class]) return NO;
    id interaction = presentation.delegate;
    if (![interaction isKindOfClass:UIContextMenuInteraction.class]) return NO;

    Class pickerClass = NSClassFromString(@"WKSelectPicker");
    if (!pickerClass || ![((UIContextMenuInteraction *)interaction).delegate isKindOfClass:pickerClass]) return NO;
    ctxMenu(list).webSelector = YES;
    return YES;
}

static BOOL ctxIsWebSelectorCell(UIView *cell) {
    return [objc_getAssociatedObject(cell, kCtxWebSelectorCellKey) boolValue] || ctxIsWebSelector(cell);
}

static CGFloat ctxCollapsedSubmenuHeight(UIView *view) {
    return ((LGCtxMenu *)objc_getAssociatedObject(ctxEnclosingList(view), kCtxMenuKey)).collapsedHeight;
}

static void ctxUpdateSubmenuHeaderHighlight(UIView *header, BOOL animated);

static void ctxAllowMultilineLabels(UIView *view) {
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        UIStackView *stack = [label.superview isKindOfClass:[UIStackView class]] ? (UIStackView *)label.superview : nil;
        NSUInteger arrangedIndex = [stack.arrangedSubviews indexOfObjectIdenticalTo:label];
        if (stack.axis == UILayoutConstraintAxisVertical && arrangedIndex != NSNotFound && arrangedIndex > 0) {
            ctxRemember(label, @"font");
            label.font = [label.font fontWithSize:13.0];
        }
        ctxRemember(label, @"numberOfLines");
        ctxRemember(label, @"lineBreakMode");
        if (label.hidden && label.text.length) {
            ctxRememberVisibility(label);
            label.hidden = NO;
        }
        label.numberOfLines = 0;
        label.lineBreakMode = NSLineBreakByWordWrapping;
    }
    for (UIView *subview in view.subviews) ctxAllowMultilineLabels(subview);
}

static void ctxSetMultilineLabelWidth(UIView *view, CGFloat width) {
    if ([view isKindOfClass:[UIStackView class]] && ((UIStackView *)view).isLayoutMarginsRelativeArrangement)
        width -= view.layoutMargins.left + view.layoutMargins.right;
    if ([view isKindOfClass:[UILabel class]]) {
        ctxRemember(view, @"preferredMaxLayoutWidth");
        ((UILabel *)view).preferredMaxLayoutWidth = width;
    }
    for (UIView *subview in view.subviews) ctxSetMultilineLabelWidth(subview, width);
}

static CGFloat ctxMenuTextHeight(UIView *textView, CGFloat width) {
    if ([textView isKindOfClass:[UILabel class]])
        return [textView sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height;
    return [textView systemLayoutSizeFittingSize:CGSizeMake(width, 0.0)
                   withHorizontalFittingPriority:UILayoutPriorityRequired
                         verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height;
}

// the label, or the stack holding them
static UIView *ctxRowText(UIView *contentView) {
    return LGFindDescendant(contentView, ^BOOL(UIView *view) {
        if ([view isKindOfClass:[UIStackView class]])
            for (UIView *subview in view.subviews)
                if ([subview isKindOfClass:[UILabel class]]) return YES;
        return [view isKindOfClass:[UILabel class]];
    });
}

static UIImageView *ctxMenuRowIcon(UIView *contentView) {
    if ([contentView respondsToSelector:@selector(iconImageView)]) {
        UIImageView *iconView = [(_UIContextMenuCellContentView *)contentView iconImageView];
        return iconView.image && !iconView.hidden ? iconView : nil;
    }
    return (UIImageView *)LGFindDescendant(contentView, ^BOOL(UIView *view) {
        return [view isKindOfClass:[UIImageView class]] && ((UIImageView *)view).image &&
               view.bounds.size.width > 8.0 && view.bounds.size.height > 8.0;
    });
}

// returns the row height, 0 if the text doesnt fit
static CGFloat ctxMeasureRow(UIView *cell, UIView *contentView, UIView *textView, CGFloat width, CGRect *textFrame) {
    BOOL submenu = [objc_getAssociatedObject(cell, kCtxSubmenuCellKey) boolValue];
    BOOL selector = ctxIsWebSelectorCell(cell);
    CGFloat leading = selector ? kCtxSelectorLeadingInset : ctxMenuRowIcon(contentView) || submenu ? 60.0 : 28.0;
    CGFloat trailing = submenu ? 48.0 : 28.0;
    CGFloat textWidth = width - leading - trailing;
    if (textWidth < 20.0) return 0.0;
    ctxAllowMultilineLabels(textView);
    ctxSetMultilineLabelWidth(textView, textWidth);
    CGFloat textHeight = ctxMenuTextHeight((selector ? ctxFirstOfClass(textView, UILabel.class) : nil) ?: textView, textWidth);
    *textFrame = CGRectMake(LGViewIsRTL(contentView) ? trailing : leading, 0.0, textWidth, textHeight);
    return MAX(kCtxRowHeight, ceil(textHeight + (selector ? kCtxSelectorRowPadding : kCtxRowVerticalPadding)));
}

static BOOL isInsideContextMenu(UIView *v) {
    return hasAncestorOfClassName(v, @"_UIContextMenuContainerView") ||
           hasAncestorOfClassName(v, ctxListClassName());
}

static BOOL shouldHideContextMenuSeparatorView(UIView *view) {
    if ([view isKindOfClass:[LGLiveBackdropView class]] || [view isKindOfClass:[UIVisualEffectView class]]) return NO;
    if ([NSStringFromClass(view.class) containsString:@"Separator"]) return YES;
    if (isExactClass(view, @"UICollectionReusableView")) return YES;
    if (isExactClass(view, @"_UICutoutShadowView") && isExactClass(view.superview, ctxListClassName())) return YES;
    CGSize s = view.bounds.size;
    BOOL thinH = s.height > 0.0 && s.height <= 2.0 && s.width  >= 24.0;
    BOOL thinV = s.width  > 0.0 && s.width  <= 2.0 && s.height >= 24.0;
    return (thinH || thinV) && (view.backgroundColor || view.layer.backgroundColor);
}

static BOOL ctxIsExpandedSubmenuTitle(UIView *view) {
    if (@available(iOS 16.0, *))
        return isExactClass(view, @"_UIContextMenuSubmenuTitleView");
    return NO;
}

static void hideContextMenuSeparators(UIView *root) {
    for (UIView *sub in root.subviews) {
        CGFloat height = CGRectGetHeight(sub.bounds);
        if (isExactClass(sub, @"UICollectionReusableView") && [root isKindOfClass:UICollectionView.class] && height > 0.0 && height <= 1.0) {
            NSNumber *alpha = ctxOriginal(sub, @"alpha");
            if (alpha) {
                sub.alpha = alpha.doubleValue;
                sub.hidden = [ctxOriginal(sub, @"hidden") boolValue];
            }
            ctxRemember(sub, @"backgroundColor");
            sub.backgroundColor = [UIColor.separatorColor colorWithAlphaComponent:0.35];
            continue;
        }
        if (shouldHideContextMenuSeparatorView(sub)) {
            ctxRememberVisibility(sub);
            sub.hidden = YES;
            sub.alpha  = 0.0;
        }
        hideContextMenuSeparators(sub);
    }
}

static void setBackdropHiddenInEffectView(UIView *effectView) {
    if ([ctxListClassName() isEqualToString:@"_UIContextMenuActionsListView"] &&
        [effectView isKindOfClass:UIVisualEffectView.class]) {
        UIView *content = ((UIVisualEffectView *)effectView).contentView;
        for (UIView *sub in effectView.subviews)
            if (sub != content && ![sub isKindOfClass:LGLiveBackdropView.class]) ctxFadeOut(sub);
        if (isExactClass(effectView.superview, @"_UIContextMenuContainerView") &&
            effectView.backgroundColor && CGColorGetAlpha(effectView.backgroundColor.CGColor) > 0.0) {
            ctxRemember(effectView, @"backgroundColor");
            effectView.backgroundColor = UIColor.clearColor;
        }
        UIView *knockout = effectView.superview;
        if (isExactClass(knockout, @"_UIDimmingKnockoutBackdropView"))
            for (UIView *sub in knockout.subviews)
                if (sub != effectView && ![sub isKindOfClass:LGLiveBackdropView.class]) ctxFadeOut(sub);
        return;
    }
    BOOL (^isBackdrop)(UIView *) = ^BOOL(UIView *view) {
        return ![view isKindOfClass:LGLiveBackdropView.class] && [NSStringFromClass(view.class) containsString:@"Backdrop"];
    };
    for (UIView *sub in effectView.subviews) {
        if ([sub isKindOfClass:LGLiveBackdropView.class]) continue;
        if (isBackdrop(sub)) { ctxFadeOut(sub); return; }
        for (UIView *inner in sub.subviews)
            if (isBackdrop(inner)) { ctxFadeOut(inner); return; }
    }
}

static void ctxLayoutContextMenuGlass(UIView *list) {
    LGCtxMenu *menu = ctxMenu(list);
    BOOL collapsed = menu.collapsedHeight > 0.0;
    CGFloat inset = collapsed ? MIN(kCtxSelectionInset, CGRectGetWidth(list.bounds) * 0.25) : 0.0;
    void (^place)(UIView *) = ^(UIView *view) {
        view.frame = CGRectInset(list.bounds, inset, 0.0);
        view.layer.cornerRadius = collapsed ? kCtxRowHeight * 0.5 : kCtxCornerRadius;
    };
    place(menu.glass);
    place(menu.highlight);
    place(menu.fill);
}

static void injectGlassIntoContextEffectView(UIVisualEffectView *fx, int attempt) {
    if (!lgHostEnabled(@"ContextMenu")) return;
    if (isExactClass(fx.superview, @"_UIContextMenuHeaderView")) return;
    UIView *container = ctxEnclosingList(fx);
    if (!container) return;
    // springboard sometimes gives us zero-ish bounds for a bit
    if (CGRectGetWidth(container.bounds) < 10.0 || CGRectGetHeight(container.bounds) < 10.0) {
        if (attempt >= 10) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (fx.window) injectGlassIntoContextEffectView(fx, attempt + 1);
        });
        return;
    }

    LGCtxMenu *menu = ctxMenu(container);
    BOOL created = !menu.glass;
    if (created) {
        menu.glass = LGCreateRegisteredGlass(container.bounds, nil, @"ContextMenu");
        if (!menu.glass) return;
        menu.glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    LGLiveBackdropView *glass = menu.glass;
    if (glass.superview != container) [container insertSubview:glass atIndex:0];
    ctxLayoutContextMenuGlass(container);
    if (ctxIsWebSelector(container) && !LGGlassPreferenceValue(@"ContextMenu.Blur"))
        glass.lgNativeBlurRadiusOverride = @22.0;
    glass.layer.cornerCurve    = kCACornerCurveContinuous;
    glass.layer.masksToBounds  = YES;
    if (created) [glass applyFilters];
}

static void removeGlassFromContextListView(UIView *listView) {
    LGCtxMenu *menu = objc_getAssociatedObject(listView, kCtxMenuKey);
    [menu cancelHandoff];
    [menu.glass removeFromSuperview];
    menu.glass = nil;
    menu.collapsedHeight = 0.0;
    menu.webSelector = NO;
}

// our own copy of a hidden stock label
static UILabel *ctxStandInTitle(UIView *owner, UIView *contentView) {
    UILabel *title = objc_getAssociatedObject(owner, kCtxStandInTitleKey);
    if (!title) {
        title = [UILabel new];
        title.isAccessibilityElement = NO;
        [contentView addSubview:title];
        objc_setAssociatedObject(owner, kCtxStandInTitleKey, title, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return title;
}

static void ctxRemoveStandInTitle(UIView *owner) {
    [objc_getAssociatedObject(owner, kCtxStandInTitleKey) removeFromSuperview];
    objc_setAssociatedObject(owner, kCtxStandInTitleKey, nil, OBJC_ASSOCIATION_ASSIGN);
}

static CGFloat relayoutContextMenuCellContent(UIView *contentView) {
    CGFloat width = CGRectGetWidth(contentView.bounds);
    CGFloat height = CGRectGetHeight(contentView.bounds);
    if (ctxUsesCompactLayout(contentView) || width < 40.0 || height < 20.0) return height;

    UIView *cell = contentView.superview;
    UIImageView *iconView = ctxMenuRowIcon(contentView);
    UIView *textView = ctxRowText(contentView);
    if (!textView || textView == iconView) return height;

    if (!objc_getAssociatedObject(contentView, kCtxOriginalCellContentConstraintsKey)) {
        NSMutableArray *displaced = [NSMutableArray array];
        for (NSLayoutConstraint *constraint in contentView.constraints) {
            id first = constraint.firstItem, second = constraint.secondItem;
            if (first == textView || second == textView || (iconView && (first == iconView || second == iconView))) {
                [displaced addObject:constraint];
                constraint.active = NO;
            }
        }
        objc_setAssociatedObject(contentView, kCtxOriginalCellContentConstraintsKey, displaced.copy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    BOOL rtl = LGViewIsRTL(contentView);
    BOOL selector = ctxIsWebSelectorCell(cell);
    UIImageView *decoration = [contentView respondsToSelector:@selector(decorationImageView)]
        ? [(_UIContextMenuCellContentView *)contentView decorationImageView] : nil;
    if (selector && [contentView respondsToSelector:@selector(decorationImageView)]) {
        if (decoration.image) { // the checkmark
            ctxRemember(decoration, @"frame");
            decoration.frame = CGRectMake(rtl ? width - 27.0 : 13.5, (height - 12.5) * 0.5, 13.5, 12.5);
        }
    } else if (iconView) {
        CGSize size = iconView.image.size;
        CGFloat scale = MIN(1.0, 20.0 / MAX(size.width, size.height));
        size = CGSizeMake(size.width * scale, size.height * scale);
        ctxRemember(iconView, @"frame");
        ctxRemember(iconView, @"contentMode");
        iconView.contentMode = UIViewContentModeScaleAspectFit;
        iconView.frame = CGRectMake((rtl ? width - 36.0 : 36.0) - size.width * 0.5, (height - size.height) * 0.5, size.width, size.height);
    }
    if (decoration.image && [objc_getAssociatedObject(cell, kCtxSubmenuCellKey) boolValue]) { // the chevron
        ctxRemember(decoration, @"frame");
        decoration.center = CGPointMake(rtl ? 31.0 : width - 31.0, height * 0.5);
    }

    CGRect textFrame = CGRectZero;
    CGFloat rowHeight = ctxMeasureRow(cell, contentView, textView, width, &textFrame);
    if (rowHeight == 0.0) return height;
    textFrame.origin.y = (height - textFrame.size.height) * 0.5;
    ctxRemember(textView, @"frame");
    textView.frame = CGRectIntegral(textFrame);
    UILabel *selectorLabel = selector ? (UILabel *)ctxFirstOfClass(textView, UILabel.class) : nil;
    if (selectorLabel.superview == textView) {
        UILabel *title = ctxStandInTitle(contentView, contentView);
        title.numberOfLines = 0;
        if (![title.attributedText isEqualToAttributedString:selectorLabel.attributedText])
            title.attributedText = selectorLabel.attributedText;
        title.font = selectorLabel.font;
        title.textColor = selectorLabel.textColor;
        title.textAlignment = selectorLabel.textAlignment;
        title.lineBreakMode = NSLineBreakByWordWrapping;
        title.isAccessibilityElement = selectorLabel.isAccessibilityElement && !cell.isAccessibilityElement;
        title.accessibilityLabel = selectorLabel.accessibilityLabel;
        title.frame = CGRectIntegral(textFrame);
        ctxFadeOut(textView);
    } else if (objc_getAssociatedObject(contentView, kCtxStandInTitleKey)) {
        ctxRemoveStandInTitle(contentView);
        NSNumber *alpha = ctxOriginal(textView, @"alpha");
        textView.alpha = alpha ? alpha.doubleValue : 1.0;
    }
    [textView setNeedsLayout];
    [textView layoutIfNeeded];
    return rowHeight;
}

static void ctxLayoutMediumIcon(_UIContextMenuCellContentView *contentView) {
    if (!isExactClass(contentView.layout, @"_UIContextMenuMediumCellLayout") ||
        ![contentView respondsToSelector:@selector(labelStackView)] ||
        ![contentView respondsToSelector:@selector(iconImageView)]) return;
    UIImageView *icon = contentView.iconImageView;
    UIStackView *labels = contentView.labelStackView;
    if (!icon.image || icon.hidden || !labels || CGRectIsEmpty(labels.frame)) return;
    CGSize size = icon.image.size;
    if (size.width <= 0.0 || size.height <= 0.0) return;
    CGFloat scale = MIN(1.25, MIN(20.0 / size.width, 22.0 / size.height));
    size = CGSizeMake(size.width * scale, size.height * scale);
    CGFloat centerY = MAX(size.height * 0.5, CGRectGetMinY(labels.frame) - 17.0);
    ctxRemember(icon, @"frame");
    icon.frame = CGRectMake((CGRectGetWidth(contentView.bounds) - size.width) * 0.5,
                            centerY - size.height * 0.5, size.width, size.height);
}

static void ctxLayoutSubmenuTitle(_UIContextMenuCellContentView *contentView) {
    if (![contentView respondsToSelector:@selector(decorationImageView)] ||
        ![contentView respondsToSelector:@selector(labelStackView)]) return;
    UIImageView *chevron = contentView.decorationImageView;
    UIStackView *labels = contentView.labelStackView;
    if (!chevron.image || !labels) return;

    CGFloat width = CGRectGetWidth(contentView.bounds);
    CGFloat collapsedHeight = ctxCollapsedSubmenuHeight(contentView);
    CGFloat centerY = collapsedHeight > 0.0 ? collapsedHeight * 0.5 : CGRectGetMidY(contentView.bounds);
    CGFloat leading = collapsedHeight > 0.0 ? 60.0 : 28.0;
    BOOL rtl = LGViewIsRTL(contentView);
    ctxRemember(chevron, @"frame");
    chevron.center = CGPointMake(rtl ? 31.0 : width - 31.0, centerY);

    ctxRemember(labels, @"frame");
    ctxRemember(labels, @"clipsToBounds");
    ctxRememberVisibility(labels);
    labels.clipsToBounds = YES;
    CGRect frame = labels.frame;
    UIView *visibleTitle = LGFindDescendant(labels, ^BOOL(UIView *view) {
        return [view isKindOfClass:UILabel.class] && !view.hidden && view.alpha > 0.5;
    });
    CGRect titleFrame = visibleTitle ? [visibleTitle convertRect:visibleTitle.bounds toView:contentView] : frame;
    frame.origin.x = rtl ? 48.0 : leading;
    frame.origin.y += centerY - CGRectGetMidY(titleFrame);
    frame.size.width = MAX(0.0, width - leading - 48.0);
    labels.frame = frame;
    NSArray *variants = labels.subviews;
    UILabel *regular = variants.firstObject;
    UILabel *bold = variants.lastObject;
    if (variants.count != 2 || ![regular isKindOfClass:UILabel.class] ||
        ![bold isKindOfClass:UILabel.class] || !regular.text.length ||
        ![regular.text isEqualToString:bold.text]) {
        if (objc_getAssociatedObject(labels, kCtxStandInTitleKey)) {
            ctxRemoveStandInTitle(labels);
            labels.alpha = 1.0;
        }
        return;
    }
    UILabel *title = ctxStandInTitle(labels, contentView);
    UILabel *source = collapsedHeight > 0.0 ? regular : bold;
    title.text = source.text;
    title.font = source.font;
    title.textColor = source.textColor;
    title.textAlignment = source.textAlignment;
    title.numberOfLines = source.numberOfLines;
    title.lineBreakMode = source.lineBreakMode;
    title.frame = CGRectMake(frame.origin.x, centerY - frame.size.height * 0.5, frame.size.width, frame.size.height);
    labels.alpha = 0.0;
}

static UIView *ctxSetCollapsedSubmenuHeight(UIView *list, CGFloat height) {
    if (!list) return nil;
    ctxMenu(list).collapsedHeight = height;
    ctxLayoutContextMenuGlass(list);

    UIView *header = LGFindDescendant(list, ^BOOL(UIView *view) { return ctxIsExpandedSubmenuTitle(view); });
    _UIContextMenuCellContentView *content = (_UIContextMenuCellContentView *)LGFindDescendantNamed(header, @"_UIContextMenuCellContentView");
    if (height == 0.0) content.alpha = 1.0;
    ctxLayoutSubmenuTitle(content);
    ctxUpdateSubmenuHeaderHighlight(header, NO);
    ((CALayer *)objc_getAssociatedObject(header, kCtxSubmenuDividerKey)).opacity = height > 0.0 ? 0.0 : 1.0;
    return content;
}

static CGFloat ctxSubmenuSourceHeight(_UIContextMenuView *menu, _UIContextMenuNode *node) {
    if (![menu respondsToSelector:@selector(_rectOfNodeParentElement:)]) return kCtxRowHeight;
    CGFloat height = CGRectGetHeight([menu _rectOfNodeParentElement:node]);
    return isfinite(height) && height > 0.0 ? height : kCtxRowHeight;
}

static UIColor *ctxSelectionColor(UIView *view) {
    return [UIColor colorWithWhite:LGTraitsAreDark(view.traitCollection) ? 1.0 : 0.0 alpha:0.14];
}

@interface LGCtxMenuPillView : UIView
@property (nonatomic) BOOL showing;
- (void)moveToCell:(UICollectionViewCell *)cell inCollectionView:(UICollectionView *)collectionView animated:(BOOL)animated;
- (void)updateFrameForCell:(UICollectionViewCell *)cell inCollectionView:(UICollectionView *)collectionView animated:(BOOL)animated;
- (void)hideIfActiveCell:(UICollectionViewCell *)cell;
- (void)setShowing:(BOOL)showing animated:(BOOL)animated;
@property (nonatomic, weak) UICollectionViewCell *activeCell;
@property (nonatomic) NSUInteger hideGeneration;
@end

@implementation LGCtxMenuPillView
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.layer.masksToBounds = YES;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.cornerRadius = kCtxRowHeight * 0.5;
        self.alpha = 0.0;
        self.hidden = YES;
    }
    return self;
}
- (void)moveToCell:(UICollectionViewCell *)cell inCollectionView:(UICollectionView *)collectionView animated:(BOOL)animated {
    if (!cell || !collectionView) return;
    self.hideGeneration++;
    self.activeCell = cell;
    [self updateFrameForCell:cell inCollectionView:collectionView animated:animated];
    [self setShowing:YES animated:animated];
}
- (void)updateFrameForCell:(UICollectionViewCell *)cell inCollectionView:(UICollectionView *)collectionView animated:(BOOL)animated {
    CGRect target = CGRectInset([cell convertRect:cell.bounds toView:collectionView], kCtxSelectionInset, 0.0);
    self.backgroundColor = ctxSelectionColor(collectionView);
    if (CGRectEqualToRect(self.frame, target)) return;

    CALayer *shown = self.layer.presentationLayer ?: self.layer;
    CGRect fromBounds = shown.bounds;
    CGPoint fromPosition = shown.position;
    [self.layer removeAnimationForKey:@"ctx-highlight-bounds"];
    [self.layer removeAnimationForKey:@"ctx-highlight-position"];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.frame = target;
    [CATransaction commit];

    if (!animated || self.hidden || UIAccessibilityIsReduceMotionEnabled()) return;
    NSDictionary *from = @{ @"bounds": [NSValue valueWithCGRect:fromBounds], @"position": [NSValue valueWithCGPoint:fromPosition] };
    for (NSString *key in from) {
        CABasicAnimation *slide = [CABasicAnimation animationWithKeyPath:key];
        slide.fromValue = from[key];
        slide.toValue = [self.layer valueForKey:key];
        slide.duration = 0.24;
        slide.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.2 :0.0 :0.2 :1.0];
        [self.layer addAnimation:slide forKey:[@"ctx-highlight-" stringByAppendingString:key]];
    }
}
- (void)hideIfActiveCell:(UICollectionViewCell *)cell {
    NSUInteger generation = ++self.hideGeneration;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.hideGeneration != generation || self.activeCell != cell) return;
        self.activeCell = nil;
        [self setShowing:NO animated:YES];
    });
}
- (void)setShowing:(BOOL)showing animated:(BOOL)animated {
    _showing = showing;
    if (showing) self.hidden = NO;
    void (^changes)(void) = ^{ self.alpha = showing ? 1.0 : 0.0; };
    void (^completion)(BOOL) = ^(BOOL finished) {
        if (!self.showing && self.alpha == 0.0) self.hidden = YES;
    };
    if (animated) {
        [UIView animateWithDuration:showing ? 0.08 : 0.20
                              delay:showing ? 0.0 : 0.02
                            options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionCurveEaseOut
                         animations:changes completion:completion];
    } else {
        changes();
        completion(YES);
    }
}
@end

static LGCtxMenuPillView *ctxPill(UIView *host) {
    LGCtxMenuPillView *pill = objc_getAssociatedObject(host, kCtxCellPillKey);
    if (!pill) {
        pill = [[LGCtxMenuPillView alloc] initWithFrame:CGRectZero];
        [host insertSubview:pill atIndex:0];
        objc_setAssociatedObject(host, kCtxCellPillKey, pill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return pill;
}

static void ctxUpdateSubmenuHeaderHighlight(UIView *view, BOOL animated) {
    _UIContextMenuSubmenuTitleView *header = (_UIContextMenuSubmenuTitleView *)view;
    if (![header respondsToSelector:@selector(highlightedBgView)] ||
        ![header respondsToSelector:@selector(highlighted)]) return;
    UIView *stockHighlight = header.highlightedBgView;
    ctxRememberVisibility(stockHighlight);
    stockHighlight.hidden = YES;

    BOOL expanded = ctxCollapsedSubmenuHeight(header) <= 0.0;
    BOOL showing = expanded && header.highlighted;
    LGCtxMenuPillView *pill = showing ? ctxPill(header) : objc_getAssociatedObject(header, kCtxCellPillKey);
    if (!pill) return;

    CGFloat insetY = MIN(kCtxSelectionInset, CGRectGetHeight(header.bounds) * 0.25);
    pill.frame = CGRectInset(header.bounds, kCtxSelectionInset, insetY);
    pill.backgroundColor = ctxSelectionColor(header);
    if (pill.showing != showing) [pill setShowing:showing animated:animated && expanded];
}

static LGVibranceGlowView *contextMenuGlowView(UIView *listView) {
    LGCtxMenu *menu = ctxMenu(listView);
    if (!menu.glow) {
        menu.glow = [[LGVibranceGlowView alloc] initWithFrame:listView.bounds];
        menu.glow.spreadsOnRelease = YES;
        menu.glow.layer.cornerCurve = kCACornerCurveContinuous;
        menu.glow.layer.cornerRadius = kCtxCornerRadius;
        menu.glow.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        UIView *background = ctxFirstOfClass(listView, UIVisualEffectView.class);
        if (background && background.superview == listView) [listView insertSubview:menu.glow aboveSubview:background];
        else [listView insertSubview:menu.glow atIndex:0];
    }
    menu.glow.frame = listView.bounds;
    return menu.glow;
}

static UIView *ctxSubmenuHighlight(UIView *submenu) {
    LGCtxMenu *menu = ctxMenu(submenu);
    if (menu && !menu.highlight) {
        UIView *highlight = menu.highlight = [UIView new];
        highlight.userInteractionEnabled = NO;
        highlight.alpha = 0.0;
        highlight.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        highlight.layer.cornerCurve = kCACornerCurveContinuous;
        if (menu.glass.superview == submenu) [submenu insertSubview:highlight aboveSubview:menu.glass];
        else [submenu insertSubview:highlight atIndex:0];
        ctxLayoutContextMenuGlass(submenu);
    }
    menu.highlight.backgroundColor = ctxSelectionColor(submenu);
    return menu.highlight;
}

static void ctxPrepareSubmenuCollapseFill(UIView *submenu) {
    UIView *highlight = ctxSubmenuHighlight(submenu);
    if (!highlight) return;
    UIView *fill = ctxMenu(submenu).fill = [UIView new];
    fill.userInteractionEnabled = NO;
    fill.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    fill.backgroundColor = [UIColor colorWithWhite:LGTraitsAreDark(submenu.traitCollection) ? 0.12 : 0.88 alpha:1.0];
    fill.layer.cornerCurve = kCACornerCurveContinuous;
    fill.layer.compositingFilter = @"lightenBlendMode";
    [submenu insertSubview:fill belowSubview:highlight];
    ctxLayoutContextMenuGlass(submenu);
}

static UICollectionViewCell *ctxSubmenuRow(_UIContextMenuNode *parent, _UIContextMenuNode *submenu) {
    _UIContextMenuListView *list = parent.listView;
    return submenu.menu && [list respondsToSelector:@selector(cellForElement:)] ? [list cellForElement:submenu.menu] : nil;
}

static void ctxClearMenuHighlight(_UIContextMenuListView *list, UICollectionViewCell *row) {
    LGCtxMenuPillView *pill = objc_getAssociatedObject(list.collectionView, kCtxCellPillKey);
    if (row && pill.activeCell == row) {
        pill.hideGeneration++;
        pill.activeCell = nil;
        [pill setShowing:NO animated:NO];
    }
    [ctxMenu(list).glow stopGlow];
}

static const CGFloat kCtxSubmenuSpringFrequency = 15.7;

static CASpringAnimation *ctxSubmenuSpring(BOOL expanding) {
    CASpringAnimation *spring = [CASpringAnimation animation];
    spring.mass = 1.0;
    spring.stiffness = kCtxSubmenuSpringFrequency * kCtxSubmenuSpringFrequency;
    spring.damping = 2.0 * kCtxSubmenuSpringFrequency * (expanding ? 0.85 : 1.0);
    spring.duration = 0.52;
    return spring;
}

static void ctxAnimateCollapseOpacity(UIView *view, NSArray<NSNumber *> *values, CFTimeInterval duration) {
    view.alpha = 0.0;
    if (!view || duration <= 0.0) return;
    CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    fade.values = values;
    fade.duration = duration;
    [view.layer addAnimation:fade forKey:@"lg.menu.collapseOpacity"];
}

static void ctxFadeCollapsingSubmenu(LGCtxMenu *menu, UIView *title, CGFloat travel) {
    NSObject *handoff = menu.handoff = [NSObject new];
    CFTimeInterval duration = travel > 1.0 && !UIAccessibilityIsReduceMotionEnabled() ? 0.34 : 0.0;
    NSUInteger steps = 20;
    NSMutableArray<NSNumber *> *material = [NSMutableArray arrayWithCapacity:steps + 1];
    NSMutableArray<NSNumber *> *tint = [NSMutableArray arrayWithCapacity:steps + 1];
    for (NSUInteger step = 0; step <= steps; step++) {
        CGFloat time = duration * step / steps;
        CGFloat x = kCtxSubmenuSpringFrequency * time;
        CGFloat progress = 1.0 - (1.0 + x) * exp(-x);
        CGFloat alpha = step == steps ? 0.0 : MAX(0.0, 1.0 - progress / 0.96);
        [material addObject:@(alpha)];
        [tint addObject:@(0.8 * progress * alpha)];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [CATransaction setCompletionBlock:^{
        if (menu.handoff != handoff) return;
        [UIView performWithoutAnimation:^{
            if (menu.hiddenRowContent) title.alpha = 0.0;
            [menu restoreRow];
        }];
    }];
    ctxAnimateCollapseOpacity(menu.glass, material, duration);
    ctxAnimateCollapseOpacity(menu.fill, material, duration);
    ctxAnimateCollapseOpacity(menu.highlight, tint, duration);
    [CATransaction commit];
}

static UICollectionView *ctxCollectionViewForCell(UIView *cell) {
    return LGAncestorOfClass(cell, UICollectionView.class);
}

static void ctxRestoreSectionProvider(UICollectionView *collectionView) {
    UICollectionViewCompositionalLayout *layout = (UICollectionViewCompositionalLayout *)collectionView.collectionViewLayout;
    LGContextMenuSectionProvider original = objc_getAssociatedObject(layout, kCtxOriginalSectionProviderKey);
    if (!original) return;
    layout.layoutSectionProvider = original;
    objc_setAssociatedObject(layout, kCtxOriginalSectionProviderKey, nil, OBJC_ASSOCIATION_ASSIGN);
    [layout invalidateLayout];
}

static NSCollectionLayoutSection *ctxFixedSelectorSection(NSCollectionLayoutSection *original,
        UICollectionView *collection, NSInteger sectionIndex, id<NSCollectionLayoutEnvironment> environment) {
    if (!ctxIsWebSelector(collection)) return original;
    _UIContextMenuListView *list = (_UIContextMenuListView *)ctxEnclosingList(collection);
    if (![list respondsToSelector:@selector(elementAtIndexPath:)]) return original;

    NSDirectionalEdgeInsets insets = original.contentInsets;
    CGFloat width = environment.container.effectiveContentSize.width - insets.leading - insets.trailing;
    CGFloat textWidth = width - kCtxSelectorLeadingInset - 28.0;
    NSInteger count = [collection numberOfItemsInSection:sectionIndex];
    if (textWidth <= 20.0 || count == 0) return original;

    UIFont *font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody
                      compatibleWithTraitCollection:environment.traitCollection];
    NSDictionary *attributes = @{NSFontAttributeName: font};
    CGFloat lineHeight = font.lineHeight;
    CGFloat extraLineHeight = ceil(lineHeight + 1.0);
    CGFloat y = 0.0;
    NSMutableArray<NSCollectionLayoutGroupCustomItem *> *rows = [NSMutableArray arrayWithCapacity:count];
    for (NSInteger i = 0; i < count; i++) {
        UIMenuElement *element = [list elementAtIndexPath:[NSIndexPath indexPathForItem:i inSection:sectionIndex]];
        if (![element isKindOfClass:UIAction.class]) return original;
        CGRect text = [element.title boundingRectWithSize:CGSizeMake(textWidth, CGFLOAT_MAX)
                         options:NSStringDrawingUsesLineFragmentOrigin attributes:attributes context:nil];
        CGFloat lines = MAX(1.0, round(CGRectGetHeight(text) / lineHeight));
        CGFloat rowHeight = MAX(kCtxRowHeight, extraLineHeight + kCtxSelectorRowPadding)
                            + (lines - 1.0) * extraLineHeight;
        [rows addObject:[NSCollectionLayoutGroupCustomItem customItemWithFrame:CGRectMake(0, y, width, rowHeight)]];
        y += rowHeight;
    }
    NSCollectionLayoutSize *size = [NSCollectionLayoutSize sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1.0]
                          heightDimension:[NSCollectionLayoutDimension absoluteDimension:y]];
    NSArray *items = rows.copy;
    NSCollectionLayoutGroup *group = [NSCollectionLayoutGroup customGroupWithLayoutSize:size
        itemProvider:^NSArray<NSCollectionLayoutGroupCustomItem *> *(id<NSCollectionLayoutEnvironment> groupEnvironment) {
            return items;
        }];
    NSCollectionLayoutSection *section = [NSCollectionLayoutSection sectionWithGroup:group];
    section.contentInsets = insets;
    section.boundarySupplementaryItems = original.boundarySupplementaryItems;
    return section;
}

static void ctxInstallSectionProvider(UICollectionView *collectionView) {
    if (![collectionView.collectionViewLayout isKindOfClass:UICollectionViewCompositionalLayout.class]) return;
    UICollectionViewCompositionalLayout *layout = (UICollectionViewCompositionalLayout *)collectionView.collectionViewLayout;
    if (objc_getAssociatedObject(layout, kCtxOriginalSectionProviderKey)) return;
    LGContextMenuSectionProvider original = layout.layoutSectionProvider;
    if (!original) return;
    __weak UICollectionView *weakCollectionView = collectionView;
    LGContextMenuSectionProvider wrapped = ^NSCollectionLayoutSection *(NSInteger sectionIndex, id<NSCollectionLayoutEnvironment> environment) {
        NSCollectionLayoutSection *section = original(sectionIndex, environment);
        UICollectionView *collectionView = weakCollectionView;
        if (!section || !collectionView || !lgHostEnabled(@"ContextMenu")) return section;
        NSInteger sectionCount = collectionView.numberOfSections;
        if (sectionCount == 0) return section;
        NSDirectionalEdgeInsets insets = section.contentInsets;
        insets.top = sectionIndex == 0 ? 10.0 : 0.0;
        insets.bottom = sectionIndex == sectionCount - 1 ? 10.0 : 0.0;
        if (@available(iOS 16.0, *)) {
            insets.top = 10.0;
            NSArray<NSCollectionLayoutBoundarySupplementaryItem *> *originalItems = section.boundarySupplementaryItems;
            for (NSUInteger i = 0; i < originalItems.count; i++) {
                NSCollectionLayoutBoundarySupplementaryItem *old = originalItems[i];
                if (![old.elementKind isEqualToString:@"kContextMenuSectionSeparator"] || old.alignment != NSRectAlignmentBottom) continue;
                NSCollectionLayoutSize *size = [NSCollectionLayoutSize sizeWithWidthDimension:old.layoutSize.widthDimension
                                                              heightDimension:[NSCollectionLayoutDimension absoluteDimension:4.0]];
                NSCollectionLayoutBoundarySupplementaryItem *line = [NSCollectionLayoutBoundarySupplementaryItem boundarySupplementaryItemWithLayoutSize:size elementKind:old.elementKind alignment:old.alignment absoluteOffset:old.offset];
                line.extendsBoundary = old.extendsBoundary;
                line.contentInsets = NSDirectionalEdgeInsetsMake(3.0, 24.0, 0.0, 24.0);
                NSMutableArray *items = originalItems.mutableCopy;
                items[i] = line;
                section.boundarySupplementaryItems = items;
                break;
            }
        }
        section.contentInsets = insets;
        return ctxFixedSelectorSection(section, collectionView, sectionIndex, environment);
    };
    objc_setAssociatedObject(layout, kCtxOriginalSectionProviderKey, original, OBJC_ASSOCIATION_COPY_NONATOMIC);
    layout.layoutSectionProvider = wrapped;
    [layout invalidateLayout];
}

static void ctxInsetScrollIndicator(_UIContextMenuListView *listView) {
    UICollectionView *collectionView = listView.collectionView;
    if (!collectionView) return;
    ctxRemember(collectionView, @"verticalScrollIndicatorInsets");
    CGRect visible = [listView convertRect:listView.bounds toView:collectionView];
    visible = CGRectIntersection(collectionView.bounds, visible);
    if (CGRectIsNull(visible)) return;
    UIEdgeInsets insets = collectionView.verticalScrollIndicatorInsets;
    insets.top = CGRectGetMinY(visible) - CGRectGetMinY(collectionView.bounds) + kCtxCornerRadius;
    insets.bottom = CGRectGetMaxY(collectionView.bounds) - CGRectGetMaxY(visible) + kCtxCornerRadius;
    collectionView.verticalScrollIndicatorInsets = insets;
}

static void restoreContextMenuSubtree(UIView *view) {
    LGRemoveSurfaceMotion(view);
    ctxRemoveStandInTitle(view);
    LGCtxMenu *menu = objc_getAssociatedObject(view, kCtxMenuKey);
    if (menu) {
        [menu cancelHandoff];
        [menu.glass removeFromSuperview];
        [menu.glow removeFromSuperview];
        objc_setAssociatedObject(view, kCtxMenuKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }
    [(CALayer *)objc_getAssociatedObject(view, kCtxSubmenuDividerKey) removeFromSuperlayer];
    objc_setAssociatedObject(view, kCtxSubmenuDividerKey, nil, OBJC_ASSOCIATION_ASSIGN);
    [objc_getAssociatedObject(view, kCtxCellPillKey) removeFromSuperview];
    objc_setAssociatedObject(view, kCtxCellPillKey, nil, OBJC_ASSOCIATION_ASSIGN);
    NSArray *constraints = objc_getAssociatedObject(view, kCtxOriginalCellContentConstraintsKey);
    if (constraints.count) {
        [NSLayoutConstraint activateConstraints:constraints];
        objc_setAssociatedObject(view, kCtxOriginalCellContentConstraintsKey, nil, OBJC_ASSOCIATION_ASSIGN);
    }
    if ([view isKindOfClass:UICollectionView.class]) ctxRestoreSectionProvider((UICollectionView *)view);
    ctxRestoreOriginals(view);
    for (UIView *sub in [view.subviews copy]) restoreContextMenuSubtree(sub);
}

static void restoreContextMenusForDisable(void) {
    if (lgHostEnabled(@"ContextMenu")) return;
    for (UIWindow *window in UIApplication.sharedApplication.windows)
        restoreContextMenuSubtree(window);
}

static void ctxHideBackdropsInSubtree(UIView *v) {
    if ([v isKindOfClass:[UIVisualEffectView class]]) setBackdropHiddenInEffectView(v);
    for (UIView *c in v.subviews) ctxHideBackdropsInSubtree(c);
}

static void ctxLogMenu(UIView *listView, NSString *phase) {
    UICollectionView *collection = (UICollectionView *)ctxFirstOfClass(listView, UICollectionView.class);
    if (!collection.window) return;
    CGRect cells = CGRectNull;
    for (UICollectionViewCell *cell in collection.visibleCells) cells = CGRectUnion(cells, cell.frame);
    LGLog(@"[ContextMenu %@] list=%p %@ frame=%@ bounds=%@ clips=%d safe=%@ margins=%@ glass=%@ collection=%p frame=%@ bounds=%@ content=%@ layoutContent=%@ inset=%@ adjusted=%@ safe=%@ cellUnion=%@ super=%p %@ superFrame=%@ superBounds=%@ cells=%@",
          phase, listView, NSStringFromClass(listView.class), NSStringFromCGRect(listView.frame), NSStringFromCGRect(listView.bounds), listView.clipsToBounds,
          NSStringFromUIEdgeInsets(listView.safeAreaInsets), NSStringFromUIEdgeInsets(listView.layoutMargins), ctxMenu(listView).glass,
          collection, NSStringFromCGRect(collection.frame), NSStringFromCGRect(collection.bounds), NSStringFromCGSize(collection.contentSize),
          NSStringFromCGSize(collection.collectionViewLayout.collectionViewContentSize), NSStringFromUIEdgeInsets(collection.contentInset),
          NSStringFromUIEdgeInsets(collection.adjustedContentInset), NSStringFromUIEdgeInsets(collection.safeAreaInsets), NSStringFromCGRect(cells),
          collection.superview, NSStringFromClass(collection.superview.class), NSStringFromCGRect(collection.superview.frame),
          NSStringFromCGRect(collection.superview.bounds), collection.visibleCells);
}

static void ctxProbeMenuOpen(UIView *listView) {
    LGCtxMenu *menu = ctxMenu(listView);
    if (!LGDebugLoggingEnabled() || menu.probed) return;
    menu.probed = YES;
    ctxLogMenu(listView, @"open");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        ctxLogMenu(listView, @"open 300ms");
        UIView *root = listView;
        while (root.superview) root = root.superview;
        LGLog(@"[ContextMenu hierarchy]\n%@", [root valueForKey:@"recursiveDescription"]);
    });
}

static void ctxProbeMenuLayout(UIView *listView) {
    LGCtxMenu *menu = ctxMenu(listView);
    if (!LGDebugLoggingEnabled() || menu.probePending) return;
    menu.probePending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        menu.probePending = NO;
        ctxLogMenu(listView, @"layout");
    });
}

%group LGContextMenuHooks

%hook UIVisualEffectView
- (void)didMoveToWindow {
    %orig;
    UIView *self_ = (UIView *)self;
    if (!self_.window) return;
    if (!isInsideContextMenu(self_)) return;
    if (!lgHostEnabled(@"ContextMenu")) { restoreContextMenuSubtree(self_); return; }
    setBackdropHiddenInEffectView(self_);
    if (!hasAncestorOfClassName(self_, ctxListClassName())) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (self_.window) injectGlassIntoContextEffectView((UIVisualEffectView *)self_, 0);
    });
}
- (void)layoutSubviews {
    %orig;
    UIView *self_ = (UIView *)self;
    if (!isInsideContextMenu(self_)) return;
    if (!lgHostEnabled(@"ContextMenu")) { restoreContextMenuSubtree(self_); return; }
    setBackdropHiddenInEffectView(self_);
    if (hasAncestorOfClassName(self_, ctxListClassName()))
        injectGlassIntoContextEffectView((UIVisualEffectView *)self_, 10);
}
%end

%hook UICollectionView
- (void)layoutSubviews {
    UICollectionView *collectionView = (UICollectionView *)self;
    if (hasAncestorOfClassName(collectionView, ctxListClassName())) {
        if (lgHostEnabled(@"ContextMenu")) ctxInstallSectionProvider(collectionView);
        else ctxRestoreSectionProvider(collectionView);
    }
    %orig;
    if (hasAncestorOfClassName(collectionView, ctxListClassName()) && lgHostEnabled(@"ContextMenu"))
        hideContextMenuSeparators(collectionView);
}
%end

%hook _UIContextMenuContainerView
- (void)layoutSubviews {
    %orig;
    if (lgHostEnabled(@"ContextMenu")) ctxHideBackdropsInSubtree((UIView *)self);
    else restoreContextMenuSubtree((UIView *)self);
}
%end

%hook _UIContextMenuListView
- (void)_configureCell:(UICollectionViewCell *)cell forElement:(UIMenuElement *)element section:(id)section size:(NSInteger)size {
    objc_setAssociatedObject(cell, kCtxSubmenuCellKey, [element isKindOfClass:UIMenu.class] ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(cell, kCtxWebSelectorCellKey, ctxIsWebSelector((UIView *)self) ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    %orig;
}

- (void)didMoveToWindow {
    %orig;
    UIView *self_ = (UIView *)self;
    if (!self_.window) {
        LGRemoveSurfaceMotion(self_);
        removeGlassFromContextListView(self_);
        return;
    }
    if (lgHostEnabled(@"ContextMenu")) ctxProbeMenuOpen(self_);
}
- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (!lgHostEnabled(@"ContextMenu")) { restoreContextMenuSubtree((UIView *)self); return; }
    hideContextMenuSeparators((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    UIView *list = (UIView *)self;
    if (!lgHostEnabled(@"ContextMenu")) { restoreContextMenuSubtree(list); return; }
    ctxInsetScrollIndicator((_UIContextMenuListView *)self);
    LGInstallSurfaceMotion(list, list, ^BOOL { return lgHostEnabled(@"ContextMenu"); });
    hideContextMenuSeparators(list);
    LGVibranceGlowView *glow = contextMenuGlowView(list);
    if (ctxIsWebSelector(list)) {
        UIView *glass = ctxMenu(list).glass;
        if (glass.superview == list && [list.subviews indexOfObjectIdenticalTo:glow] < [list.subviews indexOfObjectIdenticalTo:glass])
            [list insertSubview:glow aboveSubview:glass];
        LGSetSurfaceGlow(list, glow);
    }
    ctxProbeMenuLayout(list);
}
- (void)highlightItemAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    if (!lgHostEnabled(@"ContextMenu") || !indexPath) return;
    UICollectionViewCell *cell = [self.collectionView cellForItemAtIndexPath:indexPath];
    [ctxPill(self.collectionView) moveToCell:cell inCollectionView:self.collectionView animated:YES];
}
- (void)unHighlightItemAtIndexPath:(NSIndexPath *)indexPath {
    %orig;
    if (!lgHostEnabled(@"ContextMenu") || !indexPath) return;
    UICollectionViewCell *cell = [self.collectionView cellForItemAtIndexPath:indexPath];
    [objc_getAssociatedObject(self.collectionView, kCtxCellPillKey) hideIfActiveCell:cell];
}
%end

%hook _UIContextMenuView
- (void)_handleSelectionGesture:(UIGestureRecognizer *)gesture {
    %orig;
    if (!lgHostEnabled(@"ContextMenu") || !gesture) return;
    _UIContextMenuListView *listView = self.currentListView;
    if (!listView.window) return;
    BOOL webSelector = ctxIsWebSelector(listView);
    LGVibranceGlowView *glow = nil;
    if (!webSelector) {
        LGInstallSurfaceMotion(listView, listView, ^BOOL { return lgHostEnabled(@"ContextMenu"); });
        LGUpdateSurfaceMotion(listView, gesture);
        glow = contextMenuGlowView(listView);
    }
    if (gesture.state == UIGestureRecognizerStateBegan && gesture.numberOfTouches > 0) {
        [glow showAtPoint:[gesture locationInView:listView]];
    } else if (gesture.state == UIGestureRecognizerStateChanged && gesture.numberOfTouches > 0) {
        [glow moveToPoint:[gesture locationInView:listView]];
    } else if (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled ||
               gesture.state == UIGestureRecognizerStateFailed) {
        [glow hideGlow];
        LGCtxMenuPillView *pill = objc_getAssociatedObject(listView.collectionView, kCtxCellPillKey);
        [pill hideIfActiveCell:pill.activeCell];
    }
}
%end

%hook _UIContextMenuCell
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:
    (UICollectionViewLayoutAttributes *)attributes {
    UICollectionViewLayoutAttributes *fitted = %orig;
    UIView *contentView = LGFindDescendantNamed((UIView *)self, @"_UIContextMenuCellContentView");
    if (!lgHostEnabled(@"ContextMenu") || ctxUsesCompactLayout(contentView)) return fitted;
    UIView *textView = ctxRowText(contentView);
    CGRect textFrame;
    CGFloat height = textView ? ctxMeasureRow((UIView *)self, contentView, textView, fitted.size.width, &textFrame) : 0.0;
    fitted.size = CGSizeMake(fitted.size.width, height > 0.0 ? height : kCtxRowHeight);
    return fitted;
}
- (void)layoutSubviews {
    %orig;
    if (!lgHostEnabled(@"ContextMenu")) return;
    UIView *contentView = LGFindDescendantNamed((UIView *)self, @"_UIContextMenuCellContentView");
    if (contentView) relayoutContextMenuCellContent(contentView);
    UICollectionView *collectionView = ctxCollectionViewForCell((UIView *)self);
    LGCtxMenuPillView *pill = objc_getAssociatedObject(collectionView, kCtxCellPillKey);
    if (pill.activeCell == (UICollectionViewCell *)self)
        [pill updateFrameForCell:(UICollectionViewCell *)self inCollectionView:collectionView animated:NO];
}
- (void)setHighlighted:(BOOL)highlighted {
    %orig(lgHostEnabled(@"ContextMenu") ? NO : highlighted);
    if (!lgHostEnabled(@"ContextMenu")) return;
    UICollectionView *collectionView = ctxCollectionViewForCell((UIView *)self);
    if (!collectionView) return;
    LGCtxMenuPillView *pill = ctxPill(collectionView);
    if (highlighted) [pill moveToCell:(UICollectionViewCell *)self inCollectionView:collectionView animated:YES];
    else [pill hideIfActiveCell:(UICollectionViewCell *)self];
}
- (void)setSelected:(BOOL)selected {
    %orig(lgHostEnabled(@"ContextMenu") ? NO : selected);
    if (!lgHostEnabled(@"ContextMenu") || !selected) return;
    UICollectionView *collectionView = ctxCollectionViewForCell((UIView *)self);
    if (collectionView)
        [ctxPill(collectionView) moveToCell:(UICollectionViewCell *)self inCollectionView:collectionView animated:NO];
}
%end

%hook _UIContextMenuSubmenuTitleView
- (void)setHighlighted:(BOOL)highlighted {
    %orig;
    if (lgHostEnabled(@"ContextMenu")) ctxUpdateSubmenuHeaderHighlight((UIView *)self, YES);
}

- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
    UICollectionViewLayoutAttributes *fitted = %orig;
    if (ctxIsExpandedSubmenuTitle((UIView *)self) && lgHostEnabled(@"ContextMenu")) {
        CGSize size = fitted.size;
        size.height += 18.0;
        fitted.size = size;
    }
    return fitted;
}

- (void)layoutSubviews {
    %orig;
    UIView *header = (UIView *)self;
    if (!ctxIsExpandedSubmenuTitle(header) || !lgHostEnabled(@"ContextMenu")) return;
    ctxUpdateSubmenuHeaderHighlight(header, NO);
    CALayer *line = objc_getAssociatedObject(header, kCtxSubmenuDividerKey);
    if (!line) {
        line = [CALayer layer];
        [header.layer addSublayer:line];
        objc_setAssociatedObject(header, kCtxSubmenuDividerKey, line, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIColor *color = [UIColor.separatorColor colorWithAlphaComponent:0.35];
    line.backgroundColor = [color resolvedColorWithTraitCollection:header.traitCollection].CGColor;
    line.opacity = ctxCollapsedSubmenuHeight(header) > 0.0 ? 0.0 : 1.0;
    line.frame = CGRectMake(24.0, CGRectGetHeight(header.bounds),
                            MAX(0.0, CGRectGetWidth(header.bounds) - 48.0), 1.0);
}
%end

%hook _UIContextMenuCellContentView
- (void)setLayoutClass:(Class)layoutClass {
    id layout = [self respondsToSelector:@selector(layout)] ? self.layout : nil;
    if (layout && [layout class] != layoutClass)
        restoreContextMenuSubtree((UIView *)self);
    %orig;
}

- (void)layoutSubviews {
    %orig;
    if (!lgHostEnabled(@"ContextMenu")) { restoreContextMenuSubtree((UIView *)self); return; }
    UIView *contentView = (UIView *)self;
    if (ctxIsExpandedSubmenuTitle(contentView.superview)) {
        ctxLayoutSubmenuTitle(self);
        return;
    }
    if (ctxUsesCompactLayout(contentView)) {
        ctxLayoutMediumIcon(self);
        return;
    }
    CGFloat expectedHeight = relayoutContextMenuCellContent(contentView);
    UICollectionViewCell *cell = (UICollectionViewCell *)contentView.superview;
    if (![cell isKindOfClass:[UICollectionViewCell class]] || ctxIsWebSelectorCell(cell)) return;
    if (fabs(CGRectGetHeight(cell.bounds) - expectedHeight) <= 0.5) {
        objc_setAssociatedObject(cell, kCtxLastRequestedCellHeightKey, nil, OBJC_ASSOCIATION_ASSIGN);
        return;
    }
    NSNumber *lastRequested = objc_getAssociatedObject(cell, kCtxLastRequestedCellHeightKey);
    if (lastRequested && fabs(lastRequested.doubleValue - expectedHeight) <= 0.5) return;
    objc_setAssociatedObject(cell, kCtxLastRequestedCellHeightKey, @(expectedHeight), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UICollectionView *collectionView = ctxCollectionViewForCell(cell);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (collectionView.window && lgHostEnabled(@"ContextMenu"))
            [collectionView.collectionViewLayout invalidateLayout];
    });
}
%end

%end

%group LGContextMenuStackedTransitionHooks
%hook _UIContextMenuStackedHierarchyLayout
- (void)navigateDownFromNode:(_UIContextMenuNode *)fromNode toNode:(_UIContextMenuNode *)toNode
        alongsideAnimations:(dispatch_block_t)alongside completion:(id)completion {
    if (!fromNode || !toNode || !lgHostEnabled(@"ContextMenu")) { %orig; return; }
    UIView *submenu = toNode.listView;
    LGCtxMenu *menu = ctxMenu(submenu);
    [menu cancelHandoff];
    UICollectionViewCell *row = ctxSubmenuRow(fromNode, toNode);
    UIView *highlight = ctxSubmenuHighlight(submenu);
    CGFloat rowHeight = ctxSubmenuSourceHeight(self.menuView, toNode);
    [UIView performWithoutAnimation:^{
        ctxSetCollapsedSubmenuHeight(submenu, rowHeight);
        highlight.alpha = row ? 1.0 : 0.0;
        ctxClearMenuHighlight(fromNode.listView, row);
    }];
    dispatch_block_t animations = ^{
        if (alongside) alongside();
        ctxClearMenuHighlight(fromNode.listView, row);
        LGLiveBackdropView *glass = menu.glass;
        CGFloat width = CGRectGetWidth(submenu.bounds);
        CGFloat inset = MIN(kCtxSelectionInset, width * 0.25);
        ctxSetCollapsedSubmenuHeight(submenu, 0.0);
        [glass lgAnimateBoundsFromSize:CGSizeMake(width - 2.0 * inset, rowHeight)
                         cornerRadius:kCtxRowHeight * 0.5 spring:ctxSubmenuSpring(YES)];
        highlight.alpha = 0.0;
        if (glass.alpha < 1.0) glass.alpha = 1.0;
    };
    %orig(fromNode, toNode, animations, completion);
}

- (void)navigateUpFromNode:(_UIContextMenuNode *)fromNode toNode:(_UIContextMenuNode *)toNode
        alongsideAnimations:(dispatch_block_t)alongside completion:(id)completion {
    if (!fromNode || !toNode || !lgHostEnabled(@"ContextMenu")) { %orig; return; }
    UIView *submenu = fromNode.listView;
    LGCtxMenu *menu = ctxMenu(submenu);
    [menu cancelHandoff];
    [UIView performWithoutAnimation:^{ ctxPrepareSubmenuCollapseFill(submenu); }];
    CGFloat height = ctxSubmenuSourceHeight(self.menuView, fromNode);
    UICollectionViewCell *row = ctxSubmenuRow(toNode, fromNode);
    LGLiveBackdropView *glass = menu.glass;
    CALayer *initialGlass = glass.layer.presentationLayer ?: glass.layer;
    CGSize initialSize = initialGlass.bounds.size;
    CGFloat initialRadius = initialGlass.cornerRadius;
    dispatch_block_t animations = ^{
        if (alongside) alongside();
        UIView *title = ctxSetCollapsedSubmenuHeight(submenu, height);
        if (!submenu.window) return;
        [glass lgAnimateBoundsFromSize:initialSize cornerRadius:initialRadius spring:ctxSubmenuSpring(NO)];
        ctxClearMenuHighlight(toNode.listView, row);
        [menu.glow stopGlow];
        if (title && row.window == submenu.window) {
            menu.hiddenRowContent = row.contentView;
            menu.rowContentWasHidden = row.contentView.hidden;
            row.contentView.hidden = YES;
        }
        ctxFadeCollapsingSubmenu(menu, title, initialSize.height - height);
    };
    %orig(fromNode, toNode, animations, completion);
}
%end
%end

%group LGContextMenuPlatformMetricsHooks
%hook _UIContextMenuPlatformMetrics
- (NSDirectionalEdgeInsets)sectionInsets {
    NSDirectionalEdgeInsets insets = %orig;
    if (lgHostEnabled(@"ContextMenu")) {
        insets.top = 10.0;
        insets.bottom = 10.0;
    }
    return insets;
}
- (CGFloat)itemSeparatorHeight {
    return lgHostEnabled(@"ContextMenu") ? 0.0 : %orig;
}
- (CGFloat)sectionSeparatorHeight {
    return lgHostEnabled(@"ContextMenu") ? 0.0 : %orig;
}
%end
%end

%ctor {
    %init(LGContextMenuHooks);
    if (@available(iOS 16.0, *)) {
        if (NSClassFromString(@"_UIContextMenuStackedHierarchyLayout")) %init(LGContextMenuStackedTransitionHooks);
    }
    if (NSClassFromString(@"_UIContextMenuPlatformMetrics")) %init(LGContextMenuPlatformMetricsHooks);
    lgObservePreferenceReload(^{ restoreContextMenusForDisable(); });
}
