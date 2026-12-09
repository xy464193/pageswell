//
//  AppDelegate.h
//  rework-reader
//
//  Created by 张超 on 2019/1/15.
//  Copyright © 2019 orzer. All rights reserved.
//

#import <UIKit/UIKit.h>
@interface AppDelegate : UIResponder <UIApplicationDelegate>

@property (strong, nonatomic) UIWindow *window;
// Non-nil means no UI, background refresh or imports may access the reader stores.
@property (nonatomic, copy, readonly, nullable) NSString *storageStartupMessage;
@property (nonatomic, copy, nullable) NSString *coldRestoreFeedback;
@property (nonatomic, copy, nullable) NSString *pwBackgroundRefreshOwner;

#if PW_INTERNAL_DIAGNOSTICS && !TARGET_OS_MACCATALYST
- (BOOL)pw109MatrixAvailable;
- (void)pw109RunMatrix:(void (^)(NSString *summary))completion;
#endif

- (void)prepareForBackground;
- (void)refreshAccountsOnEnteringForeground;

@end

