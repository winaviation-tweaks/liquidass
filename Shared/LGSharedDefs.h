#pragma once

// log path
#include <TargetConditionals.h>

#if TARGET_OS_SIMULATOR
#define LG_ACCESSIBILITY_ROOT "/tmp"
#else // apparently the only path backboardd could write to outside /tmp/ or /var/jb/*
#define LG_ACCESSIBILITY_ROOT "/var/mobile/Library/Accessibility"
#endif

// pref storage
#import <Foundation/Foundation.h>
#import <TargetConditionals.h>
#import <stdlib.h>

#if __has_include(<roothide.h>)
#import <roothide.h>
#else
#ifndef jbroot
#define jbroot(path) (path)
#endif
#endif

#if defined(LG_BACKBOARDD_PROCESS)
NSString *LGRendererJailbreakPath(NSString *path);
#endif

static inline NSString *LGPreferencesPath(void) {
#if TARGET_OS_SIMULATOR
    const char *directory = getenv("SIMULATOR_SHARED_RESOURCES_DIRECTORY");
    NSString *root = directory ? [NSString stringWithUTF8String:directory] : NSHomeDirectory();
    return [root stringByAppendingPathComponent:@"Library/Preferences/dylv.liquidassprefs.plist"];
#else
#if defined(LG_BACKBOARDD_PROCESS)
    return LGRendererJailbreakPath(@"/var/mobile/Library/Preferences/dylv.liquidassprefs.plist");
#else
    return jbroot(@"/var/mobile/Library/Preferences/dylv.liquidassprefs.plist");
#endif
#endif
}

// display corner radii
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <notify.h>
#include <math.h>

@class UIScreen;

static inline BOOL LGIsBackboarddProcess(void) {
#if defined(LG_BACKBOARDD_PROCESS)
    return YES;
#else
    static BOOL backboardd;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        backboardd = [NSProcessInfo.processInfo.processName isEqualToString:@"backboardd"];
    });
    return backboardd;
#endif
}

static inline UIScreen *LGMainScreen(void) {
    // UIKit being loaded doesnt mean backboardd can use UIScreen
    if (LGIsBackboarddProcess()) return nil;
    Class screenClass = NSClassFromString(@"UIScreen");
    SEL selector = NSSelectorFromString(@"mainScreen");
    return [screenClass respondsToSelector:selector]
        ? ((UIScreen *(*)(id, SEL))objc_msgSend)(screenClass, selector) : nil;
}

static inline CGFloat LGDefaultDisplayCornerRadius(void) {
    static int token;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        token = -1;
        notify_register_check("dylv.liquidglass.displayCornerRadius", &token);
    });
#if !defined(LG_BACKBOARDD_PROCESS)
    BOOL springBoard = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"];
    uint64_t published = 0;
    if (!springBoard && token >= 0) notify_get_state(token, &published);
    if (published > 0) return (CGFloat)(published - 1) / 1000;
    SEL radiusSelector = NSSelectorFromString(@"_displayCornerRadius");
    id screen = LGMainScreen();
    if (screen) {
        CGFloat radius = [screen respondsToSelector:radiusSelector]
            ? ((CGFloat (*)(id, SEL))objc_msgSend)(screen, radiusSelector) : 0;
        if (!isfinite(radius) || radius < 0) radius = 39;
        if (springBoard && token >= 0) {
            static uint64_t lastPublished;
            uint64_t value = (uint64_t)llround(radius * 1000) + 1;
            // cover sheet calls this every tick, skip the ipc if nothing changed
            if (__atomic_load_n(&lastPublished, __ATOMIC_RELAXED) != value &&
                notify_set_state(token, value) == NOTIFY_STATUS_OK)
                __atomic_store_n(&lastPublished, value, __ATOMIC_RELAXED);
        }
        return radius;
    }
#else
#endif
    uint64_t value = 0;
    if (token >= 0) notify_get_state(token, &value);
    return value > 0 ? (CGFloat)(value - 1) / 1000 : 39;
}

static inline CGFloat LGDefaultDisplayBezelWidth(void) {
    CGFloat radius = LGDefaultDisplayCornerRadius();
    return radius > 0 ? radius : 39;
}

// formerly LGSharedSupport.h
FOUNDATION_EXPORT NSString * const LGPrefsDomain;
FOUNDATION_EXPORT CFStringRef const LGPrefsChangedNotification;
FOUNDATION_EXPORT const char * const LGPrefsChangedNotificationCString;
FOUNDATION_EXPORT const char * const LGPrefsRespringNotificationCString;

