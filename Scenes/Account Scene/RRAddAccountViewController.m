#import "RRAddAccountViewController.h"
#import "RRAccountsViewController.h"
#import "RRAccountConfigurationViewController.h"
#import "../../Functions/CoreData/RRAccountStore.h"
#import "../../Functions/Custom/RRReaderPresentation.h"
#import "../../Functions/Custom/RRReaderTheme.h"
#import "../../Functions/Feed/RRFeedbinService.h"
#import "../../Functions/Feed/RRFreshRSSService.h"

@interface RRAddAccountViewController ()
@property (nonatomic, copy) void (^accountSelected)(NSString * _Nullable accountID);
@property (nonatomic) BOOL localAccountVisible;
@end

@implementation RRAddAccountViewController

- (instancetype)init
{
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (instancetype)initWithAccountSelected:(void (^)(NSString * _Nullable))accountSelected
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _accountSelected = [accountSelected copy];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = NSLocalizedString(@"reader.add-account", nil);
    self.view.backgroundColor = RRSettingsPageColor();
    self.tableView.backgroundColor = RRSettingsPageColor();
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 74;
    self.localAccountVisible = [[[RRAccountStore visibleAccounts:nil] valueForKey:@"id"] containsObject:RRAccountStore.localAccountID];
    if (self.accountSelected) {
        self.tableView.backgroundView = [UIView new];
        self.tableView.backgroundView.backgroundColor = RRSettingsPageColor();
        self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
        self.navigationItem.leftBarButtonItem = RRReaderPlainBarItem(@"xmark", NSLocalizedString(@"reader.close", nil), self, @selector(closeSheet));
    }
}

- (void)closeSheet
{
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return 3;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Provider"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Provider"];
    if (self.accountSelected) {
        cell.backgroundConfiguration = nil;
        cell.backgroundColor = UIColor.clearColor;
        cell.contentView.backgroundColor = UIColor.clearColor;
        if (!cell.backgroundView) cell.backgroundView = [UIView new];
        cell.backgroundView.backgroundColor = RRSettingsPageColor();
    }
    BOOL freshRSS = indexPath.row == 0;
    NSString *symbolName;
    if (indexPath.row == 2) {
        cell.textLabel.text = NSLocalizedString(@"reader.local-subscriptions", nil);
        cell.detailTextLabel.text = NSLocalizedString(@"reader.add-local-account-detail", nil);
        symbolName = @"dot.radiowaves.up.forward";
    } else {
        cell.textLabel.text = freshRSS ? @"FreshRSS" : @"Feedbin";
        cell.detailTextLabel.text = freshRSS ? NSLocalizedString(@"reader.connect-to-your-freshrss-server", nil) : NSLocalizedString(@"reader.sync-with-your-feedbin-account", nil);
        symbolName = freshRSS ? @"dot.radiowaves.left.and.right" : @"square.stack.3d.up";
    }
    UIImage *symbol = RRReaderSymbol(symbolName, 16);
    cell.imageView.image = [symbol imageWithTintColor:RRReaderAccentColor() renderingMode:UIImageRenderingModeAlwaysOriginal];
    cell.imageView.tintColor = RRReaderAccentColor();
    cell.textLabel.font = RRReaderFont(UIFontTextStyleHeadline, 17, UIFontWeightSemibold);
    cell.textLabel.textColor = RRReaderTextColor();
    cell.textLabel.adjustsFontForContentSizeCategory = YES;
    cell.detailTextLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 14, UIFontWeightRegular);
    cell.detailTextLabel.textColor = RRReaderMutedColor();
    cell.detailTextLabel.adjustsFontForContentSizeCategory = YES;
    cell.detailTextLabel.numberOfLines = 0;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.accessibilityLabel = [NSString stringWithFormat:NSLocalizedString(@"reader.accessibility.pair", nil), cell.textLabel.text, cell.detailTextLabel.text];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row == 2) {
        NSError *error = nil;
        NSString *accountID = nil;
        if (self.localAccountVisible) {
            accountID = [RRAccountStore createAdditionalLocalAccount:&error];
        } else if ([RRAccountStore activateLocalAccount:&error]) {
            accountID = RRAccountStore.localAccountID;
        }
        if (!accountID.length) {
            RRReaderShowFeedback(self, error.localizedDescription ?: NSLocalizedString(@"reader.couldnt-open-the-local-database", nil));
            return;
        }
        if (self.accountSelected) {
            self.accountSelected(accountID);
        } else {
            for (NSDictionary *account in [RRAccountStore visibleAccounts:nil]) {
                if (![account[@"id"] isEqualToString:accountID]) continue;
                NSMutableArray *screens = self.navigationController.viewControllers.mutableCopy;
                [screens removeLastObject];
                [screens addObject:[[RRAccountConfigurationViewController alloc] initWithAccount:account]];
                [self.navigationController setViewControllers:screens animated:YES];
                break;
            }
        }
        return;
    }
    NSString *provider = indexPath.row == 0 ? @"freshrss" : @"feedbin";
    [self.navigationController pushViewController:[[RRAccountLoginViewController alloc] initWithProvider:provider] animated:YES];
}

