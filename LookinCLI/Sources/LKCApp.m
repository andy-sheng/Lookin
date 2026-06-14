//
//  LKCApp.m
//  LookinCLI
//
//  https://lookin.work
//

#import "LKCApp.h"
#import "LKCDefines.h"
#import "LookinDefines.h"
#import "LookinConnectionAttachment.h"
#import "LookinConnectionResponseAttachment.h"
#import "LookinAppInfo.h"
#import "LookinHierarchyInfo.h"
#import "LookinDisplayItem.h"
#import "LookinObject.h"
#import "LookinStaticAsyncUpdateTask.h"
#import "LookinDisplayItemDetail.h"

typedef void (^LKCAttachmentsCompletion)(NSArray<LookinConnectionResponseAttachment *> * _Nullable attachments, NSError * _Nullable error);

@interface LKCPendingRequest : NSObject

@property(nonatomic, assign) uint32_t type;
@property(nonatomic, assign) uint32_t tag;
@property(nonatomic, assign) NSTimeInterval timeoutInterval;
@property(nonatomic, assign) NSUInteger receivedDataCount;
@property(nonatomic, strong) NSMutableArray<LookinConnectionResponseAttachment *> *attachments;
@property(nonatomic, copy) LKCAttachmentsCompletion completion;
/// 每收到一帧就递增，用来作废上一次安排的超时检查
@property(nonatomic, assign) NSInteger timeoutGeneration;

@end

@implementation LKCPendingRequest
@end

@interface LKCApp ()

@property(nonatomic, strong) NSMutableArray<LKCPendingRequest *> *pendingRequests;

@end

@implementation LKCApp

- (instancetype)initWithChannel:(Lookin_PTChannel *)channel transport:(NSString *)transport {
    if (self = [super init]) {
        _channel = channel;
        _transport = [transport copy];
        _pendingRequests = [NSMutableArray array];
        _serverVersion = -1;
        channel.delegate = self;
    }
    return self;
}

#pragma mark - Public

- (void)requestWithType:(uint32_t)type data:(NSObject *)data timeout:(NSTimeInterval)timeout completion:(LKCRequestCompletion)completion {
    __weak typeof(self) weakSelf = self;
    [self _rawRequestWithType:LookinRequestTypePing data:nil timeout:2 completion:^(NSArray<LookinConnectionResponseAttachment *> *attachments, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return;
        }
        if (error) {
            completion(nil, error);
            return;
        }
        self->_serverVersion = attachments.firstObject.lookinServerVersion;
        NSError *versionError = [self _validateServerVersion:self->_serverVersion];
        if (versionError) {
            completion(nil, versionError);
            return;
        }
        [self _rawRequestWithType:type data:data timeout:timeout completion:^(NSArray<LookinConnectionResponseAttachment *> *attachments, NSError *error) {
            if (error) {
                completion(nil, error);
                return;
            }
            NSMutableArray *datas = [NSMutableArray array];
            for (LookinConnectionResponseAttachment *attachment in attachments) {
                if (attachment.data) {
                    [datas addObject:attachment.data];
                }
            }
            completion(datas, nil);
        }];
    }];
}

- (void)fetchAppInfoNeedImages:(BOOL)needImages completion:(void (^)(LookinAppInfo *, NSError *))completion {
    NSDictionary *params = @{@"needImages": @(needImages), @"local": @[]};
    __weak typeof(self) weakSelf = self;
    [self requestWithType:LookinRequestTypeApp data:params timeout:5 completion:^(NSArray *responseDatas, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (error) {
            completion(nil, error);
            return;
        }
        LookinAppInfo *info = responseDatas.firstObject;
        if (![info isKindOfClass:[LookinAppInfo class]]) {
            completion(nil, LookinErr_Inner);
            return;
        }
        self.appInfo = info;
        completion(info, nil);
    }];
}

