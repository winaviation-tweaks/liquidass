#import <UIKit/UIKit.h>

@interface LGPSurfaceController : UIViewController <UIScrollViewDelegate, UIDocumentPickerDelegate>
@property (nonatomic, weak) UIViewController *controlPresenter;
- (UIView *)controlBodyForItem:(NSDictionary *)item;

- (instancetype)initWithTitle:(NSString *)title
                     subtitle:(NSString *)subtitle
                    tintColor:(UIColor *)tintColor
                   identifier:(NSString *)identifier
                        items:(NSArray<NSDictionary *> *)items;

@end
