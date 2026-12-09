//
//  RRSettingPresenter+Swith.m
//  rework-reader
//
//  Created by 张超 on 2019/4/14.
//  Copyright © 2019 orzer. All rights reserved.
//

#import "RRSettingPresenter+Swith.h"
@import UserNotifications;
#import "RRModelItem.h"
#import "../../../Functions/Custom/RRReadingBehavior.h"
@import ui_base;

// Main-queue-only, independent authorization generations per preference.
static NSMutableDictionary<NSString *, NSUUID *> *RRNotificationPreferenceGenerations(void)
{
    static NSMutableDictionary *generations;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ generations = [NSMutableDictionary dictionary]; });
    return generations;
}

static NSMutableSet<NSString *> *RRNotificationPreferencePending(void)
{
    static NSMutableSet *pending;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ pending = [NSMutableSet set]; });
    return pending;
}

@implementation RRSettingPresenter (Swith)


- (void)pwRefreshNotificationSettings
{
    if (!self.notiSetting && !self.badgeSetting) return;
    NSDictionary *generations = RRNotificationPreferenceGenerations().copy;
    __weak typeof(self) weakSelf = self;
    [UNUserNotificationCenter.currentNotificationCenter getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf) return;
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            NSArray *rows = @[(id)strongSelf.notiSetting ?: NSNull.null, (id)strongSelf.badgeSetting ?: NSNull.null];
            for (RRSetting *setting in rows) {
                if (![setting isKindOfClass:RRSetting.class]) continue;
                NSString *key = setting.switchkey;
                if ([RRNotificationPreferencePending() containsObject:key] || generations[key] != RRNotificationPreferenceGenerations()[key]) continue;
                BOOL allowed = setting == strongSelf.badgeSetting ? RRReadingBehaviorCanBadge(settings) : RRReadingBehaviorCanNotify(settings);
                if (!allowed && [defaults boolForKey:key]) {
                    [defaults setBool:NO forKey:key];
                    [NSNotificationCenter.defaultCenter postNotificationName:RRReadingBehaviorNotificationPreferenceChanged object:nil];
                }
                setting.switchValue = @([defaults boolForKey:key] && allowed);
            }
        });
    }];
}

- (void)pwChangeNotificationPreference:(RRSetting *)setting sender:(UISwitch *)sender badge:(BOOL)badge
{
    if (!setting || ![sender isKindOfClass:UISwitch.class]) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *key = setting.switchkey;
    NSUUID *generation = NSUUID.UUID;
    RRNotificationPreferenceGenerations()[key] = generation;
    [RRNotificationPreferencePending() removeObject:key];
    if (!sender.on) {
        [defaults setBool:NO forKey:key];
        [NSNotificationCenter.defaultCenter postNotificationName:RRReadingBehaviorNotificationPreferenceChanged object:nil];
        return;
    }
    __weak typeof(self) weakSelf = self;
    // Do not enable the persisted preference until the required permission is granted.
    [RRNotificationPreferencePending() addObject:key];
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    UNAuthorizationOptions options = badge ? UNAuthorizationOptionBadge : (UNAuthorizationOptionAlert | UNAuthorizationOptionSound);
    [center requestAuthorizationWithOptions:options completionHandler:^(BOOL granted, NSError *error) {
        [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (RRNotificationPreferenceGenerations()[key] != generation) return;
                [RRNotificationPreferencePending() removeObject:key];
                BOOL allowed = !error && (badge ? RRReadingBehaviorCanBadge(settings) : RRReadingBehaviorCanNotify(settings));
                if (!allowed) {
                    [defaults setBool:NO forKey:setting.switchkey];
                    setting.switchValue = @NO;
                    UIViewController *controller = (UIViewController *)weakSelf.view;
                    if (controller.viewIfLoaded.window && !controller.presentedViewController) {
                        UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"reader.allow-notifications-for-reader-in-settings", nil) message:nil preferredStyle:UIAlertControllerStyleAlert];
                        [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
                        [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"reader.open-settings", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                            [UIApplication.sharedApplication openURL:[NSURL URLWithString:UIApplicationOpenSettingsURLString] options:@{} completionHandler:nil];
                        }]];
                        [controller presentViewController:alert animated:YES completion:nil];
                    }
                } else {
                    [defaults setBool:YES forKey:key];
                    setting.switchValue = @YES;
                }
                [NSNotificationCenter.defaultCenter postNotificationName:RRReadingBehaviorNotificationPreferenceChanged object:nil];
            });
        }];
    }];
}

- (void)changeNoti:(UISwitch *)sender
{
    [self pwChangeNotificationPreference:self.notiSetting sender:sender badge:NO];
}

- (void)changeNotiBadge:(UISwitch *)sender
{
    [self pwChangeNotificationPreference:self.badgeSetting sender:sender badge:YES];
}

- (void)changeEnterUnread:(UISwitch*)sender
{
    if (![sender isKindOfClass:[UISwitch class]]) {
        return;
    }
    [[NSUserDefaults standardUserDefaults] setBool:[sender isOn] forKey:self.enterUnreadSetting.switchkey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)changeiCloud:(UISwitch*)sender
{
    if (![sender isKindOfClass:[UISwitch class]]) {
        return;
    }
    [[NSUserDefaults standardUserDefaults] setBool:[sender isOn] forKey:self.iCloudSetting.switchkey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)changeToolBack:(UISwitch*)sender
{
    if (![sender isKindOfClass:[UISwitch class]]) {
        return;
    }
    
    [[NSUserDefaults standardUserDefaults] setBool:[sender isOn] forKey:self.toolBackSetting.switchkey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)changeHideFailed:(UISwitch*)sender
{
    if (![sender isKindOfClass:[UISwitch class]]) {
        return;
    }
    
    [[NSUserDefaults standardUserDefaults] setBool:[sender isOn] forKey:self.hideFailedSetting.switchkey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    
    [[NSNotificationCenter defaultCenter] postNotificationName:@"RRMainListNeedUpdate" object:nil];
}



- (void)changeArticleDetial:(UISwitch*)sender
{
    if (![sender isKindOfClass:[UISwitch class]]) {
        return;
    }
    
    [[NSUserDefaults standardUserDefaults] setBool:[sender isOn] forKey:self.articleDetialSetting.switchkey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}


- (void)changeAutoTheme:(UISwitch*)sender
{
    if (![sender isKindOfClass:[UISwitch class]]) {
        return;
    }
    
    [[NSUserDefaults standardUserDefaults] setBool:[sender isOn] forKey:self.autoThemeSetting.switchkey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)changeAutoThemeDarkMode:(UISwitch*)sender
{
    if (![sender isKindOfClass:[UISwitch class]]) {
        return;
    }
    
    [[NSUserDefaults standardUserDefaults] setBool:[sender isOn] forKey:self.autoThemeDarkModeSetting.switchkey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}



@end
