//
//  RRFeedArticleCell.m
//  rework-reader
//
//  Created by 张超 on 2019/2/14.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRFeedArticleCell.h"
#import "RRFeedArticleModel.h"
#import "RRFeedLoader.h"
#import "EntityFeedArticle+Ext.h"
@import DateTools;
@import SDWebImage;
@import oc_string;
#import "RRCoreDataModel.h"
@import RegexKitLite;
@import Classy;
#import "NSString+HTML.h"
#import "../Functions/Custom/RRReaderTheme.h"

@interface RRFeedArticleCell ()
@property (nonatomic, strong) NSLayoutConstraint *feedLabelBesideIcon;
@property (nonatomic, strong) NSLayoutConstraint *feedLabelWithoutIcon;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *inlineDateConstraints;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *stackedDateConstraints;
@property (nonatomic, weak) IBOutlet NSLayoutConstraint *thumbnailTitleTrailing;
@property (nonatomic, weak) IBOutlet NSLayoutConstraint *thumbnailSummaryTrailing;
@property (nonatomic, strong) NSLayoutConstraint *thumbnailFitsRow;
@property (nonatomic, strong) UIImageView *articleThumbnail;
@property (nonatomic, strong) NSURL *articleThumbnailURL;
@property (nonatomic, strong) id<SDWebImageOperation> articleThumbnailRequest;
@property (nonatomic) NSUInteger thumbnailGeneration;
@end

static const CGFloat RRArticleThumbnailWidth = 56;
static const CGFloat RRArticleThumbnailSpacing = 10;

@implementation RRFeedArticleCell

