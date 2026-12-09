@import IQKeyboardManager;

// Included by RRAccountsViewController.m, so this editor adds no Xcode project membership.
// A folder is a grouping only. Neither rename nor delete may unsubscribe its feeds.
@interface RRFolderEditor : UITableViewController
@property (nonatomic, copy) NSString *folderName;
@property (nonatomic, copy) NSArray<EntityFeedInfo *> *feeds;
@property (nonatomic) BOOL freshRSS;
@property (nonatomic, strong) UITextField *nameField;
@property (nonatomic, copy) void (^renameFolder)(NSString *name);
@property (nonatomic, copy) void (^deleteFolder)(void);
@property (nonatomic, copy) void (^openFeed)(EntityFeedInfo *feed);
@end

@implementation RRFolderEditor

- (void)viewDidLoad
{
    [super viewDidLoad];
    // Reuse the existing account-settings fix: a single-field sheet must not
    // get IQKeyboardManager previous/next/done controls floating over iOS 26 keyboard.
    [IQKeyboardManager.sharedManager.disabledToolbarClasses addObject:RRFolderEditor.class];
    self.title = NSLocalizedString(@"reader.folder.edit", nil);
    self.view.backgroundColor = RRSettingsPageColor();
    self.tableView.backgroundColor = RRSettingsPageColor();
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 50;
    self.navigationItem.leftBarButtonItem = RRReaderPlainBarItem(@"xmark", NSLocalizedString(@"reader.cancel", nil), self, @selector(cancel));
    self.navigationItem.rightBarButtonItem = RRReaderPlainBarItem(@"checkmark.circle.fill", NSLocalizedString(@"reader.save", nil), self, @selector(save));
    self.nameField = [UITextField new];
    self.nameField.text = self.folderName;
    self.nameField.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
    self.nameField.adjustsFontForContentSizeCategory = YES;
    self.nameField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.nameField.textColor = RRReaderTextColor();
    self.nameField.accessibilityIdentifier = @"reader-folder-name";
    self.nameField.accessibilityLabel = NSLocalizedString(@"reader.subscription.rename", nil);
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 4; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return section == 3 ? MAX((NSInteger)self.feeds.count, 1) : 1;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (section == 1) return NSLocalizedString(@"reader.subscription.rename", nil);
    if (section == 2) return NSLocalizedString(@"reader.folder.delete", nil);
    if (section == 3) return NSLocalizedString(@"reader.subscriptions", nil);
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path
{
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.backgroundColor = RRReaderSurfaceColor();
    cell.textLabel.textColor = RRReaderTextColor();
    cell.detailTextLabel.textColor = RRReaderMutedColor();
    cell.textLabel.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
    cell.textLabel.adjustsFontForContentSizeCategory = YES;
    if (path.section == 0) {
        cell.textLabel.text = self.folderName;
        cell.textLabel.font = RRReaderFont(UIFontTextStyleTitle2, 22, UIFontWeightSemibold);
        cell.detailTextLabel.text = [NSString localizedStringWithFormat:NSLocalizedString(@"reader.folder.feed-count", nil), (long)self.feeds.count];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (path.section == 1) {
        self.nameField.translatesAutoresizingMaskIntoConstraints = NO;
        [self.nameField removeFromSuperview];
        [cell.contentView addSubview:self.nameField];
        UILayoutGuide *guide = cell.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [self.nameField.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor],
            [self.nameField.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor],
            [self.nameField.topAnchor constraintEqualToAnchor:guide.topAnchor],
            [self.nameField.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor],
            [self.nameField.heightAnchor constraintGreaterThanOrEqualToConstant:28]
        ]];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (path.section == 2) {
        cell.textLabel.text = NSLocalizedString(@"reader.folder.delete", nil);
        cell.textLabel.textColor = UIColor.systemRedColor;
        cell.accessibilityIdentifier = @"reader-folder-delete";
    } else if (!self.feeds.count) {
        cell.textLabel.text = NSLocalizedString(@"reader.folder.empty", nil);
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        EntityFeedInfo *feed = self.feeds[path.row];
        cell.textLabel.text = feed.title.length ? feed.title : feed.url.host;
        cell.detailTextLabel.text = feed.url.absoluteString;
        cell.detailTextLabel.numberOfLines = 2;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path
{
    [tableView deselectRowAtIndexPath:path animated:YES];
    if (path.section == 2) { [self confirmDelete]; return; }
    if (path.section == 3 && self.feeds.count) {
        EntityFeedInfo *feed = self.feeds[path.row];
        void (^callback)(EntityFeedInfo *) = [self.openFeed copy];
        [self.navigationController dismissViewControllerAnimated:YES completion:^{ if (callback) callback(feed); }];
    }
}

- (void)showError:(NSString *)text
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.couldnt-complete-the-action", nil) message:text preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.ok-2", nil) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)cancel { [self.navigationController dismissViewControllerAnimated:YES completion:nil]; }

- (void)save
{
    NSString *value = [self.nameField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!value.length || value.length > 100 || (self.freshRSS && [value containsString:@"/"])) {
        [self showError:NSLocalizedString(@"reader.enter-a-folder-name", nil)]; return;
    }
    if ([value isEqualToString:self.folderName]) { [self cancel]; return; }
    void (^callback)(NSString *) = [self.renameFolder copy];
    [self.navigationController dismissViewControllerAnimated:YES completion:^{ if (callback) callback(value); }];
}

- (void)confirmDelete
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.folder.delete", nil)
        message:NSLocalizedString(@"reader.folder.delete-confirm", nil) preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.folder.delete-only", nil) style:UIAlertActionStyleDestructive handler:^(__kindof UIAlertAction *action) {
        void (^callback)(void) = [self.deleteFolder copy];
        [self.navigationController dismissViewControllerAnimated:YES completion:^{ if (callback) callback(); }];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
