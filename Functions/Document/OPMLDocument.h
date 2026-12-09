//
//  OPMLDocument.h
//  rework-reader
//
//  Created by 张超 on 2019/3/14.
//  Copyright © 2019 orzer. All rights reserved.
//

#import <UIKit/UIKit.h>
@import mvc_base;

NS_ASSUME_NONNULL_BEGIN

@class NSManagedObject;

@interface OPMLOutline : MVPModel

@property (nonatomic, strong) NSString* text;
@property (nonatomic, strong) NSString* title;
@property (nonatomic, strong) NSString* type;
@property (nonatomic, strong) NSString* xmlUrl;
@property (nonatomic, strong) NSString* htmlUrl;

@property (nonatomic, strong) NSArray<OPMLOutline *> *subOutlines;

@end


@interface OPMLDocument : UIDocument
@property (nonatomic, strong, nullable) NSMutableArray<OPMLOutline*>* outlines;
@property (nonatomic, strong, nullable) NSString* headTitle;

+ (NSMutableArray<OPMLOutline *> *)outlinesForFeeds:(NSArray<NSManagedObject *> *)feeds
                                          folders:(NSArray<NSManagedObject *> *)folders;
- (void)addOutlineWithText:(NSString*)text title:(NSString*)title type:(NSString*)type xmlUrl:(NSString*)xmlUrl htmlUrl:(NSString*)htmlUrl;
@end

NS_ASSUME_NONNULL_END
