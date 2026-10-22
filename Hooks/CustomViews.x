#import "../Shared/LGLiveBackdropView.h"
#import "../Shared/LGSharedSupport.h"
#import "../Shared/LGHostRegistry.h"
#import <objc/runtime.h>
#import <math.h>
#import <notify.h>

static void *kLGCustomGlassKey = &kLGCustomGlassKey;
static void *kLGCustomRuleIDKey = &kLGCustomRuleIDKey;
static void *kLGCustomBackgroundKey = &kLGCustomBackgroundKey;
static void *kLGCustomLayerBackgroundKey = &kLGCustomLayerBackgroundKey;
static void *kLGCustomHiddenKey = &kLGCustomHiddenKey;
static NSArray<NSDictionary *> *sLGCustomRules;
static NSSet<NSString *> *sLGCustomTargetClasses;
static BOOL sLGCustomEnabled;
static NSString *LGCustomRuleKey(NSDictionary *rule, NSString *suffix) {
    return [NSString stringWithFormat:@"CustomViews.Rule.%@.%@", rule[@"ID"], suffix];
}

static NSArray<NSString *> *LGCustomClassNames(NSString *value) {
    if (!value.length) return @[];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSCharacterSet *separators = [NSCharacterSet characterSetWithCharactersInString:@",\n"];
    for (NSString *part in [value componentsSeparatedByCharactersInSet:separators]) {
        NSString *name = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (name.length) [names addObject:name];
    }
    return names;
}

static BOOL LGCustomMatchesClass(id object, NSString *value) {
    if (!value.length) return YES;
    return object && [LGCustomClassNames(value) containsObject:NSStringFromClass([object class])];
}

static UIViewController *LGCustomOwningController(UIView *view) {
    for (UIResponder *responder = view.nextResponder; responder; responder = responder.nextResponder)
        if ([responder isKindOfClass:UIViewController.class]) return (UIViewController *)responder;
    return nil;
}

static BOOL LGCustomHasDescendant(UIView *view, NSString *value, NSUInteger depth) {
    if (!value.length) return YES;
    for (UIView *child in view.subviews) {
        if (LGCustomMatchesClass(child, value)) return YES;
        if (depth > 1 && LGCustomHasDescendant(child, value, depth - 1)) return YES;
    }
    return NO;
}

static BOOL LGCustomMatchesRule(UIView *view, NSDictionary *rule) {
    if (!LGCustomMatchesClass(view, rule[@"TargetClass"])) return NO;
    UIViewController *controller = LGCustomOwningController(view);
    NSString *parentName = rule[@"ParentClass"];
    if (parentName.length && !LGCustomMatchesClass(view.superview, parentName) &&
        !LGCustomMatchesClass(controller, parentName)) return NO;
    NSString *grandparentName = rule[@"GrandparentClass"];
    if (grandparentName.length && !LGCustomMatchesClass(view.superview.superview, grandparentName) &&
        !LGCustomMatchesClass(controller.parentViewController, grandparentName)) return NO;
    NSString *ancestorName = rule[@"AncestorClass"];
    if (ancestorName.length) {
        BOOL found = NO;
        for (UIView *ancestor = view.superview; ancestor; ancestor = ancestor.superview) {
            if (LGCustomMatchesClass(ancestor, ancestorName)) { found = YES; break; }
        }
        for (UIViewController *ancestor = controller; !found && ancestor;
             ancestor = ancestor.parentViewController)
            if (LGCustomMatchesClass(ancestor, ancestorName)) found = YES;
        if (!found) return NO;
    }
    if (!LGCustomHasDescendant(view, rule[@"ChildClass"], 1)) return NO;
    if (!LGCustomHasDescendant(view, rule[@"GrandchildClass"], 2)) return NO;
    if (!LGCustomHasDescendant(view, rule[@"DescendantClass"], NSUIntegerMax)) return NO;
    NSString *siblingName = rule[@"SiblingClass"];
    if (siblingName.length) {
        BOOL found = NO;
        for (UIView *sibling in view.superview.subviews) {
            if (sibling != view && LGCustomMatchesClass(sibling, siblingName)) { found = YES; break; }
        }
        if (!found) return NO;
    }
    return YES;
}

