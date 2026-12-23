// Adapted from Soko (GPLv3); see NOTICES.md in project root.
// Combined work licensed under CC BY-NC 4.0

#import "Private.h"

static const unsigned long long kLGClockSavedComplicationRowElement = 8;
id LGClockSavedIvarObject(id object, const char *name);
double LGClockSavedIvarDouble(id object, const char *name);
id LGClockSavedPosterCellComplicationLayout(id cell);
BOOL LGClockSavedIsPortrait(CGRect bounds);
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <math.h>
#import <notify.h>

FOUNDATION_EXPORT NSString *const LGClockSavedDockGeometryDidChangeNotification;
FOUNDATION_EXPORT NSString *const LGClockSavedActiveBottomLayoutDidChangeNotification;

static const CGFloat kLGClockSavedDockBottomToButtonCenter = 45.0;

FOUNDATION_EXPORT void LGClockSavedDockGeometryReload(void);
FOUNDATION_EXPORT void LGClockSavedDockGeometryObserve(void (^handler)(void));

FOUNDATION_EXPORT void LGClockSavedDockGeometryPublishBottomInset(CGFloat inset);
FOUNDATION_EXPORT CGFloat LGClockSavedDockGeometryBottomInset(void);

FOUNDATION_EXPORT void LGClockSavedDockPublishActiveUsesBottomLayout(BOOL usesBottomLayout);
FOUNDATION_EXPORT BOOL LGClockSavedDockActiveUsesBottomLayout(void);



FOUNDATION_EXPORT BOOL LGClockSavedQuickActionButtonsSupported(void);
FOUNDATION_EXPORT BOOL LGClockSavedQuickActionButtonCenterY(CSCoverSheetView *coverSheetView, CGFloat *centerY);


@protocol LGClockSavedNotificationListDock <NSObject>
@property (nonatomic, readonly) BOOL dockVisible;
@property (nonatomic, readonly) CGFloat dockTopY;
@property (nonatomic, readonly) CGFloat dockBottomY;
@property (nonatomic, readonly) UIView *dockContainerView;
@property (nonatomic, readonly) double complicationContainerHeight;
@end

@interface LGClockSavedNotificationList : NSObject
- (instancetype)initWithCoverSheetViewController:(CSCoverSheetViewController *)coverSheetViewController dock:(id<LGClockSavedNotificationListDock>)dock;

- (void)updateLayout;
- (double)listMinYByAdjustingListMinY:(double)listMinY;
- (UIEdgeInsets)footerInsetsByAdjustingInsets:(UIEdgeInsets)insets forCombinedListViewController:(CSCombinedListViewController *)combinedListViewController;
- (BOOL)getRestoredFrame:(CGRect *)frame forListView:(UIView *)listView;
- (BOOL)getFooterCenterY:(CGFloat *)centerY forListView:(UIView *)listView;
@end


FOUNDATION_EXPORT NSString *const LGClockSavedProminentDisplayVibrancyDidChangeNotification;
FOUNDATION_EXPORT NSString *const LGClockSavedProminentDisplayContentAlphaDidChangeNotification;

@interface LGClockSavedDockCoordinator : NSObject <LGClockSavedNotificationListDock>
@property (nonatomic, readonly) LGClockSavedNotificationList *notificationList;
@property (nonatomic, readonly) BOOL allowsWallpaperDepthEffect;

+ (BOOL)isSupported;
+ (instancetype)coordinatorForCoverSheetViewController:(CSCoverSheetViewController *)controller;
+ (instancetype)coordinatorForCoverSheetView:(UIView *)view;
+ (instancetype)activeCoordinator;

- (void)setEnabled:(BOOL)enabled;
- (void)refresh;
- (void)coverSheetViewDidLayout;
- (void)registerWallpaperDepthScene:(FBScene *)scene forReplica:(UIView *)replica;
- (void)prepareWallpaperDepthScene:(FBScene *)scene settings:(FBSMutableSceneSettings *)settings;
@end

@interface LGClockSavedPosterLayout : NSObject
+ (BOOL)isSupported;
+ (void)updateDepthMaskForPosterCell:(UIView *)cell;
+ (void)clearDepthMaskForPosterCell:(UIView *)cell;
+ (CGRect)frameByAdjustingFrame:(CGRect)frame forElement:(unsigned long long)element boundingRect:(CGRect)bounds variant:(unsigned long long)variant layoutController:(CSProminentLayoutController *)controller;
+ (void)registerComplicationContainerViewController:(UIViewController *)controller;
+ (void)relayoutAnimated:(BOOL)animated;
@end

FOUNDATION_EXPORT BOOL gLGClockSavedActivePosterUsesBottomLayout;
FOUNDATION_EXPORT __thread const void *gLGClockSavedWallpaperDepthQuerySettings;

FOUNDATION_EXPORT __weak CSCoverSheetViewController *gLGClockSavedCoverSheetViewController;

FOUNDATION_EXPORT LGClockSavedDockCoordinator *LGClockSavedCoordinator(void);
FOUNDATION_EXPORT void LGClockSavedSetActivePosterUsesBottomLayout(BOOL usesBottomLayout);
FOUNDATION_EXPORT void LGClockSavedRefreshDockSoon(void);
FOUNDATION_EXPORT void LGClockSavedPost(NSString *name, id object);
FOUNDATION_EXPORT BOOL LGClockSavedMoveFooter(UIView *footer, UIView *listView, CGFloat *movedCenterY);
FOUNDATION_EXPORT UIEdgeInsets LGClockSavedAdjustedFooterInsets(UIEdgeInsets insets, CSCombinedListViewController *controller);
