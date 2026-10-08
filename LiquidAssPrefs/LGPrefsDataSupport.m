#import "LGPrefsDataSupport.h"
#import "LGPRootListController.h"
#import "LGPrefsLiquidSlider.h"
#import "LGPrefsLiquidSwitch.h"
#import "LGPrefsSurfaceCatalog.h"
#import "../Shared/LGSharedSupport.h"
#import "../Shared/LGHostRegistry.h"
#import <notify.h>

NSString * const kLGPrefsUIRefreshNotification = @"LGPrefsUIRefreshNotification";
NSString * const kLGPrefsPendingChangedNotification = @"LGPrefsPendingChangedNotification";
NSString * const kLGPrefsPendingDiscardedNotification = @"LGPrefsPendingDiscardedNotification";
NSString * const kLGPrefsLanguageChangedNotification = @"LGPrefsLanguageChangedNotification";
NSString * const kLGPrefsLanguageKey = @"LGPrefsLanguage";
static dispatch_queue_t sLGPrefsWriteQueue;
static NSString * const kLGDynamicDefaultPrefix = @"__dynamic_default.";
static NSMutableDictionary<NSString *, id> *sLGPendingPreferences;
static NSMutableSet<NSString *> *sLGPendingPreferenceRemovals;

static void LGEnsurePendingPreferencesInitialized(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sLGPendingPreferences = [NSMutableDictionary dictionary];
        sLGPendingPreferenceRemovals = [NSMutableSet set];
    });
}

static void LGEnsurePreferencesWriteQueueInitialized(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sLGPrefsWriteQueue = dispatch_queue_create("dylv.liquidass.prefswrite", DISPATCH_QUEUE_SERIAL);
    });
}

static NSArray<NSString *> *LGExportablePreferenceKeys(void) {
    NSMutableOrderedSet<NSString *> *orderedKeys = [NSMutableOrderedSet orderedSet];
    NSArray<NSArray<NSDictionary *> *> *sources = @[
        LGAllSurfaceItems(),
        LGMoreOptionsItems(),
        LGCustomViewsItems(),
        LGPrefsSettingsItems()
    ];
    for (NSArray<NSDictionary *> *items in sources) {
        for (NSDictionary *item in items) {
            NSString *key = item[@"key"];
            if (key.length) [orderedKeys addObject:key];
            for (NSString *additionalKey in item[@"keys"] ?: @[]) {
                if (additionalKey.length) [orderedKeys addObject:additionalKey];
            }
        }
    }
    [orderedKeys addObjectsFromArray:LGAllCustomViewPreferenceKeys()];
    return orderedKeys.array;
}

static NSString *LGNormalizeLanguageCode(NSString *code) {
    if (!code.length || [code isEqualToString:@"Base"]) return nil;
    if ([code isEqualToString:@"English"] || [code isEqualToString:@"en"]) return @"en";
    if ([code isEqualToString:@"iw"] || [code isEqualToString:@"he"]) return @"he";
    NSString *canon = [NSLocale canonicalLanguageIdentifierFromString:code] ?: code;
    if ([canon isEqualToString:@"iw"] || [canon hasPrefix:@"he"]) return @"he";
    if ([canon isEqualToString:@"English"] || [canon isEqualToString:@"en"]) return @"en";
    return code;
}

static NSBundle *LGActiveLocalizationBundle(void) {
    NSString *languageCode = LGCurrentPrefsLanguageCode();
    NSBundle *baseBundle = [NSBundle bundleForClass:[LGPRootListController class]];
    if (!languageCode.length || [languageCode isEqualToString:@"en"]) {
        return baseBundle;
    }

    NSString *bundlePath = [baseBundle pathForResource:languageCode ofType:@"lproj"];
    if (!bundlePath.length && baseBundle.bundlePath.length) {
        NSString *direct = [baseBundle.bundlePath stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.lproj", languageCode]];
        if ([[NSFileManager defaultManager] fileExistsAtPath:direct]) {
            bundlePath = direct;
        } else if ([languageCode isEqualToString:@"he"]) {
            NSString *iw = [baseBundle.bundlePath stringByAppendingPathComponent:@"iw.lproj"];
            if ([[NSFileManager defaultManager] fileExistsAtPath:iw]) {
                bundlePath = iw;
            }
        }
    }
    if (!bundlePath.length) {
        return baseBundle;
    }

    NSBundle *localizedBundle = [NSBundle bundleWithPath:bundlePath];
    return localizedBundle ?: baseBundle;
}

static NSString *LGDisplayNameForLanguageCode(NSString *languageCode) {
    if (!languageCode.length) return @"";
    if ([languageCode isEqualToString:@"en"]) return @"English";
    if ([languageCode isEqualToString:@"he"] || [languageCode isEqualToString:@"iw"]) {
        return @"עברית (Hebrew)";
    }

    NSLocale *displayLocale = [NSLocale currentLocale];
    NSString *localeIdentifier = [NSLocale canonicalLocaleIdentifierFromString:languageCode];
    NSString *name = [displayLocale displayNameForKey:NSLocaleIdentifier value:localeIdentifier];
    if (!name.length) {
        NSDictionary *components = [NSLocale componentsFromLocaleIdentifier:localeIdentifier];
        NSString *baseLanguageCode = components[NSLocaleLanguageCode];
        if (baseLanguageCode.length) {
            name = [displayLocale localizedStringForLanguageCode:baseLanguageCode];
        }
    }
    return name.length ? name : languageCode;
}

static NSArray<NSDictionary *> *LGAvailableLanguageChoices(void) {
    static NSArray<NSDictionary *> *choices;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSBundle *baseBundle = [NSBundle bundleForClass:[LGPRootListController class]];
        NSMutableOrderedSet<NSString *> *codes = [NSMutableOrderedSet orderedSetWithObject:@"en"];

        // 1. Direct filesystem scan of bundle directory
        NSString *bundlePath = baseBundle.bundlePath;
        if (bundlePath.length) {
            NSArray<NSString *> *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:bundlePath error:nil];
            for (NSString *item in items) {
                if ([item.pathExtension isEqualToString:@"lproj"]) {
                    NSString *code = [item stringByDeletingPathExtension];
                    NSString *norm = LGNormalizeLanguageCode(code);
                    if (norm.length) [codes addObject:norm];
                }
            }
        }

        // 2. Official NSBundle localizations property
        for (NSString *loc in [baseBundle localizations]) {
            NSString *norm = LGNormalizeLanguageCode(loc);
            if (norm.length) [codes addObject:norm];
        }

        // 3. Fallback: pathsForResourcesOfType
        for (NSString *path in [baseBundle pathsForResourcesOfType:@"lproj" inDirectory:nil]) {
            NSString *code = [[path lastPathComponent] stringByDeletingPathExtension];
            NSString *norm = LGNormalizeLanguageCode(code);
            if (norm.length) [codes addObject:norm];
        }

        // 4. Guaranteed check for Hebrew
        NSString *hePath = [bundlePath stringByAppendingPathComponent:@"he.lproj"];
        NSString *iwPath = [bundlePath stringByAppendingPathComponent:@"iw.lproj"];
        if ([[NSFileManager defaultManager] fileExistsAtPath:hePath] ||
            [[NSFileManager defaultManager] fileExistsAtPath:iwPath] ||
            [baseBundle pathForResource:@"Localizable" ofType:@"strings" inDirectory:@"he.lproj"] ||
            [baseBundle pathForResource:@"Localizable" ofType:@"strings" inDirectory:@"iw.lproj"]) {
            [codes addObject:@"he"];
        }

        NSMutableArray<NSDictionary *> *dynamicChoices = [NSMutableArray arrayWithCapacity:codes.count];
        for (NSString *languageCode in codes) {
            [dynamicChoices addObject:@{
                @"value": languageCode,
                @"title": LGDisplayNameForLanguageCode(languageCode)
            }];
        }

        [dynamicChoices sortUsingComparator:^NSComparisonResult(NSDictionary *lhs, NSDictionary *rhs) {
            NSString *leftValue = lhs[@"value"];
            NSString *rightValue = rhs[@"value"];
            if ([leftValue isEqualToString:@"en"]) return NSOrderedAscending;
            if ([rightValue isEqualToString:@"en"]) return NSOrderedDescending;
            return [lhs[@"title"] localizedCaseInsensitiveCompare:rhs[@"title"]];
        }];
        choices = [dynamicChoices copy];
    });
    return choices;
}

Class LGPrefsSwitchClass(void) {
    return NSClassFromString(@"LGPrefsLiquidSwitch") ?: [UISwitch class];
}

Class LGPrefsSliderClass(void) {
    return NSClassFromString(@"LGPrefsLiquidSlider") ?: [UISlider class];
}

NSUserDefaults *LGPrefsUIStateDefaults(void) {
    return [NSUserDefaults standardUserDefaults];
}