static const BOOL LGDefaultGlobalEnabled = YES;
static NSString * const LGDefaultSpecularType = @"ios27";
static const BOOL LGDefaultQuickActionsDispersionEnabled = NO;

NSString *LGMainBundleIdentifier(void);
BOOL LGIsSpringBoardProcess(void);
BOOL LGIsAtLeastiOS16(void);
static inline NSInteger LGOSMajorVersion(void) { return NSProcessInfo.processInfo.operatingSystemVersion.majorVersion; }
BOOL LGBackboardSafeModeActive(void);
void LGClearBackboardSafeMode(void);
BOOL LGPerformPreferencesTransaction(BOOL (^operation)(NSError **error), NSError **error);
BOOL LGCommitPreferencesLocked(NSDictionary *values, NSArray<NSString *> *removals, NSError **error);

NSString *LGRWBDefaultWidgetBundleIDsText(void);

FOUNDATION_EXPORT const CGFloat LGKeyboardDefaultCornerRadius;
FOUNDATION_EXPORT const CGFloat LGKeyboardDefaultOverhang;
FOUNDATION_EXPORT const CGFloat LGKeyboardDefaultKeyRadius;

BOOL LG_prefBool(NSString *key, BOOL fallback);
CGFloat LG_prefFloat(NSString *key, CGFloat fallback);
NSInteger LG_prefInteger(NSString *key, NSInteger fallback);
NSString *LG_prefString(NSString *key, NSString *fallback);
BOOL LGHasExplicitPreferenceValue(NSString *key);
BOOL LG_globalEnabled(void);
void LGReloadPreferences(void);
void LGObservePreferenceChanges(dispatch_block_t block);
// runs on main, never unregistered
void LGObserveDarwin(CFStringRef name, dispatch_block_t handler);
void LGTerminateProcesses(NSArray<NSString *> *names);

