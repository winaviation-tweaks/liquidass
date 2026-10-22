// Portion based on widget background removal logic by OwnGoal Studio (MIT License, see NOTICES.md)
// Combined work licensed under CC BY-NC 4.0

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "Shared/LGSharedSupport.h"

static BOOL kIsEnabled = YES;
static BOOL kIsEnabledForSystemWidgets = YES;
static BOOL kIsEnabledForMaterialView = NO;
static BOOL kForceDarkMode = YES;
static CGFloat kMaxWidgetWidth = 140.0;
static CGFloat kMaxWidgetHeight = 140.0;
static NSSet<NSString *> *kWidgetBundleIdentifiers = nil;

static NSArray<NSString *> *RWBParseThirdPartyBundleIDs(NSString *rawText) {
    if (![rawText isKindOfClass:[NSString class]] || rawText.length == 0) return @[];
    NSMutableOrderedSet<NSString *> *bundleIDs = [NSMutableOrderedSet orderedSet];
    [[rawText componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] enumerateObjectsUsingBlock:^(NSString *rawLine, NSUInteger idx, BOOL *stop) {
        (void)idx;
        (void)stop;
        NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!line.length) return;
        [bundleIDs addObject:line];
    }];
    return bundleIDs.array;
}

static void ReloadPrefs(void) {
    LGReloadPreferences();
    kIsEnabled = LG_globalEnabled() && LG_prefBool(@"Widgets.Enabled", YES);
    kIsEnabledForSystemWidgets = YES;
    kIsEnabledForMaterialView = NO;
    kForceDarkMode = YES;
    kMaxWidgetWidth = 140.0;
    kMaxWidgetHeight = 140.0;

    NSString *configuredBundleIDs =
        LGHasExplicitPreferenceValue(@"RWB.ThirdPartyBundleIDs")
            ? LG_prefString(@"RWB.ThirdPartyBundleIDs", @"")
            : LGRWBDefaultWidgetBundleIDsText();
    NSMutableOrderedSet<NSString *> *bundleIDs =
        [NSMutableOrderedSet orderedSetWithArray:
            RWBParseThirdPartyBundleIDs(configuredBundleIDs)];
    kWidgetBundleIdentifiers = [NSSet setWithArray:bundleIDs.array];
}

static void RWBReloadPrefsCallback(CFNotificationCenterRef __unused center,
                                   void * __unused observer,
                                   CFStringRef __unused name,
                                   const void * __unused object,
                                   CFDictionaryRef __unused userInfo) {
    ReloadPrefs();
}

@interface CHSWidget : NSObject
@property (nonatomic, copy, readonly) NSString *extensionBundleIdentifier;
@end

@interface CHUISWidgetScene : UIWindowScene
@property (nonatomic, copy, readonly) CHSWidget *widget;
@end

@interface CHUISAvocadoWindowScene : UIWindowScene
@property (nonatomic, copy, readonly) CHSWidget *widget;
@end

@interface UIWindow (LiquidAssRWB)
@property (nonatomic, strong) NSNumber *rwb_shouldHideBackground;
@end

@interface RBLayer : CALayer
@end

@interface CHUISWidgetHostViewController : UIViewController
@property (nonatomic, copy) CHSWidget *widget;
@end

@interface CHUISAvocadoHostViewController : UIViewController
@property (nonatomic, copy) CHSWidget *widget;
@end

@interface SBHWidgetStackViewController : UIViewController
@end

@interface WGWidgetListItemViewController : UIViewController
@end

@interface CHSMutableScreenshotPresentationAttributes : NSObject
@end

@interface CHSScreenshotPresentationAttributes : NSObject
@end

static BOOL ShouldHandleWidget(NSString *bundleIdentifier) {
    return kIsEnabled && bundleIdentifier.length > 0 && [kWidgetBundleIdentifiers containsObject:bundleIdentifier];
}

static NSString *RWBWidgetIdentifierForWindow(UIWindow *window) {
    UIWindowScene *scene = window.windowScene;
    if ([scene isKindOfClass:NSClassFromString(@"CHUISAvocadoWindowScene")])
        return ((CHUISAvocadoWindowScene *)scene).widget.extensionBundleIdentifier;
    if ([scene isKindOfClass:NSClassFromString(@"CHUISWidgetScene")])
        return ((CHUISWidgetScene *)scene).widget.extensionBundleIdentifier;
    return nil;
}

