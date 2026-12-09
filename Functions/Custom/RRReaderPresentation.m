#import "RRReaderPresentation.h"
#import "RRReaderTheme.h"
#import <math.h>
@import ui_base;

static const NSInteger RRReaderFeedbackTag = 274910;

static void RRReaderPresentFeedback(UIViewController *controller, NSString *message, BOOL persistent)
{
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RRReaderPresentFeedback(controller, message, persistent);
        });
        return;
    }
    UIView *host = controller.viewIfLoaded;
    if (!host) return;
    [[host viewWithTag:RRReaderFeedbackTag] removeFromSuperview];
    if (!message.length || !host.window) return;

    UILabel *label = [UILabel new];
    label.text = message;
    label.font = RRReaderFont(UIFontTextStyleFootnote, 14, UIFontWeightMedium);
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = RRReaderTextColor();
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    UIStackView *banner = [[UIStackView alloc] initWithArrangedSubviews:@[label]];
    banner.tag = RRReaderFeedbackTag;
    banner.backgroundColor = RRReaderSurfaceColor();
    banner.layer.cornerRadius = 12;
    banner.layoutMarginsRelativeArrangement = YES;
    banner.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(10, 16, 10, 16);
    banner.translatesAutoresizingMaskIntoConstraints = NO;
    banner.userInteractionEnabled = NO;
    [host addSubview:banner];
    UILayoutGuide *safe = host.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [banner.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [banner.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-16],
        [banner.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:16],
        [banner.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-16],
    ]];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, message);
    if (!persistent) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [banner removeFromSuperview];
        });
    }
}

void RRReaderShowGlobalFeedback(NSString *message)
{
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ RRReaderShowGlobalFeedback(message); }); return; }
    UIViewController *controller = nil;
    if (!controller && message.length) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                if (!window.isKeyWindow) continue;
                controller = window.rootViewController;
                while (controller) {
                    UIViewController *next = controller.presentedViewController;
                    if (!next && [controller isKindOfClass:UINavigationController.class]) next = ((UINavigationController *)controller).visibleViewController;
                    if (!next && [controller isKindOfClass:UITabBarController.class]) next = ((UITabBarController *)controller).selectedViewController;
                    if (!next && [controller isKindOfClass:UISplitViewController.class]) next = ((UISplitViewController *)controller).viewControllers.lastObject;
                    if (!next || next == controller) break;
                    controller = next;
                }
                break;
            }
            if (controller) break;
        }
    }
    RRReaderPresentFeedback(controller, message, NO);
}

void RRReaderShowFeedback(UIViewController *controller, NSString *message)
{
    RRReaderPresentFeedback(controller, message, NO);
}

void RRReaderSetProgress(UIViewController *controller, NSString *message)
{
    RRReaderPresentFeedback(controller, message, YES);
}

// Quantize relative to the minimum and commit only when tracking ends, including AX adjustments.
@interface RRReaderStepSlider : UISlider
@property (nonatomic) float step;
@property (nonatomic, copy) NSString *valueFormat;
@property (nonatomic, copy) void (^liveChange)(float);
@property (nonatomic, copy) void (^commitChange)(float);
@property (nonatomic) float lastCommittedValue;
- (void)changeValue;
- (void)commitValue;
@end

@implementation RRReaderStepSlider
- (CGRect)trackRectForBounds:(CGRect)bounds
{
    CGRect rect = [super trackRectForBounds:bounds];
    return CGRectMake(rect.origin.x, CGRectGetMidY(rect) - 1.5, rect.size.width, 3);
}
- (void)changeValue
{
    float value = MIN(self.maximumValue, MAX(self.minimumValue, self.minimumValue + roundf((self.value - self.minimumValue) / self.step) * self.step));
    [self setValue:value animated:NO];
    self.accessibilityValue = [NSString stringWithFormat:self.valueFormat, (double)value];
    if (self.liveChange) self.liveChange(value);
    if (!self.tracking) [self commitValue];
}
- (void)commitValue
{
    if (fabsf(self.value - self.lastCommittedValue) < 0.0001f) return;
    self.lastCommittedValue = self.value;
    if (self.commitChange) self.commitChange(self.value);
}
- (void)accessibilityIncrement
{
    self.value = MIN(self.maximumValue, self.value + self.step);
    [self changeValue];
}
- (void)accessibilityDecrement
{
    self.value = MAX(self.minimumValue, self.value - self.step);
    [self changeValue];
}
@end