void LGSynchronizeSurfaceStateDefaults(void) {
    [LGPrefsUIStateDefaults() synchronize];
}

void LGObservePrefsNotifications(id target) {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:target
               selector:@selector(handlePrefsUIRefresh:)
                   name:kLGPrefsUIRefreshNotification
                 object:nil];
    [center addObserver:target
               selector:@selector(handlePendingPreferencesChanged:)
                   name:kLGPrefsPendingChangedNotification
                 object:nil];
    [center addObserver:target
               selector:@selector(handlePendingPreferencesDiscarded:)
                   name:kLGPrefsPendingDiscardedNotification
                 object:nil];
}

NSString *LGLocalized(NSString *key) {
    NSBundle *bundle = LGActiveLocalizationBundle();
    NSString *localized = [bundle localizedStringForKey:key value:key table:nil];
    if (localized.length && ![localized isEqualToString:key]) return localized;
    NSBundle *baseBundle = [NSBundle bundleForClass:[LGPRootListController class]];
    return [baseBundle localizedStringForKey:key value:key table:nil];
}

NSString *LGPrefsAppName(void) {
    return LGLocalized(@"prefs.app_name");
}

NSString *LGCurrentPrefsLanguageCode(void) {
    NSString *languageCode = [LGPrefsUIStateDefaults() stringForKey:kLGPrefsLanguageKey];
    if (languageCode.length) {
        NSString *norm = LGNormalizeLanguageCode(languageCode);
        if (norm.length) return norm;
    }
    for (NSString *pref in [NSLocale preferredLanguages]) {
        NSString *code = [NSLocale canonicalLanguageIdentifierFromString:pref] ?: pref;
        if ([code hasPrefix:@"he"] || [code hasPrefix:@"iw"]) {
            return @"he";
        }
    }
    return @"en";
}

void LGSetCurrentPrefsLanguageCode(NSString *languageCode) {
    NSUserDefaults *defaults = LGPrefsUIStateDefaults();
    NSString *normalized = LGNormalizeLanguageCode(languageCode);
    if (normalized.length) {
        [defaults setObject:normalized forKey:kLGPrefsLanguageKey];
    } else {
        [defaults removeObjectForKey:kLGPrefsLanguageKey];
    }
    LGSynchronizeSurfaceStateDefaults();
    [[NSNotificationCenter defaultCenter] postNotificationName:kLGPrefsLanguageChangedNotification object:nil];
}

BOOL LGHasPendingPreferences(void) {
    LGEnsurePendingPreferencesInitialized();
    return sLGPendingPreferences.count > 0 || sLGPendingPreferenceRemovals.count > 0;
}

void LGDiscardPendingPreferences(void) {
    [sLGPendingPreferences removeAllObjects];
    [sLGPendingPreferenceRemovals removeAllObjects];
    [[NSNotificationCenter defaultCenter] postNotificationName:kLGPrefsPendingChangedNotification object:nil];
    [[NSNotificationCenter defaultCenter] postNotificationName:kLGPrefsPendingDiscardedNotification object:nil];
}

void LGForceSynchronizePreferences(void) {
    LGForceSynchronizePreferencesWithCompletion(nil);
}

void LGForceSynchronizePreferencesWithCompletion(void (^completion)(void)) {

    LGEnsurePendingPreferencesInitialized();

    NSDictionary<NSString *, id> *pendingValues = [sLGPendingPreferences copy];
    NSSet<NSString *> *pendingRemovals = [sLGPendingPreferenceRemovals copy];
    LGLog(@"[prefs-apply] begin values=%lu removals=%lu completion=%d",
          (unsigned long)pendingValues.count,
          (unsigned long)pendingRemovals.count,
          completion != nil);
    if (completion && pendingValues.count == 0 && pendingRemovals.count == 0) {
        LGLog(@"[prefs-apply] nothing pending; completing immediately");
        completion();
        return;
    }
    __block int reloadToken = -1;
    __block BOOL completed = NO;
    __block BOOL finishQueued = NO;
    CFTimeInterval started = CFAbsoluteTimeGetCurrent();
    void (^finish)(NSString *) = ^(NSString *reason) {
        if (completed || finishQueued) return;
        finishQueued = YES;
        NSTimeInterval elapsed = CFAbsoluteTimeGetCurrent() - started;
        NSTimeInterval delay = MAX(0.0, 0.35 - elapsed);
        LGLog(@"[prefs-apply] reload %@; finishing in %.3fs", reason, delay);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (completed) return;
            completed = YES;
            if (reloadToken >= 0) {
                notify_cancel(reloadToken);
                reloadToken = -1;
            }
            LGLog(@"[prefs-apply] ready after %.3fs", CFAbsoluteTimeGetCurrent() - started);
            if (completion) completion();
        });
    };
    if (completion) {
        int status = notify_register_dispatch("dylv.liquidglass/ParametersReloaded",
                                              &reloadToken,
                                              dispatch_get_main_queue(), ^(__unused int token) {
            finish(@"ack");
        });
        LGLog(@"[prefs-apply] waiting for ParametersReloaded token=%d status=%d",
              reloadToken, status);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            finish(@"timeout");
        });
    }
    LGEnsurePreferencesWriteQueueInitialized();
    dispatch_sync(sLGPrefsWriteQueue, ^{
        [pendingValues enumerateKeysAndObjectsUsingBlock:^(NSString *key, id value, BOOL *stop) {
            (void)stop;
            CFPreferencesSetAppValue((__bridge CFStringRef)key,
                                     (__bridge CFPropertyListRef)value,
                                     (__bridge CFStringRef)LGPrefsDomain);
        }];
        for (NSString *key in pendingRemovals) {
            CFPreferencesSetAppValue((__bridge CFStringRef)key,
                                     NULL,
                                     (__bridge CFStringRef)LGPrefsDomain);
        }
        BOOL wrote = CFPreferencesAppSynchronize((__bridge CFStringRef)LGPrefsDomain);
        NSString *plistPath = jbroot(@"/var/mobile/Library/Preferences/dylv.liquidassprefs.plist");
        NSMutableDictionary *diskDict = [NSMutableDictionary dictionaryWithContentsOfFile:plistPath] ?: [NSMutableDictionary dictionary];
        [diskDict addEntriesFromDictionary:pendingValues];
        [diskDict removeObjectsForKeys:pendingRemovals.allObjects];
        [diskDict writeToFile:plistPath atomically:YES];
        LGLog(@"[prefs-apply] committed=%lu removed=%lu wrote=%d; posting Reload",
              (unsigned long)pendingValues.count,
              (unsigned long)pendingRemovals.count,
              wrote);
        notify_post(LGPrefsChangedNotificationCString);
    });

    [sLGPendingPreferences removeAllObjects];
    [sLGPendingPreferenceRemovals removeAllObjects];

    [[NSNotificationCenter defaultCenter] postNotificationName:kLGPrefsPendingChangedNotification object:nil];
}

NSNumber *LGReadPreference(NSString *key, NSNumber *fallback) {
    id obj = LGReadPreferenceObject(key, fallback);
    return [obj isKindOfClass:[NSNumber class]] ? obj : fallback;
}

id LGReadPreferenceObject(NSString *key, id fallback) {
    LGEnsurePendingPreferencesInitialized();
    if ([sLGPendingPreferences objectForKey:key]) {
        return sLGPendingPreferences[key];
    }
    if ([sLGPendingPreferenceRemovals containsObject:key]) {
        return fallback;
    }
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)LGPrefsDomain);
    id obj = CFBridgingRelease(value);
    return obj ?: fallback;
}

void LGWritePreference(NSString *key, NSNumber *value) {
    LGWritePreferenceObject(key, value);
}

static void LGMarkCustomViewPreferenceOverride(NSString *key) {
    NSString *rulePrefix = @"CustomViews.Rule.";
    if (![key hasPrefix:rulePrefix]) return;
    NSRange suffixSeparator = [key rangeOfString:@"." options:NSBackwardsSearch];
    if (suffixSeparator.location == NSNotFound || suffixSeparator.location < rulePrefix.length) return;
    NSString *ruleID = [key substringWithRange:
        NSMakeRange(rulePrefix.length, suffixSeparator.location - rulePrefix.length)];
    NSString *field = [key substringFromIndex:suffixSeparator.location + 1];
    NSString *base = [rulePrefix stringByAppendingString:ruleID];
    if (!ruleID.length || [field hasPrefix:@"API"] ||
        ![LGReadPreferenceObject([base stringByAppendingString:@".APIManaged"], @NO) boolValue]) return;
    NSString *overridesKey = [base stringByAppendingString:@".APIUserOverrides"];
    NSMutableOrderedSet<NSString *> *overrides = [NSMutableOrderedSet orderedSet];
    for (id override in LGReadPreferenceObject(overridesKey, @[]))
        if ([override isKindOfClass:NSString.class]) [overrides addObject:override];
    [overrides addObject:field];
    sLGPendingPreferences[overridesKey] = overrides.array;
    [sLGPendingPreferenceRemovals removeObject:overridesKey];
}

