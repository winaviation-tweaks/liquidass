#import "../Shared/LGSharedDefs.h"
#import "LGPrefs.h"
#import <notify.h>
NSString *const kLGPrefsUIRefreshNotification = @"LGPrefsUIRefreshNotification";
NSString *const kLGPrefsPendingChangedNotification = @"LGPrefsPendingChangedNotification";
NSString *const kLGPrefsPendingDiscardedNotification = @"LGPrefsPendingDiscardedNotification";
NSString *const kLGPrefsLanguageChangedNotification = @"LGPrefsLanguageChangedNotification";
NSString *const kLGPrefsLanguageKey = @"LGPrefsLanguage";
static NSString *const kLGDynamicDefaultPrefix = @"__dynamic_default.";
static NSMutableDictionary<NSString *, id> *sLGPendingPreferences;
static NSMutableSet<NSString *> *sLGPendingPreferenceRemovals;
__attribute__((constructor)) static void LGPrefsDataInit(void) {
    sLGPendingPreferences = [NSMutableDictionary new];
    sLGPendingPreferenceRemovals = [NSMutableSet new];
}
static void LGPost(NSString *name) {
    [NSNotificationCenter.defaultCenter postNotificationName:name object:nil];
}
Class LGPrefsSwitchClass(void) {
    return NSClassFromString(@"LGPrefsLiquidSwitch") ?: [UISwitch class];
}
Class LGPrefsSliderClass(void) {
    return NSClassFromString(@"LGPrefsLiquidSlider") ?: [UISlider class];
}
void LGObservePrefsNotifications(id target) {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:target selector:@selector(handlePrefsUIRefresh:) name:kLGPrefsUIRefreshNotification object:nil];
    [center addObserver:target selector:@selector(handlePendingPreferencesChanged:) name:kLGPrefsPendingChangedNotification object:nil];
    [center addObserver:target selector:@selector(handlePendingPreferencesDiscarded:) name:kLGPrefsPendingDiscardedNotification object:nil];
}

#pragma mark - Language

static NSBundle *LGPrefsBundle(void) {
    return [NSBundle bundleForClass:[LGPRootListController class]];
}
static NSString *LGNormalizeLanguageCode(NSString *code) {
    if (!code.length || [code isEqualToString:@"Base"]) return nil;
    NSString *canonical = [NSLocale canonicalLanguageIdentifierFromString:code] ?: code;
    if ([canonical hasPrefix:@"he"] || [canonical hasPrefix:@"iw"]) return @"he";
    return [code isEqualToString:@"English"] || [canonical isEqualToString:@"en"] ? @"en" : code;
}
NSString *LGCurrentPrefsLanguageCode(void) {
    NSString *chosen = LGNormalizeLanguageCode([NSUserDefaults.standardUserDefaults stringForKey:kLGPrefsLanguageKey]);
    if (chosen) return chosen;
    for (NSString *preferred in NSLocale.preferredLanguages)
        if ([LGNormalizeLanguageCode(preferred) isEqualToString:@"he"]) return @"he";
    return @"en";
}
void LGSetCurrentPrefsLanguageCode(NSString *languageCode) {
    [NSUserDefaults.standardUserDefaults setObject:LGNormalizeLanguageCode(languageCode) forKey:kLGPrefsLanguageKey];
    [NSUserDefaults.standardUserDefaults synchronize];
    LGPost(kLGPrefsLanguageChangedNotification);
}
static NSBundle *LGActiveLocalizationBundle(void) {
    NSBundle *base = LGPrefsBundle();
    NSString *code = LGCurrentPrefsLanguageCode();
    if ([code isEqualToString:@"en"]) return base;
    for (NSString *folder in [code isEqualToString:@"he"] ? @[ @"he", @"iw" ] : @[ code ]) {
        NSBundle *bundle = [NSBundle bundleWithPath:[base.bundlePath stringByAppendingPathComponent:[folder stringByAppendingString:@".lproj"]]];
        if (bundle) return bundle;
    }
    return base;
}
NSString *LGLocalized(NSString *key) {
    NSString *localized = [LGActiveLocalizationBundle() localizedStringForKey:key value:key table:nil];
    if (localized.length && ![localized isEqualToString:key]) return localized;
    return [LGPrefsBundle() localizedStringForKey:key value:key table:nil];
}
NSString *LGPrefsAppName(void) {
    return LGLocalized(@"prefs.app_name");
}
static NSString *LGDisplayNameForLanguageCode(NSString *code) {
    if ([code isEqualToString:@"en"]) return @"English";
    if ([code isEqualToString:@"he"]) return @"עברית (Hebrew)";
    NSLocale *locale = NSLocale.currentLocale;
    NSString *identifier = [NSLocale canonicalLocaleIdentifierFromString:code];
    NSString *name = [locale displayNameForKey:NSLocaleIdentifier value:identifier];
    if (!name.length) name = [locale localizedStringForLanguageCode:[NSLocale componentsFromLocaleIdentifier:identifier][NSLocaleLanguageCode] ?: code];
    return name.length ? name : code;
}
static NSArray<NSDictionary *> *LGAvailableLanguageChoices(void) {
    static NSArray<NSDictionary *> *choices;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSBundle *bundle = LGPrefsBundle();
        NSMutableArray<NSString *> *found = [bundle.localizations mutableCopy];
        for (NSString *item in [NSFileManager.defaultManager contentsOfDirectoryAtPath:bundle.bundlePath error:nil])
            if ([item.pathExtension isEqualToString:@"lproj"]) [found addObject:item.stringByDeletingPathExtension];
        NSMutableOrderedSet<NSString *> *codes = [NSMutableOrderedSet orderedSetWithObject:@"en"];
        for (NSString *name in found) {
            NSString *code = LGNormalizeLanguageCode(name);
            if (code) [codes addObject:code];
        }
        NSMutableArray<NSDictionary *> *sorted = [NSMutableArray array];
        for (NSString *code in codes) [sorted addObject:@{@"value" : code, @"title" : LGDisplayNameForLanguageCode(code)}];
        [sorted sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            if ([a[@"value"] isEqualToString:@"en"]) return NSOrderedAscending;
            if ([b[@"value"] isEqualToString:@"en"]) return NSOrderedDescending;
            return [a[@"title"] localizedCaseInsensitiveCompare:b[@"title"]];
        }];
        choices = sorted;
    });
    return choices;
}

