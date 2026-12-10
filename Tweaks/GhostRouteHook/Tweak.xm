//
//  GhostRouteHook
//
//  把 GhostRoute 写进 /var/mobile/Library/GhostRoute/state.json 的坐标
//  注入到 CLLocationManager，让目标 App 读到的是模拟位置。
//
//  设计取舍：
//  - 只在 `active == true` 时接管，插件停止即自动回到真实定位，不需要重启目标 App；
//  - 每次回调都重新读文件，而不是常驻内存 —— 文件只有几百字节，读一次几微秒，
//    换来的是「改坐标立即生效、不用发信号」；
//  - 用 0.5 s 的定时器主动把位置喂给 delegate，是因为真实定位的更新频率由系统决定，
//    我们没法让 CoreLocation 自己去产生我们的坐标。
//

#import <CoreLocation/CoreLocation.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

static NSString *const GRStatePath = @"/var/mobile/Library/GhostRoute/state.json";
static NSString *const GRRootlessStatePath = @"/var/jb/var/mobile/Library/GhostRoute/state.json";
static NSString *const GRPrefsDomain = @"com.ghostroute.hook";

#pragma mark - 配置

/// 是否对这个进程生效。
/// 优先级：`enabled`（总开关） > `bundles`（白名单，非空时只对列表内的 bundle 生效）。
static BOOL GRShouldApply(void) {
    static BOOL enabled = YES;
    static NSArray<NSString *> *allowlist = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:GRPrefsDomain];
        if ([defaults objectForKey:@"enabled"] != nil) {
            enabled = [defaults boolForKey:@"enabled"];
        }
        id list = [defaults objectForKey:@"bundles"];
        if ([list isKindOfClass:[NSArray class]]) {
            allowlist = (NSArray<NSString *> *)list;
        }
    });

    if (!enabled) {
        return NO;
    }

    NSString *bundleID = [NSBundle mainBundle].bundleIdentifier;
    if (bundleID.length == 0) {
        // 守护进程 / 命令行工具，没有 UI 也没有定位需求，直接跳过。
        return NO;
    }
    if (allowlist.count > 0) {
        return [allowlist containsObject:bundleID];
    }
    return YES;
}

#pragma mark - 状态读取

static NSDictionary *GRLoadState(void) {
    for (NSString *path in @[ GRStatePath, GRRootlessStatePath ]) {
        NSData *data = [NSData dataWithContentsOfFile:path];
        if (data.length == 0) {
            continue;
        }
        id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        if ([object isKindOfClass:[NSDictionary class]]) {
            return (NSDictionary *)object;
        }
    }

    // 退路：cfprefsd 里的同名域（部分安装方式下沙盒写不了文件，但读得到偏好）。
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:GRPrefsDomain];
    if ([defaults objectForKey:@"active"] == nil) {
        return nil;
    }
    return @{
        @"active" : [defaults objectForKey:@"active"] ?: @NO,
        @"lat" : [defaults objectForKey:@"lat"] ?: @0,
        @"lon" : [defaults objectForKey:@"lon"] ?: @0,
        @"heading" : [defaults objectForKey:@"heading"] ?: @0,
        @"speed" : [defaults objectForKey:@"speed"] ?: @0,
    };
}

static CLLocation *GRFakeLocation(void) {
    NSDictionary *state = GRLoadState();
    if (![state[@"active"] boolValue]) {
        return nil;
    }

    double latitude = [state[@"lat"] doubleValue];
    double longitude = [state[@"lon"] doubleValue];
    if (fabs(latitude) < 0.000001 && fabs(longitude) < 0.000001) {
        return nil;
    }

    CLLocationCoordinate2D coordinate = CLLocationCoordinate2DMake(latitude, longitude);
    if (!CLLocationCoordinate2DIsValid(coordinate)) {
        return nil;
    }

    return [[CLLocation alloc] initWithCoordinate:coordinate
                                         altitude:38.0
                               horizontalAccuracy:5.0
                                 verticalAccuracy:8.0
                                           course:[state[@"heading"] doubleValue]
                                            speed:MAX(0.0, [state[@"speed"] doubleValue])
                                        timestamp:[NSDate date]];
}

