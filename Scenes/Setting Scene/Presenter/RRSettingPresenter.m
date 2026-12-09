//
//  RRSettingPresenter.m
//  rework-reader
//
//  Created by 张超 on 2019/1/28.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "../../../Functions/Custom/RRReaderPresentation.h"
#import "../../../Functions/Custom/RRReaderTheme.h"
#import "RRSettingPresenter.h"
#import "RRAboutLicenseProjects.h"
#import "RRSafariViewController.h"
#import <math.h>
#import "../../../Functions/Custom/RRInternalDiagnostics.h"
#if PW_INTERNAL_DIAGNOSTICS && !TARGET_OS_MACCATALYST
#import "../../../rework-reader/AppDelegate.h"
#endif
#import "RRModelItem.h"
#import "RPSettingInputer.h"
@import SafariServices;
@import ui_base;
@import UserNotifications;
#import "OPMLDocument.h"
@import Classy;
#import "RRDataBackuper.h"
//@import YYKit;
@import oc_string;
#import "RPDataManager.h"
#import "RRCoreDataModel.h"
@import DateTools;
#import "RRSettingPresenter+Swith.h"
@import ReactiveObjC;
#import "RRReadMode.h"
#import "../../Account Scene/RRAccountConfigurationViewController.h"
#import "../../Account Scene/RRAddAccountViewController.h"
#import "../../Account Scene/RRAccountsViewController.h"
#import "../../../Functions/CoreData/RRAccountStore.h"
#import "../View/RRSettingView.h"
@import RegexKitLite;
@import WebKit;

@interface RRSettingsAccountRow : RRSetting
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *account;
@end

@implementation RRSettingsAccountRow
@end

@interface RRSettingsLicenseRow : RRSetting
@property (nonatomic, copy) NSString *projectURL;
@end

@implementation RRSettingsLicenseRow
@end

@interface RRSettingPresenter () <UIDocumentPickerDelegate,MVPPresenterProtocol_private>
{
    
}
@property (nonatomic, strong) RRModelItem* item;
@property (nonatomic, strong) RPSettingInputer* inputer;

@property (nonatomic, strong) NSString* settingFileName;
@property (nonatomic, strong) RRDataBackuper* backuper;

@property (nonatomic, assign) BOOL exporting;
@property (nonatomic, assign) NSUInteger builtInRowCount;
- (void)createiCloudDatabaseSnapshot;
@end

@implementation RRSettingPresenter

static NSString *RRSettingLocalizedText(NSString *value)
{
    return [value hasPrefix:@"reader."] ? NSLocalizedString(value, nil) : value;
}

static NSDictionary<NSString *, NSString *> *RRSettingsColorChoices(RRReadMode mode)
{
    return @{@"reader.settings.color.system": @"#007AFF", @"reader.settings.color.purple": @"#BD10E0", @"reader.settings.color.black": mode == RRReadModeDark ? @"#CFD7DB" : @"#303E58",
             @"reader.settings.color.orange": @"#F5A623", @"reader.settings.color.teal": @"#50E3C2", @"reader.settings.color.mars-green": @"#1aaba8"};
}

static NSDictionary<NSString *, NSString *> *RRSettingsIconChoices(void)
{
    return @{@"reader.settings.icon.default": @"", @"reader.settings.icon.green-on-black": @"icon1", @"reader.settings.icon.black-on-white": @"icon2", @"reader.settings.icon.gradient-on-white": @"icon3"};
}

- (RRReadMode)currentAppearanceMode
{
    UIUserInterfaceStyle appearance = [(UIViewController *)self.view traitCollection].userInterfaceStyle;
    if (appearance == UIUserInterfaceStyleDark) return RRReadModeDark;
    if (appearance == UIUserInterfaceStyleLight) return RRReadModeLight;
    return [NSUserDefaults.standardUserDefaults integerForKey:@"kRRReadMode"];
}

- (RPSettingInputer *)inputer
{
    if (!_inputer) {
        _inputer = [[RPSettingInputer alloc] init];
    }
    return _inputer;
}

- (BOOL)settingsIndex
{
    return [self.settingFileName isEqualToString:@"ModelTypeSetting"];
}

- (BOOL)settingsUsesGroupedRows
{
    return [self.settingFileName isEqualToString:@"UISetting"] || [self.settingFileName isEqualToString:@"AboutSetting"] || [self.settingFileName isEqualToString:@"FuncSetting"] || [self.settingFileName isEqualToString:@"LicenseProjects"];
}

- (RRModelItem *)item
{
    if (!_item) {
        NSError *error;
        NSError *error2;
        NSURL* url = [[NSBundle mainBundle] URLForResource:self.settingFileName withExtension:@"json"];
        NSString* json = [[NSString alloc] initWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&error];
        if (error) {
            //NSLog(@"%@",error);
        }
        _item = [RRModelItem fromJSON:json encoding:NSUTF8StringEncoding error:&error2];
        if (error2) {
            //NSLog(@"%@",error2);
        }
    }
    return _item;
}