@end

@interface RRAccountLoginViewController () <UITextFieldDelegate>
@property (nonatomic, copy) NSString *provider;
@property (nonatomic, strong) UITextField *addressField;
@property (nonatomic, strong) UITextField *usernameField;
@property (nonatomic, strong) UITextField *passwordField;
@property (nonatomic, strong) UILabel *errorLabel;
@property (nonatomic, strong) UIButton *connectButton;
@property (nonatomic, assign, getter=isConnecting) BOOL connecting;
@property (nonatomic, assign) BOOL popGestureWasEnabled;
@end

@implementation RRAccountLoginViewController

- (instancetype)initWithProvider:(NSString *)provider
{
    self = [super init];
    if (self) _provider = provider.copy;
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    BOOL freshRSS = [self.provider isEqualToString:@"freshrss"];
    self.title = freshRSS ? NSLocalizedString(@"reader.connect-to-freshrss", nil) : NSLocalizedString(@"reader.connect-to-feedbin", nil);
    if ([self modalAccountPicker]) {
        self.navigationItem.leftBarButtonItem = RRReaderPlainBarItem(@"chevron.backward", NSLocalizedString(@"reader.back", nil), self, @selector(goBack));
    }
    self.view.backgroundColor = RRSettingsPageColor();
    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:scroll];
    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14;
    [scroll addSubview:stack];

    UILabel *intro = [[UILabel alloc] init];
    intro.text = freshRSS ? NSLocalizedString(@"reader.enter-your-server-address-and-api-credentials", nil) : NSLocalizedString(@"reader.enter-your-feedbin-email-and-password", nil);
    intro.font = RRReaderFont(UIFontTextStyleBody, 17, UIFontWeightRegular);
    intro.textColor = RRReaderMutedColor();
    intro.numberOfLines = 0;
    [stack addArrangedSubview:intro];
    [stack setCustomSpacing:28 afterView:intro];

    if (freshRSS) {
        self.addressField = [self addFieldToStack:stack title:NSLocalizedString(@"reader.api-address", nil) placeholder:@"https://example.com/api/greader.php" secure:NO];
        self.addressField.keyboardType = UIKeyboardTypeURL;
        self.addressField.textContentType = UITextContentTypeURL;
    }
    self.usernameField = [self addFieldToStack:stack title:freshRSS ? NSLocalizedString(@"reader.username", nil) : NSLocalizedString(@"reader.email", nil) placeholder:freshRSS ? NSLocalizedString(@"reader.freshrss-username", nil) : @"name@example.com" secure:NO];
    self.usernameField.textContentType = UITextContentTypeUsername;
    if (!freshRSS) self.usernameField.keyboardType = UIKeyboardTypeEmailAddress;
    self.passwordField = [self addFieldToStack:stack title:freshRSS ? NSLocalizedString(@"reader.api-password", nil) : NSLocalizedString(@"reader.password", nil) placeholder:NSLocalizedString(@"reader.enter-password", nil) secure:YES];
    self.passwordField.textContentType = UITextContentTypePassword;
    self.passwordField.returnKeyType = UIReturnKeyDone;
    self.passwordField.delegate = self;
    self.usernameField.delegate = self;
    self.usernameField.returnKeyType = UIReturnKeyNext;
    self.addressField.delegate = self;
    self.addressField.returnKeyType = UIReturnKeyNext;

    self.errorLabel = [[UILabel alloc] init];
    self.errorLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 14, UIFontWeightRegular);
    self.errorLabel.textColor = UIColor.systemRedColor;
    self.errorLabel.numberOfLines = 0;
    self.errorLabel.hidden = YES;
    [stack addArrangedSubview:self.errorLabel];

    self.connectButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *configuration = [UIButtonConfiguration filledButtonConfiguration];
    configuration.title = NSLocalizedString(@"reader.connect-account", nil);
    configuration.baseBackgroundColor = RRReaderAccentColor();
    configuration.baseForegroundColor = RRReaderOnAccentColor();
    configuration.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    self.connectButton.configuration = configuration;
    [self.connectButton addTarget:self action:@selector(connect) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:self.connectButton];
    [self.connectButton.heightAnchor constraintGreaterThanOrEqualToConstant:50].active = YES;

    UILabel *privacy = [[UILabel alloc] init];
    privacy.text = freshRSS ? NSLocalizedString(@"reader.enable-api-access-in-freshrss-first-credentials-are-stored-in-th", nil) : NSLocalizedString(@"reader.your-password-is-stored-in-this-devices-keychain", nil);
    privacy.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightRegular);
    privacy.textColor = RRReaderMutedColor();
    privacy.numberOfLines = 0;
    [stack addArrangedSubview:privacy];

    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:24],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-24],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:34],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-32],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-48]
    ]];
}

