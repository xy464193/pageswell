//
//  RRSplitViewController.m
//  rework-reader
//
//  Created by 张超 on 2019/3/21.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRSplitViewController.h"
#import "../CoreData/RRAccountStore.h"
#import "../Custom/RRReaderTheme.h"

@interface RRReaderPlaceholderViewController : UIViewController
@property (nonatomic, weak) UILabel *messageLabel;
@end

@implementation RRReaderPlaceholderViewController

- (void)viewDidLoad
{
    [super viewDidLoad];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(accountsDidChange:) name:RRAccountsDidChangeNotification object:nil];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    self.navigationItem.leftBarButtonItem = self.splitViewController.displayModeButtonItem;
    [self accountsDidChange:nil];
}

- (void)accountsDidChange:(NSNotification *)notification
{
    dispatch_async(dispatch_get_main_queue(), ^{
        self.messageLabel.hidden = [RRAccountStore visibleAccounts:nil].count == 0;
    });
}

@end

@implementation RRSplitViewController

+ (UINavigationController *)readerPlaceholder
{
    RRReaderPlaceholderViewController *placeholder = [RRReaderPlaceholderViewController new];
    placeholder.view.backgroundColor = RRReaderCanvasColor();
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = NSLocalizedString(@"reader.select-an-article-to-start-reading", nil);
    label.accessibilityIdentifier = @"reader-split-placeholder";
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    label.font = RRReaderFont(UIFontTextStyleBody, 17, UIFontWeightRegular);
    label.adjustsFontForContentSizeCategory = YES;
    label.textColor = RRReaderMutedColor();
    [placeholder.view addSubview:label];
    placeholder.messageLabel = label;
    UILayoutGuide *safeArea = placeholder.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [label.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [label.centerYAnchor constraintEqualToAnchor:safeArea.centerYAnchor],
        [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:safeArea.leadingAnchor constant:24],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:safeArea.trailingAnchor constant:-24]
    ]];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:placeholder];
    UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
    [appearance configureWithOpaqueBackground];
    appearance.backgroundColor = RRReaderCanvasColor();
    appearance.shadowColor = UIColor.clearColor;
    navigation.navigationBar.standardAppearance = appearance;
    navigation.navigationBar.scrollEdgeAppearance = appearance;
    return navigation;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.restorationIdentifier = @"RRSplitViewController";
    // Do any additional setup after loading the view.
}

/*
#pragma mark - Navigation

// In a storyboard-based application, you will often want to do a little preparation before navigation
- (void)prepareForSegue:(UIStoryboardSegue *)segue sender:(id)sender {
    // Get the new view controller using [segue destinationViewController].
    // Pass the selected object to the new view controller.
}
*/

- (UIStatusBarStyle)preferredStatusBarStyle
{
    return [[self.viewControllers firstObject] preferredStatusBarStyle];
}

@end
