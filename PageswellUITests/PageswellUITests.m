#import <XCTest/XCTest.h>
#import <UIKit/UIKit.h>
#import <math.h>

@interface PageswellBackgroundLifecycleUITests : XCTestCase
@end

@implementation PageswellBackgroundLifecycleUITests

- (void)testReturnsFromBackground
{
    // Use the normal app lifecycle so the system scheduler receives the request.
    XCUIApplication *app = [XCUIApplication new];
    [app launch];
    XCTAssertTrue([app waitForState:XCUIApplicationStateRunningForeground timeout:15]);
    [XCUIDevice.sharedDevice pressButton:XCUIDeviceButtonHome];
    NSPredicate *backgrounded = [NSPredicate predicateWithBlock:^BOOL(XCUIApplication *application, NSDictionary *bindings) {
        return application.state == XCUIApplicationStateRunningBackground ||
               application.state == XCUIApplicationStateRunningBackgroundSuspended;
    }];
    XCTNSPredicateExpectation *transition = [[XCTNSPredicateExpectation alloc] initWithPredicate:backgrounded object:app];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[transition] timeout:15], XCTWaiterResultCompleted);
    [app activate];
    XCTAssertTrue([app waitForState:XCUIApplicationStateRunningForeground timeout:15]);
    [app terminate];
}

@end

@interface PageswellArticleMutationUITests : XCTestCase
@end

@implementation PageswellArticleMutationUITests

- (void)testReturningAfterStarringPreservesListPosition
{
    self.continueAfterFailure = NO;
    XCUIDevice.sharedDevice.orientation = UIDeviceOrientationPortrait;
    XCUIApplication *app = [XCUIApplication new];
    app.launchArguments = @[@"--pageswell-ui-fixture", @"--pageswell-ui-long-list", @"-AppleLanguages", @"(en)", @"-AppleLocale", @"en_US", @"-RRMarkReadOnScroll", @"NO", @"-RRMarkReadOnScroll.local", @"NO", @"-RRReaderAutomaticallyHidesChrome", @"NO"];
    [app launch];
    [app.cells[@"reader-account-local"] tap];
    [app.buttons[@"reader-collection-current"] tap];
    XCUIElement *table = app.tables[@"reader-account-article-table"];
    XCUIElement *first = table.cells[@"reader-article-ui-article-0"];
    XCTAssertTrue([first waitForExistenceWithTimeout:12]);
    [table swipeUp];
    [table swipeUp];
    CGRect viewport = CGRectInset(table.frame, 0, 25);
    XCUIElement *article = nil;
    for (XCUIElement *cell in table.cells.allElementsBoundByIndex) {
        if (cell.hittable && CGRectContainsRect(viewport, cell.frame)) { article = cell; break; }
    }
    XCTAssertNotNil(article);
    XCTAssertFalse(first.hittable, @"The list must be scrolled away from the top");
    NSString *identifier = article.identifier;
    CGFloat originalY = CGRectGetMinY(article.frame);
    [article tap];
    XCTAssertTrue([app.webViews.staticTexts[@"Pageswell fixture body."].firstMatch waitForExistenceWithTimeout:12], @"%@", app.debugDescription);
    XCUIElement *star = app.buttons[@"Star"].firstMatch;
    XCTAssertTrue([star waitForExistenceWithTimeout:12], @"%@", app.debugDescription);
    [star tap];
    XCTAssertTrue([app.buttons[@"Unstar"].firstMatch waitForExistenceWithTimeout:12]);
    [app.buttons[@"reader-action-closeArticle"] tap];
    XCUIElement *returned = table.cells[identifier];
    NSPredicate *atOriginalPosition = [NSPredicate predicateWithBlock:^BOOL(XCUIElement *element, NSDictionary *bindings) {
        return element.hittable && fabs(CGRectGetMinY(element.frame) - originalY) < 24;
    }];
    XCTNSPredicateExpectation *restored = [[XCTNSPredicateExpectation alloc] initWithPredicate:atOriginalPosition object:returned];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[restored] timeout:10], XCTWaiterResultCompleted);
    XCTAssertFalse(first.hittable);
}

@end

@interface PageswellUITests : XCTestCase
@property (nonatomic, strong) XCUIApplication *app;
@end

@implementation PageswellUITests

- (void)setUp
{
    [super setUp];
    self.continueAfterFailure = NO;
    XCUIDevice.sharedDevice.orientation = UIDeviceOrientationPortrait;
    self.app = [[XCUIApplication alloc] init];
    self.app.launchArguments = @[@"--pageswell-ui-fixture", @"-AppleLanguages", @"(en)", @"-AppleLocale", @"en_US", @"-RRMarkReadOnScroll", @"NO", @"-RRMarkReadOnScroll.local", @"NO"];
    self.app.launchEnvironment = @{@"PAGESWELL_UI_FIXTURE":@"1"};
    [self.app launch];
}

- (void)tearDown
{
    if (self.app) [self.app terminate];
    XCUIDevice.sharedDevice.orientation = UIDeviceOrientationPortrait;
    [super tearDown];
}

- (XCUIElement *)element:(NSString *)identifier
{
    return [[self.app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:identifier].firstMatch;
}

- (void)tap:(NSString *)identifier
{
    XCUIElement *element = [self element:identifier];
    XCTAssertTrue([element waitForExistenceWithTimeout:12], @"Missing %@", identifier);
    XCTAssertTrue(element.hittable, @"Not hittable: %@", identifier);
    [element tap];
}

- (void)assertAbsent:(NSString *)identifier
{
    XCTNSPredicateExpectation *expectation = [[XCTNSPredicateExpectation alloc] initWithPredicate:[NSPredicate predicateWithFormat:@"exists == NO"] object:[self element:identifier]];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[expectation] timeout:12], XCTWaiterResultCompleted, @"Still present: %@", identifier);
}

- (void)capture:(NSString *)name
{
    XCTAttachment *attachment = [XCTAttachment attachmentWithScreenshot:self.app.screenshot];
    attachment.name = name;
    attachment.lifetime = XCTAttachmentLifetimeKeepAlways;
    [self addAttachment:attachment];
}

- (void)openArticles
{
    [self tap:@"reader-account-local"];
    [self tap:@"reader-collection-current"];
    XCTAssertTrue([[self element:@"reader-article-ui-article-0"] waitForExistenceWithTimeout:12]);
}

