//
//  LKCApp.h
//  LookinCLI
//
//  https://lookin.work
//

#import <Foundation/Foundation.h>
#import "Lookin_PTChannel.h"

@class LookinAppInfo, LookinHierarchyInfo, LookinDisplayItem, LookinObject;

NS_ASSUME_NONNULL_BEGIN

/// 每一帧 response 对应一个 LookinConnectionResponseAttachment，多帧响应按顺序聚合到数组里
typedef void (^LKCRequestCompletion)(NSArray * _Nullable responseDatas, NSError * _Nullable error);

/// 代表一个已通过 PeerTalk 连上的 iOS app。
/// 职责对应 GUI 客户端的 LKConnectionManager + LKInspectableApp：ping、版本校验、请求收发、多帧聚合，
/// 但用 block 回调实现，不依赖 ReactiveObjC。
@interface LKCApp : NSObject <Lookin_PTChannelDelegate>

@property(nonatomic, strong, readonly) Lookin_PTChannel *channel;
/// 连接方式描述，如 "simulator:47164"、"usb:47175"
@property(nonatomic, copy, readonly) NSString *transport;
@property(nonatomic, strong, nullable) LookinAppInfo *appInfo;
/// 从 ping 响应里读到的 LookinServer 协议版本，未知时为 -1
@property(nonatomic, assign, readonly) int serverVersion;

- (instancetype)initWithChannel:(Lookin_PTChannel *)channel transport:(NSString *)transport;

/// 发请求前会先 ping（探测存活/后台状态）并校验 server 协议版本，与 GUI 客户端行为一致。
/// completion 的 responseDatas 是每帧 attachment.data 组成的数组（单帧响应时长度为 1）
- (void)requestWithType:(uint32_t)type
                   data:(nullable NSObject *)data
                timeout:(NSTimeInterval)timeout
             completion:(LKCRequestCompletion)completion;

- (void)fetchAppInfoNeedImages:(BOOL)needImages completion:(void (^)(LookinAppInfo * _Nullable info, NSError * _Nullable error))completion;

- (void)fetchHierarchyWithCompletion:(void (^)(LookinHierarchyInfo * _Nullable info, NSError * _Nullable error))completion;

/// 为 flatItems 里的每个 layer 拉取属性详情（LookinRequestTypeHierarchyDetails，不拉截图），
/// completion 的 details 为 NSArray<LookinDisplayItemDetail *>
- (void)fetchAttributesForItems:(NSArray<LookinDisplayItem *> *)flatItems
                     completion:(void (^)(NSArray * _Nullable details, NSError * _Nullable error))completion;

/// 为 items（通常是顶层 UIWindow）拉取全分辨率合成截图（groupScreenshot），
/// completion 的 details 为 NSArray<LookinDisplayItemDetail *>
- (void)fetchGroupScreenshotsForItems:(NSArray<LookinDisplayItem *> *)items
                           completion:(void (^)(NSArray * _Nullable details, NSError * _Nullable error))completion;

/// 导出 .lookin 文件用：为所有 item 拉取属性 + solo/group 截图
- (void)fetchExportDetailsForItems:(NSArray<LookinDisplayItem *> *)flatItems
                        completion:(void (^)(NSArray * _Nullable details, NSError * _Nullable error))completion;

/// LookinRequestTypeFetchObject：按 oid 取对象信息（class 链、ivar 来源等）
- (void)fetchObjectWithOid:(unsigned long)oid completion:(void (^)(LookinObject * _Nullable object, NSError * _Nullable error))completion;

/// LookinRequestTypeInvokeMethod：调用无参方法，completion 给出返回值描述和（若返回对象）LookinObject
- (void)invokeMethodWithOid:(unsigned long)oid selector:(NSString *)selectorName completion:(void (^)(NSString * _Nullable description, LookinObject * _Nullable returnedObject, NSError * _Nullable error))completion;

/// LookinRequestTypeAllAttrGroups：取某个 layer 的全部内置属性，completion 给出 NSArray<LookinAttributesGroup *>
- (void)fetchAttrGroupsForLayerOid:(unsigned long)layerOid completion:(void (^)(NSArray * _Nullable groups, NSError * _Nullable error))completion;

/// LookinRequestTypeAllSelectorNames：取某个 class（含父类）的全部 selector 名
- (void)fetchSelectorNamesWithClass:(NSString *)className hasArg:(BOOL)hasArg completion:(void (^)(NSArray<NSString *> * _Nullable names, NSError * _Nullable error))completion;

/// LookinRequestTypeFetchImageViewImage：取 UIImageView 的 image 原始数据
- (void)fetchImageWithImageViewOid:(unsigned long)oid completion:(void (^)(NSData * _Nullable imageData, NSError * _Nullable error))completion;

/// LookinRequestTypeModifyRecognizerEnable：开关手势识别器，completion 给出修改后的 enabled 值
- (void)modifyRecognizer:(unsigned long)recognizerOid enabled:(BOOL)enabled completion:(void (^)(NSNumber * _Nullable newEnabled, NSError * _Nullable error))completion;

/// LookinRequestTypeInbuiltAttrModification：修改内置属性，completion 给出包含最新属性值的 detail
- (void)submitInbuiltModification:(id)modification completion:(void (^)(id _Nullable detail, NSError * _Nullable error))completion;

/// LookinRequestTypeCustomAttrModification：修改用户自定义属性
- (void)submitCustomModification:(id)modification completion:(void (^)(NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