- (void)mvp_initFromModel:(MVPInitModel *)model
{
    NSString* setting = [model.queryProperties valueForKey:@"setting"];
    if (setting) {
        self.settingFileName = setting;
    }
    else {
        self.settingFileName = @"ModelTypeSetting";
    }
    NSString* title = [model.queryProperties valueForKey:@"title"];
    if (title) {
        self.title = title.stringByRemovingPercentEncoding ?: title;
    }
    else {
        self.title = NSLocalizedString(@"reader.settings", nil);
    }
    if ([self.settingFileName isEqualToString:@"LicenseProjects"]) {
        RRSetting *full = [RRSetting new];
        full.title = NSLocalizedString(@"reader.settings.full-license-notices", nil);
        full.action = @"openFullLicenseNotices";
        full.type = @(RRSettingTypeOnlyTitle);
        for (NSArray<NSString *> *project in RRAboutLicenseProjects()) {
            RRSettingsLicenseRow *row = [RRSettingsLicenseRow new];
            row.title = project[0];
            row.projectURL = project[1];
            row.action = @"openLicenseProject:";
            row.type = @(RRSettingTypeOnlyTitle);
            [self.inputer mvp_addModel:row];
        }
        [self.inputer mvp_addModel:full];
        self.builtInRowCount = self.inputer.mvp_count;
        return;
    }
    __weak typeof(self) weakSelf = self;
    [[self.item setting] enumerateObjectsUsingBlock:^(RRSetting * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        if (obj.type.integerValue == RRSettingTypeTitle && ![self.settingFileName isEqualToString:@"FuncSetting"] && ![self.settingFileName isEqualToString:@"UISetting"]) return;
        if ([obj.type integerValue] == RRSettingTypeSwitch) {
//            if ([[obj switchkey] isEqualToString:@"kBackgroundFetchNoti"]) {
//                weakSelf.notiSetting = obj;
//            }
//            else if([[obj switchkey] isEqualToString:@"kBackgroundFetchNotiBadge"])
//            {
//                weakSelf.badgeSetting = obj;
//            }
//            else if([[obj switchkey] isEqualToString:@"kEnterUnread"])
//            {
//                weakSelf.enterUnreadSetting = obj;
//            }
            if (RRReaderIsAppearanceSwitch(obj.switchkey)) {
                obj.switchValue = @(RRReaderAppearanceSwitchEnabled(obj.switchkey));
            } else {
                [weakSelf setValue:obj forKey:obj.select];
                if ([obj switchkey]) obj.switchValue = @([[NSUserDefaults standardUserDefaults] boolForKey:obj.switchkey]);
            }
        }
        
        if ([[obj title] isEqualToString:@"reader.settings.version"]) {
            obj.value = [NSString localizedStringWithFormat:NSLocalizedString(@"reader.settings.build-version", nil),
                UIApplication.sharedApplication.version(), UIApplication.sharedApplication.buildVersion()];
        }
        obj.title = RRSettingLocalizedText(obj.title);
        obj.value = RRSettingLocalizedText(obj.value);
        if (![obj.action isEqualToString:@"adjustInterfaceSize"] || [NSUserDefaults.standardUserDefaults boolForKey:@"RRReaderCustomUISize"])
            [weakSelf.inputer mvp_addModel:obj];
    }];
#if PW_INTERNAL_DIAGNOSTICS
    if ([self.settingFileName isEqualToString:@"AboutSetting"]) {
        RRSetting *diagnostics = [RRSetting new];
        diagnostics.title = @"导出诊断信息 / Export Diagnostics";
        diagnostics.action = @"exportInternalDiagnostics";
        diagnostics.type = @(RRSettingTypeOnlyTitle);
        [self.inputer mvp_addModel:diagnostics];
#if !TARGET_OS_MACCATALYST
        AppDelegate *delegate = (AppDelegate *)UIApplication.sharedApplication.delegate;
        if ([delegate pw109MatrixAvailable]) {
            RRSetting *matrix = [RRSetting new];
            matrix.title = @"PW-109 后台准入测试 / Admission Matrix";
            matrix.action = @"runPW109Matrix";
            matrix.type = @(RRSettingTypeOnlyTitle);
            [self.inputer mvp_addModel:matrix];
        }
#endif
    }
#endif
    self.builtInRowCount = self.inputer.mvp_count;
}