#pragma mark - Reading and staging

BOOL LGHasPendingPreferences(void) {
    return sLGPendingPreferences.count > 0 || sLGPendingPreferenceRemovals.count > 0;
}
void LGDiscardPendingPreferences(void) {
    [sLGPendingPreferences removeAllObjects];
    [sLGPendingPreferenceRemovals removeAllObjects];
    LGPost(kLGPrefsPendingChangedNotification);
    LGPost(kLGPrefsPendingDiscardedNotification);
}
void LGForceSynchronizePreferencesWithCompletion(void (^completion)(NSError *error)) {
    NSDictionary *values = sLGPendingPreferences.copy;
    NSArray *removals = sLGPendingPreferenceRemovals.allObjects;
    if (!values.count && !removals.count) {
        if (completion) completion(nil);
        return;
    }
    NSError *saveError = nil;
    BOOL saved = LGPerformPreferencesTransaction(^BOOL(NSError **error) { return LGCommitPreferencesLocked(values, removals, error); }, &saveError);
    LGLog(@"[prefs-apply] committed=%d error=%@", saved, saveError);
    if (!saved) {
        if (completion) completion(saveError ?: [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil]);
        return;
    }
    [sLGPendingPreferences removeAllObjects];
    [sLGPendingPreferenceRemovals removeAllObjects];
    LGPost(kLGPrefsPendingChangedNotification);
    BOOL (^changed)(NSString *) = ^BOOL(NSString *key) { return values[key] || [removals containsObject:key]; };
    notify_post(LGPrefsChangedNotificationCString);
    if (changed(@"Global.Enabled")) notify_post("dylv.liquidassprefs/RestartAssistiveTouch");
    if (changed(@"Renderer.SpecularType")) notify_post("dylv.liquidglass/SpecularTypeChanged");
    if (completion) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ completion(nil); });
}
NSNumber *LGReadPreference(NSString *key, NSNumber *fallback) {
    id obj = LGReadPreferenceObject(key, fallback);
    return [obj isKindOfClass:[NSNumber class]] ? obj : fallback;
}
id LGReadPreferenceObject(NSString *key, id fallback) {
    if (sLGPendingPreferences[key]) return sLGPendingPreferences[key];
    if ([sLGPendingPreferenceRemovals containsObject:key]) return fallback;
#if TARGET_OS_SIMULATOR
    id value = [NSDictionary dictionaryWithContentsOfFile:LGPreferencesPath()][key];
#else
    id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)LGPrefsDomain));
#endif
    return value ?: fallback;
}
// api rules remember what the user changed
static void LGMarkCustomViewPreferenceOverride(NSString *key) {
    NSArray<NSString *> *parts = [key componentsSeparatedByString:@"."];
    if (![key hasPrefix:@"CustomViews.Rule."] || parts.count != 4 || !parts[2].length || [parts[3] hasPrefix:@"API"]) return;
    NSString *base = [@"CustomViews.Rule." stringByAppendingString:parts[2]];
    if (![LGReadPreferenceObject([base stringByAppendingString:@".APIManaged"], @NO) boolValue]) return;
    NSString *overridesKey = [base stringByAppendingString:@".APIUserOverrides"];
    NSMutableOrderedSet<NSString *> *overrides = [NSMutableOrderedSet orderedSet];
    for (id override in LGReadPreferenceObject(overridesKey, @[]))
        if ([override isKindOfClass:NSString.class]) [overrides addObject:override];
    [overrides addObject:parts[3]];
    sLGPendingPreferences[overridesKey] = overrides.array;
    [sLGPendingPreferenceRemovals removeObject:overridesKey];
}
// nil = remove
static void LGStagePreference(NSString *key, id value) {
    if (!key.length) return;
    BOOL hadPendingPreferences = LGHasPendingPreferences();
    LGMarkCustomViewPreferenceOverride(key);
    sLGPendingPreferences[key] = value;
    if (value) [sLGPendingPreferenceRemovals removeObject:key];
    else [sLGPendingPreferenceRemovals addObject:key];
    LGLog(@"[prefs-pending] staged %@=%@", key, value ?: @"(removed)");
    if (!hadPendingPreferences) LGPost(kLGPrefsPendingChangedNotification);
}
void LGWritePreferenceObject(NSString *key, id value) {
    if (value) LGStagePreference(key, value);
}
void LGRemovePreference(NSString *key) {
    LGStagePreference(key, nil);
}

#pragma mark - Building items. Titles and subtitles are localization keys.

