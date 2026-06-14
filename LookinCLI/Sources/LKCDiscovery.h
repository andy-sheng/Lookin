//
//  LKCDiscovery.h
//  LookinCLI
//
//  https://lookin.work
//

#import <Foundation/Foundation.h>

@class LKCApp;

NS_ASSUME_NONNULL_BEGIN

/// 发现当前可调试的 iOS app：
/// - 模拟器：依次连接 loopback 的 47164 ~ 47169 端口
/// - USB 真机：通过 usbmuxd 枚举设备后连接每台设备的 47175 ~ 47179 端口
/// 对每个连上的 channel 请求 LookinAppInfo，失败的（如 app 在后台）会被过滤掉并记录到 notes 里。
@interface LKCDiscovery : NSObject

/// usbWait 为等待 usbmuxd 上报已插入设备的时长（秒），includeUSB 为 NO 时忽略
+ (void)findAppsIncludingUSB:(BOOL)includeUSB
                     usbWait:(NSTimeInterval)usbWait
                  completion:(void (^)(NSArray<LKCApp *> *apps, NSArray<NSString *> *notes))completion;

@end

NS_ASSUME_NONNULL_END