void LGWritePreferenceObject(NSString *key, id value) {
    if (!key.length || !value) return;
    BOOL hadPendingPreferences = LGHasPendingPreferences();
    LGEnsurePendingPreferencesInitialized();
    sLGPendingPreferences[key] = value;
    [sLGPendingPreferenceRemovals removeObject:key];
    LGMarkCustomViewPreferenceOverride(key);
    LGLog(@"[prefs-pending] staged %@=%@", key, value);
    if (!hadPendingPreferences)
        [[NSNotificationCenter defaultCenter] postNotificationName:kLGPrefsPendingChangedNotification object:nil];
}

void LGWritePreferenceAndMaybeRequireRespring(NSString *key, NSNumber *value) {
    LGWritePreference(key, value);
}

void LGRemovePreference(NSString *key) {
    if (!key.length) return;
    BOOL hadPendingPreferences = LGHasPendingPreferences();
    LGEnsurePendingPreferencesInitialized();
    LGMarkCustomViewPreferenceOverride(key);
    [sLGPendingPreferences removeObjectForKey:key];
    [sLGPendingPreferenceRemovals addObject:key];
    LGLog(@"[prefs-pending] staged removal %@", key);
    if (!hadPendingPreferences)
        [[NSNotificationCenter defaultCenter] postNotificationName:kLGPrefsPendingChangedNotification object:nil];
}

NSDictionary *LGSwitchSetting(NSString *key, NSString *title, NSString *subtitle, BOOL fallback) {
    return @{
        @"type": @"switch",
        @"key": key,
        @"title": title,
        @"subtitle": subtitle ?: @"",
        @"default": @(fallback)
    };
}

NSDictionary *LGSectionSetting(NSString *title, NSString *subtitle) {
    return @{
        @"type": @"section",
        @"title": title ?: @"",
        @"subtitle": subtitle ?: @""
    };
}

static NSDictionary *LGSpacerSetting(CGFloat height, CGFloat afterSpacing) {
    return @{
        @"type": @"section",
        @"title": @"",
        @"subtitle": @"",
        @"height": @(height),
        @"after_spacing": @(afterSpacing)
    };
}

static NSDictionary *LGAboutContentSetting(void) {
    return @{
        @"type": @"about_content"
    };
}

NSDictionary *LGNavSetting(NSString *title, NSString *subtitle, NSString *action) {
    return @{
        @"type": @"nav",
        @"title": title ?: @"",
        @"subtitle": subtitle ?: @"",
        @"action": action ?: @""
    };
}

static NSDictionary *LGKeyedNavSetting(NSString *key, NSString *title, NSString *subtitle, NSString *action) {
    return @{
        @"type": @"nav",
        @"key": key ?: @"",
        @"title": title ?: @"",
        @"subtitle": subtitle ?: @"",
        @"action": action ?: @"",
        @"default": @""
    };
}

NSDictionary *LGMenuSetting(NSString *key, NSString *title, NSString *subtitle, NSString *fallback, NSArray<NSDictionary *> *choices) {
    return @{
        @"type": @"menu",
        @"key": key ?: @"",
        @"title": title ?: @"",
        @"subtitle": subtitle ?: @"",
        @"default": fallback ?: @"",
        @"choices": choices ?: @[]
    };
}

NSDictionary *LGSliderSetting(NSString *key, NSString *title, NSString *subtitle,
                              CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals) {
    return @{
        @"type": @"slider",
        @"key": key,
        @"title": title,
        @"subtitle": subtitle ?: @"",
        @"default": @(fallback),
        @"min": @(min),
        @"max": @(max),
        @"decimals": @(decimals)
    };
}

static NSDictionary *LGSettingControlledByKey(NSDictionary *item, NSString *enabledKey, id enabledDefault) {
    NSMutableDictionary *copy = [item mutableCopy];
    if (enabledKey.length) copy[@"enabled_key"] = enabledKey;
    if (enabledDefault) copy[@"enabled_default"] = enabledDefault;
    return [copy copy];
}

static NSArray<NSDictionary *> *LGSettingsControlledByKey(
    NSArray<NSDictionary *> *items, NSString *enabledKey, id enabledDefault) {
    NSMutableArray<NSDictionary *> *controlled =
        [NSMutableArray arrayWithCapacity:items.count];
    for (NSDictionary *item in items) {
        [controlled addObject:LGSettingControlledByKey(
            item, enabledKey, enabledDefault)];
    }
    return [controlled copy];
}

NSDictionary *LGGlassEnabledSetting(NSString *key, BOOL fallback) {
    NSMutableDictionary *item = [LGSwitchSetting(key,
                                                 LGLocalized(@"prefs.control.enabled"),
                                                 LGLocalized(@"prefs.subtitle.enabled"),
                                                 fallback) mutableCopy];
    item[@"controls_following_panel"] = @YES;
    return [item copy];
}

static const CGFloat kLGUniversalBlurMax = 50.0f;
static const CGFloat kLGUniversalThicknessMax = 500.0f;
static const CGFloat kLGUniversalRefractiveIndexMax = 5.0f;
static const CGFloat kLGUniversalRefractionMax = 5.0f;
static const CGFloat kLGUniversalDispersionMax = 10.0f;

static NSDictionary *LGGlassBlurSetting(NSString *key, CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals);
static NSDictionary *LGGlassThicknessSetting(NSString *key, CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals);
static NSDictionary *LGGlassRefractiveIndexSetting(NSString *key, CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals);
static NSDictionary *LGGlassRefractionSetting(NSString *key, CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals);
static NSDictionary *LGGlassSpecularSetting(NSString *key, CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals);
static const CGFloat kLGUniversalQualityMax = 1.0f;
static const CGFloat kLGCoverSheetCornerRadiusPoints = 64.0f;

static BOOL LGDockUsesHomeButtonBorderByDefault(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] ||
            scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (!window.isKeyWindow) continue;
            return window.safeAreaInsets.top <= 20.0 && window.safeAreaInsets.bottom <= 0.0;
        }
    }
    return NO;
}

