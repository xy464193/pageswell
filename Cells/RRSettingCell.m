//
//  RRSettingCell.m
//  rework-reader
//
//  Created by 张超 on 2019/2/11.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRSettingCell.h"
#import "RRModelItem.h"
#import "../Functions/Custom/RRReaderTheme.h"
#import "../Functions/Custom/RRReaderPresentation.h"

@interface RRSettingCell ()
@property (nonatomic, strong) UIButton *choiceButton;
@property (nonatomic, strong) UIImageView *indexIcon;
@property (nonatomic, strong) UIImageView *groupedDisclosure;
@property (nonatomic, strong) NSLayoutConstraint *groupedDisclosureTrailing;
@property (nonatomic, strong) UILabel *indexSubtitle;
@property (nonatomic, weak) IBOutlet NSLayoutConstraint *titleLeading;
@property (nonatomic, weak) IBOutlet NSLayoutConstraint *titleTop;
@property (nonatomic, weak) IBOutlet NSLayoutConstraint *titleBottom;
@property (nonatomic, weak) IBOutlet NSLayoutConstraint *valueTrailing;
@end

@implementation RRSettingCell

- (void)awakeFromNib {
    [super awakeFromNib];
    // Initialization code
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    [super setSelected:selected animated:animated];

    // Configure the view for the selected state
}

- (void)loadModel:(RRSetting*)item
{
    [super loadModel:item];
    self.titleLabel.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
    self.subLabel.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightRegular);
    self.choiceButton.menu = nil;
    self.choiceButton.hidden = YES;
    self.choiceButton.enabled = YES;
    self.accessoryView = nil;
    self.groupedDisclosure.hidden = YES;
    self.indexIcon.hidden = YES;
    self.indexSubtitle.hidden = YES;
    self.titleLeading.constant = 16;
    self.valueTrailing.constant = 16;
    self.titleTop.constant = 12;
    self.titleBottom.constant = 12;
    self.titleLabel.accessibilityElementsHidden = NO;
    self.subLabel.accessibilityElementsHidden = NO;
    self.titleLabel.text = item.title;
    self.selectionStyle = item.action.length || item.select ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    if ([item.type intValue] == 1) {
        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    else {
        self.accessoryType = UITableViewCellAccessoryNone;
    }
    if ([item.type integerValue] != RRSettingTypeSubSetting) {
        self.subLabel.text = item.value;
    }
    else {
        self.subLabel.text = @"";
        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    if ([item.type integerValue] == RRSettingTypeDymaticValue) {
        self.subLabel.text = [self.presenter mvp_valueWithSelectorName:item.value];
    }
}

- (void)configureGroupedRowWithInset:(CGFloat)inset
{
    self.titleLeading.constant = 16 + inset;
    // Grouped backgrounds are inset independently of UIKit's system accessory.
    // Keep ordinary disclosure glyphs inside the same trailing margin as values.
    if (!self.accessoryView && self.accessoryType == UITableViewCellAccessoryDisclosureIndicator) {
        self.accessoryType = UITableViewCellAccessoryNone;
        if (!self.groupedDisclosure) {
            UIImageView *glyph = [[UIImageView alloc] initWithImage:RRReaderSymbol(@"chevron.forward", 12)];
            glyph.translatesAutoresizingMaskIntoConstraints = NO;
            glyph.contentMode = UIViewContentModeScaleAspectFit;
            glyph.tintColor = RRReaderMutedColor();
            glyph.isAccessibilityElement = NO;
            glyph.userInteractionEnabled = NO;
            [self.contentView addSubview:glyph];
            self.groupedDisclosure = glyph;
            self.groupedDisclosureTrailing = [glyph.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor];
            [NSLayoutConstraint activateConstraints:@[
                self.groupedDisclosureTrailing,
                [glyph.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
                [glyph.widthAnchor constraintEqualToConstant:12],
                [glyph.heightAnchor constraintEqualToConstant:16],
            ]];
        }
        self.groupedDisclosureTrailing.constant = -(inset + 16);
        self.groupedDisclosure.hidden = NO;
        self.valueTrailing.constant = inset + 16 + 12 + 8;
        return;
    }
    // A custom accessory already reduces the content view's available width.
    UIView *accessory = self.accessoryView;
    self.valueTrailing.constant = accessory ? 16 : 16 + inset;
    if (accessory) {
        CGSize size = accessory.bounds.size;
        UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size.width + inset, size.height)];
        container.userInteractionEnabled = NO;
        BOOL rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        accessory.frame = CGRectMake(rtl ? inset : 0, 0, size.width, size.height);
        self.accessoryView = container;
        [container addSubview:accessory];
    }
}

