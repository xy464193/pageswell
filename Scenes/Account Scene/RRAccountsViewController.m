#import "RRAccountsViewController.h"
#import "RRAddAccountViewController.h"
#import "RRAccountConfigurationViewController.h"
#import "RRAccountPullRefresh.h"
#import "../Add Feed Scene/RRAddFeedView.h"
#import "../../Functions/CoreData/RRAccountStore.h"
#import "../../Functions/Custom/RRReaderPresentation.h"
#import "../../Functions/Feed/RRFeedbinService.h"
#import "../../Functions/Feed/RRFreshRSSService.h"
#import "../../Functions/Custom/RPDataManager.h"
#import "../../Functions/Custom/RRReaderTheme.h"
#import "../../Functions/CoreData/RRPersistentStore.h"
#import "../../Functions/CoreData/RRCoreDataModel.h"
#import "../../Functions/Function/RRFeedLoader.h"
#import "../../Models/MainModel/RRFeedInfoListModel.h"
#import "../../Models/MainModel/RRFeedInfoListOtherModel.h"
@import mvc_base;
@import SDWebImage;

static const CGFloat RRAccountRowMargin = 12;
static const CGFloat RRAccountRowPadding = 8;

static UIView *RRAccountCanvasView(void)
{
    UIView *view = [UIView new];
    view.backgroundColor = RRReaderCanvasColor();
    return view;
}

void RRPresentAccountSheet(UIViewController *presenter, UIViewController *root)
{
    if (presenter.presentedViewController || !root) return;
    UINavigationController *sheet = [[UINavigationController alloc] initWithRootViewController:root];
    sheet.modalPresentationStyle = UIModalPresentationPageSheet;
    sheet.view.backgroundColor = RRSettingsPageColor();
    UINavigationBarAppearance *appearance = RRSettingsBarAppearance();
    sheet.navigationBar.standardAppearance = appearance;
    sheet.navigationBar.scrollEdgeAppearance = appearance;
    sheet.navigationBar.compactAppearance = appearance;
    sheet.navigationBar.compactScrollEdgeAppearance = appearance;
    [presenter presentViewController:sheet animated:YES completion:nil];
}

static void RRApplyAccountCanvas(UITableViewController *controller)
{
    controller.tableView.backgroundColor = RRReaderCanvasColor();
    controller.tableView.backgroundView = RRAccountCanvasView();

    UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
    [appearance configureWithOpaqueBackground];
    appearance.backgroundColor = RRReaderCanvasColor();
    appearance.shadowColor = UIColor.clearColor;
    controller.navigationItem.standardAppearance = appearance;
    controller.navigationItem.scrollEdgeAppearance = appearance;
    controller.navigationItem.compactAppearance = appearance;
    controller.navigationItem.compactScrollEdgeAppearance = appearance;
}

#import "RRSubscriptionEditor.inc"
#import "RRFolderEditor.inc"

@interface RRAccountFeedsViewController : UITableViewController <UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate>
- (instancetype)initWithAccount:(NSDictionary<NSString *, NSString *> *)account;
@property (nonatomic) BOOL refreshOnFirstAppearance;
@property (nonatomic) BOOL refreshAfterImport;
@end

@interface RRAccountFeedCell : UITableViewCell
@property (nonatomic, strong) UIImageView *feedIcon;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *hostLabel;
@property (nonatomic, strong) UILabel *unreadLabel;
@end

@implementation RRAccountFeedCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier
{
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundConfiguration = nil;
    self.backgroundColor = UIColor.clearColor;
    self.backgroundView = RRAccountCanvasView();
    self.selectionStyle = UITableViewCellSelectionStyleDefault;
    self.contentView.backgroundColor = UIColor.clearColor;
    self.selectedBackgroundView = [UIView new];
    self.selectedBackgroundView.backgroundColor = RRReaderSurfaceColor();
    _feedIcon = [[UIImageView alloc] init];
    _feedIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _feedIcon.contentMode = UIViewContentModeScaleAspectFit;
    _feedIcon.tintColor = RRReaderAccentColor();
    _feedIcon.layer.cornerRadius = 6;
    _feedIcon.clipsToBounds = YES;
    [self.contentView addSubview:_feedIcon];

    _nameLabel = [[UILabel alloc] init];
    _nameLabel.font = RRReaderFont(UIFontTextStyleBody, 15, UIFontWeightMedium);
    _nameLabel.textColor = RRReaderTextColor();
    _nameLabel.adjustsFontForContentSizeCategory = YES;
    _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _hostLabel = [[UILabel alloc] init];
    _hostLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 12, UIFontWeightRegular);
    _hostLabel.textColor = RRReaderMutedColor();
    _hostLabel.adjustsFontForContentSizeCategory = YES;
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[_nameLabel, _hostLabel]];
    labels.translatesAutoresizingMaskIntoConstraints = NO;
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 1;
    [self.contentView addSubview:labels];

    _unreadLabel = [[UILabel alloc] init];
    _unreadLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _unreadLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 12, UIFontWeightMedium);
    _unreadLabel.textColor = RRReaderAccentColor();
    _unreadLabel.adjustsFontForContentSizeCategory = YES;
    [self.contentView addSubview:_unreadLabel];
    UIImage *chevron = [RRReaderSymbol(@"chevron.right", 10) imageWithTintColor:RRReaderMutedColor() renderingMode:UIImageRenderingModeAlwaysOriginal];
    UIImageView *arrow = [[UIImageView alloc] initWithImage:chevron];
    arrow.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:arrow];
    [NSLayoutConstraint activateConstraints:@[
        [_feedIcon.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:32],
        [_feedIcon.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        [_feedIcon.widthAnchor constraintEqualToConstant:22],
        [_feedIcon.heightAnchor constraintEqualToConstant:22],
        [labels.leadingAnchor constraintEqualToAnchor:_feedIcon.trailingAnchor constant:12],
        [labels.trailingAnchor constraintLessThanOrEqualToAnchor:_unreadLabel.leadingAnchor constant:-8],
        [labels.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:8],
        [labels.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-8],
        [_unreadLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        [_unreadLabel.trailingAnchor constraintLessThanOrEqualToAnchor:arrow.leadingAnchor constant:-12],
        [arrow.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        [arrow.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-24],
        [arrow.widthAnchor constraintEqualToConstant:8],
        [arrow.heightAnchor constraintEqualToConstant:14]
    ]];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    return self;
}

- (void)prepareForReuse
{
    [super prepareForReuse];
    [self.feedIcon sd_cancelCurrentImageLoad];
    self.feedIcon.image = nil;
}

@end

// Reserve the same font-relative status height for idle and active states.
// The complete string remains available to accessibility even when truncated visually.
@interface RRAccountSyncStatusLabel : UILabel
@end

@implementation RRAccountSyncStatusLabel

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.numberOfLines = UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory) ? 2 : 1;
        self.lineBreakMode = NSLineBreakByTruncatingTail;
    }
    return self;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection
{
    [super traitCollectionDidChange:previousTraitCollection];
    NSInteger lines = UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory) ? 2 : 1;
    if (self.numberOfLines != lines) self.numberOfLines = lines;
    if (![previousTraitCollection.preferredContentSizeCategory isEqualToString:self.traitCollection.preferredContentSizeCategory]) [self invalidateIntrinsicContentSize];
}

- (CGSize)intrinsicContentSize
{
    CGSize size = [super intrinsicContentSize];
    size.height = ceil(self.font.lineHeight * self.numberOfLines);
    return size;
}

@end

@interface RRAccountCardCell : UITableViewCell
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIImageView *serviceIcon;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UILabel *syncStatusLabel;
@property (nonatomic, strong) UILabel *unreadLabel;
- (void)updateSyncStatus:(NSString *)status unreadText:(NSString *)unreadText;
@end

