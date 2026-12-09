#import "RRAccountConfigurationViewController.h"
#import "../../Functions/CoreData/RRAccountStore.h"
#import "../../Functions/Custom/RRReaderPresentation.h"
#import "../../Functions/Custom/RRReaderTheme.h"
#import "../../Functions/Function/RRFeedLoader.h"
#import "../../Functions/Custom/RPDataManager.h"
#import "OPMLDocument.h"
@import IQKeyboardManager;

typedef NS_ENUM(NSInteger, RRAccountConfigurationSection) {
    RRAccountConfigurationDetails,
    RRAccountConfigurationSync,
    RRAccountConfigurationReading,
    RRAccountConfigurationSubscriptions,
    RRAccountConfigurationRemoval,
};

@interface RRAccountConfigurationViewController () <UITextFieldDelegate>
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *account;
@property (nonatomic) BOOL refreshing;
@property (nonatomic) BOOL deletingAccount;
@property (nonatomic, copy) NSString *refreshMessage;
@end

@implementation RRAccountConfigurationViewController

- (instancetype)initWithAccount:(NSDictionary<NSString *,NSString *> *)account
{
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) _account = account.copy;
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    [IQKeyboardManager.sharedManager.disabledToolbarClasses addObject:RRAccountConfigurationViewController.class];
    self.title = [RRAccountStore titleForAccount:self.account];
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    BOOL isSheetRoot = self.navigationController.viewControllers.firstObject == self;
    NSString *back = isSheetRoot ? NSLocalizedString(@"reader.close", nil) : NSLocalizedString(@"reader.back", nil);
    self.navigationItem.leftBarButtonItem = RRReaderPlainBarItem(isSheetRoot ? @"xmark" : @"chevron.backward", back, self, @selector(goBack));
    self.tableView.backgroundColor = RRSettingsPageColor();
    self.tableView.backgroundView = [UIView new];
    self.tableView.backgroundView.backgroundColor = RRSettingsPageColor();
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    UINavigationBarAppearance *appearance = RRSettingsBarAppearance();
    self.navigationItem.standardAppearance = appearance;
    self.navigationItem.scrollEdgeAppearance = appearance;
    self.navigationItem.compactAppearance = appearance;
    self.navigationItem.compactScrollEdgeAppearance = appearance;
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self.navigationController setToolbarHidden:YES animated:animated];
    [self.tableView reloadData];
}

- (void)goBack
{
    if (self.deletingAccount) return;
    [self.view endEditing:YES];
    if (self.navigationController.viewControllers.firstObject == self) {
        [self dismissViewControllerAnimated:YES completion:nil];
    } else {
        [self.navigationController popViewControllerAnimated:YES];
    }
}