static NSArray<NSDictionary *> *LGRendererItemsForHostAndPreferencePrefix(
    NSString *hostPrefix, NSString *preferencePrefix) {
    const LGHostDefinition *host = LGHostDefinitionForPreferencePrefix(hostPrefix.UTF8String);
    if (!host) return @[];
    NSString *(^key)(NSString *) = ^NSString *(NSString *field) {
        return [preferencePrefix stringByAppendingFormat:@".%@", field];
    };
    NSString *lightTint = [NSString stringWithUTF8String:host->lightTintHex];
    NSString *darkTint = [NSString stringWithUTF8String:host->darkTintHex];
    CGFloat dispersionMax = LGHostIdentifierForDefinition(host) == LGHostIdentifierCoverSheet
        ? kLGUniversalDispersionMax : 2.0f;
    CGFloat specularDefault = host->specularOpacity;
    if ([hostPrefix isEqualToString:@"Dock"] && LGDockUsesHomeButtonBorderByDefault())
        specularDefault = 0.0;
    CGFloat bezelWidthDefault = host->bezelWidthPoints;
    BOOL enabledByDefault = ![hostPrefix isEqualToString:@"AppIcons"];
    BOOL customScaleEnabledByDefault =
        [hostPrefix isEqualToString:@"Clock"] ||
        [hostPrefix isEqualToString:@"CoverSheet"] ||
        [hostPrefix isEqualToString:@"TabBar"] ||
        [hostPrefix isEqualToString:@"TabBarSelection"] ||
        [hostPrefix hasPrefix:@"Prefs"];
    CGFloat customScaleDefault = [hostPrefix hasPrefix:@"Prefs"] ? 1.50 : 1.00;
    NSMutableArray<NSDictionary *> *items = [NSMutableArray arrayWithArray:@[
        LGGlassEnabledSetting(key(@"Enabled"), enabledByDefault),
        @{
            @"type": @"scale_override",
            @"key": key(@"CustomScale"),
            @"toggle_key": key(@"CustomScaleEnabled"),
            @"keys": @[key(@"CustomScaleEnabled")],
            @"title": LGLocalized(@"prefs.control.force_custom_scale"),
            @"subtitle": LGLocalized(@"prefs.subtitle.force_custom_scale"),
            @"default": @(customScaleDefault),
            @"toggle_default": @(customScaleEnabledByDefault),
            @"min": @0.10,
            @"max": @1.50,
            @"decimals": @2,
        },
        LGSliderSetting(key(@"BezelWidth"), LGLocalized(@"prefs.control.bezel_width"),
                        LGLocalized(@"prefs.subtitle.bezel_width"),
                        bezelWidthDefault, 0.0, 80.0, 1),
        LGGlassThicknessSetting(key(@"GlassThickness"), host->glassThickness, 0.0, 220.0, 1),
        LGGlassRefractionSetting(key(@"RefractionScale"), host->refractionScale, 0.0, 5.0, 2),
        LGGlassRefractiveIndexSetting(key(@"RefractiveIndex"), host->refractiveIndex, 1.0, 3.0, 2),
        @{
            @"type": @"scale_override",
            @"key": key(@"DispersionStrength"),
            @"toggle_key": key(@"DispersionEnabled"),
            @"keys": @[key(@"DispersionEnabled")],
            @"title": LGLocalized(@"prefs.control.chromatic_dispersion"),
            @"subtitle": LGLocalized(@"prefs.subtitle.chromatic_dispersion"),
            @"default": @(host->dispersionStrength),
            @"toggle_default": @(host->dispersionStrength > 0.001f),
            @"min": @1.0,
            @"max": @(dispersionMax),
            @"decimals": @1,
        },
        LGGlassSpecularSetting(key(@"SpecularOpacity"), specularDefault, 0.0, 1.0, 2),
        LGGlassBlurSetting(key(@"Blur"), host->blur, 0.0, 50.0, 1),
    ]];
    if (![hostPrefix isEqualToString:@"AssistiveTouch"]) {
        [items addObject:@{
            @"type": @"color", @"key": key(@"LightTintColor"),
            @"title": LGLocalized(@"prefs.control.light_tint_color"),
            @"subtitle": LGLocalized(@"prefs.subtitle.light_tint_color"), @"default": lightTint
        }];
        [items addObject:@{
            @"type": @"color", @"key": key(@"DarkTintColor"),
            @"title": LGLocalized(@"prefs.control.dark_tint_color"),
            @"subtitle": LGLocalized(@"prefs.subtitle.dark_tint_color"), @"default": darkTint
        }];
    }
    if ([hostPrefix isEqualToString:@"CoverSheet"]) {
        [items insertObject:LGSliderSetting(key(@"CornerRadius"),
                                            LGLocalized(@"prefs.control.corner_radius"),
                                            LGLocalized(@"prefs.subtitle.corner_radius"),
                                            LGReadPreference(key(@"CornerRadius"),
                                                             @(kLGCoverSheetCornerRadiusPoints)).doubleValue,
                                            0.0, 200.0, 1)
                      atIndex:2];
    }
    if ([hostPrefix isEqualToString:@"Notification"]) {
        [items addObject:LGSettingControlledByKey(
            LGMenuSetting(key(@"LabelColor"),
                          LGLocalized(@"prefs.notification.label_color.title"),
                          LGLocalized(@"prefs.notification.label_color.subtitle"),
                          @"white",
                          @[
                              @{ @"value": @"white", @"title": LGLocalized(@"prefs.color.white") },
                              @{ @"value": @"black", @"title": LGLocalized(@"prefs.color.black") },
                          ]),
            @"Notification.Enabled", @YES)];
    }
    return [items copy];
}

NSArray<NSDictionary *> *LGRendererItemsForHostPrefix(NSString *prefix) {
    return LGRendererItemsForHostAndPreferencePrefix(prefix, prefix);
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
    if (!currentValue.length && [fallback isKindOfClass:NSString.class]) {
        currentValue = fallback;
    }
    return currentValue.length && [visibleValues containsObject:currentValue];
}

static NSArray<NSDictionary *> *LGJoinItemGroups(NSArray<NSArray<NSDictionary *> *> *groups) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    for (NSArray<NSDictionary *> *group in groups) [items addObjectsFromArray:group];
    return items;
}

static NSDictionary *LGGlassBlurSetting(NSString *key, CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals) {
    return LGSliderSetting(key, LGLocalized(@"prefs.control.blur"), LGLocalized(@"prefs.subtitle.blur"), fallback, min, kLGUniversalBlurMax, decimals);
}

static NSDictionary *LGGlassThicknessSetting(NSString *key, CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals) {
    return LGSliderSetting(key, LGLocalized(@"prefs.control.glass_thickness"), LGLocalized(@"prefs.subtitle.glass_thickness"), fallback, min, kLGUniversalThicknessMax, decimals);
}

static NSDictionary *LGGlassRefractiveIndexSetting(NSString *key, CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals) {
    return LGSliderSetting(key, LGLocalized(@"prefs.control.refractive_index"), LGLocalized(@"prefs.subtitle.refractive_index"), fallback, min, kLGUniversalRefractiveIndexMax, decimals);
}

static NSDictionary *LGGlassRefractionSetting(NSString *key, CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals) {
    return LGSliderSetting(key, LGLocalized(@"prefs.control.refraction"), LGLocalized(@"prefs.subtitle.refraction"), fallback, min, kLGUniversalRefractionMax, decimals);
}

static NSDictionary *LGGlassSpecularSetting(NSString *key, CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals) {
    (void)min; (void)max; (void)decimals;

    NSString *enabledKey = [key hasSuffix:@".SpecularOpacity"]
        ? [[key substringToIndex:key.length - @".SpecularOpacity".length]
           stringByAppendingString:@".SpecularEnabled"]
        : key;
    NSString *modeKey = [enabledKey hasSuffix:@".SpecularEnabled"]
        ? [[enabledKey substringToIndex:enabledKey.length - @".SpecularEnabled".length]
           stringByAppendingString:@".SpecularMode"]
        : [enabledKey stringByAppendingString:@".Mode"];
    return @{
        @"type": @"segmented",
        @"key": modeKey,
        @"keys": @[enabledKey],
        @"legacy_key": enabledKey,
        @"title": LGLocalized(@"prefs.control.specular"),
        @"subtitle": LGLocalized(@"prefs.subtitle.specular"),
        @"default": fallback <= 0.001 ? @"border" : @"glass",
        @"choices": @[
            @{ @"value": @"none", @"title": LGLocalized(@"prefs.specular.none") },
            @{ @"value": @"border", @"title": LGLocalized(@"prefs.specular.border") },
            @{ @"value": @"glass", @"title": LGLocalized(@"prefs.specular.glass") },
        ],
    };
}

NSDictionary *LGGlassQualitySetting(NSString *key, CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals) {
    return LGSliderSetting(key,
                           LGLocalized(@"prefs.control.quality"),
                           LGLocalized(@"prefs.subtitle.quality"),
                           fallback,
                           min,
                           MIN(max, kLGUniversalQualityMax),
                           decimals);
}

NSDictionary *LGScaleBudgetSetting(void) {
    return LGSliderSetting(@"Global.ScaleBudget",
                           LGLocalized(@"prefs.control.scale_budget"),
                           LGLocalized(@"prefs.subtitle.scale_budget"),
                           8000.0, 1000.0, 32000.0, 0);
}

NSString *LGFormatSliderValue(CGFloat value, NSInteger decimals) {
    return [NSString stringWithFormat:[NSString stringWithFormat:@"%%.%ldf", (long)decimals], value];
}

static NSString *LGSurfaceGroupSortTitle(NSArray<NSDictionary *> *items) {
    for (NSDictionary *item in items) {
        if ([item[@"type"] isEqualToString:@"section"]) {
            NSString *title = item[@"title"];
            if (title.length) return title;
        }
    }
    NSString *title = items.firstObject[@"title"];
    return title ?: @"";
}

static NSArray<NSDictionary *> *LGSurfaceItemsBySortingSectionGroups(NSArray<NSDictionary *> *items) {
    NSMutableArray<NSDictionary *> *leadingItems = [NSMutableArray array];
    NSMutableArray<NSArray<NSDictionary *> *> *groups = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *currentGroup = nil;
    for (NSDictionary *item in items) {
        if ([item[@"type"] isEqualToString:@"section"]) {
            NSString *title = item[@"title"];
            NSString *subtitle = item[@"subtitle"];
            if (!title.length && !subtitle.length) {
                if (currentGroup) {
                    [currentGroup addObject:item];
                } else {
                    [leadingItems addObject:item];
                }
                continue;
            }
            if (currentGroup.count) {
                [groups addObject:[currentGroup copy]];
            }
            currentGroup = [NSMutableArray arrayWithObject:item];
            continue;
        }
        if (currentGroup) {
            [currentGroup addObject:item];
        } else {
            [leadingItems addObject:item];
        }
    }
    if (currentGroup.count) {
        [groups addObject:[currentGroup copy]];
    }

    NSArray<NSArray<NSDictionary *> *> *sortedGroups = [groups sortedArrayUsingComparator:^NSComparisonResult(NSArray<NSDictionary *> *lhs,
                                                                                                               NSArray<NSDictionary *> *rhs) {
        NSString *leftTitle = LGSurfaceGroupSortTitle(lhs);
        NSString *rightTitle = LGSurfaceGroupSortTitle(rhs);
        NSComparisonResult result = [leftTitle localizedCaseInsensitiveCompare:rightTitle];
        if (result != NSOrderedSame) return result;
        return [leftTitle compare:rightTitle];
    }];
    NSMutableArray<NSDictionary *> *sortedItems = [leadingItems mutableCopy];
    for (NSArray<NSDictionary *> *group in sortedGroups) {
        [sortedItems addObjectsFromArray:group];
    }
    return [sortedItems copy];
}

