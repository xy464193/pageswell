#import "RRAddFeedView.h"
#import "RRReaderPresentation.h"
#import "RPDataManager.h"
#import "RRCoreDataModel.h"
#import "RRAddFeedPresenter.h"
#import "../Account Scene/RRAccountsViewController.h"
#import "../../Functions/CoreData/RRAccountStore.h"
#import "../../Functions/Custom/RRReaderTheme.h"
#import "../../Functions/Function/RRFeedLoader.h"
@import UniformTypeIdentifiers;

@interface RRAddFeedResultView : UIViewController
@property (nonatomic, strong) MWFeedInfo *info;
@property (nonatomic, copy) NSString *localAccountID;
@property (nonatomic, copy) NSArray<NSString *> *folders;
@property (nonatomic, copy) NSString *folder;
@property (nonatomic, strong) UIButton *folderButton;
@property (nonatomic, strong) UIButton *feedButton;
@property (nonatomic, strong) UIButton *saveButton;
@property (nonatomic, strong) UIButton *subscribeButton;
@property (nonatomic) BOOL selected;
@property (nonatomic) BOOL submitting;
@property (nonatomic, copy) dispatch_block_t finished;
@end

@implementation RRAddFeedResultView
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = RRSettingsPageColor(); self.selected = YES;
    UIButton *back = RRReaderToolbarButton(@"chevron.backward", NSLocalizedString(@"reader.back", nil), 18, 44, self, @selector(back));
    self.saveButton = RRReaderToolbarButton(@"checkmark.circle.fill", NSLocalizedString(@"reader.subscribe", nil), 20, 44, self, @selector(subscribe));
    UILabel *heading = [UILabel new]; heading.text = self.info.url.host; heading.font = RRReaderFont(UIFontTextStyleHeadline, 17, UIFontWeightSemibold); heading.textColor = RRReaderTextColor(); heading.textAlignment = NSTextAlignmentCenter; heading.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [heading setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *toolbar = [[UIStackView alloc] initWithArrangedSubviews:@[back, heading, self.saveButton]]; toolbar.alignment = UIStackViewAlignmentCenter; toolbar.spacing = 8;
    UILabel *section = [UILabel new]; section.text = NSLocalizedString(@"reader.feeds", nil); section.font = RRReaderFont(UIFontTextStyleFootnote, 13, UIFontWeightMedium); section.textColor = RRReaderMutedColor();
    self.feedButton = [UIButton buttonWithType:UIButtonTypeSystem]; [self.feedButton addTarget:self action:@selector(toggleFeed) forControlEvents:UIControlEventTouchUpInside];
    [self.feedButton.heightAnchor constraintGreaterThanOrEqualToConstant:64].active = YES;
    self.folderButton = [self rowButton:NSLocalizedString(@"reader.add-to-folder", nil) action:@selector(chooseFolder)];
    self.subscribeButton = [self rowButton:NSLocalizedString(@"reader.subscribe", nil) action:@selector(subscribe)];
    UIView *line = [UIView new]; line.backgroundColor = UIColor.separatorColor; [line.heightAnchor constraintEqualToConstant:1.0 / MAX(self.traitCollection.displayScale, 1)].active = YES;
    UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[self.folderButton, line, self.subscribeButton]];
    actions.axis = UILayoutConstraintAxisVertical; actions.backgroundColor = RRReaderCanvasColor(); actions.layer.cornerRadius = 14; actions.clipsToBounds = YES;
    UIScrollView *scroll = [UIScrollView new]; scroll.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[section, self.feedButton, actions]]; content.axis = UILayoutConstraintAxisVertical; content.spacing = 12; content.translatesAutoresizingMaskIntoConstraints = NO; [content setCustomSpacing:28 afterView:self.feedButton];
    [scroll addSubview:content]; [self.view addSubview:toolbar]; [self.view addSubview:scroll]; toolbar.translatesAutoresizingMaskIntoConstraints = NO;
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[[toolbar.topAnchor constraintEqualToAnchor:safe.topAnchor constant:4], [toolbar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12], [toolbar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12], [toolbar.heightAnchor constraintEqualToConstant:44], [scroll.topAnchor constraintEqualToAnchor:toolbar.bottomAnchor constant:12], [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor], [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor], [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor], [content.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16], [content.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:16], [content.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-16], [content.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24], [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32]]];
    [self updateSelection];
}
- (UIButton *)rowButton:(NSString *)title action:(SEL)action
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem]; [button setTitle:title forState:UIControlStateNormal]; [button setTitleColor:RRReaderTextColor() forState:UIControlStateNormal]; button.titleLabel.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular); button.titleLabel.adjustsFontForContentSizeCategory = YES; [button.heightAnchor constraintGreaterThanOrEqualToConstant:46].active = YES; [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside]; return button;
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.navigationController setNavigationBarHidden:YES animated:animated]; }
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; [self.navigationController setNavigationBarHidden:NO animated:animated]; }
- (void)back { if (!self.submitting) [self.navigationController popViewControllerAnimated:YES]; }
- (void)toggleFeed { self.selected = !self.selected; [self updateSelection]; }
- (void)updateSelection
{
    UIButtonConfiguration *config = UIButtonConfiguration.plainButtonConfiguration;
    config.title = self.info.title.length ? self.info.title : self.info.url.host;
    config.subtitle = self.info.url.absoluteString;
    config.titleAlignment = UIButtonConfigurationTitleAlignmentLeading;
    config.attributedTitle = [[NSAttributedString alloc] initWithString:config.title attributes:@{NSFontAttributeName:RRReaderFont(UIFontTextStyleBody,16,UIFontWeightMedium),NSForegroundColorAttributeName:RRReaderTextColor()}];
    config.attributedSubtitle = [[NSAttributedString alloc] initWithString:config.subtitle attributes:@{NSFontAttributeName:RRReaderFont(UIFontTextStyleFootnote,13,UIFontWeightRegular),NSForegroundColorAttributeName:RRReaderMutedColor()}];
    config.image = [UIImage systemImageNamed:@"circle.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightRegular]];
    config.imagePlacement = NSDirectionalRectEdgeTrailing; config.imagePadding = 12; config.baseForegroundColor = self.selected ? RRReaderColor(220,83,67,244,110,95) : RRReaderSurfaceColor();
    UIBackgroundConfiguration *background = UIBackgroundConfiguration.clearConfiguration; background.backgroundColor = RRReaderCanvasColor(); background.cornerRadius = 14; config.background = background; config.contentInsets = NSDirectionalEdgeInsetsMake(12,16,12,16);
    self.feedButton.configuration = config; self.feedButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentFill;
    self.feedButton.accessibilityTraits = UIAccessibilityTraitButton | (self.selected ? UIAccessibilityTraitSelected : 0);
    self.saveButton.enabled = self.subscribeButton.enabled = self.folderButton.enabled = self.selected && !self.submitting;
    self.feedButton.enabled = !self.submitting;
    [self.folderButton setTitle:self.folder.length ? self.folder : NSLocalizedString(@"reader.add-to-folder", nil) forState:UIControlStateNormal];
}
- (void)chooseFolder
{
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.folders", nil) message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.unfiled-feeds", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){ self.folder = nil; [self updateSelection]; }]];
    for (NSString *name in self.folders) [menu addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){ self.folder = name; [self updateSelection]; }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.subscription.new-folder", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        UIAlertController *newFolder = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.subscription.new-folder", nil) message:nil preferredStyle:UIAlertControllerStyleAlert];
        [newFolder addTextFieldWithConfigurationHandler:^(UITextField *field){ field.placeholder = NSLocalizedString(@"reader.folder-name", nil); }];
        [newFolder addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
        [newFolder addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.save", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){ NSString *name = [newFolder.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; if (name.length && name.length <= 100) { self.folder = name; [self updateSelection]; } }]];
        [self presentViewController:newFolder animated:YES completion:nil];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView = self.folderButton; menu.popoverPresentationController.sourceRect = self.folderButton.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}
- (void)subscribe
{
    if (!self.selected || self.submitting) return;
    self.submitting = YES; self.navigationController.modalInPresentation = YES; [self updateSelection];
    RRReaderSetProgress(self, NSLocalizedString(@"reader.syncing", nil));
    [RRAccountStore subscribeLocalFeed:self.info folder:self.folder accountID:self.localAccountID ?: RRAccountStore.localAccountID completion:^(NSError *error){
        self.submitting = NO; self.navigationController.modalInPresentation = NO; [self updateSelection];
        RRReaderSetProgress(self, nil);
        if (error) { RRReaderShowFeedback(self, error.localizedDescription); return; }
        dispatch_block_t finished = self.finished;
        [self dismissViewControllerAnimated:YES completion:^{ if (finished) finished(); }];
        [[RRFeedLoader sharedLoader] refreshLocalAccountAfterImportForAccountID:self.localAccountID ?: RRAccountStore.localAccountID completion:^(NSError *error) {
            if (error) RRReaderShowGlobalFeedback(error.localizedDescription);
        }];
    }];
}
@end

@interface RRAddFeedView () <UITextFieldDelegate, UIDocumentPickerDelegate>
@property (nonatomic, strong) UITextField *addressField;
@property (nonatomic, strong) UIButton *searchButton;
@property (nonatomic, strong) UIButton *importButton;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic) BOOL working;
@end