UISlider *RRReaderMakeSlider(NSString *title, float minimum, float maximum, float value, float step,
    NSString *format, void (^changed)(float), void (^committed)(float))
{
    RRReaderStepSlider *slider = [RRReaderStepSlider new];
    slider.minimumValue = minimum;
    slider.maximumValue = maximum;
    slider.step = step;
    slider.valueFormat = format;
    slider.value = MIN(maximum, MAX(minimum, minimum + roundf((value - minimum) / step) * step));
    slider.lastCommittedValue = slider.value;
    slider.continuous = YES;
    slider.accessibilityLabel = title;
    slider.accessibilityValue = [NSString stringWithFormat:format, (double)slider.value];
    slider.minimumTrackTintColor = RRReaderAccentColor();
    slider.maximumTrackTintColor = UIColor.tertiaryLabelColor;
    // Reeder-style thin track with a small white thumb; retain native UIKit gesture/AX behavior.
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(20, 20)];
    UIImage *thumb = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef cg = context.CGContext;
        CGContextSetShadowWithColor(cg, CGSizeMake(0, 1), 1.2, [UIColor colorWithWhite:0 alpha:0.24].CGColor);
        UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(2, 2, 16, 16)];
        [UIColor.whiteColor setFill];
        [circle fill];
        CGContextSetShadowWithColor(cg, CGSizeZero, 0, NULL);
        [[UIColor colorWithWhite:0.65 alpha:0.45] setStroke];
        circle.lineWidth = 0.5;
        [circle stroke];
    }];
    [slider setThumbImage:thumb forState:UIControlStateNormal];
    [slider setThumbImage:thumb forState:UIControlStateHighlighted];
    slider.liveChange = changed;
    slider.commitChange = committed;
    [slider addTarget:slider action:@selector(changeValue) forControlEvents:UIControlEventValueChanged];
    [slider addTarget:slider action:@selector(commitValue) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [slider.widthAnchor constraintGreaterThanOrEqualToConstant:60].active = YES;
    [slider setContentHuggingPriority:UILayoutPriorityDefaultLow - 1 forAxis:UILayoutConstraintAxisHorizontal];
    return slider;
}

UILabel *RRReaderSliderValueLabel(void)
{
    UILabel *label = [UILabel new];
    label.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightMedium];
    label.textColor = RRReaderCanvasColor();
    label.backgroundColor = RRReaderMutedColor();
    label.layer.cornerRadius = 3;
    label.clipsToBounds = YES;
    label.textAlignment = NSTextAlignmentCenter;
    label.isAccessibilityElement = NO;
    [label.widthAnchor constraintGreaterThanOrEqualToConstant:38].active = YES;
    [label.heightAnchor constraintGreaterThanOrEqualToConstant:18].active = YES;
    [label setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    [label setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    return label;
}

UIImageView *RRReaderChoiceChevron(void)
{
    UIImageView *chevron = [[UIImageView alloc] initWithImage:RRReaderSymbol(@"chevron.down", 11)];
    chevron.tintColor = RRReaderMutedColor();
    chevron.isAccessibilityElement = NO;
    return chevron;
}

void RRReaderConfigureChoiceButton(UIButton *button, NSString *title, NSString *value, UIMenu *menu)
{
    button.accessibilityLabel = title;
    button.accessibilityValue = value;
    button.accessibilityHint = NSLocalizedString(@"reader.show-available-options", nil);
    button.menu = menu;
    button.showsMenuAsPrimaryAction = YES;
}

void RRReaderConfigureSwitch(UISwitch *control)
{
    control.onTintColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        NSString *key = dark ? @"mainTintColorDark" : @"mainTintColor";
        NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:key];
        return UIColor.hex(saved) ?: UIColor.hex(dark ? @"#F5A623" : @"#BD10E0");
    }];
    control.thumbTintColor = UIColor.whiteColor;
}