@implementation RRAccountCardCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier
{
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundConfiguration = nil;
    self.backgroundColor = UIColor.clearColor;
    self.backgroundView = RRAccountCanvasView();
    self.contentView.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = RRReaderSurfaceColor();
    card.layer.cornerRadius = 10;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    self.cardView = card;
    [self.contentView addSubview:card];

    _serviceIcon = [[UIImageView alloc] init];
    _serviceIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _serviceIcon.tintColor = RRReaderAccentColor();
    _serviceIcon.contentMode = UIViewContentModeScaleAspectFit;
    [card addSubview:_serviceIcon];

    _nameLabel = [[UILabel alloc] init];
    _nameLabel.font = RRReaderFont(UIFontTextStyleHeadline, 17, UIFontWeightMedium);
    _nameLabel.textColor = RRReaderTextColor();
    _nameLabel.adjustsFontForContentSizeCategory = YES;
    _nameLabel.numberOfLines = 0;
    _detailLabel = [[UILabel alloc] init];
    _detailLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightRegular);
    _detailLabel.textColor = RRReaderMutedColor();
    _detailLabel.adjustsFontForContentSizeCategory = YES;
    _detailLabel.numberOfLines = 0;
    _syncStatusLabel = [[RRAccountSyncStatusLabel alloc] initWithFrame:CGRectZero];
    _syncStatusLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightRegular);
    _syncStatusLabel.textColor = RRReaderMutedColor();
    _syncStatusLabel.adjustsFontForContentSizeCategory = YES;
    _unreadLabel = [[UILabel alloc] init];
    _unreadLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightMedium);
    _unreadLabel.textColor = RRReaderMutedColor();
    _unreadLabel.adjustsFontForContentSizeCategory = YES;
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[_nameLabel, _detailLabel, _syncStatusLabel, _unreadLabel]];
    labels.translatesAutoresizingMaskIntoConstraints = NO;
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 3;
    [card addSubview:labels];
    [NSLayoutConstraint activateConstraints:@[
        [card.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:12],
        [card.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-12],
        [card.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:7],
        [card.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-7],
        [card.heightAnchor constraintGreaterThanOrEqualToConstant:88],
        [_serviceIcon.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18],
        [_serviceIcon.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
        [_serviceIcon.widthAnchor constraintEqualToConstant:32],
        [_serviceIcon.heightAnchor constraintEqualToConstant:32],
        [labels.leadingAnchor constraintEqualToAnchor:_serviceIcon.trailingAnchor constant:14],
        [labels.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [labels.topAnchor constraintGreaterThanOrEqualToAnchor:card.topAnchor constant:12],
        [labels.bottomAnchor constraintLessThanOrEqualToAnchor:card.bottomAnchor constant:-12],
        [labels.centerYAnchor constraintEqualToAnchor:card.centerYAnchor]
    ]];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    return self;
}

- (void)updateSyncStatus:(NSString *)status unreadText:(NSString *)unreadText
{
    if (![self.syncStatusLabel.text isEqualToString:status]) self.syncStatusLabel.text = status;
    if (![self.unreadLabel.text isEqualToString:unreadText]) self.unreadLabel.text = unreadText;
    NSString *detail = [NSString stringWithFormat:@"%@\n%@", self.detailLabel.text ?: @"", status];
    NSString *accessibility = [NSString stringWithFormat:NSLocalizedString(@"reader.accessibility.triplet", nil), self.nameLabel.text ?: @"", detail, unreadText];
    if (![self.accessibilityLabel isEqualToString:accessibility]) self.accessibilityLabel = accessibility;
}

@end

@interface RRAccountsViewController ()
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, NSString *> *> *accounts;
@property (nonatomic, copy) NSString *selectedAccountID;
- (BOOL)showAccountWithID:(NSString *)accountID afterImport:(BOOL)afterImport;
- (void)reloadAccountsPreservingRows:(BOOL)preserveRows;
- (void)updateVisibleAccountCardsForID:(NSString *)accountID;
- (void)updateAccountCard:(RRAccountCardCell *)cell statusForAccount:(NSDictionary<NSString *, NSString *> *)account;
@end

@implementation RRAccountsViewController

+ (BOOL)isOPMLFileURL:(NSURL *)URL
{
    return URL.isFileURL && [@[@"opml", @"opml2", @"opml3"] containsObject:URL.pathExtension.lowercaseString];
}

+ (void)importOPMLAtURL:(NSURL *)URL fromController:(UIViewController *)controller
{
    NSArray *all = [RRAccountStore visibleAccounts:nil];
    NSMutableArray *locals = [NSMutableArray array];
    for (NSDictionary *account in all) if ([account[@"kind"] isEqualToString:@"local"]) [locals addObject:account];
    if (!locals.count) {
        NSError *error = nil;
        if (![RRAccountStore activateLocalAccount:&error]) {
            RRReaderShowFeedback(controller, error.localizedDescription ?: NSLocalizedString(@"reader.account-unavailable", nil));
            return;
        }
        [self importOPMLAtURL:URL fromController:controller accountID:RRAccountStore.localAccountID];
        return;
    }
    if (locals.count == 1) {
        [self importOPMLAtURL:URL fromController:controller accountID:locals.firstObject[@"id"]];
        return;
    }
    UIAlertController *selection = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.local-subscriptions", nil)
                                                                message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *account in locals) {
        NSString *accountID = account[@"id"];
        [selection addAction:[UIAlertAction actionWithTitle:[RRAccountStore titleForAccount:account]
                                                  style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self importOPMLAtURL:URL fromController:controller accountID:accountID];
        }]];
    }
    [selection addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    selection.popoverPresentationController.sourceView = controller.view;
    selection.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(controller.view.bounds), CGRectGetMidY(controller.view.bounds), 1, 1);
    [controller presentViewController:selection animated:YES completion:nil];
}

+ (void)importOPMLAtURL:(NSURL *)URL fromController:(UIViewController *)controller accountID:(NSString *)accountID
{
    UIViewController *root = controller.viewIfLoaded.window.rootViewController ?: controller;
    UIViewController *primary = [root isKindOfClass:UISplitViewController.class] ?
        [(UISplitViewController *)root viewControllers].firstObject : root;
    UINavigationController *navigation = [primary isKindOfClass:UINavigationController.class] ?
        (UINavigationController *)primary : primary.navigationController;
    RRAccountsViewController *overview = nil;
    for (UIViewController *screen in navigation.viewControllers) {
        if ([screen isKindOfClass:RRAccountsViewController.class]) {
            overview = (RRAccountsViewController *)screen;
            break;
        }
    }
    RRReaderSetProgress(controller, NSLocalizedString(@"reader.loading", nil));
    [RRAccountStore importLocalOPMLAtURL:URL accountID:accountID completion:^(NSError *error) {
        RRReaderSetProgress(controller, nil);
        if (error) {
            RRReaderShowFeedback(controller, error.localizedDescription);
            return;
        }
        void (^showAccount)(void) = ^{
            if (![overview showAccountWithID:accountID afterImport:YES]) {
                [[RRFeedLoader sharedLoader] refreshLocalAccountAfterImportForAccountID:accountID completion:^(NSError *syncError) {}];
            }
        };
        UIViewController *presenter = root.presentedViewController ? root : (navigation.presentedViewController ? navigation : nil);
        if (presenter) [presenter dismissViewControllerAnimated:YES completion:showAccount];
        else showAccount();
    }];
}

#if DEBUG
+ (UIViewController *)previewFirstAccount
{
    NSDictionary *account = [RRAccountStore visibleAccounts:nil].firstObject;
    return account ? [[RRAccountFeedsViewController alloc] initWithAccount:account] : nil;
}
#endif

- (instancetype)init
{
    return [super initWithStyle:UITableViewStylePlain];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(accountsDidChange:) name:RRReaderAppearanceDidChangeName() object:nil];
    self.title = @"";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    RRApplyAccountCanvas(self);
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 102;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 136)];
    UIImageView *mark = [[UIImageView alloc] initWithImage:RRReaderSymbol(@"rectangle.stack", 38)];
    mark.tintColor = RRReaderAccentColor();
    mark.contentMode = UIViewContentModeCenter;
    mark.translatesAutoresizingMaskIntoConstraints = NO;
    mark.isAccessibilityElement = NO;
    [header addSubview:mark];
    [NSLayoutConstraint activateConstraints:@[
        [mark.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [mark.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
    ]];
    self.tableView.tableHeaderView = header;
    [self.tableView registerClass:RRAccountCardCell.class forCellReuseIdentifier:@"AccountCard"];
    self.navigationController.navigationBar.tintColor = RRReaderAccentColor();
    self.navigationItem.rightBarButtonItem = RRReaderPlainBarItem(@"plus", NSLocalizedString(@"reader.add-account", nil), self, @selector(addAccount));
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(accountsDidChange:) name:RRAccountsDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(accountsDidChange:) name:@"RRMainListNeedUpdate" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(overviewRefreshStateChanged:) name:RRAccountRefreshStateDidChange object:nil];
    [self reloadAccounts];
}

- (void)accountsDidChange:(NSNotification *)notification
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.navigationController.topViewController == self) {
            [self reloadAccountsPreservingRows:[notification.name isEqualToString:@"RRMainListNeedUpdate"]];
        }
    });
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self.navigationController setToolbarHidden:YES animated:animated];
    if (self.navigationController.viewControllers.firstObject == self) {
        self.navigationItem.leftBarButtonItem = RRReaderPlainBarItem(@"gearshape", NSLocalizedString(@"reader.settings", nil), self, @selector(openSettings));
    }
    [self reloadAccounts];
}

- (void)overviewRefreshStateChanged:(NSNotification *)notification
{
    if (!self.viewIfLoaded.window || self.navigationController.topViewController != self) return;
    if (![notification.object isKindOfClass:NSString.class]) return;
    [self updateVisibleAccountCardsForID:notification.object];
}

- (void)updateVisibleAccountCardsForID:(NSString *)accountID
{
    for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) {
        if (indexPath.section != 0 || indexPath.row >= self.accounts.count) continue;
        NSDictionary *account = self.accounts[indexPath.row];
        if (accountID && ![account[@"id"] isEqualToString:accountID]) continue;
        RRAccountCardCell *cell = (RRAccountCardCell *)[self.tableView cellForRowAtIndexPath:indexPath];
        NSString *identifier = [@"reader-account-" stringByAppendingString:account[@"id"] ?: @""];
        if (![cell isKindOfClass:RRAccountCardCell.class] || ![cell.accessibilityIdentifier isEqualToString:identifier]) continue;
        [self updateAccountCard:cell statusForAccount:account];
    }
}

- (void)openSettings
{
    UIViewController *view = [MVPRouter viewForURL:@"rr://setting" withUserInfo:nil];
    RRPresentAccountSheet(self, view);
}

- (void)reloadAccounts
{
    [self reloadAccountsPreservingRows:NO];
}

- (void)reloadAccountsPreservingRows:(BOOL)preserveRows
{
    NSError *error = nil;
    NSArray *accounts = [RRAccountStore visibleAccounts:&error];
    NSString *savedID = [NSUserDefaults.standardUserDefaults stringForKey:@"RRSelectedAccountID"];
    BOOL savedAccountExists = [[accounts valueForKey:@"id"] containsObject:savedID ?: @""];
    NSString *selectedID = savedAccountExists ? savedID : accounts.firstObject[@"id"];
    if (preserveRows && !error && [self.accounts isEqualToArray:accounts] &&
        (self.selectedAccountID == selectedID || [self.selectedAccountID isEqualToString:selectedID])) {
        [self updateVisibleAccountCardsForID:nil];
        return;
    }
    self.accounts = accounts;
    self.selectedAccountID = selectedID;
    [self.tableView reloadData];
    if (!self.accounts.count && !error) {
        UILabel *empty = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 180)];
        empty.text = NSLocalizedString(@"reader.no-accounts-connected-tap-the-plus-button-to-see-your-subscripti", nil);
        empty.textColor = RRReaderMutedColor();
        empty.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
        empty.textAlignment = NSTextAlignmentCenter;
        empty.numberOfLines = 0;
        empty.backgroundColor = RRReaderCanvasColor();
        self.tableView.backgroundView = empty;
    } else {
        self.tableView.backgroundView = RRAccountCanvasView();
    }
    if (error) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.couldnt-load-accounts", nil) message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.ok-2", nil) style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.accounts.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    RRAccountCardCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AccountCard" forIndexPath:indexPath];
    NSDictionary *account = self.accounts[indexPath.row];
    cell.accessibilityIdentifier = [@"reader-account-" stringByAppendingString:account[@"id"] ?: @""];
    BOOL selected = [account[@"id"] isEqualToString:self.selectedAccountID];
    cell.cardView.backgroundColor = selected ? RRReaderSurfaceColor() : RRReaderCanvasColor();
    cell.accessibilityTraits = UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : UIAccessibilityTraitNone);
    NSString *kind = account[@"kind"];
    BOOL isLocal = [kind isEqualToString:@"local"];
    NSString *provider = [RRAccountStore titleForAccount:account];
    NSString *host = [NSURL URLWithString:account[@"baseURL"]].host;
    cell.nameLabel.font = RRReaderFont(UIFontTextStyleHeadline, 17, UIFontWeightMedium);
    cell.detailLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightRegular);
    cell.syncStatusLabel.font = cell.detailLabel.font;
    cell.unreadLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightMedium);
    cell.nameLabel.text = provider;
    cell.detailLabel.text = isLocal ? NSLocalizedString(@"reader.stored-on-this-device", nil) :
        (host.length ? [NSString stringWithFormat:@"%@ · %@", account[@"name"], host] : account[@"name"]);
    NSString *symbol = isLocal ? @"dot.radiowaves.up.forward" : ([kind isEqualToString:@"freshrss"] ? @"dot.radiowaves.left.and.right" : @"square.stack.3d.up.fill");
    cell.serviceIcon.image = [UIImage systemImageNamed:symbol];
    [self updateAccountCard:cell statusForAccount:account];
    return cell;
}