- (void)awakeFromNib {
    [super awakeFromNib];
    // Initialization code
    self.i1.image = nil;
    if (!self.i2 && self.i1) {
        UIImageView *dot = [UIImageView new];
        dot.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:dot];
        self.i2 = dot;
        [NSLayoutConstraint activateConstraints:@[
            [dot.centerYAnchor constraintEqualToAnchor:self.i1.centerYAnchor],
            [dot.leadingAnchor constraintEqualToAnchor:self.i1.trailingAnchor constant:1],
            [dot.widthAnchor constraintEqualToConstant:7],
            [dot.heightAnchor constraintEqualToConstant:7],
        ]];
    }
    self.i2.image = nil;
    self.i1.contentMode = UIViewContentModeCenter;
    self.i2.contentMode = UIViewContentModeCenter;
    
    self.selectionStyle = UITableViewCellSelectionStyleDefault;
    self.backgroundConfiguration = nil;
    self.backgroundColor = RRReaderCanvasColor();
    self.contentView.backgroundColor = UIColor.clearColor;
    self.backgroundView = [UIView new];
    self.backgroundView.backgroundColor = RRReaderCanvasColor();
    self.selectedBackgroundView = [UIView new];
    UIView *selection = [UIView new];
    selection.translatesAutoresizingMaskIntoConstraints = NO;
    selection.backgroundColor = RRReaderSurfaceColor();
    selection.layer.cornerRadius = 8;
    [self.selectedBackgroundView addSubview:selection];
    [NSLayoutConstraint activateConstraints:@[
        [selection.leadingAnchor constraintEqualToAnchor:self.selectedBackgroundView.leadingAnchor constant:12],
        [selection.trailingAnchor constraintEqualToAnchor:self.selectedBackgroundView.trailingAnchor constant:-12],
        [selection.topAnchor constraintEqualToAnchor:self.selectedBackgroundView.topAnchor constant:2],
        [selection.bottomAnchor constraintEqualToAnchor:self.selectedBackgroundView.bottomAnchor constant:-2]
    ]];
    self.titleLabel.cas_styleClass = nil;
    self.feedLabel.cas_styleClass = nil;
    self.dateLabel.cas_styleClass = nil;
    self.detialLabel.cas_styleClass = nil;
    self.titleLabel.font = RRReaderFont(UIFontTextStyleHeadline, 16, UIFontWeightSemibold);
    self.titleLabel.textColor = RRReaderTextColor();
    self.titleLabel.adjustsFontForContentSizeCategory = YES;
    self.titleLabel.numberOfLines = 2;
    self.feedLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightMedium);
    self.feedLabel.textColor = RRReaderAccentColor();
    self.feedLabel.adjustsFontForContentSizeCategory = YES;
    self.dateLabel.font = RRReaderFont(UIFontTextStyleCaption1, 12, UIFontWeightRegular);
    self.dateLabel.textColor = RRReaderMutedColor();
    self.dateLabel.adjustsFontForContentSizeCategory = YES;
    self.detialLabel.font = RRReaderFont(UIFontTextStyleBody, 14, UIFontWeightRegular);
    self.detialLabel.textColor = RRReaderMutedColor();
    self.detialLabel.adjustsFontForContentSizeCategory = YES;
    self.detialLabel.numberOfLines = 2;
    self.detialLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.iconView.layer.cornerRadius = 5;
    self.iconView.clipsToBounds = YES;
    NSMutableArray<NSLayoutConstraint *> *inlineDateConstraints = [NSMutableArray array];
    for (NSLayoutConstraint *constraint in self.contentView.constraints) {
        if (constraint.firstItem == self.feedLabel && constraint.firstAttribute == NSLayoutAttributeLeading
            && constraint.secondItem == self.iconView) {
            self.feedLabelBesideIcon = constraint;
            self.feedLabelWithoutIcon = [self.feedLabel.leadingAnchor constraintEqualToAnchor:self.titleLabel.leadingAnchor];
        } else if ((constraint.firstItem == self.dateLabel && constraint.secondItem == self.feedLabel) ||
                   (constraint.firstItem == self.i1 && constraint.secondItem == self.dateLabel)) {
            [inlineDateConstraints addObject:constraint];
        }
    }
    if (inlineDateConstraints.count && self.i1) {
        self.inlineDateConstraints = inlineDateConstraints;
        self.stackedDateConstraints = @[
            [self.dateLabel.leadingAnchor constraintEqualToAnchor:self.titleLabel.leadingAnchor],
            [self.dateLabel.topAnchor constraintEqualToAnchor:self.feedLabel.bottomAnchor constant:4],
            [self.titleLabel.topAnchor constraintGreaterThanOrEqualToAnchor:self.dateLabel.bottomAnchor constant:4],
            [self.i1.centerYAnchor constraintEqualToAnchor:self.feedLabel.centerYAnchor],
            [self.i1.trailingAnchor constraintLessThanOrEqualToAnchor:self.contentView.layoutMarginsGuide.trailingAnchor constant:-12],
        ];
        [self updateMetadataLayout];
    }
    if (self.thumbnailTitleTrailing) {
        UIImageView *thumbnail = [UIImageView new];
        thumbnail.translatesAutoresizingMaskIntoConstraints = NO;
        thumbnail.contentMode = UIViewContentModeScaleAspectFill;
        thumbnail.layer.cornerRadius = 6;
        thumbnail.clipsToBounds = YES;
        thumbnail.hidden = YES;
        thumbnail.accessibilityIdentifier = @"reader-article-thumbnail";
        [self.contentView addSubview:thumbnail];
        self.articleThumbnail = thumbnail;
        self.thumbnailFitsRow = [thumbnail.bottomAnchor constraintLessThanOrEqualToAnchor:self.contentView.bottomAnchor constant:-10];
        [NSLayoutConstraint activateConstraints:@[
            [thumbnail.trailingAnchor constraintEqualToAnchor:self.contentView.layoutMarginsGuide.trailingAnchor constant:-4],
            [thumbnail.topAnchor constraintEqualToAnchor:self.titleLabel.topAnchor],
            [thumbnail.widthAnchor constraintEqualToConstant:RRArticleThumbnailWidth],
            [thumbnail.heightAnchor constraintEqualToConstant:RRArticleThumbnailWidth],
        ]];
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection
{
    [super traitCollectionDidChange:previousTraitCollection];
    if (![self.traitCollection.preferredContentSizeCategory isEqual:previousTraitCollection.preferredContentSizeCategory]) {
        [self updateMetadataLayout];
    }
}

- (void)updateMetadataLayout
{
    if (!self.stackedDateConstraints.count) return;
    BOOL stacked = UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory);
    [NSLayoutConstraint deactivateConstraints:stacked ? self.inlineDateConstraints : self.stackedDateConstraints];
    [NSLayoutConstraint activateConstraints:stacked ? self.stackedDateConstraints : self.inlineDateConstraints];
    self.dateLabel.textAlignment = stacked ? NSTextAlignmentNatural : NSTextAlignmentRight;
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    [super setSelected:selected animated:animated];
//    //NSLog(@"%@",@(selected));
    // Configure the view for the selected state
}

