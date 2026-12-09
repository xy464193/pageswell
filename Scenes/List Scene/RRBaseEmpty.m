//
//  RRBaseEmpty.m
//  rework-reader
//
//  Created by 张超 on 2019/3/23.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRBaseEmpty.h"
#import "../../Functions/Custom/RRReaderTheme.h"
@implementation RRBaseEmpty

- (NSDictionary *)attributesForEmptyDescription
{
    return @{NSFontAttributeName: RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightRegular)};
}

- (NSDictionary *)attributesForEmptyTitle
{
    return @{NSFontAttributeName: RRReaderFont(UIFontTextStyleHeadline, 17, UIFontWeightSemibold)};
}

- (BOOL)emptyDataSetShouldAllowScroll:(UIScrollView *)scrollView
{
    return NO;
}
@end