NSArray<NSDictionary *> *LGDockItems(void) {
    return LGRendererItemsForHostPrefix(@"Dock");
}

NSArray<NSDictionary *> *LGKeyboardItems(void) {
    return LGJoinItemGroups(@[
        LGRendererItemsForHostPrefix(@"Keyboard"),
        LGSettingsControlledByKey(@[
            LGSwitchSetting(@"Keyboard.CustomFont.Enabled",
                            LGLocalized(@"prefs.control.keyboard_custom_font"),
                            LGLocalized(@"prefs.subtitle.keyboard_custom_font"),
                            YES),
            LGSectionSetting(LGLocalized(@"prefs.section.keyboard_geometry.title"),
                             LGLocalized(@"prefs.section.keyboard_geometry.subtitle")),
            LGSliderSetting(@"Keyboard.CornerRadius",
                            LGLocalized(@"prefs.control.corner_radius"),
                            LGLocalized(@"prefs.subtitle.corner_radius"),
                            LGKeyboardDefaultCornerRadius, 0.0, 60.0, 1),
            LGSliderSetting(@"Keyboard.KeyRadius",
                            LGLocalized(@"prefs.control.keyboard_key_radius"),
                            LGLocalized(@"prefs.subtitle.keyboard_key_radius"),
                            LGKeyboardDefaultKeyRadius, 0.0, 23.0, 1),
            LGSliderSetting(@"Keyboard.Overhang",
                            LGLocalized(@"prefs.control.keyboard_overhang"),
                            LGLocalized(@"prefs.subtitle.keyboard_overhang"),
                            LGKeyboardDefaultOverhang, 0.0, 60.0, 1),
        ], @"Keyboard.Enabled", @YES),
    ]);
}

NSArray<NSDictionary *> *LGFolderItems(void) {
    return LGJoinItemGroups(@[
        @[
            LGSectionSetting(LGLocalized(@"prefs.section.folder_icons.title"), nil),
        ],
        LGRendererItemsForHostPrefix(@"FolderIcon"),
        @[
            LGSectionSetting(LGLocalized(@"prefs.section.folder_open.title"), nil),
        ],
        LGRendererItemsForHostPrefix(@"OpenFolder"),
    ]);
}

NSArray<NSDictionary *> *LGAppIconItems(void) {
    return LGJoinItemGroups(@[
        @[
            LGSectionSetting(LGLocalized(@"prefs.section.app_icons.title"), nil),
        ],
        LGRendererItemsForHostPrefix(@"AppIcons"),
    ]);
}

NSArray<NSDictionary *> *LGSearchPillItems(void) {
    return LGRendererItemsForHostPrefix(@"SearchPill");
}

NSArray<NSDictionary *> *LGContextMenuItems(void) {
    return LGRendererItemsForHostPrefix(@"ContextMenu");
}

static NSArray<NSDictionary *> *LGControlCenterFullscreenBackdropItems(BOOL includeSection) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    if (includeSection) {
        [items addObject:LGSectionSetting(LGLocalized(@"prefs.section.control_center_fullscreen.title"), nil)];
    }
    [items addObject:LGSettingControlledByKey(
        LGSliderSetting(@"ControlCenter.FullscreenBackdropBlurRadius",
                        LGLocalized(@"prefs.control_center.fullscreen_backdrop_blur_radius.title"),
                        LGLocalized(@"prefs.control_center.fullscreen_backdrop_blur_radius.subtitle"),
                        8.0, 0.0, 50.0, 1),
        @"ControlCenter.Enabled", @YES)];
    [items addObject:LGSettingControlledByKey(@{
        @"type": @"color",
        @"key": @"ControlCenter.FullscreenBackdropDimColor",
        @"title": LGLocalized(@"prefs.control_center.fullscreen_backdrop_dim_color.title"),
        @"subtitle": LGLocalized(@"prefs.control_center.fullscreen_backdrop_dim_color.subtitle"),
        @"default": @"#00000099"
    }, @"ControlCenter.Enabled", @YES)];
    return [items copy];
}

NSArray<NSDictionary *> *LGControlCenterItems(void) {
    return LGJoinItemGroups(@[
        LGRendererItemsForHostPrefix(@"ControlCenter"),
        LGControlCenterFullscreenBackdropItems(YES),
    ]);
}

static NSArray<NSDictionary *> *LGClockVariableFontItems(void) {

    NSMutableDictionary *variableFontEnabled = [LGSwitchSetting(@"Clock.VariableFont.Enabled",
                                                                  LGLocalized(@"prefs.control.variable_font"),
                                                                  LGLocalized(@"prefs.subtitle.variable_font"),
                                                                  YES) mutableCopy];
    variableFontEnabled[@"controls_following_panel"] = @YES;
    variableFontEnabled[@"enabled_key"] = @"Clock.Enabled";
    variableFontEnabled[@"enabled_default"] = @YES;
    return @[
        LGSpacerSetting(8.0, 0.0),
        variableFontEnabled.copy,
        LGSettingControlledByKey(LGSliderSetting(@"Clock.VariableFont.Weight",
                                                  LGLocalized(@"prefs.control.variable_font_weight"),
                                                  LGLocalized(@"prefs.subtitle.variable_font_weight"),
                                                  750.0, 1.0, 1000.0, 0), @"Clock.VariableFont.Enabled", @YES),
        LGSettingControlledByKey(LGSliderSetting(@"Clock.VariableFont.SizeScale",
                                                  LGLocalized(@"prefs.control.variable_font_size"),
                                                  LGLocalized(@"prefs.subtitle.variable_font_size"),
                                                  1.4, 0.8, 2.0, 2), @"Clock.VariableFont.Enabled", @YES),
        LGSettingControlledByKey(LGSliderSetting(@"Clock.VariableFont.Width",
                                                  LGLocalized(@"prefs.control.variable_font_width"),
                                                  LGLocalized(@"prefs.subtitle.variable_font_width"),
                                                  100.0, 60.0, 100.0, 0), @"Clock.VariableFont.Enabled", @YES),
        LGSettingControlledByKey(LGSliderSetting(@"Clock.VariableFont.Height",
                                                  LGLocalized(@"prefs.control.variable_font_height"),
                                                  LGLocalized(@"prefs.subtitle.variable_font_height"),
                                                  350.0, 100.0, 500.0, 0), @"Clock.VariableFont.Enabled", @YES),
        LGSettingControlledByKey(LGSliderSetting(@"Clock.VariableFont.Softness",
                                                  LGLocalized(@"prefs.control.variable_font_softness"),
                                                  LGLocalized(@"prefs.subtitle.variable_font_softness"),
                                                  56.0, 0.0, 100.0, 0), @"Clock.VariableFont.Enabled", @YES),
    ];
}

static NSArray<NSDictionary *> *LGClockDateFormatItems(void) {
    NSMutableDictionary *enabled =
        [LGSwitchSetting(@"Lockscreen.Clock.DateFormat.Enabled",
                         LGLocalized(@"prefs.control.date_format_enabled"),
                         LGLocalized(@"prefs.subtitle.date_format_enabled"),
                         YES) mutableCopy];
    enabled[@"controls_following_panel"] = @YES;
    return @[
        LGSectionSetting(LGLocalized(@"prefs.section.lockscreen_date_label.title"),
                         LGLocalized(@"prefs.section.lockscreen_date_label.subtitle")),
        enabled.copy,
        LGSettingControlledByKey(@{
            @"type": @"string",
            @"key": @"Lockscreen.Clock.DateFormat.Format",
            @"title": LGLocalized(@"prefs.control.date_format"),
            @"subtitle": LGLocalized(@"prefs.subtitle.date_format"),
            @"default": @"",
            @"placeholder": @"EEE MMM d",
        }, @"Lockscreen.Clock.DateFormat.Enabled", @YES),
    ];
}

NSArray<NSDictionary *> *LGClockItems(void) {
    NSInteger maximumFPS = UIScreen.mainScreen.maximumFramesPerSecond;
    NSMutableArray<NSDictionary *> *rendererItems =
        [LGRendererItemsForHostPrefix(@"Clock") mutableCopy];
    [rendererItems insertObject:LGSliderSetting(@"Clock.FPS",
                                                LGLocalized(@"prefs.control.clock_fps_limit"),
                                                LGLocalized(@"prefs.subtitle.clock_fps_limit"),
                                                maximumFPS, 1.0, maximumFPS, 0)
                     atIndex:0];
    return LGJoinItemGroups(@[
        rendererItems,
        LGClockVariableFontItems(),
        LGClockDateFormatItems(),
    ]);
}

