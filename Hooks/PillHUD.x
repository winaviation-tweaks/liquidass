#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"

@interface SBRingerPillView : UIView
@end

static const void * const kLGPillHUDGlassKey = &kLGPillHUDGlassKey;

%group LGPillHUDHooks

%hook SBRingerPillView
- (void)layoutSubviews {
    %orig;
    UIView *material = nil, *shadow = nil;
    @try {
        material = [self valueForKey:@"_materialView"];
        shadow = [self valueForKey:@"_shadowView"];
    } @catch (__unused NSException *exception) {}

    LGLiveBackdropView *glass = objc_getAssociatedObject(self, kLGPillHUDGlassKey);
    BOOL enabled = lgHostEnabled(@"PillHUD");
    material.hidden = enabled;
    glass.hidden = !enabled;
    if (!enabled) return;
    if (!glass) {
        glass = LGCreateRegisteredGlass(self.bounds, nil, @"PillHUD");
        if (!glass) return;
        objc_setAssociatedObject(self, kLGPillHUDGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        lgTrackGlass(glass, @"PillHUD", self);
        if (shadow) [self insertSubview:glass aboveSubview:shadow];
        else [self insertSubview:glass atIndex:0];
    }
    CGFloat radius = MIN(CGRectGetWidth(self.bounds), CGRectGetHeight(self.bounds)) * 0.5;
    glass.frame = self.bounds;
    glass.layer.masksToBounds = YES;
    for (CALayer *layer in @[glass.layer, self.layer]) {
        layer.cornerRadius = radius;
        layer.cornerCurve = kCACornerCurveContinuous;
    }
    [glass applyFilters];
}
%end

%end

%ctor {
    if (LGIsSpringBoardProcess() && NSClassFromString(@"SBRingerPillView")) %init(LGPillHUDHooks);
}
