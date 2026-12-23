#import <UIKit/UIKit.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"

static void LGUpdateSpotlightGlass(UIView *view) {
    if (!lgHostEnabled(@"Spotlight") || !view.window || CGRectIsEmpty(view.bounds)) LGRemoveGlassFromMaterial(view, kGlassKey);
    else LGInstallRegisteredGlassInMaterial(view, kGlassKey, @"Spotlight", UIEdgeInsetsZero, CGRectGetHeight(view.bounds) * 0.5, nil);
}

%group LGSpotlightHooks

%hook SPUIHeaderBlurView
- (void)didMoveToWindow {
    %orig;
    LGUpdateSpotlightGlass((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    LGUpdateSpotlightGlass((UIView *)self);
}
- (void)setHidden:(BOOL)hidden {
    %orig(hidden || LGMaterialHasGlass((UIView *)self, kGlassKey));
}
%end

%end

%ctor {
    if (LGIsAtLeastiOS16()) %init(LGSpotlightHooks);
}