- (UIColor *)settingsPixelColor:(UIImage *)image atPoint:(CGPoint)point
{
    CGImageRef source = image.CGImage;
    XCTAssertTrue(source != NULL);
    if (!source) return nil;
    CGRect appFrame = self.app.frame;
    CGFloat scaleX = CGImageGetWidth(source) / CGRectGetWidth(appFrame);
    CGFloat scaleY = CGImageGetHeight(source) / CGRectGetHeight(appFrame);
    CGRect pixel = CGRectMake(floor((point.x - CGRectGetMinX(appFrame)) * scaleX),
                              floor((point.y - CGRectGetMinY(appFrame)) * scaleY), 1, 1);
    CGImageRef sample = CGImageCreateWithImageInRect(source, pixel);
    XCTAssertTrue(sample != NULL, @"Screenshot pixel outside app frame");
    if (!sample) return nil;
    unsigned char rgba[4] = {0};
    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(rgba, 1, 1, 8, 4, colorSpace,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    XCTAssertTrue(context != NULL);
    if (context) {
        CGContextDrawImage(context, CGRectMake(0, 0, 1, 1), sample);
        CGContextRelease(context);
    }
    CGColorSpaceRelease(colorSpace);
    CGImageRelease(sample);
    return [UIColor colorWithRed:rgba[0] / 255.0 green:rgba[1] / 255.0 blue:rgba[2] / 255.0 alpha:1];
}

- (CGFloat)settingsPixelBrightness:(UIImage *)image atPoint:(CGPoint)point
{
    CGFloat red = 0, green = 0, blue = 0;
    UIColor *color = [self settingsPixelColor:image atPoint:point];
    if (![color getRed:&red green:&green blue:&blue alpha:NULL]) return -1;
    return (red + green + blue) / 3.0;
}

- (void)assertGroupedSettingsSurfaceForRow:(NSInteger)index dark:(BOOL)dark
{
    XCUIElement *row = self.app.cells[[NSString stringWithFormat:@"pageswell.settings.grouped.%ld", (long)index]].firstMatch;
    XCTAssertTrue([row waitForExistenceWithTimeout:8]);
    CGRect frame = row.frame;
    XCTAssertGreaterThan(CGRectGetWidth(frame), 64);
    UIImage *image = self.app.screenshot.image;
    CGFloat outer = [self settingsPixelBrightness:image atPoint:CGPointMake(CGRectGetMinX(frame) + 8, CGRectGetMidY(frame))];
    CGFloat inner = [self settingsPixelBrightness:image atPoint:CGPointMake(CGRectGetMinX(frame) + 24, CGRectGetMidY(frame))];
    XCTAssertGreaterThan(inner - outer, 0.02, @"Expected visible grouped background, outer=%f inner=%f", outer, inner);
    if (dark) {
        XCTAssertLessThan(outer, 0.35, @"Expected actual dark page background");
        XCTAssertLessThan(inner, 0.35, @"Dark group must not be white");
    } else {
        XCTAssertGreaterThan(outer, 0.8, @"Expected actual light page background");
        XCTAssertGreaterThan(inner, 0.97, @"Light group should be white");
    }
}

- (void)verifyAppearanceAndAboutGroupedSurfacesDark:(BOOL)dark
{
    [self.app terminate];
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-kEnterUnread", @"NO"]];
    [self.app launch];
    [self tap:@"Settings"];
    [self tap:@"Appearance"];
    [self assertGroupedSettingsSurfaceForRow:1 dark:dark];
    [self assertGroupedSettingsSurfaceForRow:2 dark:dark];
    XCTAssertFalse(self.app.buttons[@"Accent Color"].exists);
    XCTAssertFalse(self.app.buttons[@"App Icon"].exists);
    [self capture:@"appearance-grouped"];
    [self tap:@"Back"];
    [self tap:@"About"];
    [self assertGroupedSettingsSurfaceForRow:0 dark:dark];
    [self assertGroupedSettingsSurfaceForRow:1 dark:dark];
    XCTAssertTrue(self.app.staticTexts[@"Version"].exists);
    XCTAssertTrue(self.app.staticTexts[@"Clear Cache"].exists);
    [self capture:@"about-grouped"];
    [self tap:@"Back"];
    [self tap:@"Reading Behavior"];
    for (NSString *identifier in @[@"kEnterUnread", @"kBackgroundFetchNoti", @"kBackgroundFetchNotiBadge"]) {
        XCTAssertTrue([self.app.switches[identifier].firstMatch waitForExistenceWithTimeout:8]);
    }
    XCTAssertFalse(self.app.cells[@"pageswell.settings.grouped.0"].exists);
    [self assertGroupedSettingsSurfaceForRow:1 dark:dark];
    [self assertGroupedSettingsSurfaceForRow:3 dark:dark];
    [self assertGroupedSettingsSurfaceForRow:4 dark:dark];
    [self capture:@"reading-behavior-grouped"];
}

- (XCUIElement *)appearanceSwitch:(NSString *)identifier
{
    XCUIElement *control = self.app.switches[identifier].firstMatch;
    for (NSInteger step = 0; step < 5 && (!control.exists || !control.hittable); step++) [self.app swipeUp];
    XCTAssertTrue([control waitForExistenceWithTimeout:8]);
    XCTAssertTrue(control.hittable);
    return control;
}

- (void)assertEnabledSwitchUsesAccent:(XCUIElement *)control dark:(BOOL)dark
{
    XCTAssertTrue([control waitForExistenceWithTimeout:8]);
    XCTAssertTrue(control.hittable);
    XCTAssertEqualObjects(control.value, @"1");
    CGRect frame = control.frame;
    CGPoint track = CGPointMake(CGRectGetMinX(frame) + 0.25 * CGRectGetWidth(frame), CGRectGetMidY(frame));
    CGFloat red = 0, green = 0, blue = 0;
    UIColor *color = [self settingsPixelColor:self.app.screenshot.image atPoint:track];
    XCTAssertTrue([color getRed:&red green:&green blue:&blue alpha:NULL]);
    if (dark) {
        XCTAssertGreaterThan(red - green, 0.12, @"Expected gold track for %@ (%@)", control.label, color);
        XCTAssertGreaterThan(green - blue, 0.20, @"Expected gold track for %@ (%@)", control.label, color);
    } else {
        XCTAssertGreaterThan(red - green, 0.22, @"Expected purple track for %@ (%@)", control.label, color);
        XCTAssertGreaterThan(blue - green, 0.25, @"Expected purple track for %@ (%@)", control.label, color);
    }
}

- (void)testAppearanceAndReaderSheetsKeepSwitchAccent
{
    [self.app terminate];
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-kEnterUnread", @"NO"]];
    [self.app launch];
    [self tap:@"Settings"];
    [self tap:@"Appearance"];
    XCUIElement *starred = [self appearanceSwitch:@"RRReaderHideStarredCount"];
    XCUIElement *unread = [self appearanceSwitch:@"RRReaderHideUnreadCount"];
    BOOL dark = [self settingsPixelBrightness:self.app.screenshot.image atPoint:CGPointMake(8, CGRectGetMidY(unread.frame))] < 0.5;
    BOOL starredWasOff = [starred.value isEqual:@"0"];
    BOOL unreadWasOff = [unread.value isEqual:@"0"];
    if (starredWasOff) [starred tap];
    if (unreadWasOff) [unread tap];
    [self assertEnabledSwitchUsesAccent:starred dark:dark];
    [self assertEnabledSwitchUsesAccent:unread dark:dark];
    [starred tap];
    XCTAssertEqualObjects(starred.value, @"0");
    [self assertEnabledSwitchUsesAccent:unread dark:dark];
    [starred tap];
    [self assertEnabledSwitchUsesAccent:starred dark:dark];
    if (starredWasOff) [starred tap];
    if (unreadWasOff) [unread tap];
    [self tap:@"Back"];
    [self tap:@"Close Settings"];

    [self openArticles];
    [self tap:@"Article List Options"];
    XCUIElement *summaries = self.app.switches[@"Show Summaries"].firstMatch;
    XCTAssertTrue([summaries waitForExistenceWithTimeout:8]);
    BOOL summariesWasOff = [summaries.value isEqual:@"0"];
    if (summariesWasOff) [summaries tap];
    [self assertEnabledSwitchUsesAccent:summaries dark:dark];
    if (summariesWasOff) [summaries tap];
    [self tap:@"Close"];
    [self tap:@"reader-article-ui-article-0"];
    XCTAssertTrue([self.app.webViews.staticTexts[@"Pageswell fixture body."].firstMatch waitForExistenceWithTimeout:15]);
    [self tap:@"reader-action-showArticleActions"];
    XCUIElement *chrome = self.app.switches[@"Auto-Hide Toolbars"].firstMatch;
    XCTAssertTrue([chrome waitForExistenceWithTimeout:8]);
    BOOL chromeWasOff = [chrome.value isEqual:@"0"];
    if (chromeWasOff) [chrome tap];
    [self assertEnabledSwitchUsesAccent:chrome dark:dark];
    if (chromeWasOff) [chrome tap];
}

- (void)testAccountEditorMatchesSettingsAppearance
{
    [self.app terminate];
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-kEnterUnread", @"NO"]];
    [self.app launch];
    [self tap:@"Settings"];
    [self tap:@"Appearance"];
    XCUIElement *appearanceSwitch = [self appearanceSwitch:@"RRReaderHideUnreadCount"];
    UIImage *settings = self.app.screenshot.image;
    CGFloat settingsCanvas = [self settingsPixelBrightness:settings atPoint:CGPointMake(8, CGRectGetMidY(appearanceSwitch.frame))];
    CGFloat settingsGroup = [self settingsPixelBrightness:settings atPoint:CGPointMake(24, CGRectGetMidY(appearanceSwitch.frame))];
    [self capture:@"appearance-canvas-reference"];
    [self tap:@"Back"];
    [self tap:@"Close Settings"];
    XCUIElement *account = [self element:@"reader-account-local"];
    XCTAssertTrue([account waitForExistenceWithTimeout:12]);
    [account pressForDuration:1.0];
    XCUIElement *edit = [[self.app descendantsMatchingType:XCUIElementTypeAny] matchingPredicate:[NSPredicate predicateWithFormat:@"label == %@", @"Edit Account"]].firstMatch;
    XCTAssertTrue([edit waitForExistenceWithTimeout:5]);
    [edit tap];
    XCUIElement *readOnScroll = self.app.switches[@"Mark as Read While Scrolling"].firstMatch;
    XCTAssertTrue([readOnScroll waitForExistenceWithTimeout:8]);
    [self capture:@"account-editor-canvas"];
    XCUIElement *bar = [self.app.navigationBars containingType:XCUIElementTypeButton identifier:@"Close"].firstMatch;
    XCTAssertTrue(bar.exists);
    UIImage *editor = self.app.screenshot.image;
    CGFloat body = [self settingsPixelBrightness:editor atPoint:CGPointMake(8, CGRectGetMidY(readOnScroll.frame))];
    CGFloat header = [self settingsPixelBrightness:editor atPoint:CGPointMake(CGRectGetMinX(bar.frame) + 80, CGRectGetMidY(bar.frame))];
    CGFloat group = [self settingsPixelBrightness:editor atPoint:CGPointMake(24, CGRectGetMidY(readOnScroll.frame))];
    XCTAssertEqualWithAccuracy(header, settingsCanvas, 0.02, @"Account navigation should use the Settings canvas");
    XCTAssertEqualWithAccuracy(body, settingsCanvas, 0.02, @"Account page should use the Settings canvas");
    XCTAssertEqualWithAccuracy(group, settingsGroup, 0.02, @"Account form groups should use the Settings surface");
    BOOL dark = settingsCanvas < 0.5;
    BOOL readOnScrollWasOff = [readOnScroll.value isEqual:@"0"];
    if (readOnScrollWasOff) [readOnScroll tap];
    [self assertEnabledSwitchUsesAccent:readOnScroll dark:dark];
    if (readOnScrollWasOff) [readOnScroll tap];
}

- (void)testAppearancePreferencesPersistOnReopen
{
    [self.app terminate];
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-kEnterUnread", @"NO"]];
    [self.app launch];
    [self tap:@"Settings"];
    [self tap:@"Appearance"];
    NSArray *keys = @[@"RRReaderCustomUISize", @"RRReaderHideStarredCount", @"RRReaderHideUnreadCount", @"RRReaderHideAllCount", @"RRReaderHidesFeedIcons", @"kHideArticleDetial", @"RRReaderShowsArticleThumbnails", @"RRReaderKeepsReadContrast"];
    NSMutableDictionary *old = [NSMutableDictionary dictionary];
    for (NSString *key in keys) {
        XCUIElement *control = [self appearanceSwitch:key];
        old[key] = control.value;
        [control tap];
        XCTAssertEqualObjects([self appearanceSwitch:key].value, [old[key] isEqual:@"1"] ? @"0" : @"1");
    }
    [self capture:@"appearance-options-changed"];
    [self tap:@"Back"];
    [self tap:@"Appearance"];
    for (NSString *key in keys) {
        XCUIElement *control = [self appearanceSwitch:key];
        XCTAssertEqualObjects(control.value, [old[key] isEqual:@"1"] ? @"0" : @"1");
        [control tap];
        XCTAssertEqualObjects([self appearanceSwitch:key].value, old[key]);
    }
    [self capture:@"appearance-options-restored"];
}

- (void)dragSlider:(XCUIElement *)slider minimum:(double)minimum maximum:(double)maximum to:(double)target
{
    XCTAssertTrue([slider waitForExistenceWithTimeout:8]);
    XCTAssertTrue(slider.hittable);
    double current = [[slider.value description] doubleValue];
    double fraction = MAX(0.0, MIN(1.0, (current - minimum) / (maximum - minimum)));
    CGFloat width = CGRectGetWidth(slider.frame);
    XCTAssertGreaterThan(width, 24);
    CGFloat inset = 10.0 / width;
    XCUICoordinate *from = [slider coordinateWithNormalizedOffset:CGVectorMake(inset + (1.0 - 2 * inset) * fraction, 0.5)];
    XCUICoordinate *to = [slider coordinateWithNormalizedOffset:CGVectorMake(inset + (1.0 - 2 * inset) * target, 0.5)];
    [from pressForDuration:0.15 thenDragToCoordinate:to];
}

- (void)testAppearanceFontAndSizeSlider
{
    [self.app terminate];
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-kEnterUnread", @"NO"]];
    [self.app launch];
    [self tap:@"Settings"];
    [self tap:@"Appearance"];
    XCUIElement *font = self.app.buttons[@"Interface Font"].firstMatch;
    XCTAssertTrue([font waitForExistenceWithTimeout:8]);
    NSString *originalFont = [font.value description];
    [font tap];
    [self tap:[originalFont isEqualToString:@"Serif"] ? @"Rounded" : @"Serif"];
    XCTAssertNotEqualObjects(font.value, originalFont);
    [font tap];
    [self tap:originalFont];
    XCTAssertEqualObjects(font.value, originalFont);
    XCUIElement *system = [self appearanceSwitch:@"RRReaderCustomUISize"];
    BOOL originallySystem = [system.value isEqual:@"1"];
    XCUIElement *size = self.app.sliders[@"reader-ui-size-slider"].firstMatch;
    if (originallySystem) {
        XCTAssertFalse(size.exists);
        [system tap];
    }
    XCTAssertTrue([size waitForExistenceWithTimeout:8]);
    NSString *originalSize = [size.value description];
    double target = originalSize.doubleValue < 102 ? 0.85 : 0.15;
    [self dragSlider:size minimum:90 maximum:115 to:target];
    NSString *changed = [size.value description];
    XCTAssertNotEqualObjects(changed, originalSize);
    [self capture:@"appearance-ui-size-slider"];
    [self tap:@"Back"];
    [self tap:@"Appearance"];
    XCTAssertEqualObjects(size.value, changed);
    [self dragSlider:size minimum:90 maximum:115 to:(originalSize.doubleValue - 90) / 25.0];
    if (originallySystem) {
        [[self appearanceSwitch:@"RRReaderCustomUISize"] tap];
        XCTAssertFalse(size.exists);
    }
    [self capture:@"appearance-font-size-restored"];
}

- (void)testReadingSheetTypographyControls
{
    [self.app terminate];
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-kEnterUnread", @"NO", @"-RRReaderAutomaticallyHidesChrome", @"NO"]];
    [self.app launch];
    [self openArticles];
    [self tap:@"reader-article-ui-article-0"];
    XCTAssertTrue([self.app.webViews.staticTexts[@"Pageswell fixture body."].firstMatch waitForExistenceWithTimeout:15]);
    [self tap:@"reader-action-showArticleActions"];
    XCUIElement *font = self.app.buttons[@"Body Font"].firstMatch;
    XCTAssertTrue([font waitForExistenceWithTimeout:8]);
    NSString *oldFont = [font.value description];
    [font tap];
    XCTAssertTrue([[self element:@"System"] waitForExistenceWithTimeout:8]);
    XCTAssertTrue([self element:@"Sans Serif"].exists);
    XCTAssertTrue([self element:@"Songti / Serif"].exists);
    XCTAssertTrue([self element:@"Kai / Serif"].exists);
    NSString *newFont = [oldFont isEqualToString:@"Songti / Serif"] ? @"Sans Serif" : @"Songti / Serif";
    [self tap:newFont];
    XCTAssertEqualObjects(font.value, newFont);
    NSArray *labels = @[@"Body Text Size", @"Title Size", @"Line Spacing"];
    NSArray *minimums = @[@14, @20, @1];
    NSArray *maximums = @[@32, @48, @3];
    NSMutableArray *oldValues = [NSMutableArray array];
    NSMutableArray *newValues = [NSMutableArray array];
    for (NSUInteger i = 0; i < labels.count; i++) {
        XCUIElement *slider = self.app.sliders[labels[i]].firstMatch;
        XCTAssertTrue([slider waitForExistenceWithTimeout:8]);
        NSString *old = [slider.value description];
        double minimum = [minimums[i] doubleValue], maximum = [maximums[i] doubleValue];
        [oldValues addObject:old];
        [self dragSlider:slider minimum:minimum maximum:maximum to:old.doubleValue < (minimum + maximum) / 2 ? 0.8 : 0.2];
        NSString *next = [slider.value description];
        XCTAssertNotEqualObjects(next, old);
        [newValues addObject:next];
    }
    XCUIElement *alignment = self.app.buttons[@"Alignment"].firstMatch;
    XCTAssertTrue([alignment waitForExistenceWithTimeout:8]);
    NSString *oldAlignment = [alignment.value description];
    [alignment tap];
    NSString *nextAlignment = [oldAlignment isEqualToString:@"Align Left"] ? @"Justify" : @"Align Left";
    [self tap:nextAlignment];
    XCTAssertNotEqualObjects(alignment.value, oldAlignment);
    [self capture:@"reading-sheet-typography-sliders"];
    [self tap:@"Close"];
    [self tap:@"reader-action-closeArticle"];
    [self tap:@"reader-article-ui-article-0"];
    XCTAssertTrue([self.app.webViews.staticTexts[@"Pageswell fixture body."].firstMatch waitForExistenceWithTimeout:15]);
    [self tap:@"reader-action-showArticleActions"];
    XCTAssertEqualObjects(font.value, newFont);
    XCTAssertEqualObjects(alignment.value, nextAlignment);
    for (NSUInteger i = 0; i < labels.count; i++) {
        XCUIElement *slider = self.app.sliders[labels[i]].firstMatch;
        XCTAssertEqualObjects(slider.value, newValues[i]);
        double minimum = [minimums[i] doubleValue], maximum = [maximums[i] doubleValue];
        [self dragSlider:slider minimum:minimum maximum:maximum to:([oldValues[i] doubleValue] - minimum) / (maximum - minimum)];
    }
    [alignment tap];
    [self tap:oldAlignment];
    [font tap];
    // The compatibility option is intentionally only shown while active; restore a modern choice if needed.
    [self tap:[self element:oldFont].exists ? oldFont : @"System"];
    [self capture:@"reading-sheet-typography-reopened"];
}

- (void)testAppearanceCountVisibilityPreservesArticleFilters
{
    [self.app terminate];
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-kEnterUnread", @"NO"]];
    [self.app launch];
    [self tap:@"Settings"];
    [self tap:@"Appearance"];
    NSArray *keys = @[@"RRReaderHideStarredCount", @"RRReaderHideUnreadCount", @"RRReaderHideAllCount"];
    NSMutableDictionary *old = [NSMutableDictionary dictionary];
    for (NSString *key in keys) {
        XCUIElement *control = [self appearanceSwitch:key];
        old[key] = control.value;
        if ([control.value isEqual:@"0"]) [control tap];
        XCTAssertEqualObjects([self appearanceSwitch:key].value, @"1");
    }
    [self tap:@"Back"];
    [self tap:@"Close Settings"];
    [self openArticles];
    XCUIElement *visibleCount = [self element:@"reader-list-displayed-count"];
    XCTAssertTrue([visibleCount waitForExistenceWithTimeout:12]);
    XCTAssertTrue(visibleCount.hittable);
    XCTAssertGreaterThan(visibleCount.label.length, 0u);
    [self capture:@"appearance-count-visible"];
    [self tap:@"Back"];
    [self tap:@"Back"];
    [self tap:@"Settings"];
    [self tap:@"Appearance"];
    for (NSString *key in keys) {
        XCUIElement *control = [self appearanceSwitch:key];
        [control tap];
        XCTAssertEqualObjects([self appearanceSwitch:key].value, @"0");
    }
    [self tap:@"Back"];
    [self tap:@"Close Settings"];
    [self openArticles];
    [self capture:@"appearance-count-hidden-all"];
    [self assertAbsent:@"reader-list-displayed-count"];
    [self tap:@"reader-filter-0"];
    XCTAssertTrue([[self element:@"reader-article-ui-article-1"] waitForExistenceWithTimeout:12]);
    [self assertAbsent:@"reader-article-ui-article-0"];
    [self assertAbsent:@"reader-list-displayed-count"];
    [self tap:@"reader-filter-1"];
    XCTAssertTrue([[self element:@"reader-article-ui-article-0"] waitForExistenceWithTimeout:12]);
    [self assertAbsent:@"reader-article-ui-article-1"];
    [self assertAbsent:@"reader-list-displayed-count"];
    [self capture:@"appearance-count-hidden-unread"];
    [self tap:@"Back"];
    [self tap:@"Back"];
    [self tap:@"Settings"];
    [self tap:@"Appearance"];
    for (NSString *key in keys) {
        XCUIElement *control = [self appearanceSwitch:key];
        if (![control.value isEqual:old[key]]) [control tap];
        XCTAssertEqualObjects([self appearanceSwitch:key].value, old[key]);
    }
}

- (void)testAppearanceListShortcutSharesPreferences
{
    [self.app terminate];
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-kEnterUnread", @"NO"]];
    [self.app launch];
    [self tap:@"Settings"];
    [self tap:@"Appearance"];
    NSArray *keys = @[@"RRReaderHidesFeedIcons", @"kHideArticleDetial", @"RRReaderShowsArticleThumbnails", @"RRReaderKeepsReadContrast"];
    NSArray *labels = @[@"Show Feed Icons", @"Show Summaries", @"Show Article Thumbnails", @"Dim Read Articles"];
    NSMutableDictionary *original = [NSMutableDictionary dictionary];
    for (NSString *key in keys) {
        XCUIElement *control = [self appearanceSwitch:key];
        original[key] = control.value;
        [control tap];
    }
    [self tap:@"Back"];
    [self tap:@"Close Settings"];
    [self openArticles];
    [self tap:@"Article List Options"];
    for (NSUInteger i = 0; i < keys.count; i++) {
        XCUIElement *control = self.app.switches[labels[i]].firstMatch;
        XCTAssertTrue([control waitForExistenceWithTimeout:8]);
        XCTAssertEqualObjects(control.value, [original[keys[i]] isEqual:@"1"] ? @"0" : @"1");
        [control tap];
        XCTAssertEqualObjects(control.value, original[keys[i]]);
    }
    [self tap:@"Close"];
    [self tap:@"Back"];
    [self tap:@"Back"];
    [self tap:@"Settings"];
    [self tap:@"Appearance"];
    for (NSString *key in keys) XCTAssertEqualObjects([self appearanceSwitch:key].value, original[key]);
}

- (void)testAppearanceAndAboutGroupedSurfacesLight
{
    [self verifyAppearanceAndAboutGroupedSurfacesDark:NO];
}

- (void)testAppearanceAndAboutGroupedSurfacesDark
{
    [self verifyAppearanceAndAboutGroupedSurfacesDark:YES];
}

- (void)assertReadingBehaviorSwitchAlignment
{
    NSArray<NSString *> *identifiers = @[@"kEnterUnread", @"kBackgroundFetchNoti", @"kBackgroundFetchNotiBadge"];
    NSArray<NSNumber *> *rows = @[@1, @3, @4];
    CGFloat trailing = 0;
    CGFloat width = 0;
    for (NSUInteger i = 0; i < identifiers.count; i++) {
        XCUIElement *control = self.app.switches[identifiers[i]].firstMatch;
        XCTAssertTrue([control waitForExistenceWithTimeout:8]);
        XCTAssertTrue(control.hittable);
        XCTAssertEqualObjects(control.value, @"0");
        XCUIElement *row = self.app.cells[[NSString stringWithFormat:@"pageswell.settings.grouped.%ld", (long)rows[i].integerValue]].firstMatch;
        XCTAssertTrue([row waitForExistenceWithTimeout:8]);
        CGRect frame = control.frame;
        XCTAssertGreaterThan(CGRectGetWidth(frame), 0);
        XCTAssertGreaterThanOrEqual(CGRectGetMaxX(row.frame) - CGRectGetMaxX(frame), 24.0, @"Switch must stay inside the 16-point group inset: %@", identifiers[i]);
        if (i == 0) {
            trailing = CGRectGetMaxX(frame);
            width = CGRectGetWidth(frame);
        } else {
            XCTAssertEqualWithAccuracy(CGRectGetMaxX(frame), trailing, 2.0, @"Misaligned switch: %@", identifiers[i]);
            XCTAssertEqualWithAccuracy(CGRectGetWidth(frame), width, 2.0, @"Unequal switch width: %@", identifiers[i]);
        }
    }
}

- (void)testReadingBehaviorMenuHasThreeDirectSwitches
{
    [self.app terminate];
    NSArray<NSString *> *base = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-kEnterUnread", @"NO", @"-kBackgroundFetchNoti", @"NO", @"-kBackgroundFetchNotiBadge", @"NO"]];
    self.app.launchArguments = base;
    [self.app launch];
    [self tap:@"Settings"];
    XCTAssertFalse(self.app.staticTexts[@"Notifications"].exists, @"Old standalone menu must be removed");
    [self tap:@"Reading Behavior"];
    [self assertReadingBehaviorSwitchAlignment];
    [self capture:@"reading-behavior-three-switches-en"];

    // Reproduce the device report with the actual Simplified Chinese strings.
    [self.app terminate];
    NSMutableArray<NSString *> *chinese = [base mutableCopy];
    NSUInteger languages = [chinese indexOfObject:@"-AppleLanguages"];
    NSUInteger locale = [chinese indexOfObject:@"-AppleLocale"];
    XCTAssertNotEqual(languages, NSNotFound);
    XCTAssertNotEqual(locale, NSNotFound);
    chinese[languages + 1] = @"(zh-Hans)";
    chinese[locale + 1] = @"zh_CN";
    self.app.launchArguments = chinese;
    [self.app launch];
    [self tap:@"设置"];
    [self tap:@"阅读行为"];
    [self assertReadingBehaviorSwitchAlignment];
    [self capture:@"reading-behavior-three-switches-zh-Hans"];
}

- (void)assertRefreshLayoutAtTopForRound:(NSUInteger)round
{
    XCUIElement *title = [self element:@"reader-list-expanded-title"];
    NSString *value = [NSString stringWithFormat:@"refresh-layout-%lu-stable", (unsigned long)round];
    XCTNSPredicateExpectation *settled = [[XCTNSPredicateExpectation alloc] initWithPredicate:
        [NSPredicate predicateWithBlock:^BOOL(XCUIElement *element, NSDictionary *bindings) {
            return element.hittable && [element.value isEqual:value];
        }] object:title];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[settled] timeout:15], XCTWaiterResultCompleted, @"Expanded title not restored after refresh %lu", (unsigned long)round);
    XCUIElement *table = self.app.tables[@"reader-account-article-table"].firstMatch;
    XCUIElement *day = [self element:@"reader-list-day-header"];
    XCUIElement *first = [self element:[NSString stringWithFormat:@"reader-article-ui-refresh-layout-%lu", (unsigned long)round]];
    XCTAssertTrue(first.hittable);
    XCTAssertTrue(day.hittable);
    XCTAssertTrue([self element:@"reader-list-displayed-count"].hittable);
    XCTAssertLessThan(fabs(CGRectGetMinY(title.frame) - CGRectGetMinY(table.frame) - 12), 5.0, @"Unexpected title gap");
    XCUIElement *navigation = self.app.navigationBars.firstMatch;
    XCTAssertTrue(navigation.exists);
    XCTAssertLessThan(fabs(CGRectGetMinY(table.frame) - CGRectGetMaxY(navigation.frame)), 8.0, @"Viewport not aligned to navigation bar");
    XCTAssertGreaterThanOrEqual(CGRectGetMinY(first.frame), CGRectGetMaxY(day.frame) - 1.0);
    XCTAssertFalse([self element:@"reader-list-refresh-indicator"].hittable);
}