BOOL LGDebugLoggingEnabled(void);
void LGLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
// logs even with debug off, dont call per frame
void LGLogAlways(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

// formerly LGHostRegistry.h
#include <stddef.h>
#include <string.h>
#include <stdbool.h>
#include <stdint.h>
#include <ctype.h>

static inline bool LGDecodeRGBAHex(const char *hex, float components[4]) {
    if (!hex || !components) return false;
    while (isspace((unsigned char)*hex)) hex++;
    if (*hex == '#') hex++;
    uint32_t rgba = 0;
    size_t length = 0;
    while (hex[length] && !isspace((unsigned char)hex[length])) {
        unsigned char digit = (unsigned char)hex[length];
        int value = digit >= '0' && digit <= '9' ? digit - '0' :
            digit >= 'a' && digit <= 'f' ? digit - 'a' + 10 :
            digit >= 'A' && digit <= 'F' ? digit - 'A' + 10 : -1;
        if (value < 0 || length >= 8) return false;
        rgba = (rgba << 4) | (uint32_t)value;
        length++;
    }
    const char *tail = hex + length;
    while (isspace((unsigned char)*tail)) tail++;
    if (*tail || (length != 6 && length != 8)) return false;
    if (length == 6) rgba = (rgba << 8) | 0xff;
    components[0] = ((rgba >> 24) & 0xff) / 255.0f;
    components[1] = ((rgba >> 16) & 0xff) / 255.0f;
    components[2] = ((rgba >> 8) & 0xff) / 255.0f;
    components[3] = (rgba & 0xff) / 255.0f;
    return true;
}

typedef struct {
    const char *identifier;
    const char *filterType;
    const char *preferencePrefix;
    float cornerRadiusRatio;
    float bezelWidthPoints;
    float glassThickness;
    float refractionScale;
    float refractiveIndex;
    float blur;
    float specularOpacity;
    float dispersionStrength;
    const char *lightTintHex;
    const char *darkTintHex;
    int vibrancyProfile;
} LGHostDefinition;

typedef struct {
    float black, white, saturation;             // light mode
    float darkBlack, darkWhite, darkSaturation; // dark mode
} LGVibrancyProfile;
// from designlibrary
static const LGVibrancyProfile kLGVibrancyProfiles[] = {
    { 0.000f, 1.000f, 1.000f,   0.000f, 1.000f, 1.000f }, // none
    { 0.500f, 1.030f, 1.000f,   0.200f, 0.600f, 1.000f }, // regular, menu, notification center
    { 0.075f, 1.150f, 1.060f,   0.075f, 1.150f, 1.060f }, // clear
    { 0.450f, 0.900f, 0.800f,   0.100f, 0.400f, 0.800f }, // keyboard
    { 0.850f, 1.030f, 1.000f,   0.100f, 0.450f, 1.000f }, // tabbar
    { 0.100f, 0.920f, 1.050f,   0.075f, 0.950f, 1.060f }, // dock
    { 0.120f, 0.800f, 1.200f,   0.050f, 0.300f, 0.800f }, // app icon and widget (probably)
    { 0.200f, 1.100f, 1.600f,   0.200f, 1.100f, 1.600f }, // control center
    { 0.100f, 1.000f, 1.000f,   0.100f, 1.000f, 1.000f }, // slider
    { 0.767742f, 1.030f, 1.100f,  0.100f, 0.579032f, 1.300f }, // toolbar buttons and address field
};

//    host            filter                            pref               corner          bezel      thick   refr  index  blur  spec   disp   light        dark         vib
#define LG_HOST_REGISTRY(X) \
    X(Default,        "dylv.liquidglass.refraction",    "Default",         28.0f / 220.0f, 20.00f,    108.0f, 2.6f, 1.80f, 1.0f, 1.0f,  1.00f, "#00000000", "#00000000", 2) \
    X(FolderIcon,     "dylv.liquidglass.folder",        "FolderIcon",      28.0f / 220.0f, 24.00f,    108.0f, 2.6f, 1.80f, 1.0f, 1.0f,  0.50f, "#00000000", "#00000000", 2) \
    X(OpenFolder,     "dylv.liquidglass.openfolder",    "OpenFolder",      28.0f / 220.0f, 24.00f,    108.0f, 2.6f, 1.80f, 0.0f, 1.0f,  0.00f, "#00000000", "#00000000", 2) \
    X(Dock,           "dylv.liquidglass.dock",          "Dock",            0.35f,          18.00f,    120.0f, 2.6f, 1.60f, 3.0f, 1.0f,  0.00f, "#FFFFFF1A", "#0000001A", 5) \
    X(Banner,         "dylv.liquidglass.banner",        "Banner",          28.0f / 220.0f, 12.00f,    132.0f, 1.6f, 1.60f, 3.0f, 1.0f,  0.00f, "#FFFFFF66", "#00000066", 1) \
    X(Notification,   "dylv.liquidglass.notification",  "Notification",    28.0f / 220.0f, 12.00f,    132.0f, 1.6f, 1.60f, 3.0f, 1.0f,  0.00f, "#00000000", "#00000000", 2) \
    X(ControlCenter,  "dylv.liquidglass.cc",            "ControlCenter",   28.0f / 220.0f, 16.00f,    120.0f, 1.8f, 1.60f, 0.0f, 1.0f,  1.00f, "#00000000", "#00000000", 7) \
    X(AppLibrary,     "dylv.liquidglass.applibpod",     "AppLibrary",      28.0f / 220.0f, 25.00f,    120.0f, 2.2f, 1.60f, 0.0f, 1.0f,  1.00f, "#00000000", "#00000000", 2) \
    X(AppLibSearch,   "dylv.liquidglass.applibsearch",  "AppLibSearch",    0.50f,          25.00f,    108.0f, 1.8f, 1.60f, 0.0f, 1.0f,  1.00f, "#00000000", "#00000000", 2) \
    X(Spotlight,      "dylv.liquidglass.spotlight",     "Spotlight",       0.50f,          25.00f,    108.0f, 1.8f, 1.60f, 0.0f, 1.0f,  1.00f, "#FFFFFF66", "#00000066", 1) \
    X(SearchPill,     "dylv.liquidglass.searchpill",    "SearchPill",      0.50f,          15.00f,    108.0f, 1.6f, 1.60f, 1.0f, 1.0f,  0.50f, "#00000000", "#00000000", 2) \
    X(Widgets,        "dylv.liquidglass.widget",        "Widgets",         28.0f / 220.0f, 30.00f,    120.0f, 2.2f, 1.60f, 1.0f, 1.0f,  0.50f, "#00000000", "#00000000", 2) \
    X(ContextMenu,    "dylv.liquidglass.contextmenu",   "ContextMenu",     28.0f / 220.0f, 32.00f,    120.0f, 1.8f, 1.80f, 10.0f, 1.0f,  0.50f, "#FFFFFF66", "#00000066", 1) \
    X(Alerts,         "dylv.liquidglass.alerts",        "Alerts",          28.0f / 220.0f, 32.00f,    120.0f, 1.6f, 1.60f, 8.0f, 1.0f,  0.50f, "#FFFFFF66", "#00000066", 1) \
    X(QuickActions,   "dylv.liquidglass.quickaction",   "QuickActions",    0.50f,          16.00f,    96.00f, 2.0f, 1.80f, 1.0f, 1.0f,  1.00f, "#00000000", "#00000000", 2) \
    X(Passcode,       "dylv.liquidglass.passcode",      "Passcode",        0.50f,          28.00f,    96.00f, 2.2f, 1.60f, 1.0f, 1.0f,  1.00f, "#00000000", "#00000000", 2) \
    X(Clock,          "dylv.liquidglass.clock",         "Clock",           0.00f,          9.000f,    120.0f, 1.4f, 1.60f, 6.0f, 1.0f,  0.00f, "#00000000", "#00000000", 0) \
    X(ClockEditor,    "dylv.liquidglass.clockeditor",   "Clock",           0.00f,          9.000f,    120.0f, 1.4f, 1.60f, 6.0f, 1.0f,  0.00f, "#00000000", "#00000000", 0) \
    X(TextLoupe,      "dylv.liquidglass.textloupe",     "TextLoupe",       0.50f,          10.00f,    108.0f, 2.6f, 1.60f, 6.0f, 1.0f,  0.50f, "#00000000", "#00000000", 8) \
    X(PrefsSlider,    "dylv.liquidglass.prefsslider",   "PrefsSlider",     0.50f,          10.00f,    108.0f, 2.6f, 1.60f, 0.0f, 1.0f,  1.00f, "#00000000", "#00000000", 8) \
    X(PrefsSwitch,    "dylv.liquidglass.prefsswitch",   "PrefsSwitch",     0.50f,          6.000f,    108.0f, 2.6f, 1.60f, 0.0f, 1.0f,  1.00f, "#00000000", "#00000000", 8) \
    X(PrefsButton,    "dylv.liquidglass.prefsbutton",   "PrefsButton",     0.50f,          16.00f,    108.0f, 2.0f, 1.60f, 3.0f, 1.0f,  1.00f, "#FFFFFF00", "#00000000", 9) \
    X(PrefsSegment,   "dylv.liquidglass.prefssegment",  "PrefsSegment",    0.50f,          16.00f,    132.0f, 1.0f, 1.20f, 0.0f, 1.0f,  0.50f, "#00000000", "#00000000", 8) \
    X(CoverSheet,     "dylv.liquidglass.coversheet",    "CoverSheet",      0.00f,          39.00f,    192.0f, 1.0f, 1.20f, 0.0f, 0.0f,  1.00f, "#0000002E", "#0000002E", 0) \
    X(TabBar,         "dylv.liquidglass.tabbar",        "TabBar",          0.50f,          20.00f,    108.0f, 2.2f, 1.80f, 3.0f, 1.0f,  1.00f, "#FFFFFF40", "#00000040", 4) \
    X(TabBarSelection,"dylv.liquidglass.tabbarselect",  "TabBarSelection", 0.50f,          12.00f,    132.0f, 1.2f, 1.60f, 0.0f, 1.0f,  0.50f, "#00000000", "#00000000", 8) \
    X(Keyboard,       "dylv.liquidglass.keyboard",      "Keyboard",        28.0f / 220.0f, 26.00f,    120.0f, 1.8f, 1.60f, 8.0f, 1.0f,  0.50f, "#E8EDFA4D", "#1A1A1C59", 3) \
    X(AppIcons,       "dylv.liquidglass.appicons",      "AppIcons",        28.0f / 220.0f, 24.00f,    108.0f, 2.6f, 1.80f, 1.0f, 1.0f,  1.00f, "#00000000", "#00000000", 2) \
    X(AssistiveTouch, "dylv.liquidglass.assistivetouch","AssistiveTouch",  0.50f,          22.80f,    120.0f, 2.6f, 2.10f, 3.0f, 0.35f, 0.00f, "#00000000", "#00000000", 1) \
    X(VolumeHUD,      "dylv.liquidglass.volumehud",     "VolumeHUD",       0.50f,          16.00f,    120.0f, 1.6f, 1.80f, 5.0f, 0.35f, 1.00f, "#FFFFFF66", "#00000066", 1) \
    X(PillHUD,        "dylv.liquidglass.pillhud",       "PillHUD",         0.50f,          17.50f,    120.0f, 2.2f, 1.70f, 1.0f, 0.35f, 1.00f, "#FFFFFF66", "#00000066", 1) \
    X(CustomViews,    "dylv.liquidglass.custom",        "CustomViews",     0.15f,          16.00f,    100.0f, 1.5f, 1.50f, 8.0f, 0.50f, 1.00f, "#00000000", "#00000000", 2)

enum LGHostIdentifier {
#define LG_HOST_ENUM(identifier, ...) LGHostIdentifier##identifier,
    LG_HOST_REGISTRY(LG_HOST_ENUM)
#undef LG_HOST_ENUM
    LGHostIdentifierCount
};

static const LGHostDefinition kLGHostRegistry[LGHostIdentifierCount] = {
#define LG_HOST_ENTRY(identifier, filter, prefix, radius, bezel, thickness, refraction, index, blurValue, specular, dispersion, lightTint, darkTint, vibrancy) \
    { #identifier, filter, prefix, radius, bezel, thickness, refraction, index, blurValue, specular, dispersion, lightTint, darkTint, vibrancy },
    LG_HOST_REGISTRY(LG_HOST_ENTRY)
#undef LG_HOST_ENTRY
};

static inline enum LGHostIdentifier LGHostIdentifierForDefinition(const LGHostDefinition *host) {
    return host ? (enum LGHostIdentifier)(host - kLGHostRegistry) : LGHostIdentifierCount;
}

static inline const LGHostDefinition *LGHostDefinitionForPreferencePrefix(const char *prefix) {
    if (!prefix) return NULL;
    for (size_t i = 0; i < LGHostIdentifierCount; ++i)
        if (strcmp(kLGHostRegistry[i].preferencePrefix, prefix) == 0) return &kLGHostRegistry[i];
    return NULL;
}

static inline const LGHostDefinition *LGHostDefinitionForFilterType(const char *filterType) {
    if (!filterType) return NULL;
    for (size_t i = 0; i < LGHostIdentifierCount; ++i) {
        const char *base = kLGHostRegistry[i].filterType;
        size_t length = strlen(base);

        if (strncmp(filterType, base, length) == 0 &&
            (filterType[length] == '\0' || filterType[length] == '.')) return &kLGHostRegistry[i];
    }
    return NULL;
}

static inline enum LGHostIdentifier LGHostIdentifierForFilterType(const char *filterType) {
    return LGHostIdentifierForDefinition(LGHostDefinitionForFilterType(filterType));
}

#ifdef __OBJC__
#import <Foundation/Foundation.h>
static inline NSArray<NSNumber *> *LGGlassParameterRange(NSString *field, NSString *hostPrefix) {
    static NSDictionary *ranges;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ranges = @{
            @"BezelWidth": @[@0.0, @80.0], @"GlassThickness": @[@0.0, @500.0],
            @"RefractionScale": @[@0.0, @5.0], @"RefractiveIndex": @[@1.0, @5.0],
            @"SpecularOpacity": @[@0.0, @1.0], @"Blur": @[@0.0, @50.0],
            @"CustomScale": @[@0.1, @1.5]
        };
    });
    if ([field isEqualToString:@"DispersionStrength"]) {
        if ([hostPrefix isEqualToString:@"CustomViews"]) return @[@0.0, @10.0];
        return @[@1.0, [hostPrefix isEqualToString:@"CoverSheet"] ? @10.0 : @2.0];
    }
    return ranges[field];
}