- (void)updateAccountCard:(RRAccountCardCell *)cell statusForAccount:(NSDictionary<NSString *, NSString *> *)account
{
    BOOL isLocal = [account[@"kind"] isEqualToString:@"local"];
    BOOL syncing = [RRFeedLoader.sharedLoader isRefreshingAccountID:account[@"id"]];
    NSDate *lastSync = isLocal ? [RRAccountStore lastLocalRefreshDateForAccountID:account[@"id"]] :
        [RRAccountStore lastSyncDateForAccountID:account[@"id"]];
    BOOL imported = isLocal || [RRAccountStore hasImportedDataForAccountID:account[@"id"]];
    NSString *status;
    if (syncing) {
        status = NSLocalizedString(@"reader.syncing", nil);
    } else if (lastSync) {
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.dateStyle = NSDateFormatterShortStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        formatter.doesRelativeDateFormatting = YES;
        // The original overview format contains a leading newline; the status has its own row now.
        status = [[NSString stringWithFormat:NSLocalizedString(@"reader.last-synced", nil), [formatter stringFromDate:lastSync]] stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
    } else {
        status = !isLocal && imported ? NSLocalizedString(@"reader.sync-time-unavailable", nil) : NSLocalizedString(@"reader.not-yet-synced-2", nil);
    }
    NSPredicate *accountFeeds = [NSPredicate predicateWithFormat:@"account.uuid == %@", account[@"id"]];
    NSArray *feeds = [[RPDataManager sharedManager] getAll:@"EntityFeedInfo" predicate:accountFeeds key:nil value:nil sort:nil asc:YES] ?: @[];
    NSPredicate *unread = [NSPredicate predicateWithFormat:@"feed IN %@ AND readed == NO", feeds];
    NSNumber *count = feeds.count ? [[RPDataManager sharedManager] getCount:@"EntityFeedArticle" predicate:unread key:nil value:nil sort:nil asc:YES] : @0;
    NSString *unreadText = imported ? [NSString stringWithFormat:NSLocalizedString(@"reader.account.unread-count", nil), count ?: @0] : NSLocalizedString(@"reader.unread-count-pending-sync", nil);
    [cell updateSyncStatus:status unreadText:unreadText];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point
{
    NSDictionary<NSString *, NSString *> *account = self.accounts[indexPath.row];
    __weak typeof(self) weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        UIAction *edit = [UIAction actionWithTitle:NSLocalizedString(@"reader.edit-account", nil) image:[UIImage systemImageNamed:@"pencil"] identifier:nil handler:^(__kindof UIAction *action) {
            UIViewController *configuration = [[RRAccountConfigurationViewController alloc] initWithAccount:account];
            RRPresentAccountSheet(weakSelf, configuration);
        }];
        return [UIMenu menuWithChildren:@[edit]];
    }];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *account = self.accounts[indexPath.row];
    self.selectedAccountID = account[@"id"];
    [NSUserDefaults.standardUserDefaults setObject:self.selectedAccountID forKey:@"RRSelectedAccountID"];
    [tableView reloadData];
    [self.navigationController pushViewController:[[RRAccountFeedsViewController alloc] initWithAccount:account] animated:YES];
}

- (BOOL)showAccountWithID:(NSString *)accountID
{
    return [self showAccountWithID:accountID afterImport:NO];
}

- (BOOL)showAccountWithID:(NSString *)accountID afterImport:(BOOL)afterImport
{
    [self reloadAccounts];
    NSDictionary *account = nil;
    for (NSDictionary *entry in self.accounts) {
        if ([entry[@"id"] isEqualToString:accountID]) {
            account = entry;
            break;
        }
    }
    UINavigationController *navigation = self.navigationController;
    NSUInteger overviewIndex = [navigation.viewControllers indexOfObjectIdenticalTo:self];
    if (!account || !navigation || overviewIndex == NSNotFound) return NO;

    self.selectedAccountID = accountID;
    [NSUserDefaults.standardUserDefaults setObject:accountID forKey:@"RRSelectedAccountID"];
    RRAccountFeedsViewController *detail = [[RRAccountFeedsViewController alloc] initWithAccount:account];
    detail.refreshOnFirstAppearance = YES;
    detail.refreshAfterImport = afterImport;
    NSArray *base = [navigation.viewControllers subarrayWithRange:NSMakeRange(0, overviewIndex + 1)];
    [navigation setViewControllers:[base arrayByAddingObject:detail] animated:YES];
    return YES;
}

- (void)addAccount
{
    if (self.presentedViewController) return;
    __weak typeof(self) weakSelf = self;
    RRAddAccountViewController *picker = [[RRAddAccountViewController alloc] initWithAccountSelected:^(NSString *accountID) {
        [weakSelf dismissViewControllerAnimated:YES completion:^{
            if (accountID.length) [weakSelf showAccountWithID:accountID];
            else [weakSelf reloadAccounts];
        }];
    }];
    RRPresentAccountSheet(self, picker);
}

@end

@interface RRAccountFeedsViewController ()
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *account;
@property (nonatomic, copy) NSArray<NSArray<EntityFeedInfo *> *> *sections;
@property (nonatomic, copy) NSArray<NSString *> *sectionTitles;
@property (nonatomic, copy) NSArray<NSString *> *sectionKeys;
@property (nonatomic, copy) NSArray<NSNumber *> *sectionArticleCounts;
@property (nonatomic) RRArticleFilter articleFilter;
@property (nonatomic, strong) UILabel *collectionTitle;
@property (nonatomic, strong) NSMutableSet<NSString *> *expandedFolders;
@property (nonatomic, strong) UILabel *accountSubtitle;
@property (nonatomic, strong) UIButton *retryRefreshButton;
@property (nonatomic, strong) NSError *refreshError;
@property (nonatomic, strong) UILabel *allCount;
@property (nonatomic, strong) UIButton *allArticlesButton;
@property (nonatomic, strong) UIButton *readArticlesButton;
@property (nonatomic, strong) UIButton *readLaterButton;
@property (nonatomic, copy) NSString *lastOpenedCollection;
@property (nonatomic, strong) NSManagedObjectID *lastOpenedFeed;
@property (nonatomic, copy) NSString *lastOpenedFeedSection;
@property (nonatomic, assign) BOOL hasCompletedSync;
@property (nonatomic, assign) BOOL refreshing;
@property (nonatomic, strong) RRAccountPullRefresh *accountRefresh;
@property (nonatomic, strong) UIToolbarAppearance *previousToolbarAppearance;
@property (nonatomic, strong) UIToolbarAppearance *previousToolbarScrollAppearance;
@property (nonatomic, strong) UIPanGestureRecognizer *accountBackGesture;
@end

@implementation RRAccountFeedsViewController

- (instancetype)initWithAccount:(NSDictionary<NSString *,NSString *> *)account
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) _account = account.copy;
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.articleFilter = RRArticleFilterAll;
    NSString *host = [NSURL URLWithString:self.account[@"baseURL"]].host;
    self.title = @"";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    RRApplyAccountCanvas(self);
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.alwaysBounceVertical = YES;
    self.expandedFolders = [NSMutableSet setWithObject:@"ungrouped"];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 56;
    self.tableView.sectionHeaderTopPadding = 0;
    __weak typeof(self) weakSelf = self;
    self.accountRefresh = [[RRAccountPullRefresh alloc] initWithScrollView:self.tableView refresh:^{
        [weakSelf refreshAccount];
    }];
    self.navigationItem.titleView = self.accountRefresh.indicator;
    [self.tableView registerClass:RRAccountFeedCell.class forCellReuseIdentifier:@"AccountFeed"];
    self.navigationController.navigationBar.tintColor = RRReaderAccentColor();
    [self makeAccountHeaderWithHost:host];
    self.navigationItem.leftBarButtonItem = RRReaderPlainBarItem(@"chevron.backward", NSLocalizedString(@"reader.back", nil), self, @selector(backToAccounts));
    self.navigationItem.rightBarButtonItem = RRReaderPlainBarItem(@"plus", NSLocalizedString(@"reader.add-subscription-to-this-account", nil), self, @selector(addFeed));
    self.accountBackGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleAccountBackGesture:)];
    self.accountBackGesture.delegate = self;
    self.accountBackGesture.maximumNumberOfTouches = 1;
    [self.tableView addGestureRecognizer:self.accountBackGesture];
    [self.tableView.panGestureRecognizer requireGestureRecognizerToFail:self.accountBackGesture];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadFeeds) name:@"RRMainListNeedUpdate" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reloadFeeds) name:RRReaderAppearanceDidChangeName() object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(accountRefreshStateChanged:) name:RRAccountRefreshStateDidChange object:nil];
    [self makeFilterToolbar];
    [self reloadFeeds];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    UIToolbar *toolbar = self.navigationController.toolbar;
    self.previousToolbarAppearance = toolbar.standardAppearance;
    self.previousToolbarScrollAppearance = toolbar.scrollEdgeAppearance;
    UIToolbarAppearance *appearance = [UIToolbarAppearance new];
    [appearance configureWithOpaqueBackground];
    appearance.backgroundColor = RRReaderCanvasColor();
    appearance.shadowColor = UIColor.clearColor;
    toolbar.standardAppearance = appearance;
    toolbar.scrollEdgeAppearance = appearance;
    [self.navigationController setToolbarHidden:NO animated:animated];
    [self.accountRefresh setRefreshing:self.refreshing || [RRFeedLoader.sharedLoader isRefreshingAccountID:self.account[@"id"]]];
    [self reloadFeeds];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    UIToolbar *toolbar = self.navigationController.toolbar;
    if (self.previousToolbarAppearance) toolbar.standardAppearance = self.previousToolbarAppearance;
    toolbar.scrollEdgeAppearance = self.previousToolbarScrollAppearance;
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    if (!self.refreshOnFirstAppearance) return;
    self.refreshOnFirstAppearance = NO;
    if (!RRReaderUITestMode() && (self.refreshAfterImport || ![RRFeedLoader.sharedLoader isRefreshingAccountID:self.account[@"id"]])) {
        [self refreshAccount];
    }
}