static NSString *LGText(NSString *key) {
    return key.length ? LGLocalized(key) : @"";
}
NSDictionary *LGSwitchSetting(NSString *key, NSString *title, NSString *subtitle, BOOL fallback) {
    return @{@"type" : @"switch", @"key" : key, @"title" : LGText(title), @"subtitle" : LGText(subtitle), @"default" : @(fallback)};
}
NSDictionary *LGSectionSetting(NSString *title, NSString *subtitle) {
    return @{@"type" : @"section", @"title" : LGText(title), @"subtitle" : LGText(subtitle)};
}
static NSDictionary *LGNavSetting(NSString *title, NSString *subtitle, NSString *action) {
    return @{@"type" : @"nav", @"title" : LGText(title), @"subtitle" : LGText(subtitle), @"action" : action};
}
static NSDictionary *LGKeyedNavSetting(NSString *key, NSString *title, NSString *subtitle, NSString *action) {
    return @{@"type" : @"nav", @"key" : key, @"title" : LGText(title), @"subtitle" : LGText(subtitle), @"action" : action, @"default" : @""};
}
static NSDictionary *LGChoice(NSString *value, NSString *title) {
    return @{@"value" : value, @"title" : LGText(title)};
}
NSDictionary *LGSliderSetting(NSString *key, NSString *title, NSString *subtitle, CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals) {
    return @{@"type" : @"slider", @"key" : key, @"title" : LGText(title), @"subtitle" : LGText(subtitle), @"default" : @(fallback), @"min" : @(min), @"max" : @(max), @"decimals" : @(decimals)};
}
static NSDictionary *LGColorSetting(NSString *key, NSString *title, NSString *subtitle, NSString *fallback) {
    return @{@"type" : @"color", @"key" : key, @"title" : LGText(title), @"subtitle" : LGText(subtitle), @"default" : fallback};
}
static NSDictionary *LGStringSetting(NSString *key, NSString *title, NSString *subtitle, NSString *placeholder) {
    return @{@"type" : @"string", @"key" : key, @"title" : LGText(title), @"subtitle" : LGText(subtitle), @"default" : @"", @"placeholder" : placeholder};
}
// for settings that depend on another one
static NSDictionary *LGItemWith(NSDictionary *item, NSDictionary *extra) {
    NSMutableDictionary *copy = [item mutableCopy];
    [copy addEntriesFromDictionary:extra];
    return copy;
}
static NSArray<NSDictionary *> *LGItemsWith(NSArray<NSDictionary *> *items, NSDictionary *extra) {
    NSMutableArray<NSDictionary *> *copies = [NSMutableArray array];
    for (NSDictionary *item in items) [copies addObject:LGItemWith(item, extra)];
    return copies;
}
static NSDictionary *LGEnabledBy(NSString *key) {
    return @{@"enabled_key" : key, @"enabled_default" : @YES};
}
// turns the rest of the panel on/off
static NSDictionary *LGPanelSwitchSetting(NSString *key, NSString *title, NSString *subtitle, BOOL fallback) {
    return LGItemWith(LGSwitchSetting(key, title, subtitle, fallback), @{@"controls_following_panel" : @YES});
}
static NSArray<NSDictionary *> *LGItemList(NSArray *parts) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    for (id part in parts) {
        if ([part isKindOfClass:NSArray.class]) [items addObjectsFromArray:part];
        else [items addObject:part];
    }
    return items;
}
NSString *LGFormatSliderValue(CGFloat value, NSInteger decimals) {
    return [NSString stringWithFormat:@"%.*f", (int)decimals, value];
}
BOOL LGPrefsItemIsVisible(NSDictionary *item) {
    NSString *visibleKey = item[@"visible_key"];
    NSArray *visibleValues = item[@"visible_values"];
    if (!visibleKey.length || visibleValues.count == 0) return YES;
    id fallback = item[@"visible_default"];
    id storedValue = LGReadPreferenceObject(visibleKey, fallback);
    NSString *currentValue = nil;
    if ([storedValue isKindOfClass:NSString.class]) {
        currentValue = storedValue;
    } else if ([storedValue respondsToSelector:@selector(stringValue)]) {
        currentValue = [storedValue stringValue];
    } else if ([storedValue respondsToSelector:@selector(description)]) {
        currentValue = [storedValue description];
    }
    if (!currentValue.length && [fallback isKindOfClass:NSString.class]) { currentValue = fallback; }
    return currentValue.length && [visibleValues containsObject:currentValue];
}

#pragma mark - Glass settings for one host

