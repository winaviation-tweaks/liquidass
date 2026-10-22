#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "LGLiveBackdropView.h"

@class LGVibranceGlowView;

NSArray *LGVibranceFilters(CGFloat saturation, CGFloat contrast);
CGFloat LGBlurRadiusWithLiquidity(CGFloat radius);
CGAffineTransform LGButtonDragTransform(CGPoint delta, CGSize size);
CGAffineTransform LGSurfaceDragTransform(CGPoint delta, CGSize size);
void LGInstallSurfaceMotion(UIView *view, UIView *touchHost, BOOL (^enabled)(void));
void LGUpdateSurfaceMotion(UIView *view, UIGestureRecognizer *gesture);
void LGSetSurfaceGlow(UIView *view, LGVibranceGlowView *glow);
void LGSetSurfacePressScale(UIView *view, CGFloat scale);
void LGSetSurfacePressHandler(UIView *view, void (^handler)(BOOL pressed));
BOOL LGSurfaceMotionIsTracking(UIView *view);
LGLiveBackdropView *LGFindSurfaceGlass(UIView *view);
void LGRemoveSurfaceMotion(UIView *view);
UIImage *LGCreateRadialGlowImage(CGFloat diameter, NSArray *colors, const CGFloat *locations);
CGRect LGSearchPillFrame(CGRect column, UIEdgeInsets safeArea, CGRect keyboard);
CGRect LGSearchPillBottomFadeFrame(CGRect bounds, CGRect search);
CGFloat LGSearchPillContentInset(CGRect bounds, CGRect search, CGFloat safeBottom);

@interface LGVibranceView : UIView
@property (nonatomic, assign) CGFloat brightness;
- (instancetype)initWithFrame:(CGRect)frame saturation:(CGFloat)saturation contrast:(CGFloat)contrast;
- (void)applyFilters;
- (void)updateShapeForBounds:(CGRect)bounds;
- (void)updateShapeWithScale:(CGFloat)baseScale stretchX:(CGFloat)stretchX stretchY:(CGFloat)stretchY
                    shiftX:(CGFloat)shiftX shiftY:(CGFloat)shiftY;
@end

@interface LGVibranceGlowView : UIView
@property (nonatomic, assign) CGFloat diameter;
@property (nonatomic, assign) CGFloat brightness;
@property (nonatomic, readonly) CGPoint glowPoint;
- (void)moveToPoint:(CGPoint)point;
- (void)showAtPoint:(CGPoint)point;
- (void)hideGlow;
@end

@interface LGSearchPillView : UIView
@property (nonatomic, strong, readonly) UISearchBar *searchBar;
@property (nonatomic, assign) BOOL glassEnabled;
- (instancetype)initWithSearchBar:(UISearchBar *)searchBar;
- (void)refreshAppearance;
- (void)restoreAppearance;
@end

@interface LGBlurView : UIView
@property (nonatomic, assign) BOOL followsSurfaceLiquidity;
@property (nonatomic, assign) CGFloat cornerRadius;
@property (nonatomic, assign) CGFloat blurRadius;
@property (nonatomic, assign) CGFloat qualityScale;
@property (nonatomic, assign) BOOL capturesAppIcon;
- (instancetype)initWithFrame:(CGRect)frame blurRadius:(CGFloat)radius;
- (void)applyFilters;
@end

@interface LGSpecularHighlightView : UIView
@property (nonatomic, assign) CGFloat cornerRadius;
@property (nonatomic, assign) CGFloat strokeWidth;
@property (nonatomic, assign) CGFloat topSpecularOpacity;
@property (nonatomic, assign) CGFloat bottomSpecularOpacity;
- (instancetype)initWithFrame:(CGRect)frame cornerRadius:(CGFloat)cornerRadius;
@end

@interface LGButtonView : UIControl

@property (nonatomic, strong) UIView *backgroundContainer;
@property (nonatomic, strong) LGLiveBackdropView *lgView;
@property (nonatomic, strong) UIView *darkTintView;
@property (nonatomic, strong) LGVibranceGlowView *innerGlowView;
@property (nonatomic, strong) UIImageView *glyphImageView;
@property (nonatomic, strong) UILabel *titleLabel;

@property (nonatomic, assign) BOOL isPressed;
@property (nonatomic, assign) CGPoint touchStartPoint;
@property (nonatomic, copy) void (^actionHandler)(void);
@property (nonatomic, weak) UINavigationController *navigationController;
@property (nonatomic, strong) UIMenu *primaryMenu;
@property (nonatomic, strong) UIButton *menuAnchorButton;

- (void)setPrimaryMenu:(UIMenu *)menu;
- (void)presentMenu;

- (instancetype)initWithFrame:(CGRect)frame
                    symbolName:(NSString *)symbolName
                    blurRadius:(CGFloat)blurRadius;

- (instancetype)initWithFrame:(CGRect)frame
                        title:(NSString *)title
                    blurRadius:(CGFloat)blurRadius;

- (void)updateLayoutWithFrame:(CGRect)frame;
- (void)updateShapeWithTransform:(CGAffineTransform)transform shiftX:(CGFloat)shiftX shiftY:(CGFloat)shiftY;
- (void)refreshGlass;
- (void)handleTouchDownAtPoint:(CGPoint)point;
- (void)handleTouchMovedToPoint:(CGPoint)point;
- (void)handleTouchEnded;
- (void)handleTouchCancelled;

@end

@interface LGLiquidBlockerGesture : UIPanGestureRecognizer <UIGestureRecognizerDelegate>
@end