UIView *RRSettingsGroupBackground(BOOL first, BOOL last, CGFloat horizontalInset)
{
    UIView *background = [UIView new];
    background.backgroundColor = RRSettingsPageColor();
    UIView *surface = [UIView new];
    surface.translatesAutoresizingMaskIntoConstraints = NO;
    surface.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    surface.layer.cornerCurve = kCACornerCurveContinuous;
    surface.layer.cornerRadius = first || last ? 12.0 : 0;
    CACornerMask corners = 0;
    if (first) corners |= kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    if (last) corners |= kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    surface.layer.maskedCorners = corners;
    surface.clipsToBounds = YES;
    [background addSubview:surface];
    [NSLayoutConstraint activateConstraints:@[
        [surface.leadingAnchor constraintEqualToAnchor:background.leadingAnchor constant:horizontalInset],
        [surface.trailingAnchor constraintEqualToAnchor:background.trailingAnchor constant:-horizontalInset],
        [surface.topAnchor constraintEqualToAnchor:background.topAnchor],
        [surface.bottomAnchor constraintEqualToAnchor:background.bottomAnchor],
    ]];
    if (!last) {
        UIView *separator = [UIView new];
        separator.translatesAutoresizingMaskIntoConstraints = NO;
        separator.backgroundColor = UIColor.separatorColor;
        [surface addSubview:separator];
        [NSLayoutConstraint activateConstraints:@[
            [separator.leadingAnchor constraintEqualToAnchor:surface.leadingAnchor constant:16],
            [separator.trailingAnchor constraintEqualToAnchor:surface.trailingAnchor],
            [separator.bottomAnchor constraintEqualToAnchor:surface.bottomAnchor],
            [separator.heightAnchor constraintEqualToConstant:0.5],
        ]];
    }
    return background;
}

@interface RRReaderOptionsSheet ()
@property (nonatomic, strong) UIStackView *rows;
@end

@implementation RRReaderOptionsSheet

- (instancetype)initWithTitle:(NSString *)title
{
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        self.title = title;
        self.modalPresentationStyle = UIModalPresentationPageSheet;
        _rows = [UIStackView new];
        _rows.axis = UILayoutConstraintAxisVertical;
        _rows.spacing = 10;
    }
    return self;
}

- (UILabel *)labelForText:(NSString *)text
{
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = RRReaderTextColor();
    label.numberOfLines = 0;
    return label;
}

- (UIStackView *)rowWithViews:(NSArray<UIView *> *)views
{
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:views];
    row.spacing = 12;
    row.alignment = UIStackViewAlignmentCenter;
    [row.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    return row;
}

