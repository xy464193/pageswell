//
//  RRIconSettingCell.m
//  rework-reader
//
//  Created by 张超 on 2019/3/7.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRIconSettingCell.h"
#import "RRIconSettingModel.h"
#import "../Functions/Custom/RRReaderTheme.h"
@implementation RRIconSettingCell

- (void)awakeFromNib {
    [super awakeFromNib];
    // Initialization code
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    [super setSelected:selected animated:animated];

    // Configure the view for the selected state
}

- (void)loadModel:(RRIconSettingModel*)model
{
    self.textLabel.text = model.title;
    if (model.icon) {
        self.imageView.image = [UIImage imageNamed:model.icon];
    }
    else {
        self.imageView.image = [UIImage new];
    }
    self.textLabel.font = RRReaderFont(UIFontTextStyleBody, 17, UIFontWeightRegular);
    self.detailTextLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightRegular);
   
    self.detailTextLabel.text = model.subtitle;
    
}

- (void)prepareForReuse
{
    [super prepareForReuse];
}

@end