- (void)reloadSettingsAccounts
{
    if (!self.settingsIndex) return;
    id<MVPOutputProtocol> output = self.inputer.outputer;
    self.inputer.outputer = nil;
    while (self.inputer.mvp_count > self.builtInRowCount) {
        NSIndexPath *last = [NSIndexPath indexPathForRow:self.inputer.mvp_count - 1 inSection:0];
        [self.inputer mvp_deleteModelAtIndexPath:last];
    }
    for (NSDictionary *account in [RRAccountStore visibleAccounts:nil]) {
        RRSettingsAccountRow *row = [RRSettingsAccountRow new];
        row.account = account;
        row.title = [RRAccountStore titleForAccount:account];
        row.value = [account[@"kind"] isEqualToString:@"local"] ? NSLocalizedString(@"reader.stored-on-this-device", nil) : account[@"name"];
        row.action = @"openConfiguredAccount:";
        row.type = @(RRSettingTypeOnlyTitle);
        [self.inputer mvp_addModel:row];
    }
    RRSetting *add = [RRSetting new];
    add.title = NSLocalizedString(@"reader.add-account", nil);
    add.action = @"addSettingsAccount";
    add.type = @(RRSettingTypeOnlyTitle);
    [self.inputer mvp_addModel:add];
    self.inputer.outputer = output;
    [self.view mvp_reloadData];
}

- (void)openConfiguredAccount:(NSIndexPath *)path
{
    RRSettingsAccountRow *row = [self.inputer mvp_modelAtIndexPath:path];
    if (![row isKindOfClass:RRSettingsAccountRow.class]) return;
    [self.view mvp_pushViewController:[[RRAccountConfigurationViewController alloc] initWithAccount:row.account]];
}

- (void)addSettingsAccount
{
    UIViewController *view = (UIViewController *)self.view;
    __weak typeof(self) weakSelf = self;
    __weak UIViewController *weakView = view;
    RRAddAccountViewController *picker = [[RRAddAccountViewController alloc] initWithAccountSelected:^(NSString *accountID) {
        [weakView.presentedViewController dismissViewControllerAnimated:YES completion:^{
            [weakSelf reloadSettingsAccounts];
        }];
    }];
    RRPresentAccountSheet(view, picker);
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        
       
    }
    return self;
}


- (id)mvp_inputerWithOutput:(id<MVPOutputProtocol>)output
{
    return self.inputer;
}

- (void)mvp_action_selectItemAtIndexPath:(NSIndexPath *)path
{
    RRSetting* s = [self.inputer mvp_modelAtIndexPath:path];
    if ([s.select isKindOfClass:NSArray.class] || [s.action isEqualToString:@"adjustInterfaceSize"]) return;
    if (s.action) {
        if ([s.type integerValue] != RRSettingTypeSubSetting) {
            if ([s.action hasSuffix:@":"]) {
                [self mvp_runAction:s.action value:path];
            }
            else {
                [self mvp_runAction:s.action];
            }
        }
        else {
            [self mvp_runAction:s.action value:s];
        }
    }
}

- (NSString *)choiceIdentifierForSetting:(RRSetting *)setting
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([setting.action isEqualToString:@"selectInterfaceFont:"]) {
        NSString *choice = [defaults stringForKey:@"RRReaderUIFont"];
        return [setting.select containsObject:choice ?: @""] ? choice : @"reader.appearance.font.system";
    }
    if ([setting.action isEqualToString:@"openIconSet:"]) {
        NSString *name = UIApplication.sharedApplication.alternateIconName ?: @"";
        return [[RRSettingsIconChoices() allKeysForObject:name] firstObject] ?: name;
    }
    if ([setting.action isEqualToString:@"selectMainColor:"]) {
        RRReadMode mode = [self currentAppearanceMode];
        NSString *key = mode == RRReadModeDark ? @"mainTintColorDark" : @"mainTintColor";
        NSDictionary *colors = RRSettingsColorChoices(mode);
        NSString *hex = [defaults stringForKey:key] ?: colors[mode == RRReadModeDark ? @"reader.settings.color.orange" : @"reader.settings.color.purple"];
        for (NSString *title in setting.select) {
            NSString *candidate = colors[title];
            if (candidate.length && [candidate caseInsensitiveCompare:hex] == NSOrderedSame) return title;
        }
        return @"reader.settings.color.custom";
    }
    return setting.value ?: @"";
}

- (NSString *)choiceValueForSetting:(RRSetting *)setting
{
    return RRSettingLocalizedText([self choiceIdentifierForSetting:setting]);
}

- (UIMenu *)choiceMenuForSetting:(RRSetting *)setting
{
    if (![setting.select isKindOfClass:NSArray.class] || !setting.action.length) return nil;
    NSString *current = [self choiceIdentifierForSetting:setting];
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (NSString *title in setting.select) {
        UIAction *action = [UIAction actionWithTitle:RRSettingLocalizedText(title) image:nil identifier:nil handler:^(__kindof UIAction *selected) {
            [weakSelf mvp_runAction:setting.action value:title];
        }];
        if ([title isEqualToString:current]) action.state = UIMenuElementStateOn;
        [actions addObject:action];
    }
    return [UIMenu menuWithTitle:@"" children:actions];
}

