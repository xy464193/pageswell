#import <UIKit/UIKit.h>

// Reader's own semantic palette. Keep values aligned with replica/design/tokens.json.
static inline UIColor *RRReaderColor(CGFloat lightRed, CGFloat lightGreen, CGFloat lightBlue,
                                    CGFloat darkRed, CGFloat darkGreen, CGFloat darkBlue)
{
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
        return [UIColor colorWithRed:(dark ? darkRed : lightRed) / 255.0
                              green:(dark ? darkGreen : lightGreen) / 255.0
                               blue:(dark ? darkBlue : lightBlue) / 255.0 alpha:1];
    }];
}

static inline UIColor *RRReaderCanvasColor(void) { return RRReaderColor(250, 250, 250, 19, 19, 19); }
static inline UIColor *RRSettingsPageColor(void) { return RRReaderColor(242, 243, 245, 20, 20, 20); }
static inline UIColor *RRReaderSurfaceColor(void) { return RRReaderColor(229, 229, 229, 43, 43, 43); }
static inline UIColor *RRReaderTextColor(void) { return RRReaderColor(66, 66, 66, 235, 235, 235); }
static inline UIColor *RRReaderMutedColor(void) { return RRReaderColor(98, 98, 98, 176, 176, 176); }
static inline UIColor *RRReaderAccentColor(void) { return RRReaderColor(85, 85, 85, 202, 202, 202); }
static inline UIColor *RRReaderOnAccentColor(void) { return RRReaderColor(255, 255, 255, 27, 27, 27); }

static inline UIFont *RRReaderFont(UIFontTextStyle style, CGFloat size, CGFloat weight);

static inline UINavigationBarAppearance *RRSettingsBarAppearance(void)
{
    UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
    [appearance configureWithOpaqueBackground];
    appearance.backgroundColor = RRSettingsPageColor();
    appearance.shadowColor = UIColor.clearColor;
    appearance.titleTextAttributes = @{NSForegroundColorAttributeName: RRReaderTextColor(),
                                       NSFontAttributeName: RRReaderFont(UIFontTextStyleHeadline, 17, UIFontWeightSemibold)};
    return appearance;
}

static inline BOOL RRReaderShowsFeedIcons(void)
{
    return ![NSUserDefaults.standardUserDefaults boolForKey:@"RRReaderHidesFeedIcons"];
}

static inline BOOL RRReaderDimsReadArticles(void)
{
    return ![NSUserDefaults.standardUserDefaults boolForKey:@"RRReaderKeepsReadContrast"];
}

static NSString *const RRReaderShowsArticleThumbnailsKey = @"RRReaderShowsArticleThumbnails";

static inline UIImage *RRReaderSymbol(NSString *name, CGFloat pointSize)
{
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:pointSize weight:UIImageSymbolWeightRegular];
    return [[UIImage systemImageNamed:name] imageByApplyingSymbolConfiguration:configuration];
}

static inline void RRReaderHideSharedBarBackground(UIBarButtonItem *item)
{
    if (@available(iOS 26.0, *)) item.hidesSharedBackground = YES;
}

static inline UIBarButtonItem *RRReaderRoundBarItem(NSString *symbol, NSString *label, id target, SEL action)
{
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 44, 44)];
    [container.widthAnchor constraintEqualToConstant:44].active = YES;
    [container.heightAnchor constraintEqualToConstant:44].active = YES;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.frame = container.bounds;
    button.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    button.accessibilityLabel = label;
    UIButtonConfiguration *configuration = UIButtonConfiguration.plainButtonConfiguration;
    configuration.image = RRReaderSymbol(symbol, 14);
    configuration.baseForegroundColor = RRReaderTextColor();
    configuration.contentInsets = NSDirectionalEdgeInsetsZero;
    configuration.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    UIBackgroundConfiguration *background = UIBackgroundConfiguration.clearConfiguration;
    background.backgroundColor = RRReaderSurfaceColor();
    background.backgroundInsets = NSDirectionalEdgeInsetsMake(6, 6, 6, 6);
    background.cornerRadius = 16;
    configuration.background = background;
    button.configuration = configuration;
    if (action) [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    [container addSubview:button];
    UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithCustomView:container];
    RRReaderHideSharedBarBackground(item);
    return item;
}