- (void)accountRefreshStateChanged:(NSNotification *)note
{
    if (![note.object isEqual:self.account[@"id"]]) return;
    BOOL active = [[RRFeedLoader sharedLoader] isRefreshingAccountID:self.account[@"id"]];
    [self.accountRefresh setRefreshing:active || self.refreshing];
    if (active) self.accountSubtitle.text = NSLocalizedString(@"reader.syncing", nil);
    else if (!self.refreshing) [self reloadFeeds];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    [self sizeAccountHeader];
}

- (void)sizeAccountHeader
{
    UIView *header = self.tableView.tableHeaderView;
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (!header || width <= 0) return;
    CGSize size = [header systemLayoutSizeFittingSize:CGSizeMake(width, 0)
                     withHorizontalFittingPriority:UILayoutPriorityRequired
                           verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    CGFloat height = ceil(size.height);
    if (CGRectGetWidth(header.frame) == width && CGRectGetHeight(header.frame) == height) return;
    header.frame = CGRectMake(0, 0, width, height);
    self.tableView.tableHeaderView = header;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)reloadFeeds
{
    self.hasCompletedSync = [self.account[@"kind"] isEqualToString:@"local"];
    NSPredicate *predicate = [NSPredicate predicateWithFormat:@"account.uuid == %@", self.account[@"id"]];
    NSArray<EntityFeedInfo *> *feeds = [[RPDataManager sharedManager] getAll:@"EntityFeedInfo" predicate:predicate key:nil value:nil sort:@"sort" asc:YES] ?: @[];
    NSArray<EntityHub *> *hubs = [[RPDataManager sharedManager] getAll:@"EntityHub" predicate:predicate key:nil value:nil sort:@"sort" asc:YES] ?: @[];
    NSMutableArray<NSArray<EntityFeedInfo *> *> *sections = [NSMutableArray array];
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    NSMutableArray<NSNumber *> *articleCounts = [NSMutableArray array];
    NSArray<EntityFeedInfo *> *visibleFeeds = feeds;
    if (self.articleFilter != RRArticleFilterAll) {
        NSPredicate *containsMatches = self.articleFilter == RRArticleFilterStarred
            ? [NSPredicate predicateWithFormat:@"SUBQUERY(articles, $article, $article.liked == YES).@count > 0"]
            : [NSPredicate predicateWithFormat:@"SUBQUERY(articles, $article, $article.readed == NO).@count > 0"];
        NSPredicate *scope = [NSCompoundPredicate andPredicateWithSubpredicates:@[predicate, containsMatches]];
        visibleFeeds = [[RPDataManager sharedManager] getAll:@"EntityFeedInfo" predicate:scope key:nil value:nil sort:@"sort" asc:YES] ?: @[];
    }
    for (EntityHub *hub in hubs) {
        NSArray<EntityFeedInfo *> *members = [visibleFeeds filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(EntityFeedInfo *feed, NSDictionary *bindings) {
            return [feed.hub containsObject:hub];
        }]];
        if (!members.count && self.articleFilter != RRArticleFilterAll) continue;
        [sections addObject:members];
        [titles addObject:hub.title ?: NSLocalizedString(@"reader.folders", nil)];
        [keys addObject:hub.uuid ?: [NSString stringWithFormat:@"folder-%lu", (unsigned long)keys.count]];
        [articleCounts addObject:[self articleCountForFeeds:members]];
    }
    NSArray<EntityFeedInfo *> *ungrouped = [visibleFeeds filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(EntityFeedInfo *feed, NSDictionary *bindings) {
        return feed.hub.count == 0;
    }]];
    if (ungrouped.count) {
        [sections addObject:ungrouped];
        [titles addObject:NSLocalizedString(@"reader.unfiled-feeds", nil)];
        [keys addObject:@"ungrouped"];
        [articleCounts addObject:[self articleCountForFeeds:ungrouped]];
    }
    self.sections = sections.copy;
    self.sectionTitles = titles.copy;
    self.sectionKeys = keys.copy;
    self.sectionArticleCounts = articleCounts.copy;
    if (!feeds.count && !hubs.count && self.articleFilter == RRArticleFilterAll) {
        UIView *empty = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 88)];
        UILabel *message = [[UILabel alloc] init];
        message.translatesAutoresizingMaskIntoConstraints = NO;
        if (self.refreshing) {
            message.text = NSLocalizedString(@"reader.updating-subscriptions", nil);
        } else if (self.refreshError) {
            message.text = NSLocalizedString(@"reader.subscriptions-havent-loaded-yet-try-syncing-again", nil);
        } else {
            message.text = NSLocalizedString(@"reader.no-feeds-yet-tap-the-plus-button-to-add-one-or-pull-down-to-sync", nil);
        }
        message.font = RRReaderFont(UIFontTextStyleSubheadline, 14, UIFontWeightRegular);
        message.textColor = RRReaderMutedColor();
        message.numberOfLines = 0;
        [empty addSubview:message];
        [NSLayoutConstraint activateConstraints:@[
            [message.leadingAnchor constraintEqualToAnchor:empty.leadingAnchor constant:28],
            [message.trailingAnchor constraintEqualToAnchor:empty.trailingAnchor constant:-28],
            [message.topAnchor constraintEqualToAnchor:empty.topAnchor constant:16]
        ]];
        self.tableView.tableFooterView = empty;
    } else {
        self.tableView.tableFooterView = nil;
    }
    NSNumber *count = [self articleCountForFeeds:feeds];
    if (self.articleFilter == RRArticleFilterStarred) {
        NSPredicate *retained = [NSPredicate predicateWithFormat:@"feed == nil AND retainedAccountID == %@ AND liked == YES", self.account[@"id"]];
        NSNumber *saved = [[RPDataManager sharedManager] getCount:@"EntityFeedArticle" predicate:retained key:nil value:nil sort:nil asc:YES];
        count = @(count.unsignedIntegerValue + saved.unsignedIntegerValue);
    }
    self.collectionTitle.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightSemibold);
    self.allCount.font = RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightMedium);
    self.accountSubtitle.font = RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightRegular);
    self.allCount.text = self.articleFilter == RRArticleFilterAll
        ? (count.integerValue ? [self filterCountDescription:count] : @"")
        : (count.integerValue ? count.stringValue : NSLocalizedString(@"reader.account.no-matching-articles", nil));
    BOOL local = [self.account[@"kind"] isEqualToString:@"local"];
    NSDate *lastSync = local ? [RRAccountStore lastLocalRefreshDateForAccountID:self.account[@"id"]] : [RRAccountStore lastSyncDateForAccountID:self.account[@"id"]];
    self.hasCompletedSync = local || [RRAccountStore hasImportedDataForAccountID:self.account[@"id"]];
    if (self.refreshing || [[RRFeedLoader sharedLoader] isRefreshingAccountID:self.account[@"id"]]) {
        self.accountSubtitle.text = NSLocalizedString(@"reader.syncing", nil);
    } else if (lastSync) {
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.dateStyle = NSDateFormatterShortStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        formatter.doesRelativeDateFormatting = YES;
        self.accountSubtitle.text = [NSString stringWithFormat:NSLocalizedString(@"reader.last-synced-2", nil), [formatter stringFromDate:lastSync]];
    } else {
        self.accountSubtitle.text = local ? NSLocalizedString(@"reader.stored-on-this-device", nil) : (self.hasCompletedSync ? NSLocalizedString(@"reader.sync-time-unavailable", nil) : NSLocalizedString(@"reader.not-yet-synced-2", nil));
    }
    if (!RRReaderShowsFilterCount(self.articleFilter) && count.integerValue) self.allCount.text = @"";
    if (!self.hasCompletedSync) self.allCount.text = NSLocalizedString(@"reader.account.sync-pending", nil);
    self.allArticlesButton.accessibilityHint = self.allCount.text;
    self.retryRefreshButton.hidden = self.refreshing || !self.refreshError;
    [self.retryRefreshButton setTitle:self.refreshError ? [self refreshRetryTitleForError:self.refreshError] : nil forState:UIControlStateNormal];
    [self sizeAccountHeader];
    [self.tableView reloadData];
}

- (NSNumber *)articleCountForFeeds:(NSArray<EntityFeedInfo *> *)feeds
{
    if (!feeds.count) return @0;
    NSPredicate *matches = self.articleFilter == RRArticleFilterStarred
        ? [NSPredicate predicateWithFormat:@"feed IN %@ AND liked == YES", feeds]
        : [NSPredicate predicateWithFormat:@"feed IN %@ AND readed == NO", feeds];
    return [[RPDataManager sharedManager] getCount:@"EntityFeedArticle" predicate:matches key:nil value:nil sort:nil asc:YES] ?: @0;
}

- (NSString *)filterCountDescription:(NSNumber *)count
{
    NSString *key = self.articleFilter == RRArticleFilterStarred ? @"reader.list.starred-count" : @"reader.list.unread-count";
    return [NSString localizedStringWithFormat:NSLocalizedString(key, nil), count];
}

- (void)makeFilterToolbar
{
    self.toolbarItems = @[
        [UIBarButtonItem flexibleSpaceItem],
        RRReaderArticleFilterItem(self.articleFilter, self, @selector(selectCategoryFilter:)),
        [UIBarButtonItem flexibleSpaceItem],
    ];
}