- (void)refreshAppearanceRows
{
    if (![self.settingFileName isEqualToString:@"UISetting"]) return;
    BOOL custom = [NSUserDefaults.standardUserDefaults boolForKey:@"RRReaderCustomUISize"];
    NSUInteger expected = 0;
    for (RRSetting *row in self.item.setting) {
        if (RRReaderIsAppearanceSwitch(row.switchkey)) row.switchValue = @(RRReaderAppearanceSwitchEnabled(row.switchkey));
        if (custom || ![row.action isEqualToString:@"adjustInterfaceSize"]) expected++;
    }
    if (self.inputer.mvp_count != expected) {
        id<MVPOutputProtocol> output = self.inputer.outputer;
        self.inputer.outputer = nil;
        while (self.inputer.mvp_count) {
            [self.inputer mvp_deleteModelAtIndexPath:[NSIndexPath indexPathForRow:self.inputer.mvp_count - 1 inSection:0]];
        }
        for (RRSetting *row in self.item.setting) {
            if (custom || ![row.action isEqualToString:@"adjustInterfaceSize"]) [self.inputer mvp_addModel:row];
        }
        self.inputer.outputer = output;
    }
}

- (void)appearancePreferenceChanged
{
    [self refreshAppearanceRows];
    [NSNotificationCenter.defaultCenter postNotificationName:RRReaderAppearanceDidChangeName() object:nil];
    [self.view mvp_reloadData];
}

- (void)changeAppearanceSwitch:(UISwitch *)sender
{
    if (![sender isKindOfClass:UISwitch.class] || !RRReaderIsAppearanceSwitch(sender.accessibilityIdentifier)) return;
    NSString *key = sender.accessibilityIdentifier;
    [NSUserDefaults.standardUserDefaults setBool:(sender.on != RRReaderAppearanceSwitchInverted(key)) forKey:key];
    [self appearancePreferenceChanged];
}

- (void)selectInterfaceFont:(NSString *)choice
{
    if (![@[@"reader.appearance.font.system", @"reader.appearance.font.serif", @"reader.appearance.font.rounded"] containsObject:choice ?: @""]) return;
    [NSUserDefaults.standardUserDefaults setObject:choice forKey:@"RRReaderUIFont"];
    [self appearancePreferenceChanged];
}

- (void)commitInterfaceScale:(float)percent
{
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"RRReaderCustomUISize"]) return;
    NSInteger scale = MAX(90, MIN(115, (NSInteger)lroundf(percent)));
    [NSUserDefaults.standardUserDefaults setInteger:scale forKey:@"RRReaderUIScalePercent"];
    [self appearancePreferenceChanged];
}


- (void)clearCache
{
    NSSet *types = [NSSet setWithArray:@[WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeDiskCache]];
    __weak typeof(self) weakSelf = self;
    [WKWebsiteDataStore.defaultDataStore removeDataOfTypes:types modifiedSince:NSDate.distantPast completionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            [(RRSettingView *)weakSelf.view showSettingsStatus:NSLocalizedString(@"reader.web-cache-cleared", nil)];
        });
    }];
}

- (void)selectMainColor:(NSString*)select
{
    RRReadMode mode = [self currentAppearanceMode];
    __block NSString* color = nil;
    __block NSString* colorDark = nil;
    if([select isEqualToString:@"reader.settings.color.custom"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __weak typeof(self) weakself = self;
                       UI_Alert()
                       .titled(NSLocalizedString(@"reader.enter-a-custom-hex-color", nil))
                       .recommend(NSLocalizedString(@"reader.ok-2", nil), ^(UIAlertAction * _Nonnull action, UIAlertController * _Nonnull alert) {
                           UITextField* t = alert.textFields[0];
            //               NSLog(@"%@",t.text);
                           NSString * hex = t.text;
                           if (![hex matchesRegex:@"^#?([0-9A-Fa-f]){6}$" options:NSRegularExpressionCaseInsensitive|NSRegularExpressionAnchorsMatchLines]) {
                               dispatch_async(dispatch_get_main_queue(), ^{
                                  RRReaderShowFeedback((UIViewController *)weakself.view, NSLocalizedString(@"reader.enter-a-valid-six-digit-hex-color", nil));
                               });
                           } else {
                               if (hex.length == 6) {
                                   color = colorDark = [@"#" stringByAppendingString:hex];
                               } else {
                                   color = colorDark = hex;
                               }
                           }
                          if (color && mode == RRReadModeLight) {
                              [weakself setColor:color forMode:mode];
                          }
                          if (colorDark  && mode == RRReadModeDark) {
                              [weakself setColor:colorDark forMode:mode];
                          }
                       })
                       .cancel(NSLocalizedString(@"reader.cancel", nil), ^(UIAlertAction * _Nonnull action) {
                           
                       })
                       .input(NSLocalizedString(@"reader.hex-color", nil), ^(UITextField * _Nonnull field) {
                           field.keyboardType = UIKeyboardTypeAlphabet;
                       })
                       .show((id)self.view);
        });
    } else {
      color = RRSettingsColorChoices(RRReadModeLight)[select];
      colorDark = RRSettingsColorChoices(RRReadModeDark)[select];
    }
   
    if (color && mode == RRReadModeLight) {
        [self setColor:color forMode:mode];
    }
    if (colorDark  && mode == RRReadModeDark) {
        [self setColor:colorDark forMode:mode];
    }
}