#pragma mark - 驱动

@interface GRDriver : NSObject
@property(nonatomic, strong) NSMapTable<CLLocationManager *, NSTimer *> *timers;
+ (instancetype)sharedDriver;
- (CLLocation *)currentFakeLocation;
- (void)attachManager:(CLLocationManager *)manager;
- (void)detachManager:(CLLocationManager *)manager;
@end

@implementation GRDriver

+ (instancetype)sharedDriver {
    static GRDriver *driver = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        driver = [[GRDriver alloc] init];
        driver.timers = [NSMapTable weakToStrongObjectsMapTable];
    });
    return driver;
}

- (CLLocation *)currentFakeLocation {
    return GRFakeLocation();
}

- (void)attachManager:(CLLocationManager *)manager {
    if (manager == nil) {
        return;
    }
    if ([self.timers objectForKey:manager] != nil) {
        return;
    }
    if (self.currentFakeLocation == nil) {
        return;
    }

    __weak CLLocationManager *weakManager = manager;
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.5
                                            repeats:YES
                                              block:^(NSTimer *_Nonnull tick) {
                                                  CLLocationManager *strongManager = weakManager;
                                                  if (strongManager == nil) {
                                                      [tick invalidate];
                                                      return;
                                                  }
                                                  CLLocation *location = [[GRDriver sharedDriver] currentFakeLocation];
                                                  if (location == nil) {
                                                      return;
                                                  }
                                                  id<CLLocationManagerDelegate> delegate = strongManager.delegate;
                                                  if ([delegate respondsToSelector:@selector(locationManager:didUpdateLocations:)]) {
                                                      [delegate locationManager:strongManager
                                                              didUpdateLocations:@[ location ]];
                                                  }
                                              }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    [self.timers setObject:timer forKey:manager];
}

- (void)detachManager:(CLLocationManager *)manager {
    if (manager == nil) {
        return;
    }
    NSTimer *timer = [self.timers objectForKey:manager];
    if (timer != nil) {
        [timer invalidate];
        [self.timers removeObjectForKey:manager];
    }
}

@end

#pragma mark - Hook

%hook CLLocationManager

- (CLLocation *)location {
    if (GRShouldApply()) {
        CLLocation *fake = [[GRDriver sharedDriver] currentFakeLocation];
        if (fake != nil) {
            return fake;
        }
    }
    return %orig;
}

- (void)startUpdatingLocation {
    %orig;
    if (GRShouldApply()) {
        [[GRDriver sharedDriver] attachManager:self];
    }
}

- (void)stopUpdatingLocation {
    %orig;
    [[GRDriver sharedDriver] detachManager:self];
}

- (void)requestLocation {
    %orig;

    if (!GRShouldApply()) {
        return;
    }
    CLLocation *fake = [[GRDriver sharedDriver] currentFakeLocation];
    if (fake == nil) {
        return;
    }

    id<CLLocationManagerDelegate> delegate = self.delegate;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([delegate respondsToSelector:@selector(locationManager:didUpdateLocations:)]) {
            [delegate locationManager:self didUpdateLocations:@[ fake ]];
        }
    });
}

+ (CLAuthorizationStatus)authorizationStatus {
    if (GRShouldApply()) {
        NSDictionary *state = GRLoadState();
        if ([state[@"active"] boolValue]) {
            // 没授权时很多 App 会直接忽略回调，这里在模拟期间伪装成「使用期间已授权」。
            return kCLAuthorizationStatusAuthorizedWhenInUse;
        }
    }
    return %orig;
}

+ (BOOL)locationServicesEnabled {
    if (GRShouldApply()) {
        NSDictionary *state = GRLoadState();
        if ([state[@"active"] boolValue]) {
            return YES;
        }
    }
    return %orig;
}

%end

%ctor {
    if (GRShouldApply()) {
        NSLog(@"[GhostRoute] hook active in %@", [NSBundle mainBundle].bundleIdentifier ?: @"?");
    }
}
