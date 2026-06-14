//
//  LKCMockServerMain.m
//  LookinCLI Tests
//
//  一个跑在 macOS 上的假 LookinServer：用同一套共享协议代码监听模拟器端口 47164，
//  应答 ping / app / hierarchy / details 请求，用于端到端验证 lookin-cli。
//

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import "LookinDefines.h"
#import "Lookin_PTChannel.h"
#import "LookinConnectionAttachment.h"
#import "LookinConnectionResponseAttachment.h"
#import "LookinAppInfo.h"
#import "LookinHierarchyInfo.h"
#import "LookinDisplayItem.h"
#import "LookinObject.h"
#import "LookinIvarTrace.h"
#import "LookinStaticAsyncUpdateTask.h"
#import "LookinDisplayItemDetail.h"
#import "LookinAttribute.h"
#import "LookinAttributesGroup.h"
#import "LookinAttributesSection.h"
#import "LookinAttrIdentifiers.h"
#import "LookinAttributeModification.h"
#import "LookinCustomAttrModification.h"
#import "LookinEventHandler.h"
#import "LookinTuple.h"

static LookinObject *MakeObject(unsigned long oid, NSArray<NSString *> *classChain) {
    LookinObject *object = [LookinObject new];
    object.oid = oid;
    object.classChainList = classChain;
    object.memoryAddress = [NSString stringWithFormat:@"0x%lx", oid];
    return object;
}

static LookinAppInfo *MakeAppInfo(BOOL withScreenshot) {
    LookinAppInfo *info = [LookinAppInfo new];
    info.appInfoIdentifier = 42;
    info.serverVersion = LOOKIN_SERVER_VERSION;
    info.serverReadableVersion = LOOKIN_SERVER_READABLE_VERSION;
    info.appName = @"MockApp";
    info.appBundleIdentifier = @"com.lookin.mockapp";
    info.deviceDescription = @"Mock Simulator";
    info.osDescription = @"17.0";
    info.osMainVersion = 17;
    info.deviceType = LookinAppInfoDeviceSimulator;
    info.screenWidth = 390;
    info.screenHeight = 844;
    info.screenScale = 3;
    if (withScreenshot) {
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(390, 844)];
        [image lockFocus];
        [[NSColor systemBlueColor] setFill];
        NSRectFill(NSMakeRect(0, 0, 390, 844));
        [image unlockFocus];
        info.screenshot = image;
    }
    return info;
}

