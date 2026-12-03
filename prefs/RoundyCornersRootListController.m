/*
 * Roundy Corners preference pane root controller.
 *
 * Loads specifiers from Resources/Root.plist. Writes go through
 * PSListController's setPreferenceValue:specifier:, which stores them with
 * CFPreferences under the "defaults" domain and posts the Darwin
 * notification declared by each specifier's PostNotification key — that is
 * what lets SpringBoard apply changes live, without a respring.
 */

#import "RoundyCornersRootListController.h"

#import <Foundation/Foundation.h>

/* Keep in sync with Tweak.x and prefs/Resources/Root.plist. */
static NSString * const kRCPrefDomain     = @"com.robloxguest12.roundycorners";
static NSString * const kRCPrefNotifyName = @"com.robloxguest12.roundycorners/PrefsChanged";
static NSString * const kRCPrefKeyRadius  = @"radius";
static NSString * const kRCPrefKeyDisplay = @"displayRadius";

static const double kRCDefaultRadius = 20.0;
static const double kRCMaximumRadius = 100.0;

@implementation RoundyCornersRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    /* Re-read stored values so the displayed current radius is always fresh. */
    if ([self respondsToSelector:@selector(reloadSpecifiers)]) {
        [self reloadSpecifiers];
    }
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    [super setPreferenceValue:value specifier:specifier];
    /* The slider moved: refresh the "Current Radius" row next to it. */
    if ([[specifier propertyForKey:@"key"] isEqualToString:kRCPrefKeyRadius]) {
        [self rc_refreshCurrentRadiusRow];
    }
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    if ([[specifier propertyForKey:@"key"] isEqualToString:kRCPrefKeyDisplay]) {
        double radius = kRCDefaultRadius;
        CFPropertyListRef raw = CFPreferencesCopyAppValue(
            (__bridge CFStringRef)kRCPrefKeyRadius, (__bridge CFStringRef)kRCPrefDomain);
        if (raw) {
            if (CFGetTypeID(raw) == CFNumberGetTypeID()) {
                double number = 0;
                CFNumberGetValue((CFNumberRef)raw, kCFNumberDoubleType, &number);
                if (isfinite(number)) {
                    radius = number;
                }
            }
            CFRelease(raw);
        }
        if (radius < 0) {
            radius = 0;
        }
        if (radius > kRCMaximumRadius) {
            radius = kRCMaximumRadius;
        }
        if (radius == floor(radius)) {
            return [NSString stringWithFormat:@"%.0f pt", radius];
        }
        return [NSString stringWithFormat:@"%.1f pt", radius];
    }
    return [super readPreferenceValue:specifier];
}

- (void)resetToDefaults:(id)sender {
    (void)sender;
    CFPreferencesSetAppValue(
        (__bridge CFStringRef)kRCPrefKeyRadius,
        (__bridge CFPropertyListRef)[NSNumber numberWithDouble:kRCDefaultRadius],
        (__bridge CFStringRef)kRCPrefDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kRCPrefDomain);
    /* Tell SpringBoard immediately, exactly like the specifiers' PostNotification. */
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)kRCPrefNotifyName,
                                         NULL, NULL, true);
    if ([self respondsToSelector:@selector(reloadSpecifiers)]) {
        [self reloadSpecifiers];
    }
}

#pragma mark - Helpers

- (void)rc_refreshCurrentRadiusRow {
    PSSpecifier *valueSpecifier = nil;
    for (PSSpecifier *specifier in [self specifiers]) {
        if ([[specifier propertyForKey:@"key"] isEqualToString:kRCPrefKeyDisplay]) {
            valueSpecifier = specifier;
            break;
        }
    }
    /* Guarded: reloadSpecifier: reloads a single row without disturbing the
     * slider mid-drag. If it were ever missing, the value still refreshes on
     * the next viewWillAppear. */
    if (valueSpecifier && [self respondsToSelector:@selector(reloadSpecifier:)]) {
        [self reloadSpecifier:valueSpecifier];
    }
}

@end