- (void)testStartupUnreadRefreshLayoutKeepsTopAndArticleAnchor
{
    [self.app terminate];
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"--pageswell-ui-long-list", @"--pageswell-ui-refresh-layout", @"-kEnterUnread", @"YES", @"-RRReaderHideUnreadCount", @"NO", @"-RRMarkReadOnScroll.ui-remote", @"NO"]];
    [self.app launch];
    [self assertRefreshLayoutAtTopForRound:1];
    [self capture:@"startup-refresh-top-settled"];
    XCUIElement *table = self.app.tables[@"reader-account-article-table"].firstMatch;
    // Pull on the same public gesture handler, not a separate test-only UI control.
    [[table coordinateWithNormalizedOffset:CGVectorMake(0.5, 0.25)] pressForDuration:0.1 thenDragToCoordinate:[table coordinateWithNormalizedOffset:CGVectorMake(0.5, 0.75)]];
    [self assertRefreshLayoutAtTopForRound:2];
    [table swipeUp];
    [table swipeUp];
    CGRect viewport = CGRectInset(table.frame, 0, 35);
    XCUIElement *anchor = nil;
    for (XCUIElement *cell in table.cells.allElementsBoundByIndex) {
        if (cell.hittable && CGRectContainsRect(viewport, cell.frame)) { anchor = cell; break; }
    }
    XCTAssertNotNil(anchor);
    NSString *identifier = anchor.identifier;
    CGFloat y = CGRectGetMinY(anchor.frame);
    XCTAssertTrue([self element:@"reader-list-compact-title"].hittable);
    [XCUIDevice.sharedDevice pressButton:XCUIDeviceButtonHome];
    XCTNSPredicateExpectation *backgrounded = [[XCTNSPredicateExpectation alloc] initWithPredicate:
        [NSPredicate predicateWithBlock:^BOOL(XCUIApplication *app, NSDictionary *bindings) {
            return app.state == XCUIApplicationStateRunningBackground || app.state == XCUIApplicationStateRunningBackgroundSuspended;
        }] object:self.app];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[backgrounded] timeout:15], XCTWaiterResultCompleted);
    [self.app activate];
    XCUIElement *compact = [self element:@"reader-list-compact-title"];
    XCTNSPredicateExpectation *refreshed = [[XCTNSPredicateExpectation alloc] initWithPredicate:[NSPredicate predicateWithFormat:@"value == %@", @"refresh-layout-3-stable"] object:compact];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[refreshed] timeout:15], XCTWaiterResultCompleted);
    XCUIElement *restored = table.cells[identifier];
    XCTAssertTrue(restored.hittable);
    XCTAssertEqualWithAccuracy(CGRectGetMinY(restored.frame), y, 24.0);
    XCTAssertFalse([self element:@"reader-article-ui-refresh-layout-3"].hittable);
    [self capture:@"startup-refresh-middle-settled"];
    XCTAssertTrue(compact.hittable);
    XCTAssertTrue(restored.hittable);
    XCTAssertEqualWithAccuracy(CGRectGetMinY(restored.frame), y, 24.0);
}