static LookinHierarchyInfo *MakeHierarchy(void) {
    LookinDisplayItem *label = [LookinDisplayItem new];
    label.frame = CGRectMake(20, 100, 200, 40);
    label.bounds = CGRectMake(0, 0, 200, 40);
    label.alpha = 1;
    label.viewObject = MakeObject(3002, @[@"UILabel", @"UIView", @"UIResponder", @"NSObject"]);
    label.layerObject = MakeObject(3001, @[@"CALayer", @"NSObject"]);
    LookinIvarTrace *trace = [LookinIvarTrace new];
    trace.hostClassName = @"MockViewController";
    trace.ivarName = @"_titleLabel";
    label.viewObject.ivarTraces = @[trace];

    LookinEventHandler *tapHandler = [LookinEventHandler new];
    tapHandler.handlerType = LookinEventHandlerTypeGesture;
    tapHandler.eventName = @"UITapGestureRecognizer";
    tapHandler.recognizerOid = 7001;
    tapHandler.gestureRecognizerIsEnabled = YES;
    tapHandler.targetActions = @[[LookinStringTwoTuple tupleWithFirst:@"<MockViewController>" second:@"handleTap:"]];
    label.eventHandlers = @[tapHandler];

    LookinDisplayItem *hiddenView = [LookinDisplayItem new];
    hiddenView.frame = CGRectMake(0, 0, 50, 50);
    hiddenView.bounds = CGRectMake(0, 0, 50, 50);
    hiddenView.alpha = 1;
    hiddenView.isHidden = YES;
    hiddenView.viewObject = MakeObject(4002, @[@"UIImageView", @"UIView", @"UIResponder", @"NSObject"]);
    hiddenView.layerObject = MakeObject(4001, @[@"CALayer", @"NSObject"]);

    // 模拟 scrollView 的 bounds 偏移（contentOffset），验证窗口坐标换算
    LookinDisplayItem *scrollView = [LookinDisplayItem new];
    scrollView.frame = CGRectMake(0, 200, 390, 600);
    scrollView.bounds = CGRectMake(0, 50, 390, 600);
    scrollView.alpha = 1;
    scrollView.viewObject = MakeObject(5002, @[@"UIScrollView", @"UIView", @"UIResponder", @"NSObject"]);
    scrollView.layerObject = MakeObject(5001, @[@"CALayer", @"NSObject"]);

    LookinDisplayItem *cell = [LookinDisplayItem new];
    cell.frame = CGRectMake(0, 100, 390, 44);
    cell.bounds = CGRectMake(0, 0, 390, 44);
    cell.alpha = 1;
    cell.viewObject = MakeObject(6002, @[@"MockModule.SwiftCellView", @"UIView", @"UIResponder", @"NSObject"]);
    cell.layerObject = MakeObject(6001, @[@"CALayer", @"NSObject"]);
    scrollView.subitems = @[cell];

    LookinDisplayItem *rootView = [LookinDisplayItem new];
    rootView.frame = CGRectMake(0, 0, 390, 844);
    rootView.bounds = CGRectMake(0, 0, 390, 844);
    rootView.alpha = 1;
    rootView.viewObject = MakeObject(2002, @[@"UIView", @"UIResponder", @"NSObject"]);
    rootView.layerObject = MakeObject(2001, @[@"CALayer", @"NSObject"]);
    rootView.hostViewControllerObject = MakeObject(2003, @[@"MockViewController", @"UIViewController", @"NSObject"]);
    rootView.subitems = @[label, hiddenView, scrollView];

    LookinDisplayItem *window = [LookinDisplayItem new];
    window.frame = CGRectMake(0, 0, 390, 844);
    window.bounds = CGRectMake(0, 0, 390, 844);
    window.alpha = 1;
    window.representedAsKeyWindow = YES;
    window.viewObject = MakeObject(1002, @[@"UIWindow", @"UIView", @"UIResponder", @"NSObject"]);
    window.layerObject = MakeObject(1001, @[@"CALayer", @"NSObject"]);
    window.subitems = @[rootView];

    LookinHierarchyInfo *info = [LookinHierarchyInfo new];
    info.serverVersion = LOOKIN_SERVER_VERSION;
    info.appInfo = MakeAppInfo(NO);
    info.displayItems = @[window];
    return info;
}

static NSArray<LookinAttributesGroup *> *MakeLabelAttributes(void) {
    LookinAttribute *textAttr = [LookinAttribute new];
    textAttr.identifier = LookinAttr_UILabel_Text_Text;
    textAttr.attrType = LookinAttrTypeNSString;
    textAttr.value = @"Hello Lookin";

    LookinAttribute *fontSizeAttr = [LookinAttribute new];
    fontSizeAttr.identifier = LookinAttr_UILabel_Font_Size;
    fontSizeAttr.attrType = LookinAttrTypeFloat;
    fontSizeAttr.value = @17;

    LookinAttribute *textColorAttr = [LookinAttribute new];
    textColorAttr.identifier = LookinAttr_UILabel_TextColor_Color;
    textColorAttr.attrType = LookinAttrTypeUIColor;
    textColorAttr.value = @[@0, @0, @0, @1]; // black

    LookinAttribute *bgAttr = [LookinAttribute new];
    bgAttr.identifier = LookinAttr_ViewLayer_BgColor_BgColor;
    bgAttr.attrType = LookinAttrTypeUIColor;
    bgAttr.value = @[@1, @1, @0, @1]; // yellow #FFFF00

    LookinAttributesSection *section = [LookinAttributesSection new];
    section.identifier = LookinAttrSec_UILabel_Text;
    section.attributes = @[textAttr, fontSizeAttr, textColorAttr, bgAttr];

    LookinAttributesGroup *group = [LookinAttributesGroup new];
    group.identifier = LookinAttrGroup_UILabel;
    group.attrSections = @[section];
    return @[group];
}

@interface MockServer : NSObject <Lookin_PTChannelDelegate>
@property(nonatomic, strong) Lookin_PTChannel *listenChannel;
@property(nonatomic, strong) NSMutableArray<Lookin_PTChannel *> *peerChannels;
@end

@implementation MockServer

- (void)startOnPort:(int)port {
    self.peerChannels = [NSMutableArray array];
    self.listenChannel = [Lookin_PTChannel channelWithDelegate:self];
    [self.listenChannel listenOnPort:(in_port_t)port IPv4Address:INADDR_LOOPBACK callback:^(NSError *error) {
        if (error) {
            fprintf(stderr, "mock: listen failed: %s\n", error.localizedDescription.UTF8String);
            exit(1);
        }
        fprintf(stdout, "READY\n");
        fflush(stdout);
    }];
}

