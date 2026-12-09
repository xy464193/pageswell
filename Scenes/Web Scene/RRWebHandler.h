//
//  RRWebHandler.h
//  rework-reader
//
//  Created by 张超 on 2019/2/16.
//  Copyright © 2019 orzer. All rights reserved.
//

#import <Foundation/Foundation.h>
@import WebKit;
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Shared article image pipeline and foreground offline work coordinator.
FOUNDATION_EXPORT NSString *RRReaderCachedImageHTML(NSString *html, NSURL * _Nullable baseURL);
FOUNDATION_EXPORT void RRReaderOfflineDidBecomeActive(UIScene *scene);
FOUNDATION_EXPORT void RRReaderOfflineDidResignActive(UIScene *scene);
FOUNDATION_EXPORT UIImage * _Nullable RRReaderCachedImageForURL(NSURL *url);
@interface RRWebHandler : NSObject <WKURLSchemeHandler>

@end

NS_ASSUME_NONNULL_END