- (void)testNormalArticleRefreshLayoutKeepsTop
{
    [self.app terminate];
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"--pageswell-ui-refresh-layout", @"-kEnterUnread", @"NO", @"-RRReaderHideAllCount", @"NO"]];
    [self.app launch];
    [self openArticles];
    [self assertRefreshLayoutAtTopForRound:1];
    [self capture:@"normal-refresh-top-settled"];
}

- (void)testReadingBehaviorColdLaunchDoesNotReopenOnResume
{
    [self.app terminate];
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-kEnterUnread", @"YES", @"-RRReaderHideUnreadCount", @"NO", @"-RRReaderHideAllCount", @"NO", @"-RRReaderHideStarredCount", @"NO", @"-RRMarkReadOnScroll.ui-remote", @"NO"]];
    [self.app launch];
    XCUIElement *table = self.app.tables[@"reader-account-article-table"].firstMatch;
    XCTAssertTrue([table waitForExistenceWithTimeout:12]);
    XCUIElement *navigation = self.app.navigationBars.firstMatch;
    XCUIElement *title = [self element:@"reader-list-expanded-title"];
    XCTAssertTrue([title waitForExistenceWithTimeout:12]);
    XCTAssertTrue(navigation.exists);
    XCTAssertLessThan(CGRectGetHeight(navigation.frame), 70.0, @"The list header owns the expanded title");
    XCTAssertEqualWithAccuracy(CGRectGetMinY(table.frame), CGRectGetMaxY(navigation.frame), 8.0);
    XCTAssertEqualWithAccuracy(CGRectGetMinY(title.frame) - CGRectGetMinY(table.frame), 12.0, 5.0);
    XCTAssertTrue([[self element:@"reader-article-ui-article-0"] waitForExistenceWithTimeout:12]);
    XCTAssertTrue([[self element:@"reader-article-ui-remote-article"] waitForExistenceWithTimeout:12]);
    XCTAssertFalse([self element:@"reader-article-ui-article-1"].exists);
    XCTAssertTrue([[self element:@"reader-list-day-header"] waitForExistenceWithTimeout:12]);
    XCTAssertEqualObjects([self element:@"reader-list-displayed-count"].label, @"3 unread");
    for (NSString *identifier in @[@"reader-filter-0", @"reader-filter-1", @"reader-filter-2", @"reader-action-markVisibleScopeAsRead", @"reader-action-openAccountArticleSearch"]) {
        XCTAssertTrue([[self element:identifier] waitForExistenceWithTimeout:12], @"Missing %@", identifier);
        XCTAssertTrue([self element:identifier].hittable);
    }
    [self capture:@"startup-unread-unified-list"];
    [self tap:@"reader-filter-0"];
    XCTAssertTrue([[self element:@"reader-article-ui-article-1"] waitForExistenceWithTimeout:12]);
    [self assertAbsent:@"reader-article-ui-remote-article"];
    [self tap:@"reader-filter-2"];
    XCTAssertTrue([[self element:@"reader-article-ui-article-1"] waitForExistenceWithTimeout:12]);
    XCTAssertTrue([[self element:@"reader-article-ui-remote-article"] waitForExistenceWithTimeout:12]);
    [self tap:@"reader-filter-1"];
    [self assertAbsent:@"reader-article-ui-article-1"];
    [self tap:@"reader-action-openAccountArticleSearch"];
    XCUIElement *field = [self element:@"reader-list-search-field"];
    XCTAssertTrue([field waitForExistenceWithTimeout:12]);
    [field tap];
    [field typeText:@"Fixture Remote\n"];
    XCTAssertTrue([[self element:@"reader-article-ui-remote-article"] waitForExistenceWithTimeout:12]);
    [self assertAbsent:@"reader-article-ui-article-0"];
    [self tap:@"reader-action-closeAccountArticleSearch"];
    XCTAssertTrue([[self element:@"reader-article-ui-article-0"] waitForExistenceWithTimeout:12]);
    [self.app.buttons[@"Back"].firstMatch tap];
    XCTAssertTrue([[self element:@"reader-account-local"] waitForExistenceWithTimeout:12]);
    [XCUIDevice.sharedDevice pressButton:XCUIDeviceButtonHome];
    [self.app activate];
    XCTAssertTrue([[self element:@"reader-account-local"] waitForExistenceWithTimeout:12]);
    XCTAssertFalse([self element:@"reader-article-ui-article-0"].exists);
}