static BOOL LGDockDefaultsToNoSpecular(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (!window.isKeyWindow) continue;
            return window.safeAreaInsets.top <= 20.0 && window.safeAreaInsets.bottom <= 0.0;
        }
    }
    return NO;
}
static NSDictionary *LGGlassSlider(NSString *prefix, NSString *field, NSString *title, NSString *subtitle, CGFloat fallback, NSInteger decimals) {
    NSArray<NSNumber *> *range = LGGlassParameterRange(field, nil);
    return LGSliderSetting([prefix stringByAppendingFormat:@".%@", field], title, subtitle, fallback, range[0].doubleValue, range[1].doubleValue, decimals);
}
// slider with its own switch
static NSDictionary *LGGlassToggleSlider(NSDictionary *slider, NSString *toggleKey, BOOL enabled) {
    return LGItemWith(slider, @{@"type" : @"scale_override", @"toggle_key" : toggleKey, @"keys" : @[ toggleKey ], @"toggle_default" : @(enabled)});
}
static NSArray<NSDictionary *> *LGRendererItemsForHostAndPreferencePrefix(NSString *hostPrefix, NSString *prefix) {
    const LGHostDefinition *host = LGHostDefinitionForPreferencePrefix(hostPrefix.UTF8String);
    if (!host) return @[];
    NSString * (^key)(NSString *) = ^NSString *(NSString *field) { return [prefix stringByAppendingFormat:@".%@", field]; };
    BOOL (^is)(NSString *) = ^BOOL(NSString *name) { return [hostPrefix isEqualToString:name]; };
    BOOL prefsControl = [hostPrefix hasPrefix:@"Prefs"];
    BOOL scaled = prefsControl || [@[ @"Clock", @"TextLoupe", @"CoverSheet", @"TabBar", @"TabBarSelection" ] containsObject:hostPrefix];
    NSString *specular = is(@"CoverSheet") || (is(@"Dock") && LGDockDefaultsToNoSpecular()) ? @"none" : host->specularOpacity <= 0.001 ? @"border" : @"glass";
    NSArray<NSNumber *> *dispersionRange = LGGlassParameterRange(@"DispersionStrength", hostPrefix);
    NSMutableArray<NSDictionary *> *items = [NSMutableArray arrayWithArray:@[
        LGPanelSwitchSetting(key(@"Enabled"), @"prefs.control.enabled", @"prefs.subtitle.enabled", !is(@"AppIcons")),
        LGGlassToggleSlider(LGGlassSlider(prefix, @"CustomScale", @"prefs.control.force_custom_scale", @"prefs.subtitle.force_custom_scale", prefsControl ? 1.50 : 1.00, 2),
                            key(@"CustomScaleEnabled"), scaled),
        LGGlassSlider(prefix, @"BezelWidth", @"prefs.control.bezel_width", @"prefs.subtitle.bezel_width", is(@"CoverSheet") ? LGDefaultDisplayBezelWidth() : host->bezelWidthPoints, 1),
        LGGlassSlider(prefix, @"GlassThickness", @"prefs.control.glass_thickness", @"prefs.subtitle.glass_thickness", host->glassThickness, 1),
        LGGlassSlider(prefix, @"RefractionScale", @"prefs.control.refraction", @"prefs.subtitle.refraction", host->refractionScale, 2),
        LGGlassSlider(prefix, @"RefractiveIndex", @"prefs.control.refractive_index", @"prefs.subtitle.refractive_index", host->refractiveIndex, 2),
        LGGlassToggleSlider(LGSliderSetting(key(@"DispersionStrength"), @"prefs.control.chromatic_dispersion", @"prefs.subtitle.chromatic_dispersion", host->dispersionStrength,
                                            dispersionRange[0].doubleValue, dispersionRange[1].doubleValue, 1),
                            key(@"DispersionEnabled"), is(@"QuickActions") ? LGDefaultQuickActionsDispersionEnabled : host->dispersionStrength > 0.001f),
        @{
            @"type" : @"segmented",
            @"key" : key(@"SpecularMode"),
            @"keys" : @[ key(@"SpecularEnabled") ],
            @"legacy_key" : key(@"SpecularEnabled"),
            @"title" : LGLocalized(@"prefs.control.specular"),
            @"subtitle" : LGLocalized(@"prefs.subtitle.specular"),
            @"default" : specular,
            @"choices" : @[ LGChoice(@"none", @"prefs.specular.none"), LGChoice(@"border", @"prefs.specular.border"), LGChoice(@"glass", @"prefs.specular.glass") ],
        },
        LGGlassSlider(prefix, @"Blur", @"prefs.control.blur", @"prefs.subtitle.blur", host->blur, 1),
    ]];
    // ios 16+ has its own color picker
    if (!is(@"AssistiveTouch") && !(is(@"Clock") && LGOSMajorVersion() >= 16)) {
        [items addObject:LGColorSetting(key(@"LightTintColor"), @"prefs.control.light_tint_color", @"prefs.subtitle.light_tint_color", @(host->lightTintHex))];
        [items addObject:LGColorSetting(key(@"DarkTintColor"), @"prefs.control.dark_tint_color", @"prefs.subtitle.dark_tint_color", @(host->darkTintHex))];
    }
    if (is(@"CoverSheet"))
        [items insertObject:LGSliderSetting(key(@"CornerRadius"), @"prefs.control.corner_radius", @"prefs.subtitle.corner_radius", LGReadPreference(key(@"CornerRadius"), @(LGDefaultDisplayCornerRadius())).doubleValue, 0.0, 200.0, 1) atIndex:2];
    if (is(@"Notification"))
        [items addObject:LGItemWith(@{
            @"type" : @"menu",
            @"key" : key(@"LabelColor"),
            @"title" : LGLocalized(@"prefs.notification.label_color.title"),
            @"subtitle" : LGLocalized(@"prefs.notification.label_color.subtitle"),
            @"default" : @"white",
            @"choices" : @[ LGChoice(@"white", @"prefs.color.white"), LGChoice(@"black", @"prefs.color.black") ],
        }, LGEnabledBy(@"Notification.Enabled"))];
    return items;
}
NSArray<NSDictionary *> *LGRendererItemsForHostPrefix(NSString *prefix) {
    return LGRendererItemsForHostAndPreferencePrefix(prefix, prefix);
}
// skips the enable switch
static NSArray<NSDictionary *> *LGRendererItemsWithoutSwitch(NSString *hostPrefix, NSString *prefix) {
    NSArray<NSDictionary *> *items = LGRendererItemsForHostAndPreferencePrefix(hostPrefix, prefix);
    return items.count ? [items subarrayWithRange:NSMakeRange(1, items.count - 1)] : items;
}

#pragma mark - Pages with their own list