- (void)loadModel:(id<MVPModelProtocol>)model
{
    [super loadModel:model];
    self.feedLabel.font = RRReaderFont(UIFontTextStyleSubheadline, 13, UIFontWeightMedium);
    self.dateLabel.font = RRReaderFont(UIFontTextStyleCaption1, 12, UIFontWeightRegular);
    self.detialLabel.font = RRReaderFont(UIFontTextStyleBody, 14, UIFontWeightRegular);
    if ([model isKindOfClass:EntityFeedArticle.class]) {
        NSString *uuid = ((EntityFeedArticle *)model).uuid;
        self.accessibilityIdentifier = uuid.length ? [@"reader-article-" stringByAppendingString:uuid] : nil;
    } else {
        self.accessibilityIdentifier = nil;
    }
    BOOL showsIcon = RRReaderShowsFeedIcons();
    self.iconView.hidden = !showsIcon;
    if (showsIcon) {
        self.feedLabelWithoutIcon.active = NO;
        self.feedLabelBesideIcon.active = YES;
    } else {
        self.feedLabelBesideIcon.active = NO;
        self.feedLabelWithoutIcon.active = YES;
    }
    
    if ([model isKindOfClass:[RRFeedArticleModel class]]) {
        RRFeedArticleModel* m = (id)model;
        self.titleLabel.text = [m.title stringByDecodingHTMLEntities];
        NSDate* date = m.date;
        NSString* des = @"";
        if (date) {
            des = [NSString stringWithFormat:@"%@ · %@  · ",[date timeAgoSinceNow],[[RRFeedLoader sharedLoader].shortDateAndTimeFormatter stringFromDate:date]];
        }
        
        if (m.summary.length > 30 || m.content.length > 30) {
            NSString* temp = m.content.length > 30 ? m.content : m.summary;
            temp = [temp stringByConvertingHTMLToPlainText];
            //        ////NSLog(@"%@ %@",@(temp.length),temp);
            des = [des stringByAppendingFormat:NSLocalizedString(@"reader.article.reading-duration", nil), (float)temp.length/300];
        }
        self.dateLabel.text = des;
        
        if (m.feed) {
            self.feedLabel.text = m.feed.title;
            
            if (m.feed.icon) {
                if ([m.feed.icon hasPrefix:@"http"]) {
                    [self.iconView sd_setImageWithURL:[NSURL URLWithString:m.feed.icon] placeholderImage:[UIImage imageNamed:@"favicon"]];
                }
                else {
                    [self.iconView setImage:[UIImage imageNamed:m.feed.icon]];
                }
            }
            else {
                [self.iconView setImage:[UIImage imageNamed:@"favicon"]];
            }
        }
        else if(m.feedEntity)
        {
            self.feedLabel.text = m.feedEntity.title;
            
            if (m.feedEntity.icon) {
                if ([m.feedEntity.icon hasPrefix:@"http"]) {
                    [self.iconView sd_setImageWithURL:[NSURL URLWithString:m.feedEntity.icon] placeholderImage:[UIImage imageNamed:@"favicon"]];
                }
                else {
                   [self.iconView setImage:[UIImage imageNamed:m.feedEntity.icon]];
                }
            }
            else {
                [self.iconView setImage:[UIImage imageNamed:@"favicon"]];
            }
        }
        else {
            self.feedLabel.text = m.retainedFeedTitle.length ? m.retainedFeedTitle : NSLocalizedString(@"reader.no-feed", nil);
            [self.iconView setImage:[UIImage imageNamed:@"favicon"]];
        }
        [self applyUnread:!m.readed liked:m.liked];
    }
    else if([model isKindOfClass:[EntityFeedArticle class]])
    {
        EntityFeedArticle* m = model;
        self.titleLabel.text = [m.title stringByDecodingHTMLEntities];
        NSDate* date = m.date;
        ////NSLog(@"%@ %@",m.date,m.updated);
        NSString* des = @"";
        if (date) {
//            des = [NSString stringWithFormat:@"%@ · %@  · ",[date timeAgoSinceNow],[[RRFeedLoader sharedLoader].shrotDateAndTimeFormatter stringFromDate:date]];
            des = [NSString stringWithFormat:@"%@ · ",[date timeAgoSinceNow]];
        }
        
        NSString* temp = [m showContent];
        des = [des stringByAppendingFormat:NSLocalizedString(@"reader.article.reading-duration", nil), (float)temp.length/300];
        self.dateLabel.text = des;
        
        if (m.feed) {
            self.feedLabel.text = [m.feed.title stringByDecodingHTMLEntities];
            
            if (m.feed.icon) {
                if ([m.feed.icon hasPrefix:@"http"]) {
                    [self.iconView sd_setImageWithURL:[NSURL URLWithString:m.feed.icon] placeholderImage:[UIImage imageNamed:@"favicon"]];
                }
                else {
                     [self.iconView setImage:[UIImage imageNamed:m.feed.icon]];
                }
            }
            else {
                [self.iconView setImage:[UIImage imageNamed:@"favicon"]];
            }
        }
        else {
            [self.iconView setImage:[UIImage imageNamed:@"favicon"]];
            NSString *retainedTitle = [m valueForKey:@"retainedFeedTitle"];
            self.feedLabel.text = retainedTitle.length ? retainedTitle : NSLocalizedString(@"reader.no-feed", nil);
        }
        
        [self applyUnread:!m.readed liked:m.liked];
        
        [self mvp_bindModel:model withProperties:@[@"liked",@"readed"]];
        
        if (self.detialLabel) {
            if ([[NSUserDefaults standardUserDefaults] boolForKey:@"kHideArticleDetial"]) {
                self.detialLabel.text = @"";
            }
            else {
               self.detialLabel.text = temp;
            }
        }
    }
    [self updateThumbnailForArticle:model];
}