- (void)fetchHierarchyWithCompletion:(void (^)(LookinHierarchyInfo *, NSError *))completion {
    NSDictionary *params = @{@"clientVersion": LKCClientReadableVersion};
    [self requestWithType:LookinRequestTypeHierarchy data:params timeout:15 completion:^(NSArray *responseDatas, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        LookinHierarchyInfo *info = responseDatas.firstObject;
        if (![info isKindOfClass:[LookinHierarchyInfo class]]) {
            completion(nil, LookinErr_Inner);
            return;
        }
        completion(info, nil);
    }];
}

- (void)fetchAttributesForItems:(NSArray<LookinDisplayItem *> *)flatItems completion:(void (^)(NSArray *, NSError *))completion {
    [self _fetchDetailsForItems:flatItems taskType:LookinStaticAsyncUpdateTaskTypeNoScreenshot attrRequest:LookinDetailUpdateTaskAttrRequest_Need completion:completion];
}

- (void)fetchGroupScreenshotsForItems:(NSArray<LookinDisplayItem *> *)items completion:(void (^)(NSArray *, NSError *))completion {
    [self _fetchDetailsForItems:items taskType:LookinStaticAsyncUpdateTaskTypeGroupScreenshot attrRequest:LookinDetailUpdateTaskAttrRequest_NotNeed completion:completion];
}

- (void)fetchExportDetailsForItems:(NSArray<LookinDisplayItem *> *)flatItems completion:(void (^)(NSArray *, NSError *))completion {
    // 与 GUI 导出前的 makeMaximumTasks 一致：每个 item 拉 groupScreenshot，
    // 有 subitems 的再拉 soloScreenshot；属性由 server 按 layer 去重（Automatic）
    NSMutableArray<LookinStaticAsyncUpdateTask *> *tasks = [NSMutableArray array];
    for (LookinDisplayItem *item in flatItems) {
        if (item.layerObject.oid == 0) {
            continue;
        }
        LookinStaticAsyncUpdateTask *groupTask = [LookinStaticAsyncUpdateTask new];
        groupTask.oid = item.layerObject.oid;
        groupTask.taskType = LookinStaticAsyncUpdateTaskTypeGroupScreenshot;
        groupTask.attrRequest = LookinDetailUpdateTaskAttrRequest_Automatic;
        groupTask.clientReadableVersion = LKCClientReadableVersion;
        [tasks addObject:groupTask];
        if (item.subitems.count) {
            LookinStaticAsyncUpdateTask *soloTask = [LookinStaticAsyncUpdateTask new];
            soloTask.oid = item.layerObject.oid;
            soloTask.taskType = LookinStaticAsyncUpdateTaskTypeSoloScreenshot;
            soloTask.attrRequest = LookinDetailUpdateTaskAttrRequest_NotNeed;
            soloTask.clientReadableVersion = LKCClientReadableVersion;
            [tasks addObject:soloTask];
        }
    }
    [self _requestDetailsWithTasks:tasks completion:completion];
}

#pragma mark - Single Object Requests

- (void)fetchObjectWithOid:(unsigned long)oid completion:(void (^)(LookinObject *, NSError *))completion {
    [self requestWithType:LookinRequestTypeFetchObject data:@(oid) timeout:5 completion:^(NSArray *responseDatas, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        LookinObject *object = responseDatas.firstObject;
        if (![object isKindOfClass:[LookinObject class]]) {
            completion(nil, LookinErr_ObjNotFound);
            return;
        }
        completion(object, nil);
    }];
}

- (void)invokeMethodWithOid:(unsigned long)oid selector:(NSString *)selectorName completion:(void (^)(NSString *, LookinObject *, NSError *))completion {
    NSDictionary *params = @{@"oid": @(oid), @"text": selectorName ?: @""};
    [self requestWithType:LookinRequestTypeInvokeMethod data:params timeout:10 completion:^(NSArray *responseDatas, NSError *error) {
        if (error) {
            completion(nil, nil, error);
            return;
        }
        NSDictionary *result = responseDatas.firstObject;
        if (![result isKindOfClass:[NSDictionary class]]) {
            completion(nil, nil, LookinErr_Inner);
            return;
        }
        completion(result[@"description"], result[@"object"], nil);
    }];
}