NSDictionary *LGScaleBudgetSetting(void) {
    return LGSliderSetting(@"Global.ScaleBudget", @"prefs.control.scale_budget", @"prefs.subtitle.scale_budget", 8000.0, 1000.0, 32000.0, 0);
}
NSDictionary *LGLiquiditySetting(void) {
    return LGSliderSetting(@"Global.Liquidity", @"prefs.control.liquidity", @"prefs.subtitle.liquidity", 0.7, 0.1, 2.0, 2);
}
NSArray<NSDictionary *> *LGKeyboardItems(void) {
    return LGItemList(@[
        LGRendererItemsForHostPrefix(@"Keyboard"),
        LGItemsWith(@[
            LGSwitchSetting(@"Keyboard.CustomFont.Enabled", @"prefs.control.keyboard_custom_font", @"prefs.subtitle.keyboard_custom_font", YES),
            LGSectionSetting(@"prefs.section.keyboard_geometry.title", @"prefs.section.keyboard_geometry.subtitle"),
            LGSliderSetting(@"Keyboard.CornerRadius", @"prefs.control.corner_radius", @"prefs.subtitle.corner_radius", LGKeyboardDefaultCornerRadius, 0.0, 60.0, 1),
            LGSliderSetting(@"Keyboard.KeyRadius", @"prefs.control.keyboard_key_radius", @"prefs.subtitle.keyboard_key_radius", LGKeyboardDefaultKeyRadius, 0.0, 23.0, 1),
            LGSliderSetting(@"Keyboard.Overhang", @"prefs.control.keyboard_overhang", @"prefs.subtitle.keyboard_overhang", LGKeyboardDefaultOverhang, 0.0, 60.0, 1),
        ], LGEnabledBy(@"Keyboard.Enabled")),
    ]);
}
NSArray<NSDictionary *> *LGAppIconItems(void) {
    return LGItemList(@[ LGSectionSetting(@"prefs.section.app_icons.title", nil), LGRendererItemsForHostPrefix(@"AppIcons") ]);
}
NSArray<NSDictionary *> *LGControlCenterItems(void) {
    return LGItemList(@[
        LGRendererItemsForHostPrefix(@"ControlCenter"),
        LGSectionSetting(@"prefs.section.control_center_fullscreen.title", nil),
        LGItemsWith(@[
            LGSliderSetting(@"ControlCenter.FullscreenBackdropBlurRadius", @"prefs.control_center.fullscreen_backdrop_blur_radius.title", @"prefs.control_center.fullscreen_backdrop_blur_radius.subtitle", 8.0, 0.0, 50.0, 1),
            LGColorSetting(@"ControlCenter.FullscreenBackdropDimColor", @"prefs.control_center.fullscreen_backdrop_dim_color.title", @"prefs.control_center.fullscreen_backdrop_dim_color.subtitle", @"#00000099"),
        ], LGEnabledBy(@"ControlCenter.Enabled")),
    ]);
}
NSArray<NSDictionary *> *LGClockItems(void) {
    NSInteger maximumFPS = LGMainScreen().maximumFramesPerSecond;
    NSMutableArray<NSDictionary *> *rendererItems = [LGRendererItemsForHostPrefix(@"Clock") mutableCopy];
    [rendererItems filterUsingPredicate:[NSPredicate predicateWithFormat:@"key != 'Clock.SpecularMode'"]];
    return LGItemList(@[
        LGSliderSetting(@"Clock.FPS", @"prefs.control.clock_fps_limit", @"prefs.subtitle.clock_fps_limit", maximumFPS, 1.0, maximumFPS, 0),
        rendererItems,
        LGSectionSetting(@"prefs.section.lockscreen_date_label.title", @"prefs.section.lockscreen_date_label.subtitle"),
        LGPanelSwitchSetting(@"Lockscreen.Clock.DateFormat.Enabled", @"prefs.control.date_format_enabled", @"prefs.subtitle.date_format_enabled", YES),
        LGItemWith(LGStringSetting(@"Lockscreen.Clock.DateFormat.Format", @"prefs.control.date_format", @"prefs.subtitle.date_format", @"EEE MMM d"), LGEnabledBy(@"Lockscreen.Clock.DateFormat.Enabled")),
    ]);
}
NSArray<NSDictionary *> *LGTabBarItems(void) {
    return LGItemList(@[
        LGKeyedNavSetting(@"TabBar.Exclusions", @"prefs.tab_bar.exclusions.title", @"prefs.tab_bar.exclusions.subtitle", @"editTabBarExclusions"),
        LGSectionSetting(@"prefs.surface.tab_bar.title", nil),
        LGRendererItemsForHostPrefix(@"TabBar"),
        LGSectionSetting(@"prefs.surface.tab_bar_selection.title", nil),
        LGItemsWith(LGRendererItemsForHostPrefix(@"TabBarSelection"), LGEnabledBy(@"TabBar.Enabled")),
    ]);
}
NSArray<NSDictionary *> *LGNavigationBarItems(void) {
    return LGItemList(@[
        LGKeyedNavSetting(@"NavigationBar.Exclusions", @"prefs.navigation_bar.exclusions.title", @"prefs.navigation_bar.exclusions.subtitle", @"editNavigationBarExclusions"),
        LGSectionSetting(@"prefs.navigation_bar.top_fade.section", nil),
        LGSwitchSetting(@"NavigationBar.TopFade.Enabled", @"prefs.navigation_bar.top_fade.title", @"prefs.navigation_bar.top_fade.subtitle", YES),
        LGSectionSetting(@"prefs.navigation_bar.text_buttons.section", @"prefs.navigation_bar.text_buttons.subtitle"),
        LGRendererItemsForHostPrefix(@"PrefsButton"),
    ]);
}
NSArray<NSDictionary *> *LGWidgetItems(void) {
    return LGItemList(@[
        LGRendererItemsForHostPrefix(@"Widgets"),
        LGSectionSetting(@"prefs.section.widgets_rwb.title", nil),
        LGPanelSwitchSetting(@"RWB.Enabled", @"prefs.widgets.use_rwb.title", @"prefs.widgets.use_rwb.subtitle", YES),
        LGKeyedNavSetting(@"RWB.ThirdPartyBundleIDs", @"prefs.misc.rwb_third_party.title", @"prefs.misc.rwb_third_party.subtitle", @"editThirdPartyAppRWB"),
    ]);
}
static NSArray<NSDictionary *> *LGGlobalControlItems(NSString *key, NSString *host, NSString *title, NSString *subtitle) {
    return LGItemList(@[ LGSectionSetting(title, subtitle), LGPanelSwitchSetting(key, @"prefs.control.enabled", subtitle, YES), LGRendererItemsWithoutSwitch(host, host) ]);
}
NSArray<NSDictionary *> *LGGlobalControlsItems(void) {
    return LGItemList(@[
        LGKeyedNavSetting(@"GlobalControls.Exclusions", @"prefs.global_controls.exclusions.title", @"prefs.global_controls.exclusions.subtitle", @"editGlobalControlsExclusions"),
        LGGlobalControlItems(@"GlobalControls.Switches.Enabled", @"PrefsSwitch", @"prefs.global_controls.switches.title", @"prefs.global_controls.switches.subtitle"),
        LGGlobalControlItems(@"GlobalControls.Sliders.Enabled", @"PrefsSlider", @"prefs.global_controls.sliders.title", @"prefs.global_controls.sliders.subtitle"),
        LGGlobalControlItems(@"GlobalControls.Segmented.Enabled", @"PrefsSegment", @"prefs.global_controls.segmented.title", @"prefs.global_controls.segmented.subtitle"),
    ]);
}
NSArray<NSDictionary *> *LGPrefsSettingsItems(void) {
    return @[
        @{@"type" : @"menu", @"key" : kLGPrefsLanguageKey, @"title" : LGLocalized(@"prefs.misc.language.title"), @"subtitle" : @"", @"default" : @"en", @"choices" : LGAvailableLanguageChoices()},
        @{@"type" : @"section", @"title" : @"", @"subtitle" : @"", @"height" : @2.0, @"after_spacing" : @0.0},
        @{@"type" : @"about_content"},
    ];
}
NSArray<NSDictionary *> *LGMoreOptionsItems(void) {
    return LGItemList(@[
        LGSectionSetting(@"prefs.misc.options_section.title", @"prefs.misc.options_section.subtitle"),
        @{
            @"type" : @"segmented",
            @"key" : @"Renderer.SpecularType",
            @"reload_on_change" : @YES,
            @"title" : LGLocalized(@"prefs.control.specular_type"),
            @"default" : LGDefaultSpecularType,
            @"choices" : @[ LGChoice(@"ios26", @"prefs.specular.ios26"), LGChoice(@"ios27", @"prefs.specular.ios27") ],
        },
        LGSliderSetting(@"Specular.Brightness", @"prefs.control.specular_brightness", @"prefs.subtitle.specular_brightness", 1.0, 0.0, 2.0, 2),
        @{
            @"type" : @"segmented",
            @"key" : @"Battery.IconStyle",
            @"title" : LGLocalized(@"prefs.control.battery_icon"),
            @"default" : @"ios26",
            @"choices" : @[ LGChoice(@"stock", @"prefs.battery.stock"), LGChoice(@"ios26", @"iOS 26"), LGChoice(@"ios27", @"iOS 27") ],
        },
        @{@"type" : @"nav", @"title" : LGLocalized(@"prefs.custom_views.title"), @"subtitle" : LGLocalized(@"prefs.custom_views.subtitle"), @"surface_identifier" : LGPrefsSurfaceCustomViews},
        LGItemWith(LGSwitchSetting(@"SettingsControls.Enabled", @"prefs.misc.settings_controls.title", @"prefs.misc.settings_controls.subtitle", YES), LGEnabledBy(@"Global.Enabled")),
        LGItemsWith(@[
            LGSectionSetting(@"prefs.section.motion_highlights.title", @"prefs.section.motion_highlights.subtitle"),
            LGSwitchSetting(@"Specular.Motion.Enabled", @"prefs.control.motion_highlights", @"prefs.subtitle.motion_highlights", NO),
            LGSliderSetting(@"Specular.Motion.Sensitivity", @"prefs.control.motion_highlights_sensitivity", @"prefs.subtitle.motion_highlights_sensitivity", 2.0, 0.0, 8.0, 2),
        ], @{@"visible_key" : @"Renderer.SpecularType", @"visible_values" : @[ @"ios26" ], @"visible_default" : LGDefaultSpecularType}),
        LGSectionSetting(nil, nil),
        LGSectionSetting(@"prefs.misc.import_export_section.title", @"prefs.misc.import_export_section.subtitle"),
        LGNavSetting(@"prefs.misc.export_prefs.title", @"prefs.misc.export_prefs.subtitle", @"exportPreferences"),
        LGNavSetting(@"prefs.misc.import_prefs.title", @"prefs.misc.import_prefs.subtitle", @"importPreferences"),
        LGSectionSetting(@"prefs.misc.logging_section.title", nil),
        LGSwitchSetting(@"Debug.Logging.Enabled", @"prefs.misc.debug_logging.title", @"prefs.misc.debug_logging.subtitle", NO),
        LGNavSetting(@"prefs.misc.export_logs.title", nil, @"exportLogs:"),
    ]);
}