- (void)setColor:(NSString*)color forMode:(RRReadMode)mode {
    if (color && mode == RRReadModeLight) {
        [[NSUserDefaults standardUserDefaults] setObject:color forKey:@"mainTintColor"];
        [[NSUserDefaults standardUserDefaults] synchronize];
    }
    if (color  && mode == RRReadModeDark) {
        [[NSUserDefaults standardUserDefaults] setObject:color forKey:@"mainTintColorDark"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:@"RRCasNeedReload" object:nil userInfo:nil];
    [self.view mvp_reloadData];
}


#if PW_INTERNAL_DIAGNOSTICS
#if !TARGET_OS_MACCATALYST
- (void)runPW109Matrix
{
    AppDelegate *delegate = (AppDelegate *)UIApplication.sharedApplication.delegate;
    UIViewController *controller = (UIViewController *)self.view;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"PW-109"
        message:@"正在测试 T1–T6，请保持 App 在前台。" preferredStyle:UIAlertControllerStyleAlert];
    [controller presentViewController:alert animated:YES completion:^{
        [delegate pw109RunMatrix:^(NSString *summary) {
            [alert dismissViewControllerAnimated:YES completion:^{
                UIAlertController *result = [UIAlertController alertControllerWithTitle:@"PW-109 结果" message:summary preferredStyle:UIAlertControllerStyleAlert];
                [result addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
                [controller presentViewController:result animated:YES completion:nil];
            }];
        }];
    }];
}
#endif
- (void)exportInternalDiagnostics
{
    NSError *error = nil;
    NSURL *file = PWDiagnosticsPrepareExport(&error);
    if (!file) {
        RRReaderShowFeedback((UIViewController *)self.view, NSLocalizedString(@"reader.couldnt-complete-the-action", nil));
        return;
    }
    UIViewController *controller = (UIViewController *)self.view;
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[file] applicationActivities:nil];
    UIPopoverPresentationController *popover = share.popoverPresentationController;
    if (popover) { popover.sourceView = controller.view; popover.sourceRect = CGRectMake(CGRectGetMidX(controller.view.bounds), CGRectGetMidY(controller.view.bounds), 1, 1); }
    [controller presentViewController:share animated:YES completion:nil];
    PWDiagnosticsRecord(@"diagnostics", @"export_requested", @{});
}
#endif

- (void)closeOpenSourceNotices
{
    UIViewController *controller = (UIViewController *)self.view;
    [controller.navigationController popViewControllerAnimated:YES];
}

