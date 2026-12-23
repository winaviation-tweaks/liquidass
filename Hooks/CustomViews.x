#import "../Shared/LGSharedUI.h"
#import "../Shared/LGSharedDefs.h"
#import <objc/runtime.h>
#import <math.h>
#import <notify.h>

static void *kLGCustomGlassKey = &kLGCustomGlassKey;
static void *kLGCustomRuleIDKey = &kLGCustomRuleIDKey;
static void *kLGCustomStockLookKey = &kLGCustomStockLookKey;
static NSArray<NSDictionary *> *sLGCustomRules;
static NSSet<NSString *> *sLGCustomTargetClasses;
static BOOL sLGCustomEnabled;

static NSString *LGCustomRuleKey(NSString *ruleID, NSString *suffix) {
    return [NSString stringWithFormat:@"CustomViews.Rule.%@.%@", ruleID, suffix];
}

static id LGCustomStoredValue(NSString *key) {
    return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)LGPrefsDomain));
}

static NSArray<NSString *> *LGCustomRuleIDs(void) {
    id stored = LGCustomStoredValue(@"CustomViews.RuleIDs");
    return [stored isKindOfClass:NSArray.class] ? stored : @[];
}

static NSArray<NSString *> *LGCustomClassNames(NSString *value) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *part in [value componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",\n"]]) {
        NSString *name = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (name.length) [names addObject:name];
    }
    return names;
}

// empty list = match anything
static BOOL LGCustomMatchesClass(id object, NSString *names) {
    return !names.length || (object && [LGCustomClassNames(names) containsObject:NSStringFromClass([object class])]);
}

static BOOL LGCustomHasDescendant(UIView *view, NSString *names, NSUInteger depth) {
    if (!names.length) return YES;
    for (UIView *child in view.subviews)
        if (LGCustomMatchesClass(child, names) || (depth > 1 && LGCustomHasDescendant(child, names, depth - 1))) return YES;
    return NO;
}

static BOOL LGCustomMatchesRule(UIView *view, NSDictionary *rule) {
    if (!LGCustomMatchesClass(view, rule[@"TargetClass"])) return NO;
    UIResponder *responder = view.nextResponder;
    while (responder && ![responder isKindOfClass:UIViewController.class]) responder = responder.nextResponder;
    UIViewController *controller = (UIViewController *)responder;
    NSString *parent = rule[@"ParentClass"], *grandparent = rule[@"GrandparentClass"];
    if (!LGCustomMatchesClass(view.superview, parent) && !LGCustomMatchesClass(controller, parent)) return NO;
    if (!LGCustomMatchesClass(view.superview.superview, grandparent) &&
        !LGCustomMatchesClass(controller.parentViewController, grandparent)) return NO;

    NSString *ancestorNames = rule[@"AncestorClass"], *siblingNames = rule[@"SiblingClass"];
    BOOL hasAncestor = !ancestorNames.length, hasSibling = !siblingNames.length;
    for (UIView *ancestor = view.superview; ancestor && !hasAncestor; ancestor = ancestor.superview)
        hasAncestor = LGCustomMatchesClass(ancestor, ancestorNames);
    for (; controller && !hasAncestor; controller = controller.parentViewController)
        hasAncestor = LGCustomMatchesClass(controller, ancestorNames);
    if (!hasSibling)
        for (UIView *sibling in view.superview.subviews)
            if (sibling != view && LGCustomMatchesClass(sibling, siblingNames)) { hasSibling = YES; break; }
    return hasAncestor && hasSibling && LGCustomHasDescendant(view, rule[@"ChildClass"], 1) &&
        LGCustomHasDescendant(view, rule[@"GrandchildClass"], 2) &&
        LGCustomHasDescendant(view, rule[@"DescendantClass"], NSUIntegerMax);
}

static NSDictionary *LGCustomMatchingRule(UIView *view) {
    if (!sLGCustomEnabled || ![sLGCustomTargetClasses containsObject:NSStringFromClass(view.class)]) return nil;
    for (NSDictionary *rule in sLGCustomRules)
        if (LGCustomMatchesRule(view, rule)) return rule;
    return nil;
}