- (BOOL)isLocalAccount
{
    return [self.account[@"kind"] isEqualToString:@"local"];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return RRAccountConfigurationRemoval + 1; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    switch (section) {
        case RRAccountConfigurationDetails: return self.isLocalAccount ? 1 : 3;
        case RRAccountConfigurationSync: return 3;
        default: return 1;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (section == RRAccountConfigurationRemoval) return nil;
    return @[NSLocalizedString(@"reader.account-details", nil), NSLocalizedString(@"reader.sync", nil), NSLocalizedString(@"reader.reading", nil), NSLocalizedString(@"reader.subscriptions", nil)][section];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    return section == RRAccountConfigurationDetails && self.isLocalAccount ? NSLocalizedString(@"reader.stored-on-this-device", nil) : nil;
}

- (NSString *)titleForSyncPolicy:(RRAccountSyncPolicy)policy
{
    switch (policy) {
        case RRAccountSyncPolicyBackground: return NSLocalizedString(@"reader.sync-policy-background", nil);
        case RRAccountSyncPolicyOnStart: return NSLocalizedString(@"reader.sync-policy-on-start", nil);
        case RRAccountSyncPolicyManual: return NSLocalizedString(@"reader.sync-policy-manual", nil);
    }
    return NSLocalizedString(@"reader.sync-policy-manual", nil);
}

- (UIButton *)syncPolicyButton
{
    RRAccountSyncPolicy selected = [RRAccountStore syncPolicyForAccountID:self.account[@"id"]];
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *configuration = [UIButtonConfiguration plainButtonConfiguration];
    configuration.title = [self titleForSyncPolicy:selected];
    configuration.image = [UIImage systemImageNamed:@"chevron.down" withConfiguration:[UIImageSymbolConfiguration configurationWithScale:UIImageSymbolScaleSmall]];
    configuration.imagePlacement = NSDirectionalRectEdgeTrailing;
    configuration.imagePadding = 5;
    configuration.baseForegroundColor = RRReaderMutedColor();
    configuration.contentInsets = NSDirectionalEdgeInsetsMake(8, 0, 8, 0);
    button.configuration = configuration;
    button.accessibilityLabel = NSLocalizedString(@"reader.sync", nil);
    button.accessibilityValue = configuration.title;
    button.accessibilityIdentifier = @"pageswell.account.syncPolicy";
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (NSNumber *value in @[@(RRAccountSyncPolicyBackground), @(RRAccountSyncPolicyManual), @(RRAccountSyncPolicyOnStart)]) {
        RRAccountSyncPolicy policy = value.integerValue;
        UIAction *action = [UIAction actionWithTitle:[self titleForSyncPolicy:policy] image:nil identifier:nil handler:^(__kindof UIAction *sender) {
            __strong typeof(weakSelf) self = weakSelf;
            if (!self || self.deletingAccount) return;
            [RRAccountStore setSyncPolicy:policy forAccountID:self.account[@"id"]];
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:RRAccountConfigurationSync] withRowAnimation:UITableViewRowAnimationNone];
        }];
        action.state = selected == policy ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:action];
    }
    button.menu = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsSingleSelection children:actions];
    button.showsMenuAsPrimaryAction = YES;
    button.enabled = !self.deletingAccount;
    [button sizeToFit];
    return button;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path
{
    UIListContentConfiguration *content = [UIListContentConfiguration valueCellConfiguration];
    content.textProperties.color = RRReaderTextColor();
    content.secondaryTextProperties.color = RRReaderMutedColor();
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    BOOL first = path.row == 0;
    BOOL last = path.row + 1 == [tableView numberOfRowsInSection:path.section];
    cell.backgroundConfiguration = nil;
    cell.backgroundView = RRSettingsGroupBackground(first, last, 0);
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    switch (path.section) {
        case RRAccountConfigurationDetails:
            if (path.row == 0) {
                content.text = NSLocalizedString(@"reader.display-name", nil);
                UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 168, 44)];
                field.text = [RRAccountStore titleForAccount:self.account];
                field.borderStyle = UITextBorderStyleNone;
                field.textAlignment = NSTextAlignmentRight;
                field.textColor = RRReaderTextColor();
                field.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
                field.adjustsFontForContentSizeCategory = YES;
                field.returnKeyType = UIReturnKeyDone;
                field.clearButtonMode = UITextFieldViewModeWhileEditing;
                field.delegate = self;
                field.accessibilityLabel = NSLocalizedString(@"reader.display-name", nil);
                cell.accessoryView = field;
                cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            } else {
                content.text = path.row == 1 ? NSLocalizedString(@"reader.login", nil) : NSLocalizedString(@"reader.server", nil);
                content.secondaryText = path.row == 1 ? self.account[@"name"] : [NSURL URLWithString:self.account[@"baseURL"]].host;
            }
            break;
        case RRAccountConfigurationSync:
            if (path.row == 0) {
                content.text = NSLocalizedString(@"reader.sync", nil);
                cell.accessoryView = [self syncPolicyButton];
            } else if (path.row == 1) {
                content.text = NSLocalizedString(@"reader.last-sync", nil);
                NSDate *date = self.isLocalAccount ? [RRAccountStore lastLocalRefreshDateForAccountID:self.account[@"id"]] :
                    [RRAccountStore lastSyncDateForAccountID:self.account[@"id"]];
                content.secondaryText = self.refreshMessage ?: (date ? [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle] : ([RRAccountStore hasImportedDataForAccountID:self.account[@"id"]] && !self.isLocalAccount ? NSLocalizedString(@"reader.sync-time-unavailable", nil) : NSLocalizedString(@"reader.never-synced", nil)));
                content.secondaryTextProperties.numberOfLines = 0;
            } else {
                content.text = self.refreshing ? NSLocalizedString(@"reader.syncing", nil) : NSLocalizedString(@"reader.sync-now", nil);
                if (!self.refreshing) cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            }
            break;
        case RRAccountConfigurationReading: {
            content.text = NSLocalizedString(@"reader.mark-as-read-while-scrolling", nil);
            UISwitch *toggle = [UISwitch new];
            RRReaderConfigureSwitch(toggle);
            toggle.on = [RRAccountStore marksReadOnScrollForAccountID:self.account[@"id"]];
            toggle.accessibilityLabel = content.text;
            [toggle addTarget:self action:@selector(updateReadOnScroll:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            break;
        }
        case RRAccountConfigurationSubscriptions:
            content.text = NSLocalizedString(@"reader.export-account-opml", nil);
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            break;
        case RRAccountConfigurationRemoval:
            content.text = self.deletingAccount ? NSLocalizedString(@"reader.removing", nil) : NSLocalizedString(@"reader.remove-account", nil);
            content.textProperties.color = UIColor.systemRedColor;
            content.textProperties.alignment = UIListContentTextAlignmentCenter;
            cell.selectionStyle = self.deletingAccount ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
            cell.accessibilityTraits |= UIAccessibilityTraitButton;
            break;
    }
    cell.contentConfiguration = content;
    return cell;
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField
{
    [textField resignFirstResponder];
    return YES;
}

- (void)textFieldDidBeginEditing:(UITextField *)textField
{
    self.navigationItem.rightBarButtonItem = RRReaderPlainBarItem(@"checkmark", NSLocalizedString(@"reader.save-name", nil), self, @selector(saveName));
}

- (void)saveName
{
    [self.view endEditing:YES];
}

- (void)textFieldDidEndEditing:(UITextField *)textField
{
    NSString *title = [textField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    if (![title isEqualToString:self.title]) {
        [RRAccountStore setTitle:title forAccountID:self.account[@"id"]];
        [NSNotificationCenter.defaultCenter postNotificationName:RRAccountsDidChangeNotification object:nil];
    }
    self.title = [RRAccountStore titleForAccount:self.account];
    textField.text = self.title;
    self.navigationItem.rightBarButtonItem = nil;
}

- (void)updateReadOnScroll:(UISwitch *)sender
{
    [RRAccountStore setMarksReadOnScroll:sender.on forAccountID:self.account[@"id"]];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path
{
    [tableView deselectRowAtIndexPath:path animated:YES];
    if (path.section == RRAccountConfigurationDetails) {
        if (path.row == 0) [[tableView cellForRowAtIndexPath:path].accessoryView becomeFirstResponder];
        return;
    }
    if (path.section == RRAccountConfigurationSync && path.row == 2) [self refreshAccount];
    if (path.section == RRAccountConfigurationSubscriptions) [self exportSubscriptionsFromCell:[tableView cellForRowAtIndexPath:path]];
    if (path.section == RRAccountConfigurationRemoval) [self confirmAccountRemoval];
}

- (void)confirmAccountRemoval
{
    if (self.deletingAccount) return;
    [self.view endEditing:YES];
    NSString *message = self.isLocalAccount ? NSLocalizedString(@"reader.remove-local-account-message", nil) :
        NSLocalizedString(@"reader.this-removes-the-sign-in-credentials-cached-articles-and-pending", nil);
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.remove-account-2", nil) message:message preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [confirm addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.remove-account", nil) style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [weakSelf deleteAccount];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

- (void)deleteAccount
{
    self.deletingAccount = YES;
    self.navigationController.modalInPresentation = YES;
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:RRAccountConfigurationRemoval] withRowAnimation:UITableViewRowAnimationNone];
    __weak typeof(self) weakSelf = self;
    [RRAccountStore removeAccountWithID:self.account[@"id"] completion:^(BOOL removed, NSError *error) {
        RRAccountConfigurationViewController *controller = weakSelf;
        UINavigationController *navigation = controller.navigationController;
        if (!controller || navigation.topViewController != controller) return;
        navigation.modalInPresentation = NO;
        if (!removed) {
            controller.deletingAccount = NO;
            [controller.tableView reloadSections:[NSIndexSet indexSetWithIndex:RRAccountConfigurationRemoval] withRowAnimation:UITableViewRowAnimationNone];
            RRReaderShowFeedback(controller, error.localizedDescription ?: NSLocalizedString(@"reader.couldnt-remove-the-account-try-again", nil));
            return;
        }
        NSString *message = error.localizedDescription ?: NSLocalizedString(@"reader.account-removed", nil);
        if (navigation.viewControllers.firstObject == controller) {
            UIViewController *presenter = navigation.presentingViewController;
            [navigation dismissViewControllerAnimated:YES completion:^{ RRReaderShowFeedback(presenter, message); }];
            return;
        }
        [CATransaction begin];
        [CATransaction setCompletionBlock:^{
            RRReaderShowFeedback(navigation.topViewController, message);
        }];
        [navigation popViewControllerAnimated:YES];
        [CATransaction commit];
    }];
}

- (void)refreshAccount
{
    if (self.refreshing || self.deletingAccount) return;
    [self.view endEditing:YES];
    self.refreshing = YES;
    self.refreshMessage = nil;
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:RRAccountConfigurationSync] withRowAnimation:UITableViewRowAnimationNone];
    __weak typeof(self) weakSelf = self;
    NSString *accountID = self.account[@"id"];
    [[RRFeedLoader sharedLoader] refreshAccountID:accountID completion:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![weakSelf.account[@"id"] isEqualToString:accountID]) return;
            weakSelf.refreshing = NO;
            weakSelf.refreshMessage = error.localizedDescription;
            [weakSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:RRAccountConfigurationSync] withRowAnimation:UITableViewRowAnimationNone];
        });
    }];
}