static inline UIButton *RRReaderButtonForBarItem(UIBarButtonItem *item)
{
    UIView *view = item.customView.subviews.firstObject;
    return [view isKindOfClass:UIButton.class] ? (UIButton *)view : nil;
}

static inline UIBarButtonItem *RRReaderBarItemForView(UIView *view)
{
    UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithCustomView:view];
    RRReaderHideSharedBarBackground(item);
    return item;
}

static inline UIButton *RRReaderToolbarButton(NSString *symbol, NSString *label, CGFloat size, CGFloat width, id target, SEL action)
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.frame = CGRectMake(0, 0, width, 44);
    [button.widthAnchor constraintEqualToConstant:width].active = YES;
    [button.heightAnchor constraintEqualToConstant:44].active = YES;
    button.accessibilityLabel = label;
    if (action) button.accessibilityIdentifier = [@"reader-action-" stringByAppendingString:NSStringFromSelector(action)];
    UIButtonConfiguration *configuration = UIButtonConfiguration.plainButtonConfiguration;
    configuration.image = RRReaderSymbol(symbol, size);
    configuration.baseForegroundColor = RRReaderMutedColor();
    configuration.contentInsets = NSDirectionalEdgeInsetsZero;
    button.configuration = configuration;
    if (action) [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

static inline UIBarButtonItem *RRReaderPlainBarItem(NSString *symbol, NSString *label, id target, SEL action)
{
    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 44, 44)];
    [container.widthAnchor constraintEqualToConstant:44].active = YES;
    [container.heightAnchor constraintEqualToConstant:44].active = YES;
    UIButton *button = RRReaderToolbarButton(symbol, label, 14, 44, target, action);
    [container addSubview:button];
    return RRReaderBarItemForView(container);
}

typedef NS_ENUM(NSInteger, RRArticleFilter) {
    RRArticleFilterNone = -1,
    RRArticleFilterStarred,
    RRArticleFilterUnread,
    RRArticleFilterAll,
};

static inline BOOL RRReaderShowsFilterCount(RRArticleFilter filter)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    switch (filter) {
        case RRArticleFilterStarred: return ![defaults boolForKey:@"RRReaderHideStarredCount"];
        case RRArticleFilterUnread: return ![defaults boolForKey:@"RRReaderHideUnreadCount"];
        case RRArticleFilterAll: return ![defaults boolForKey:@"RRReaderHideAllCount"];
        default: return YES;
    }
}

static inline NSString *RRReaderAppearanceDidChangeName(void) { return @"RRReaderAppearancePreferencesDidChange"; }

static inline BOOL RRReaderAppearanceSwitchInverted(NSString *key)
{
    return ![key isEqualToString:RRReaderShowsArticleThumbnailsKey];
}

static inline BOOL RRReaderIsAppearanceSwitch(NSString *key)
{
    return [@[@"RRReaderCustomUISize", @"RRReaderHideStarredCount", @"RRReaderHideUnreadCount", @"RRReaderHideAllCount",
              @"RRReaderHidesFeedIcons", @"kHideArticleDetial", RRReaderShowsArticleThumbnailsKey, @"RRReaderKeepsReadContrast"] containsObject:key ?: @""];
}

static inline BOOL RRReaderAppearanceSwitchEnabled(NSString *key)
{
    return [NSUserDefaults.standardUserDefaults boolForKey:key] != RRReaderAppearanceSwitchInverted(key);
}