static inline NSDictionary *LGCustomViewDefaultConfiguration(NSString *name) {
    const LGHostDefinition *host = &kLGHostRegistry[LGHostIdentifierCustomViews];
    return @{
        @"Name": name ?: @"", @"Enabled": @YES, @"TargetClass": @"",
        @"ParentClass": @"", @"GrandparentClass": @"", @"AncestorClass": @"",
        @"ChildClass": @"", @"GrandchildClass": @"", @"DescendantClass": @"", @"SiblingClass": @"",
        @"ClearBackground": @YES, @"BezelWidth": @(host->bezelWidthPoints),
        @"GlassThickness": @(host->glassThickness), @"RefractionScale": @(host->refractionScale),
        @"RefractiveIndex": @(host->refractiveIndex), @"DispersionEnabled": @((BOOL)(host->dispersionStrength > 0.001)),
        @"DispersionStrength": @(host->dispersionStrength),
        @"SpecularMode": !strcmp(host->preferencePrefix, "CoverSheet") ? @"none"
            : host->specularOpacity > 0.001 ? @"glass" : @"border",
        @"SpecularOpacity": @(host->specularOpacity), @"Blur": @(host->blur),
        @"CustomScaleEnabled": @NO, @"CustomScale": @1.0,
        @"LightTintColor": [NSString stringWithUTF8String:host->lightTintHex],
        @"DarkTintColor": [NSString stringWithUTF8String:host->darkTintHex]
    };
}

