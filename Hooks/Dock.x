#import <UIKit/UIKit.h>
#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"

typedef NS_ENUM(NSInteger, LGDockMode) {
    LGDockModeNone = 0,
    LGDockModeRegular,
    LGDockModeFloating,
};

static LGDockMode dockModeForMaterial(UIView *material) {
    BOOL regular = hasAncestorOfClassName(material, @"SBDockView");
    BOOL floating = hasAncestorOfClassName(material, @"SBFloatingDockPlatterView");
    if (!regular && !floating) return LGDockModeNone;
    BOOL stacked = NO;
    for (UIView *view = material; view && !stacked; view = view.superview)
        stacked = [NSStringFromClass(view.class) containsString:@"StackViewBackground"];
    CGSize size = material.bounds.size;
    LGLog(@"[Dock] candidate class=%@ frame=%@ bounds=%@ scale=%.1f regular=%d floating=%d stacked=%d",
          NSStringFromClass(material.class), NSStringFromCGRect(material.frame), NSStringFromCGRect(material.bounds),
          material.window.screen.scale, regular, floating, stacked);
    if (!isExactClass(material, @"MTMaterialView") || stacked || size.width < 160.0 || size.height < 40.0) return LGDockModeNone;
    if (floating && size.width >= size.height * 2.0) return LGDockModeFloating;
    return regular ? LGDockModeRegular : LGDockModeNone;
}

%ctor {
    LGRegisterMaterialHost(@"Dock", 80, ^BOOL(UIView *material) {
        return dockModeForMaterial(material) != LGDockModeNone;
    }, UIEdgeInsetsZero, ^CGFloat(__unused UIView *material) {
        return -1.0;
    }, nil, ^(UIView *material, LGLiveBackdropView *glass) {
        UIEdgeInsets safeArea = material.window.safeAreaInsets;
        BOOL homeButton = safeArea.top <= 20.0 && safeArea.bottom <= 0.0;
        LGDockMode mode = dockModeForMaterial(material);
        glass.lgDefaultsToNoSpecular = homeButton && mode == LGDockModeRegular;
        LGLog(@"[Dock] injected mode=%ld homeButton=%d material=%@ glass=%@", (long)mode, homeButton,
              NSStringFromCGRect(material.bounds), NSStringFromCGRect(glass.frame));
    });
}
