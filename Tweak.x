/*
 * Roundy Corners — system-wide rounded screen corners.
 *
 * This dylib is injected into SpringBoard only (see RoundyCorners.plist).
 * It creates a single transparent UIWindow owned by SpringBoard, at
 * UIWindowLevelAlert, containing a CAShapeLayer with the even-odd fill rule:
 * the layer's path covers the whole screen plus a rounded rectangle inset by
 * the corner radius, so only the four corner wedges are filled black while the
 * centre stays fully transparent. The window ignores all touches, so they
 * fall through to whatever is underneath.
 *
 * Why a SpringBoard-owned window can sit above third-party apps:
 * the window server composites windows from every process by window level,
 * and SpringBoard already hosts system UI that visibly renders above running
 * apps (notification banners, Control Center, the volume HUD — all of which
 * are SpringBoard-owned windows: SBBannerWindow, SBControlCenterWindow,
 * SBHUDWindow in the SpringBoard.tbd symbols). An elevated-level window in
 * the SpringBoard process therefore participates in the same ordering.
 * Caveats and the fallback architecture are documented in README.md — this
 * has not been verified on a physical device yet.
 *
 * Preferences are read with CFPreferences from the same domain the Settings
 * preference bundle writes to, and a Darwin notification
 * ("com.robloxguest12.roundycorners/PrefsChanged", posted by the pane via
 * the specifiers' PostNotification key) triggers a live re-apply without a
 * respring.
 */

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <Foundation/Foundation.h>
#import <math.h>

#pragma mark - Preference constants (keep in sync with prefs/Resources/Root.plist)

static NSString * const kRCPrefDomain     = @"com.robloxguest12.roundycorners";
static NSString * const kRCPrefNotifyName = @"com.robloxguest12.roundycorners/PrefsChanged";
static NSString * const kRCPrefKeyEnabled = @"enabled";
static NSString * const kRCPrefKeyRadius  = @"radius";

static const double kRCDefaultRadius = 20.0;
static const double kRCMaximumRadius = 100.0;

#pragma mark - Preference reading

static BOOL RCPreferenceBool(NSString *key, BOOL fallback) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kRCPrefDomain);
    CFPropertyListRef raw = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                      (__bridge CFStringRef)kRCPrefDomain);
    if (!raw) {
        return fallback;
    }
    BOOL value = fallback;
    if (CFGetTypeID(raw) == CFBooleanGetTypeID()) {
        value = CFBooleanGetValue((CFBooleanRef)raw);
    } else if (CFGetTypeID(raw) == CFNumberGetTypeID()) {
        NSInteger integer = 0;
        CFNumberGetValue((CFNumberRef)raw, kCFNumberNSIntegerType, &integer);
        value = (integer != 0);
    }
    CFRelease(raw);
    return value;
}

static double RCPreferenceRadius(void) {
    double value = kRCDefaultRadius;
    CFPropertyListRef raw = CFPreferencesCopyAppValue((__bridge CFStringRef)kRCPrefKeyRadius,
                                                      (__bridge CFStringRef)kRCPrefDomain);
    if (raw) {
        if (CFGetTypeID(raw) == CFNumberGetTypeID()) {
            double number = 0;
            CFNumberGetValue((CFNumberRef)raw, kCFNumberDoubleType, &number);
            if (isfinite(number)) {
                value = number;
            }
        }
        CFRelease(raw);
    }
    if (value < 0) {
        value = 0;
    }
    if (value > kRCMaximumRadius) {
        value = kRCMaximumRadius;
    }
    return value;
}

#pragma mark - Forward declarations

static void RCApplyPreferences(void);
static void RCEnsureOverlayWindow(void);
static void RCScheduleApply(void);

#pragma mark - Overlay window

/*
 * A window whose hitTest: always returns nil. Together with
 * userInteractionEnabled = NO this makes every touch fall through to the
 * content below the window instead of being consumed by the mask.
 */
@interface RCTouchThroughWindow : UIWindow
@end

@implementation RCTouchThroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    (void)point;
    (void)event;
    return nil;
}
@end

/*
 * Minimal root view controller: SpringBoard logs a warning for visible
 * windows without one, and if UIKit ever drives rotation for this window we
 * get a viewWillTransitionToSize: callback as an extra re-apply trigger.
 */
@interface RCOverlayViewController : UIViewController
@end

@implementation RCOverlayViewController

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:nil
                                 completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        (void)context;
        RCApplyPreferences();
    }];
}

@end

#pragma mark - Overlay state

static UIWindow *gOverlayWindow = nil;
static CAShapeLayer *gCornerMask = nil;
static NSUInteger gApplyGeneration = 0;

#pragma mark - Applying preferences to the overlay