#pragma mark - Custom view rules

static NSString *LGRuleKey(NSString *ruleID, NSString *field) {
    return [NSString stringWithFormat:@"CustomViews.Rule.%@.%@", ruleID ?: @"", field];
}
NSArray<NSDictionary *> *LGCustomViewsItems(void) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray arrayWithArray:@[
        LGSectionSetting(@"prefs.custom_views.general.title", @"prefs.custom_views.general.subtitle"),
        LGSwitchSetting(@"CustomViews.Enabled", @"prefs.control.enabled", @"prefs.custom_views.enabled.subtitle", NO),
        LGSectionSetting(nil, nil),
        LGNavSetting(@"prefs.custom_views.add_rule.title", @"prefs.custom_views.add_rule.subtitle", @"addCustomViewRule:"),
    ]];
    long index = 0;
    for (NSString *ruleID in LGCustomViewRuleIDs()) {
        if ([LGReadPreferenceObject(LGRuleKey(ruleID, @"APIHiddenFromPrefs"), @NO) boolValue]) continue;
        index++;
        NSString *name = LGReadPreferenceObject(LGRuleKey(ruleID, @"Name"), @"");
        NSString *target = LGReadPreferenceObject(LGRuleKey(ruleID, @"TargetClass"), @"");
        [items addObject:@{
            @"type" : @"nav",
            @"title" : name.length ? name : [NSString stringWithFormat:LGLocalized(@"prefs.custom_views.rule_format"), index],
            @"subtitle" : target.length ? target : LGLocalized(@"prefs.custom_views.rule_empty.subtitle"),
            @"action" : @"openCustomViewRule:",
            @"rule_id" : ruleID,
        }];
    }
    return items;
}
NSArray<NSString *> *LGCustomViewRuleIDs(void) {
    id stored = LGReadPreferenceObject(@"CustomViews.RuleIDs", @[]);
    if (![stored isKindOfClass:NSArray.class]) return @[];
    NSMutableOrderedSet<NSString *> *ids = [NSMutableOrderedSet orderedSet];
    for (id value in stored) {
        if (![value isKindOfClass:NSString.class]) continue;
        NSString *ruleID = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (ruleID.length) [ids addObject:ruleID];
    }
    return ids.array;
}
NSString *LGCreateCustomViewRule(void) {
    NSString *ruleID = NSUUID.UUID.UUIDString.lowercaseString;
    NSArray<NSString *> *ids = [LGCustomViewRuleIDs() arrayByAddingObject:ruleID];
    LGWritePreferenceObject(@"CustomViews.RuleIDs", ids);
    LGWritePreferenceObject(LGRuleKey(ruleID, @"Enabled"), @YES);
    LGWritePreferenceObject(LGRuleKey(ruleID, @"Name"), [NSString stringWithFormat:LGLocalized(@"prefs.custom_views.rule_format"), (long)ids.count]);
    return ruleID;
}
void LGDeleteCustomViewRule(NSString *ruleID) {
    if (!ruleID.length || [LGReadPreferenceObject(LGRuleKey(ruleID, @"APINonRemovable"), @NO) boolValue]) return;
    NSMutableArray<NSString *> *ids = [LGCustomViewRuleIDs() mutableCopy];
    [ids removeObject:ruleID];
    LGWritePreferenceObject(@"CustomViews.RuleIDs", ids);
    for (NSString *key in LGCustomViewRuleKeys(ruleID)) LGRemovePreference(key);
}
NSArray<NSString *> *LGAllCustomViewPreferenceKeys(void) {
    NSMutableArray<NSString *> *keys = [NSMutableArray arrayWithObjects:@"CustomViews.Enabled", @"CustomViews.RuleIDs", nil];
    for (NSString *ruleID in LGCustomViewRuleIDs()) [keys addObjectsFromArray:LGCustomViewRuleKeys(ruleID)];
    return keys;
}
NSArray<NSDictionary *> *LGCustomViewRuleItems(NSString *ruleID) {
    NSString *prefix = [@"CustomViews.Rule." stringByAppendingString:ruleID ?: @""];
    BOOL removable = ![LGReadPreferenceObject(LGRuleKey(ruleID, @"APINonRemovable"), @NO) boolValue];
    return LGItemList(@[
        LGStringSetting(LGRuleKey(ruleID, @"Name"), @"prefs.custom_views.rule_name.title", @"prefs.custom_views.rule_name.subtitle", LGLocalized(@"prefs.custom_views.rule_name.placeholder")),
        LGSwitchSetting(LGRuleKey(ruleID, @"Enabled"), @"prefs.control.enabled", @"prefs.custom_views.rule_enabled.subtitle", YES),
        LGSectionSetting(@"prefs.custom_views.class_filters.title", @"prefs.custom_views.class_filters.subtitle"),
        LGStringSetting(LGRuleKey(ruleID, @"TargetClass"), @"prefs.custom_views.target_class.title", nil, @"MTMaterialView"),
        LGStringSetting(LGRuleKey(ruleID, @"ParentClass"), @"prefs.custom_views.parent_class.title", nil, @""),
        LGStringSetting(LGRuleKey(ruleID, @"GrandparentClass"), @"prefs.custom_views.grandparent_class.title", nil, @""),
        LGStringSetting(LGRuleKey(ruleID, @"AncestorClass"), @"prefs.custom_views.ancestor_class.title", nil, @""),
        LGStringSetting(LGRuleKey(ruleID, @"ChildClass"), @"prefs.custom_views.child_class.title", nil, @""),
        LGStringSetting(LGRuleKey(ruleID, @"GrandchildClass"), @"prefs.custom_views.grandchild_class.title", nil, @""),
        LGStringSetting(LGRuleKey(ruleID, @"DescendantClass"), @"prefs.custom_views.descendant_class.title", nil, @""),
        LGStringSetting(LGRuleKey(ruleID, @"SiblingClass"), @"prefs.custom_views.sibling_class.title", nil, @""),
        LGSwitchSetting(LGRuleKey(ruleID, @"ClearBackground"), @"prefs.custom_views.clear_background.title", @"prefs.custom_views.clear_background.subtitle", YES),
        LGSectionSetting(@"prefs.custom_views.appearance.title", @"prefs.custom_views.appearance.subtitle"),
        LGRendererItemsWithoutSwitch(@"CustomViews", prefix),
        removable ? @[ LGSectionSetting(nil, nil), LGNavSetting(@"prefs.custom_views.delete_rule.title", @"prefs.custom_views.delete_rule.subtitle", @"deleteCustomViewRule") ] : @[],
    ]);
}

