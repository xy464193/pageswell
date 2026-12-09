//
//  OPMLDocument.m
//  rework-reader
//
//  Created by 张超 on 2019/3/14.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "OPMLDocument.h"
@import CoreData;
@import KissXML;
@interface OPMLDocument ()
@property (nonatomic, strong) NSMutableString* content;
@property (nonatomic, strong) DDXMLDocument* xmlDocument;

@property (nonatomic, strong) NSString* title;

@end

@implementation OPMLOutline

- (instancetype)initWithElement:(DDXMLElement*)element
{
    self = [super init];
    if (self) {
//        //NSLog(@"%@",element);
        NSDictionary* d = [element attributesAsDictionary];
//        //NSLog(@"%@",d);
        self.text = d[@"text"];
        self.title = d[@"title"];
        self.type = d[@"type"];
        self.xmlUrl = d[@"xmlUrl"];
        self.htmlUrl = d[@"htmlUrl"];
        
        NSMutableArray* m = [[NSMutableArray alloc] init];
        NSArray* a = [element elementsForName:@"outline"];
        [a enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            OPMLOutline* o = [[OPMLOutline alloc] initWithElement:obj];
            [m addObject:o];
        }];
        self.subOutlines = [m copy];
    }
    return self;
}

- (NSString *)description
{
    return [NSString stringWithFormat:@"%@ %@ %@ child:%@",[super description],self.text,self.title,@(self.subOutlines.count)];
}

@end

@implementation OPMLDocument

+ (NSMutableArray<OPMLOutline *> *)outlinesForFeeds:(NSArray<NSManagedObject *> *)feeds
                                          folders:(NSArray<NSManagedObject *> *)folders
{
    NSMutableArray<OPMLOutline *> *result = [NSMutableArray array];
    NSMutableDictionary<NSManagedObjectID *, OPMLOutline *> *feedOutlines = [NSMutableDictionary dictionary];
    NSMutableArray<NSManagedObjectID *> *feedOrder = [NSMutableArray array];
    for (NSManagedObject *feed in feeds) {
        NSURL *url = [feed valueForKey:@"url"];
        if (!url.absoluteString.length) continue;
        OPMLOutline *outline = [OPMLOutline new];
        outline.title = [feed valueForKey:@"title"] ?: url.absoluteString;
        outline.text = outline.title;
        outline.type = @"rss";
        outline.xmlUrl = url.absoluteString;
        outline.htmlUrl = [feed valueForKey:@"link"];
        feedOutlines[feed.objectID] = outline;
        [feedOrder addObject:feed.objectID];
    }
    NSMutableSet<NSManagedObjectID *> *grouped = [NSMutableSet set];
    for (NSManagedObject *folder in folders) {
        NSString *name = [folder valueForKey:@"title"];
        if (!name.length) continue;
        NSSet<NSManagedObject *> *members = [folder valueForKey:@"infos"];
        NSSet<NSManagedObjectID *> *memberIDs = [members valueForKey:@"objectID"];
        NSMutableArray<OPMLOutline *> *children = [NSMutableArray array];
        for (NSManagedObjectID *feedID in feedOrder) {
            if (![memberIDs containsObject:feedID]) continue;
            [children addObject:feedOutlines[feedID]];
            [grouped addObject:feedID];
        }
        OPMLOutline *outline = [OPMLOutline new];
        outline.title = name;
        outline.text = name;
        outline.subOutlines = children;
        [result addObject:outline];
    }
    for (NSManagedObjectID *feedID in feedOrder) {
        if (![grouped containsObject:feedID]) [result addObject:feedOutlines[feedID]];
    }
    return result;
}

static DDXMLElement *RRExportOutline(OPMLOutline *outline)
{
    DDXMLElement *element = [DDXMLElement elementWithName:@"outline"];
    [element addAttributeWithName:@"text" stringValue:outline.text ?: outline.title ?: @""];
    if (outline.title.length) [element addAttributeWithName:@"title" stringValue:outline.title];
    if (outline.type.length) [element addAttributeWithName:@"type" stringValue:outline.type];
    if (outline.xmlUrl.length) [element addAttributeWithName:@"xmlUrl" stringValue:outline.xmlUrl];
    if (outline.htmlUrl.length) [element addAttributeWithName:@"htmlUrl" stringValue:outline.htmlUrl];
    for (OPMLOutline *child in outline.subOutlines) [element addChild:RRExportOutline(child)];
    return element;
}