- (void)showAboutText:(NSString *)text title:(NSString *)title identifier:(NSString *)identifier closeAction:(SEL)closeAction
{
    UIViewController *controller = (UIViewController *)self.view;
    if (!text.length || !controller.navigationController) {
        RRReaderShowFeedback(controller, NSLocalizedString(@"reader.couldnt-complete-the-action", nil));
        return;
    }
    UIViewController *credits = [UIViewController new];
    credits.title = title;
    UINavigationBarAppearance *appearance = RRSettingsBarAppearance();
    credits.navigationItem.standardAppearance = appearance;
    credits.navigationItem.scrollEdgeAppearance = appearance;
    credits.navigationItem.compactAppearance = appearance;
    credits.navigationItem.compactScrollEdgeAppearance = appearance;
    credits.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    credits.navigationItem.leftBarButtonItem = RRReaderPlainBarItem(@"chevron.backward", NSLocalizedString(@"reader.back", nil), self, closeAction);
    UITextView *textView = [UITextView new];
    textView.accessibilityIdentifier = identifier;
    textView.editable = NO;
    textView.selectable = YES;
    textView.dataDetectorTypes = UIDataDetectorTypeLink;
    textView.font = RRReaderFont(UIFontTextStyleBody, 17, UIFontWeightRegular);
    textView.adjustsFontForContentSizeCategory = YES;
    textView.backgroundColor = RRSettingsPageColor();
    textView.textColor = RRReaderTextColor();
    textView.textContainerInset = UIEdgeInsetsMake(16, 24, 24, 24);
    textView.textContainer.lineFragmentPadding = 0;
    textView.linkTextAttributes = @{NSForegroundColorAttributeName: RRReaderTextColor(),
                                    NSUnderlineStyleAttributeName: @(NSUnderlineStyleSingle)};
    if ([identifier isEqualToString:@"pageswell.privacy-policy"]) {
        NSMutableAttributedString *styled = [[NSMutableAttributedString alloc] initWithString:@""];
        NSMutableParagraphStyle *body = [NSMutableParagraphStyle new];
        body.lineSpacing = 4;
        body.paragraphSpacing = 20;
        NSMutableParagraphStyle *heading = [NSMutableParagraphStyle new];
        heading.paragraphSpacing = 8;
        for (NSString *rawSection in [text componentsSeparatedByString:@"\n\n"]) {
            NSString *section = rawSection;
            NSRange split = [section rangeOfString:@"\n"];
            if (split.location != NSNotFound) {
                NSString *title = [[section substringToIndex:split.location] stringByAppendingString:@"\n"];
                [styled appendAttributedString:[[NSAttributedString alloc] initWithString:title attributes:@{
                    NSFontAttributeName: RRReaderFont(UIFontTextStyleHeadline, 18, UIFontWeightSemibold),
                    NSForegroundColorAttributeName: RRReaderTextColor(), NSParagraphStyleAttributeName: heading}]];
                section = [section substringFromIndex:split.location + 1];
            }
            [styled appendAttributedString:[[NSAttributedString alloc] initWithString:[section stringByAppendingString:@"\n"] attributes:@{
                NSFontAttributeName: RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular),
                NSForegroundColorAttributeName: RRReaderTextColor(), NSParagraphStyleAttributeName: body}]];
        }
        textView.attributedText = styled;
    } else {
        textView.text = text;
    }
    credits.view.backgroundColor = RRSettingsPageColor();
    textView.translatesAutoresizingMaskIntoConstraints = NO;
    [credits.view addSubview:textView];
    UILayoutGuide *safe = credits.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [textView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [textView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [textView.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [textView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
    ]];
    textView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [controller.navigationController pushViewController:credits animated:YES];
}

- (void)openSourceNotices
{
    RRSetting *route = [RRSetting new];
    route.title = NSLocalizedString(@"reader.settings.open-source-notices", nil);
    route.value = @"LicenseProjects";
    [self openUISetting:route];
}

- (void)openLicenseProject:(NSIndexPath *)path
{
    RRSetting *setting = [self.inputer mvp_modelAtIndexPath:path];
    if (![setting isKindOfClass:RRSettingsLicenseRow.class]) return;
    NSURL *url = [NSURL URLWithString:((RRSettingsLicenseRow *)setting).projectURL];
    UIViewController *controller = (UIViewController *)self.view;
    if (![url.scheme.lowercaseString isEqualToString:@"https"] || !url.host.length || controller.presentedViewController) return;
    RRSafariViewController *browser = [[RRSafariViewController alloc] initWithURL:url];
    browser.dismissButtonStyle = SFSafariViewControllerDismissButtonStyleDone;
    [controller presentViewController:browser animated:YES completion:nil];
}

- (void)openFullLicenseNotices
{
    NSURL *url = [NSBundle.mainBundle URLForResource:@"PageswellThirdPartyNotices" withExtension:@"txt"];
    NSString *notices = url ? [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil] : nil;
    [self showAboutText:notices title:NSLocalizedString(@"reader.settings.full-license-notices", nil)
             identifier:@"pageswell.open-source-notices" closeAction:@selector(closeOpenSourceNotices)];
}

- (void)closePrivacyPolicy
{
    [self closeOpenSourceNotices];
}

- (void)openPrivacyPolicy
{
    [self showAboutText:NSLocalizedString(@"reader.privacy-policy.body", nil)
                  title:NSLocalizedString(@"reader.settings.privacy-policy", nil)
             identifier:@"pageswell.privacy-policy" closeAction:@selector(closePrivacyPolicy)];
}

- (void)openAbout
{
    id vc = [MVPRouter viewForURL:@"rr://web" withUserInfo:@{@"name":@"什么是RSS.md"}];
    [[self view] mvp_pushViewController:vc];
}

- (void)openWiki
{
    id vc = [MVPRouter viewForURL:@"rr://web" withUserInfo:@{@"name":@"Reader SP说明书.md"}];
    [[self view] mvp_pushViewController:vc];
}

- (void)openOPML
{
    UIDocumentPickerViewController* dvc = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"com.orzer.reader.opml",@"com.orzer.reader.opml2",@"com.orzer.reader.opml3",@"public.xml"] inMode:UIDocumentPickerModeImport];
    [[self view] mvp_presentViewController:dvc animated:YES completion:^{
        
    }];
    dvc.delegate = self;
}