- (void)selectCategoryFilter:(UIButton *)button
{
    RRArticleFilter filter = (RRArticleFilter)button.tag;
    if (self.articleFilter == filter) return;
    self.articleFilter = filter;
    NSArray<NSString *> *titles = @[NSLocalizedString(@"reader.starred-articles", nil),
                                    NSLocalizedString(@"reader.unread-articles", nil),
                                    NSLocalizedString(@"reader.all-articles", nil)];
    self.collectionTitle.text = titles[filter];
    self.allArticlesButton.accessibilityLabel = titles[filter];
    self.readArticlesButton.hidden = filter != RRArticleFilterAll;
    self.readLaterButton.hidden = filter != RRArticleFilterAll;
    self.lastOpenedCollection = nil;
    self.lastOpenedFeed = nil;
    [self makeFilterToolbar];
    [self reloadFeeds];
    [self updateLastOpenedAppearance];
}

- (void)backToAccounts
{
    if (self.navigationController.topViewController == self) {
        [self.navigationController popViewControllerAnimated:YES];
    }
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer
{
    if (gestureRecognizer != self.accountBackGesture) return YES;
    if (self.presentedViewController || self.navigationController.transitionCoordinator ||
        self.navigationController.topViewController != self || self.navigationController.viewControllers.count < 2) return NO;
    UIPanGestureRecognizer *gesture = self.accountBackGesture;
    CGPoint travel = [gesture translationInView:self.tableView];
    CGPoint velocity = [gesture velocityInView:self.tableView];
    CGFloat startX = [gesture locationInView:self.tableView].x - travel.x - CGRectGetMinX(self.tableView.bounds);
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    return (startX <= 28 && velocity.x > fabs(velocity.y)) ||
           (startX >= width - 28 && -velocity.x > fabs(velocity.y));
}

- (void)handleAccountBackGesture:(UIPanGestureRecognizer *)gesture
{
    if (gesture.state != UIGestureRecognizerStateEnded || self.presentedViewController ||
        self.navigationController.transitionCoordinator) return;
    CGPoint travel = [gesture translationInView:self.tableView];
    CGFloat startX = [gesture locationInView:self.tableView].x - travel.x;
    CGFloat distance = startX < CGRectGetMidX(self.tableView.bounds) ? travel.x : -travel.x;
    if (distance >= 60 && distance > fabs(travel.y)) [self backToAccounts];
}

- (void)makeAccountHeaderWithHost:(NSString *)host
{
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 204)];
    UILabel *name = [[UILabel alloc] init];
    name.translatesAutoresizingMaskIntoConstraints = NO;
    name.text = [RRAccountStore titleForAccount:self.account];
    name.accessibilityCustomActions = @[[self.accountRefresh accessibilityAction]];
    name.font = RRReaderFont(UIFontTextStyleTitle1, 27, UIFontWeightSemibold);
    name.textColor = RRReaderTextColor();
    name.adjustsFontForContentSizeCategory = YES;
    self.accountSubtitle = [[RRAccountSyncStatusLabel alloc] initWithFrame:CGRectZero];
    self.accountSubtitle.translatesAutoresizingMaskIntoConstraints = NO;
    self.accountSubtitle.text = host ?: NSLocalizedString(@"reader.stored-on-this-device", nil);
    self.accountSubtitle.font = RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightRegular);
    self.accountSubtitle.textColor = RRReaderMutedColor();
    self.accountSubtitle.adjustsFontForContentSizeCategory = YES;
    self.accountSubtitle.textAlignment = NSTextAlignmentCenter;
    self.retryRefreshButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.retryRefreshButton.tintColor = RRReaderAccentColor();
    self.retryRefreshButton.titleLabel.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightSemibold);
    self.retryRefreshButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    self.retryRefreshButton.titleLabel.numberOfLines = 0;
    self.retryRefreshButton.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.retryRefreshButton.accessibilityIdentifier = @"reader-account-retry";
    self.retryRefreshButton.hidden = YES;
    [self.retryRefreshButton addTarget:self action:@selector(retryRefresh) forControlEvents:UIControlEventTouchUpInside];
    NSLayoutConstraint *retryHeight = [self.retryRefreshButton.heightAnchor constraintGreaterThanOrEqualToConstant:44];
    retryHeight.priority = UILayoutPriorityRequired - 1;
    retryHeight.active = YES;
    UIStackView *status = [[UIStackView alloc] initWithArrangedSubviews:@[self.accountSubtitle, self.retryRefreshButton]];
    status.translatesAutoresizingMaskIntoConstraints = NO;
    status.axis = UILayoutConstraintAxisVertical;
    UIView *rule = [[UIView alloc] init];
    rule.translatesAutoresizingMaskIntoConstraints = NO;
    rule.backgroundColor = [RRReaderMutedColor() colorWithAlphaComponent:0.2];
    self.allCount = [[UILabel alloc] init];
    self.allCount.textColor = RRReaderMutedColor();
    self.allCount.font = RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightMedium);
    self.allCount.adjustsFontForContentSizeCategory = YES;
    self.collectionTitle = [UILabel new];
    self.collectionTitle.text = NSLocalizedString(@"reader.all-articles", nil);
    UIButton *all = [self accountRowWithLabel:self.collectionTitle icon:nil count:self.allCount action:@selector(openCurrentCollection)];
    UIButton *archive = [self accountRowWithTitle:NSLocalizedString(@"reader.read-articles", nil)
                                            icon:RRReaderSymbol(@"archivebox", 13) count:nil action:@selector(openReadItems)];
    UIButton *later = [self accountRowWithTitle:NSLocalizedString(@"reader.read-later", nil)
                                          icon:RRReaderSymbol(@"bookmark", 13) count:nil action:@selector(openReadLaterItems)];
    all.accessibilityIdentifier = @"reader-collection-current";
    archive.accessibilityIdentifier = @"reader-collection-read";
    later.accessibilityIdentifier = @"reader-collection-later";
    self.allArticlesButton = all;
    self.readArticlesButton = archive;
    self.readLaterButton = later;
    all.layer.cornerRadius = 9;
    archive.layer.cornerRadius = 9;
    later.layer.cornerRadius = 9;
    [self updateLastOpenedAppearance];
    [header addSubview:name];
    [header addSubview:status];
    [header addSubview:rule];
    UIStackView *collections = [[UIStackView alloc] initWithArrangedSubviews:@[all, archive, later]];
    collections.axis = UILayoutConstraintAxisVertical;
    collections.translatesAutoresizingMaskIntoConstraints = NO;
    [collections setCustomSpacing:8 afterView:all];
    [header addSubview:collections];
    NSLayoutConstraint *archiveHeight = [archive.heightAnchor constraintEqualToConstant:44];
    NSLayoutConstraint *laterHeight = [later.heightAnchor constraintEqualToConstant:44];
    archiveHeight.priority = UILayoutPriorityRequired - 1;
    laterHeight.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [name.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [name.leadingAnchor constraintGreaterThanOrEqualToAnchor:header.leadingAnchor constant:20],
        [name.trailingAnchor constraintLessThanOrEqualToAnchor:header.trailingAnchor constant:-20],
        [name.topAnchor constraintEqualToAnchor:header.topAnchor constant:16],
        [status.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20],
        [status.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20],
        [status.topAnchor constraintEqualToAnchor:name.bottomAnchor constant:5],
        [rule.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [rule.topAnchor constraintEqualToAnchor:status.bottomAnchor constant:14],
        [rule.widthAnchor constraintEqualToConstant:160],
        [rule.heightAnchor constraintEqualToConstant:1],
        [collections.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:RRAccountRowMargin],
        [collections.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-RRAccountRowMargin],
        [collections.topAnchor constraintEqualToAnchor:rule.bottomAnchor constant:18],
        [all.heightAnchor constraintEqualToConstant:46],
        archiveHeight,
        laterHeight,
        [collections.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-8]
    ]];
    self.tableView.tableHeaderView = header;
}

- (UIButton *)accountRowWithTitle:(NSString *)title icon:(UIImage *)icon count:(UILabel *)count action:(SEL)action
{
    UILabel *label = [UILabel new];
    label.text = title;
    return [self accountRowWithLabel:label icon:icon count:count action:action];
}

- (UIButton *)accountRowWithLabel:(UILabel *)label icon:(UIImage *)icon count:(UILabel *)count action:(SEL)action
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.accessibilityLabel = label.text;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];

    label.font = RRReaderFont(UIFontTextStyleBody, 16, icon ? UIFontWeightRegular : UIFontWeightSemibold);
    label.textColor = RRReaderTextColor();
    label.adjustsFontForContentSizeCategory = YES;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[label]];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    content.userInteractionEnabled = NO;
    content.alignment = UIStackViewAlignmentCenter;
    content.spacing = 10;
    if (icon) {
        UIImageView *symbol = [[UIImageView alloc] initWithImage:icon];
        symbol.contentMode = UIViewContentModeCenter;
        symbol.tintColor = RRReaderTextColor();
        [content insertArrangedSubview:symbol atIndex:0];
        [symbol.widthAnchor constraintEqualToConstant:20].active = YES;
    }
    if (count) {
        [count setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [count setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [content addArrangedSubview:count];
    }
    [button addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:RRAccountRowPadding],
        [content.trailingAnchor constraintEqualToAnchor:button.trailingAnchor constant:-RRAccountRowPadding],
        [content.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
    ]];
    return button;
}

- (void)openCurrentCollection
{
    if (self.articleFilter == RRArticleFilterStarred) [self openStarredItems];
    else if (self.articleFilter == RRArticleFilterUnread) [self openUnreadItems];
    else [self openAccountArticlesReadOnly:NO];
}
- (void)openReadItems { [self openAccountArticlesReadOnly:YES]; }
- (void)openStarredItems { [self openAccountArticlesWithTitle:NSLocalizedString(@"reader.starred-articles", nil) key:@"account-starred" unread:NO read:NO starred:YES]; }
- (void)openUnreadItems { [self openAccountArticlesWithTitle:NSLocalizedString(@"reader.unread-articles", nil) key:@"account-unread" unread:YES read:NO starred:NO]; }