- (void)fetchAttrGroupsForLayerOid:(unsigned long)layerOid completion:(void (^)(NSArray *, NSError *))completion {
    [self requestWithType:LookinRequestTypeAllAttrGroups data:@(layerOid) timeout:10 completion:^(NSArray *responseDatas, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        NSArray *groups = responseDatas.firstObject;
        completion([groups isKindOfClass:[NSArray class]] ? groups : @[], nil);
    }];
}

- (void)fetchSelectorNamesWithClass:(NSString *)className hasArg:(BOOL)hasArg completion:(void (^)(NSArray<NSString *> *, NSError *))completion {
    NSDictionary *params = @{@"className": className ?: @"", @"hasArg": @(hasArg)};
    [self requestWithType:LookinRequestTypeAllSelectorNames data:params timeout:10 completion:^(NSArray *responseDatas, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        NSArray *names = responseDatas.firstObject;
        completion([names isKindOfClass:[NSArray class]] ? names : @[], nil);
    }];
}

- (void)fetchImageWithImageViewOid:(unsigned long)oid completion:(void (^)(NSData *, NSError *))completion {
    [self requestWithType:LookinRequestTypeFetchImageViewImage data:@(oid) timeout:15 completion:^(NSArray *responseDatas, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        NSData *data = responseDatas.firstObject;
        if (![data isKindOfClass:[NSData class]] || !data.length) {
            completion(nil, LookinErrorMake(@"The image view has no image data.", @""));
            return;
        }
        completion(data, nil);
    }];
}

- (void)modifyRecognizer:(unsigned long)recognizerOid enabled:(BOOL)enabled completion:(void (^)(NSNumber *, NSError *))completion {
    NSDictionary *params = @{@"oid": @(recognizerOid), @"enable": @(enabled)};
    [self requestWithType:LookinRequestTypeModifyRecognizerEnable data:params timeout:5 completion:^(NSArray *responseDatas, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        NSNumber *newEnabled = responseDatas.firstObject;
        completion([newEnabled isKindOfClass:[NSNumber class]] ? newEnabled : nil, nil);
    }];
}

- (void)submitInbuiltModification:(id)modification completion:(void (^)(id, NSError *))completion {
    [self requestWithType:LookinRequestTypeInbuiltAttrModification data:modification timeout:10 completion:^(NSArray *responseDatas, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        completion(responseDatas.firstObject, nil);
    }];
}

- (void)submitCustomModification:(id)modification completion:(void (^)(NSError *))completion {
    [self requestWithType:LookinRequestTypeCustomAttrModification data:modification timeout:10 completion:^(NSArray *responseDatas, NSError *error) {
        completion(error);
    }];
}

#pragma mark - Details Core

- (void)_fetchDetailsForItems:(NSArray<LookinDisplayItem *> *)flatItems taskType:(LookinStaticAsyncUpdateTaskType)taskType attrRequest:(LookinDetailUpdateTaskAttrRequest)attrRequest completion:(void (^)(NSArray *, NSError *))completion {
    NSMutableArray<LookinStaticAsyncUpdateTask *> *tasks = [NSMutableArray array];
    for (LookinDisplayItem *item in flatItems) {
        if (item.layerObject.oid == 0) {
            continue;
        }
        LookinStaticAsyncUpdateTask *task = [LookinStaticAsyncUpdateTask new];
        task.oid = item.layerObject.oid;
        task.taskType = taskType;
        task.attrRequest = attrRequest;
        task.clientReadableVersion = LKCClientReadableVersion;
        [tasks addObject:task];
    }
    [self _requestDetailsWithTasks:tasks completion:completion];
}

