#import "RRWebHandler.h"
@import SDWebImage;
#import "RROfflineReading.inc"

@interface RRWebHandler ()
@property(nonatomic,strong) NSMapTable<id<WKURLSchemeTask>,id<SDWebImageOperation>> *operations;
@property(nonatomic,strong) NSHashTable<id<WKURLSchemeTask>> *active;
@end
@implementation RRWebHandler
- (instancetype)init
{
    if((self=[super init])){ _operations=[NSMapTable strongToStrongObjectsMapTable]; _active=[NSHashTable hashTableWithOptions:NSPointerFunctionsStrongMemory]; } return self;
}
- (void)webView:(WKWebView *)webView startURLSchemeTask:(id<WKURLSchemeTask>)task
{
    NSURL *requestURL=task.request.URL;
    if([requestURL.scheme isEqualToString:@"local"]){
        NSString *name=[requestURL.absoluteString hasPrefix:@"local://"]?[requestURL.absoluteString substringFromIndex:8]:@"";
        UIImage *image=[UIImage imageNamed:name]; NSData *data=image?UIImagePNGRepresentation(image):nil;
        if(!data.length){[task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorFileDoesNotExist userInfo:nil]]; return;}
        [task didReceiveResponse:[[NSURLResponse alloc] initWithURL:requestURL MIMEType:@"image/png" expectedContentLength:data.length textEncodingName:nil]];[task didReceiveData:data];[task didFinish];return;
    }
    NSString *address=requestURL.absoluteString; NSURL *url=[address hasPrefix:@"inner"]?[NSURL URLWithString:[address substringFromIndex:5]]:nil;
    if(!url.host.length || url.user || url.password || ![@[@"http",@"https"] containsObject:url.scheme.lowercaseString ?: @""]){[task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadURL userInfo:nil]];return;}
    [self.active addObject:task]; __weak typeof(self) weakSelf=self;
    id<SDWebImageOperation> operation=RRLoadArticleImage(RRImageManager(),url,^(UIImage *image,NSData *bytes,NSError *error,BOOL persisted){
        RRWebHandler *handler=weakSelf; if(![handler.active containsObject:task])return;
        [handler.active removeObject:task];[handler.operations removeObjectForKey:task];
        if(error||!bytes.length){[task didFailWithError:error?:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotDecodeContentData userInfo:nil]];return;}
        NSString *mime=@"image/png"; switch([NSData sd_imageFormatForImageData:bytes]){case SDImageFormatJPEG:mime=@"image/jpeg";break;case SDImageFormatGIF:mime=@"image/gif";break;case SDImageFormatWebP:mime=@"image/webp";break;case SDImageFormatTIFF:mime=@"image/tiff";break;case SDImageFormatPNG:break;default:bytes=UIImagePNGRepresentation(image);break;}
        if(!bytes.length){[task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotDecodeContentData userInfo:nil]];return;}
        [task didReceiveResponse:[[NSURLResponse alloc] initWithURL:requestURL MIMEType:mime expectedContentLength:bytes.length textEncodingName:nil]];[task didReceiveData:bytes];[task didFinish];
    });
    if(operation && [self.active containsObject:task])[self.operations setObject:operation forKey:task];
}
- (void)webView:(WKWebView *)webView stopURLSchemeTask:(id<WKURLSchemeTask>)task
{
    [self.active removeObject:task]; [[self.operations objectForKey:task] cancel]; [self.operations removeObjectForKey:task];
}
- (void)dealloc { for(id<SDWebImageOperation> operation in self.operations.objectEnumerator)[operation cancel]; }
@end