#pragma mark - Export, import, reset

NSString *LGExportPreferencesJSONString(void) {
    NSMutableDictionary *preferences = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *keys = [LGAllCustomViewPreferenceKeys() mutableCopy];
    for (NSDictionary *item in LGItemList(@[ LGAllSurfaceItems(), LGMoreOptionsItems(), LGPrefsSettingsItems() ])) {
        if (item[@"key"]) [keys addObject:item[@"key"]];
        [keys addObjectsFromArray:item[@"keys"] ?: @[]];
    }
    for (NSString *key in keys) preferences[key] = LGReadPreferenceObject(key, nil);
    NSDictionary *payload = @{@"format" : @"liquidass-prefs", @"version" : @"1", @"preferences" : preferences, @"ui_language" : LGCurrentPrefsLanguageCode()};
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:nil];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}
static BOOL LGImportRuleIDsValid(id value) {
    if (![value isKindOfClass:NSArray.class]) return NO;
    for (id identifier in value)
        if (!LGCustomViewIdentifierIsValid(identifier)) return NO;
    return YES;
}
static BOOL LGImportValueValid(id value, NSDictionary *item) {
    if (value == NSNull.null) return YES;
    NSString *type = item[@"type"];
    if ([type isEqual:@"rule_ids"]) return LGImportRuleIDsValid(value);
    if ([type isEqual:@"list"] || [type isEqual:@"string_array"]) {
        if ([type isEqual:@"list"] && [value isKindOfClass:NSString.class]) return YES;
        if (![value isKindOfClass:NSArray.class]) return NO;
        for (id entry in value)
            if (![entry isKindOfClass:NSString.class]) return NO;
        return YES;
    }
    if ([type isEqual:@"dictionary"]) {
        if (![value isKindOfClass:NSDictionary.class]) return NO;
        return [NSPropertyListSerialization propertyList:value isValidForFormat:NSPropertyListBinaryFormat_v1_0];
    }
    if ([type isEqual:@"switch"] || [item[@"default"] isKindOfClass:NSNumber.class]) {
        if (![value isKindOfClass:NSNumber.class] || !isfinite([value doubleValue])) return NO;
        double number = [value doubleValue];
        if ([type isEqual:@"switch"]) return number == 0 || number == 1;
        if ([value isEqual:item[@"default"]]) return YES;
        return (!item[@"min"] || number >= [item[@"min"] doubleValue]) && (!item[@"max"] || number <= [item[@"max"] doubleValue]);
    }
    if (![value isKindOfClass:NSString.class]) return NO;
    if ([type isEqual:@"color"]) {
        if ([value length] != 9 || ![value hasPrefix:@"#"]) return NO;
        NSCharacterSet *hex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"];
        return [[value substringFromIndex:1] rangeOfCharacterFromSet:hex.invertedSet].location == NSNotFound;
    }
    if (item[@"values"]) return [item[@"values"] containsObject:value];
    if (item[@"choices"]) {
        for (NSDictionary *choice in item[@"choices"])
            if ([choice[@"value"] isEqual:value]) return YES;
        return NO;
    }
    return YES;
}
// known keys only
static NSDictionary *LGImportPreferenceSchema(NSArray<NSString *> *incomingRuleIDs) {
    NSMutableDictionary *schema = [NSMutableDictionary dictionary];
    void (^add)(NSArray<NSDictionary *> *) = ^(NSArray<NSDictionary *> *items) {
        for (NSDictionary *item in items) {
            NSString *key = item[@"key"];
            if (key) schema[key] = [key hasSuffix:@".Exclusions"] ? @{@"type" : @"list"} : item;
            for (NSString *extra in item[@"keys"]) schema[extra] = @{@"type" : @"switch", @"default" : @YES};
        }
    };
    add(LGItemList(@[ LGAllSurfaceItems(), LGMoreOptionsItems(), LGPrefsSettingsItems() ]));
    schema[@"CustomViews.Enabled"] = @{@"type" : @"switch", @"default" : @NO};
    schema[@"CustomViews.RuleIDs"] = @{@"type" : @"rule_ids"};
    NSMutableOrderedSet<NSString *> *ids = [NSMutableOrderedSet orderedSetWithArray:LGCustomViewRuleIDs()];
    [ids addObjectsFromArray:incomingRuleIDs ?: @[]];
    for (NSString *ruleID in ids) {
        add(LGRendererItemsForHostAndPreferencePrefix(@"CustomViews", [@"CustomViews.Rule." stringByAppendingString:ruleID]));
        for (NSString *field in LGCustomViewDefaultConfiguration(@"")) schema[LGRuleKey(ruleID, field)] = LGCustomViewFieldMetadata(field);
        for (NSString *field in @[ @"APIManaged", @"APINonRemovable", @"APIHiddenFromPrefs", @"SpecularEnabled" ]) schema[LGRuleKey(ruleID, field)] = @{@"type" : @"switch", @"default" : @NO};
        schema[LGRuleKey(ruleID, @"APIUserOverrides")] = @{@"type" : @"string_array"};
        schema[LGRuleKey(ruleID, @"APIDefaults")] = @{@"type" : @"dictionary"};
        schema[LGRuleKey(ruleID, @"Quality")] = @{@"type" : @"slider", @"default" : @1, @"min" : @0.1, @"max" : @1.5};
    }
    return schema;
}
static BOOL LGImportFailed(NSError **error, NSInteger code, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"dylv.liquidass.prefs" code:code userInfo:@{NSLocalizedDescriptionKey : message}];
    return NO;
}
BOOL LGImportPreferencesJSONString(NSString *jsonString, NSError **error) {
    NSString *empty = LGLocalized(@"prefs.import_prefs.error_empty"), *invalid = LGLocalized(@"prefs.import_prefs.error_invalid");
    if (!jsonString.length) return LGImportFailed(error, 1, empty);
    NSData *data = [jsonString dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return LGImportFailed(error, 2, invalid);
    NSDictionary *payload = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![payload isKindOfClass:NSDictionary.class]) return LGImportFailed(error, 3, invalid);
    if (![payload[@"format"] isEqual:@"liquidass-prefs"] || ![payload[@"version"] isEqual:@"1"]) return LGImportFailed(error, 6, invalid);
    NSDictionary *preferences = payload[@"preferences"];
    if (![preferences isKindOfClass:NSDictionary.class]) return LGImportFailed(error, 4, invalid);
    id ruleIDs = preferences[@"CustomViews.RuleIDs"];
    if (ruleIDs && ruleIDs != NSNull.null && !LGImportRuleIDsValid(ruleIDs)) return LGImportFailed(error, 7, invalid);
    NSDictionary *schema = LGImportPreferenceSchema([ruleIDs isKindOfClass:NSArray.class] ? ruleIDs : nil);
    NSMutableArray<NSString *> *known = [NSMutableArray array];
    for (NSString *key in preferences) {
        if (!schema[key]) continue;
        if (!LGImportValueValid(preferences[key], schema[key])) return LGImportFailed(error, 7, [NSString stringWithFormat:@"%@: %@", key, invalid]);
        [known addObject:key];
    }
    if (!known.count) return LGImportFailed(error, 5, empty);
    for (NSString *key in known) LGStagePreference(key, preferences[key] == NSNull.null ? nil : preferences[key]);
    NSString *languageCode = payload[@"ui_language"];
    if ([languageCode isKindOfClass:NSString.class] && languageCode.length) LGSetCurrentPrefsLanguageCode(languageCode);
    LGPost(kLGPrefsUIRefreshNotification);
    LGPost(kLGPrefsLanguageChangedNotification);
    return YES;
}
static BOOL LGRemoveResettablePreferences(NSArray *keys) {
    BOOL removed = NO;
    for (id key in keys) {
        if (![key isKindOfClass:NSString.class] || ![key length] || [key isEqualToString:@"Global.Enabled"] || [key hasPrefix:kLGDynamicDefaultPrefix]) continue;
        LGRemovePreference(key);
        removed = YES;
    }
    return removed;
}
void LGResetAllPreferences(void) {
#if TARGET_OS_SIMULATOR
    NSArray *keys = [NSDictionary dictionaryWithContentsOfFile:LGPreferencesPath()].allKeys;
#else
    NSArray *keys = CFBridgingRelease(CFPreferencesCopyKeyList((__bridge CFStringRef)LGPrefsDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
#endif
    LGRemoveResettablePreferences(keys);
    [NSUserDefaults.standardUserDefaults removeObjectForKey:kLGPrefsLanguageKey];
    [NSUserDefaults.standardUserDefaults synchronize];
    LGPost(kLGPrefsUIRefreshNotification);
    LGPost(kLGPrefsLanguageChangedNotification);
}
void LGResetPreferencesForKeys(NSArray<NSString *> *keys) {
    if (LGRemoveResettablePreferences(keys)) LGPost(kLGPrefsUIRefreshNotification);
}