NSArray<NSDictionary *> *LGTabBarItems(void) {
    return LGJoinItemGroups(@[
        @[
            LGKeyedNavSetting(@"TabBar.Exclusions",
                              LGLocalized(@"prefs.tab_bar.exclusions.title"),
                              LGLocalized(@"prefs.tab_bar.exclusions.subtitle"),
                              @"editTabBarExclusions"),
        ],
        LGRendererItemsForHostPrefix(@"TabBar"),
        @[
            LGSectionSetting(LGLocalized(@"prefs.surface.tab_bar_selection.title"), nil),
        ],
        LGSettingsControlledByKey(
            LGRendererItemsForHostPrefix(@"TabBarSelection"),
            @"TabBar.Enabled", @YES),
    ]);
}

NSArray<NSDictionary *> *LGNavigationBarItems(void) {
    return LGJoinItemGroups(@[
        @[
            LGKeyedNavSetting(@"NavigationBar.Exclusions",
                              LGLocalized(@"prefs.navigation_bar.exclusions.title"),
                              LGLocalized(@"prefs.navigation_bar.exclusions.subtitle"),
                              @"editNavigationBarExclusions"),
        ],
        @[
            LGSectionSetting(LGLocalized(@"prefs.navigation_bar.top_fade.section"), nil),
            LGSettingControlledByKey(
                LGSwitchSetting(@"NavigationBar.TopFade.Enabled",
                                LGLocalized(@"prefs.navigation_bar.top_fade.title"),
                                LGLocalized(@"prefs.navigation_bar.top_fade.subtitle"), YES),
                @"SettingsControls.Enabled", @YES),
        ],
        @[
            LGSectionSetting(LGLocalized(@"prefs.navigation_bar.text_buttons.section"),
                             LGLocalized(@"prefs.navigation_bar.text_buttons.subtitle")),
        ],
        LGSettingsControlledByKey(LGRendererItemsForHostPrefix(@"PrefsButton"),
                                  @"SettingsControls.Enabled", @YES),
    ]);
}

NSArray<NSDictionary *> *LGLockscreenItems(void) {
    return LGJoinItemGroups(@[
        @[
            LGSectionSetting(LGLocalized(@"prefs.section.lockscreen_notifications.title"), nil),
        ],
        LGRendererItemsForHostPrefix(@"Notification"),
        @[
            LGSectionSetting(LGLocalized(@"prefs.section.lockscreen_quick_actions.title"), nil),
        ],
        LGRendererItemsForHostPrefix(@"QuickActions"),
        @[
            LGSectionSetting(LGLocalized(@"prefs.section.lockscreen_passcode.title"), nil),
        ],
        LGRendererItemsForHostPrefix(@"Passcode"),
        @[
            LGSectionSetting(LGLocalized(@"prefs.section.lockscreen_clock.title"), nil),
        ],
        LGClockItems(),
    ]);
}

NSArray<NSDictionary *> *LGAppLibraryItems(void) {
    return LGJoinItemGroups(@[
        @[
            LGSectionSetting(LGLocalized(@"prefs.section.category_pods.title"), nil),
        ],
        LGRendererItemsForHostPrefix(@"AppLibrary"),
        @[
            LGSectionSetting(LGLocalized(@"prefs.section.search_field.title"), nil),
        ],
        LGRendererItemsForHostPrefix(@"AppLibSearch"),
    ]);
}

NSArray<NSDictionary *> *LGWidgetItems(void) {
    return LGJoinItemGroups(@[
        LGRendererItemsForHostPrefix(@"Widgets"),
        @[
            LGKeyedNavSetting(@"RWB.ThirdPartyBundleIDs",
                              LGLocalized(@"prefs.misc.rwb_third_party.title"),
                              LGLocalized(@"prefs.misc.rwb_third_party.subtitle"),
                              @"editThirdPartyAppRWB"),
        ],
    ]);
}

NSArray<NSDictionary *> *LGHomescreenItems(void) {
    NSMutableArray<NSDictionary *> *rendererItems = [NSMutableArray array];
    [rendererItems addObject:LGSectionSetting(LGLocalized(@"prefs.section.dock.title"), nil)];
    [rendererItems addObjectsFromArray:LGDockItems()];
    [rendererItems addObjectsFromArray:LGFolderItems()];
    [rendererItems addObjectsFromArray:LGAppIconItems()];
    [rendererItems addObject:LGSectionSetting(LGLocalized(@"prefs.section.context_menu.title"), nil)];
    [rendererItems addObjectsFromArray:LGContextMenuItems()];
    [rendererItems addObject:LGSectionSetting(LGLocalized(@"prefs.section.alerts.title"), nil)];
    [rendererItems addObjectsFromArray:LGRendererItemsForHostPrefix(@"Alerts")];
    [rendererItems addObject:LGSectionSetting(LGLocalized(@"prefs.section.banner.title"), nil)];
    [rendererItems addObjectsFromArray:LGRendererItemsForHostPrefix(@"Banner")];
    [rendererItems addObject:LGSectionSetting(LGLocalized(@"prefs.section.control_center.title"), nil)];
    [rendererItems addObjectsFromArray:LGRendererItemsForHostPrefix(@"ControlCenter")];
    [rendererItems addObjectsFromArray:LGControlCenterFullscreenBackdropItems(NO)];
    [rendererItems addObject:LGSectionSetting(LGLocalized(@"prefs.section.search_pill.title"), nil)];
    [rendererItems addObjectsFromArray:LGSearchPillItems()];
    [rendererItems addObject:LGSectionSetting(LGLocalized(@"prefs.section.spotlight.title"), nil)];
    [rendererItems addObjectsFromArray:LGRendererItemsForHostPrefix(@"Spotlight")];
    [rendererItems addObject:LGSectionSetting(LGLocalized(@"prefs.section.widgets.title"), nil)];
    [rendererItems addObjectsFromArray:LGWidgetItems()];
    return LGSurfaceItemsBySortingSectionGroups(rendererItems);
}

NSArray<NSDictionary *> *LGAllSurfaceItems(void) {
    NSMutableArray<NSDictionary *> *all = [NSMutableArray array];
    [all addObject:LGSwitchSetting(@"Global.Enabled", LGLocalized(@"prefs.control.enabled"), LGLocalized(@"prefs.subtitle.global_enabled"), NO)];
    [all addObject:LGScaleBudgetSetting()];
    [all addObjectsFromArray:LGHomescreenItems()];
    [all addObjectsFromArray:LGLockscreenItems()];
    [all addObjectsFromArray:LGAppLibraryItems()];
    return [all copy];
}

NSArray<NSDictionary *> *LGPrefsSettingsItems(void) {
    return @[
        LGMenuSetting(kLGPrefsLanguageKey,
                      LGLocalized(@"prefs.misc.language.title"),
                      @"",
                      @"en",
                      LGAvailableLanguageChoices()),
        LGSpacerSetting(2.0, 0.0),
        LGAboutContentSetting(),
    ];
}

NSArray<NSDictionary *> *LGGlobalControlsItems(void) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray arrayWithObject:
        LGKeyedNavSetting(@"GlobalControls.Exclusions",
                          LGLocalized(@"prefs.global_controls.exclusions.title"),
                          LGLocalized(@"prefs.global_controls.exclusions.subtitle"),
                          @"editGlobalControlsExclusions")];
    NSArray<NSArray<NSString *> *> *groups = @[
        @[@"GlobalControls.Switches.Enabled", @"PrefsSwitch",
          LGLocalized(@"prefs.global_controls.switches.title"),
          LGLocalized(@"prefs.global_controls.switches.subtitle")],
        @[@"GlobalControls.Sliders.Enabled", @"PrefsSlider",
          LGLocalized(@"prefs.global_controls.sliders.title"),
          LGLocalized(@"prefs.global_controls.sliders.subtitle")],
        @[@"GlobalControls.Segmented.Enabled", @"PrefsSegment",
          LGLocalized(@"prefs.global_controls.segmented.title"),
          LGLocalized(@"prefs.global_controls.segmented.subtitle")],
    ];
    for (NSArray<NSString *> *group in groups) {
        [items addObject:LGSectionSetting(group[2], group[3])];
        NSMutableDictionary *enabled = [LGGlassEnabledSetting(group[0], YES) mutableCopy];
        enabled[@"subtitle"] = group[3];
        [items addObject:enabled.copy];
        NSArray<NSDictionary *> *rendererItems = LGRendererItemsForHostPrefix(group[1]);
        if (rendererItems.count > 1) {
            [items addObjectsFromArray:[rendererItems subarrayWithRange:
                NSMakeRange(1, rendererItems.count - 1)]];
        }
    }
    return items.copy;
}