- (void)openReadLaterItems
{
    RRFeedInfoListOtherModel *model = GetRRFeedInfoListOtherModel(NSLocalizedString(@"reader.read-later", nil), @"", @"", @"account-readlater");
    RRReadStyle *style = [[RRReadStyle alloc] init];
    style.title = model.title;
    style.accountID = self.account[@"id"];
    style.readlater = YES;
    [self openArticleListWithModel:model style:style];
}

- (void)openAccountArticlesReadOnly:(BOOL)readOnly
{
    [self openAccountArticlesWithTitle:readOnly ? NSLocalizedString(@"reader.read-articles", nil) : NSLocalizedString(@"reader.all-articles", nil) key:readOnly ? @"account-read" : @"account-all" unread:NO read:readOnly starred:NO];
}

- (void)openAccountArticlesWithTitle:(NSString *)title key:(NSString *)key unread:(BOOL)unread read:(BOOL)read starred:(BOOL)starred
{
    RRFeedInfoListOtherModel *model = GetRRFeedInfoListOtherModel(title, @"", @"", key);
    RRReadStyle *style = [[RRReadStyle alloc] init];
    style.title = model.title;
    style.accountID = self.account[@"id"];
    style.onlyUnread = unread;
    style.onlyReaded = read;
    style.liked = starred;
    [self openArticleListWithModel:model style:style];
}

- (void)openArticleListWithModel:(RRFeedInfoListOtherModel *)model style:(RRReadStyle *)style
{
    model.readStyle = style;
    UIViewController *view = [MVPRouter viewForURL:@"rr://list" withUserInfo:@{@"model": model}];
    if (!view) return;
    self.lastOpenedCollection = model.key;
    self.lastOpenedFeed = nil;
    self.lastOpenedFeedSection = nil;
    [self updateLastOpenedAppearance];
    [self makeFilterToolbar];
    [self.navigationController pushViewController:view animated:YES];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return [self.expandedFolders containsObject:self.sectionKeys[section]] ? self.sections[section].count : 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    return nil;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section
{
    UIView *header = [[UIView alloc] init];
    header.backgroundColor = RRReaderCanvasColor();
    UILabel *groupTitle = nil;
    if (section == 0) {
        groupTitle = [[UILabel alloc] init];
        groupTitle.translatesAutoresizingMaskIntoConstraints = NO;
        groupTitle.text = [self.sectionKeys.firstObject isEqualToString:@"ungrouped"] ? NSLocalizedString(@"reader.feeds", nil) : NSLocalizedString(@"reader.folders", nil);
        groupTitle.font = RRReaderFont(UIFontTextStyleHeadline, 17, UIFontWeightSemibold);
        groupTitle.textColor = RRReaderTextColor();
        [header addSubview:groupTitle];
    }
    BOOL expanded = [self.expandedFolders containsObject:self.sectionKeys[section]];
    NSNumber *unreadCount = self.sectionArticleCounts[section];
    UILabel *count = [[UILabel alloc] init];
    count.text = self.hasCompletedSync ? (RRReaderShowsFilterCount(self.articleFilter) && unreadCount.integerValue ? unreadCount.stringValue : @"") : @"—";
    count.font = RRReaderFont(UIFontTextStyleSubheadline, 14, UIFontWeightRegular);
    count.textColor = RRReaderMutedColor();
    count.adjustsFontForContentSizeCategory = YES;
    UIImage *chevron = RRReaderSymbol(expanded ? @"chevron.down" : @"chevron.forward", 10);
    UIButton *folder = [self accountRowWithTitle:self.sectionTitles[section] icon:chevron count:count action:@selector(toggleFolder:)];
    folder.tag = section;
    if (![self.sectionKeys[section] isEqualToString:@"ungrouped"]) {
        // Use the same native lift, highlight and haptic response as feed-cell context menus.
        [folder addInteraction:[[UIContextMenuInteraction alloc] initWithDelegate:self]];
        __weak typeof(self) weakSelf = self;
        NSInteger selectedSection = section;
        UIAccessibilityCustomAction *editAction = [[UIAccessibilityCustomAction alloc]
            initWithName:NSLocalizedString(@"reader.folder.edit", nil) actionHandler:^BOOL(UIAccessibilityCustomAction *action) {
                [weakSelf showFolderEditorForSection:selectedSection];
                return YES;
            }];
        folder.accessibilityCustomActions = @[editAction];
    }
    NSString *unreadStatus = self.hasCompletedSync ? (RRReaderShowsFilterCount(self.articleFilter) ? [self filterCountDescription:unreadCount] : @"") : NSLocalizedString(@"reader.unread-count-pending-sync", nil);
    folder.accessibilityLabel = [NSString stringWithFormat:NSLocalizedString(@"reader.accessibility.triplet", nil), self.sectionTitles[section], unreadStatus, expanded ? NSLocalizedString(@"reader.expanded", nil) : NSLocalizedString(@"reader.collapsed", nil)];
    [header addSubview:folder];
    [NSLayoutConstraint activateConstraints:@[
        [folder.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:RRAccountRowMargin],
        [folder.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-RRAccountRowMargin],
        [folder.bottomAnchor constraintEqualToAnchor:header.bottomAnchor],
    ]];
    if (groupTitle) {
        [NSLayoutConstraint activateConstraints:@[
            [groupTitle.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:RRAccountRowMargin + RRAccountRowPadding],
            [groupTitle.topAnchor constraintEqualToAnchor:header.topAnchor constant:2],
            [folder.topAnchor constraintEqualToAnchor:groupTitle.bottomAnchor constant:8]
        ]];
    } else {
        [folder.topAnchor constraintEqualToAnchor:header.topAnchor].active = YES;
    }
    return header;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section { return section == 0 ? 78 : 44; }
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section { return CGFLOAT_MIN; }

- (void)toggleFolder:(UIButton *)sender
{
    NSString *key = self.sectionKeys[sender.tag];
    if ([self.expandedFolders containsObject:key]) [self.expandedFolders removeObject:key];
    else [self.expandedFolders addObject:key];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:sender.tag] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
                       configurationForMenuAtLocation:(CGPoint)location
{
    UIButton *button = (UIButton *)interaction.view;
    if (![button isKindOfClass:UIButton.class]) return nil;
    NSInteger section = button.tag;
    if (section < 0 || section >= (NSInteger)self.sectionKeys.count) return nil;
    NSString *folderKey = self.sectionKeys[section];
    if ([folderKey isEqualToString:@"ungrouped"]) return nil;

    __weak typeof(self) weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:folderKey previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        UIAction *edit = [UIAction actionWithTitle:NSLocalizedString(@"reader.folder.edit", nil)
            image:[UIImage systemImageNamed:@"pencil"] identifier:nil handler:^(__kindof UIAction *action) {
                // Resolve the key again: a refresh may have reordered sections while the menu is open.
                dispatch_async(dispatch_get_main_queue(), ^{
                    NSUInteger currentSection = [weakSelf.sectionKeys indexOfObject:folderKey];
                    if (currentSection != NSNotFound) [weakSelf showFolderEditorForSection:(NSInteger)currentSection];
                });
            }];
        return [UIMenu menuWithChildren:@[edit]];
    }];
}

- (void)showFolderEditorForSection:(NSInteger)section
{
    if (section < 0 || section >= (NSInteger)self.sectionKeys.count || self.presentedViewController) return;
    NSString *folderKey = self.sectionKeys[section];
    if ([folderKey isEqualToString:@"ungrouped"]) return;
    NSString *accountID = self.account[@"id"];
    NSPredicate *predicate = [NSPredicate predicateWithFormat:@"account.uuid == %@ AND uuid == %@", accountID, folderKey];
    NSArray<EntityHub *> *hubs = [[RPDataManager sharedManager] getAll:@"EntityHub" predicate:predicate key:nil value:nil sort:nil asc:YES] ?: @[];
    if (hubs.count != 1) return;
    EntityHub *hub = hubs.firstObject;
    NSArray<EntityFeedInfo *> *members = [[hub.infos allObjects] sortedArrayUsingComparator:^NSComparisonResult(EntityFeedInfo *a, EntityFeedInfo *b) {
        return [(a.title ?: @"") localizedStandardCompare:(b.title ?: @"")];
    }];
    RRFolderEditor *editor = [[RRFolderEditor alloc] initWithStyle:UITableViewStyleInsetGrouped];
    editor.folderName = hub.title ?: @"";
    editor.feeds = members;
    editor.freshRSS = [self.account[@"kind"] isEqualToString:@"freshrss"];
    __weak typeof(self) weakSelf = self;
    NSString *currentName = editor.folderName;
    NSManagedObjectID *folderID = hub.objectID;
    editor.renameFolder = ^(NSString *newName) {
        [weakSelf changeFolderID:folderID key:folderKey oldName:currentName newName:newName];
    };
    editor.deleteFolder = ^{
        [weakSelf changeFolderID:folderID key:folderKey oldName:currentName newName:nil];
    };
    editor.openFeed = ^(EntityFeedInfo *feed) { [weakSelf editFolderForFeed:feed]; };
    RRPresentAccountSheet(self, editor);
}