static inline UIBarButtonItem *RRReaderArticleFilterItem(RRArticleFilter selected, id target, SEL action)
{
    NSArray<NSString *> *symbols = @[@"star", @"circle.fill", @"line.3.horizontal"];
    NSArray<NSString *> *titles = @[NSLocalizedString(@"reader.filter.starred", nil), NSLocalizedString(@"reader.unread", nil), NSLocalizedString(@"reader.all", nil)];
    CGFloat selectedWidth = selected == RRArticleFilterNone ? 44 :
        MAX(74, ceil([titles[selected] sizeWithAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightMedium]}].width) + 32);
    CGFloat width = 88 + selectedWidth;
    UIStackView *group = [[UIStackView alloc] initWithFrame:CGRectMake(0, 0, width, 44)];
    group.alignment = UIStackViewAlignmentCenter;
    for (NSInteger index = 0; index < titles.count; index++) {
        BOOL active = index == selected;
        UIButton *button = RRReaderToolbarButton(symbols[index], titles[index], index == RRArticleFilterUnread ? 9 : 13, active ? selectedWidth : 44, target, action);
        button.tag = index;
        button.accessibilityIdentifier = [NSString stringWithFormat:@"reader-filter-%ld", (long)index];
        if (active) {
            UIButtonConfiguration *configuration = button.configuration;
            configuration.attributedTitle = [[NSAttributedString alloc] initWithString:titles[index] attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightMedium]}];
            configuration.imagePadding = 5;
            button.configuration = configuration;
            button.accessibilityTraits |= UIAccessibilityTraitSelected;
            UIView *holder = [[UIView alloc] initWithFrame:button.bounds];
            UIView *background = [[UIView alloc] initWithFrame:CGRectInset(holder.bounds, 2, 9)];
            background.backgroundColor = RRReaderSurfaceColor();
            background.layer.cornerRadius = 13;
            background.userInteractionEnabled = NO;
            [holder addSubview:background];
            [holder addSubview:button];
            [holder.widthAnchor constraintEqualToConstant:selectedWidth].active = YES;
            [holder.heightAnchor constraintEqualToConstant:44].active = YES;
            [group addArrangedSubview:holder];
        } else {
            [group addArrangedSubview:button];
        }
    }
    [group.heightAnchor constraintEqualToConstant:44].active = YES;
    [group.widthAnchor constraintEqualToConstant:width].active = YES;
    return RRReaderBarItemForView(group);
}

// New numeric preference takes precedence; old three-way selections retain their exact scale.
static inline NSInteger RRReaderUIScalePercent(NSUserDefaults *defaults)
{
    id value = [defaults objectForKey:@"RRReaderUIScalePercent"];
    if ([value isKindOfClass:NSNumber.class] && [value integerValue] >= 90 && [value integerValue] <= 115)
        return [value integerValue];
    NSString *legacy = [defaults stringForKey:@"RRReaderUISize"];
    return [legacy isEqualToString:@"reader.appearance.size.small"] ? 90 :
        ([legacy isEqualToString:@"reader.appearance.size.large"] ? 115 : 100);
}

static inline UIFont *RRReaderFontAtScale(UIFontTextStyle style, CGFloat size, CGFloat weight, BOOL custom, CGFloat multiplier)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    UIFont *font = [UIFont systemFontOfSize:size * (custom ? multiplier : 1.0) weight:weight];
    NSString *fontChoice = [defaults stringForKey:@"RRReaderUIFont"];
    UIFontDescriptorSystemDesign design = [fontChoice isEqualToString:@"reader.appearance.font.serif"] ? UIFontDescriptorSystemDesignSerif :
        ([fontChoice isEqualToString:@"reader.appearance.font.rounded"] ? UIFontDescriptorSystemDesignRounded : UIFontDescriptorSystemDesignDefault);
    if (![design isEqualToString:UIFontDescriptorSystemDesignDefault]) {
        UIFontDescriptor *descriptor = [font.fontDescriptor fontDescriptorWithDesign:design];
        if (descriptor) font = [UIFont fontWithDescriptor:descriptor size:font.pointSize];
    }
    // Even a custom size respects accessibility text categories.
    if (custom && !UIContentSizeCategoryIsAccessibilityCategory(UIApplication.sharedApplication.preferredContentSizeCategory)) return font;
    return [[UIFontMetrics metricsForTextStyle:style] scaledFontForFont:font];
}

static inline UIFont *RRReaderFont(UIFontTextStyle style, CGFloat size, CGFloat weight)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    return RRReaderFontAtScale(style, size, weight, [defaults boolForKey:@"RRReaderCustomUISize"], RRReaderUIScalePercent(defaults) / 100.0);
}