static inline BOOL LGCustomViewIdentifierIsValid(id identifier) {
    if (![identifier isKindOfClass:NSString.class] || ![identifier length] || [identifier length] > 96)
        return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"];
    return [identifier rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound;
}

static inline NSDictionary *LGCustomViewFieldMetadata(NSString *field) {
    id value = LGCustomViewDefaultConfiguration(@"")[field];
    if (!value) return nil;
    BOOL numeric = [value isKindOfClass:NSNumber.class];
    BOOL boolean = numeric && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
    BOOL color = [field isEqualToString:@"LightTintColor"] || [field isEqualToString:@"DarkTintColor"];
    NSMutableDictionary *metadata = [@{@"type": boolean ? @"switch" : numeric ? @"slider" :
        color ? @"color" : @"string", @"default": value} mutableCopy];
    NSArray *range = LGGlassParameterRange(field, @"CustomViews");
    if (range) { metadata[@"min"] = range[0]; metadata[@"max"] = range[1]; }
    if ([field isEqualToString:@"SpecularMode"]) metadata[@"values"] = @[@"none", @"border", @"glass"];
    return metadata;
}

static inline NSArray<NSString *> *LGCustomViewRuleKeys(NSString *ruleID) {
    NSMutableOrderedSet *suffixes = [NSMutableOrderedSet orderedSetWithArray:
        LGCustomViewDefaultConfiguration(@"").allKeys];
    [suffixes addObjectsFromArray:@[@"SpecularEnabled", @"Quality", @"CornerRadius",
        @"APIManaged", @"APINonRemovable", @"APIHiddenFromPrefs", @"APIDefaults", @"APIUserOverrides"]];
    NSMutableArray *keys = [NSMutableArray arrayWithCapacity:suffixes.count];
    for (NSString *suffix in suffixes)
        [keys addObject:[NSString stringWithFormat:@"CustomViews.Rule.%@.%@", ruleID ?: @"", suffix]];
    return keys;
}
#endif

// formerly LGCoverSheetState.h
#ifndef LG_COVER_SHEET_STATE_H
#define LG_COVER_SHEET_STATE_H

#include <stdbool.h>
#include <stdint.h>
#include <fcntl.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#if __has_include(<roothide.h>)
#include <roothide.h>
#else
#ifndef jbroot
#define jbroot(path) (path)
#endif
#endif

#define LG_COVER_SHEET_STATE_MAGIC 0x4c474353u
static inline const char *LGCoverSheetStatePath(void) {
    return LG_ACCESSIBILITY_ROOT "/liquidglass-coversheet-state.bin";
}

typedef struct {
    uint32_t magic;
    uint32_t sequence;
    uint32_t active;

    uint32_t deviceOrientation;
    float originXRatio;
    float originYRatio;
    float pixelsPerPoint;
} LGCoverSheetSharedState;

static inline void
LGCoverSheetWriteSharedState(bool active, float originXRatio,
                             float originYRatio, float pixelsPerPoint,
                             uint32_t deviceOrientation) {
    LGCoverSheetSharedState state = {};
    state.magic = LG_COVER_SHEET_STATE_MAGIC;
    state.active = active ? 1u : 0u;
    state.deviceOrientation = deviceOrientation;
    state.originXRatio = originXRatio;
    state.originYRatio = originYRatio;
    state.pixelsPerPoint = pixelsPerPoint;
    static uint32_t writeSequence;
#if TARGET_OS_SIMULATOR
    // main thread only, stays open during a pull
    static int fd = -1;
    static LGCoverSheetSharedState lastWritten;
    if (fd >= 0 && memcmp(&state, &lastWritten, sizeof(state)) == 0) return;
    if (fd < 0) {
        fd = open(LGCoverSheetStatePath(), O_RDWR | O_CREAT | O_CLOEXEC, 0666);
        if (fd < 0) return;
        if (ftruncate(fd, (off_t)sizeof(state)) != 0) {
            close(fd);
            fd = -1;
            return;
        }
    }
    lastWritten = state;
    state.sequence = (writeSequence += 2u);
    if (pwrite(fd, &state, sizeof(state), 0) != (ssize_t)sizeof(state) || !active) {
        close(fd);
        fd = -1;
    }
#else
    int fd = open(LGCoverSheetStatePath(), O_RDWR | O_CREAT, 0666);
    if (fd < 0) return;
    state.sequence = (writeSequence += 2u);
    if (ftruncate(fd, (off_t)sizeof(state)) == 0)
        pwrite(fd, &state, sizeof(state), 0);
    close(fd);
#endif
}

static inline bool
LGCoverSheetReadSharedState(LGCoverSheetSharedState *snapshot) {
    if (!snapshot) return false;
    int fd = open(LGCoverSheetStatePath(), O_RDONLY);
    if (fd < 0) return false;

    bool valid = false;
    LGCoverSheetSharedState first = {}, second = {};
    for (int attempt = 0; attempt < 4 && !valid; attempt++) {
        if (pread(fd, &first, sizeof(first), 0) != (ssize_t)sizeof(first)) break;
        if (first.magic != LG_COVER_SHEET_STATE_MAGIC || (first.sequence & 1u)) break;
        if (pread(fd, &second, sizeof(second), 0) != (ssize_t)sizeof(second)) break;
        if (first.sequence == second.sequence) {
            *snapshot = first;
            valid = true;
        }
    }
    close(fd);
    return valid;
}

#endif

// lens rect state
#include <stdbool.h>
#include <stdint.h>
#include <notify.h>

enum {
    LGLensRectSlotPrefsSegment = 0,
    LGLensRectSlotTabBarSelection = 1,
    LGLensRectSlotNowPlayingArtwork = 2,
    LGLensRectSlotPrefsSegmentZoom = 3,
    LGLensRectSlotPrefsSwitchZoom = 4,
    LGLensRectSlotCount = 5,
};

#define LG_SWITCH_ZOOM_MIN 0.35f
#define LG_SWITCH_ZOOM_MAX 0.85f

typedef struct {
    uint32_t active;
    float originXRatio;
    float originYRatio;
    float widthRatio;
    float heightRatio;
} LGLensRectSlot;

static inline const char *LGLensRectNotifyName(uint32_t slotIndex) {
    switch (slotIndex) {
        case LGLensRectSlotPrefsSegment:
            return "dylv.liquidglass.lensrect.prefssegment";
        case LGLensRectSlotTabBarSelection:
            return "dylv.liquidglass.lensrect.tabbarselect";
        case LGLensRectSlotNowPlayingArtwork:
            return "dylv.liquidglass.lensrect.npartwork";
        case LGLensRectSlotPrefsSegmentZoom:
            return "dylv.liquidglass.lensrect.prefssegment.zoomscale";
        case LGLensRectSlotPrefsSwitchZoom:
            return "dylv.liquidglass.lensrect.prefsswitch.zoomscale";
        default:
            return NULL;
    }
}

static inline int LGLensRectToken(uint32_t slotIndex) {
    static int sTokens[LGLensRectSlotCount];
    static bool sRegistered[LGLensRectSlotCount];
    if (slotIndex >= (uint32_t)LGLensRectSlotCount) return -1;
    if (!sRegistered[slotIndex]) {
        const char *name = LGLensRectNotifyName(slotIndex);
        if (!name) return -1;
        int token = 0;
        if (notify_register_check(name, &token) != NOTIFY_STATUS_OK) return -1;
        sTokens[slotIndex] = token;
        sRegistered[slotIndex] = true;
    }
    return sTokens[slotIndex];
}

#define LG_LENS_RECT_RATIO_MIN  (-0.5f)
#define LG_LENS_RECT_RATIO_SPAN (2.0f)

static inline uint64_t LGLensRectQuantize(float ratio) {
    float t = (ratio - LG_LENS_RECT_RATIO_MIN) / LG_LENS_RECT_RATIO_SPAN;
    if (!(t > 0.f)) t = 0.f;
    if (t > 1.f) t = 1.f;
    return (uint64_t)(t * 65535.f + 0.5f);
}

static inline float LGLensRectDequantize(uint64_t raw) {
    return (float)(raw & 0xffffu) / 65535.f * LG_LENS_RECT_RATIO_SPAN
         + LG_LENS_RECT_RATIO_MIN;
}

static inline bool LGLensRectWrite(uint32_t slotIndex, bool active,
                                   float originXRatio, float originYRatio,
                                   float widthRatio, float heightRatio) {
    int token = LGLensRectToken(slotIndex);
    if (token < 0) return false;
    uint64_t packed = 0;
    if (active) {
        packed = (LGLensRectQuantize(originXRatio) << 48) |
                 (LGLensRectQuantize(originYRatio) << 32) |
                 (LGLensRectQuantize(widthRatio)   << 16) |
                  LGLensRectQuantize(heightRatio);
    }
    return notify_set_state(token, packed) == NOTIFY_STATUS_OK;
}

static inline bool LGLensRectRead(uint32_t slotIndex, LGLensRectSlot *out) {
    if (!out) return false;
    int token = LGLensRectToken(slotIndex);
    if (token < 0) return false;
    uint64_t packed = 0;
    if (notify_get_state(token, &packed) != NOTIFY_STATUS_OK) return false;
    out->originXRatio = LGLensRectDequantize(packed >> 48);
    out->originYRatio = LGLensRectDequantize(packed >> 32);
    out->widthRatio   = LGLensRectDequantize(packed >> 16);
    out->heightRatio  = LGLensRectDequantize(packed);
    out->active = (out->widthRatio > 0.f && out->heightRatio > 0.f) ? 1u : 0u;
    return out->active != 0u;
}

// clock field
#include <TargetConditionals.h>
#include <stdint.h>
#include <stdbool.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <math.h>

#define LG_CLOCK_FIELD_MAGIC 0x4c474446u
#define LG_CLOCK_FIELD_CAPACITY (1024u * 1024u * sizeof(float))
#define LG_CLOCK_POSTER_SLOTS 16

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint64_t sequence;
    uint64_t producer;
    uint64_t generation;
    uint64_t consumedGeneration;
    uint32_t width;
    uint32_t height;
    float pointWidth;
    float pointHeight;
    uint32_t orientation;
} LGClockFieldHeader;

