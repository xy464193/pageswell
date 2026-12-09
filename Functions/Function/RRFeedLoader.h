//
//  RRFeedLoader.h
//  rework-reader
//
//  Created by 张超 on 2019/2/13.
//  Copyright © 2019 orzer. All rights reserved.
//

#import <Foundation/Foundation.h>
//@import Fork_MWFeedParser;
#import "MWFeedItem.h"
#import "MWFeedInfo.h"
@class UIViewController;
#import "FMFeedParserOperation.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const RRLocalLastRefreshKey;
extern NSString *const RRAccountRefreshStateDidChange;


@interface RRFeedLoader : NSObject
{
    
}
@property (nonatomic) BOOL loading;

- (void)setQualityLevel:(NSQualityOfService)service;

+ (instancetype)sharedLoader;

- (void)refreshAccountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
- (void)refreshAccountID:(NSString *)accountID resultCompletion:(void (^)(NSNumber * _Nullable savedArticles, NSError * _Nullable error))completion;
- (void)refreshAccountID:(NSString *)accountID backgroundOwner:(nullable NSString *)owner resultCompletion:(void (^)(NSNumber * _Nullable savedArticles, NSError * _Nullable error))completion;
- (void)cancelBackgroundRefreshesForOwner:(NSString *)owner;
- (BOOL)isRefreshingAccountID:(NSString *)accountID;
- (BOOL)isRefreshingAnyAccount;
- (BOOL)hasActiveForegroundRefreshes;
- (void)markForegroundRefreshesExpired;
- (void)refreshLocalAccountAfterImport:(void (^)(NSError * _Nullable error))completion;
- (void)refreshLocalAccountAfterImportForAccountID:(NSString *)accountID completion:(void (^)(NSError * _Nullable error))completion;
- (void)performAfterLocalRefresh:(dispatch_block_t)change;


- (FMFeedParserOperation*)loadFeed:(NSString*)url
       infoBlock:(void(^)(MWFeedInfo* info))infoblock
       itemBlock:(void(^)(MWFeedItem* item))itemblock
      errorBlock:(void(^)(NSError* error))errblock
     finishBlock:(void(^)(void))finishblock
  needUpdateIcon:(BOOL)need;

- (NSArray*)reloadAll:(NSArray<NSString*>*)feedURIs
        infoBlock:(void(^)(MWFeedInfo* info))infoblock
        itemBlock:(void(^)(MWFeedInfo* info,MWFeedItem* item))itemblock
       errorBlock:(void(^)(NSString* infoURL,NSError* error))errblock
      finishBlock:(void(^)(void))finishblock;

- (void)cancel:(FMFeedParserOperation*)operation;

@property (nonatomic, strong) NSDateFormatter* shortDateFormatter;
@property (nonatomic, strong) NSDateFormatter* shortDateAndTimeFormatter;

- (__kindof UIViewController*)feedItem:(NSString*)url
                            errorBlock:(void(^)(NSError* error))errblock
                           finishBlock:(void(^)(void))finishblock;

- (__kindof UIViewController*)feedItem:(NSString*)url
                            errorBlock:(void(^)(NSError* error))errblock
                           cancelBlock:(void(^)(void))cancelBlock
                           finishBlock:(void(^)(void))finishblock;
- (void)canncelCurrentFeed;



- (void)refresh:(NSArray*)origin endRefreshBlock:(void (^ _Nullable)(void))endBlock finishBlock:(void (^)(NSUInteger all,NSUInteger error, NSUInteger article))finishBlock;
- (void)refresh:(NSArray*)origin endRefreshBlock:(void (^)(void))endBlock progress:(void(^ _Nullable)(NSUInteger current,NSUInteger all))progressblock finishBlock:(void (^)(NSUInteger all,NSUInteger error, NSUInteger article))finishBlock;
/// Restrict parsed articles and feed status to one Local account, even for duplicate RSS URLs.
- (void)refresh:(NSArray *)origin accountID:(nullable NSString *)accountID endRefreshBlock:(void (^ _Nullable)(void))endBlock finishBlock:(void (^)(NSUInteger all, NSUInteger errors, NSUInteger articles))finishBlock;


@end

NS_ASSUME_NONNULL_END