- (void)_requestDetailsWithTasks:(NSArray<LookinStaticAsyncUpdateTask *> *)tasks completion:(void (^)(NSArray *, NSError *))completion {
    if (!tasks.count) {
        completion(@[], nil);
        return;
    }

    // 与 GUI 客户端一致，每个 package 最多 100 个 task
    NSUInteger maxTasksPerPackage = 100;
    NSMutableArray<LookinStaticAsyncUpdateTasksPackage *> *packages = [NSMutableArray array];
    for (NSUInteger i = 0; i < tasks.count; i += maxTasksPerPackage) {
        NSRange range = NSMakeRange(i, MIN(maxTasksPerPackage, tasks.count - i));
        LookinStaticAsyncUpdateTasksPackage *package = [LookinStaticAsyncUpdateTasksPackage new];
        package.tasks = [tasks subarrayWithRange:range];
        [packages addObject:package];
    }

    [self requestWithType:LookinRequestTypeHierarchyDetails data:packages timeout:20 completion:^(NSArray *responseDatas, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        // 每帧的 data 是 NSArray<LookinDisplayItemDetail *>，拍平后返回
        NSMutableArray *details = [NSMutableArray array];
        for (id frameData in responseDatas) {
            if ([frameData isKindOfClass:[NSArray class]]) {
                [details addObjectsFromArray:frameData];
            }
        }
        completion(details, nil);
    }];
}

#pragma mark - Request Core

- (void)_rawRequestWithType:(uint32_t)type data:(NSObject *)data timeout:(NSTimeInterval)timeout completion:(LKCAttachmentsCompletion)completion {
    if (!self.channel.isConnected) {
        completion(nil, LookinErr_NoConnect);
        return;
    }

    static uint32_t nextTag = 0;
    if (nextTag == 0) {
        nextTag = (uint32_t)[[NSDate date] timeIntervalSince1970];
    }

    LKCPendingRequest *request = [LKCPendingRequest new];
    request.type = type;
    request.tag = ++nextTag;
    request.timeoutInterval = timeout;
    request.attachments = [NSMutableArray array];
    request.completion = completion;

    LookinConnectionAttachment *attachment = [LookinConnectionAttachment new];
    attachment.data = data;
    NSError *archiveError = nil;
    NSData *archivedData = [NSKeyedArchiver archivedDataWithRootObject:attachment requiringSecureCoding:YES error:&archiveError];
    if (archiveError) {
        completion(nil, archiveError);
        return;
    }
    dispatch_data_t payload = dispatch_data_create(archivedData.bytes, archivedData.length, dispatch_get_main_queue(), DISPATCH_DATA_DESTRUCTOR_DEFAULT);

    __weak typeof(self) weakSelf = self;
    [self.channel sendFrameOfType:type tag:request.tag withPayload:payload callback:^(NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return;
        }
        if (error) {
            NSError *ptError = [NSError errorWithDomain:LookinErrorDomain code:LookinErrCode_PeerTalk userInfo:@{NSLocalizedDescriptionKey: error.localizedDescription ?: @"PeerTalk error"}];
            completion(nil, ptError);
            return;
        }
        [self.pendingRequests addObject:request];
        [self _scheduleTimeoutForRequest:request];
    }];
}

- (void)_scheduleTimeoutForRequest:(LKCPendingRequest *)request {
    request.timeoutGeneration += 1;
    NSInteger generation = request.timeoutGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(request.timeoutInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return;
        }
        if (![self.pendingRequests containsObject:request] || request.timeoutGeneration != generation) {
            return;
        }
        [self.pendingRequests removeObject:request];
        NSError *error = [NSError errorWithDomain:LookinErrorDomain code:LookinErrCode_Timeout userInfo:@{NSLocalizedDescriptionKey: @"Request timeout. Perhaps the iOS app is paused by a breakpoint, blocked on the main thread, or in the background."}];
        request.completion(nil, error);
    });
}