static NSString *LGCustomFilterType(NSString *ruleID) {
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"];
    return [@"dylv.liquidglass.custom." stringByAppendingString:
        [[ruleID componentsSeparatedByCharactersInSet:allowed.invertedSet] componentsJoinedByString:@"_"]];
}

static void LGCustomRestoreStockLook(UIView *view) {
    NSArray *look = objc_getAssociatedObject(view, kLGCustomStockLookKey);
    if (!look) return;
    view.backgroundColor = look[0] == NSNull.null ? nil : look[0];
    view.layer.backgroundColor = look[1] == NSNull.null ? nil : (__bridge CGColorRef)look[1];
    view.alpha = [look[2] doubleValue];
}

static void LGCustomRemove(UIView *view) {
    [objc_getAssociatedObject(view, kLGCustomGlassKey) removeFromSuperview];
    objc_setAssociatedObject(view, kLGCustomGlassKey, nil, OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(view, kLGCustomRuleIDKey, nil, OBJC_ASSOCIATION_ASSIGN);
    LGCustomRestoreStockLook(view);
}

static void LGCustomApply(UIView *view) {
    LGLiveBackdropView *glass = objc_getAssociatedObject(view, kLGCustomGlassKey);
    NSString *ruleID = view.window && !CGRectIsEmpty(view.bounds) && ![view.superview isKindOfClass:UIVisualEffectView.class]
        ? LGCustomMatchingRule(view)[@"ID"] : nil;
    if (glass && ![objc_getAssociatedObject(view, kLGCustomRuleIDKey) isEqualToString:ruleID ?: @""]) {
        LGCustomRemove(view);
        glass = nil;
    }
    if (!ruleID) return;
    if (!objc_getAssociatedObject(view, kLGCustomStockLookKey))
        objc_setAssociatedObject(view, kLGCustomStockLookKey, @[view.backgroundColor ?: (id)NSNull.null,
            (__bridge id)view.layer.backgroundColor ?: (id)NSNull.null, @(view.alpha)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // SBHomeGrabberView doesnt fw setHidden: on ios 18
    if (LG_prefBool(LGCustomRuleKey(ruleID, @"ClearBackground"), YES)) view.alpha = 0;
    else LGCustomRestoreStockLook(view);
    if (!glass) {
        glass = [[LGLiveBackdropView alloc] initWithFrame:view.bounds groupName:nil filterType:LGCustomFilterType(ruleID)];
        glass.userInteractionEnabled = NO;
        objc_setAssociatedObject(view, kLGCustomGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, kLGCustomRuleIDKey, ruleID, OBJC_ASSOCIATION_COPY_NONATOMIC);
        LGLog(@"custom view attached rule=%@ class=%@", ruleID, NSStringFromClass(view.class));
    }
    if (glass.superview != view.superview) [view.superview insertSubview:glass belowSubview:view];
    glass.bounds = view.bounds;
    glass.center = view.center;
    glass.transform = view.transform;
    glass.layer.cornerRadius = view.layer.cornerRadius;
    glass.layer.cornerCurve = view.layer.cornerCurve;
    glass.layer.maskedCorners = view.layer.maskedCorners;
    glass.layer.masksToBounds = YES;
    glass.lgSpecularEnabledOverride = nil;
    const LGHostDefinition *defaults = &kLGHostRegistry[LGHostIdentifierCustomViews];
    glass.lgSpecularOpacityOverride = @(LG_prefFloat(LGCustomRuleKey(ruleID, @"SpecularOpacity"), defaults->specularOpacity));
    glass.lgNativeBlurRadiusOverride = @(LG_prefFloat(LGCustomRuleKey(ruleID, @"Blur"), defaults->blur));
    [glass applyFilters];
}

static void LGCustomVisit(UIView *view) {
    if ([sLGCustomTargetClasses containsObject:NSStringFromClass(view.class)] ||
        objc_getAssociatedObject(view, kLGCustomGlassKey)) LGCustomApply(view);
}

static void LGCustomVisitTree(UIView *view) {
    LGCustomVisit(view);
    for (UIView *child in view.subviews) LGCustomVisitTree(child);
}

static void LGCustomReload(void) {
    NSMutableArray<NSDictionary *> *rules = [NSMutableArray array];
    NSMutableSet<NSString *> *targets = [NSMutableSet set];
    for (id ruleID in LGCustomRuleIDs()) {
        if (![ruleID isKindOfClass:NSString.class] || ![ruleID length] || !LG_prefBool(LGCustomRuleKey(ruleID, @"Enabled"), YES)) continue;
        NSMutableDictionary *rule = [@{ @"ID": ruleID } mutableCopy];
        for (NSString *suffix in @[@"TargetClass", @"ParentClass", @"GrandparentClass", @"AncestorClass", @"ChildClass",
                                   @"GrandchildClass", @"DescendantClass", @"SiblingClass"])
            rule[suffix] = LG_prefString(LGCustomRuleKey(ruleID, suffix), @"");
        if (![rule[@"TargetClass"] length]) continue;
        [targets addObjectsFromArray:LGCustomClassNames(rule[@"TargetClass"])];
        [rules addObject:rule];
    }
    sLGCustomRules = rules;
    sLGCustomTargetClasses = targets;
    sLGCustomEnabled = LG_globalEnabled() && LG_prefBool(@"CustomViews.Enabled", NO);
    for (UIWindow *window in UIApplication.sharedApplication.windows) LGCustomVisitTree(window);
}

// other tweaks use these, dont change the error codes
static BOOL LGCustomFail(NSError **error, NSInteger code, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"dylv.liquidass.custom-view-api" code:code userInfo:@{NSLocalizedDescriptionKey: message}];
    return NO;
}

static BOOL LGCustomAPIValidateConfiguration(NSDictionary *configuration, NSError **error) {
    if (configuration && ![configuration isKindOfClass:NSDictionary.class])
        return LGCustomFail(error, 2, @"Configuration must be a dictionary");
    for (id field in configuration) {
        NSDictionary *metadata = [field isKindOfClass:NSString.class] ? LGCustomViewFieldMetadata(field) : nil;
        if (!metadata) return LGCustomFail(error, 3, [NSString stringWithFormat:@"Unsupported rule field: %@", field]);
        id value = configuration[field];
        BOOL numeric = [metadata[@"default"] isKindOfClass:NSNumber.class];
        BOOL isSwitch = [metadata[@"type"] isEqualToString:@"switch"], isColor = [metadata[@"type"] isEqualToString:@"color"];
        BOOL validType = [value isKindOfClass:numeric ? NSNumber.class : NSString.class], valid = validType;
        if (valid && numeric) {
            double number = [value doubleValue];
            valid = isfinite(number) && (isSwitch ? (number == 0 || number == 1)
                : (number >= [metadata[@"min"] doubleValue] && number <= [metadata[@"max"] doubleValue]));
        }
        float components[4];
        if (valid && isColor) valid = [value length] == 9 && [value hasPrefix:@"#"] && LGDecodeRGBAHex([value UTF8String], components);
        if (valid && metadata[@"values"]) valid = [metadata[@"values"] containsObject:value];
        if (valid) continue;
        NSInteger code = isColor ? 7 : metadata[@"values"] ? 8 : validType ? 10 : !numeric ? 4 : isSwitch ? 5 : 6;
        return LGCustomFail(error, code, [NSString stringWithFormat:@"Invalid value for %@", field]);
    }
    return YES;
}

static BOOL LGCustomAPICommit(BOOL (^transaction)(NSError **), NSError **error) {
    if (!LGPerformPreferencesTransaction(transaction, error)) return NO;
    void (^reload)(void) = ^{
        LGReloadPreferences();
        LGInvalidateGlassPreferenceCache();
        LGCustomReload();
    };
    if (NSThread.isMainThread) reload();
    else dispatch_async(dispatch_get_main_queue(), reload);
    notify_post(LGPrefsChangedNotificationCString);
    return YES;
}

__attribute__((visibility("default")))
BOOL LGCVRegister(NSString *identifier, NSDictionary *configuration,
                  BOOL nonRemovable, BOOL hiddenFromPrefs, NSError **error) {
    if (error) *error = nil;
    if (!LGCustomViewIdentifierIsValid(identifier))
        return LGCustomFail(error, 1, @"Identifier must use 1-96 letters, numbers, underscores, or hyphens");
    if (!LGCustomAPIValidateConfiguration(configuration, error)) return NO;
    return LGCustomAPICommit(^BOOL(NSError **transactionError) {
        NSString *managedKey = LGCustomRuleKey(identifier, @"APIManaged"), *defaultsKey = LGCustomRuleKey(identifier, @"APIDefaults");
        if ([configuration[@"TargetClass"] length] && LGCustomStoredValue(LGCustomRuleKey(identifier, @"TargetClass")) &&
            ![LGCustomStoredValue(managedKey) boolValue])
            return LGCustomFail(transactionError, 11, @"Identifier is already used by a user-created rule");

        NSMutableDictionary *values = [LGCustomViewDefaultConfiguration(identifier) mutableCopy];
        [values addEntriesFromDictionary:configuration ?: @{}];
        id oldDefaults = LGCustomStoredValue(defaultsKey), userOverrides = LGCustomStoredValue(LGCustomRuleKey(identifier, @"APIUserOverrides"));
        if (![oldDefaults isKindOfClass:NSDictionary.class]) oldDefaults = nil;
        if (![userOverrides isKindOfClass:NSArray.class]) userOverrides = nil;
        NSMutableDictionary *updates = [NSMutableDictionary dictionary];
        for (NSString *field in values) {
            // keep user changes, only move values still on the old default
            NSString *key = LGCustomRuleKey(identifier, field);
            id stored = LGCustomStoredValue(key);
            if (![userOverrides containsObject:field] && (!stored || [stored isEqual:oldDefaults[field]])) updates[key] = values[field];
        }
        updates[defaultsKey] = values;
        updates[managedKey] = @YES;
        updates[LGCustomRuleKey(identifier, @"APINonRemovable")] = @(nonRemovable);
        updates[LGCustomRuleKey(identifier, @"APIHiddenFromPrefs")] = @(hiddenFromPrefs);
        NSArray *ruleIDs = LGCustomRuleIDs();
        updates[@"CustomViews.RuleIDs"] = [ruleIDs containsObject:identifier] ? ruleIDs : [ruleIDs arrayByAddingObject:identifier];
        return LGCommitPreferencesLocked(updates, nil, transactionError);
    }, error);
}

__attribute__((visibility("default")))
BOOL LGCVRemove(NSString *identifier, NSError **error) {
    if (error) *error = nil;
    if (!LGCustomViewIdentifierIsValid(identifier)) return LGCustomFail(error, 1, @"Invalid rule identifier");
    return LGCustomAPICommit(^BOOL(NSError **transactionError) {
        if (![LGCustomStoredValue(LGCustomRuleKey(identifier, @"APIManaged")) boolValue])
            return LGCustomFail(transactionError, 12, @"Rule is not registered through the API");
        if ([LGCustomStoredValue(LGCustomRuleKey(identifier, @"APINonRemovable")) boolValue])
            return LGCustomFail(transactionError, 13, @"Rule is non-removable");
        NSMutableArray<NSString *> *ruleIDs = [LGCustomRuleIDs() mutableCopy];
        [ruleIDs removeObject:identifier];
        return LGCommitPreferencesLocked(@{ @"CustomViews.RuleIDs": ruleIDs }, LGCustomViewRuleKeys(identifier), transactionError);
    }, error);
}

%hook UIView
- (void)didMoveToWindow {
    %orig;
    LGCustomVisit(self);
}
- (void)layoutSubviews {
    %orig;
    LGCustomVisit(self);
}
%end

%ctor {
    LGCustomReload();
    LGObservePreferenceChanges(^{ LGCustomReload(); });
    %init;
}