static void RCApplyPreferences(void) {
    if (!gOverlayWindow || !gCornerMask) {
        return;
    }

    BOOL enabled = RCPreferenceBool(kRCPrefKeyEnabled, YES);
    if (!enabled) {
        gOverlayWindow.hidden = YES;
        return;
    }
    gOverlayWindow.hidden = NO;

    /*
     * Keep the window matched to the current interface-orientation bounds.
     * A window created outside a UIScene is not reliably rotated by UIKit,
     * so we reset any transform UIKit may have applied and fit the window to
     * UIScreen's (orientation-aware) bounds ourselves.
     */
    gOverlayWindow.transform = CGAffineTransformIdentity;
    gOverlayWindow.frame = UIScreen.mainScreen.bounds;
    gCornerMask.frame = gOverlayWindow.bounds;

    CGRect rect = gOverlayWindow.bounds;
    double requested = RCPreferenceRadius();
    CGFloat radius = (CGFloat)requested;
    CGFloat maximumRadius = MIN(rect.size.width, rect.size.height) / 2.0;
    if (radius > maximumRadius) {
        radius = maximumRadius;
    }

    if (radius <= 0) {
        /* No corners requested: render nothing (a single even-odd rect would
         * fill the whole screen). */
        gCornerMask.path = nil;
        return;
    }

    /*
     * Even-odd fill rule: outer screen rect + inner rounded rect. Points
     * inside both subpaths (the whole screen minus the corner wedges) have
     * crossing count 2 -> even -> not filled. Corner wedges have crossing
     * count 1 -> odd -> filled black. The centre stays transparent.
     */
    UIBezierPath *path = [UIBezierPath bezierPathWithRect:rect];
    [path appendPath:[UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:radius]];
    gCornerMask.path = path.CGPath;
}

#pragma mark - Window construction

static void RCEnsureOverlayWindow(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RCEnsureOverlayWindow();
        });
        return;
    }
    if (gOverlayWindow) {
        return;
    }

    RCTouchThroughWindow *window =
        [[RCTouchThroughWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    window.windowLevel = UIWindowLevelAlert;   // above normal application windows (level 0)
    window.backgroundColor = UIColor.clearColor;
    window.opaque = NO;
    window.userInteractionEnabled = NO;        // touches fall through to the app below

    RCOverlayViewController *rootController = [[RCOverlayViewController alloc] init];
    rootController.view.backgroundColor = UIColor.clearColor;
    rootController.view.userInteractionEnabled = NO;
    window.rootViewController = rootController;

    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.fillColor = UIColor.blackColor.CGColor;
    mask.fillRule = kCAFillRuleEvenOdd;
    mask.frame = window.bounds;
    [window.layer addSublayer:mask];

    gOverlayWindow = window;
    gCornerMask = mask;

    /* Show the window without stealing SpringBoard's key-window status. */
    window.hidden = NO;

    RCApplyPreferences();
}

#pragma mark - Update scheduling (rotation / size changes)

/*
 * Rotation animations take a few hundred milliseconds and UIScreen's bounds
 * only settle once the interface orientation has changed, so re-apply now,
 * shortly after, and once more after the animation window.
 */
static void RCScheduleApply(void) {
    NSUInteger generation = ++gApplyGeneration;
    void (^applyIfCurrent)(void) = ^{
        if (generation != gApplyGeneration) {
            return;
        }
        RCEnsureOverlayWindow();
        RCApplyPreferences();
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), applyIfCurrent);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.40 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), applyIfCurrent);
}

#pragma mark - Observers

/* Darwin notification posted by the Settings pane (PostNotification key). */
static void RCPreferencesChanged(CFNotificationCenterRef center, void *observer,
                                 CFStringRef name, const void *object,
                                 CFDictionaryRef userInfo) {
    (void)center;
    (void)observer;
    (void)name;
    (void)object;
    (void)userInfo;
    dispatch_async(dispatch_get_main_queue(), ^{
        RCEnsureOverlayWindow();
        RCApplyPreferences();
    });
}

static void RCInstallObservers(void) {
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];

    [center addObserverForName:UIDeviceOrientationDidChangeNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
        (void)note;
        RCScheduleApply();
    }];

    /*
     * The status-bar orientation constant is deprecated but SpringBoard is a
     * scene-less UIApplication process and still posts it. Referenced as a
     * literal to avoid the deprecation warning; harmless if a future iOS
     * stops posting it (the device-orientation observer above still runs).
     */
    [center addObserverForName:@"UIApplicationDidChangeStatusBarOrientationNotification"
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
        (void)note;
        RCScheduleApply();
    }];

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    NULL,
                                    RCPreferencesChanged,
                                    (__bridge CFStringRef)kRCPrefNotifyName,
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
}

#pragma mark - Constructor

%ctor {
    @autoreleasepool {
        RCInstallObservers();

        if ([UIApplication sharedApplication] != nil) {
            /* Late injection into an already-running SpringBoard. */
            RCEnsureOverlayWindow();
        } else {
            /* Normal path: the dylib loads before UIApplicationMain. */
            __block id token = nil;
            token = [[NSNotificationCenter defaultCenter]
                addObserverForName:UIApplicationDidFinishLaunchingNotification
                            object:nil
                             queue:[NSOperationQueue mainQueue]
                        usingBlock:^(NSNotification *note) {
                (void)note;
                [[NSNotificationCenter defaultCenter] removeObserver:token];
                RCEnsureOverlayWindow();
            }];

            /* Fallback in case the launch notification already fired. */
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if (gOverlayWindow == nil && [UIApplication sharedApplication] != nil) {
                    RCEnsureOverlayWindow();
                }
            });
        }
    }
}
