#pragma once

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#pragma mark - LGPrefsDataSupport

FOUNDATION_EXPORT NSString * const kLGPrefsUIRefreshNotification;
FOUNDATION_EXPORT NSString * const kLGPrefsPendingChangedNotification;
FOUNDATION_EXPORT NSString * const kLGPrefsPendingDiscardedNotification;
FOUNDATION_EXPORT NSString * const kLGPrefsLanguageChangedNotification;
FOUNDATION_EXPORT NSString * const kLGPrefsLanguageKey;

Class LGPrefsSwitchClass(void);
Class LGPrefsSliderClass(void);

NSString *LGLocalized(NSString *key);
NSString *LGPrefsAppName(void);
NSString *LGFormatSliderValue(CGFloat value, NSInteger decimals);
NSString *LGCurrentPrefsLanguageCode(void);
void LGSetCurrentPrefsLanguageCode(NSString *languageCode);

void LGObservePrefsNotifications(id target);

BOOL LGHasPendingPreferences(void);
void LGDiscardPendingPreferences(void);
void LGForceSynchronizePreferencesWithCompletion(void (^completion)(NSError *error));

NSNumber *LGReadPreference(NSString *key, NSNumber *fallback);
id LGReadPreferenceObject(NSString *key, id fallback);
void LGWritePreferenceObject(NSString *key, id value);
void LGRemovePreference(NSString *key);

// titles and subtitles are localization keys
NSDictionary *LGSwitchSetting(NSString *key, NSString *title, NSString *subtitle, BOOL fallback);
NSDictionary *LGSectionSetting(NSString *title, NSString *subtitle);
NSDictionary *LGSliderSetting(NSString *key, NSString *title, NSString *subtitle,
                              CGFloat fallback, CGFloat min, CGFloat max, NSInteger decimals);
NSDictionary *LGScaleBudgetSetting(void);
NSDictionary *LGLiquiditySetting(void);
BOOL LGPrefsItemIsVisible(NSDictionary *item);

NSArray<NSDictionary *> *LGRendererItemsForHostPrefix(NSString *prefix);
NSArray<NSDictionary *> *LGAppIconItems(void);
NSArray<NSDictionary *> *LGControlCenterItems(void);
NSArray<NSDictionary *> *LGClockItems(void);
NSArray<NSDictionary *> *LGTabBarItems(void);
NSArray<NSDictionary *> *LGNavigationBarItems(void);
NSArray<NSDictionary *> *LGGlobalControlsItems(void);
NSArray<NSDictionary *> *LGWidgetItems(void);
NSArray<NSDictionary *> *LGKeyboardItems(void);
NSArray<NSDictionary *> *LGAllSurfaceItems(void);
NSArray<NSDictionary *> *LGPrefsSettingsItems(void);
NSArray<NSDictionary *> *LGMoreOptionsItems(void);
NSArray<NSDictionary *> *LGCustomViewsItems(void);
NSArray<NSString *> *LGCustomViewRuleIDs(void);
NSString *LGCreateCustomViewRule(void);
void LGDeleteCustomViewRule(NSString *ruleID);
NSArray<NSDictionary *> *LGCustomViewRuleItems(NSString *ruleID);
NSArray<NSString *> *LGAllCustomViewPreferenceKeys(void);

NSString *LGExportPreferencesJSONString(void);
BOOL LGImportPreferencesJSONString(NSString *jsonString, NSError **error);

void LGResetAllPreferences(void);
void LGResetPreferencesForKeys(NSArray<NSString *> *keys);

#pragma mark - LGPrefsSurfaceCatalog

FOUNDATION_EXPORT NSString * const LGPrefsSurfaceSurfaces;
FOUNDATION_EXPORT NSString * const LGPrefsSurfaceAssistiveTouch;
FOUNDATION_EXPORT NSString * const LGPrefsSurfaceMoreOptions;
FOUNDATION_EXPORT NSString * const LGPrefsSurfaceCustomViews;
FOUNDATION_EXPORT NSString * const LGPrefsSurfaceSettings;

BOOL LGPrefsSurfaceIsKnown(NSString *identifier);
NSString *LGPrefsSurfaceTitle(NSString *identifier);
NSString *LGPrefsSurfaceSubtitle(NSString *identifier);
NSArray<NSDictionary *> *LGPrefsSurfaceItems(NSString *identifier);

#pragma mark - LGAppListController

@interface LGAppListController : UIViewController
- (instancetype)initWithPreferenceKey:(NSString *)key title:(NSString *)title
                             defaults:(NSArray<NSString *> *)defaults;
@end

#pragma mark - LGPrefsLiquidSlider

extern void * const kLGPrefsSliderSegmentedKey;
extern void * const kLGPrefsSliderSegmentCountKey;
extern void * const kLGPrefsSliderSegmentCentersKey;
extern void * const kLGPrefsSliderEndpointCentersKey;

@interface LGPrefsLiquidSlider : UISlider
@end

