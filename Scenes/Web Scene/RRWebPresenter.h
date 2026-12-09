//
//  RRWebPresenter.h
//  rework-reader
//
//  Created by 张超 on 2019/2/13.
//  Copyright © 2019 orzer. All rights reserved.
//

@import mvc_base;
#import "RRProvideDataProtocol.h"
NS_ASSUME_NONNULL_BEGIN

@interface RRWebPresenter : MVPPresenter <RRProvideDataProtocol>

- (void)sharePDFData:(nullable NSData *)data title:(nullable NSString *)title sender:(nullable UIBarButtonItem *)sender;

@end

NS_ASSUME_NONNULL_END