- (void)testAccountSyncMenusAreIndependent
{
    // Local and the credential-free Feedbin fixture share the same configuration controller.
    NSArray *identifiers = @[@"reader-account-local", @"reader-account-ui-remote"];
    NSArray *choices = @[@"Manually", @"On start"];
    for (NSUInteger i = 0; i < identifiers.count; i++) {
        XCUIElement *account = [self element:identifiers[i]];
        XCTAssertTrue([account waitForExistenceWithTimeout:12]);
        [account pressForDuration:1.0];
        XCUIElement *edit = [[self.app descendantsMatchingType:XCUIElementTypeAny] matchingPredicate:[NSPredicate predicateWithFormat:@"label == %@", @"Edit Account"]].firstMatch;
        XCTAssertTrue([edit waitForExistenceWithTimeout:5]);
        [edit tap];
        XCUIElement *policy = self.app.buttons[@"pageswell.account.syncPolicy"].firstMatch;
        XCTAssertTrue([policy waitForExistenceWithTimeout:8]);
        [policy tap];
        for (NSString *label in @[@"Background refresh", @"Manually", @"On start"]) {
            XCUIElement *item = [[self.app descendantsMatchingType:XCUIElementTypeAny] matchingPredicate:[NSPredicate predicateWithFormat:@"label == %@", label]].firstMatch;
            XCTAssertTrue([item waitForExistenceWithTimeout:5]);
        }
        XCUIElement *selection = [[self.app descendantsMatchingType:XCUIElementTypeAny] matchingPredicate:[NSPredicate predicateWithFormat:@"label == %@", choices[i]]].firstMatch;
        [selection tap];
        XCTAssertEqualObjects(policy.value, choices[i]);
        [self.app.buttons[@"Close"].firstMatch tap];
    }
    // Reopen each account, check its independent persisted selection, then restore defaults.
    for (NSUInteger i = 0; i < identifiers.count; i++) {
        XCUIElement *account = [self element:identifiers[i]];
        XCTAssertTrue([account waitForExistenceWithTimeout:8]);
        [account pressForDuration:1.0];
        XCUIElement *edit = [[self.app descendantsMatchingType:XCUIElementTypeAny] matchingPredicate:[NSPredicate predicateWithFormat:@"label == %@", @"Edit Account"]].firstMatch;
        XCTAssertTrue([edit waitForExistenceWithTimeout:5]);
        [edit tap];
        XCUIElement *policy = self.app.buttons[@"pageswell.account.syncPolicy"].firstMatch;
        XCTAssertTrue([policy waitForExistenceWithTimeout:8]);
        XCTAssertEqualObjects(policy.value, choices[i]);
        [policy tap];
        XCUIElement *background = [[self.app descendantsMatchingType:XCUIElementTypeAny] matchingPredicate:[NSPredicate predicateWithFormat:@"label == %@", @"Background refresh"]].firstMatch;
        XCTAssertTrue([background waitForExistenceWithTimeout:5]);
        [background tap];
        XCTAssertEqualObjects(policy.value, @"Background refresh");
        [self.app.buttons[@"Close"].firstMatch tap];
    }
}

- (void)testMultipleLocalAccountsCanBeCreatedFromAccountPicker
{
    XCUIElement *add = self.app.buttons[@"Add Account"].firstMatch;
    XCTAssertTrue([add waitForExistenceWithTimeout:12]);
    [add tap];
    // Account cards and the provider picker share the title "Local".
    // Match the picker subtitle too; otherwise iPhone may select the obscured account card.
    XCUIElementQuery *localChoices = [self.app.cells matchingPredicate:
        [NSPredicate predicateWithFormat:@"label CONTAINS[c] %@ AND label CONTAINS[c] %@",
         @"Local", @"Keep subscriptions on this device"]];
    XCUIElement *local = localChoices.firstMatch;
    XCTAssertTrue([local waitForExistenceWithTimeout:12], @"Missing the Add Local picker row");
    XCTAssertEqual(localChoices.count, 1u, @"Ambiguous Add Local picker rows");
    XCTNSPredicateExpectation *tapReady = [[XCTNSPredicateExpectation alloc]
        initWithPredicate:[NSPredicate predicateWithFormat:@"hittable == YES"] object:local];
    if ([XCTWaiter waitForExpectations:@[tapReady] timeout:12] != XCTWaiterResultCompleted) {
        [self capture:@"multilocal-add-local-row-not-hittable"];
        XCTAttachment *tree = [XCTAttachment attachmentWithString:self.app.debugDescription];
        tree.name = @"multilocal-account-picker-accessibility-tree";
        tree.lifetime = XCTAttachmentLifetimeKeepAlways;
        [self addAttachment:tree];
        XCTFail(@"Add Local picker row is not hittable");
        return;
    }
    [local tap];
    XCUIElement *back = self.app.buttons[@"Back"].firstMatch;
    XCTAssertTrue([back waitForExistenceWithTimeout:12]);
    [back tap];
    XCTAssertTrue([[self element:@"reader-account-local"] waitForExistenceWithTimeout:12]);
    XCUIElementQuery *additional = [self.app.cells matchingPredicate:
        [NSPredicate predicateWithFormat:@"identifier BEGINSWITH %@", @"reader-account-local."]];
    XCTAssertEqual(additional.count, 1u, @"New Local must be a distinct account, not a duplicate of the seed account");
    [self capture:@"multilocal-two-independent-cards"];
}

- (void)testAccountNavigationAndFilter
{
    XCTAssertTrue([[self element:@"reader-account-local"] waitForExistenceWithTimeout:12]);
    [self capture:@"01-accounts"];
    [self openArticles];
    XCTAssertTrue([[self element:@"reader-article-ui-article-1"] waitForExistenceWithTimeout:12]);
    [self tap:@"reader-filter-0"];
    XCTAssertTrue([[self element:@"reader-article-ui-article-1"] waitForExistenceWithTimeout:12]);
    [self assertAbsent:@"reader-article-ui-article-0"];
    [self capture:@"02-starred"];
    [self tap:@"reader-filter-1"];
    XCTAssertTrue([[self element:@"reader-article-ui-article-0"] waitForExistenceWithTimeout:12]);
    [self assertAbsent:@"reader-article-ui-article-1"];
    [self capture:@"03-unread"];
    [self tap:@"reader-filter-2"];
    XCTAssertTrue([[self element:@"reader-article-ui-article-1"] waitForExistenceWithTimeout:12]);
}

- (XCUIElementQuery *)fixtureRowsInTable:(XCUIElement *)table
{
    return [[table descendantsMatchingType:XCUIElementTypeAny] matchingPredicate:
        [NSPredicate predicateWithFormat:@"identifier BEGINSWITH %@", @"reader-article-ui-"]];
}

- (void)assertFixtureRows:(NSArray<NSString *> *)identifiers inTable:(XCUIElement *)table
{
    XCUIElementQuery *rows = [self fixtureRowsInTable:table];
    NSSet *expected = [NSSet setWithArray:identifiers];
    NSPredicate *matches = [NSPredicate predicateWithBlock:^BOOL(XCUIElementQuery *query, NSDictionary *bindings) {
        NSArray<XCUIElement *> *elements = query.allElementsBoundByIndex;
        NSMutableSet *actual = [NSMutableSet set];
        for (XCUIElement *element in elements) [actual addObject:element.identifier];
        return elements.count == expected.count && [actual isEqualToSet:expected];
    }];
    XCTNSPredicateExpectation *expectation = [[XCTNSPredicateExpectation alloc] initWithPredicate:matches object:rows];
    XCTWaiterResult result = [XCTWaiter waitForExpectations:@[expectation] timeout:12];
    if (result != XCTWaiterResultCompleted) {
        [self capture:@"search-row-mismatch"];
        XCTAttachment *tree = [XCTAttachment attachmentWithString:self.app.debugDescription];
        tree.name = @"search-accessibility-hierarchy";
        tree.lifetime = XCTAttachmentLifetimeKeepAlways;
        [self addAttachment:tree];
    }
    XCTAssertEqual(result, XCTWaiterResultCompleted, @"Expected rows %@; actual %@", identifiers, [rows.allElementsBoundByIndex valueForKey:@"identifier"]);
}