// Cache immutable extraction inputs by object ID, never managed objects or index paths.
// A changed article body/link/enclosure naturally misses the old entry.
+ (NSURL *)thumbnailURLForArticle:(id)article
{
    if (![NSUserDefaults.standardUserDefaults boolForKey:RRReaderShowsArticleThumbnailsKey]) return nil;
    if ([article isKindOfClass:RRFeedArticleModel.class]) {
        RRFeedArticleModel *model = article;
        return [RRFeedArticleModel thumbnailURLForContent:model.content summary:model.summary enclosures:model.enclosures articleLink:model.link];
    }
    if (![article isKindOfClass:EntityFeedArticle.class]) return nil;
    EntityFeedArticle *entity = article;
    NSArray<NSString *> *key = @[[entity.content copy] ?: @"", [entity.summary copy] ?: @"",
                                [entity.enclosures copy] ?: @"", [entity.link copy] ?: @""];
    static NSCache<NSManagedObjectID *, NSArray *> *metadata;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        metadata = [NSCache new];
        metadata.countLimit = 128;
        metadata.totalCostLimit = 2 * 1024 * 1024;
    });
    NSManagedObjectID *identity = entity.objectID;
    NSArray *cached = [metadata objectForKey:identity];
    if ([cached.firstObject isEqual:key]) return cached.lastObject == NSNull.null ? nil : cached.lastObject;
    NSData *data = [key[2] dataUsingEncoding:NSUTF8StringEncoding];
    id enclosures = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSURL *url = [RRFeedArticleModel thumbnailURLForContent:key[0] summary:key[1] enclosures:enclosures articleLink:key[3]];
    NSUInteger cost = 0;
    for (NSString *value in key) cost += value.length * sizeof(unichar);
    if (cost <= metadata.totalCostLimit) [metadata setObject:@[key, (id)url ?: NSNull.null] forKey:identity cost:cost];
    return url;
}

+ (NSCache<NSURL *, NSDate *> *)thumbnailFailures
{
    static NSCache<NSURL *, NSDate *> *failures;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        failures = [NSCache new];
        failures.countLimit = 128;
    });
    return failures;
}

+ (BOOL)thumbnailUnavailableForURL:(NSURL *)url
{
    NSDate *until = [[self thumbnailFailures] objectForKey:url];
    if (until.timeIntervalSinceNow > 0) return YES;
    if (until) [[self thumbnailFailures] removeObjectForKey:url];
    return NO;
}

+ (void)recordThumbnailResultForURL:(NSURL *)url image:(UIImage *)image error:(NSError *)error
{
    if (image) [[self thumbnailFailures] removeObjectForKey:url];
    // 4.4.8 reports undecodable/empty image data in its own domain. HTTP failures
    // may instead be reported as cancellation; do not blacklist transport errors.
    else if ([error.domain isEqualToString:SDWebImageErrorDomain] && error.code == 0) {
        [[self thumbnailFailures] setObject:[NSDate dateWithTimeIntervalSinceNow:300] forKey:url];
    }
}

- (void)cancelArticleThumbnailRequest
{
    self.thumbnailGeneration++;
    [self.articleThumbnailRequest cancel];
    self.articleThumbnailRequest = nil;
}

- (void)updateThumbnailForArticle:(id)article
{
    if (!self.articleThumbnail) return;
    NSURL *url = [RRFeedArticleCell thumbnailURLForArticle:article];
    SDWebImageManager *manager = SDWebImageManager.sharedManager;
    UIImage *cached = url ? [manager.imageCache imageFromMemoryCacheForKey:[manager cacheKeyForURL:url]] : nil;
    if (url && [self.articleThumbnailURL isEqual:url]) {
        // A repeat binding must not collapse a slot or clear a pending/ready image.
        if (cached && !self.articleThumbnail.hidden) {
            self.articleThumbnail.image = cached;
            self.articleThumbnail.backgroundColor = UIColor.clearColor;
        }
        return;
    }
    [self cancelArticleThumbnailRequest];
    self.articleThumbnailURL = url;
    self.articleThumbnail.image = cached;
    BOOL shown = url && (cached || ![RRFeedArticleCell thumbnailUnavailableForURL:url]);
    [self showArticleThumbnail:shown];
    if (!shown || cached) return;
    [self startArticleThumbnailRequestForURL:url generation:self.thumbnailGeneration];
}

