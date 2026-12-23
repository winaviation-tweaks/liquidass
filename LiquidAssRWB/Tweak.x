// Adapted from Remove Widget Background (MIT License); see NOTICES.md in project root
// Combined work licensed under CC BY-NC 4.0

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "Shared/LGSharedDefs.h"

@interface CHSWidget : NSObject
@property (nonatomic, copy, readonly) NSString *extensionBundleIdentifier;
@end

@interface CHUISWidgetScene : UIWindowScene
@property (nonatomic, copy, readonly) CHSWidget *widget;
@end

@interface RBLayer : CALayer
@end

@interface CHUISWidgetHostViewController : UIViewController
@property (nonatomic, copy) CHSWidget *widget;
@end

@interface CHUISAvocadoHostViewController : UIViewController
@property (nonatomic, copy) CHSWidget *widget;
@end

static BOOL sEnabled = YES;
static NSSet<NSString *> *sWidgetBundleIdentifiers;
// widget being drawn on this thread
static __thread BOOL tHidesBackground;
static __thread int tLargeRects;

static void RWBReloadPreferences(void) {
    LGReloadPreferences();
    sEnabled = LG_globalEnabled() && LG_prefBool(@"Widgets.Enabled", YES) && LG_prefBool(@"RWB.Enabled", YES);
    NSString *text = LGHasExplicitPreferenceValue(@"RWB.ThirdPartyBundleIDs")
        ? LG_prefString(@"RWB.ThirdPartyBundleIDs", @"") : LGRWBDefaultWidgetBundleIDsText();
    NSMutableSet<NSString *> *identifiers = [NSMutableSet set];
    for (NSString *line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet])
        [identifiers addObject:[line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
    [identifiers removeObject:@""];
    sWidgetBundleIdentifiers = identifiers;
}

static BOOL RWBHandlesWidget(CHSWidget *widget) {
    NSString *identifier = widget.extensionBundleIdentifier;
    return sEnabled && identifier && [sWidgetBundleIdentifiers containsObject:identifier];
}

static CHSWidget *RWBWidgetForWindow(UIWindow *window) {
    UIWindowScene *scene = window.windowScene;
    if ([scene isKindOfClass:NSClassFromString(@"CHUISAvocadoWindowScene")] ||
        [scene isKindOfClass:NSClassFromString(@"CHUISWidgetScene")]) return ((CHUISWidgetScene *)scene).widget;
    return nil;
}

static BOOL RWBHostOmitsBackground(UIView *view) {
    @try {
        id scene = view.window.windowScene;
        SEL schemeGetter = NSSelectorFromString(@"renderScheme"), policyGetter = NSSelectorFromString(@"backgroundViewPolicy");
        if (![scene respondsToSelector:schemeGetter]) return NO;
        id scheme = ((id (*)(id, SEL))objc_msgSend)(scene, schemeGetter);
        return [scheme respondsToSelector:policyGetter] &&
            ((unsigned long long (*)(id, SEL))objc_msgSend)(scheme, policyGetter) == 2;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

// which rect is the background depends on the ios version
static BOOL RWBIsBackgroundRect(CGRect rect) {
    if (!sEnabled || !tHidesBackground || rect.size.width <= 140.0 || rect.size.height <= 140.0) return NO;
    int index = tLargeRects++;
    if (@available(iOS 17, *)) return index != 0 && index != 2;
    if (@available(iOS 16, *)) return index != 0;
    return YES;
}

%group RWBSpringBoard

%hook CHUISAvocadoHostViewController
- (void)_updateBackgroundMaterialAndColor {
    if (!RWBHandlesWidget(self.widget)) %orig;
}
- (id)screenshotManager {
    return RWBHandlesWidget(self.widget) ? nil : %orig;
}
%end

%hook CHUISWidgetHostViewController
- (unsigned long long)colorScheme {
    return sEnabled ? 2 : %orig;
}
- (void)_updateBackgroundMaterialAndColor {
    if (!RWBHandlesWidget(self.widget)) %orig;
}
- (void)_updatePersistedSnapshotContent {
    if (!RWBHandlesWidget(self.widget)) %orig;
}
- (void)_updatePersistedSnapshotContentIfNecessary {
    if (!RWBHandlesWidget(self.widget)) %orig;
}
- (id)_snapshotImageFromURL:(id)url {
    return RWBHandlesWidget(self.widget) ? nil : %orig;
}
%end

%end

%group RWB

%hook UIWindow
- (UIWindow *)initWithWindowScene:(UIWindowScene *)scene {
    UIWindow *window = %orig;
    if (sEnabled) window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    return window;
}
%end

%hook CHUISWidgetScene
- (unsigned long long)colorScheme {
    return sEnabled ? 2 : %orig;
}
%end

%hook CHSMutableScreenshotPresentationAttributes
- (long long)colorScheme {
    return sEnabled ? 2 : %orig;
}
%end

%hook CHSScreenshotPresentationAttributes
- (long long)colorScheme {
    return sEnabled ? 2 : %orig;
}
%end

%hook UIView
- (void)layoutSubviews {
    %orig;
    if (sEnabled && ![NSStringFromClass(self.class) containsString:@"UIHostingView"]) self.backgroundColor = UIColor.clearColor;
}
%end

%hook RBLayer
- (void)display {
    UIView *view = (UIView *)self.delegate;
    BOOL isView = [view isKindOfClass:UIView.class];
    BOOL omitsBackground = isView && RWBHostOmitsBackground(view);
    BOOL removesBackground = isView && !omitsBackground && RWBHandlesWidget(RWBWidgetForWindow(view.window));
    if (!removesBackground && !(omitsBackground && tHidesBackground)) {
        %orig;
        return;
    }
    if (@available(iOS 17, *)) {
        if (removesBackground && self.opaque) self.opaque = NO;
    }
    BOOL previousHides = tHidesBackground;
    int previousRects = tLargeRects;
    tHidesBackground = removesBackground;
    tLargeRects = 0;
    @try {
        %orig;
    } @finally {
        tHidesBackground = previousHides;
        tLargeRects = previousRects;
    }
}
%end

%hook RBShape
- (void)setRect:(CGRect)rect {
    %orig(RWBIsBackgroundRect(rect) ? CGRectZero : rect);
}
%end

%end

%group RWB_15
%hook UISCurrentUserInterfaceStyleValue
- (long long)userInterfaceStyle {
    return sEnabled ? 2 : %orig;
}
%end
%end

%ctor {
    RWBReloadPreferences();
    LGObserveDarwin(CFSTR("dylv.liquidassprefs/Reload"), ^{ RWBReloadPreferences(); });
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    if ([bundle isEqualToString:@"com.apple.springboard"]) {
        %init(RWBSpringBoard);
    } else if ([bundle isEqualToString:@"com.apple.chronod"] || [bundle hasPrefix:@"com.apple.chrono.WidgetRenderer-"]) {
        %init(RWB);
        if (@available(iOS 16, *)) {} else { %init(RWB_15); }
    }
}
