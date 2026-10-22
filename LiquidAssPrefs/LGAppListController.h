#import <UIKit/UIKit.h>

@interface LGAppListController : UIViewController
- (instancetype)initWithPreferenceKey:(NSString *)key title:(NSString *)title
                             defaults:(NSArray<NSString *> *)defaults;
@end