- (void)startArticleThumbnailRequestForURL:(NSURL *)url generation:(NSUInteger)generation
{
    __weak typeof(self) weakSelf = self;
    self.articleThumbnailRequest = [SDWebImageManager.sharedManager loadImageWithURL:url
        options:SDWebImageScaleDownLargeImages | SDWebImageRetryFailed progress:nil
        completed:^(UIImage *image, NSData *data, NSError *error, SDImageCacheType cacheType, BOOL finished, NSURL *loadedURL) {
        if (finished) [weakSelf finishArticleThumbnailForURL:url generation:generation image:image error:error];
    }];
}

- (void)finishArticleThumbnailForURL:(NSURL *)url generation:(NSUInteger)generation image:(UIImage *)image error:(NSError *)error
{
    if (generation != self.thumbnailGeneration || ![self.articleThumbnailURL isEqual:url]) return;
    self.articleThumbnailRequest = nil;
    [RRFeedArticleCell recordThumbnailResultForURL:url image:image error:error];
    // Only pixels change after binding. A failed slot is released on reuse,
    // not while UIKit is displaying/sizing this row.
    if (image && !self.articleThumbnail.hidden) {
        self.articleThumbnail.image = image;
        self.articleThumbnail.backgroundColor = UIColor.clearColor;
    }
}

- (void)showArticleThumbnail:(BOOL)shown
{
    self.articleThumbnail.hidden = !shown;
    self.articleThumbnail.backgroundColor = shown && !self.articleThumbnail.image ? RRReaderSurfaceColor() : UIColor.clearColor;
    self.thumbnailFitsRow.active = shown;
    CGFloat trailing = -(4 + (shown ? RRArticleThumbnailWidth + RRArticleThumbnailSpacing : 0));
    self.thumbnailTitleTrailing.constant = trailing;
    self.thumbnailSummaryTrailing.constant = trailing;
}

- (void)mvp_value:(id)value updateForKeypath:(NSString *)keypath
{
    dispatch_async(dispatch_get_main_queue(), ^{
        EntityFeedArticle *article = [self valueForKey:@"model"];
        if (article) [self applyUnread:!article.readed liked:article.liked];
    });
}

- (void)applyUnread:(BOOL)unread liked:(BOOL)liked
{
    UIImage *dot = unread ? [RRReaderSymbol(@"circle.fill", 7) imageWithTintColor:UIColor.systemGrayColor renderingMode:UIImageRenderingModeAlwaysOriginal] : nil;
    self.i1.image = liked ? RRReaderSymbol(@"star.fill", 11) : nil;
    self.i2.image = dot;
    self.i1.tintColor = RRReaderAccentColor();
    BOOL dimmed = !unread && RRReaderDimsReadArticles();
    self.titleLabel.font = RRReaderFont(UIFontTextStyleHeadline, 16, unread ? UIFontWeightSemibold : UIFontWeightRegular);
    self.titleLabel.textColor = dimmed ? RRReaderMutedColor() : RRReaderTextColor();
    self.feedLabel.textColor = dimmed ? RRReaderMutedColor() : RRReaderAccentColor();
    self.detialLabel.textColor = dimmed ? RRReaderMutedColor() : RRReaderTextColor();
    self.accessibilityLabel = [NSString stringWithFormat:NSLocalizedString(@"reader.accessibility.article-description", nil), self.titleLabel.text ?: NSLocalizedString(@"reader.articles", nil), self.feedLabel.text ?: @"", unread ? NSLocalizedString(@"reader.unread", nil) : NSLocalizedString(@"reader.read", nil), liked ? NSLocalizedString(@"reader.article.starred-accessibility-suffix", nil) : @""];
    
}

- (void)dealloc
{
    [self.articleThumbnailRequest cancel];
}

- (void)prepareForReuse
{
    [super prepareForReuse];
    self.accessibilityIdentifier = nil;
    self.accessibilityLabel = nil;
    self.i1.image = nil;
    self.i2.image = nil;
    [self cancelArticleThumbnailRequest];
    self.articleThumbnailURL = nil;
    self.articleThumbnail.image = nil;
    [self showArticleThumbnail:NO];
}

@end
