//
//  RRSettingView.m
//  rework-reader
//
//  Created by 张超 on 2019/1/28.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRSettingView.h"
#import "../../../Functions/Custom/RRReaderTheme.h"
#import "../../../Functions/Custom/RRReaderPresentation.h"
#import "RRSettingCell.h"
#import "RRSwitchCell.h"
#import "RRSettingPresenter.h"
#import "RRSettingPresenter+Swith.h"
#import "RRTitleCell.h"
#import "RRModelItem.h"

@import Classy;

@interface MVPTableViewOutput (RRSettingsDataSource)
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath;
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath;
@end

@interface RRSettingsTableOutput : MVPTableViewOutput
@end

@implementation RRSettingsTableOutput

static const CGFloat RRSettingsGroupInset = 16.0;

static void RRStyleSettingsLabel(UILabel *label, UIFontTextStyle style, CGFloat size, UIFontWeight weight, UIColor *color)
{
    label.cas_styleClass = nil;
    label.font = RRReaderFont(style, size, weight);
    label.textColor = color;
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath
{
    RRSetting *setting = [self.inputer mvp_modelAtIndexPath:indexPath];
    if ([setting.action isEqualToString:@"adjustInterfaceSize"]) return UITableViewAutomaticDimension;
    if ([MVPTableViewOutput instancesRespondToSelector:_cmd]) return [super tableView:tableView heightForRowAtIndexPath:indexPath];
    return tableView.rowHeight;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    RRSettingPresenter *presenter = (RRSettingPresenter *)self.presenter;
    RRSetting *setting = [self.inputer mvp_modelAtIndexPath:indexPath];
    BOOL sizeSlider = [setting.action isEqualToString:@"adjustInterfaceSize"];
    UITableViewCell *cell;
    if (sizeSlider) {
        // This is a UI-only row; it has no legacy MVP selection or model binding.
        cell = [[MVPContentCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.isAccessibilityElement = NO;
        cell.contentView.isAccessibilityElement = NO;
        UILabel *title = [UILabel new];
        RRStyleSettingsLabel(title, UIFontTextStyleBody, 16, UIFontWeightRegular, RRReaderTextColor());
        title.text = setting.title;
        title.isAccessibilityElement = NO;
        UILabel *preview = [UILabel new];
        RRStyleSettingsLabel(preview, UIFontTextStyleBody, 16, UIFontWeightRegular, RRReaderMutedColor());
        preview.text = NSLocalizedString(@"reader.appearance.size.preview", nil);
        UILabel *amount = RRReaderSliderValueLabel();
        __weak UILabel *weakAmount = amount;
        __weak UILabel *weakPreview = preview;
        __weak RRSettingPresenter *weakPresenter = presenter;
        NSInteger scale = RRReaderUIScalePercent(NSUserDefaults.standardUserDefaults);
        preview.font = RRReaderFontAtScale(UIFontTextStyleBody, 16, UIFontWeightRegular, YES, scale / 100.0);
        UISlider *slider = RRReaderMakeSlider(setting.title, 90, 115, scale, 1, @"%.0f%%", ^(float value) {
            weakPreview.font = RRReaderFontAtScale(UIFontTextStyleBody, 16, UIFontWeightRegular, YES, value / 100.0);
            weakAmount.text = [NSString stringWithFormat:@"%.0f%%", (double)value];
        }, ^(float value) {
            // Do not reload the active slider inside its tracking callback.
            dispatch_async(dispatch_get_main_queue(), ^{ [weakPresenter commitInterfaceScale:value]; });
        });
        slider.accessibilityIdentifier = @"reader-ui-size-slider";
        amount.text = slider.accessibilityValue;
        UIStackView *adjustment = [[UIStackView alloc] initWithArrangedSubviews:@[title, slider, amount]];
        adjustment.alignment = UIStackViewAlignmentCenter;
        adjustment.spacing = 8;
        [adjustment.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
        UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[adjustment, preview]];
        content.axis = UILayoutConstraintAxisVertical;
        content.spacing = 6;
        content.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:content];
        [NSLayoutConstraint activateConstraints:@[
            [content.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:32],
            [content.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-32],
            [content.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:10],
            [content.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-10],
        ]];
    } else {
        cell = [super tableView:tableView cellForRowAtIndexPath:indexPath];
    }
    cell.backgroundColor = UIColor.clearColor;
    cell.contentView.backgroundColor = UIColor.clearColor;
    cell.backgroundView = [UIView new];
    cell.backgroundView.backgroundColor = RRSettingsPageColor();
    BOOL grouped = presenter.settingsUsesGroupedRows;
    BOOL title = setting.type.integerValue == RRSettingTypeTitle;
    if (grouped && !title) {
        NSInteger rows = [tableView numberOfRowsInSection:indexPath.section];
        RRSetting *previous = indexPath.row > 0 ? [self.inputer mvp_modelAtIndexPath:[NSIndexPath indexPathForRow:indexPath.row - 1 inSection:indexPath.section]] : nil;
        RRSetting *next = indexPath.row + 1 < rows ? [self.inputer mvp_modelAtIndexPath:[NSIndexPath indexPathForRow:indexPath.row + 1 inSection:indexPath.section]] : nil;
        BOOL first = !previous || previous.type.integerValue == RRSettingTypeTitle;
        BOOL last = !next || next.type.integerValue == RRSettingTypeTitle;
        cell.backgroundConfiguration = nil;
        cell.backgroundView = RRSettingsGroupBackground(first, last, RRSettingsGroupInset);
        cell.selectedBackgroundView = RRSettingsGroupBackground(first, last, RRSettingsGroupInset);
        cell.accessibilityIdentifier = [NSString stringWithFormat:@"pageswell.settings.grouped.%ld", (long)indexPath.row];
    } else cell.accessibilityIdentifier = nil;
    if ([cell isKindOfClass:RRTitleCell.class]) {
        if (grouped) {
            cell.contentView.cas_styleClass = nil;
            cell.contentView.backgroundColor = UIColor.clearColor;
        }
        RRStyleSettingsLabel(((RRTitleCell *)cell).titleLabel, UIFontTextStyleFootnote, 13, UIFontWeightSemibold, RRReaderMutedColor());
    } else if ([cell isKindOfClass:RRSwitchCell.class]) {
        RRSwitchCell *row = (RRSwitchCell *)cell;
        RRStyleSettingsLabel(row.titleLabel, UIFontTextStyleBody, 16, UIFontWeightRegular, RRReaderTextColor());
        RRStyleSettingsLabel(row.subLabel, UIFontTextStyleFootnote, 13, UIFontWeightRegular, RRReaderMutedColor());
        row.opener.accessibilityIdentifier = [setting.switchkey isKindOfClass:NSString.class] ? setting.switchkey : nil;
        row.opener.accessibilityLabel = row.titleLabel.text;
        row.opener.accessibilityHint = row.subLabel.text;
        if (RRReaderIsAppearanceSwitch(setting.switchkey)) [row.opener setOn:RRReaderAppearanceSwitchEnabled(setting.switchkey) animated:NO];
        [row configureGroupedInset:grouped ? RRSettingsGroupInset : 0 compact:grouped && !row.subLabel.text.length];
    } else if ([cell isKindOfClass:RRSettingCell.class]) {
        RRSettingCell *row = (RRSettingCell *)cell;
        RRStyleSettingsLabel(row.titleLabel, UIFontTextStyleBody, 16, UIFontWeightRegular, RRReaderTextColor());
        RRStyleSettingsLabel(row.subLabel, UIFontTextStyleFootnote, 13, UIFontWeightRegular, RRReaderMutedColor());
        if (!row.selectedBackgroundView) row.selectedBackgroundView = [UIView new];
        if (!grouped) row.selectedBackgroundView.backgroundColor = UIColor.clearColor;
        UIMenu *menu = [presenter choiceMenuForSetting:setting];
        if (menu) [row configureChoiceMenu:menu value:[presenter choiceValueForSetting:setting]];
        if (grouped) [row configureGroupedRowWithInset:RRSettingsGroupInset];
        if (presenter.settingsIndex) {
            NSDictionary<NSString *, NSString *> *icons = @{
                @"openConfiguredAccount:": @"person.crop.circle", @"addSettingsAccount": @"person.badge.plus",
                @"UISetting": @"circle.lefthalf.filled",
                @"FuncSetting": @"text.alignleft",
                @"AboutSetting": @"info.circle",
            };
            NSString *key = setting.type.integerValue == RRSettingTypeSubSetting ? setting.value : setting.action;
            [row configureIndexIcon:(key ? icons[key] : nil) ?: @"info.circle"];
            BOOL account = [key isEqualToString:@"openConfiguredAccount:"];
            if (account || [key isEqualToString:@"addSettingsAccount"]) {
                RRSetting *previous = indexPath.row > 0 ? [self.inputer mvp_modelAtIndexPath:[NSIndexPath indexPathForRow:indexPath.row - 1 inSection:indexPath.section]] : nil;
                [row configureIndexSubtitle:account ? setting.value : nil topSpacing:![previous.action isEqualToString:@"openConfiguredAccount:"]];
            }
        }
    }
    return cell;
}

@end

@interface RRSettingView ()
@end

@implementation RRSettingView

- (Class)mvp_outputerClass
{
    return RRSettingsTableOutput.class;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    UINavigationBarAppearance *appearance = RRSettingsBarAppearance();
    self.navigationItem.standardAppearance = appearance;
    self.navigationItem.scrollEdgeAppearance = appearance;
    self.navigationItem.compactAppearance = appearance;
    self.navigationItem.compactScrollEdgeAppearance = appearance;
    self.view.backgroundColor = RRSettingsPageColor();
    MVPTableViewOutput *output = self.outputer;
    output.tableview.backgroundColor = RRSettingsPageColor();
    output.tableview.backgroundView = [UIView new];
    output.tableview.backgroundView.backgroundColor = RRSettingsPageColor();
    output.tableview.separatorStyle = UITableViewCellSeparatorStyleNone;
    if (((RRSettingPresenter *)self.presenter).settingsUsesGroupedRows) {
        UIEdgeInsets insets = output.tableview.contentInset;
        insets.top += 12;
        insets.bottom += 12;
        output.tableview.contentInset = insets;
    }
    [self registerForTraitChanges:@[UITraitUserInterfaceStyle.class] withAction:@selector(mvp_reloadData)];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(pwSettingsDidActivate:) name:UISceneDidActivateNotification object:nil];
}

- (Class)mvp_presenterClass
{
    return NSClassFromString(@"RRSettingPresenter");
}

- (void)mvp_initFromModel:(MVPInitModel *)model
{
  
}


- (void)mvp_configMiddleware
{
    [super mvp_configMiddleware];
    
    [self.presenter mvp_bindBlock:^(__kindof UIViewController* view, id value) {
        view.title = value;
    } keypath:@"title"];
    
//    MVPTableViewOutput* outputer = self.outputer;
    [self.outputer setRegistBlock:^(MVPTableViewOutput* output) {
        [output registNibCell:@"RRSettingCell" withIdentifier:@"settingBaseCell"];
        [output registNibCell:@"RRIconSettingCell" withIdentifier:@"iconCell"];
        [output registNibCell:@"RRSwitchCell" withIdentifier:@"switchCell"];
        [output registNibCell:@"RRTitleCell" withIdentifier:@"titleCell"];
    }];
    
//    [outputer mvp_registerNib:[UINib nibWithNibName:@"RRSettingCell" bundle:[NSBundle mainBundle]] forCellReuseIdentifier:@"settingBaseCell"];
//    [outputer mvp_registerNib:[UINib nibWithNibName:@"RRTitleCell" bundle:[NSBundle mainBundle]] forCellReuseIdentifier:@"titleCell"];
//    [outputer mvp_registerNib:[UINib nibWithNibName:@"RRSwitchCell" bundle:[NSBundle mainBundle]] forCellReuseIdentifier:@"switchCell"];
}

- (void)pwSettingsDidActivate:(NSNotification *)notification
{
    if (self.viewIfLoaded.window && self.navigationController.topViewController == self) {
        [(RRSettingPresenter *)self.presenter pwRefreshNotificationSettings];
    }
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [(RRSettingPresenter *)self.presenter reloadSettingsAccounts];
    [(RRSettingPresenter *)self.presenter refreshAppearanceRows];
    if (((RRSettingPresenter *)self.presenter).settingsUsesGroupedRows || ((RRSettingPresenter *)self.presenter).settingsIndex) [self mvp_reloadData];
    UINavigationBarAppearance *appearance = RRSettingsBarAppearance();
    self.navigationItem.standardAppearance = appearance;
    self.navigationItem.scrollEdgeAppearance = appearance;
    self.navigationItem.compactAppearance = appearance;
    self.navigationItem.compactScrollEdgeAppearance = appearance;
    [(RRSettingPresenter *)self.presenter pwRefreshNotificationSettings];
    [self.navigationController setToolbarHidden:YES animated:animated];
    UINavigationController *navigation = self.navigationController;
    BOOL first = navigation.viewControllers.firstObject == self;
    BOOL modalRoot = first && navigation.presentingViewController;
    if (modalRoot || !first) {
        self.navigationItem.leftBarButtonItem = RRReaderPlainBarItem(modalRoot ? @"xmark" : @"chevron.backward",
            modalRoot ? NSLocalizedString(@"reader.close-settings", nil) : NSLocalizedString(@"reader.back", nil), self, @selector(leaveSettings));
    }
    if (modalRoot) [self showSettingsTitle];
}

- (void)showSettingsStatus:(NSString *)message
{
    if (!self.view.window || self.navigationController.topViewController != self) return;
    RRReaderShowFeedback(self, message);
}

- (void)showSettingsTitle
{
    self.navigationItem.title = @"";
    UITableView *table = [(MVPTableViewOutput *)self.outputer tableview];
    if (table.tableHeaderView) {
        UILabel *label = (UILabel *)table.tableHeaderView.subviews.firstObject;
        if ([label isKindOfClass:UILabel.class]) {
            label.font = RRReaderFont(UIFontTextStyleLargeTitle, 30, UIFontWeightBold);
            CGRect frame = table.tableHeaderView.frame;
            frame.size.height = ceil(label.font.lineHeight) + 32;
            table.tableHeaderView.frame = frame;
            table.tableHeaderView = table.tableHeaderView;
        }
        return;
    }
    UILabel *title = [UILabel new];
    title.text = ((RRSettingPresenter *)self.presenter).title ?: NSLocalizedString(@"reader.settings", nil);
    title.font = RRReaderFont(UIFontTextStyleLargeTitle, 30, UIFontWeightBold);
    title.textColor = RRReaderTextColor();
    title.adjustsFontForContentSizeCategory = YES;
    title.accessibilityTraits |= UIAccessibilityTraitHeader;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CGRectGetWidth(table.bounds), ceil(title.font.lineHeight) + 32)];
    header.backgroundColor = RRSettingsPageColor();
    [header addSubview:title];
    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:56],
        [title.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20],
        [title.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
    ]];
    table.tableHeaderView = header;
}

- (void)leaveSettings
{
    if (self.navigationController.viewControllers.firstObject == self) [self dismissViewControllerAnimated:YES completion:nil];
    else [self.navigationController popViewControllerAnimated:YES];
}



/*
#pragma mark - Navigation

// In a storyboard-based application, you will often want to do a little preparation before navigation
- (void)prepareForSegue:(UIStoryboardSegue *)segue sender:(id)sender {
    // Get the new view controller using [segue destinationViewController].
    // Pass the selected object to the new view controller.
}
*/

- (void)dealloc
{
    ////NSLog(@"%s",__func__);
}

@end