- (void)testSearchNoMatchesAndRecovery
{
    [self openArticles];
    XCUIElement *table = self.app.tables[@"reader-account-article-table"].firstMatch;
    XCTAssertTrue([table waitForExistenceWithTimeout:12]);
    NSArray *all = @[@"reader-article-ui-article-0", @"reader-article-ui-article-1", @"reader-article-ui-article-2"];
    [self assertFixtureRows:all inTable:table];
    [self tap:@"reader-action-openAccountArticleSearch"];
    XCUIElement *field = [self element:@"reader-list-search-field"];
    XCTAssertTrue([field waitForExistenceWithTimeout:12]);
    [field tap];
    [field typeText:@"no-fixture-match-9382\n"];
    XCUIElement *empty = self.app.staticTexts[@"No matching articles"].firstMatch;
    XCTAssertTrue([empty waitForExistenceWithTimeout:12]);
    // The entire article table must disappear from accessibility, not just its cells.
    [self assertAbsent:@"reader-account-article-table"];
    for (NSString *identifier in all) [self assertAbsent:identifier];
    XCTAssertTrue(empty.hittable);
    [self capture:@"04-search-empty"];
    [self tap:@"reader-action-closeAccountArticleSearch"];
    XCTAssertTrue([table waitForExistenceWithTimeout:12]);
    XCTAssertFalse(empty.exists);
    [self assertFixtureRows:all inTable:table];
    XCUIElement *alpha = [[self fixtureRowsInTable:table] matchingIdentifier:all[0]].firstMatch;
    XCTAssertTrue(alpha.hittable);
    [self tap:@"reader-action-openAccountArticleSearch"];
    field = [self element:@"reader-list-search-field"];
    XCTAssertTrue([field waitForExistenceWithTimeout:12]);
    [field tap];
    [field typeText:@"Fixture Alpha\n"];
    [self assertFixtureRows:@[all[0]] inTable:table];
    XCTAssertTrue(alpha.hittable);
    XCTAssertFalse(empty.exists);
    [self capture:@"04-search-match"];
    [self tap:@"reader-action-closeAccountArticleSearch"];
    [self assertFixtureRows:all inTable:table];
    XCUIElement *bravo = [[self fixtureRowsInTable:table] matchingIdentifier:all[1]].firstMatch;
    XCTAssertTrue(bravo.hittable);
}

// Independent of the zero-result transition: a defect in the empty-state
// accessibility subtree must not prevent measurement of positive search.
- (void)testSearchMatchingArticleAndRecovery
{
    [self openArticles];
    XCUIElement *table = self.app.tables[@"reader-account-article-table"].firstMatch;
    XCTAssertTrue([table waitForExistenceWithTimeout:12]);
    NSArray *all = @[@"reader-article-ui-article-0", @"reader-article-ui-article-1", @"reader-article-ui-article-2"];
    [self assertFixtureRows:all inTable:table];
    [self tap:@"reader-action-openAccountArticleSearch"];
    XCUIElement *field = [self element:@"reader-list-search-field"];
    XCTAssertTrue([field waitForExistenceWithTimeout:12]);
    [field tap];
    [field typeText:@"Fixture Alpha\n"];
    [self assertFixtureRows:@[all[0]] inTable:table];
    XCTAssertTrue([[self fixtureRowsInTable:table] matchingIdentifier:all[0]].firstMatch.hittable);
    [self capture:@"search-positive-independent"];
    [self tap:@"reader-action-closeAccountArticleSearch"];
    [self assertFixtureRows:all inTable:table];
    XCTAssertTrue([[self fixtureRowsInTable:table] matchingIdentifier:all[1]].firstMatch.hittable);
}

- (void)testAccountIsolationAcrossSharedFeedURL
{
    [self openArticles];
    [self assertAbsent:@"reader-article-ui-remote-article"];
    [self tap:@"reader-action-returnToPreviousScreen"];
    [self tap:@"reader-action-backToAccounts"];
    [self tap:@"reader-account-ui-remote"];
    [self tap:@"reader-collection-current"];
    XCTAssertTrue([[self element:@"reader-article-ui-remote-article"] waitForExistenceWithTimeout:12]);
    [self assertAbsent:@"reader-article-ui-article-0"];
    [self capture:@"07-isolated-remote-list"];
}

- (void)testSavedCollection
{
    [self tap:@"reader-account-local"];
    [self tap:@"reader-collection-later"];
    XCTAssertTrue([[self element:@"reader-article-ui-article-2"] waitForExistenceWithTimeout:12]);
    [self assertAbsent:@"reader-article-ui-article-0"];
    [self capture:@"08-saved-collection"];
}


// P1: return to the previously selected saved collection, not the full feed.
- (void)testSavedCollectionReturnKeepsScope
{
    [self tap:@"reader-account-local"];
    [self tap:@"reader-collection-later"];
    XCTAssertTrue([[self element:@"reader-article-ui-article-2"] waitForExistenceWithTimeout:12]);
    [self assertAbsent:@"reader-article-ui-article-0"];
    [self tap:@"reader-article-ui-article-2"];
    XCTAssertTrue([self.app.staticTexts[@"Pageswell fixture body."].firstMatch waitForExistenceWithTimeout:15]);
    [self tap:@"reader-action-closeArticle"];
    XCTAssertTrue([[self element:@"reader-article-ui-article-2"] waitForExistenceWithTimeout:12]);
    [self assertAbsent:@"reader-article-ui-article-0"];
    [self capture:@"p0p1-saved-return"];
}

// Open the document picker from the local account's add-subscription sheet.
- (void)testOPMLFilePickerOpensAndCancels
{
    [self tap:@"reader-account-local"];
    [self tap:@"reader-action-addFeed"];

    XCUIElement *importRow = self.app.buttons[@"Import OPML"].firstMatch;
    XCTAssertTrue([importRow waitForExistenceWithTimeout:12], @"OPML import entry missing");
    [importRow tap];

    XCUIElement *cancel = self.app.buttons[@"Cancel"].firstMatch;
    XCTAssertTrue([cancel waitForExistenceWithTimeout:15], @"System document picker did not show Cancel");
    [self capture:@"p0p1-opml-document-picker"];
    [cancel tap];

    XCTAssertTrue([importRow waitForExistenceWithTimeout:12], @"Add Subscription did not resume after cancelling picker");
    [self capture:@"p0p1-opml-picker-cancelled"];
}


