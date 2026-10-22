#pragma once
#import "LGLiveBackdropView.h"

@interface LGClockGlassView : UIView
@property (nonatomic, readonly) BOOL fieldReady;
- (void)setGlyphPath:(CGPathRef)path canvasSize:(CGSize)size deferRendering:(BOOL)deferRendering;
- (void)transitionDigits:(NSArray *)paths text:(NSString *)text animated:(BOOL)animated;
- (void)invalidateField;
- (void)refreshAppearance;
- (void)ensureFieldOwnership;
@end