- (void)exportSubscriptionsFromCell:(UITableViewCell *)cell
{
    NSPredicate *scope = [NSPredicate predicateWithFormat:@"account.uuid == %@", self.account[@"id"]];
    NSArray *feeds = [[RPDataManager sharedManager] getAll:@"EntityFeedInfo" predicate:scope key:nil value:nil sort:@"sort" asc:YES];
    NSArray *folders = [[RPDataManager sharedManager] getAll:@"EntityHub" predicate:scope key:nil value:nil sort:@"sort" asc:YES];
    if (!feeds.count && !folders.count) {
        [self showExportMessage:NSLocalizedString(@"reader.this-account-has-no-subscriptions-to-export", nil)];
        return;
    }
    NSString *filename = [NSString stringWithFormat:@"Pageswell-%@.opml", NSUUID.UUID.UUIDString];
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:filename]];
    OPMLDocument *document = [[OPMLDocument alloc] initWithFileURL:url];
    document.outlines = [OPMLDocument outlinesForFeeds:feeds folders:folders];
    __weak typeof(self) weakSelf = self;
    [document saveToURL:url forSaveOperation:UIDocumentSaveForCreating completionHandler:^(BOOL success) {
        if (!success) {
            [weakSelf showExportMessage:NSLocalizedString(@"reader.couldnt-create-the-opml-file", nil)];
            return;
        }
        UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
        share.popoverPresentationController.sourceView = cell;
        share.popoverPresentationController.sourceRect = cell.bounds;
        share.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *items, NSError *error) {
            [NSFileManager.defaultManager removeItemAtURL:url error:nil];
        };
        if (weakSelf.view.window) [weakSelf presentViewController:share animated:YES completion:nil];
        else [NSFileManager.defaultManager removeItemAtURL:url error:nil];
    }];
}

- (void)showExportMessage:(NSString *)message
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.export-opml", nil) message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.ok", nil) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