NSArray<NSDictionary *> *LGMoreOptionsItems(void) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray arrayWithArray:@[
        LGSectionSetting(LGLocalized(@"prefs.misc.options_section.title"),
                         LGLocalized(@"prefs.misc.options_section.subtitle"))]];
    [items addObject:@{
        @"type": @"segmented",
        @"key": @"Renderer.SpecularType",
        @"title": LGLocalized(@"prefs.control.specular_type"),
        @"default": @"ios26",
        @"choices": @[
            @{ @"value": @"ios26", @"title": LGLocalized(@"prefs.specular.ios26") },
            @{ @"value": @"ios27", @"title": LGLocalized(@"prefs.specular.ios27") },
        ],
    }];
    [items addObject:@{
        @"type": @"nav",
        @"title": LGLocalized(@"prefs.custom_views.title"),
        @"subtitle": LGLocalized(@"prefs.custom_views.subtitle"),
        @"surface_identifier": LGPrefsSurfaceCustomViews,
    }];
    [items addObject:LGSettingControlledByKey(
        LGSwitchSetting(@"SettingsControls.Enabled",
                        LGLocalized(@"prefs.misc.settings_controls.title"),
                        LGLocalized(@"prefs.misc.settings_controls.subtitle"),
                        YES),
        @"Global.Enabled",
        @NO)];
    NSString *specularType = LGReadPreferenceObject(@"Renderer.SpecularType", @"ios26");
    if (![specularType isEqualToString:@"ios27"]) {
        [items addObject:LGSectionSetting(LGLocalized(@"prefs.section.motion_highlights.title"),
                                          LGLocalized(@"prefs.section.motion_highlights.subtitle"))];
        [items addObject:LGSwitchSetting(@"Specular.Motion.Enabled",
                                         LGLocalized(@"prefs.control.motion_highlights"),
                                         LGLocalized(@"prefs.subtitle.motion_highlights"),
                                         NO)];
        [items addObject:LGSliderSetting(@"Specular.Motion.Sensitivity",
                                         LGLocalized(@"prefs.control.motion_highlights_sensitivity"),
                                         LGLocalized(@"prefs.subtitle.motion_highlights_sensitivity"),
                                         2.0,
                                         0.0,
                                         8.0,
                                         2)];
    }
    [items addObject:LGSectionSetting(@"", @"")];
    [items addObject:LGSectionSetting(LGLocalized(@"prefs.misc.import_export_section.title"),
                                      LGLocalized(@"prefs.misc.import_export_section.subtitle"))];
    [items addObject:LGNavSetting(LGLocalized(@"prefs.misc.export_prefs.title"),
                                  LGLocalized(@"prefs.misc.export_prefs.subtitle"),
                                  @"exportPreferences")];
    [items addObject:LGNavSetting(LGLocalized(@"prefs.misc.import_prefs.title"),
                                  LGLocalized(@"prefs.misc.import_prefs.subtitle"),
                                  @"importPreferences")];
    [items addObject:LGSectionSetting(@"", @"")];
    [items addObject:LGSwitchSetting(@"Debug.Logging.Enabled",
                                     LGLocalized(@"prefs.misc.debug_logging.title"),
                                     LGLocalized(@"prefs.misc.debug_logging.subtitle"),
                                     NO)];
    [items addObject:LGNavSetting(LGLocalized(@"prefs.misc.export_logs.title"),
                                  @"",
                                  @"exportLogs")];

    return [items copy];
}

