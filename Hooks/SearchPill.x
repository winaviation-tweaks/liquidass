#import <UIKit/UIKit.h>
#import "../Shared/LGSharedDefs.h"
#import "../Shared/LGSharedUI.h"
#import <objc/runtime.h>

@interface SBHSearchPillView : UIView
@property (nonatomic, strong) UIView *backgroundView;
@end

@interface LGSearchPillTransitionGlass : LGLiveBackdropView
@end

@implementation LGSearchPillTransitionGlass
+ (Class)layerClass {
    return NSClassFromString(@"CABackdropLayer") ?: [super layerClass];
}
@end

static char kSearchPillStockBackgroundKey;
static NSHashTable<SBHSearchPillView *> *sTransitionPills;

static void updateTransitionPill(SBHSearchPillView *pill) {
    UIView *background = pill.backgroundView;
    UIView *stock = objc_getAssociatedObject(pill, &kSearchPillStockBackgroundKey);
    UIView *replacement;
    if (lgHostEnabled(@"SearchPill")) {
        if (!isExactClass(background, @"MTMaterialView")) return;
        replacement = [[LGSearchPillTransitionGlass alloc] initWithFrame:background.frame
                                                               groupName:nil
                                                              filterType:LGFilterTypeForHostPrefix(@"SearchPill")];
        if (!replacement) return;
        lgTrackGlass(replacement, @"SearchPill", nil);
        objc_setAssociatedObject(pill, &kSearchPillStockBackgroundKey, background,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        replacement.clipsToBounds = YES;
    } else {
        if (!stock || ![background isKindOfClass:LGSearchPillTransitionGlass.class]) return;
        replacement = stock;
        objc_setAssociatedObject(pill, &kSearchPillStockBackgroundKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    replacement.frame = background.frame;
    replacement.alpha = background.alpha;
    replacement.hidden = background.hidden;
    replacement.layer.cornerRadius = background.layer.cornerRadius;
    replacement.layer.cornerCurve = background.layer.cornerCurve;
    pill.backgroundView = replacement;
}

%group LGSearchPillTransition

%hook SBIconController

- (UIView *)searchAffordanceViewForSpotlightPresentableViewController:(id)controller {
    UIView *view = %orig;
    if (!isExactClass(view, @"SBHSearchPillView") ||
        ![view respondsToSelector:@selector(setBackgroundView:)] ||
        hasAncestorOfClassName(view, @"SBFolderScrollAccessoryView")) return view;
    SBHSearchPillView *pill = (SBHSearchPillView *)view;
    [sTransitionPills addObject:pill];
    updateTransitionPill(pill);
    return pill;
}

%end

%end

%ctor {
    LGRegisterMaterialHost(@"SearchPill", 100, ^BOOL(UIView *material) {
        return isExactClass(material, @"MTMaterialView") && hasAncestorOfClassName(material, @"SBFolderScrollAccessoryView");
    }, UIEdgeInsetsZero, ^CGFloat(UIView *material) {

        return material.layer.cornerRadius > 0.0 ? -1.0 : CGRectGetHeight(material.bounds) * 0.5;
    }, nil, nil);
    if (LGIsSpringBoardProcess() && LGIsAtLeastiOS16()) {
        sTransitionPills = [NSHashTable weakObjectsHashTable];
        lgObservePreferenceReload(^{
            for (SBHSearchPillView *pill in sTransitionPills.allObjects)
                updateTransitionPill(pill);
        });
        %init(LGSearchPillTransition);
    }
}