static NSDictionary *LGCustomMatchingRule(UIView *view) {
    if (!sLGCustomEnabled || ![sLGCustomTargetClasses containsObject:NSStringFromClass(view.class)]) return nil;
    for (NSDictionary *rule in sLGCustomRules)
        if (LGCustomMatchesRule(view, rule)) return rule;
    return nil;
}

static NSString *LGCustomFilterType(NSString *ruleID) {
    NSMutableString *safeID = [NSMutableString stringWithCapacity:ruleID.length];
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"];
    for (NSUInteger index = 0; index < ruleID.length; index++) {
        unichar character = [ruleID characterAtIndex:index];
        unichar safeCharacter = [allowed characterIsMember:character] ? character : (unichar)'_';
        [safeID appendFormat:@"%C", safeCharacter];
    }
    return [@"dylv.liquidglass.custom." stringByAppendingString:safeID];
}

static void LGCustomRestoreBackground(UIView *view) {
    id background = objc_getAssociatedObject(view, kLGCustomBackgroundKey);
    id layerBackground = objc_getAssociatedObject(view, kLGCustomLayerBackgroundKey);
    if (background) view.backgroundColor = background == NSNull.null ? nil : background;
    if (layerBackground)
        view.layer.backgroundColor = layerBackground == NSNull.null
            ? nil : (__bridge CGColorRef)layerBackground;
}

static void LGCustomRestoreVisibility(UIView *view) {
    NSNumber *hidden = objc_getAssociatedObject(view, kLGCustomHiddenKey);
    if (hidden) view.hidden = hidden.boolValue;
}

