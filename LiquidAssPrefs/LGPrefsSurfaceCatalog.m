#import "LGPrefs.h"
#import "../Shared/LGSharedDefs.h"
NSString *const LGPrefsSurfaceSurfaces = @"Surfaces";
NSString *const LGPrefsSurfaceMoreOptions = @"MoreOptions";
NSString *const LGPrefsSurfaceCustomViews = @"CustomViews";
NSString *const LGPrefsSurfaceSettings = @"PrefsSettings";
NSString *const LGPrefsSurfaceAssistiveTouch = @"AssistiveTouch";
typedef struct {
    __unsafe_unretained NSString *identifier, *title, *subtitle;
    __unsafe_unretained NSString *host;       // glass settings for this host
    NSArray<NSDictionary *> *(*items)(void);  // or a custom list
} LGSurface;
static NSArray<NSDictionary *> *LGSurfacesPageItems(void);
// no identifier = section header
// has a subtitle = linked from somewhere else
static const LGSurface kLGSurfaces[] = {
    {@"Surfaces", @"prefs.surface.surfaces.title", @"prefs.surface.surfaces.subtitle", nil, LGSurfacesPageItems},
    {@"MoreOptions", @"prefs.misc.about.title", @"prefs.misc.about.subtitle", nil, LGMoreOptionsItems},
    {@"CustomViews", @"prefs.custom_views.title", @"prefs.custom_views.subtitle", nil, LGCustomViewsItems},
    {@"PrefsSettings", @"prefs.misc.prefs_settings.title", @"prefs.misc.prefs_settings.subtitle", nil, LGPrefsSettingsItems},

    {nil, @"prefs.surface.group.home.title", @"prefs.surface.group.home.subtitle"},
    {@"Dock", @"prefs.section.dock.title", nil, @"Dock"},
    {@"FolderIcons", @"prefs.section.folder_icons.title", nil, @"FolderIcon"},
    {@"OpenFolder", @"prefs.section.folder_open.title", nil, @"OpenFolder"},
    {@"AppIcons", @"prefs.section.app_icons.title", nil, nil, LGAppIconItems},
    {@"ContextMenu", @"prefs.section.context_menu.title", nil, @"ContextMenu"},
    {@"Banner", @"prefs.section.banner.title", nil, @"Banner"},
    {@"Alerts", @"prefs.section.alerts.title", nil, @"Alerts"},
    {@"ControlCenter", @"prefs.section.control_center.title", nil, nil, LGControlCenterItems},
    {@"SearchPill", @"prefs.section.search_pill.title", nil, @"SearchPill"},
    {@"Spotlight", @"prefs.section.spotlight.title", nil, @"Spotlight"},
    {@"Widgets", @"prefs.section.widgets.title", nil, nil, LGWidgetItems},

    {nil, @"prefs.surface.group.lock.title", @"prefs.surface.group.lock.subtitle"},
    {@"Notifications", @"prefs.section.lockscreen_notifications.title", nil, @"Notification"},
    {@"QuickActions", @"prefs.section.lockscreen_quick_actions.title", nil, @"QuickActions"},
    {@"Passcode", @"prefs.section.lockscreen_passcode.title", nil, @"Passcode"},
    {@"Clock", @"prefs.section.lockscreen_clock.title", nil, nil, LGClockItems},
    {@"CoverSheet", @"prefs.surface.coversheet.title", nil, @"CoverSheet"},

    {nil, @"prefs.surface.group.library.title", @"prefs.surface.group.library.subtitle"},
    {@"AppLibraryPods", @"prefs.section.category_pods.title", nil, @"AppLibrary"},
    {@"AppLibrarySearch", @"prefs.section.search_field.title", nil, @"AppLibSearch"},

    {nil, @"prefs.surface.group.system.title", @"prefs.surface.group.system.subtitle"},
    {@"GlobalControls", @"prefs.surface.global_controls.title", nil, nil, LGGlobalControlsItems},
    {@"NavigationBar", @"prefs.surface.navigation_bar.title", nil, nil, LGNavigationBarItems},
    {@"Keyboard", @"prefs.surface.keyboard.title", nil, nil, LGKeyboardItems},
    {@"TabBar", @"prefs.surface.tab_bar.title", nil, nil, LGTabBarItems},
    {@"AssistiveTouch", @"prefs.surface.assistive_touch.title", nil, @"AssistiveTouch"},
    {@"VolumeHUD", @"prefs.surface.volume_hud.title", nil, @"VolumeHUD"},
    {@"PillHUD", @"prefs.surface.pill_hud.title", nil, @"PillHUD"},
    {@"TextLoupe", @"prefs.surface.text_loupe.title", nil, @"TextLoupe"},
};
static const size_t kLGSurfaceCount = sizeof(kLGSurfaces) / sizeof(kLGSurfaces[0]);
static const LGSurface *LGFindSurface(NSString *identifier) {
    for (size_t i = 0; i < kLGSurfaceCount; i++)
        if (identifier && [kLGSurfaces[i].identifier isEqualToString:identifier]) return &kLGSurfaces[i];
    return NULL;
}
static NSArray<NSDictionary *> *LGItemsForSurface(const LGSurface *surface) {
    if (!surface) return @[];
    return surface->items ? surface->items() : LGRendererItemsForHostPrefix(surface->host);
}
BOOL LGPrefsSurfaceIsKnown(NSString *identifier) {
    return LGFindSurface(identifier) != NULL;
}
NSString *LGPrefsSurfaceTitle(NSString *identifier) {
    const LGSurface *surface = LGFindSurface(identifier);
    return surface ? LGLocalized(surface->title) : @"";
}
NSString *LGPrefsSurfaceSubtitle(NSString *identifier) {
    const LGSurface *surface = LGFindSurface(identifier);
    return surface && surface->subtitle ? LGLocalized(surface->subtitle) : @"";
}
NSArray<NSDictionary *> *LGPrefsSurfaceItems(NSString *identifier) {
    return LGItemsForSurface(LGFindSurface(identifier));
}
static NSArray<NSDictionary *> *LGSurfacesPageItems(void) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray arrayWithObject:LGScaleBudgetSetting()];
    NSMutableArray<NSDictionary *> *links = [NSMutableArray array];
    void (^addLinksByTitle)(void) = ^{
        [links sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"title"] localizedCaseInsensitiveCompare:b[@"title"]]; }];
        [items addObjectsFromArray:links];
        [links removeAllObjects];
    };
    for (size_t i = 0; i < kLGSurfaceCount; i++) {
        const LGSurface *surface = &kLGSurfaces[i];
        if (!surface->identifier) {
            addLinksByTitle();
            [items addObject:LGSectionSetting(surface->title, surface->subtitle)];
        } else if (!surface->subtitle) {
            [links addObject:@{@"type" : @"nav", @"title" : LGLocalized(surface->title), @"surface_identifier" : surface->identifier}];
        }
    }
    addLinksByTitle();
    return items;
}
// everything export/import/reset touches, minus more options and custom views
NSArray<NSDictionary *> *LGAllSurfaceItems(void) {
    NSMutableArray<NSDictionary *> *all = [NSMutableArray arrayWithObjects:
        LGSwitchSetting(@"Global.Enabled", @"prefs.control.enabled", @"prefs.subtitle.global_enabled", LGDefaultGlobalEnabled),
        LGLiquiditySetting(), LGScaleBudgetSetting(), nil];
    for (size_t i = 0; i < kLGSurfaceCount; i++)
        if (kLGSurfaces[i].identifier && !kLGSurfaces[i].subtitle) [all addObjectsFromArray:LGItemsForSurface(&kLGSurfaces[i])];
    return all;
}