static BOOL RWBHostOmitsBackground(UIView *view) {
    @try {
        id scene = view.window.windowScene;
        SEL schemeGetter = NSSelectorFromString(@"renderScheme");
        SEL policyGetter = NSSelectorFromString(@"backgroundViewPolicy");
        if (![scene respondsToSelector:schemeGetter]) return NO;
        id scheme = ((id (*)(id, SEL))objc_msgSend)(scene, schemeGetter);
        return [scheme respondsToSelector:policyGetter] &&
            ((unsigned long long (*)(id, SEL))objc_msgSend)(scheme, policyGetter) == 2;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static void RWBWithDrawContext(BOOL removeBackground, dispatch_block_t draw) {
    NSMutableDictionary *thread = NSThread.currentThread.threadDictionary;
    NSArray *keys = @[@"rwb_shouldHideBackground", @"rwb_didSkipFirst", @"rwb_didSkipFirstN"];
    NSMutableDictionary *saved = [NSMutableDictionary dictionary];
    for (NSString *key in keys) {
        if (thread[key]) saved[key] = thread[key];
        [thread removeObjectForKey:key];
    }
    if (removeBackground) thread[@"rwb_shouldHideBackground"] = @YES;
    @try {
        draw();
    } @finally {
        for (NSString *key in keys) {
            if (saved[key]) thread[key] = saved[key];
            else [thread removeObjectForKey:key];
        }
    }
}

%group RWBSpringBoard

%hook CHUISAvocadoHostViewController

- (void)_updateBackgroundMaterialAndColor {
    CHSWidget *widget = self.widget;
    if (ShouldHandleWidget(widget.extensionBundleIdentifier)) return;
    %orig;
}

- (id)screenshotManager {
    CHSWidget *widget = self.widget;
    if (ShouldHandleWidget(widget.extensionBundleIdentifier)) return nil;
    return %orig;
}

%end

%hook CHUISWidgetHostViewController

- (unsigned long long)colorScheme {
    if (kIsEnabled && kForceDarkMode) return 2;
    return %orig;
}

- (void)_updateBackgroundMaterialAndColor {
    CHSWidget *widget = self.widget;
    if (ShouldHandleWidget(widget.extensionBundleIdentifier)) return;
    %orig;
}

- (void)_updatePersistedSnapshotContent {
    CHSWidget *widget = self.widget;
    if (ShouldHandleWidget(widget.extensionBundleIdentifier)) return;
    %orig;
}

- (void)_updatePersistedSnapshotContentIfNecessary {
    CHSWidget *widget = self.widget;
    if (ShouldHandleWidget(widget.extensionBundleIdentifier)) return;
    %orig;
}

- (id)_snapshotImageFromURL:(id)arg1 {
    CHSWidget *widget = self.widget;
    if (ShouldHandleWidget(widget.extensionBundleIdentifier)) return nil;
    return %orig;
}

%end

%hook SBHWidgetStackViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (!kIsEnabledForMaterialView) return;
    UIView *firstChild = ((UIViewController *)self).view.subviews.firstObject;
    firstChild = firstChild.subviews.firstObject;
    if ([NSStringFromClass(firstChild.class) isEqualToString:@"MTMaterialView"]) {
        firstChild.alpha = 0.0;
    }
}

%end

%hook WGWidgetListItemViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (!kIsEnabledForMaterialView) return;
    UIView *firstChild = ((UIViewController *)self).view.subviews.firstObject;
    if ([NSStringFromClass(firstChild.class) isEqualToString:@"MTMaterialView"]) {
        firstChild.alpha = 0.0;
    }
}

%end

%end

%group RWB

%hook UIWindow

%property (nonatomic, strong) NSNumber *rwb_shouldHideBackground;

- (UIWindow *)initWithWindowScene:(UIWindowScene *)scene {
    UIWindow *window = %orig;
    if (window) window.rwb_shouldHideBackground = @(ShouldHandleWidget(RWBWidgetIdentifierForWindow(window)));
    if (window && kIsEnabled && kForceDarkMode) {
        [window setOverrideUserInterfaceStyle:UIUserInterfaceStyleDark];
    }
    return window;
}

%end

%hook CHUISWidgetScene

- (unsigned long long)colorScheme {
    if (kIsEnabled && kForceDarkMode) return 2;
    return %orig;
}