- (void)openUISetting:(RRSetting*)set
{
    NSURLComponents *route = [NSURLComponents componentsWithString:@"rr://setting"];
    route.queryItems = @[[NSURLQueryItem queryItemWithName:@"setting" value:set.value],
                         [NSURLQueryItem queryItemWithName:@"title" value:set.title]];
    id vc = [MVPRouter viewForURL:route.string withUserInfo:nil];
    [[self view] mvp_pushViewController:vc];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    if (urls.firstObject) [RRAccountsViewController importOPMLAtURL:urls.firstObject fromController:(UIViewController *)self.view];
}

- (RRDataBackuper *)backuper
{
    if (!_backuper) {
        _backuper = [[RRDataBackuper alloc] init];
    }
    return _backuper;
}
 

- (void)rewriteiCloud:(id)sender
{
    if (!self.backuper.iCloudURL) {
        RRReaderShowFeedback((UIViewController *)self.view, NSLocalizedString(@"reader.icloud-is-disabled", nil));
        return;
    }
    UIAlertController *confirmation = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.icloud-snapshot-create", nil)
        message:NSLocalizedString(@"reader.icloud-snapshot-scope", nil) preferredStyle:UIAlertControllerStyleAlert];
    [confirmation addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [confirmation addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.icloud-snapshot-create", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf createiCloudDatabaseSnapshot];
    }]];
    [(UIViewController *)self.view presentViewController:confirmation animated:YES completion:nil];
}

- (void)createiCloudDatabaseSnapshot
{
    __weak typeof(self) weakSelf = self;
    [self.backuper backupToiCloud:^(BOOL x) {
//        //NSLog(@"%s %@",__func__,@(x));
        dispatch_async(dispatch_get_main_queue(), ^{
            if (x) {
                RRReaderShowFeedback((UIViewController *)[weakSelf view], NSLocalizedString(@"reader.icloud-snapshot-submitted", nil));
            }
            else {
                RRReaderShowFeedback((UIViewController *)[weakSelf view], NSLocalizedString(@"reader.backup-failed", nil));
            }
            [weakSelf.view mvp_reloadData];
        });
    }];
}

- (void)rewriteLocal:(id)sender
{
    if (!self.backuper.iCloudURL) {
        RRReaderShowFeedback((UIViewController *)self.view, NSLocalizedString(@"reader.icloud-is-disabled", nil));
        return;
    }
    UIAlertController *confirmation = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.icloud-restore-local-title",nil)
        message:NSLocalizedString(@"reader.icloud-restore-local-scope",nil) preferredStyle:UIAlertControllerStyleAlert];
    [confirmation addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.cancel",nil) style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [confirmation addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.confirm",nil) style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [weakSelf.backuper recoverFromiCloud:^(BOOL queued) {
            RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(queued ? @"reader.icloud-restore-queued" : @"reader.icloud-restore-not-queued",nil));
            [weakSelf.view mvp_reloadData];
        }];
    }]];
    [(UIViewController *)self.view presentViewController:confirmation animated:YES completion:nil];
}

- (void)syncFromiCloud:(id)sender
{
    if (!self.backuper.iCloudURL) {
        RRReaderShowFeedback((UIViewController *)self.view, NSLocalizedString(@"reader.icloud-is-disabled", nil));
        return;
    }
    
    if (!self.backuper.checkFileExistFromiCloud) {
        RRReaderShowFeedback((UIViewController *)self.view, NSLocalizedString(@"reader.no-synced-icloud-file-is-available-on-this-device", nil));
        return;
    }
    __weak typeof(self) weakSelf = self;
    [self.backuper downloadFromiCloud:^(BOOL x) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (x) {
                RRReaderShowFeedback((UIViewController *)[weakSelf view], NSLocalizedString(@"reader.icloud-download-requested", nil));
            }
            else {
                RRReaderShowFeedback((UIViewController *)[weakSelf view], NSLocalizedString(@"reader.couldnt-complete-the-action", nil));
            }
            [weakSelf.view mvp_reloadData];
        });
    }];
}

- (NSString*)hasiCloudBackup
{
    if ([self.backuper checkFileExistFromiCloud]) return NSLocalizedString(@"reader.icloud-snapshot-listed", nil);
    return NSLocalizedString(@"reader.not-synced", nil);
}

- (void)test:(id)sender
{
    [self.backuper showiCloudFiles];
}

- (NSString*)localTime
{
    NSURL* local = [self.backuper localURL];
    return [self dateWithURL:local];
}

- (NSString*)iCloudTime
{
    NSDate *latest = [self.backuper latestSnapshotDate];
    if (latest) return [NSLocalizedString(@"reader.updated", nil) stringByAppendingString:[latest timeAgoSinceNow]];
    return [self dateWithURL:[self.backuper iCloudURL]];
}