NSArray<NSDictionary *> *LGCustomViewsItems(void) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray arrayWithArray:@[
        LGSectionSetting(LGLocalized(@"prefs.custom_views.general.title"),
                         LGLocalized(@"prefs.custom_views.general.subtitle")),
        LGSwitchSetting(@"CustomViews.Enabled", LGLocalized(@"prefs.control.enabled"),
                        LGLocalized(@"prefs.custom_views.enabled.subtitle"), NO),
        LGSectionSetting(@"", @""),
        @{ @"type": @"nav", @"title": LGLocalized(@"prefs.custom_views.add_rule.title"),
           @"subtitle": LGLocalized(@"prefs.custom_views.add_rule.subtitle"),
           @"action": @"addCustomViewRule:" },
    ]];
    NSArray<NSString *> *ruleIDs = LGCustomViewRuleIDs();
    NSUInteger visibleIndex = 0;
    for (NSString *ruleID in ruleIDs) {
        NSString *prefix = [@"CustomViews.Rule." stringByAppendingString:ruleID];
        if ([LGReadPreferenceObject([prefix stringByAppendingString:@".APIHiddenFromPrefs"], @NO) boolValue]) continue;
        visibleIndex++;
        NSString *name = LGReadPreferenceObject([prefix stringByAppendingString:@".Name"], @"");
        NSString *target = LGReadPreferenceObject([prefix stringByAppendingString:@".TargetClass"], @"");
        [items addObject:@{
            @"type": @"nav",
            @"title": name.length ? name : [NSString stringWithFormat:LGLocalized(@"prefs.custom_views.rule_format"), (long)visibleIndex],
            @"subtitle": target.length ? target : LGLocalized(@"prefs.custom_views.rule_empty.subtitle"),
            @"action": @"openCustomViewRule:",
            @"rule_id": ruleID,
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

static NSArray<NSString *> *LGCustomViewRuleKeys(NSString *ruleID) {
    NSString *prefix = [@"CustomViews.Rule." stringByAppendingString:ruleID ?: @""];
    NSArray<NSString *> *suffixes = @[
        @"Name", @"Enabled", @"TargetClass", @"ParentClass", @"GrandparentClass",
        @"AncestorClass", @"ChildClass", @"GrandchildClass", @"DescendantClass",
        @"SiblingClass", @"ClearBackground", @"BezelWidth",
        @"GlassThickness", @"RefractionScale", @"RefractiveIndex",
        @"DispersionEnabled", @"DispersionStrength", @"SpecularEnabled", @"SpecularMode",
        @"SpecularOpacity", @"Blur", @"Quality", @"CustomScaleEnabled", @"CustomScale",
        @"LightTintColor", @"DarkTintColor", @"APIManaged", @"APINonRemovable",
        @"APIHiddenFromPrefs", @"APIDefaults", @"APIUserOverrides"
    ];
    NSMutableArray<NSString *> *keys = [NSMutableArray arrayWithCapacity:suffixes.count];
    for (NSString *suffix in suffixes)
        [keys addObject:[NSString stringWithFormat:@"%@.%@", prefix, suffix]];
    return keys;
}

NSString *LGCreateCustomViewRule(void) {
    NSString *ruleID = NSUUID.UUID.UUIDString.lowercaseString;
    NSMutableArray<NSString *> *ids = [LGCustomViewRuleIDs() mutableCopy];
    [ids addObject:ruleID];
    LGWritePreferenceObject(@"CustomViews.RuleIDs", ids);
    NSString *prefix = [@"CustomViews.Rule." stringByAppendingString:ruleID];
    LGWritePreferenceObject([prefix stringByAppendingString:@".Enabled"], @YES);
    LGWritePreferenceObject([prefix stringByAppendingString:@".Name"],
                            [NSString stringWithFormat:LGLocalized(@"prefs.custom_views.rule_format"), (long)ids.count]);
    return ruleID;
}

void LGDeleteCustomViewRule(NSString *ruleID) {
    if (!ruleID.length) return;
    NSString *nonRemovableKey = [NSString stringWithFormat:@"CustomViews.Rule.%@.APINonRemovable", ruleID];
    if ([LGReadPreferenceObject(nonRemovableKey, @NO) boolValue]) return;
    NSMutableArray<NSString *> *ids = [LGCustomViewRuleIDs() mutableCopy];
    [ids removeObject:ruleID];
    LGWritePreferenceObject(@"CustomViews.RuleIDs", ids);
    for (NSString *key in LGCustomViewRuleKeys(ruleID)) LGRemovePreference(key);
    LGRemovePreference([[@"CustomViews.Rule." stringByAppendingString:ruleID]
        stringByAppendingString:@".CornerRadius"]);
}

NSArray<NSString *> *LGAllCustomViewPreferenceKeys(void) {
    NSMutableArray<NSString *> *keys = [NSMutableArray arrayWithObjects:
        @"CustomViews.Enabled", @"CustomViews.RuleIDs", nil];
    for (NSString *ruleID in LGCustomViewRuleIDs())
        [keys addObjectsFromArray:LGCustomViewRuleKeys(ruleID)];
    return keys;
}

NSArray<NSDictionary *> *LGCustomViewRuleItems(NSString *ruleID) {
    NSString *prefix = [@"CustomViews.Rule." stringByAppendingString:ruleID ?: @""];
    NSString *(^key)(NSString *) = ^NSString *(NSString *suffix) {
        return [NSString stringWithFormat:@"%@.%@", prefix, suffix];
    };
    NSMutableArray<NSDictionary *> *items = [NSMutableArray arrayWithArray:@[
        @{ @"type": @"string", @"key": key(@"Name"),
           @"title": LGLocalized(@"prefs.custom_views.rule_name.title"),
           @"subtitle": LGLocalized(@"prefs.custom_views.rule_name.subtitle"),
           @"default": @"", @"placeholder": LGLocalized(@"prefs.custom_views.rule_name.placeholder") },
        LGSwitchSetting(key(@"Enabled"), LGLocalized(@"prefs.control.enabled"),
                        LGLocalized(@"prefs.custom_views.rule_enabled.subtitle"), YES),
        LGSectionSetting(LGLocalized(@"prefs.custom_views.class_filters.title"),
                         LGLocalized(@"prefs.custom_views.class_filters.subtitle")),
    ]];
    NSArray<NSArray<NSString *> *> *fields = @[
        @[@"TargetClass", @"prefs.custom_views.target_class.title", @"MTMaterialView"],
        @[@"ParentClass", @"prefs.custom_views.parent_class.title", @""],
        @[@"GrandparentClass", @"prefs.custom_views.grandparent_class.title", @""],
        @[@"AncestorClass", @"prefs.custom_views.ancestor_class.title", @""],
        @[@"ChildClass", @"prefs.custom_views.child_class.title", @""],
        @[@"GrandchildClass", @"prefs.custom_views.grandchild_class.title", @""],
        @[@"DescendantClass", @"prefs.custom_views.descendant_class.title", @""],
        @[@"SiblingClass", @"prefs.custom_views.sibling_class.title", @""],
    ];
    for (NSArray<NSString *> *field in fields) {
        [items addObject:@{
            @"type": @"string", @"key": key(field[0]),
            @"title": LGLocalized(field[1]), @"subtitle": @"",
            @"default": @"", @"placeholder": field[2],
        }];
    }
    [items addObjectsFromArray:@[
        LGSwitchSetting(key(@"ClearBackground"),
                        LGLocalized(@"prefs.custom_views.clear_background.title"),
                        LGLocalized(@"prefs.custom_views.clear_background.subtitle"), YES),
        LGSectionSetting(LGLocalized(@"prefs.custom_views.appearance.title"),
                         LGLocalized(@"prefs.custom_views.appearance.subtitle")),
    ]];
    NSArray<NSDictionary *> *rendererItems =
        LGRendererItemsForHostAndPreferencePrefix(@"CustomViews", prefix);
    if (rendererItems.count > 1) {
        NSArray<NSDictionary *> *sharedItems = [rendererItems subarrayWithRange:
            NSMakeRange(1, rendererItems.count - 1)];
        [items addObjectsFromArray:sharedItems];
    }
    NSString *nonRemovableKey = key(@"APINonRemovable");
    if (![LGReadPreferenceObject(nonRemovableKey, @NO) boolValue]) {
        [items addObjectsFromArray:@[
            LGSectionSetting(@"", @""),
            LGNavSetting(LGLocalized(@"prefs.custom_views.delete_rule.title"),
                         LGLocalized(@"prefs.custom_views.delete_rule.subtitle"),
                         @"deleteCustomViewRule"),
        ]];
    }
    return items;
}

NSString *LGExportPreferencesJSONString(void) {
    NSMutableDictionary *preferences = [NSMutableDictionary dictionary];
    for (NSString *key in LGExportablePreferenceKeys()) {
        id value = LGReadPreferenceObject(key, nil);
        if (!value) continue;
        preferences[key] = value;
    }

    NSMutableDictionary *payload = [NSMutableDictionary dictionary];
    payload[@"format"] = @"liquidass-prefs";
    payload[@"version"] = @"1";
    payload[@"preferences"] = preferences;
    NSString *languageCode = LGCurrentPrefsLanguageCode();
    if (languageCode.length) {
        payload[@"ui_language"] = languageCode;
    }

    NSData *data = [NSJSONSerialization dataWithJSONObject:payload
                                                   options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                     error:nil];
    if (!data) return nil;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

BOOL LGImportPreferencesJSONString(NSString *jsonString, NSError **error) {
    if (!jsonString.length) {
        if (error) {
            *error = [NSError errorWithDomain:@"dylv.liquidass.prefs"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: LGLocalized(@"prefs.import_prefs.error_empty")}];
        }
        return NO;
    }

    NSData *data = [jsonString dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) {
        if (error) {
            *error = [NSError errorWithDomain:@"dylv.liquidass.prefs"
                                         code:2
                                     userInfo:@{NSLocalizedDescriptionKey: LGLocalized(@"prefs.import_prefs.error_invalid")}];
        }
        return NO;
    }

    NSDictionary *payload = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![payload isKindOfClass:[NSDictionary class]]) {
        if (error) {
            *error = [NSError errorWithDomain:@"dylv.liquidass.prefs"
                                         code:3
                                     userInfo:@{NSLocalizedDescriptionKey: LGLocalized(@"prefs.import_prefs.error_invalid")}];
        }
        return NO;
    }

    NSString *format = payload[@"format"];
    NSString *version = payload[@"version"];
    if (![format isKindOfClass:[NSString class]] ||
        ![format isEqualToString:@"liquidass-prefs"] ||
        ![version isKindOfClass:[NSString class]] ||
        ![version isEqualToString:@"1"]) {
        if (error) {
            *error = [NSError errorWithDomain:@"dylv.liquidass.prefs"
                                         code:6
                                     userInfo:@{NSLocalizedDescriptionKey: LGLocalized(@"prefs.import_prefs.error_invalid")}];
        }
        return NO;
    }

    NSDictionary *preferences = payload[@"preferences"];
    if (![preferences isKindOfClass:[NSDictionary class]]) {
        if (error) {
            *error = [NSError errorWithDomain:@"dylv.liquidass.prefs"
                                         code:4
                                     userInfo:@{NSLocalizedDescriptionKey: LGLocalized(@"prefs.import_prefs.error_invalid")}];
        }
        return NO;
    }

    NSSet<NSString *> *allowedKeys = [NSSet setWithArray:LGExportablePreferenceKeys()];
    __block NSUInteger importedCount = 0;
    [preferences enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
        (void)stop;
        if (![key isKindOfClass:[NSString class]]) return;
        if (![allowedKeys containsObject:key]) return;
        if (!obj || obj == [NSNull null]) {
            LGRemovePreference(key);
        } else {
            LGWritePreferenceObject(key, obj);
        }
        importedCount += 1;
    }];

    NSString *languageCode = payload[@"ui_language"];
    if ([languageCode isKindOfClass:[NSString class]] && languageCode.length) {
        LGSetCurrentPrefsLanguageCode(languageCode);
    }

    [[NSNotificationCenter defaultCenter] postNotificationName:kLGPrefsUIRefreshNotification object:nil];
    [[NSNotificationCenter defaultCenter] postNotificationName:kLGPrefsLanguageChangedNotification object:nil];

    if (importedCount == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"dylv.liquidass.prefs"
                                         code:5
                                     userInfo:@{NSLocalizedDescriptionKey: LGLocalized(@"prefs.import_prefs.error_empty")}];
        }
        return NO;
    }
    return YES;
}

void LGResetAllPreferences(void) {
    CFArrayRef allKeys = CFPreferencesCopyKeyList((__bridge CFStringRef)LGPrefsDomain,
                                                  kCFPreferencesCurrentUser,
                                                  kCFPreferencesAnyHost);
    NSArray *keys = CFBridgingRelease(allKeys);
    for (id key in keys) {
        if (![key isKindOfClass:[NSString class]]) continue;
        if ([(NSString *)key isEqualToString:@"Global.Enabled"]) continue;
        if ([(NSString *)key hasPrefix:kLGDynamicDefaultPrefix]) continue;
        LGRemovePreference((NSString *)key);
    }
    [LGPrefsUIStateDefaults() removeObjectForKey:kLGPrefsLanguageKey];
    LGSynchronizeSurfaceStateDefaults();
    [[NSNotificationCenter defaultCenter] postNotificationName:kLGPrefsUIRefreshNotification object:nil];
    [[NSNotificationCenter defaultCenter] postNotificationName:kLGPrefsLanguageChangedNotification object:nil];
}

void LGResetPreferencesForKeys(NSArray<NSString *> *keys) {
    if (![keys isKindOfClass:[NSArray class]] || keys.count == 0) return;

    NSMutableOrderedSet<NSString *> *uniqueKeys = [NSMutableOrderedSet orderedSet];
    for (id key in keys) {
        if (![key isKindOfClass:[NSString class]]) continue;
        if (![(NSString *)key length]) continue;
        if ([(NSString *)key isEqualToString:@"Global.Enabled"]) continue;
        if ([(NSString *)key hasPrefix:kLGDynamicDefaultPrefix]) continue;
        [uniqueKeys addObject:(NSString *)key];
    }
    if (uniqueKeys.count == 0) return;

    for (NSString *key in uniqueKeys) {
        LGRemovePreference(key);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:kLGPrefsUIRefreshNotification object:nil];
}