- (LKCPendingRequest *)_pendingRequestWithType:(uint32_t)type tag:(uint32_t)tag {
    for (LKCPendingRequest *request in self.pendingRequests) {
        if (request.type == type && request.tag == tag) {
            return request;
        }
    }
    return nil;
}

- (NSError *)_validateServerVersion:(int)serverVersion {
    if (serverVersion == -1 || serverVersion == 100 || serverVersion < LOOKIN_SUPPORTED_SERVER_MIN) {
        return [NSError errorWithDomain:LookinErrorDomain code:LookinErrCode_ServerVersionTooLow userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"LookinServer version in the iOS app is too low (protocol %d, expected %d ~ %d). Please update the LookinServer framework.", serverVersion, LOOKIN_SUPPORTED_SERVER_MIN, LOOKIN_SUPPORTED_SERVER_MAX]}];
    }
    if (serverVersion > LOOKIN_SUPPORTED_SERVER_MAX) {
        return [NSError errorWithDomain:LookinErrorDomain code:LookinErrCode_ServerVersionTooHigh userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"LookinServer version in the iOS app is too high (protocol %d, expected %d ~ %d). Please update this CLI / Lookin client.", serverVersion, LOOKIN_SUPPORTED_SERVER_MIN, LOOKIN_SUPPORTED_SERVER_MAX]}];
    }
    return nil;
}

#pragma mark - <Lookin_PTChannelDelegate>

- (BOOL)ioFrameChannel:(Lookin_PTChannel *)channel shouldAcceptFrameOfType:(uint32_t)type tag:(uint32_t)tag payloadSize:(uint32_t)payloadSize {
    return [self _pendingRequestWithType:type tag:tag] != nil;
}

- (void)ioFrameChannel:(Lookin_PTChannel *)channel didReceiveFrameOfType:(uint32_t)type tag:(uint32_t)tag payload:(Lookin_PTData *)payload {
    LKCPendingRequest *request = [self _pendingRequestWithType:type tag:tag];
    if (!request) {
        return;
    }

    NSData *data = payload ? [NSData dataWithBytes:payload.data length:payload.length] : nil;
    NSError *unarchiveError = nil;
    LookinConnectionResponseAttachment *attachment = data ? [NSKeyedUnarchiver unarchivedObjectOfClass:[NSObject class] fromData:data error:&unarchiveError] : nil;
    if (![attachment isKindOfClass:[LookinConnectionResponseAttachment class]]) {
        [self.pendingRequests removeObject:request];
        request.completion(nil, unarchiveError ?: LookinErr_Inner);
        return;
    }

    if (attachment.appIsInBackground) {
        [self.pendingRequests removeObject:request];
        NSError *error = [NSError errorWithDomain:LookinErrorDomain code:LookinErrCode_PingFailForBackgroundState userInfo:@{NSLocalizedDescriptionKey: @"The iOS app is in the background. Bring it to the foreground and retry."}];
        request.completion(nil, error);
        return;
    }
    if (attachment.error) {
        [self.pendingRequests removeObject:request];
        request.completion(nil, attachment.error);
        return;
    }

    [request.attachments addObject:attachment];

    BOOL finished = YES;
    if (attachment.dataTotalCount > 0) {
        request.receivedDataCount += attachment.currentDataCount;
        finished = (request.receivedDataCount >= attachment.dataTotalCount);
    }
    if (finished) {
        [self.pendingRequests removeObject:request];
        request.completion(request.attachments, nil);
    } else {
        // 多帧响应：每收到一帧就重置超时倒计时
        [self _scheduleTimeoutForRequest:request];
    }
}

- (void)ioFrameChannel:(Lookin_PTChannel *)channel didEndWithError:(NSError *)error {
    NSArray<LKCPendingRequest *> *requests = [self.pendingRequests copy];
    [self.pendingRequests removeAllObjects];
    for (LKCPendingRequest *request in requests) {
        request.completion(nil, LookinErr_NoConnect);
    }
    [channel close];
}

@end