- (void)changeFolderID:(NSManagedObjectID *)folderID key:(NSString *)folderKey oldName:(NSString *)oldName newName:(NSString *)newName
{
    NSString *accountID = self.account[@"id"];
    NSString *kind = self.account[@"kind"];
    NSString *operationID = [NSString stringWithFormat:@"%@:%@", accountID, folderKey];
    static NSMutableSet<NSString *> *active;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ active = [NSMutableSet set]; });
    if ([active containsObject:operationID]) return;
    NSPredicate *folderPredicate = [NSPredicate predicateWithFormat:@"account.uuid == %@ AND uuid == %@", accountID, folderKey];
    NSArray<EntityHub *> *hubs = [[RPDataManager sharedManager] getAll:@"EntityHub" predicate:folderPredicate key:nil value:nil sort:nil asc:YES] ?: @[];
    if (hubs.count != 1 || ![hubs.firstObject.title isEqualToString:oldName]) {
        [self showFolderError:[NSError errorWithDomain:@"RRFolderEdit" code:2 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.couldnt-complete-the-action", nil)}]];
        return;
    }
    if (newName) {
        NSPredicate *accountPredicate = [NSPredicate predicateWithFormat:@"account.uuid == %@", accountID];
        NSArray<EntityHub *> *all = [[RPDataManager sharedManager] getAll:@"EntityHub" predicate:accountPredicate key:nil value:nil sort:nil asc:YES] ?: @[];
        for (EntityHub *other in all) {
            if (![other.uuid isEqualToString:folderKey] && other.title.length && [other.title caseInsensitiveCompare:newName] == NSOrderedSame) {
                [self showFolderError:[NSError errorWithDomain:@"RRFolderEdit" code:3 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.folder.duplicate", nil)}]];
                return;
            }
        }
    }
    [active addObject:operationID];
    void (^finished)(NSError *) = ^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [active removeObject:operationID];
            if (!error) {
                [self.expandedFolders removeObject:folderKey];
                [[NSNotificationCenter defaultCenter] postNotificationName:@"RRMainListNeedUpdate" object:nil];
            } else if (self.viewIfLoaded.window) {
                NSString *message = [kind isEqualToString:@"local"] ? error.localizedDescription :
                    [NSString stringWithFormat:@"%@\n%@", error.localizedDescription, NSLocalizedString(@"reader.subscription.partial", nil)];
                [self showFolderError:[NSError errorWithDomain:error.domain code:error.code userInfo:@{NSLocalizedDescriptionKey:message}]];
            }
        });
    };
    if ([kind isEqualToString:@"local"]) {
        [[RRFeedLoader sharedLoader] performAfterLocalRefresh:^{
            NSError *error = nil;
            if (newName) [RRAccountStore renameLocalFolderID:folderID accountID:accountID title:newName error:&error];
            else [RRAccountStore deleteLocalFolderID:folderID accountID:accountID error:&error];
            finished(error);
        }];
    } else if ([kind isEqualToString:@"freshrss"]) {
        if (newName) [RRFreshRSSService renameFolder:oldName to:newName accountID:accountID completion:finished];
        else [RRFreshRSSService deleteFolder:oldName accountID:accountID completion:finished];
    } else if ([kind isEqualToString:@"feedbin"]) {
        if (newName) [RRFeedbinService renameFolder:oldName to:newName accountID:accountID completion:finished];
        else [RRFeedbinService deleteFolder:oldName accountID:accountID completion:finished];
    } else {
        finished([NSError errorWithDomain:@"RRFolderEdit" code:4 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.account-unavailable", nil)}]);
    }
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    RRAccountFeedCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AccountFeed" forIndexPath:indexPath];
    EntityFeedInfo *feed = self.sections[indexPath.section][indexPath.row];
    cell.nameLabel.font = RRReaderFont(UIFontTextStyleBody, 15, UIFontWeightMedium);
    cell.hostLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 12, UIFontWeightRegular);
    cell.unreadLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 12, UIFontWeightMedium);
    cell.nameLabel.text = feed.title.length ? feed.title : feed.url.host;
    cell.hostLabel.text = feed.url.host ?: @"";
    NSNumber *count = [self articleCountForFeeds:@[feed]];
    cell.unreadLabel.text = self.hasCompletedSync ? (RRReaderShowsFilterCount(self.articleFilter) && count.integerValue ? count.stringValue : @"") : @"—";
    UIImage *placeholder = [RRReaderSymbol(@"dot.radiowaves.left.and.right", 16) imageWithTintColor:RRReaderAccentColor() renderingMode:UIImageRenderingModeAlwaysOriginal];
    if ([feed.icon hasPrefix:@"https://"] || [feed.icon hasPrefix:@"http://"]) {
        [cell.feedIcon sd_setImageWithURL:[NSURL URLWithString:feed.icon] placeholderImage:placeholder];
    } else {
        cell.feedIcon.image = [UIImage imageNamed:feed.icon ?: @""] ?: placeholder;
    }
    NSString *unreadStatus = self.hasCompletedSync ? (RRReaderShowsFilterCount(self.articleFilter) ? [self filterCountDescription:count] : @"") : NSLocalizedString(@"reader.unread-count-pending-sync", nil);
    cell.accessibilityLabel = [NSString stringWithFormat:NSLocalizedString(@"reader.accessibility.triplet", nil), cell.nameLabel.text, cell.hostLabel.text, unreadStatus];
    [self applyLastOpenedAppearanceToFeedCell:cell atIndexPath:indexPath];
    return cell;
}

- (void)applyLastOpenedAppearanceToFeedCell:(UITableViewCell *)cell atIndexPath:(NSIndexPath *)indexPath
{
    EntityFeedInfo *feed = self.sections[indexPath.section][indexPath.row];
    BOOL selected = [self.lastOpenedFeed isEqual:feed.objectID] &&
        [self.lastOpenedFeedSection isEqualToString:self.sectionKeys[indexPath.section]];
    cell.backgroundView.backgroundColor = selected ? RRReaderSurfaceColor() : RRReaderCanvasColor();
    cell.accessibilityValue = selected ? NSLocalizedString(@"reader.last-opened", nil) : nil;
}

- (void)updateLastOpenedAppearance
{
    BOOL allSelected = [@[@"account-all", @"account-unread", @"account-starred"] containsObject:self.lastOpenedCollection ?: @""];
    BOOL archiveSelected = [self.lastOpenedCollection isEqualToString:@"account-read"];
    BOOL laterSelected = [self.lastOpenedCollection isEqualToString:@"account-readlater"];
    BOOL defaultSelection = !self.lastOpenedCollection && !self.lastOpenedFeed;
    self.allArticlesButton.backgroundColor = allSelected || defaultSelection ? RRReaderSurfaceColor() : UIColor.clearColor;
    self.allArticlesButton.accessibilityValue = allSelected ? NSLocalizedString(@"reader.last-opened", nil) : nil;
    self.readArticlesButton.backgroundColor = archiveSelected ? RRReaderSurfaceColor() : UIColor.clearColor;
    self.readArticlesButton.accessibilityValue = archiveSelected ? NSLocalizedString(@"reader.last-opened", nil) : nil;
    self.readLaterButton.backgroundColor = laterSelected ? RRReaderSurfaceColor() : UIColor.clearColor;
    self.readLaterButton.accessibilityValue = laterSelected ? NSLocalizedString(@"reader.last-opened", nil) : nil;
    for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) {
        [self applyLastOpenedAppearanceToFeedCell:[self.tableView cellForRowAtIndexPath:indexPath] atIndexPath:indexPath];
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    EntityFeedInfo *feed = self.sections[indexPath.section][indexPath.row];
    NSString *title = feed.title.length ? feed.title : (feed.url.host ?: @"");
    RRFeedInfoListOtherModel *model = GetRRFeedInfoListOtherModel(title, @"", @"", @"account-feed");
    RRReadStyle *style = [RRReadStyle new];
    style.feed = feed;
    style.accountID = self.account[@"id"];
    style.liked = self.articleFilter == RRArticleFilterStarred;
    style.onlyUnread = self.articleFilter == RRArticleFilterUnread;
    model.readStyle = style;
    UIViewController *view = [MVPRouter viewForURL:@"rr://list" withUserInfo:@{@"model": model}];
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!view) return;
    self.lastOpenedCollection = nil;
    self.lastOpenedFeed = feed.objectID;
    self.lastOpenedFeedSection = self.sectionKeys[indexPath.section];
    [self updateLastOpenedAppearance];
    [self.navigationController pushViewController:view animated:YES];
}

- (void)confirmUnsubscribeFeed:(EntityFeedInfo *)feed
{
    if ([RRSubscriptionEditsInFlight() containsObject:feed.objectID]) return;
    BOOL local = [self.account[@"kind"] isEqualToString:@"local"];
    NSManagedObjectID *localID = feed.objectID;
    NSString *remoteID = [[feed valueForKey:@"remoteID"] copy];
    NSString *accountID = self.account[@"id"];
    BOOL freshRSS = [self.account[@"kind"] isEqualToString:@"freshrss"];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.unsubscribe-2", nil)
        message:feed.title ?: feed.url.absoluteString preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.keep", nil) style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.unsubscribe", nil) style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        if ([RRSubscriptionEditsInFlight() containsObject:localID]) return;
        if (!local) [weakSelf setBusy:YES];
        void (^completion)(NSError *) = ^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!local) [weakSelf setBusy:NO];
                [weakSelf reloadFeeds];
                if (error && weakSelf.viewIfLoaded.window) {
                    UIAlertController *failure = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.couldnt-unsubscribe", nil)
                        message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
                    [failure addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.ok-2", nil) style:UIAlertActionStyleDefault handler:nil]];
                    [weakSelf presentViewController:failure animated:YES completion:nil];
                }
            });
        };
        if (local) [RRAccountStore unsubscribeLocalFeedID:localID completion:completion];
        else if (freshRSS) [RRFreshRSSService unsubscribeFeedID:remoteID accountID:accountID completion:completion];
        else [RRFeedbinService unsubscribeFeedID:remoteID accountID:accountID completion:completion];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point
{
    EntityFeedInfo *feed = self.sections[indexPath.section][indexPath.row];
    BOOL local = [self.account[@"kind"] isEqualToString:@"local"];
    if (!local && ![[feed valueForKey:@"remoteID"] length]) return nil;
    if ([RRSubscriptionEditsInFlight() containsObject:feed.objectID]) return nil;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        UIAction *edit = [UIAction actionWithTitle:NSLocalizedString(@"reader.subscription.edit", nil) image:[UIImage systemImageNamed:@"pencil"] identifier:nil handler:^(UIAction *action) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self editFolderForFeed:feed]; });
        }];
        NSMutableArray<UIMenuElement *> *actions = [NSMutableArray arrayWithObject:edit];
        UIAction *unsubscribe = [UIAction actionWithTitle:NSLocalizedString(@"reader.unsubscribe", nil)
            image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *action) {
                [self confirmUnsubscribeFeed:feed];
            }];
        unsubscribe.attributes = UIMenuElementAttributesDestructive;
        [actions addObject:unsubscribe];
        return [UIMenu menuWithChildren:actions];
    }];
}

