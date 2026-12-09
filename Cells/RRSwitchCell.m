//
//  RRSwitchCell.m
//  rework-reader
//
//  Created by 张超 on 2019/2/15.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "../Functions/Custom/RRReaderTheme.h"
#import "RRSwitchCell.h"
#import "RRFeedInfoModel.h"
#import "RRModelItem.h"
#import "../Functions/Custom/RRReaderPresentation.h"

@interface RRSwitchCell ()
{
    
}
@property (nonatomic, weak) id<MVPModelProtocol> model;
@property (nonatomic, weak) IBOutlet NSLayoutConstraint *titleLeading;
@property (nonatomic, weak) IBOutlet NSLayoutConstraint *detailLeading;
@property (nonatomic, strong) IBOutlet NSLayoutConstraint *switchTrailing;
@property (nonatomic, strong) NSLayoutConstraint *groupedSwitchTrailing;
@property (nonatomic, strong) IBOutlet NSLayoutConstraint *detailTop;
@property (nonatomic, strong) NSLayoutConstraint *compactBottom;
@property (nonatomic, strong) NSLayoutConstraint *compactHeight;
@property (nonatomic, strong) IBOutlet NSLayoutConstraint *detailBottom;
@end

@implementation RRSwitchCell

- (void)awakeFromNib {
    [super awakeFromNib];
    RRReaderConfigureSwitch(self.opener);
    // Initialization code
    [[self opener] addTarget:self action:@selector(actionSwitch:) forControlEvents:UIControlEventValueChanged];
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    [super setSelected:selected animated:animated];

    // Configure the view for the selected state
}

- (void)prepareForReuse
{
    [super prepareForReuse];
    [self configureGroupedInset:0 compact:NO];
}

- (void)loadModel:(id<MVPModelProtocol>)model
{
    [super loadModel:model];
    self.titleLabel.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
    self.subLabel.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightRegular);
    self.model = model;
    if ([model isKindOfClass:[RRFeedInfoModel class]]) {
        RRFeedInfoModel* m = model;
        self.titleLabel.text = m.title;
        
        [self mvp_bindModel:model withProperties:@[@"switchValue",@"value"]];
    }
    else if([model isKindOfClass:[RRSetting class]])
    {
        RRSetting* s = model;
        self.titleLabel.text = s.title;
        self.subLabel.text = s.value;
        [self mvp_bindModel:s withProperties:@[@"switchValue",@"value"]];
    }
}

- (void)mvp_value:(id)value updateForKeypath:(NSString *)keypath
{
    if ([keypath isEqualToString:@"switchValue"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self.opener setOn:[value boolValue]];
        });
    }
    else if([keypath isEqualToString:@"value"])
    {
        dispatch_async(dispatch_get_main_queue(), ^{
            self.subLabel.text = value;
//            [self.subLabel sizeToFit];
        });
    }
}

- (void)configureGroupedInset:(CGFloat)inset compact:(BOOL)compact
{
    self.titleLeading.constant = 16 + inset;
    self.detailLeading.constant = 16 + inset;
    // Group surfaces are inset from the cell, not from its contentView.
    // Keep the switch at the same trailing edge even when a long detail wraps.
    if (inset > 0) {
        if (!self.groupedSwitchTrailing) {
            self.groupedSwitchTrailing = [self.trailingAnchor constraintEqualToAnchor:self.opener.trailingAnchor constant:18 + inset];
        }
        self.groupedSwitchTrailing.constant = 18 + inset;
        self.switchTrailing.active = NO;
        self.groupedSwitchTrailing.active = YES;
        [self.opener setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [self.titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh - 1 forAxis:UILayoutConstraintAxisHorizontal];
        [self.subLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh - 1 forAxis:UILayoutConstraintAxisHorizontal];
    } else {
        self.groupedSwitchTrailing.active = NO;
        self.switchTrailing.constant = 18;
        self.switchTrailing.active = YES;
        [self.opener setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
        [self.titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
        [self.subLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    }
    if (!self.compactBottom) self.compactBottom = [self.contentView.bottomAnchor constraintGreaterThanOrEqualToAnchor:self.titleLabel.bottomAnchor constant:11];
    if (!self.compactHeight) self.compactHeight = [self.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:44];
    if (compact) {
        self.detailBottom.active = NO;
        self.detailTop.active = NO;
        self.compactBottom.active = YES;
        self.compactHeight.active = YES;
    } else {
        self.compactBottom.active = NO;
        self.compactHeight.active = NO;
        self.detailTop.active = YES;
        self.detailBottom.active = YES;
    }
    self.subLabel.hidden = compact;
}

- (void)actionSwitch:(UISwitch*)sender
{
    if ([self.model isKindOfClass:[RRFeedInfoModel class]]) {
        RRFeedInfoModel* m = self.model;
        m.switchValue = @(sender.on);
    }
    else if([self.model isKindOfClass:[RRSetting class]]){
        RRSetting* m = self.model;
        m.switchValue = @(sender.on);
        [self.presenter mvp_runAction:m.action value:sender];
    }
}
@end
