#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreData/CoreData.h>
#import <UserNotifications/UserNotifications.h>
@import MagicalRecord;

static NSString * const RRReadingBehaviorNotificationPreferenceChanged = @"RRReadingBehaviorNotificationPreferenceChanged";

static inline NSPredicate *RRReadingBehaviorUnreadPredicate(void)
{
    // Detached retained copies are not live subscription articles.
    return [NSPredicate predicateWithFormat:@"readed == NO AND feed.account != nil AND retainedAccountID == nil"];
}

static inline NSUInteger RRReadingBehaviorUnreadCount(void)
{
    NSManagedObjectContext *context = [NSManagedObjectContext MR_rootSavingContext];
    if (!context) return NSNotFound;
    __block NSUInteger count = NSNotFound;
    [context performBlockAndWait:^{
        NSFetchRequest *request = [NSFetchRequest fetchRequestWithEntityName:@"EntityFeedArticle"];
        request.predicate = RRReadingBehaviorUnreadPredicate();
        count = [context countForFetchRequest:request error:nil];
    }];
    return count;
}

static inline BOOL RRReadingBehaviorCanNotify(UNNotificationSettings *settings)
{
    return settings.authorizationStatus != UNAuthorizationStatusDenied &&
        settings.authorizationStatus != UNAuthorizationStatusNotDetermined &&
        (settings.alertSetting == UNNotificationSettingEnabled || settings.notificationCenterSetting == UNNotificationSettingEnabled);
}

static inline BOOL RRReadingBehaviorCanBadge(UNNotificationSettings *settings)
{
    return settings.authorizationStatus != UNAuthorizationStatusDenied &&
        settings.authorizationStatus != UNAuthorizationStatusNotDetermined && settings.badgeSetting == UNNotificationSettingEnabled;
}

static inline BOOL RRReadingBehaviorBackgroundFailed(NSUInteger succeeded, NSUInteger failed)
{
    return failed > 0 && succeeded == 0;
}
