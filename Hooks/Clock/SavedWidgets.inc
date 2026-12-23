#import "Soko/Support.h"

static BOOL LGClockInfoUsesBottomWidgets(NSDictionary *info) {
    return lgHostEnabled(@"Clock") && !LGClockSokoLoaded() &&
        ![LGClockValidatedWidgetPosition(info[LGClockPosterWidgetPositionKey]) boolValue];
}

#include "Soko/Runtime.inc"
#include "Soko/Geometry.inc"
#include "Soko/QuickActions.inc"
#include "Soko/NotificationList.inc"
#include "Soko/DockCoordinator.inc"
#include "Soko/PosterLayout.inc"
#include "Soko/HookSupport.inc"

static NSDictionary *gLGClockActiveWidgetInfo;
static BOOL gLGClockHaveWidgetInfo;
static void LGClockRefreshSavedWidgets(void) {
    LGClockSavedSetActivePosterUsesBottomLayout(gLGClockHaveWidgetInfo &&
        LGClockInfoUsesBottomWidgets(gLGClockActiveWidgetInfo));
    [LGClockSavedCoordinator() refresh];
    [LGClockSavedPosterLayout relayoutAnimated:NO];
}
static void LGClockSetActiveWidgetInfo(NSDictionary *info) {
    gLGClockActiveWidgetInfo = info;
    gLGClockHaveWidgetInfo = info != nil;
    LGClockRefreshSavedWidgets();
}
