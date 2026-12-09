#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT void RRReaderShowGlobalFeedback(NSString *message);
FOUNDATION_EXPORT void RRReaderShowFeedback(UIViewController * _Nullable controller, NSString *message);
FOUNDATION_EXPORT void RRReaderSetProgress(UIViewController * _Nullable controller, NSString * _Nullable message);

FOUNDATION_EXPORT UISlider *RRReaderMakeSlider(NSString *title, float minimum, float maximum, float value, float step,
    NSString *format, void (^changed)(float value), void (^committed)(float value));
FOUNDATION_EXPORT UILabel *RRReaderSliderValueLabel(void);
FOUNDATION_EXPORT UIImageView *RRReaderChoiceChevron(void);
FOUNDATION_EXPORT void RRReaderConfigureChoiceButton(UIButton *button, NSString *title, NSString *value, UIMenu *menu);
FOUNDATION_EXPORT void RRReaderConfigureSwitch(UISwitch *control);
FOUNDATION_EXPORT UIView *RRSettingsGroupBackground(BOOL first, BOOL last, CGFloat horizontalInset);

@interface RRReaderOptionsSheet : UIViewController
- (instancetype)initWithTitle:(NSString *)title;
- (void)addToggle:(NSString *)title enabled:(BOOL)enabled changed:(void (^)(BOOL enabled))changed;
- (void)addSlider:(NSString *)title minimum:(float)minimum maximum:(float)maximum value:(float)value
             step:(float)step changed:(void (^)(float value))changed committed:(void (^)(float value))committed;
- (void)addChoice:(NSString *)title options:(NSArray<NSString *> *)options selected:(NSUInteger)selected
          changed:(void (^)(NSUInteger index))changed;
- (void)addAction:(NSString *)title handler:(dispatch_block_t)handler;
- (void)showFrom:(UIViewController *)controller;
@end

NS_ASSUME_NONNULL_END
