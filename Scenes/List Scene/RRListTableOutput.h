//
//  RRListTableOutput.h
//  rework-reader
//
//  Created by 张超 on 2019/4/25.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRTableOutput.h"

NS_ASSUME_NONNULL_BEGIN

@interface RRListTableOutput : RRTableOutput
{
    
}
@property (nonatomic, copy, nullable) NSString *readerAccountID;
@property (nonatomic, assign) BOOL allAccountsArticles;
@property (nonatomic, copy, nullable) dispatch_block_t articleSectionsChanged;
@property (nonatomic, copy, nullable) dispatch_block_t articleSectionsWillChange;
- (void)resetScrollReadTracking;
+ (nullable NSPredicate *)crossAccountScrollReadPredicateForArticleAccounts:(NSDictionary<NSString *, NSString *> *)accounts;
@end

NS_ASSUME_NONNULL_END
