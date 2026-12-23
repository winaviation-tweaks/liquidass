@interface LGClockFontPanel : NSObject
@property (nonatomic, weak) UIViewController *picker;
@property (nonatomic, weak) LGClockEditorState *state;
@property (nonatomic, strong) UISegmentedControl *mode;
@property (nonatomic, strong) UIView *weightPanel;
// weight, then softness
@property (nonatomic, strong) NSArray<UILabel *> *labels;
@property (nonatomic, strong) NSArray<UIButton *> *valueButtons;
@property (nonatomic, strong) NSArray<UISlider *> *sliders;
@property (nonatomic, weak) UIStackView *componentStack;
@property (nonatomic, weak) UIViewController *nativeFontController;
@property (nonatomic, strong) UIView *modeContainer;
@property (nonatomic, strong) UIView *weightContainer;
- (instancetype)initWithPicker:(UIViewController *)picker state:(LGClockEditorState *)state;
- (void)layout;
- (void)updateDetents;
- (CGFloat)desiredDetentFromNative:(CGFloat)height;
@end

@implementation LGClockFontPanel
- (instancetype)initWithPicker:(UIViewController *)picker {
    UIViewController *root = LGClockEditorController(picker.view);
    return root ? [self initWithPicker:picker state:LGClockEditorStateForController(root)] : nil;
}
- (instancetype)initWithPicker:(UIViewController *)picker state:(LGClockEditorState *)state {
    self = [super init];
    if (!self) return nil;
    self.picker = picker;
    self.state = state;
    self.mode = [[UISegmentedControl alloc] initWithItems:@[@"Stock", @"iOS 26"]];
    self.mode.selectedSegmentIndex = self.state.modern ? 1 : 0;
    [self.mode addTarget:self action:@selector(changeMode:) forControlEvents:UIControlEventValueChanged];
    [picker.view addSubview:self.mode];
    self.weightPanel = [UIView new];
    self.weightPanel.layer.cornerRadius = 23.25;
    self.weightPanel.layer.cornerCurve = kCACornerCurveContinuous;
    self.weightPanel.clipsToBounds = YES;
    LGVibranceView *background = [[LGVibranceView alloc] initWithFrame:CGRectZero saturation:1.0 contrast:1.0];
    background.brightness = 0.1;
    background.userInteractionEnabled = NO;
    background.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.weightPanel addSubview:background];
    [self addRow:@"Weight" from:100 to:1000 value:self.state.weight];
    [self addRow:@"Softness" from:0 to:100 value:self.state.softness];
    [picker.view addSubview:self.weightPanel];
    UIViewController *font = LGClockObjectIvar(picker, "_fontPickerController");
    UIStackView *stack = LGClockObjectIvar(picker, "_rootStackView");
    if (font && [stack isKindOfClass:UIStackView.class]) {
        self.componentStack = stack;
        self.nativeFontController = font;
        self.modeContainer = [UIView new];
        self.weightContainer = [UIView new];
        [self.modeContainer addSubview:self.mode];
        [self.weightContainer addSubview:self.weightPanel];
        [stack insertArrangedSubview:self.modeContainer atIndex:0];
        [stack insertArrangedSubview:self.weightContainer atIndex:1];
        [stack setCustomSpacing:0 afterView:self.modeContainer];
        [self.modeContainer.heightAnchor constraintEqualToConstant:44].active = YES;
        NSLayoutConstraint *height = [self.weightContainer.heightAnchor constraintEqualToConstant:208];
        height.priority = 999;
        height.active = YES;
    }
    [self layout];
    return self;
}
- (void)addRow:(NSString *)title from:(CGFloat)minimum to:(CGFloat)maximum value:(CGFloat)value {
    UILabel *label = [UILabel new];
    label.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    label.textColor = UIColor.labelColor;
    label.text = title;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:15.0 weight:UIFontWeightSemibold];
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    button.accessibilityLabel = [@"Edit clock " stringByAppendingString:title.lowercaseString];
    [button addTarget:self action:@selector(editValue:) forControlEvents:UIControlEventTouchUpInside];
    UISlider *slider = [LGPrefsLiquidSlider new];
    slider.minimumValue = minimum;
    slider.maximumValue = maximum;
    slider.value = value;
    slider.accessibilityLabel = [@"Clock " stringByAppendingString:title.lowercaseString];
    [slider addTarget:self action:@selector(changeValue:) forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(saveValue:) forControlEvents:
        UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    for (UIView *view in @[label, button, slider]) [self.weightPanel addSubview:view];
    self.labels = [self.labels ?: @[] arrayByAddingObject:label];
    self.valueButtons = [self.valueButtons ?: @[] arrayByAddingObject:button];
    self.sliders = [self.sliders ?: @[] arrayByAddingObject:slider];
}
- (void)layout {
    UIView *view = self.picker.view;
    UIView *native = LGClockObjectIvar(self.picker, "_rootStackView");
    native.hidden = self.componentStack ? NO : self.state.modern;
    self.nativeFontController.view.hidden = self.state.modern;
    self.weightContainer.hidden = !self.state.modern;
    self.weightPanel.hidden = !self.state.modern;
    CGFloat width = CGRectGetWidth(view.bounds) - 48;
    CGFloat modeTop = CGRectGetHeight(view.bounds) - view.safeAreaInsets.bottom - 48;
    self.mode.frame = CGRectMake(24, self.componentStack ? 0 : modeTop, width, 32);
    self.weightPanel.frame = CGRectMake(24, self.componentStack ? 0 : view.safeAreaInsets.top + 7, width, 208);
    self.weightPanel.subviews.firstObject.frame = self.weightPanel.bounds;
    for (NSUInteger row = 0; row < self.sliders.count; row++) {
        CGFloat top = row * 104;
        UIButton *button = self.valueButtons[row];
        self.labels[row].frame = CGRectMake(14, top + 13, width - 108, 28);
        button.frame = CGRectMake(width - 86, top + 5, 72, 44);
        self.sliders[row].frame = CGRectMake(14, top + 50, width - 28, 41);
        NSString *value = [NSString stringWithFormat:@"%.0f", row ? self.state.softness : self.state.weight];
        button.accessibilityValue = value;
        if ([button.currentTitle isEqualToString:value]) continue;
        [UIView performWithoutAnimation:^{
            [button setTitle:value forState:UIControlStateNormal];
            [button layoutIfNeeded];
        }];
    }
}
- (void)editValue:(UIButton *)sender {
    NSUInteger row = [self.valueButtons indexOfObject:sender];
    UISlider *slider = self.sliders[row];
    UIAlertController *prompt = [UIAlertController alertControllerWithTitle:self.labels[row].text
        message:[NSString stringWithFormat:@"Enter a value from %.0f to %.0f.", slider.minimumValue, slider.maximumValue]
        preferredStyle:UIAlertControllerStyleAlert];
    [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.keyboardType = UIKeyboardTypeDecimalPad;
        field.text = [NSString stringWithFormat:@"%.0f", slider.value];
        field.accessibilityLabel = slider.accessibilityLabel;
    }];
    [prompt addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak LGClockFontPanel *weakSelf = self;
    __weak UIAlertController *weakPrompt = prompt;
    [prompt addAction:[UIAlertAction actionWithTitle:@"Apply" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        LGClockFontPanel *panel = weakSelf;
        NSNumberFormatter *formatter = [NSNumberFormatter new];
        formatter.numberStyle = NSNumberFormatterDecimalStyle;
        NSNumber *number = [formatter numberFromString:weakPrompt.textFields.firstObject.text];
        if (!panel || !number || !isfinite(number.doubleValue)) return;
        slider.value = MIN(slider.maximumValue, MAX(slider.minimumValue, number.doubleValue));
        [panel changeValue:slider];
        [panel saveValue:slider];
    }]];
    [self.picker presentViewController:prompt animated:YES completion:nil];
}
- (void)changeMode:(UISegmentedControl *)sender {
    self.state.modern = sender.selectedSegmentIndex == 1;
    [self.state stageProgress];
    [self.state persistProgress];
    LGClockLayoutEditor(self.state.controller);
    LGClockScheduleLayout();
    [self layout];
    [self updateDetents];
}
- (CGFloat)desiredDetentFromNative:(CGFloat)height {
    return height + 44 + (self.state.modern ? 208 - [self.nativeFontController estimatedHeight] : 0);
}
- (void)updateDetents {
    if (@available(iOS 16.0, *)) {
        UISheetPresentationController *sheet = self.picker.navigationController.sheetPresentationController;
        __weak UIViewController *picker = self.picker;
        NSString *identifier = sheet.detents.firstObject.identifier ?: @"LGClockFontPicker";
        UISheetPresentationControllerDetent *detent = [UISheetPresentationControllerDetent
            customDetentWithIdentifier:identifier resolver:^CGFloat(id<UISheetPresentationControllerDetentResolutionContext> context) {
                return MIN(context.maximumDetentValue, [picker desiredDetent]);
            }];
        [UIView performWithoutAnimation:^{
            sheet.detents = @[detent];
            [sheet invalidateDetents];
            [picker.view.window layoutIfNeeded];
        }];
    }
}
- (void)changeValue:(UISlider *)sender {
    CGFloat value = round(sender.value);
    if ([self.sliders indexOfObject:sender]) self.state.softness = value;
    else self.state.weight = value;
    sender.accessibilityValue = [NSString stringWithFormat:@"%.0f", value];
    [self.state stageProgress];
    LGClockScheduleLayout();
    [self layout];
}
- (void)saveValue:(UISlider *)sender {
    [self.state persistProgress];
}
@end

static void *kLGClockFontPanelKey = &kLGClockFontPanelKey;
