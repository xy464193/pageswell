//
//  RRTitleCell.m
//  rework-reader
//
//  Created by 张超 on 2019/2/15.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "../Functions/Custom/RRReaderTheme.h"
#import "RRTitleCell.h"
#import "RRFeedInfoModel.h"
#import "RRModelItem.h"
#import "OPMLDocument.h"
@implementation RRTitleCell

- (void)awakeFromNib {
    [super awakeFromNib];
    // Initialization code
//    [self setAccessibilityTraits:UIAccessibilityTraitHeader];
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    [super setSelected:selected animated:animated];

    // Configure the view for the selected state
}

- (void)loadModel:(id<MVPModelProtocol>)model
{
    self.titleLabel.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightSemibold);
    if ([model isKindOfClass:[OPMLOutline class]]) {
        OPMLOutline* o = model;
        self.titleLabel.text = o.title?o.title:o.text;
        return;
    }
    if ([model isKindOfClass:RRSetting.class]) {
        self.titleLabel.text = ((RRSetting *)model).title;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.titleLabel.accessibilityTraits |= UIAccessibilityTraitHeader;
        return;
    }
    RRFeedInfoModel* m = model;
    self.titleLabel.text = m.title;
}


@end