#ifdef __cplusplus
extern "C" {
#endif
LGClockFieldHeader *LGClockEditorFieldMap(bool create);
LGClockFieldHeader *LGClockPosterFieldMap(bool create, unsigned slot);
#ifdef __cplusplus
}
#endif

static inline LGClockFieldHeader *LGClockFieldMap(bool create) {
    static LGClockFieldHeader *mapping;
    if (mapping) return mapping;
#if TARGET_OS_SIMULATOR
    const char *path = "/tmp/liquidglass-clock-field.bin";
#else
    const char *path = LG_ACCESSIBILITY_ROOT "/liquidglass-clock-field.bin";
#endif
    int descriptor = open(path, O_RDWR | O_CLOEXEC | O_NOFOLLOW | (create ? O_CREAT : 0), 0600);
    if (descriptor < 0) return NULL;
    struct stat info;
    size_t length = sizeof(LGClockFieldHeader) + LG_CLOCK_FIELD_CAPACITY;
    if (fstat(descriptor, &info) || !S_ISREG(info.st_mode) ||
        (create && info.st_uid != getuid()) ||
        (create && ftruncate(descriptor, (off_t)length)) ||
        (!create && info.st_size != (off_t)length)) {
        close(descriptor);
        return NULL;
    }
#if !TARGET_OS_SIMULATOR
    if (fcntl(descriptor, F_SETPROTECTIONCLASS, 4) < 0) {
        close(descriptor);
        return NULL;
    }
#endif
    void *bytes = mmap(NULL, length, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0);
    close(descriptor);
    if (bytes == MAP_FAILED) return NULL;
    mapping = (LGClockFieldHeader *)bytes;
    return mapping;
}

static inline bool LGClockFieldValid(const LGClockFieldHeader *header) {
    return header->magic == LG_CLOCK_FIELD_MAGIC && header->version == 2 &&
        header->producer && header->generation && header->width && header->height &&
        header->width <= 1024 && header->height <= 1024 &&
        (uint64_t)header->width * header->height * sizeof(float) <= LG_CLOCK_FIELD_CAPACITY &&
        isfinite(header->pointWidth) && isfinite(header->pointHeight) &&
        header->pointWidth > 0 && header->pointHeight > 0 &&
        (header->orientation >= 1 && header->orientation <= 4) &&
        header->pointWidth <= 2048 && header->pointHeight <= 2048;
}
