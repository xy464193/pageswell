//
//  RRWebStyleModel.m
//  rework-reader
//
//  Created by 张超 on 2019/3/7.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRWebStyleModel.h"
@import ui_base;
NSString* const kWebFontSize = @"kWebFontSize";
NSString* const kWebTitleFontSize = @"kWebTitleFontSize";
NSString* const kWebLineHeight = @"kWebLineHeight";
NSString* const kWebAlign = @"kWebAlign";
NSString* const kWebFont = @"kWebFont";


@implementation RRWebStyleModel

// Historical identifiers are accepted only at the migration boundary.
+ (NSString *)normalizedFontIdentifier:(NSString *)font
{
    if ([font isEqualToString:@"SourceHanSerifCN"] || [font isEqualToString:@"SourceHanSerifCN-Light"] || [font isEqualToString:@"SourceHanSerifCN-Regular"] || [font isEqualToString:@"SourceHanSerifCN-SemiBold"]) return @"serif";
    if ([font isEqualToString:@"PingFangSC-Light"] || [font isEqualToString:@"PingFangSC-Regular"] || [font isEqualToString:@"PingFangSC-Medium"]) return @"sans-serif";
    return [@[@"-apple-system", @"sans-serif", @"serif", @"kaiti"] containsObject:font ?: @""] ? font : @"-apple-system";
}

+ (NSArray<NSString *> *)fontIdentifiers
{
    return @[@"-apple-system", @"sans-serif", @"serif", @"kaiti"];
}

+ (NSString *)fontTitleForIdentifier:(NSString *)font
{
    NSDictionary *keys = @{@"-apple-system": @"reader.appearance.font.system", @"sans-serif": @"reader.reading.font.black", @"serif": @"reader.reading.font.song", @"kaiti": @"reader.reading.font.kai"};
    return NSLocalizedString(keys[[self normalizedFontIdentifier:font]], nil);
}

+ (NSString *)CSSFontFamilyForIdentifier:(NSString *)font
{
    NSString *choice = [self normalizedFontIdentifier:font];
    if ([choice isEqualToString:@"serif"]) return @"'Songti SC',Georgia,serif";
    if ([choice isEqualToString:@"kaiti"]) return @"'Kaiti SC','STKaiti',Georgia,serif";
    if ([choice isEqualToString:@"sans-serif"]) return @"'PingFang SC',-apple-system,sans-serif";
    return @"-apple-system,sans-serif";
}

- (void)syncToCurrentStyle
{
    NSUserDefaults* ud = [NSUserDefaults standardUserDefaults];
    [ud setInteger:self.fontSize forKey:kWebFontSize];
    [ud setInteger:self.titleFontSize forKey:kWebTitleFontSize];
    [ud setDouble:self.lineHeight forKey:kWebLineHeight];
    [ud setObject:self.align forKey:kWebAlign];
    NSString *normalized = [RRWebStyleModel normalizedFontIdentifier:self.font];
    if (![self.font isEqualToString:normalized]) self.font = normalized;
    [ud setObject:self.font forKey:kWebFont];
    [ud synchronize];
}

+ (instancetype)currentStyle
{
    NSUserDefaults* ud = [NSUserDefaults standardUserDefaults];
    RRWebStyleModel * m = [[RRWebStyleModel alloc] init];
    m.titleFontSize = [ud integerForKey:kWebTitleFontSize];
    m.fontSize = [ud integerForKey:kWebFontSize];
    m.lineHeight = [ud doubleForKey:kWebLineHeight];
    m.align = [ud stringForKey:kWebAlign];
    NSString *font = [ud stringForKey:kWebFont];
    m.font = [self normalizedFontIdentifier:font];
    if (font && ![font isEqualToString:m.font]) [ud setObject:m.font forKey:kWebFont];
    
    return m;
}

+ (void)setupDefalut
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *legacyUI = [defaults stringForKey:@"mainFont"];
    if (legacyUI) {
        if (![defaults objectForKey:@"RRReaderUIFont"] && [legacyUI hasPrefix:@"SourceHanSerifCN"]) {
            [defaults setObject:@"reader.appearance.font.serif" forKey:@"RRReaderUIFont"];
        }
        [defaults removeObjectForKey:@"mainFont"];
    }
    NSString *appTitle = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: @"Pageswell";
    if ([UIDevice currentDevice].iPad()) {
        [[NSUserDefaults standardUserDefaults] registerDefaults:@{kWebFontSize:@(24),kWebTitleFontSize:@(30),kWebLineHeight:@(1.8),kWebAlign:@"left",kWebFont:@"-apple-system",@"kiCloudSetting":@(NO),@"kToolBackBtn":@(YES),@"kAutoThemeDarkMode":@(YES),@"kDefaultHomePage":@(0),@"kTipOfShake":@(NO),@"kReport":@(YES),@"kAppTitle":appTitle,@"kHideFaildBtn":@(NO)}];
    }
    else {
        [[NSUserDefaults standardUserDefaults] registerDefaults:@{kWebFontSize:@(18),kWebTitleFontSize:@(24),kWebLineHeight:@(1.8),kWebAlign:@"left",kWebFont:@"-apple-system",@"kiCloudSetting":@(NO),@"kToolBackBtn":@(YES),@"kAutoThemeDarkMode":@(YES),@"kDefaultHomePage":@(0),@"kTipOfShake":@(NO),@"kReport":@(YES),@"kAppTitle":appTitle,@"kHideFaildBtn":@(NO)}];
    }
}

@end
