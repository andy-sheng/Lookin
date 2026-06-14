//
//  LKCDiscovery.m
//  LookinCLI
//
//  https://lookin.work
//

#import "LKCDiscovery.h"
#import "LKCApp.h"
#import "LKCDefines.h"
#import "LookinDefines.h"
#import "Lookin_PTChannel.h"
#import "Lookin_PTUSBHub.h"
#import "LookinAppInfo.h"

@interface LKCDiscovery ()

@property(nonatomic, strong) NSMutableArray<LKCApp *> *apps;
@property(nonatomic, strong) NSMutableArray<NSString *> *notes;
@property(nonatomic, strong) NSMutableOrderedSet<NSNumber *> *usbDeviceIDs;
@property(nonatomic, strong) NSMutableArray<id> *observers;

@end

@implementation LKCDiscovery

+ (void)findAppsIncludingUSB:(BOOL)includeUSB usbWait:(NSTimeInterval)usbWait completion:(void (^)(NSArray<LKCApp *> *, NSArray<NSString *> *))completion {
    static NSMutableArray *aliveDiscoveries;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        aliveDiscoveries = [NSMutableArray array];
    });

    LKCDiscovery *discovery = [LKCDiscovery new];
    [aliveDiscoveries addObject:discovery];
    [discovery _startIncludingUSB:includeUSB usbWait:usbWait completion:^(NSArray<LKCApp *> *apps, NSArray<NSString *> *notes) {
        [aliveDiscoveries removeObject:discovery];
        completion(apps, notes);
    }];
}

- (instancetype)init {
    if (self = [super init]) {
        _apps = [NSMutableArray array];
        _notes = [NSMutableArray array];
        _usbDeviceIDs = [NSMutableOrderedSet orderedSet];
        _observers = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc {
    for (id observer in self.observers) {
        [[NSNotificationCenter defaultCenter] removeObserver:observer];
    }
}

- (void)_startIncludingUSB:(BOOL)includeUSB usbWait:(NSTimeInterval)usbWait completion:(void (^)(NSArray<LKCApp *> *, NSArray<NSString *> *))completion {
    dispatch_group_t connectGroup = dispatch_group_create();

    if (includeUSB) {
        [self _startListeningForUSBDevices];
    }

    // 模拟器端口（loopback），没有 app 监听时会立即 ECONNREFUSED
    for (int port = LookinSimulatorIPv4PortNumberStart; port <= LookinSimulatorIPv4PortNumberEnd; port++) {
        dispatch_group_enter(connectGroup);
        Lookin_PTChannel *channel = [Lookin_PTChannel channelWithDelegate:nil];
        [channel connectToPort:(in_port_t)port IPv4Address:INADDR_LOOPBACK callback:^(NSError *error, Lookin_PTAddress *address) {
            if (error) {
                [channel close];
            } else {
                NSString *transport = [NSString stringWithFormat:@"simulator:%d", port];
                [self.apps addObject:[[LKCApp alloc] initWithChannel:channel transport:transport]];
            }
            dispatch_group_leave(connectGroup);
        }];
    }

    if (includeUSB) {
        // 等待 usbmuxd 上报已插入的设备，然后逐个端口尝试连接
        dispatch_group_enter(connectGroup);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(usbWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            for (NSNumber *deviceID in self.usbDeviceIDs) {
                for (int port = LookinUSBDeviceIPv4PortNumberStart; port <= LookinUSBDeviceIPv4PortNumberEnd; port++) {
                    dispatch_group_enter(connectGroup);
                    Lookin_PTChannel *channel = [Lookin_PTChannel channelWithDelegate:nil];
                    [channel connectToPort:port overUSBHub:Lookin_PTUSBHub.sharedHub deviceID:deviceID callback:^(NSError *error) {
                        if (error) {
                            [channel close];
                        } else {
                            NSString *transport = [NSString stringWithFormat:@"usb:%d@device%@", port, deviceID];
                            [self.apps addObject:[[LKCApp alloc] initWithChannel:channel transport:transport]];
                        }
                        dispatch_group_leave(connectGroup);
                    }];
                }
            }
            dispatch_group_leave(connectGroup);
        });
    }

    dispatch_group_notify(connectGroup, dispatch_get_main_queue(), ^{
        [self _fetchAppInfosWithCompletion:completion];
    });
}

- (void)_fetchAppInfosWithCompletion:(void (^)(NSArray<LKCApp *> *, NSArray<NSString *> *))completion {
    if (!self.apps.count) {
        completion(@[], self.notes);
        return;
    }
    dispatch_group_t infoGroup = dispatch_group_create();
    NSMutableArray<LKCApp *> *validApps = [NSMutableArray array];
    for (LKCApp *app in self.apps) {
        dispatch_group_enter(infoGroup);
        [app fetchAppInfoNeedImages:NO completion:^(LookinAppInfo *info, NSError *error) {
            if (info) {
                [validApps addObject:app];
            } else {
                [self.notes addObject:[NSString stringWithFormat:@"%@: %@", app.transport, error.localizedDescription]];
            }
            dispatch_group_leave(infoGroup);
        }];
    }
    dispatch_group_notify(infoGroup, dispatch_get_main_queue(), ^{
        // 按 transport 排序，保证输出顺序稳定
        [validApps sortUsingComparator:^NSComparisonResult(LKCApp *a, LKCApp *b) {
            return [a.transport compare:b.transport];
        }];
        completion(validApps, self.notes);
    });
}

- (void)_startListeningForUSBDevices {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    __weak typeof(self) weakSelf = self;
    id attachObserver = [nc addObserverForName:Lookin_PTUSBDeviceDidAttachNotification object:Lookin_PTUSBHub.sharedHub queue:nil usingBlock:^(NSNotification *note) {
        NSNumber *deviceID = note.userInfo[@"DeviceID"];
        if (deviceID) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf.usbDeviceIDs addObject:deviceID];
            });
        }
    }];
    [self.observers addObject:attachObserver];
}

@end