@implementation RRAddFeedView

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = NSLocalizedString(@"reader.subscribe", nil);
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    if (self.navigationController.viewControllers.firstObject == self) {
        self.navigationItem.leftBarButtonItem = RRReaderPlainBarItem(@"xmark", NSLocalizedString(@"reader.close", nil), self, @selector(closeSheet));
    }
    self.view.backgroundColor = RRSettingsPageColor();
    self.view.tintColor = RRReaderAccentColor();
    UINavigationBarAppearance *appearance = RRSettingsBarAppearance();
    self.navigationItem.standardAppearance = appearance;
    self.navigationItem.scrollEdgeAppearance = appearance;

    self.addressField = [UITextField new];
    NSString *placeholder = NSLocalizedString(@"reader.rss-or-website-address", nil);
    self.addressField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder attributes:@{NSForegroundColorAttributeName: RRReaderMutedColor()}];
    self.addressField.accessibilityLabel = placeholder;
    self.addressField.font = RRReaderFont(UIFontTextStyleBody, 16, UIFontWeightRegular);
    self.addressField.adjustsFontForContentSizeCategory = YES;
    self.addressField.textColor = RRReaderTextColor();
    self.addressField.keyboardType = UIKeyboardTypeURL;
    self.addressField.textContentType = UITextContentTypeURL;
    self.addressField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.addressField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.addressField.returnKeyType = self.subscribeRemotely ? UIReturnKeyGo : UIReturnKeySearch;
    self.addressField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.addressField.delegate = self;
    [self.addressField addTarget:self action:@selector(addressChanged) forControlEvents:UIControlEventEditingChanged];
    [self.addressField.heightAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;

    self.searchButton = [self buttonWithTitle:self.subscribeRemotely ? NSLocalizedString(@"reader.add", nil) : NSLocalizedString(@"reader.search", nil)
                                      symbol:self.subscribeRemotely ? @"plus" : @"magnifyingglass" action:@selector(search)];
    self.searchButton.enabled = NO;
    self.importButton = [self buttonWithTitle:NSLocalizedString(@"reader.import-opml", nil) symbol:@"doc.badge.plus" action:@selector(chooseOPML)];
    UIColor *cardColor = RRReaderCanvasColor();
    CGFloat cardRadius = 14;
    UIButtonConfiguration *importConfiguration = self.importButton.configuration;
    UIBackgroundConfiguration *importBackground = UIBackgroundConfiguration.clearConfiguration;
    importBackground.backgroundColor = cardColor;
    importBackground.cornerRadius = cardRadius;
    importConfiguration.background = importBackground;
    importConfiguration.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    self.importButton.configuration = importConfiguration;
    self.importButton.hidden = self.subscribeRemotely != nil;
    self.statusLabel = [UILabel new];
    self.statusLabel.font = RRReaderFont(UIFontTextStyleFootnote, 14, UIFontWeightRegular);
    self.statusLabel.adjustsFontForContentSizeCategory = YES;
    self.statusLabel.textColor = RRReaderMutedColor();
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.hidden = YES;

    UIView *separator = [UIView new];
    separator.backgroundColor = UIColor.separatorColor;
    [separator.heightAnchor constraintEqualToConstant:1.0 / MAX(self.traitCollection.displayScale, 1)].active = YES;
    UIStackView *form = [[UIStackView alloc] initWithArrangedSubviews:@[self.addressField, separator, self.searchButton, self.statusLabel]];
    form.axis = UILayoutConstraintAxisVertical;
    form.spacing = 10;
    [form setCustomSpacing:0 afterView:self.addressField];
    form.backgroundColor = cardColor;
    form.layer.cornerRadius = cardRadius;
    form.layoutMargins = UIEdgeInsetsMake(10, 14, 14, 14);
    form.layoutMarginsRelativeArrangement = YES;

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:scroll];
    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[form, self.importButton]];
    content.translatesAutoresizingMaskIntoConstraints = NO;
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 18;
    [scroll addSubview:content];
    UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safeArea.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safeArea.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safeArea.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
        [content.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:20],
        [content.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-20],
        [content.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:20],
        [content.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-20],
        [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40],
    ]];
}