- (NSString*)dateWithURL:(NSURL*)url
{
    if (!url) return @"";
    NSArray* a = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[url path] error:nil];
   
    if ([a containsObject:@"Model"]) {
//        NSURL* file = [url URLByAppendingPathComponent:@"Model.sqlite"];
        
//        NSURL* file = url;

        __block NSDate* lastDate = [NSDate dateWithTimeIntervalSince1970:0];
        [a enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            NSString* p = [[url URLByAppendingPathComponent:obj] path];
            NSDictionary *fileAttrs = [[NSFileManager defaultManager] attributesOfItemAtPath:p error:nil];
            if (fileAttrs) {
                NSDate* date = fileAttrs[@"NSFileModificationDate"];
                if ([lastDate timeIntervalSinceDate:date] < 0) {
                    lastDate = date;
                }
            }
        }];
 
        return [NSLocalizedString(@"reader.updated", nil) stringByAppendingString:[lastDate timeAgoSinceNow]];
    }
    return @"";
}

- (void)dealloc
{
    //NSLog(@"%s",__func__);
}

- (void)exportOPML:(NSIndexPath*)path
{
    if (self.exporting) {
        return;
    }
    self.exporting = YES;
    NSDateFormatter* f = [[NSDateFormatter alloc] init];
    [f setDateFormat:@"yy-MM-dd"];
    NSURL* u = [[UIApplication sharedApplication].doucumentDictionary() URLByAppendingPathComponent:[NSString stringWithFormat:@"reader-export-%@.opml",[f stringFromDate:[NSDate date]]]];
    OPMLDocument* d = [[OPMLDocument alloc] initWithFileURL:u];
//    [d addOutlineWithTitle:@"1" title:@"2" type:@"rss" xmlUrl:@"123" htmlUrl:@"321"];
    NSArray* a = [[RPDataManager sharedManager] getAll:@"EntityFeedInfo" predicate:nil key:nil value:nil sort:@"sort" asc:YES];
    if (a.count == 0) {
        self.exporting = NO;
        RRReaderShowFeedback((UIViewController *)self.view, NSLocalizedString(@"reader.no-feeds-to-export", nil));
        return;
    }
    else {
        RRReaderSetProgress((UIViewController *)self.view, NSLocalizedString(@"reader.processing", nil));
    }
    
    [a enumerateObjectsUsingBlock:^(EntityFeedInfo*  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        [d addOutlineWithText:obj.summary title:obj.title type:@"rss" xmlUrl:[[obj url] absoluteString] htmlUrl:[obj link]];
    }];
    
    
    MVPTableViewOutput* o = [(id)self.view valueForKey:@"outputer"];
    UITableViewCell* cell = [[o tableview] cellForRowAtIndexPath:path];
    CGRect r = [[o tableview] convertRect:cell.frame toView:[(id)[self view] view]];
    
    
    __weak typeof(self) weakSelf = self;
    [d saveToURL:u forSaveOperation:UIDocumentSaveForCreating completionHandler:^(BOOL success) {
        
        dispatch_async(dispatch_get_main_queue(), ^{
            weakSelf.exporting = NO;
            UIViewController *controller = (UIViewController *)weakSelf.view;
            RRReaderSetProgress(controller, nil);
            if (!success) {
                RRReaderShowFeedback(controller, NSLocalizedString(@"reader.couldnt-export-feeds", nil));
                return;
            }
            UIActivityViewController* a = [[UIActivityViewController alloc] initWithActivityItems:@[u] applicationActivities:nil];
            
            if([UIDevice currentDevice].iPad())
            {
                a.modalPresentationStyle = UIModalPresentationPopover;
                a.popoverPresentationController.sourceRect = r;
                a.popoverPresentationController.sourceView = [(id)[weakSelf view] view];
                a.popoverPresentationController.permittedArrowDirections = UIPopoverArrowDirectionLeft;
            }
            
            [[weakSelf view] mvp_presentViewController:a animated:YES completion:nil];
            
            
        });
    }];
    
}

- (void)openIconSet:(NSString*)title
{
    UIApplication *app = UIApplication.sharedApplication;
    if (!app.supportsAlternateIcons) {
        RRReaderShowFeedback((UIViewController *)self.view, NSLocalizedString(@"reader.app-icons-cant-be-changed-on-this-device", nil));
        return;
    }
    NSString *name = RRSettingsIconChoices()[title];
    if (!name || [name isEqualToString:app.alternateIconName ?: @""]) return;
    __weak typeof(self) weakSelf = self;
    [app setAlternateIconName:name.length ? name : nil completionHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) RRReaderShowFeedback((UIViewController *)weakSelf.view, NSLocalizedString(@"reader.couldnt-change-the-app-icon", nil));
            else [weakSelf.view mvp_reloadData];
        });
    }];
}


@end