// slider and switch
UIColor *LGLiquidAccentColor(UIView *control, UIColor *tint, UIColor *fallback);
void LGSetPlainBackground(UIView *view, UIColor *color);
void LGStyleLiquidThumbs(UIView *thumb, UIView *glass, BOOL dark);

#pragma mark - LGPrefsLiquidSwitch

@interface LGPrefsLiquidSwitch : UISwitch
@end

#pragma mark - LGPrefsUIHelpers

NSString *LGRGBAHexFromColor(UIColor *color);
UIView *LGMakeAboutContentView(UIViewController *controller, NSBundle *bundle, NSString *packageVersion);


UILabel *LGMakeLabel(NSString *text, CGFloat size, UIFontWeight weight, UIColor *color, NSInteger lines);
UIStackView *LGMakeStack(UILayoutConstraintAxis axis, CGFloat spacing, NSArray<UIView *> *views);
UIImageView *LGMakeSymbol(NSString *name, UIImageSymbolConfiguration *configuration, UIColor *color);
UIButton *LGMakeRowButton(UIView *body);
void LGSize(UIView *view, CGFloat width, CGFloat height);
// pins all edges
void LGPin(UIView *view, UIView *container, CGFloat top, CGFloat side, CGFloat bottom);
// header + optional control or subtitle
UIView *LGMakeControlBody(NSArray<UIView *> *views);
UIView *LGMakeControlHeader(NSString *title, NSArray<UIView *> *accessories, CGFloat spacing);
UILabel *LGMakeControlSubtitle(NSString *text);
UIView *LGMakeNavCardGlyphView(NSString *symbolName, UIColor *tintColor);
UIColor *LGSubpageCardBackgroundColor(void);
UIView *LGMakeSectionDivider(void);
UIView *LGMakeSectionHeader(NSString *title, NSString *subtitle);
UIView *LGMakeGroupedPanel(NSArray<UIView *> *rows);
void LGApplyNavigationBarAppearance(UINavigationItem *navigationItem);
void LGInstallScrollableStack(UIViewController *controller,
                              CGFloat topInset,
                              CGFloat stackSpacing,
                              UIScrollView *__strong *scrollViewOut,
                              UIStackView *__strong *stackViewOut);
// yes/no bar for unsaved changes
@interface LGApplyBar : UIView
@property (nonatomic, readonly) BOOL saving;
+ (instancetype)installInController:(UIViewController *)controller; // calls -handleApplyPressed / -handleDiscardPressed
- (void)refreshGlass;
- (void)scheduleGlassRefresh;
- (void)setSaving:(BOOL)saving animated:(BOOL)animated;
- (void)setVisible:(BOOL)visible animated:(BOOL)animated;
@end

void LGPresentSliderValuePrompt(UIViewController *controller, UILabel *valueLabel, UISlider *slider, NSDictionary *item);
void LGAnimateSliderToDefault(UISlider *slider, CGFloat targetValue, UILabel *valueLabel, NSInteger decimals);
NSArray<UIBarButtonItem *> *LGMakeMenuItems(id target); // calls -handleRespringPressed / -handleResetPressed
void LGPresentResetConfirmation(UIViewController *controller, NSString *body, void (^reset)(void));
void LGPresentRespringConfirmation(UIViewController *controller);
void LGPresentReopenSettingsConfirmation(UIViewController *controller);
void LGPresentInfoSheet(UIViewController *controller, NSString *title, NSString *message);
void LGPresentConfirmation(UIViewController *controller, NSString *title, NSString *message,
                           NSString *cancelTitle, NSString *confirmTitle, BOOL destructive,
                           void (^confirmBlock)(void));
void LGPresentTextInputSheet(UIViewController *controller,
                             NSString *title,
                             NSString *message,
                             NSString *initialText,
                             NSString *placeholder,
                             UIKeyboardType keyboardType,
                             BOOL monospaced,
                             void (^applyBlock)(NSString *text));
void LGPresentPreferencesExport(UIViewController *controller);
void LGPresentDiagnosticsExport(UIViewController *controller, UIView *sourceView, void (^completion)(void));
BOOL LGImportPreferencesFromURL(UIViewController *controller, NSURL *url);
void LGPresentThirdPartyRWBEditor(UIViewController *controller);
void LGPresentGlobalControlsAppList(UIViewController *controller);
void LGPresentTabBarAppList(UIViewController *controller);
void LGPresentNavigationBarAppList(UIViewController *controller);

#pragma mark - LGPSurfaceController

@interface LGPSurfaceController : UIViewController <UIScrollViewDelegate, UIDocumentPickerDelegate>
@property (nonatomic, weak) UIViewController *controlPresenter;
- (UIView *)controlBodyForItem:(NSDictionary *)item;

- (instancetype)initWithTitle:(NSString *)title
                     subtitle:(NSString *)subtitle
                   identifier:(NSString *)identifier
                        items:(NSArray<NSDictionary *> *)items;

@end

#pragma mark - LGPRootListController

#if __has_include(<Preferences/PSListController.h>)
#import <Preferences/PSListController.h>

@interface LGPRootListController : PSListController

- (void)openSurfaces;
- (void)openMoreOptions;

@end
#endif