- (Class)mvp_presenterClass
{
    return RRAddFeedPresenter.class;
}

- (UIButton *)buttonWithTitle:(NSString *)title symbol:(NSString *)symbol action:(SEL)action
{
    UIButtonConfiguration *configuration = UIButtonConfiguration.tintedButtonConfiguration;
    configuration.title = title;
    configuration.image = RRReaderSymbol(symbol, 15);
    configuration.imagePadding = 8;
    configuration.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    configuration.baseForegroundColor = RRReaderTextColor();
    configuration.baseBackgroundColor = RRReaderSurfaceColor();
    UIButton *button = [UIButton buttonWithConfiguration:configuration primaryAction:nil];
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:48].active = YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self.navigationController setToolbarHidden:YES animated:animated];
}

- (void)closeSheet
{
    if (self.working && self.subscribeRemotely) return;
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSString *)enteredAddress
{
    return [self.addressField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

- (void)addressChanged
{
    self.searchButton.enabled = !self.working && self.enteredAddress.length > 0;
    self.statusLabel.hidden = YES;
}

- (void)showStatus:(NSString *)message
{
    self.statusLabel.hidden = YES;
    if (self.working) RRReaderSetProgress(self, message);
    else RRReaderShowFeedback(self, message);
}

- (void)setWorking:(BOOL)working
{
    _working = working;
    self.searchButton.enabled = !working && self.enteredAddress.length > 0;
    self.addressField.enabled = !working;
    self.importButton.enabled = !working;
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField
{
    if (self.searchButton.enabled) [self search];
    return YES;
}

- (void)search
{
    NSString *address = self.enteredAddress;
    if (![address containsString:@"://"]) address = [@"https://" stringByAppendingString:address];
    NSURLComponents *components = [NSURLComponents componentsWithString:address];
    NSString *scheme = components.scheme.lowercaseString;
    NSURL *URL = components.URL;
    [self.view endEditing:YES];
    if (!URL || !components.host.length || components.user || components.password ||
        !([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"])) {
        [self showStatus:NSLocalizedString(@"reader.enter-a-valid-feed-or-website-address", nil)];
        return;
    }

    self.working = YES;
    if (self.subscribeRemotely) {
        [self submitRemoteAddress:URL.absoluteString];
        return;
    }
    self.statusLabel.hidden = YES;
    RRReaderSetProgress(self, NSLocalizedString(@"reader.looking-for-a-feed", nil));
    __weak typeof(self) weakSelf = self;
    [(RRAddFeedPresenter *)self.presenter findFeedAtURL:URL completion:^(NSString *feedURL) {
        RRAddFeedView *screen = weakSelf;
        if (!screen || screen.navigationController.topViewController != screen || !screen.view.window) return;
        if (!feedURL.length) {
            screen.working = NO; RRReaderShowFeedback(screen, NSLocalizedString(@"reader.no-rss-feed-found", nil)); return;
        }
        __block MWFeedInfo *found = nil;
        __block NSError *failure = nil;
        [[RRFeedLoader sharedLoader] loadFeed:feedURL infoBlock:^(MWFeedInfo *info){ found = info; } itemBlock:^(MWFeedItem *item){} errorBlock:^(NSError *error){ failure = error; } finishBlock:^{
            dispatch_async(dispatch_get_main_queue(), ^{
                RRAddFeedView *visible = weakSelf;
                if (!visible || visible.navigationController.topViewController != visible || !visible.viewIfLoaded.window) return;
                visible.working = NO;
                RRReaderSetProgress(visible, nil);
                if (failure || !found || !found.url.absoluteString.length) { RRReaderShowFeedback(visible, failure.localizedDescription ?: NSLocalizedString(@"reader.no-rss-feed-found", nil)); return; }
                NSArray *hubs = [[RPDataManager sharedManager] getAll:@"EntityHub" predicate:[NSPredicate predicateWithFormat:@"account.uuid == %@", self.localAccountID ?: RRAccountStore.localAccountID] key:nil value:nil sort:@"title" asc:YES] ?: @[];
                NSMutableOrderedSet *names = [NSMutableOrderedSet orderedSet];
                for (EntityHub *hub in hubs) if (hub.title.length) [names addObject:hub.title];
                RRAddFeedResultView *result = [RRAddFeedResultView new]; result.info = found; result.localAccountID = visible.localAccountID ?: RRAccountStore.localAccountID; result.folders = names.array;
                result.finished = ^{ [NSNotificationCenter.defaultCenter postNotificationName:@"RRMainListNeedUpdate" object:nil]; RRReaderShowGlobalFeedback(NSLocalizedString(@"reader.subscription-added", nil)); };
                [visible.navigationController pushViewController:result animated:YES];
            });
        } needUpdateIcon:NO];
    }];
}

- (void)submitRemoteAddress:(NSString *)address
{
    self.navigationController.modalInPresentation = YES;
    RRReaderButtonForBarItem(self.navigationItem.leftBarButtonItem).enabled = NO;
    [self showStatus:NSLocalizedString(@"reader.syncing", nil)];
    __weak typeof(self) weakSelf = self;
    self.subscribeRemotely(address, ^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RRAddFeedView *screen = weakSelf;
            if (!screen) return;
            screen.navigationController.modalInPresentation = NO;
            RRReaderButtonForBarItem(screen.navigationItem.leftBarButtonItem).enabled = YES;
            screen.working = NO;
            RRReaderSetProgress(screen, nil);
            if (error) {
                [screen showStatus:error.localizedDescription];
                return;
            }
            [screen dismissViewControllerAnimated:YES completion:screen.remoteSubscriptionAdded];
        });
    });
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    if (self.subscribeRemotely || self.localAccountID.length || self.presentedViewController) return;
    NSMutableArray *locals = [NSMutableArray array];
    for (NSDictionary *account in [RRAccountStore visibleAccounts:nil]) {
        if ([account[@"kind"] isEqualToString:@"local"]) [locals addObject:account];
    }
    if (locals.count == 1) {
        self.localAccountID = locals.firstObject[@"id"];
        return;
    }
    if (!locals.count) {
        self.localAccountID = RRAccountStore.localAccountID;
        return;
    }
    UIAlertController *selection = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.local-subscriptions", nil)
                                                                message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *account in locals) {
        [selection addAction:[UIAlertAction actionWithTitle:[RRAccountStore titleForAccount:account]
                                                  style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            self.localAccountID = account[@"id"];
        }]];
    }
    [selection addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.cancel", nil)
                                              style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        [self dismissViewControllerAnimated:YES completion:nil];
    }]];
    selection.popoverPresentationController.sourceView = self.view;
    selection.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:selection animated:YES completion:nil];
}

