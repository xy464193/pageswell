// Included by RRAccountsViewController.m; no new Xcode target membership required.
typedef void (^RRSubscriptionStep)(void (^completion)(NSError *));
static void RRRunSubscriptionSteps(NSArray *steps, NSUInteger index, void (^done)(NSError *))
{
    if (index == steps.count) { done(nil); return; }
    RRSubscriptionStep step = steps[index];
    step(^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (error) done(error); else RRRunSubscriptionSteps(steps, index + 1, done); });
    });
}
@interface RRSubscriptionEditor : UITableViewController
@property (nonatomic, copy) NSString *originalName;
@property (nonatomic, copy) NSString *feedAddress;
@property (nonatomic, copy) NSSet<NSString *> *originalFolders;
@property (nonatomic, strong) NSMutableSet<NSString *> *folderNames;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedNames;
@property (nonatomic) BOOL singleFolder;
@property (nonatomic, strong) UITextField *nameField;
@property (nonatomic) BOOL saving;
@property (nonatomic, copy) void (^submit)(NSString *, NSSet *);
@end
@implementation RRSubscriptionEditor
- (NSArray<NSString *> *)sortedFolders { return [[self.folderNames allObjects] sortedArrayUsingSelector:@selector(localizedStandardCompare:)]; }
- (void)viewDidLoad
{
    [super viewDidLoad];
    // The legacy theme sets the table's backgroundColor when it joins the window.
    UIView *background = [UIView new];
    background.backgroundColor = RRSettingsPageColor();
    self.tableView.backgroundView = background;
    if (@available(iOS 26.0, *)) {
        self.tableView.topEdgeEffect.hidden = YES;
        self.tableView.bottomEdgeEffect.hidden = YES;
    }
    self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 44;
    self.tableView.sectionHeaderHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedSectionHeaderHeight = 24;
    self.tableView.sectionHeaderTopPadding = 0;
    self.nameField = [UITextField new]; self.nameField.text = self.originalName; self.nameField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.nameField.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular); self.nameField.adjustsFontForContentSizeCategory = YES;
    self.nameField.accessibilityLabel = NSLocalizedString(@"reader.subscription.rename", nil);
    self.nameField.textColor = RRReaderTextColor();
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 2 ? self.folderNames.count + 1 : 1; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{ return section == 1 ? NSLocalizedString(@"reader.subscription.rename", nil) : section == 2 ? NSLocalizedString(@"reader.folders", nil) : nil; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{ return section == 2 && self.singleFolder ? NSLocalizedString(@"reader.subscription.single-folder", nil) : nil; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path
{
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:path.section == 0 ? UITableViewCellStyleSubtitle : UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.backgroundColor = RRReaderCanvasColor(); cell.textLabel.textColor = RRReaderTextColor(); cell.textLabel.adjustsFontForContentSizeCategory = YES;
    cell.textLabel.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
    cell.textLabel.numberOfLines = 0;
    if (path.section == 0) {
        cell.backgroundConfiguration = nil;
        UIView *background = [UIView new];
        background.backgroundColor = RRSettingsPageColor();
        cell.backgroundView = background;
        cell.textLabel.text = self.originalName; cell.textLabel.font = RRReaderFont(UIFontTextStyleTitle2, 22, UIFontWeightSemibold); cell.textLabel.numberOfLines = 0;
        cell.detailTextLabel.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightRegular);
        cell.detailTextLabel.adjustsFontForContentSizeCategory = YES;
        cell.detailTextLabel.text = self.feedAddress; cell.detailTextLabel.numberOfLines = 0; cell.detailTextLabel.textColor = RRReaderMutedColor();
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (path.section == 1) {
        [self.nameField removeFromSuperview]; self.nameField.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:self.nameField]; UILayoutGuide *guide = cell.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[[self.nameField.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor], [self.nameField.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor], [self.nameField.topAnchor constraintEqualToAnchor:guide.topAnchor], [self.nameField.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor], [self.nameField.heightAnchor constraintGreaterThanOrEqualToConstant:24]]];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (path.row == 0) {
        cell.textLabel.text = NSLocalizedString(@"reader.subscription.new-folder", nil); cell.textLabel.textColor = RRReaderMutedColor();
    } else {
        NSString *name = self.sortedFolders[path.row - 1]; BOOL selected = [self.selectedNames containsObject:name];
        cell.textLabel.text = name;
        UIImageView *dot = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"circle.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightRegular]]];
        dot.frame = CGRectMake(0,0,12,12); dot.tintColor = selected ? RRReaderColor(220,83,67,244,110,95) : RRReaderSurfaceColor();
        cell.accessoryView = dot; cell.accessibilityTraits |= selected ? UIAccessibilityTraitSelected : 0;
    }
    return cell;
}
- (void)selectFolder:(NSString *)name
{
    if ([self.selectedNames containsObject:name]) [self.selectedNames removeObject:name];
    else { if (self.singleFolder) [self.selectedNames removeAllObjects]; [self.selectedNames addObject:name]; }
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:2] withRowAnimation:UITableViewRowAnimationNone];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path
{
    [tableView deselectRowAtIndexPath:path animated:YES]; if (self.saving || path.section != 2) return;
    if (path.row) { [self selectFolder:self.sortedFolders[path.row - 1]]; return; }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.subscription.new-folder", nil) message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = NSLocalizedString(@"reader.folder-name", nil); }];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.save", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!name.length || name.length > 100 || (self.singleFolder && [name containsString:@"/"])) { [self reportError:NSLocalizedString(@"reader.enter-a-folder-name", nil)]; return; }
        [self.folderNames addObject:name]; if (![self.selectedNames containsObject:name]) [self selectFolder:name];
    }]]; [self presentViewController:alert animated:YES completion:nil];
}
- (void)reportError:(NSString *)message
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.couldnt-complete-the-action", nil) message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.ok-2", nil) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section
{
    if (![view isKindOfClass:UITableViewHeaderFooterView.class]) return;
    UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
    header.textLabel.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightMedium);
    header.textLabel.adjustsFontForContentSizeCategory = YES;
    header.textLabel.textColor = RRReaderMutedColor();
    header.backgroundConfiguration = [UIBackgroundConfiguration clearConfiguration];
}
- (void)tableView:(UITableView *)tableView willDisplayFooterView:(UIView *)view forSection:(NSInteger)section
{
    if (![view isKindOfClass:UITableViewHeaderFooterView.class]) return;
    UITableViewHeaderFooterView *footer = (UITableViewHeaderFooterView *)view;
    footer.textLabel.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightRegular);
    footer.textLabel.adjustsFontForContentSizeCategory = YES;
    footer.textLabel.textColor = RRReaderMutedColor();
    footer.backgroundConfiguration = [UIBackgroundConfiguration clearConfiguration];
}
- (void)cancel { if (!self.saving) [self.parentViewController dismissViewControllerAnimated:YES completion:nil]; }
- (void)save
{
    if (self.saving) return;
    NSString *title = [self.nameField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!title.length) { [self reportError:NSLocalizedString(@"reader.subscription.name-required", nil)]; return; }
    if ([title isEqualToString:self.originalName] && [self.selectedNames isEqualToSet:self.originalFolders]) { [self cancel]; return; }
    self.saving = YES;
    [self.view endEditing:YES];
    NSSet *folders = self.selectedNames.copy;
    void (^submit)(NSString *, NSSet *) = [self.submit copy];
    // Run the captured operation only after the sheet has closed. No UI waiting state.
    [self.parentViewController dismissViewControllerAnimated:YES completion:^{ if (submit) submit(title, folders); }];
}
@end