- (void)configureIndexSubtitle:(NSString *)subtitle topSpacing:(BOOL)spaced
{
    if (spaced) self.titleTop.constant += 16;
    if (!subtitle.length) return;
    if (!self.indexSubtitle) {
        self.indexSubtitle = [UILabel new];
        self.indexSubtitle.translatesAutoresizingMaskIntoConstraints = NO;
        self.indexSubtitle.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightRegular);
        self.indexSubtitle.adjustsFontForContentSizeCategory = YES;
        self.indexSubtitle.textColor = RRReaderMutedColor();
        self.indexSubtitle.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:self.indexSubtitle];
        [NSLayoutConstraint activateConstraints:@[
            [self.indexSubtitle.leadingAnchor constraintEqualToAnchor:self.titleLabel.leadingAnchor],
            [self.indexSubtitle.topAnchor constraintEqualToAnchor:self.titleLabel.bottomAnchor constant:3],
            [self.indexSubtitle.trailingAnchor constraintLessThanOrEqualToAnchor:self.contentView.trailingAnchor constant:-16],
        ]];
    }
    self.subLabel.text = @"";
    self.indexSubtitle.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightRegular);
    self.indexSubtitle.text = subtitle;
    self.indexSubtitle.hidden = NO;
    self.titleBottom.constant = ceil(self.indexSubtitle.font.lineHeight) + 13;
}

- (void)configureIndexIcon:(NSString *)symbol
{
    if (!self.indexIcon) {
        self.indexIcon = [UIImageView new];
        self.indexIcon.translatesAutoresizingMaskIntoConstraints = NO;
        self.indexIcon.contentMode = UIViewContentModeCenter;
        self.indexIcon.tintColor = RRReaderMutedColor();
        [self.contentView addSubview:self.indexIcon];
        [NSLayoutConstraint activateConstraints:@[
            [self.indexIcon.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:20],
            [self.indexIcon.centerYAnchor constraintEqualToAnchor:self.titleLabel.centerYAnchor],
            [self.indexIcon.widthAnchor constraintEqualToConstant:24],
            [self.indexIcon.heightAnchor constraintEqualToConstant:24],
        ]];
    }
    self.indexIcon.image = RRReaderSymbol(symbol, 20);
    self.indexIcon.hidden = NO;
    self.titleLeading.constant = 56;
    self.accessoryType = UITableViewCellAccessoryNone;
}

- (void)configureChoiceMenu:(UIMenu *)menu value:(NSString *)value
{
    if (!self.choiceButton) {
        self.choiceButton = [UIButton buttonWithType:UIButtonTypeSystem];
        self.choiceButton.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:self.choiceButton];
        [NSLayoutConstraint activateConstraints:@[
            [self.choiceButton.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [self.choiceButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [self.choiceButton.topAnchor constraintEqualToAnchor:self.topAnchor],
            [self.choiceButton.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        ]];
    }
    [self bringSubviewToFront:self.choiceButton];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.isAccessibilityElement = NO;
    self.titleLabel.accessibilityElementsHidden = YES;
    self.subLabel.accessibilityElementsHidden = YES;
    self.subLabel.text = value;
    RRReaderConfigureChoiceButton(self.choiceButton, self.titleLabel.text, value, menu);
    self.choiceButton.hidden = NO;
    BOOL enabled = NO;
    for (UIMenuElement *element in menu.children) {
        if (![element isKindOfClass:UIAction.class] || !(((UIAction *)element).attributes & UIMenuElementAttributesDisabled)) { enabled = YES; break; }
    }
    self.choiceButton.enabled = enabled;
    if (!enabled) self.subLabel.textColor = [RRReaderMutedColor() colorWithAlphaComponent:0.65];

    UIImageView *chevron = RRReaderChoiceChevron();
    self.accessoryType = UITableViewCellAccessoryNone;
    self.accessoryView = chevron;
}


@end