- (void)chooseOPML
{
    [self.view endEditing:YES];
    NSMutableArray<UTType *> *types = [NSMutableArray arrayWithObject:UTTypeXML];
    for (NSString *identifier in @[@"com.orzer.reader.opml", @"com.orzer.reader.opml2", @"com.orzer.reader.opml3"]) {
        UTType *type = [UTType typeWithIdentifier:identifier];
        if (type) [types addObject:type];
    }
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    if (!urls.firstObject) return;
    if (!self.localOPMLImported) {
        [RRAccountsViewController importOPMLAtURL:urls.firstObject fromController:self];
        return;
    }
    self.working = YES;
    [self showStatus:NSLocalizedString(@"reader.loading", nil)];
    self.navigationController.modalInPresentation = YES;
    self.navigationItem.leftBarButtonItem.enabled = NO;
    __weak typeof(self) weakSelf = self;
    [RRAccountStore importLocalOPMLAtURL:urls.firstObject accountID:self.localAccountID ?: RRAccountStore.localAccountID completion:^(NSError *error) {
        RRAddFeedView *screen = weakSelf;
        if (!screen) return;
        screen.working = NO;
        RRReaderSetProgress(screen, nil);
        screen.navigationController.modalInPresentation = NO;
        screen.navigationItem.leftBarButtonItem.enabled = YES;
        if (error) {
            [screen showStatus:error.localizedDescription];
            return;
        }
        [screen dismissViewControllerAnimated:YES completion:screen.localOPMLImported];
    }];
}

@end