// A plain sheet, deliberately without UINavigationController/material backgrounds.
static void RRPresentSubscriptionEditor(UIViewController *presenter, RRSubscriptionEditor *editor)
{
    if (presenter.presentedViewController) return;
    UIViewController *sheet = [UIViewController new];
    sheet.modalPresentationStyle = UIModalPresentationPageSheet;
    sheet.view.backgroundColor = RRSettingsPageColor();
    [sheet addChildViewController:editor];
    UIView *table = editor.view;
    table.translatesAutoresizingMaskIntoConstraints = NO;
    [sheet.view addSubview:table];
    [editor didMoveToParentViewController:sheet];
    UIButton *cancel = RRReaderToolbarButton(@"xmark", NSLocalizedString(@"reader.cancel", nil), 18, 44, editor, @selector(cancel));
    UIButton *save = RRReaderToolbarButton(@"checkmark.circle.fill", NSLocalizedString(@"reader.save", nil), 20, 44, editor, @selector(save));
    for (UIButton *button in @[cancel, save]) {
        button.translatesAutoresizingMaskIntoConstraints = NO;
        UIButtonConfiguration *config = button.configuration;
        config.background = [UIBackgroundConfiguration clearConfiguration];
        config.baseForegroundColor = RRReaderMutedColor();
        button.configuration = config;
        [sheet.view addSubview:button];
    }
    UILayoutGuide *safe = sheet.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [cancel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [cancel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:4],
        [save.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [save.centerYAnchor constraintEqualToAnchor:cancel.centerYAnchor],
        [table.topAnchor constraintEqualToAnchor:cancel.bottomAnchor constant:4],
        [table.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [table.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [table.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor]
    ]];
    [presenter presentViewController:sheet animated:YES completion:nil];
}

// Keep the operation independent of the editor. Access only on the main queue.
static NSMutableSet<NSManagedObjectID *> *RRSubscriptionEditsInFlight(void)
{
    static NSMutableSet<NSManagedObjectID *> *pending;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ pending = [NSMutableSet set]; });
    return pending;
}

static UIViewController *RRSubscriptionErrorPresenter(UIWindow *window)
{
    UIViewController *visible = window.rootViewController;
    while (visible) {
        UIViewController *next = visible.presentedViewController;
        if (!next && [visible isKindOfClass:UINavigationController.class]) next = ((UINavigationController *)visible).visibleViewController;
        if (!next && [visible isKindOfClass:UITabBarController.class]) next = ((UITabBarController *)visible).selectedViewController;
        if (!next && [visible isKindOfClass:UISplitViewController.class]) next = ((UISplitViewController *)visible).viewControllers.lastObject;
        if (!next || next == visible || next.isBeingDismissed) break;
        visible = next;
    }
    return visible;
}