static void LGCustomRemove(UIView *view) {
    [objc_getAssociatedObject(view, kLGCustomGlassKey) removeFromSuperview];
    objc_setAssociatedObject(view, kLGCustomGlassKey, nil, OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(view, kLGCustomRuleIDKey, nil, OBJC_ASSOCIATION_ASSIGN);
    LGCustomRestoreBackground(view);
    LGCustomRestoreVisibility(view);
}

static void LGCustomApply(UIView *view) {
    LGLiveBackdropView *glass = objc_getAssociatedObject(view, kLGCustomGlassKey);
    NSDictionary *rule = view.window && !CGRectIsEmpty(view.bounds) &&
                         ![view.superview isKindOfClass:UIVisualEffectView.class]
        ? LGCustomMatchingRule(view) : nil;
    if (!rule) {
        if (glass) LGCustomRemove(view);
        return;
    }
    NSString *ruleID = rule[@"ID"];
    if (glass && ![objc_getAssociatedObject(view, kLGCustomRuleIDKey) isEqualToString:ruleID]) {
        LGCustomRemove(view);
        glass = nil;
    }
    if (!objc_getAssociatedObject(view, kLGCustomBackgroundKey)) {
        objc_setAssociatedObject(view, kLGCustomBackgroundKey,
                                 view.backgroundColor ?: NSNull.null,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, kLGCustomLayerBackgroundKey,
                                 view.layer.backgroundColor
                                     ? (__bridge id)view.layer.backgroundColor : NSNull.null,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, kLGCustomHiddenKey, @(view.hidden),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL suppressTarget = LG_prefBool(LGCustomRuleKey(rule, @"ClearBackground"), YES);
    if (suppressTarget) view.hidden = YES;
    else {
        LGCustomRestoreBackground(view);
        LGCustomRestoreVisibility(view);
    }
    if (!glass) {
        glass = [[LGLiveBackdropView alloc] initWithFrame:view.bounds groupName:nil
                                               filterType:LGCustomFilterType(ruleID)];
        glass.userInteractionEnabled = NO;
        [view.superview insertSubview:glass belowSubview:view];
        objc_setAssociatedObject(view, kLGCustomGlassKey, glass,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, kLGCustomRuleIDKey, ruleID,
                                 OBJC_ASSOCIATION_COPY_NONATOMIC);
        LGLog(@"custom view attached rule=%@ class=%@", ruleID,
              NSStringFromClass(view.class));
    }
    if (glass.superview != view.superview)
        [view.superview insertSubview:glass belowSubview:view];
    glass.bounds = view.bounds;
    glass.center = view.center;
    glass.transform = view.transform;
    glass.layer.cornerRadius = view.layer.cornerRadius;
    glass.layer.cornerCurve = view.layer.cornerCurve;
    glass.layer.maskedCorners = view.layer.maskedCorners;
    glass.layer.masksToBounds = YES;
    glass.lgSpecularEnabledOverride = nil;
    glass.lgSpecularOpacityOverride = @(LG_prefFloat(LGCustomRuleKey(rule, @"SpecularOpacity"),
                                                     kLGHostRegistry[LGHostIdentifierCustomViews].specularOpacity));
    glass.lgNativeBlurRadiusOverride = @(LG_prefFloat(LGCustomRuleKey(rule, @"Blur"),
                                                      kLGHostRegistry[LGHostIdentifierCustomViews].blur));
    [glass applyFilters];
}

static NSArray<NSString *> *LGCustomRuleIDs(void) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(CFSTR("CustomViews.RuleIDs"),
                                                        (__bridge CFStringRef)LGPrefsDomain);
    id stored = CFBridgingRelease(value);
    return [stored isKindOfClass:NSArray.class] ? stored : @[];
}

static void LGCustomScanView(UIView *view) {
    if ([sLGCustomTargetClasses containsObject:NSStringFromClass(view.class)] ||
        objc_getAssociatedObject(view, kLGCustomGlassKey)) LGCustomApply(view);
    for (UIView *child in view.subviews) LGCustomScanView(child);
}

static void LGCustomReload(void) {
    NSMutableArray<NSDictionary *> *rules = [NSMutableArray array];
    NSMutableSet<NSString *> *targets = [NSMutableSet set];
    for (id value in LGCustomRuleIDs()) {
        if (![value isKindOfClass:NSString.class] || ![value length]) continue;
        NSDictionary *stub = @{ @"ID": value };
        if (!LG_prefBool(LGCustomRuleKey(stub, @"Enabled"), YES)) continue;
        NSString *target = LG_prefString(LGCustomRuleKey(stub, @"TargetClass"), @"");
        if (!target.length) continue;
        NSMutableDictionary *rule = [stub mutableCopy];
        for (NSString *suffix in @[@"TargetClass", @"ParentClass", @"GrandparentClass",
                                    @"AncestorClass", @"ChildClass", @"GrandchildClass",
                                    @"DescendantClass", @"SiblingClass"])
            rule[suffix] = LG_prefString(LGCustomRuleKey(stub, suffix), @"");
        [targets addObjectsFromArray:LGCustomClassNames(target)];
        [rules addObject:rule];
    }
    sLGCustomRules = rules;
    sLGCustomTargetClasses = targets;
    sLGCustomEnabled = LG_globalEnabled() && LG_prefBool(@"CustomViews.Enabled", NO);
    for (UIWindow *window in UIApplication.sharedApplication.windows) LGCustomScanView(window);
}

static NSError *LGCustomAPIError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"dylv.liquidass.custom-view-api"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static BOOL LGCustomAPIValidateConfiguration(NSDictionary *configuration, NSError **error) {
    if (configuration && ![configuration isKindOfClass:NSDictionary.class]) {
        if (error) *error = LGCustomAPIError(2, @"Configuration must be a dictionary");
        return NO;
    }
    for (id field in configuration) {
        NSDictionary *metadata = [field isKindOfClass:NSString.class] ? LGCustomViewFieldMetadata(field) : nil;
        id value = configuration[field];
        NSString *type = metadata[@"type"];
        if (!metadata) {
            if (error) *error = LGCustomAPIError(3, [NSString stringWithFormat:@"Unsupported rule field: %@", field]);
            return NO;
        }
        BOOL numeric = [metadata[@"default"] isKindOfClass:NSNumber.class];
        BOOL valid = numeric ? [value isKindOfClass:NSNumber.class] : [value isKindOfClass:NSString.class];
        if (valid && numeric) {
            double number = [value doubleValue];
            valid = isfinite(number) && ([type isEqualToString:@"switch"] ? (number == 0 || number == 1) :
                (number >= [metadata[@"min"] doubleValue] && number <= [metadata[@"max"] doubleValue]));
        }
        if (valid && [type isEqualToString:@"color"]) {
            float components[4];
            valid = [value length] == 9 && [value hasPrefix:@"#"] && LGDecodeRGBAHex([value UTF8String], components);
        }
        if (valid && metadata[@"values"]) valid = [metadata[@"values"] containsObject:value];
        if (!valid) {
            BOOL validType = numeric ? [value isKindOfClass:NSNumber.class] : [value isKindOfClass:NSString.class];
            NSInteger code = [type isEqualToString:@"color"] ? 7 : metadata[@"values"] ? 8 :
                validType ? 10 : numeric ? ([type isEqualToString:@"switch"] ? 5 : 6) : 4;
            if (error) *error = LGCustomAPIError(code, [NSString stringWithFormat:@"Invalid value for %@", field]);
            return NO;
        }
    }
    return YES;
}

static void LGCustomAPIDidChange(void) {
    void (^reload)(void) = ^{
        LGReloadPreferences();
        LGInvalidateGlassPreferenceCache();
        LGCustomReload();
    };
    if (NSThread.isMainThread) reload();
    else dispatch_async(dispatch_get_main_queue(), reload);
    notify_post(LGPrefsChangedNotificationCString);
}

__attribute__((visibility("default")))
BOOL LGCVRegister(NSString *identifier, NSDictionary *configuration,
                  BOOL nonRemovable, BOOL hiddenFromPrefs, NSError **error) {
    if (error) *error = nil;
    if (!LGCustomViewIdentifierIsValid(identifier)) {
        if (error) *error = LGCustomAPIError(1, @"Identifier must use 1-96 letters, numbers, underscores, or hyphens");
        return NO;
    }
    if (!LGCustomAPIValidateConfiguration(configuration, error)) return NO;

    NSString *base = [@"CustomViews.Rule." stringByAppendingString:identifier];
    NSString *managedKey = [base stringByAppendingString:@".APIManaged"];
    NSString *existingKey = [base stringByAppendingString:@".TargetClass"];
    BOOL saved = LGPerformPreferencesTransaction(^BOOL(NSError **transactionError) {
        id managed = CFBridgingRelease(CFPreferencesCopyAppValue(
            (__bridge CFStringRef)managedKey, (__bridge CFStringRef)LGPrefsDomain));
        id existing = CFBridgingRelease(CFPreferencesCopyAppValue(
            (__bridge CFStringRef)existingKey, (__bridge CFStringRef)LGPrefsDomain));
        if (existing && ![managed boolValue]) {
            if (transactionError) *transactionError = LGCustomAPIError(11, @"Identifier is already used by a user-created rule");
            return NO;
        }

        NSMutableDictionary *values = [LGCustomViewDefaultConfiguration(identifier) mutableCopy];
        [values addEntriesFromDictionary:configuration ?: @{}];
        NSString *defaultsKey = [base stringByAppendingString:@".APIDefaults"];
        id oldDefaults = CFBridgingRelease(CFPreferencesCopyAppValue(
            (__bridge CFStringRef)defaultsKey, (__bridge CFStringRef)LGPrefsDomain));
        id storedOverrides = CFBridgingRelease(CFPreferencesCopyAppValue(
            (__bridge CFStringRef)[base stringByAppendingString:@".APIUserOverrides"],
            (__bridge CFStringRef)LGPrefsDomain));
        NSSet *userOverrides = [storedOverrides isKindOfClass:NSArray.class]
            ? [NSSet setWithArray:storedOverrides] : [NSSet set];
        NSMutableDictionary *updates = [NSMutableDictionary dictionaryWithCapacity:values.count + 2];
        [values enumerateKeysAndObjectsUsingBlock:^(NSString *key, id value, __unused BOOL *stop) {
            NSString *preferenceKey = [base stringByAppendingFormat:@".%@", key];
            id existingValue = CFBridgingRelease(CFPreferencesCopyAppValue(
                (__bridge CFStringRef)preferenceKey, (__bridge CFStringRef)LGPrefsDomain));
            id previousDefault = [oldDefaults isKindOfClass:NSDictionary.class] ? oldDefaults[key] : nil;
            if (![userOverrides containsObject:key] &&
                (!existingValue || (previousDefault && [existingValue isEqual:previousDefault])))
                updates[preferenceKey] = value;
        }];
        updates[defaultsKey] = values;
        updates[managedKey] = @YES;
        updates[[base stringByAppendingString:@".APINonRemovable"]] = @(nonRemovable);
        updates[[base stringByAppendingString:@".APIHiddenFromPrefs"]] = @(hiddenFromPrefs);

        NSMutableArray<NSString *> *ruleIDs = [LGCustomRuleIDs() mutableCopy];
        if (![ruleIDs containsObject:identifier]) [ruleIDs addObject:identifier];
        updates[@"CustomViews.RuleIDs"] = ruleIDs;
        return LGCommitPreferencesLocked(updates, nil, transactionError);
    }, error);
    if (!saved) return NO;

    LGCustomAPIDidChange();
    return YES;
}

__attribute__((visibility("default")))
BOOL LGCVRemove(NSString *identifier, NSError **error) {
    if (error) *error = nil;
    if (!LGCustomViewIdentifierIsValid(identifier)) {
        if (error) *error = LGCustomAPIError(1, @"Invalid rule identifier");
        return NO;
    }
    NSString *base = [@"CustomViews.Rule." stringByAppendingString:identifier];
    NSString *managedKey = [base stringByAppendingString:@".APIManaged"];
    NSString *nonRemovableKey = [base stringByAppendingString:@".APINonRemovable"];
    BOOL saved = LGPerformPreferencesTransaction(^BOOL(NSError **transactionError) {
        id managed = CFBridgingRelease(CFPreferencesCopyAppValue(
            (__bridge CFStringRef)managedKey, (__bridge CFStringRef)LGPrefsDomain));
        if (![managed boolValue]) {
            if (transactionError) *transactionError = LGCustomAPIError(12, @"Rule is not registered through the API");
            return NO;
        }
        id protected = CFBridgingRelease(CFPreferencesCopyAppValue(
            (__bridge CFStringRef)nonRemovableKey, (__bridge CFStringRef)LGPrefsDomain));
        if ([protected boolValue]) {
            if (transactionError) *transactionError = LGCustomAPIError(13, @"Rule is non-removable");
            return NO;
        }

        NSMutableArray<NSString *> *ruleIDs = [LGCustomRuleIDs() mutableCopy];
        [ruleIDs removeObject:identifier];
        NSArray *remove = LGCustomViewRuleKeys(identifier);
        NSDictionary *updates = @{ @"CustomViews.RuleIDs": ruleIDs };
        return LGCommitPreferencesLocked(updates, remove, transactionError);
    }, error);
    if (!saved) return NO;

    LGCustomAPIDidChange();
    return YES;
}

%group LGCustomViews
%hook UIView
- (void)didMoveToWindow {
    %orig;
    if ([sLGCustomTargetClasses containsObject:NSStringFromClass(self.class)] ||
        objc_getAssociatedObject(self, kLGCustomGlassKey)) LGCustomApply(self);
}
- (void)layoutSubviews {
    %orig;
    if ([sLGCustomTargetClasses containsObject:NSStringFromClass(self.class)] ||
        objc_getAssociatedObject(self, kLGCustomGlassKey)) LGCustomApply(self);
}
%end
%end

%ctor {
    if (LGIsExcludedSystemProcess()) return;
    LGCustomReload();
    LGObservePreferenceChanges(^{ LGCustomReload(); });
    %init(LGCustomViews);
}