- (void)showFolderError:(NSError *)error
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.couldnt-update-the-folder", nil) message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.ok-2", nil) style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)editFolderForFeed:(EntityFeedInfo *)feed
{
    if ([RRSubscriptionEditsInFlight() containsObject:feed.objectID]) return;
    NSString *accountID = self.account[@"id"], *kind = self.account[@"kind"];
    if (![[feed valueForKeyPath:@"account.uuid"] isEqualToString:accountID]) return;
    NSArray<EntityHub *> *hubs = [[RPDataManager sharedManager] getAll:@"EntityHub" predicate:[NSPredicate predicateWithFormat:@"account.uuid == %@", accountID] key:nil value:nil sort:@"title" asc:YES] ?: @[];
    NSMutableSet *names = [NSMutableSet set], *selected = [NSMutableSet set];
    for (EntityHub *hub in hubs) if (hub.title.length) {
        [names addObject:hub.title];
        if ([feed.hub containsObject:hub]) [selected addObject:hub.title];
    }
    RRSubscriptionEditor *editor = [[RRSubscriptionEditor alloc] initWithStyle:UITableViewStyleInsetGrouped];
    editor.originalName = feed.title ?: @"";
    editor.feedAddress = feed.url.absoluteString ?: @"";
    editor.folderNames = names;
    editor.originalFolders = selected.copy;
    editor.selectedNames = selected;
    editor.singleFolder = [kind isEqualToString:@"freshrss"];
    NSManagedObjectID *objectID = feed.objectID;
    NSString *remoteID = [[feed valueForKey:@"remoteID"] copy];
    void (^commit)(NSString *, NSSet *, void (^)(NSError *)) = ^(NSString *title, NSSet *desired, void (^done)(NSError *)) {
        if ([kind isEqualToString:@"local"]) {
            [[RRFeedLoader sharedLoader] performAfterLocalRefresh:^{
                NSError *error = nil;
                [RRAccountStore editLocalFeedID:objectID title:title folders:desired error:&error];
                done(error);
            }];
        } else if ([kind isEqualToString:@"freshrss"]) {
            // Use current persisted metadata on retry rather than the original sheet snapshot.
            EntityFeedInfo *current = [[RPDataManager sharedManager] getFirst:@"EntityFeedInfo" predicate:[NSPredicate predicateWithFormat:@"account.uuid == %@ AND remoteID == %@", accountID, remoteID] key:nil value:nil sort:nil asc:YES];
            if (!current) { done([NSError errorWithDomain:@"RRSubscriptionEditor" code:1 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.account-unavailable", nil)}]); return; }
            NSMutableSet *existing = [NSMutableSet set];
            for (EntityHub *hub in current.hub) if (hub.title.length) [existing addObject:hub.title];
            BOOL folderChanged = ![desired isEqualToSet:existing];
            NSString *changedTitle = [title isEqualToString:current.title] ? nil : title;
            if (!changedTitle && !folderChanged) { done(nil); return; }
            [RRFreshRSSService editFeedID:remoteID title:changedTitle folder:(folderChanged ? desired.anyObject : nil) removedFolder:(folderChanged && !desired.count ? existing.anyObject : nil) accountID:accountID completion:^(NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    done(error);
                });
            }];
        } else if ([kind isEqualToString:@"feedbin"]) {
            // Re-read current membership on each retry; successful previous requests are not repeated.
            EntityFeedInfo *current = [[RPDataManager sharedManager] getFirst:@"EntityFeedInfo" predicate:[NSPredicate predicateWithFormat:@"account.uuid == %@ AND remoteID == %@", accountID, remoteID] key:nil value:nil sort:nil asc:YES];
            if (!current) { done([NSError errorWithDomain:@"RRSubscriptionEditor" code:1 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.account-unavailable", nil)}]); return; }
            NSMutableSet *existing = [NSMutableSet set];
            for (EntityHub *hub in current.hub) if (hub.title.length) [existing addObject:hub.title];
            NSMutableSet *add = [desired mutableCopy]; [add minusSet:existing];
            NSMutableSet *remove = [existing mutableCopy]; [remove minusSet:desired];
            NSMutableArray *steps = [NSMutableArray array];
            if (![title isEqualToString:current.title]) [steps addObject:[^(void (^next)(NSError *)) { [RRFeedbinService renameFeedID:remoteID title:title accountID:accountID completion:next]; } copy]];
            for (NSString *name in add) [steps addObject:[^(void (^next)(NSError *)) { [RRFeedbinService addFolder:name toFeedID:remoteID accountID:accountID completion:next]; } copy]];
            for (NSString *name in remove) [steps addObject:[^(void (^next)(NSError *)) { [RRFeedbinService removeFolder:name fromFeedID:remoteID accountID:accountID completion:next]; } copy]];
            RRRunSubscriptionSteps(steps, 0, ^(NSError *error) {
                done(error);
            });
        } else {
            done([NSError errorWithDomain:@"RRSubscriptionEditor" code:1 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.account-unavailable", nil)}]);
        }
    };
    __weak UIWindow *window = self.view.window;
    editor.submit = ^(NSString *title, NSSet *desired) {
        NSMutableSet *pending = RRSubscriptionEditsInFlight();
        if ([pending containsObject:objectID]) return;
        [pending addObject:objectID];
        commit(title, desired, ^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [pending removeObject:objectID];
                [[NSNotificationCenter defaultCenter] postNotificationName:@"RRMainListNeedUpdate" object:nil];
                if (!error) return;
                UIViewController *visible = RRSubscriptionErrorPresenter(window);
                NSString *message = [kind isEqualToString:@"local"] ? error.localizedDescription :
                    [NSString stringWithFormat:@"%@\n%@", error.localizedDescription, NSLocalizedString(@"reader.subscription.partial", nil)];
                UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, message);
                if (!visible.viewIfLoaded.window) return;
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.couldnt-complete-the-action", nil) message:message preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.ok-2", nil) style:UIAlertActionStyleDefault handler:nil]];
                [visible presentViewController:alert animated:YES completion:nil];
            });
        });
    };
    RRPresentSubscriptionEditor(self, editor);
}

- (void)finishRefreshWithError:(NSError *)error
{
    self.refreshing = NO;
    [self.accountRefresh setRefreshing:NO];
    self.retryRefreshButton.enabled = YES;
    self.refreshError = error;
    [self setBusy:NO];
    [self reloadFeeds];
    if (self.refreshAfterImport && self.viewIfLoaded.window) {
        [self refreshAccount];
        return;
    }
    if (error && self.view.window && self.navigationController.topViewController == self) {
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, [self refreshRetryTitleForError:error]);
    }
}

- (NSString *)refreshRetryTitleForError:(NSError *)error
{
    if ([error.domain isEqualToString:@"RRAccountRefresh"]) {
        return [NSString localizedStringWithFormat:NSLocalizedString(@"reader.account.retry-with-error", nil), error.localizedDescription];
    }
    if ([error.domain isEqualToString:RRFreshRSSServiceErrorDomain] && error.code == RRFreshRSSSyncPendingChanges) return NSLocalizedString(@"reader.articles-updated-retry-syncing-changes", nil);
    if ([error.domain isEqualToString:NSURLErrorDomain]) {
        if (error.code == NSURLErrorNotConnectedToInternet) return NSLocalizedString(@"reader.offline-retry", nil);
        if (error.code == NSURLErrorTimedOut) return NSLocalizedString(@"reader.connection-timed-out-retry", nil);
        return NSLocalizedString(@"reader.service-unavailable-retry", nil);
    }
    if ([error.domain isEqualToString:@"RRFeedbinService"] || [error.domain isEqualToString:@"RRFreshRSSService"]) {
        if (error.code == 401 || error.code == 403) return NSLocalizedString(@"reader.sign-in-details-are-invalid-retry", nil);
        if (error.code == 429) return NSLocalizedString(@"reader.too-many-requests-try-again-later", nil);
        if (error.code >= 500 && error.code <= 599) return NSLocalizedString(@"reader.service-temporarily-unavailable-retry", nil);
    }
    return NSLocalizedString(@"reader.sync-failed-retry", nil);
}

- (void)retryRefresh
{
    [self refreshAccount];
}

- (void)refreshAccount
{
    if (self.refreshing) return;
    if (!self.navigationItem.rightBarButtonItem.enabled) return;
    self.refreshing = YES;
    self.accountSubtitle.text = NSLocalizedString(@"reader.syncing", nil);
    if (![self.account[@"kind"] isEqualToString:@"local"]) [self setBusy:YES];
    self.retryRefreshButton.enabled = NO;
    [self.accountRefresh setRefreshing:YES];
    __weak typeof(self) weakSelf = self;
    void (^completion)(NSError *) = ^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf finishRefreshWithError:error];
        });
    };
    if (self.refreshAfterImport) {
        self.refreshAfterImport = NO;
        [[RRFeedLoader sharedLoader] refreshLocalAccountAfterImportForAccountID:self.account[@"id"] completion:completion];
    } else {
        [[RRFeedLoader sharedLoader] refreshAccountID:self.account[@"id"] completion:completion];
    }
}

- (void)setBusy:(BOOL)busy
{
    for (UIBarButtonItem *item in self.navigationItem.rightBarButtonItems) {
        item.enabled = !busy;
        RRReaderButtonForBarItem(item).enabled = !busy;
    }
}

- (void)addFeed
{
    RRAddFeedView *subscribe = [MVPRouter viewForURL:@"rr://addfeed" withUserInfo:nil];
    __weak typeof(self) weakSelf = self;
    NSString *kind = self.account[@"kind"];
    NSString *accountID = self.account[@"id"];
    if ([kind isEqualToString:@"local"]) {
        subscribe.localAccountID = accountID;
        subscribe.localOPMLImported = ^{
            [weakSelf reloadFeeds];
            weakSelf.refreshAfterImport = YES;
            [weakSelf refreshAccount];
        };
    } else {
        subscribe.subscribeRemotely = ^(NSString *address, void (^completion)(NSError *error)) {
            if ([kind isEqualToString:@"freshrss"]) {
                [RRFreshRSSService subscribeURL:address accountID:accountID completion:completion];
            } else {
                [RRFeedbinService subscribeURL:address accountID:accountID completion:completion];
            }
        };
        subscribe.remoteSubscriptionAdded = ^{
            [weakSelf reloadFeeds];
            RRReaderShowFeedback(weakSelf, NSLocalizedString(@"reader.subscription-added", nil));
        };
    }
    RRPresentAccountSheet(self, subscribe);
}

@end