// PW-108: select a real on-disk OPML through the system document picker.
// The paired test runner seeds this exact filename in the isolated UI app's
// Documents folder and enables file sharing only for that simulator build.
- (void)testOPMLFileProviderSelectsRealFile
{
    [self tap:@"reader-account-local"];
    [self tap:@"reader-action-addFeed"];
    XCUIElement *importRow = self.app.buttons[@"Import OPML"].firstMatch;
    XCTAssertTrue([importRow waitForExistenceWithTimeout:12]);
    [importRow tap];
    XCTAssertTrue([self.app.buttons[@"Cancel"].firstMatch waitForExistenceWithTimeout:15]);

    NSPredicate *fileName = [NSPredicate predicateWithFormat:@"label CONTAINS[c] %@", @"p0p1-folder-only"];
    XCUIElement *file = [[self.app descendantsMatchingType:XCUIElementTypeAny] matchingPredicate:fileName].firstMatch;
    if (![file waitForExistenceWithTimeout:5]) {
        XCUIElement *browse = self.app.buttons[@"Browse"].firstMatch;
        if ([browse waitForExistenceWithTimeout:3] && browse.hittable) [browse tap];
        NSString *deviceLocation = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad ? @"On My iPad" : @"On My iPhone";
        XCUIElement *location = [[self.app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:deviceLocation].firstMatch;
        if (![location waitForExistenceWithTimeout:3]) {
            location = [[self.app descendantsMatchingType:XCUIElementTypeAny] matchingPredicate:[NSPredicate predicateWithFormat:@"label == %@", deviceLocation]].firstMatch;
        }
        if (location.exists && location.hittable) [location tap];
        if (![file waitForExistenceWithTimeout:5]) {
            for (NSString *name in @[@"Pageswell", @"rework-reader"]) {
                XCUIElement *directory = [[self.app descendantsMatchingType:XCUIElementTypeAny] matchingPredicate:[NSPredicate predicateWithFormat:@"label == %@", name]].firstMatch;
                if (directory.exists && directory.hittable) { [directory tap]; break; }
            }
        }
    }
    if (![file waitForExistenceWithTimeout:12]) {
        [self capture:@"p0p1-opml-fixture-not-visible"];
        XCTAttachment *tree = [XCTAttachment attachmentWithString:self.app.debugDescription];
        tree.name = @"opml-system-picker-accessibility";
        tree.lifetime = XCTAttachmentLifetimeKeepAlways;
        [self addAttachment:tree];
    }
    XCTAssertTrue(file.exists && file.hittable, @"OPML file missing from Files provider");
    [file tap];
    XCUIElement *folder = [[self.app descendantsMatchingType:XCUIElementTypeAny] matchingPredicate:
        [NSPredicate predicateWithFormat:@"label CONTAINS[c] %@", @"PW108 disk fixture"]].firstMatch;
    if (![folder waitForExistenceWithTimeout:20]) [self capture:@"p0p1-opml-import-result-missing"];
    XCTAssertTrue(folder.exists, @"Imported empty folder should appear in Local");
    [self capture:@"p0p1-opml-selected-from-files"];
}

- (void)testReadingSystemFontChoices
{
    [self.app terminate];
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-kEnterUnread", @"NO", @"-RRReaderAutomaticallyHidesChrome", @"NO"]];
    [self.app launch];
    [self openArticles];
    [self tap:@"reader-article-ui-article-0"];
    XCTAssertTrue([self.app.webViews.staticTexts[@"Pageswell fixture body."].firstMatch waitForExistenceWithTimeout:15]);
    [self tap:@"reader-action-showArticleActions"];
    XCUIElement *font = self.app.buttons[@"Body Font"].firstMatch;
    XCTAssertTrue([font waitForExistenceWithTimeout:8]);
    NSString *oldFont = [font.value description];
    [font tap];
    XCTAssertTrue([[self element:@"System"] waitForExistenceWithTimeout:8]);
    XCTAssertTrue([self element:@"Sans Serif"].exists);
    XCTAssertTrue([self element:@"Songti / Serif"].exists);
    XCTAssertTrue([self element:@"Kai / Serif"].exists);
    [self tap:@"Kai / Serif"];
    XCTAssertEqualObjects(font.value, @"Kai / Serif");
    [self tap:@"Close"];
    XCTAssertTrue([self.app.webViews.staticTexts[@"Pageswell fixture body."].firstMatch waitForExistenceWithTimeout:15]);
    [self tap:@"reader-action-closeArticle"];
    [self tap:@"reader-article-ui-article-0"];
    XCTAssertTrue([self.app.webViews.staticTexts[@"Pageswell fixture body."].firstMatch waitForExistenceWithTimeout:15]);
    [self tap:@"reader-action-showArticleActions"];
    XCTAssertEqualObjects(font.value, @"Kai / Serif");
    [font tap];
    [self tap:oldFont];
    XCTAssertEqualObjects(font.value, oldFont);
    [self capture:@"reading-system-fonts"];
}

- (void)testAboutReleaseInformationDisplaysLocalText
{
    [self.app terminate];
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-kEnterUnread", @"NO"]];
    [self.app launch];
    [self tap:@"Settings"];
    [self tap:@"About"];
    XCTAssertTrue(self.app.staticTexts[@"Version"].exists);
    XCTAssertTrue(self.app.staticTexts[@"Clear Cache"].exists);
    XCTAssertFalse([self element:@"Open-source Code"].exists);
    [self capture:@"about-release-information"];
    [self tap:@"Privacy Policy"];
    XCUIElement *policy = self.app.textViews[@"pageswell.privacy-policy"].firstMatch;
    XCTAssertTrue([policy waitForExistenceWithTimeout:12]);
    NSString *text = [policy.value isKindOfClass:NSString.class] ? policy.value : policy.label;
    XCTAssertTrue([text containsString:@"Keychain"]);
    XCTAssertTrue([text containsString:@"iCloud Documents"]);
    XCTAssertTrue([text containsString:@"WebKit memory and disk caches"]);
    XCTAssertFalse([text containsString:@"Release preparation notice"]);
    [self capture:@"about-privacy-policy"];
    [self tap:@"reader-action-closePrivacyPolicy"];
    [self tap:@"Open-source Licenses"];
    XCTAssertTrue([[self element:@"ChameleonFramework"] waitForExistenceWithTimeout:12]);
    [self capture:@"about-license-projects"];
    [self tap:@"Back"];
    XCTAssertTrue([[self element:@"Privacy Policy"] waitForExistenceWithTimeout:12]);
}

- (void)testOpenSourceNoticesDisplaysLocalCredits
{
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-kEnterUnread", @"NO"]];
    [self.app launch];
    [self tap:@"Settings"];
    [self tap:@"About"];
    [self tap:@"Open-source Licenses"];
    XCUIElement *upstream = [self element:@"Rework-Reader · Upstream"];
    XCUIElement *source = [self element:@"Pageswell · Source Code"];
    XCUIElement *component = [self element:@"ChameleonFramework"];
    XCTAssertTrue([upstream waitForExistenceWithTimeout:12]);
    XCTAssertTrue(source.exists);
    XCTAssertTrue(component.exists);
    XCTAssertLessThan(CGRectGetMinY(upstream.frame), CGRectGetMinY(source.frame));
    XCTAssertLessThan(CGRectGetMinY(source.frame), CGRectGetMinY(component.frame));
    for (NSInteger n = 0; n < 12 && ![self element:@"Full License Notices"].hittable; n++) [self.app swipeUp];
    [self tap:@"Full License Notices"];
    XCUIElement *credits = self.app.textViews[@"pageswell.open-source-notices"].firstMatch;
    XCTAssertTrue([credits waitForExistenceWithTimeout:12]);
    XCTAssertTrue(credits.hittable);
    NSString *text = [credits.value isKindOfClass:NSString.class] ? credits.value : credits.label;
    XCTAssertTrue([text containsString:@"Rework-Reader"]);
    XCTAssertTrue([text containsString:@"https://github.com/zsy78191/Rework-Reader"]);
    XCTAssertTrue([text containsString:@"https://xy464193.github.io/pageswell/source/"]);
    XCTAssertTrue([text containsString:@"The upstream repository is not the corresponding source for Pageswell."]);
    XCTAssertTrue([text containsString:@"MagicalRecord"]);
    XCTAssertTrue([text containsString:@"https://github.com/magicalpanda/MagicalRecord"]);
    XCTAssertTrue([text containsString:@"GNU GENERAL PUBLIC LICENSE"]);
    XCTAssertFalse(self.app.webViews.firstMatch.exists);
    [self capture:@"open-source-notices"];
    [self tap:@"reader-action-closeOpenSourceNotices"];
    XCTAssertTrue([[self element:@"Full License Notices"] waitForExistenceWithTimeout:12]);
    [self tap:@"Back"];
    XCTAssertTrue([[self element:@"Open-source Licenses"] waitForExistenceWithTimeout:12]);
}

- (void)assertAboutDisclosureInset
{
    XCUIElement *row = self.app.cells[@"pageswell.settings.grouped.1"].firstMatch;
    XCTAssertTrue([row waitForExistenceWithTimeout:8]);
    CGRect frame = row.frame;
    XCTAssertGreaterThan(CGRectGetWidth(frame), 100);
    UIImage *image = self.app.screenshot.image;
    CGFloat right = CGRectGetMaxX(frame), center = CGRectGetMidY(frame);
    CGFloat surface = [self settingsPixelBrightness:image atPoint:CGPointMake(right - 58, center)];
    CGFloat glyphContrast = 0, edgeContrast = 0;
    for (NSInteger y = -7; y <= 7; y += 2) {
        for (NSInteger x = 32; x <= 44; x++) {
            CGFloat sample = [self settingsPixelBrightness:image atPoint:CGPointMake(right - x, center + y)];
            glyphContrast = MAX(glyphContrast, fabs(sample - surface));
        }
        for (NSInteger x = 18; x <= 25; x++) {
            CGFloat sample = [self settingsPixelBrightness:image atPoint:CGPointMake(right - x, center + y)];
            edgeContrast = MAX(edgeContrast, fabs(sample - surface));
        }
    }
    XCTAssertGreaterThan(glyphContrast, 0.12, @"Disclosure glyph must be inside the card's trailing padding");
    XCTAssertLessThan(edgeContrast, 0.12, @"Disclosure glyph must not touch the card edge");
}

- (void)testAboutVisualReview
{
    [self.app terminate];
    self.app.launchArguments = @[@"--pageswell-ui-fixture", @"-AppleLanguages", @"(zh-Hans)", @"-AppleLocale", @"zh_CN", @"-RRMarkReadOnScroll", @"NO", @"-RRMarkReadOnScroll.local", @"NO", @"-kEnterUnread", @"NO", @"-kAutoTheme", @"NO", @"-kAutoThemeDarkMode", @"YES"];
    [self.app launch];
    [self tap:@"设置"];
    [self capture:@"01-settings"];
    [self tap:@"外观"];
    [self capture:@"02-appearance"];
    [self tap:@"reader-action-leaveSettings"];
    [self tap:@"阅读行为"];
    [self capture:@"03-reading-behavior"];
    [self tap:@"reader-action-leaveSettings"];
    [self tap:@"关于"];
    XCTAssertTrue([[self element:@"版本"] waitForExistenceWithTimeout:12]);
    XCTAssertTrue([[self element:@"清理缓存"] exists]);
    XCTAssertFalse([self element:@"开源代码"].exists);
    [self capture:@"04-about"];
    [self assertAboutDisclosureInset];
    [self tap:@"隐私政策"];
    XCUIElement *policy = self.app.textViews[@"pageswell.privacy-policy"].firstMatch;
    XCTAssertTrue([policy waitForExistenceWithTimeout:12]);
    NSString *text = [policy.value isKindOfClass:NSString.class] ? policy.value : policy.label;
    XCTAssertTrue([text containsString:@"Keychain"]);
    XCTAssertTrue([text containsString:@"iCloud Documents"]);
    XCTAssertFalse([text containsString:@"发行准备说明"]);
    [self capture:@"05-privacy-top"];
    [policy swipeUp];
    [self capture:@"06-privacy-scrolled"];
    [self tap:@"reader-action-closePrivacyPolicy"];
    [self tap:@"开源许可"];
    XCUIElement *upstream = [self element:@"Rework-Reader · 原始项目"];
    XCUIElement *source = [self element:@"Pageswell · 对应源码"];
    XCTAssertTrue([upstream waitForExistenceWithTimeout:12]);
    XCTAssertTrue(source.exists);
    XCTAssertLessThan(CGRectGetMinY(upstream.frame), CGRectGetMinY(source.frame));
    XCTAssertTrue([[self element:@"ChameleonFramework"] waitForExistenceWithTimeout:12]);
    [self capture:@"07-license-projects"];
    [self tap:@"ChameleonFramework"];
    XCUIElement *done = [[self.app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"label IN %@ OR identifier IN %@", @[@"完成", @"Done", @"關閉", @"Close"], @[@"Done", @"完成"]]] firstMatch];
    BOOL browserPresented = [done waitForExistenceWithTimeout:15];
    [self capture:@"08-project-browser"];
    XCTAssertTrue(browserPresented, @"In-app Safari dismiss control missing");
    [done tap];
    XCTAssertTrue([[self element:@"ChameleonFramework"] waitForExistenceWithTimeout:12]);
    for (NSInteger n = 0; n < 12 && ![self element:@"完整许可声明"].hittable; n++) [self.app swipeUp];
    [self capture:@"09-license-list-bottom"];
    [self tap:@"完整许可声明"];
    XCUIElement *credits = self.app.textViews[@"pageswell.open-source-notices"].firstMatch;
    XCTAssertTrue([credits waitForExistenceWithTimeout:12]);
    NSString *notices = [credits.value isKindOfClass:NSString.class] ? credits.value : credits.label;
    XCTAssertTrue([notices containsString:@"GNU GENERAL PUBLIC LICENSE"]);
    XCTAssertTrue([notices containsString:@"MagicalRecord"]);
    [self capture:@"10-full-notices"];
    [self tap:@"reader-action-closeOpenSourceNotices"];
    XCTAssertTrue([[self element:@"完整许可声明"] waitForExistenceWithTimeout:12]);
    [self tap:@"reader-action-leaveSettings"];
    XCTAssertTrue([[self element:@"隐私政策"] waitForExistenceWithTimeout:12]);
    [self capture:@"11-about-returned"];
}

