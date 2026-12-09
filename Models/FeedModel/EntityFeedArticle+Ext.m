//
//  EntityFeedArticle+Ext.m
//  rework-reader
//
//  Created by 张超 on 2020/3/18.
//  Copyright © 2020 orzer. All rights reserved.
//

#import "EntityFeedArticle+Ext.h"
@import Foundation;
@import oc_string;
#import "NSString+HTML.h"
@import RegexKitLite;

@implementation EntityFeedArticle (Ext)

- (NSString *)rrPublicationDay
{
    NSDate *date = self.date;
    return date ? [[NSCalendar autoupdatingCurrentCalendar] startOfDayForDate:date].description : @"";
}

- (NSString *)showContent
{
    NSString *source = self.content.length > 30 ? self.content : self.summary;
    if (!source) return nil;

    // Cell selection and configuration both need the same plain text.
    static NSCache<NSString *, NSString *> *previews;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        previews = [NSCache new];
        previews.countLimit = 128;
        previews.totalCostLimit = 2 * 1024 * 1024;
    });
    NSString *cached = [previews objectForKey:source];
    if (cached) return cached;

    NSString *temp = [source stringByDecodingHTMLEntities];
    temp = [temp stringByConvertingHTMLToPlainText];
    temp = [temp stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    temp = [temp stringByReplacingOccurrencesOfRegex:@"\\s+" withString:@" "];
    if (temp) {
        NSUInteger cost = (source.length + temp.length) * sizeof(unichar);
        if (cost <= previews.totalCostLimit) [previews setObject:temp forKey:source cost:cost];
    }
    return temp;
}

- (CGFloat)titleHeightWithFont:(id)font width:(CGFloat)width
{
    return [self title:self.title HeightWithFont:font width:width];
}


- (CGFloat)title:(NSString*)title HeightWithFont:(id)font width:(CGFloat)width
{
    return [title boundingRectWithSize:CGSizeMake(width, MAXFLOAT) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:font} context:nil].size.height;
}

@end