- (RRAddAccountViewController *)modalAccountPicker
{
    UIViewController *root = self.navigationController.viewControllers.firstObject;
    if (![root isKindOfClass:RRAddAccountViewController.class]) return nil;
    RRAddAccountViewController *picker = (RRAddAccountViewController *)root;
    return picker.accountSelected ? picker : nil;
}

- (void)goBack
{
    if (self.isConnecting) return;
    [self.navigationController popViewControllerAnimated:YES];
}

- (UITextField *)addFieldToStack:(UIStackView *)stack title:(NSString *)title placeholder:(NSString *)placeholder secure:(BOOL)secure
{
    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    label.font = RRReaderFont(UIFontTextStyleSubheadline, 14, UIFontWeightSemibold);
    label.textColor = RRReaderTextColor();
    [stack addArrangedSubview:label];
    UITextField *field = [[UITextField alloc] init];
    field.placeholder = placeholder;
    field.accessibilityLabel = title;
    field.backgroundColor = RRReaderSurfaceColor();
    field.textColor = RRReaderTextColor();
    field.font = RRReaderFont(UIFontTextStyleBody, 17, UIFontWeightRegular);
    field.borderStyle = UITextBorderStyleRoundedRect;
    field.clearButtonMode = secure ? UITextFieldViewModeNever : UITextFieldViewModeWhileEditing;
    field.secureTextEntry = secure;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    [stack addArrangedSubview:field];
    [field.heightAnchor constraintGreaterThanOrEqualToConstant:52].active = YES;
    [stack setCustomSpacing:24 afterView:field];
    return field;
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField
{
    if (textField == self.addressField) [self.usernameField becomeFirstResponder];
    else if (textField == self.usernameField) [self.passwordField becomeFirstResponder];
    else [self connect];
    return YES;
}

- (void)showError:(NSString *)message
{
    self.errorLabel.text = message;
    self.errorLabel.hidden = NO;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, message);
}

- (void)setConnecting:(BOOL)connecting
{
    UIGestureRecognizer *popGesture = self.navigationController.interactivePopGestureRecognizer;
    if (connecting) self.popGestureWasEnabled = popGesture.enabled;
    _connecting = connecting;
    self.navigationController.modalInPresentation = connecting;
    RRReaderButtonForBarItem(self.navigationItem.leftBarButtonItem).enabled = !connecting;
    popGesture.enabled = !connecting && self.popGestureWasEnabled;
    self.connectButton.enabled = !connecting;
    self.addressField.enabled = !connecting;
    self.usernameField.enabled = !connecting;
    self.passwordField.enabled = !connecting;
    UIButtonConfiguration *configuration = self.connectButton.configuration;
    configuration.showsActivityIndicator = connecting;
    configuration.title = connecting ? NSLocalizedString(@"reader.connecting", nil) : NSLocalizedString(@"reader.connect-account", nil);
    self.connectButton.configuration = configuration;
}

- (void)connect
{
    if (!self.connectButton.enabled) return;
    [self.view endEditing:YES];
    self.errorLabel.hidden = YES;
    NSString *username = [self.usernameField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *password = self.passwordField.text ?: @"";
    BOOL freshRSS = [self.provider isEqualToString:@"freshrss"];
    NSString *address = [self.addressField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!username.length || !password.length || (freshRSS && !address.length)) {
        [self showError:NSLocalizedString(@"reader.fill-in-all-required-fields", nil)];
        return;
    }
    if (freshRSS && ![[NSURLComponents componentsWithString:address].scheme.lowercaseString isEqualToString:@"https"]) {
        [self showError:NSLocalizedString(@"reader.the-server-address-must-use-https", nil)];
        return;
    }
    [self setConnecting:YES];
    __weak typeof(self) weakSelf = self;
    void (^completion)(NSString *, NSError *) = ^(NSString *accountID, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RRAccountLoginViewController *controller = weakSelf;
            if (!controller) return;
            [controller setConnecting:NO];
            if (error) {
                [controller showError:error.localizedDescription ?: NSLocalizedString(@"reader.couldnt-connect-check-your-account-details-and-network-connectio", nil)];
                return;
            }
            controller.passwordField.text = @"";
            [NSNotificationCenter.defaultCenter postNotificationName:RRAccountsDidChangeNotification object:nil];
            RRAddAccountViewController *picker = [controller modalAccountPicker];
            if (picker) {
                if (!picker.navigationController.isBeingDismissed) picker.accountSelected(accountID);
                return;
            }
            for (UIViewController *screen in controller.navigationController.viewControllers.reverseObjectEnumerator) {
                if ([screen isKindOfClass:RRAccountsViewController.class]) {
                    if (accountID.length && [(RRAccountsViewController *)screen showAccountWithID:accountID]) return;
                    [controller.navigationController popToViewController:screen animated:YES];
                    return;
                }
            }
            [controller.navigationController popToRootViewControllerAnimated:YES];
        });
    };
    if (freshRSS) [RRFreshRSSService connectURL:address username:username password:password completion:completion];
    else [RRFeedbinService connectEmail:username password:password completion:completion];
}

@end