- (NSMutableString *)content
{
    if (!_content) {
        _content = [[NSMutableString alloc] init];
    }
    return _content;
}

- (void)addOutlineWithText:(NSString *)text title:(NSString *)title type:(NSString *)type xmlUrl:(NSString *)xmlUrl htmlUrl:(NSString *)htmlUrl
{
    OPMLOutline* o = [[OPMLOutline alloc] init];
    o.text = text;
    o.title = title;
    o.type = type;
    o.xmlUrl = xmlUrl;
    o.htmlUrl = htmlUrl;
    [self.outlines addObject:o];
}

- (BOOL)loadFromContents:(id)contents ofType:(NSString *)typeName error:(NSError * _Nullable __autoreleasing *)outError
{
    NSError *parseError = nil;
    DDXMLDocument *document = [contents isKindOfClass:NSData.class] ? [[DDXMLDocument alloc] initWithData:contents options:DDXMLDocumentXMLKind error:&parseError] : nil;
    DDXMLElement *root = document.rootElement;
    DDXMLElement *body = [root elementForName:@"body"];
    if (!document || ![root.name isEqualToString:@"opml"] || !body) {
        if (outError) *outError = parseError ?: [NSError errorWithDomain:@"RROPMLDocument" code:1 userInfo:@{NSLocalizedDescriptionKey:NSLocalizedString(@"reader.couldnt-open-opml", nil)}];
        return NO;
    }
    NSArray *outlines = [self outlineWithNode:body];
    self.xmlDocument = document;
    self.headTitle = [[root elementForName:@"head"] elementForName:@"title"].stringValue;
    self.outlines = [outlines mutableCopy];
    return YES;
}

- (NSArray*)outlineWithNode:(DDXMLElement*)element
{
    NSMutableArray* array = [[NSMutableArray alloc] init];
    NSArray* temp = [element elementsForName:@"outline"];
    [temp enumerateObjectsUsingBlock:^(id  _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        OPMLOutline* outline = [[OPMLOutline alloc] initWithElement:obj];
        [array addObject:outline];
    }];
    return [array copy];
}

- (NSMutableArray<OPMLOutline *> *)outlines
{
    if (!_outlines) {
        _outlines = [[NSMutableArray alloc] init];
    }
    return _outlines;
}

- (id)contentsForType:(NSString *)typeName error:(NSError * _Nullable __autoreleasing *)outError
{
    [self.content setString:@"<?xml version=\"1.0\" encoding=\"UTF-8\"?><opml version=\"1.0\"></opml>"];
//    //NSLog(@"%@",typeName);
    self.xmlDocument = [[DDXMLDocument alloc] initWithXMLString:self.content options:DDXMLDocumentXMLKind error:outError];
//    //NSLog(@"%@",self.xmlDocument);
//    //NSLog(@"%@",[self.xmlDocument rootElement]);
    DDXMLElement* root = [self.xmlDocument rootElement];
    DDXMLElement* headNode = [DDXMLElement elementWithName:@"head"];
    DDXMLElement* titleNode = [DDXMLElement elementWithName:@"title" stringValue:NSLocalizedString(@"reader.brand.opml-export", nil)];
    [headNode insertChild:titleNode atIndex:0];
    [root insertChild:headNode atIndex:0];
    
    DDXMLElement* bodyNode = [DDXMLElement elementWithName:@"body"];
    
    for (OPMLOutline *outline in self.outlines) [bodyNode addChild:RRExportOutline(outline)];
    
    
    [root addChild:bodyNode];
    [self.content setString:@""];
    [self.content appendString:self.xmlDocument.XMLString];
    return [self.content dataUsingEncoding:NSUTF8StringEncoding];
}

- (void)handleError:(NSError *)error userInteractionPermitted:(BOOL)userInteractionPermitted
{
    //NSLog(@"%@",error);
    
}


- (void)finishedHandlingError:(NSError *)error recovered:(BOOL)recovered
{
    //NSLog(@"%@",error);
}

- (void)userInteractionNoLongerPermittedForError:(NSError *)error
{
    //NSLog(@"%@",error);
}

- (void)dealloc
{
    //NSLog(@"%s",__func__);
}
@end