- (void)ioFrameChannel:(Lookin_PTChannel *)channel didAcceptConnection:(Lookin_PTChannel *)otherChannel fromAddress:(Lookin_PTAddress *)address {
    otherChannel.delegate = self;
    [self.peerChannels addObject:otherChannel];
}

- (BOOL)ioFrameChannel:(Lookin_PTChannel *)channel shouldAcceptFrameOfType:(uint32_t)type tag:(uint32_t)tag payloadSize:(uint32_t)payloadSize {
    return YES;
}

- (void)respond:(LookinConnectionResponseAttachment *)attachment type:(uint32_t)type tag:(uint32_t)tag channel:(Lookin_PTChannel *)channel {
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:attachment requiringSecureCoding:YES error:NULL];
    dispatch_data_t payload = dispatch_data_create(data.bytes, data.length, dispatch_get_main_queue(), DISPATCH_DATA_DESTRUCTOR_DEFAULT);
    [channel sendFrameOfType:type tag:tag withPayload:payload callback:nil];
}

- (void)ioFrameChannel:(Lookin_PTChannel *)channel didReceiveFrameOfType:(uint32_t)type tag:(uint32_t)tag payload:(Lookin_PTData *)payload {
    id object = nil;
    if (payload) {
        NSData *data = [NSData dataWithBytes:payload.data length:payload.length];
        LookinConnectionAttachment *attachment = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSObject class] fromData:data error:NULL];
        if ([attachment isKindOfClass:[LookinConnectionAttachment class]]) {
            object = attachment.data;
        }
    }

    if (type == LookinRequestTypePing) {
        [self respond:[LookinConnectionResponseAttachment new] type:type tag:tag channel:channel];

    } else if (type == LookinRequestTypeApp) {
        BOOL needImages = [object isKindOfClass:[NSDictionary class]] && [object[@"needImages"] boolValue];
        LookinConnectionResponseAttachment *attachment = [LookinConnectionResponseAttachment new];
        attachment.data = MakeAppInfo(needImages);
        [self respond:attachment type:type tag:tag channel:channel];

    } else if (type == LookinRequestTypeHierarchy) {
        LookinConnectionResponseAttachment *attachment = [LookinConnectionResponseAttachment new];
        attachment.data = MakeHierarchy();
        [self respond:attachment type:type tag:tag channel:channel];

    } else if (type == LookinRequestTypeHierarchyDetails) {
        NSArray<LookinStaticAsyncUpdateTasksPackage *> *packages = object;
        NSUInteger totalTasks = 0;
        for (LookinStaticAsyncUpdateTasksPackage *package in packages) {
            totalTasks += package.tasks.count;
        }
        // 与真实 server 一致：分多帧返回，验证 CLI 的多帧聚合逻辑
        for (LookinStaticAsyncUpdateTasksPackage *package in packages) {
            for (LookinStaticAsyncUpdateTask *task in package.tasks) {
                LookinDisplayItemDetail *detail = [LookinDisplayItemDetail new];
                detail.displayItemOid = task.oid;
                if (task.oid == 3001) {
                    detail.attributesGroupList = MakeLabelAttributes();
                }
                if (task.taskType == LookinStaticAsyncUpdateTaskTypeGroupScreenshot && task.oid == 1001) {
                    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(390, 844)];
                    [image lockFocus];
                    [[NSColor systemGreenColor] setFill];
                    NSRectFill(NSMakeRect(0, 0, 390, 844));
                    [image unlockFocus];
                    detail.groupScreenshot = image;
                }
                LookinConnectionResponseAttachment *attachment = [LookinConnectionResponseAttachment new];
                attachment.data = @[detail];
                attachment.dataTotalCount = totalTasks;
                attachment.currentDataCount = 1;
                [self respond:attachment type:type tag:tag channel:channel];
            }
        }

    } else if (type == LookinRequestTypeFetchObject) {
        unsigned long oid = [(NSNumber *)object unsignedLongValue];
        LookinConnectionResponseAttachment *attachment = [LookinConnectionResponseAttachment new];
        if (oid == 3002) {
            LookinObject *labelObject = MakeObject(3002, @[@"UILabel", @"UIView", @"UIResponder", @"NSObject"]);
            LookinIvarTrace *trace = [LookinIvarTrace new];
            trace.hostClassName = @"MockViewController";
            trace.ivarName = @"_titleLabel";
            labelObject.ivarTraces = @[trace];
            attachment.data = labelObject;
        } else {
            attachment.data = MakeObject(oid, @[@"UIView", @"UIResponder", @"NSObject"]);
        }
        [self respond:attachment type:type tag:tag channel:channel];

    } else if (type == LookinRequestTypeInvokeMethod) {
        NSDictionary *params = object;
        NSString *selectorName = params[@"text"];
        LookinConnectionResponseAttachment *attachment = [LookinConnectionResponseAttachment new];
        if ([selectorName isEqualToString:@"description"]) {
            attachment.data = @{@"description": [NSString stringWithFormat:@"<MockObject oid=%@>", params[@"oid"]]};
        } else if ([selectorName isEqualToString:@"text"]) {
            attachment.data = @{@"description": @"Hello Lookin"};
        } else if ([selectorName isEqualToString:@"removeFromSuperview"]) {
            attachment.data = @{@"description": LookinStringFlag_VoidReturn};
        } else {
            attachment.error = [NSError errorWithDomain:LookinErrorDomain code:LookinErrCode_Default userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"mock has no method \"%@\"", selectorName]}];
        }
        [self respond:attachment type:type tag:tag channel:channel];

    } else if (type == LookinRequestTypeAllAttrGroups) {
        LookinConnectionResponseAttachment *attachment = [LookinConnectionResponseAttachment new];
        attachment.data = MakeLabelAttributes();
        [self respond:attachment type:type tag:tag channel:channel];

    } else if (type == LookinRequestTypeAllSelectorNames) {
        NSDictionary *params = object;
        LookinConnectionResponseAttachment *attachment = [LookinConnectionResponseAttachment new];
        attachment.data = @[@"init", @"text", @"setText:", [NSString stringWithFormat:@"classWas%@", params[@"className"]]];
        [self respond:attachment type:type tag:tag channel:channel];

    } else if (type == LookinRequestTypeInbuiltAttrModification) {
        LookinAttributeModification *modification = object;
        LookinConnectionResponseAttachment *attachment = [LookinConnectionResponseAttachment new];
        if (![modification isKindOfClass:[LookinAttributeModification class]]) {
            attachment.error = LookinErr_Inner;
        } else {
            // 回显：把新值写进 label 的属性组，模拟真实 server 返回修改后的属性
            LookinDisplayItemDetail *detail = [LookinDisplayItemDetail new];
            detail.displayItemOid = modification.targetOid;
            if (modification.attrType == LookinAttrTypeNSString) {
                NSArray<LookinAttributesGroup *> *groups = MakeLabelAttributes();
                groups.firstObject.attrSections.firstObject.attributes.firstObject.value = modification.value;
                detail.attributesGroupList = groups;
            }
            attachment.data = detail;
        }
        [self respond:attachment type:type tag:tag channel:channel];

    } else if (type == LookinRequestTypeCustomAttrModification) {
        [self respond:[LookinConnectionResponseAttachment new] type:type tag:tag channel:channel];

    } else if (type == LookinRequestTypeFetchImageViewImage) {
        NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(10, 10)];
        [image lockFocus];
        [[NSColor systemRedColor] setFill];
        NSRectFill(NSMakeRect(0, 0, 10, 10));
        [image unlockFocus];
        NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
        LookinConnectionResponseAttachment *attachment = [LookinConnectionResponseAttachment new];
        attachment.data = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        [self respond:attachment type:type tag:tag channel:channel];

    } else if (type == LookinRequestTypeModifyRecognizerEnable) {
        NSDictionary *params = object;
        LookinConnectionResponseAttachment *attachment = [LookinConnectionResponseAttachment new];
        attachment.data = params[@"enable"];
        [self respond:attachment type:type tag:tag channel:channel];

    } else {
        LookinConnectionResponseAttachment *attachment = [LookinConnectionResponseAttachment new];
        attachment.error = [NSError errorWithDomain:LookinErrorDomain code:LookinErrCode_Default userInfo:@{NSLocalizedDescriptionKey: @"mock: unsupported request"}];
        [self respond:attachment type:type tag:tag channel:channel];
    }
}

- (void)ioFrameChannel:(Lookin_PTChannel *)channel didEndWithError:(NSError *)error {
    [self.peerChannels removeObject:channel];
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        int port = (argc > 1) ? atoi(argv[1]) : LookinSimulatorIPv4PortNumberStart;
        MockServer *server = [MockServer new];
        [server startOnPort:port];
        CFRunLoopRun();
    }
    return 0;
}
