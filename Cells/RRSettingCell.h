//
//  RRSettingCell.h
//  rework-reader
//
//  Created by 张超 on 2019/2/11.
//  Copyright © 2019 orzer. All rights reserved.
//

#import <UIKit/UIKit.h>
@import mvc_base;
NS_ASSUME_NONNULL_BEGIN

@interface RRSettingCell : MVPContentCell
@property (weak, nonatomic) IBOutlet UILabel *titleLabel;
@property (weak, nonatomic) IBOutlet UILabel *subLabel;

- (void)configureGroupedRowWithInset:(CGFloat)inset;
- (void)configureChoiceMenu:(UIMenu *)menu value:(NSString *)value;
- (void)configureIndexIcon:(NSString *)symbol;
- (void)configureIndexSubtitle:(nullable NSString *)subtitle topSpacing:(BOOL)spaced;

@end

NS_ASSUME_NONNULL_END
