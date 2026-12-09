//
//  RRListEmpty.m
//  rework-reader
//
//  Created by 张超 on 2019/3/13.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRListEmpty.h"
#import "../../Functions/Custom/RRReaderTheme.h"

@implementation RRListEmpty

- (NSString *)titleForEmptyTitle
{
    return self.searching ? NSLocalizedString(@"reader.no-matching-articles", nil) : NSLocalizedString(@"reader.no-articles-yet", nil);
}

- (NSString *)titleForEmptyDescription
{
    return self.searching ? NSLocalizedString(@"reader.try-a-different-search-term-or-filter", nil) : NSLocalizedString(@"reader.this-list-is-empty-pull-down-to-refresh", nil);
}

- (NSDictionary *)attributesForEmptyTitle
{
    return @{NSFontAttributeName: RRReaderFont(UIFontTextStyleTitle2, 22, UIFontWeightSemibold),
             NSForegroundColorAttributeName: RRReaderTextColor()};
}

- (NSDictionary *)attributesForEmptyDescription
{
    return @{NSFontAttributeName: RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular),
             NSForegroundColorAttributeName: RRReaderMutedColor()};
}

- (NSAttributedString *)buttonTitleForEmptyDataSet:(UIScrollView *)scrollView forState:(UIControlState)state
{
    if (self.searching) return nil;
    return [[NSAttributedString alloc] initWithString:NSLocalizedString(@"reader.refresh-articles", nil)
                                          attributes:[self buttonTitleAttributesForState:state]];
}

- (NSDictionary *)buttonTitleAttributesForState:(NSUInteger)state
{
    return @{NSFontAttributeName: RRReaderFont(UIFontTextStyleHeadline, 16, UIFontWeightMedium),
             NSForegroundColorAttributeName: RRReaderAccentColor()};
}

- (UIImage *)image
{
    return [UIImage systemImageNamed:@"doc.text"];
}

- (UIColor *)imageTintColor
{
    return RRReaderMutedColor();
}

- (void)didTapButton:(UIButton *)button
{
    if (self.actionBlock) {
        self.actionBlock();
    }
}

- (BOOL)emptyDataSetShouldAllowScroll:(UIScrollView *)scrollView
{
    return YES;
}
//
//- (CGFloat)verticalOffsetForEmptyDataSet:(UIScrollView *)scrollView
//{
//    return - 100;
//}




@end