- (void)addToggle:(NSString *)title enabled:(BOOL)enabled changed:(void (^)(BOOL))changed
{
    UISwitch *control = [UISwitch new];
    RRReaderConfigureSwitch(control);
    control.on = enabled;
    control.accessibilityLabel = title;
    [control setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [control setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [control addAction:[UIAction actionWithHandler:^(UIAction *action) {
        changed([(UISwitch *)action.sender isOn]);
    }] forControlEvents:UIControlEventValueChanged];
    UILabel *label = [self labelForText:title];
    label.isAccessibilityElement = NO;
    [self.rows addArrangedSubview:[self rowWithViews:@[label, control]]];
}

- (void)addSlider:(NSString *)title minimum:(float)minimum maximum:(float)maximum value:(float)value
             step:(float)step changed:(void (^)(float))changed committed:(void (^)(float))committed
{
    NSString *format = step < 1 ? @"%.1f" : @"%.0f";
    UILabel *label = [self labelForText:title];
    UILabel *amount = RRReaderSliderValueLabel();
    label.isAccessibilityElement = NO;
    amount.isAccessibilityElement = NO;
    UISlider *slider = RRReaderMakeSlider(title, minimum, maximum, value, step, format, ^(float next) {
        amount.text = [NSString stringWithFormat:format, (double)next];
        changed(next);
    }, committed);
    amount.text = slider.accessibilityValue;
    // Preserve the Sheet's original single-row title / slider / value layout.
    [self.rows addArrangedSubview:[self rowWithViews:@[label, slider, amount]]];
}

- (void)addChoice:(NSString *)title options:(NSArray<NSString *> *)options selected:(NSUInteger)selected
          changed:(void (^)(NSUInteger))changed
{
    UILabel *label = [self labelForText:title];
    label.isAccessibilityElement = NO;
    UILabel *value = [self labelForText:selected < options.count ? options[selected] : @""];
    value.textColor = RRReaderMutedColor();
    value.isAccessibilityElement = NO;
    value.textAlignment = NSTextAlignmentNatural;
    [value setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [value setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    UIImageView *chevron = RRReaderChoiceChevron();
    [chevron setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [chevron setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *row = [self rowWithViews:@[label, value, chevron]];
    UIButton *choice = [UIButton buttonWithType:UIButtonTypeSystem];
    choice.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:choice];
    [NSLayoutConstraint activateConstraints:@[
        [choice.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [choice.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [choice.topAnchor constraintEqualToAnchor:row.topAnchor],
        [choice.bottomAnchor constraintEqualToAnchor:row.bottomAnchor],
    ]];
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    __weak UIButton *weakChoice = choice;
    for (NSUInteger index = 0; index < options.count; index++) {
        NSString *identifier = [NSString stringWithFormat:@"reader-choice-%lu", (unsigned long)index];
        UIAction *action = [UIAction actionWithTitle:options[index] image:nil identifier:identifier handler:^(__kindof UIAction *action) {
            value.text = options[index];
            UIButton *button = weakChoice;
            button.accessibilityValue = options[index];
            NSArray<UIMenuElement *> *children = button.menu.children;
            for (UIMenuElement *element in children) {
                if ([element isKindOfClass:UIAction.class]) {
                    UIAction *candidate = (UIAction *)element;
                    candidate.state = [candidate.identifier isEqualToString:action.identifier] ? UIMenuElementStateOn : UIMenuElementStateOff;
                }
            }
            if (button.menu) button.menu = [button.menu menuByReplacingChildren:children];
            changed(index);
        }];
        if (index == selected) action.state = UIMenuElementStateOn;
        [actions addObject:action];
    }
    RRReaderConfigureChoiceButton(choice, title, value.text, [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsSingleSelection children:actions]);
    [self.rows addArrangedSubview:row];
}

- (void)addAction:(NSString *)title handler:(dispatch_block_t)handler
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *configuration = UIButtonConfiguration.tintedButtonConfiguration;
    configuration.title = title;
    button.configuration = configuration;
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    __weak typeof(self) weakSelf = self;
    [button addAction:[UIAction actionWithHandler:^(UIAction *action) {
        [weakSelf dismissViewControllerAnimated:YES completion:handler];
    }] forControlEvents:UIControlEventTouchUpInside];
    [self.rows addArrangedSubview:button];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = RRReaderCanvasColor();
    self.view.accessibilityViewIsModal = YES;
    UILabel *heading = [self labelForText:self.title];
    heading.font = RRReaderFont(UIFontTextStyleHeadline, 18, UIFontWeightSemibold);
    heading.accessibilityTraits |= UIAccessibilityTraitHeader;
    UIButton *close = RRReaderToolbarButton(@"xmark", NSLocalizedString(@"reader.close", nil), 14, 44, self, @selector(closePanel));
    [self.rows insertArrangedSubview:[self rowWithViews:@[heading, close]] atIndex:0];

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.rows.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    [scroll addSubview:self.rows];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    UILayoutGuide *content = scroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [self.rows.topAnchor constraintEqualToAnchor:content.topAnchor constant:16],
        [self.rows.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
        [self.rows.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
        [self.rows.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-20],
        [self.rows.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40],
    ]];
}

- (void)showFrom:(UIViewController *)controller
{
    UIWindow *window = controller.viewIfLoaded.window;
    if (!window || controller.presentedViewController) return;
    [self loadViewIfNeeded];
    UIStackView *rows = self.rows;
    CGFloat width = MAX(200, MIN(CGRectGetWidth(window.bounds), 540) - 40);
    self.sheetPresentationController.detents = @[[UISheetPresentationControllerDetent customDetentWithIdentifier:@"reader-options" resolver:^CGFloat(id<UISheetPresentationControllerDetentResolutionContext> context) {
        CGSize size = [rows systemLayoutSizeFittingSize:CGSizeMake(width, 0)
                        withHorizontalFittingPriority:UILayoutPriorityRequired
                              verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
        return MIN(ceil(size.height) + 36, context.maximumDetentValue);
    }]];
    self.sheetPresentationController.prefersGrabberVisible = YES;
    self.sheetPresentationController.prefersEdgeAttachedInCompactHeight = YES;
    [controller presentViewController:self animated:YES completion:nil];
}

- (void)closePanel
{
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end