// The Internal build exposes diagnostics under About. Release must not have this action.
- (void)testInternalAboutExposesDiagnosticsExport
{
    XCUIElement *settings = self.app.buttons[@"Settings"].firstMatch;
    XCTAssertTrue([settings waitForExistenceWithTimeout:12]);
    [settings tap];
    XCUIElement *about = self.app.staticTexts[@"About"].firstMatch;
    XCTAssertTrue([about waitForExistenceWithTimeout:12], @"About page entry not found");
    XCTAssertFalse([self element:@"Import OPML"].exists, @"OPML import belongs in Add Subscription");
    [about tap];
    XCUIElement *export = self.app.staticTexts[@"导出诊断信息 / Export Diagnostics"].firstMatch;
    XCTAssertTrue([export waitForExistenceWithTimeout:12], @"Internal About must offer diagnostics export");
    [self capture:@"internal-diagnostics-about-entry"];
}

- (void)testOpenReaderAndRotate
{
    self.app.launchArguments = [self.app.launchArguments arrayByAddingObjectsFromArray:@[@"-RRReaderAutomaticallyHidesChrome", @"NO"]];
    [self.app launch];
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        XCUIDevice.sharedDevice.orientation = UIDeviceOrientationLandscapeLeft;
        XCTAssertTrue([[self element:@"reader-split-placeholder"] waitForExistenceWithTimeout:12]);
        [self capture:@"05-ipad-split-placeholder"];
        XCUIDevice.sharedDevice.orientation = UIDeviceOrientationPortrait;
    }
    [self openArticles];
    [self tap:@"reader-article-ui-article-0"];
    XCUIElement *body = self.app.webViews.staticTexts[@"Pageswell fixture body."].firstMatch;
    XCTAssertTrue([body waitForExistenceWithTimeout:15], @"Fixture body did not render");
    [self capture:@"05-reader-portrait"];
    XCUIDevice.sharedDevice.orientation = UIDeviceOrientationLandscapeLeft;
    XCTAssertTrue([body waitForExistenceWithTimeout:15]);
    [self capture:@"06-reader-landscape"];
    XCUIDevice.sharedDevice.orientation = UIDeviceOrientationPortrait;
    [self tap:@"reader-action-closeArticle"];
    XCTAssertTrue([[self element:@"reader-article-ui-article-1"] waitForExistenceWithTimeout:12]);
    [self tap:@"reader-article-ui-article-0"];
    XCTAssertTrue([body waitForExistenceWithTimeout:15], @"Reopening must display the WebKit article");
    XCTAssertTrue(self.app.webViews.staticTexts[@"Local deterministic reader content."].exists);
    [self capture:@"06-reader-reopened"];

    XCUIElement *web = self.app.webViews.firstMatch;
    [web swipeUp];
    [web swipeUp];
    CGRect viewport = CGRectInset(web.frame, 0, 35);
    XCUIElementQuery *markers = [web.staticTexts matchingPredicate:[NSPredicate predicateWithFormat:@"label BEGINSWITH %@", @"Reading position marker"]];
    NSString *visibleMarker = nil;
    CGFloat markerY = 0;
    for (XCUIElement *marker in markers.allElementsBoundByIndex) {
        CGRect frame = marker.frame;
        if (!CGRectIsEmpty(frame) && CGRectContainsRect(viewport, frame)) {
            visibleMarker = marker.label;
            markerY = CGRectGetMinY(frame);
            break;
        }
    }
    XCTAssertNotNil(visibleMarker, @"Expected a reading position marker inside the scrolled viewport");
    XCTAssertLessThan(CGRectGetMaxY(body.frame), CGRectGetMinY(viewport), @"Test must scroll away from the beginning");
    [self capture:@"reader-before-closing-at-position"];
    [self tap:@"reader-action-closeArticle"];
    [self tap:@"reader-article-ui-article-0"];
    XCUIElement *restored = [markers matchingPredicate:[NSPredicate predicateWithFormat:@"label == %@", visibleMarker]].firstMatch;
    NSPredicate *atSavedPosition = [NSPredicate predicateWithBlock:^BOOL(XCUIElement *element, NSDictionary *bindings) {
        return element.exists && !CGRectIsEmpty(element.frame) && fabs(CGRectGetMinY(element.frame) - markerY) < 24;
    }];
    XCTNSPredicateExpectation *expectation = [[XCTNSPredicateExpectation alloc] initWithPredicate:atSavedPosition object:restored];
    XCTWaiterResult result = [XCTWaiter waitForExpectations:@[expectation] timeout:12];
    [self capture:@"reader-after-restoring-position"];
    XCTAssertEqual(result, XCTWaiterResultCompleted, @"Expected reading position at %.1f, got %.1f", markerY, CGRectGetMinY(restored.frame));
}

@end


// Independent PW-115 UI test. Kept out of PageswellUITests so the established
// A-D runner's six-test contract remains unchanged.
@interface PageswellPW115KeyboardUITests : XCTestCase
@end

@implementation PageswellPW115KeyboardUITests

- (void)testFolderEditorKeyboardDoesNotShowAccessoryToolbar
{
    XCUIApplication *app = [XCUIApplication new];
    app.launchArguments = @[@"--pageswell-ui-fixture", @"-AppleLanguages", @"(en)", @"-AppleLocale", @"en_US"];
    app.launchEnvironment = @{@"PAGESWELL_UI_FIXTURE": @"1"};
    [app launch];
    @try {
        XCUIElement *local = [[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"reader-account-local"].firstMatch;
        XCTAssertTrue([local waitForExistenceWithTimeout:15], @"Local fixture account missing");
        [local tap];
        XCUIElement *feed = [[app.cells matchingPredicate:[NSPredicate predicateWithFormat:@"label CONTAINS %@", @"Pageswell Fixture Feed"]] firstMatch];
        XCTAssertTrue([feed waitForExistenceWithTimeout:15], @"Fixture feed missing");
        [feed pressForDuration:1.2];
        XCUIElement *edit = [[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"Edit"].firstMatch;
        XCTAssertTrue([edit waitForExistenceWithTimeout:10], @"Feed context menu Edit missing");
        [edit tap];
        XCUIElement *newFolder = [[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"New Folder…"].firstMatch;
        XCTAssertTrue([newFolder waitForExistenceWithTimeout:10], @"New Folder entry missing");
        [newFolder tap];
        XCUIElement *alert = app.alerts.firstMatch;
        XCTAssertTrue([alert waitForExistenceWithTimeout:10], @"New Folder confirmation missing");
        XCUIElement *folderInput = alert.textFields.firstMatch;
        XCTAssertTrue(folderInput.exists);
        [folderInput tap];
        [folderInput typeText:@"PW115 Keyboard Fixture"];
        [alert.buttons[@"Save"] tap];
        XCUIElement *saveSubscription = app.buttons[@"Save"].firstMatch;
        XCTAssertTrue([saveSubscription waitForExistenceWithTimeout:10], @"Subscription Save missing");
        [saveSubscription tap];
        XCUIElement *folder = [[app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"label CONTAINS %@", @"PW115 Keyboard Fixture"]] firstMatch];
        XCTAssertTrue([folder waitForExistenceWithTimeout:15], @"Folder not created in isolated fixture");
        [folder pressForDuration:1.2];
        XCUIElement *editFolder = [[app descendantsMatchingType:XCUIElementTypeAny] matchingIdentifier:@"Edit Folder"].firstMatch;
        XCTAssertTrue([editFolder waitForExistenceWithTimeout:10], @"Folder context menu missing");
        [editFolder tap];
        XCUIElement *field = app.textFields[@"reader-folder-name"].firstMatch;
        XCTAssertTrue([field waitForExistenceWithTimeout:10], @"Folder rename field missing");
        [field tap];
        [field typeText:@" X"];
        XCTAssertTrue(app.keyboards.firstMatch.exists, @"Keyboard did not appear");
        XCTAttachment *screenshot = [XCTAttachment attachmentWithScreenshot:app.screenshot];
        screenshot.name = @"PW115-folder-keyboard-no-floating-accessory";
        screenshot.lifetime = XCTAttachmentLifetimeKeepAlways;
        [self addAttachment:screenshot];
        // iOS 26 renders the redundant IQ toolbar Done control as a floating checkmark.
        // The folder editor has its own navigation Save item; it needs no keyboard Done.
        XCTAssertFalse(app.buttons[@"Done"].exists, @"Unexpected floating keyboard Done toolbar");
    } @finally {
        [app terminate];
    }
}

@end


@interface PageswellPW109NaturalWakeUITests : XCTestCase
@end
@implementation PageswellPW109NaturalWakeUITests
- (void)observeInterval:(NSUInteger)interval seconds:(NSTimeInterval)seconds
{
    self.continueAfterFailure = NO;
    self.executionTimeAllowance = seconds + 120;
    XCUIApplication *app = [XCUIApplication new];
    app.launchEnvironment = @{@"PAGESWELL_PW109_TEST_INTERVAL": [NSString stringWithFormat:@"%lu", (unsigned long)interval],
                              @"PAGESWELL_PW109_AUDIT_RUN": NSUUID.UUID.UUIDString};
    [app launch];
    XCTAssertTrue([app waitForState:XCUIApplicationStateRunningForeground timeout:15]);
    // Let the empty initial sync drain. The host publishes only after independent
    // diagnostic confirmation of all three completions and the Home transition.
    XCTWaiter *warmup = [XCTWaiter new];
    [warmup waitForExpectations:@[[[XCTestExpectation alloc] initWithDescription:@"initial sync window"]] timeout:15];
    [XCUIDevice.sharedDevice pressButton:XCUIDeviceButtonHome];
    NSPredicate *backgrounded = [NSPredicate predicateWithBlock:^BOOL(XCUIApplication *application, NSDictionary *bindings) {
        return application.state == XCUIApplicationStateRunningBackground || application.state == XCUIApplicationStateRunningBackgroundSuspended;
    }];
    XCTNSPredicateExpectation *transition = [[XCTNSPredicateExpectation alloc] initWithPredicate:backgrounded object:app];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[transition] timeout:15], XCTWaiterResultCompleted);
    // No activate(), no private scheduler API, no simulated launch.
    XCTWaiter *observer = [XCTWaiter new];
    XCTAssertEqual([observer waitForExpectations:@[[[XCTestExpectation alloc] initWithDescription:@"natural observation window"]] timeout:seconds], XCTWaiterResultTimedOut);
    XCTAssertNotEqual(app.state, XCUIApplicationStateRunningForeground);
    // Host-side journal + read-only SQLite evidence, not this UI assertion alone,
    // determines whether a natural wake and actual durable insertion passed.
}
- (void)test120SecondNaturalWake { [self observeInterval:120 seconds:240]; }
- (void)test300SecondNaturalWake { [self observeInterval:300 seconds:720]; }
@end
