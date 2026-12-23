// Adapted from Soko (GPLv3); see NOTICES.md in project root.
// Combined work licensed under CC BY-NC 4.0

BOOL gLGClockSavedActivePosterUsesBottomLayout;
__thread const void *gLGClockSavedWallpaperDepthQuerySettings;

__weak CSCoverSheetViewController *gLGClockSavedCoverSheetViewController;

LGClockSavedDockCoordinator *LGClockSavedCoordinator(void) {
	CSCoverSheetViewController *coverSheet = gLGClockSavedCoverSheetViewController;
	return coverSheet.isViewLoaded ? [LGClockSavedDockCoordinator coordinatorForCoverSheetViewController:coverSheet] : nil;
}

void LGClockSavedSetActivePosterUsesBottomLayout(BOOL usesBottomLayout) {
	LGClockSavedDockPublishActiveUsesBottomLayout(usesBottomLayout);
	if (usesBottomLayout == gLGClockSavedActivePosterUsesBottomLayout) return;

	gLGClockSavedActivePosterUsesBottomLayout = usesBottomLayout;
	[LGClockSavedCoordinator() setEnabled:usesBottomLayout];
}

void LGClockSavedRefreshDockSoon(void) {
	dispatch_async(dispatch_get_main_queue(), ^{
		[LGClockSavedCoordinator() refresh];
	});
}

void LGClockSavedPost(NSString *name, id object) {
	[[NSNotificationCenter defaultCenter] postNotificationName:name object:object];
}

BOOL LGClockSavedMoveFooter(UIView *footer, UIView *listView, CGFloat *movedCenterY) {
	LGClockSavedNotificationList *notificationList = [LGClockSavedDockCoordinator activeCoordinator].notificationList;
	CGFloat centerY;
	if (!footer || ![notificationList getFooterCenterY:&centerY forListView:listView]) return NO;

	CGFloat scale = listView.traitCollection.displayScale ?: 1.0;
	CGFloat height = CGRectGetHeight(footer.bounds);
	CGFloat minY = round((centerY - height / 2.0) * scale) / scale;

	[UIView performWithoutAnimation:^{
		footer.center = CGPointMake(footer.center.x, minY + height / 2.0);
	}];

	if (movedCenterY) *movedCenterY = minY + height / 2.0;
	return YES;
}

UIEdgeInsets LGClockSavedAdjustedFooterInsets(UIEdgeInsets insets, CSCombinedListViewController *combinedListViewController) {
	LGClockSavedNotificationList *notificationList = [LGClockSavedDockCoordinator activeCoordinator].notificationList;
	if (!notificationList) return insets;

	return [notificationList footerInsetsByAdjustingInsets:insets forCombinedListViewController:combinedListViewController];
}
