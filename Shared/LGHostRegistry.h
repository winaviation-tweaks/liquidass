#pragma once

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
} LGHostDefinition;

//    host            filter                            pref             corner          bezel      thick   refr  index  blur  spec   disp   light        dark
#define LG_HOST_REGISTRY(X) \
    X(Default,        "dylv.liquidglass.refraction",   "Default",         28.0f / 220.0f, 20.00f,    108.0f, 2.6f, 1.80f, 1.0f, 1.0f,  2.00f, "#FFFFFF00", "#00000000") \
    X(FolderIcon,     "dylv.liquidglass.folder",       "FolderIcon",      28.0f / 220.0f, 13.75f,    108.0f, 2.6f, 1.80f, 1.0f, 1.0f,  1.00f, "#FFFFFF12", "#FFFFFF12") \
    X(OpenFolder,     "dylv.liquidglass.openfolder",   "OpenFolder",      28.0f / 220.0f, 36.00f,    108.0f, 2.6f, 1.80f, 0.0f, 1.0f,  0.00f, "#FFFFFF14", "#FFFFFF14") \
    X(Dock,           "dylv.liquidglass.dock",         "Dock",            0.35f,          17.50f,    120.0f, 2.6f, 1.60f, 3.0f, 1.0f,  0.00f, "#FFFFFF2E", "#FFFFFF0F") \
    X(Banner,         "dylv.liquidglass.banner",       "Banner",          28.0f / 220.0f, 20.75f,    132.0f, 1.6f, 1.60f, 3.0f, 1.0f,  0.00f, "#FFFFFFAD", "#000000A6") \
    X(Notification,   "dylv.liquidglass.notification", "Notification",    28.0f / 220.0f, 20.75f,    132.0f, 1.6f, 1.60f, 3.0f, 1.0f,  0.00f, "#FFFFFF12", "#FFFFFF12") \
    X(ControlCenter,  "dylv.liquidglass.cc",           "ControlCenter",   28.0f / 220.0f, 15.50f,    120.0f, 1.8f, 1.60f, 0.0f, 1.0f,  2.00f, "#FFFFFF3C", "#FFFFFF3C") \
    X(AppLibrary,     "dylv.liquidglass.applibpod",    "AppLibrary",      28.0f / 220.0f, 25.00f,    120.0f, 2.2f, 1.60f, 0.0f, 1.0f,  2.00f, "#FFFFFF0A", "#FFFFFF0A") \
    X(AppLibSearch,   "dylv.liquidglass.applibsearch", "AppLibSearch",    0.50f,          25.00f,    108.0f, 1.8f, 1.60f, 0.0f, 1.0f,  2.00f, "#FFFFFF0A", "#FFFFFF0A") \
    X(Spotlight,      "dylv.liquidglass.spotlight",    "Spotlight",       0.50f,          25.00f,    108.0f, 1.8f, 1.60f, 0.0f, 1.0f,  2.00f, "#0000004D", "#0000004D") \
    X(SearchPill,     "dylv.liquidglass.searchpill",   "SearchPill",      0.50f,          10.00f,    108.0f, 1.6f, 1.60f, 1.0f, 1.0f,  1.00f, "#FFFFFF2E", "#FFFFFF0F") \
    X(Widgets,        "dylv.liquidglass.widget",       "Widgets",         28.0f / 220.0f, 30.00f,    120.0f, 2.2f, 1.60f, 1.0f, 1.0f,  0.00f, "#FFFFFF1A", "#0000004D") \
    X(ContextMenu,    "dylv.liquidglass.contextmenu",  "ContextMenu",     28.0f / 220.0f, 32.00f,    120.0f, 1.8f, 1.80f, 8.0f, 1.0f,  0.00f, "#FFFFFFB3", "#0000009A") \
    X(Alerts,         "dylv.liquidglass.alerts",       "Alerts",          28.0f / 220.0f, 32.00f,    120.0f, 1.6f, 1.60f, 3.0f, 1.0f,  0.00f, "#FFFFFFCC", "#00000089") \
    X(QuickActions,   "dylv.liquidglass.quickaction",  "QuickActions",    0.50f,          12.00f,    96.00f, 1.6f, 1.40f, 1.0f, 1.0f,  1.00f, "#FFFFFF12", "#FFFFFF12") \
    X(Passcode,       "dylv.liquidglass.passcode",     "Passcode",        0.50f,          28.00f,    96.00f, 2.2f, 1.60f, 1.0f, 1.0f,  1.00f, "#FFFFFF1A", "#FFFFFF12") \
    X(Clock,          "dylv.liquidglass.clock",        "Clock",           0.00f,          12.00f,    120.0f, 1.6f, 1.60f, 9.0f, 1.0f,  0.00f, "#FFFFFF41", "#FFFFFF41") \
    X(ClockEditor,    "dylv.liquidglass.clockeditor",  "Clock",           0.00f,          12.00f,    120.0f, 1.6f, 1.60f, 9.0f, 1.0f,  0.00f, "#FFFFFF41", "#FFFFFF41") \
    X(TextLoupe,      "dylv.liquidglass.textloupe",    "TextLoupe",       0.50f,          10.00f,    108.0f, 2.6f, 1.60f, 6.0f, 1.0f,  1.00f, "#FFFFFF1A", "#FFFFFF17") \
    X(PrefsSlider,    "dylv.liquidglass.prefsslider",  "PrefsSlider",     0.50f,          10.00f,    108.0f, 2.6f, 1.60f, 0.0f, 1.0f,  1.00f, "#FFFFFF00", "#FFFFFF17") \
    X(PrefsSwitch,    "dylv.liquidglass.prefsswitch",  "PrefsSwitch",     0.50f,          6.500f,    108.0f, 2.6f, 1.60f, 0.0f, 1.0f,  1.00f, "#FFFFFF00", "#FFFFFF17") \
    X(PrefsButton,    "dylv.liquidglass.prefsbutton",  "PrefsButton",     0.50f,          16.00f,    108.0f, 2.0f, 1.60f, 3.0f, 1.0f,  1.00f, "#FFFFFFCC", "#2A2A2D80") \
    X(PrefsSegment,   "dylv.liquidglass.prefssegment", "PrefsSegment",    0.50f,          8.000f,    132.0f, 1.4f, 1.60f, 0.0f, 1.0f,  0.50f, "#FFFFFF00", "#FFFFFF17") \
    X(CoverSheet,     "dylv.liquidglass.coversheet",   "CoverSheet",      0.00f,          64.00f,    192.0f, 1.4f, 1.60f, 0.0f, 0.0f,  2.00f, "#0000002E", "#0000002E") \
    X(TabBar,         "dylv.liquidglass.tabbar",       "TabBar",          0.50f,          20.00f,    108.0f, 2.2f, 1.80f, 3.0f, 1.0f,  2.00f, "#FFFFFF00", "#FFFFFF18") \
    X(TabBarSelection,"dylv.liquidglass.tabbarselect", "TabBarSelection", 0.50f,          12.00f,    132.0f, 1.2f, 1.60f, 0.0f, 1.0f,  1.00f, "#FFFFFF00", "#FFFFFF0D") \
    X(Keyboard,       "dylv.liquidglass.keyboard",     "Keyboard",        28.0f / 220.0f, 26.00f,    120.0f, 1.8f, 1.60f, 8.0f, 0.0f,  0.00f, "#D1D3D980", "#0000004d") \
    X(AppIcons,       "dylv.liquidglass.appicons",     "AppIcons",        28.0f / 220.0f, 13.75f,    108.0f, 2.6f, 1.80f, 1.0f, 1.0f,  1.00f, "#FFFFFF12", "#FFFFFF12") \
    X(AssistiveTouch, "dylv.liquidglass.assistivetouch","AssistiveTouch", 0.50f,          22.80f,    18.00f, 2.75f, 2.10f, 0.5f, 0.35f, 0.00f, "#00000000", "#00000000") \
    X(VolumeHUD,      "dylv.liquidglass.volumehud",    "VolumeHUD",       0.50f,          28.00f,    280.0f, 3.00f, 3.20f, 5.0f, 0.35f, 1.20f, "#0000005D", "#0000005D") \
    X(PillHUD,        "dylv.liquidglass.pillhud",      "PillHUD",         0.50f,          17.50f,    120.0f, 2.2f, 1.70f, 1.0f, 0.35f, 1.20f, "#FFFFFF1A", "#0000002E") \
    X(CustomViews,    "dylv.liquidglass.custom",       "CustomViews",     0.15f,          16.00f,    100.0f, 1.5f, 1.50f, 8.0f, 0.50f, 2.00f, "#00000000", "#00000000")

enum LGHostIdentifier {
#define LG_HOST_ENUM(identifier, ...) LGHostIdentifier##identifier,
    LG_HOST_REGISTRY(LG_HOST_ENUM)
#undef LG_HOST_ENUM
    LGHostIdentifierCount
};

static const LGHostDefinition kLGHostRegistry[LGHostIdentifierCount] = {
#define LG_HOST_ENTRY(identifier, filter, prefix, radius, bezel, thickness, refraction, index, blurValue, specular, dispersion, lightTint, darkTint) \
    { #identifier, filter, prefix, radius, bezel, thickness, refraction, index, blurValue, specular, dispersion, lightTint, darkTint },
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
        @"RefractiveIndex": @(host->refractiveIndex), @"DispersionEnabled": @(host->dispersionStrength > 0.001),
        @"DispersionStrength": @(host->dispersionStrength),
        @"SpecularMode": host->specularOpacity > 0.001 ? @"glass" : @"border",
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