%end

%hook CHSMutableScreenshotPresentationAttributes

- (long long)colorScheme {
    if (kIsEnabled && kForceDarkMode) return 2;
    return %orig;
}

%end

%hook CHSScreenshotPresentationAttributes

- (long long)colorScheme {
    if (kIsEnabled && kForceDarkMode) return 2;
    return %orig;
}

%end

%hook UIView

- (void)layoutSubviews {
    %orig;
    if (!kIsEnabled) return;
    if (![NSStringFromClass([self class]) containsString:@"UIHostingView"]) {
        self.backgroundColor = UIColor.clearColor;
    }
}

%end

%hook RBLayer

- (void)display {
    UIView *view = (UIView *)self.delegate;
    BOOL isView = [view isKindOfClass:UIView.class];
    BOOL omitsBackground = isView && RWBHostOmitsBackground(view);
    BOOL removeBackground = kIsEnabled && isView && !omitsBackground &&
        ShouldHandleWidget(RWBWidgetIdentifierForWindow(view.window));
    if (removeBackground || (omitsBackground && NSThread.currentThread.threadDictionary[@"rwb_shouldHideBackground"])) {
        RWBWithDrawContext(removeBackground, ^{
            if (removeBackground) {
                if (@available(iOS 17, *)) {
                    if (self.opaque) self.opaque = NO;
                }
            }
            %orig;
        });
        return;
    }

    %orig;
}

%end

%end

%group RWB_15

%hook RBShape

- (void)setRect:(CGRect)rect {
    if (kIsEnabled && [NSThread currentThread].threadDictionary[@"rwb_shouldHideBackground"]) {
        if (rect.size.width > kMaxWidgetWidth && rect.size.height > kMaxWidgetHeight) {
            %orig(CGRectZero);
            return;
        }
    }
    %orig;
}

%end

%hook UISCurrentUserInterfaceStyleValue

- (long long)userInterfaceStyle {
    if (kIsEnabled && kForceDarkMode) return 2;
    return %orig;
}

%end

%end

%group RWB_16

%hook RBShape

- (void)setRect:(CGRect)rect {
    NSMutableDictionary *threadDict = [NSThread currentThread].threadDictionary;
    if (kIsEnabled && threadDict[@"rwb_shouldHideBackground"]) {
        if (rect.size.width > kMaxWidgetWidth && rect.size.height > kMaxWidgetHeight) {
            if ([threadDict[@"rwb_didSkipFirst"] boolValue]) {
                %orig(CGRectZero);
                return;
            }
            threadDict[@"rwb_didSkipFirst"] = @YES;
        }
    }
    %orig;
}

%end

%end

%group RWB_17

%hook RBShape

- (void)setRect:(CGRect)rect {
    NSMutableDictionary *threadDict = [NSThread currentThread].threadDictionary;
    if (kIsEnabled && threadDict[@"rwb_shouldHideBackground"]) {
        if (rect.size.width > kMaxWidgetWidth && rect.size.height > kMaxWidgetHeight) {
            NSNumber *firstN = threadDict[@"rwb_didSkipFirstN"];
            if ([firstN intValue] > 1) {
                %orig(CGRectZero);
                return;
            }
            int newN = firstN ? [firstN intValue] + 1 : 0;
            threadDict[@"rwb_didSkipFirstN"] = @(newN);
            if (newN == 1) {
                %orig(CGRectZero);
                return;
            }
        }
    }
    %orig;
}

%end

%end

%ctor {
    ReloadPrefs();

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    NULL,
                                    RWBReloadPrefsCallback,
                                    CFSTR("dylv.liquidassprefs/Reload"),
                                    NULL,
                                    CFNotificationSuspensionBehaviorCoalesce);

    NSString *bundleIdentifier = NSBundle.mainBundle.bundleIdentifier ?: @"";
    if ([bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        %init(RWBSpringBoard);
    } else if ([bundleIdentifier isEqualToString:@"com.apple.chronod"] ||
               [bundleIdentifier hasPrefix:@"com.apple.chrono.WidgetRenderer-"]) {
        %init(RWB);
        if (@available(iOS 17, *)) {
            %init(RWB_17);
        } else if (@available(iOS 16, *)) {
            %init(RWB_16);
        } else {
            %init(RWB_15);
        }
    }
}
