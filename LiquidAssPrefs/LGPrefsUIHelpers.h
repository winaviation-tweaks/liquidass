#pragma once

#import <UIKit/UIKit.h>

NSString *LGRGBAHexFromColor(UIColor *color);
UILabel *LGMakeAboutMarkdownLabel(NSString *text, UIFont *font, UIColor *color);
NSString *LGAboutChangelogMarkdownText(NSBundle *bundle, NSString *version);
void LGAppendAboutMarkdownLine(NSString *line, UIStackView *stack);
UIView *LGMakeDonationRow(UIViewController *controller,
                          NSString *name,
                          NSString *network,
                          NSString *symbol,
                          UIColor *color,
                          NSString *address);
UIView *LGMakeDonationCard(UIViewController *controller);
UIView *LGMakeAboutContentView(UIViewController *controller, NSBundle *bundle, NSString *packageVersion);

extern void * const kLGDefaultValueKey;
extern void * const kLGValueLabelKey;
extern void * const kLGDecimalsKey;
extern void * const kLGSliderAnimatorKey;
extern void * const kLGSliderKey;
extern void * const kLGPreferenceKeyKey;
extern void * const kLGMinValueKey;
extern void * const kLGMaxValueKey;
extern void * const kLGControlTitleKey;
extern void * const kLGControlSubtitleKey;
extern void * const kLGControlledByEnabledKey;

UIView *LGMakeNavCardGlyphView(NSString *symbolName, UIColor *tintColor);
UIColor *LGSubpageCardBackgroundColor(void);
UIView *LGMakeSectionDivider(void);
UIView *LGMakeSectionHeader(NSString *title, NSString *subtitle);
UIView *LGMakeGroupedCard(UIStackView *__strong *stackOut);
UIView *LGMakeCardDividerRow(CGFloat leadingInset);
UIView *LGMakeGroupedPanel(NSArray<UIView *> *rows);
void LGApplyNavigationBarAppearance(UINavigationItem *navigationItem);
void LGInstallScrollableStack(UIViewController *controller,
                              CGFloat topInset,
                              CGFloat stackSpacing,
                              UIScrollView *__strong *scrollViewOut,
                              UIStackView *__strong *stackViewOut);
void LGInstallBottomApplyBar(UIViewController *controller, UIView *__strong *applyBarOut);
void LGRefreshApplyBarGlass(UIView *applyBar);
void LGScheduleApplyBarGlassRefresh(UIView *applyBar);
void LGApplyBarBeginSaving(UIView *applyBar);
void LGApplyBarFinishSaving(UIView *applyBar);
void LGApplyBarShowEditing(UIView *applyBar);
BOOL LGApplyBarIsSaving(UIView *applyBar);
void LGUpdateApplyBarVisibility(UIView *applyBar, BOOL visible, BOOL animated, UIView *layoutView);
void LGPresentSliderValuePrompt(UIViewController *controller,
                                UILabel *valueLabel,
                                void (^commitBlock)(CGFloat value));
void LGAnimateSliderToDefault(UISlider *slider, CGFloat targetValue, UILabel *valueLabel, NSInteger decimals);
UIBarButtonItem *LGMakeMenuItem(id target, SEL respringAction, SEL resetAction, NSString *resetTitle);
void LGPresentResetConfirmation(UIViewController *controller);
void LGPresentResetConfirmationWithBody(UIViewController *controller, NSString *body, SEL resetSelector);
void LGPresentRespringConfirmation(UIViewController *controller);
void LGPresentReopenSettingsConfirmation(UIViewController *controller);
void LGPresentInfoSheet(UIViewController *controller, NSString *title, NSString *message);
void LGPresentConfirmationSheet(UIViewController *controller,
                                NSString *title,
                                NSString *message,
                                NSString *cancelTitle,
                                NSString *confirmTitle,
                                BOOL destructive,
                                void (^confirmBlock)(void));
void LGPresentTextInputSheet(UIViewController *controller,
                             NSString *title,
                             NSString *message,
                             NSString *initialText,
                             NSString *placeholder,
                             UIKeyboardType keyboardType,
                             BOOL monospaced,
                             void (^applyBlock)(NSString *text));
void LGPresentMultilineTextInputSheet(UIViewController *controller,
                                      NSString *title,
                                      NSString *message,
                                      NSString *initialText,
                                      NSString *placeholder,
                                      void (^applyBlock)(NSString *text));
void LGPresentPreferencesExport(UIViewController *controller);
void LGPresentDiagnosticsExport(UIViewController *controller);
BOOL LGImportPreferencesFromURL(UIViewController *controller, NSURL *url);
void LGPresentThirdPartyRWBEditor(UIViewController *controller);
void LGPresentGlobalControlsAppList(UIViewController *controller);
void LGPresentTabBarAppList(UIViewController *controller);
void LGPresentNavigationBarAppList(UIViewController *controller);
