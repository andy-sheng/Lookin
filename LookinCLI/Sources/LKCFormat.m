//
//  LKCFormat.m
//  LookinCLI
//
//  https://lookin.work
//

#import "LKCFormat.h"
#import "LKCApp.h"
#import "LookinDefines.h"
#import "LookinAppInfo.h"
#import "LookinHierarchyInfo.h"
#import "LookinDisplayItem.h"
#import "LookinDisplayItemDetail.h"
#import "LookinObject.h"
#import "LookinIvarTrace.h"
#import "LookinAttribute.h"
#import "LookinAttributesGroup.h"
#import "LookinAttributesSection.h"
#import "LookinAttrIdentifiers.h"
#import "LookinDashboardBlueprint.h"
#import "LookinEventHandler.h"
#import "LookinTuple.h"
#import "LKEnumListRegistry.h"

#pragma mark - Helpers

/// Swift 类名形如 "MyModule.MyView"，展示时去掉 module 前缀（与 GUI 客户端 demangle 后的效果接近）
static NSString *LKCSimpleClassName(NSString *rawClassName) {
    if (!rawClassName.length) {
        return @"UnknownClass";
    }
    NSRange dotRange = [rawClassName rangeOfString:@"." options:NSBackwardsSearch];
    if (dotRange.location != NSNotFound && dotRange.location + 1 < rawClassName.length) {
        return [rawClassName substringFromIndex:dotRange.location + 1];
    }
    return rawClassName;
}

static double LKCRound(double value) {
    return round(value * 100) / 100;
}

static NSString *LKCRectString(CGRect rect) {
    return [NSString stringWithFormat:@"(%g, %g, %g, %g)", LKCRound(rect.origin.x), LKCRound(rect.origin.y), LKCRound(rect.size.width), LKCRound(rect.size.height)];
}

static NSArray<NSNumber *> *LKCRectJSON(CGRect rect) {
    return @[@(LKCRound(rect.origin.x)), @(LKCRound(rect.origin.y)), @(LKCRound(rect.size.width)), @(LKCRound(rect.size.height))];
}

/// 复刻 GUI 客户端 LookinDisplayItem+LookinClient 的 calculateFrameToRoot：
/// 子节点 frame 在父节点坐标系里，要减去父节点 bounds 的 origin（滚动偏移）
static CGRect LKCFrameToRoot(LookinDisplayItem *item, LookinDisplayItem *superItem, CGRect superFrameToRoot) {
    if (!superItem) {
        return item.frame;
    }
    CGRect frame = item.frame;
    CGFloat x = frame.origin.x - superItem.bounds.origin.x + superFrameToRoot.origin.x;
    CGFloat y = frame.origin.y - superItem.bounds.origin.y + superFrameToRoot.origin.y;
    return CGRectMake(x, y, frame.size.width, frame.size.height);
}

static NSString *LKCItemTitle(LookinDisplayItem *item) {
    if (item.customDisplayTitle.length) {
        return item.customDisplayTitle;
    }
    LookinObject *object = item.displayingObject;
    return LKCSimpleClassName(object.rawClassName);
}

/// 元素的来源描述，如 "MyVC.tableView"、"keyWindow"
static NSString *LKCItemTrace(LookinDisplayItem *item) {
    LookinObject *object = item.displayingObject;
    if (object.specialTrace.length) {
        return object.specialTrace;
    }
    LookinIvarTrace *ivarTrace = object.ivarTraces.firstObject;
    if (ivarTrace.ivarName.length) {
        NSString *host = ivarTrace.hostClassName.length ? LKCSimpleClassName(ivarTrace.hostClassName) : (ivarTrace.relation ?: @"");
        return host.length ? [NSString stringWithFormat:@"%@.%@", host, ivarTrace.ivarName] : ivarTrace.ivarName;
    }
    return nil;
}

#pragma mark - Attribute Values

static id LKCJSONSafeValue(id value);

static NSString *LKCColorStringFromRGBA(NSArray<NSNumber *> *rgba) {
    if (![rgba isKindOfClass:[NSArray class]] || rgba.count < 4) {
        return nil;
    }
    int r = (int)round(rgba[0].doubleValue * 255);
    int g = (int)round(rgba[1].doubleValue * 255);
    int b = (int)round(rgba[2].doubleValue * 255);
    double a = rgba[3].doubleValue;
    if (a >= 1) {
        return [NSString stringWithFormat:@"#%02X%02X%02X", r, g, b];
    }
    return [NSString stringWithFormat:@"#%02X%02X%02X(alpha=%.2f)", r, g, b, a];
}

/// 把 NSValue 包装的常见结构体转成 JSON 数组/字典。注意：value 可能是在 iOS 端归档的，
/// objCType 名字（如 UIEdgeInsets）和 macOS 本地的 @encode 不同，因此按名字 + 字节数匹配
static id LKCStructValueToJSON(NSValue *value) {
    const char *type = value.objCType;
    if (!type) {
        return nil;
    }
    NSString *typeString = [NSString stringWithUTF8String:type];
    NSUInteger size = 0;
    NSGetSizeAndAlignment(type, &size, NULL);

    #define LKC_STRUCT_CONTAINS(name) ([typeString containsString:@(name)])
    if (LKC_STRUCT_CONTAINS("CGRect") || LKC_STRUCT_CONTAINS("NSRect")) {
        CGRect rect; if (size != sizeof(rect)) return nil; [value getValue:&rect];
        return LKCRectJSON(rect);
    }
    if (LKC_STRUCT_CONTAINS("CGPoint") || LKC_STRUCT_CONTAINS("NSPoint")) {
        CGPoint point; if (size != sizeof(point)) return nil; [value getValue:&point];
        return @[@(LKCRound(point.x)), @(LKCRound(point.y))];
    }
    if (LKC_STRUCT_CONTAINS("CGSize") || LKC_STRUCT_CONTAINS("NSSize")) {
        CGSize sizeValue; if (size != sizeof(sizeValue)) return nil; [value getValue:&sizeValue];
        return @[@(LKCRound(sizeValue.width)), @(LKCRound(sizeValue.height))];
    }
    if (LKC_STRUCT_CONTAINS("CGVector") || LKC_STRUCT_CONTAINS("UIOffset")) {
        double pair[2]; if (size != sizeof(pair)) return nil; [value getValue:&pair];
        return @[@(LKCRound(pair[0])), @(LKCRound(pair[1]))];
    }
    if (LKC_STRUCT_CONTAINS("EdgeInsets")) {
        double insets[4]; if (size != sizeof(insets)) return nil; [value getValue:&insets];
        return @{@"top": @(LKCRound(insets[0])), @"left": @(LKCRound(insets[1])), @"bottom": @(LKCRound(insets[2])), @"right": @(LKCRound(insets[3]))};
    }
    if (LKC_STRUCT_CONTAINS("CGAffineTransform")) {
        double matrix[6]; if (size != sizeof(matrix)) return nil; [value getValue:&matrix];
        return @[@(matrix[0]), @(matrix[1]), @(matrix[2]), @(matrix[3]), @(matrix[4]), @(matrix[5])];
    }
    #undef LKC_STRUCT_CONTAINS
    return nil;
}

static id LKCJSONSafeValue(id value) {
    if (!value || value == [NSNull null]) {
        return nil;
    }
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]]) {
        return value;
    }
    if ([value isKindOfClass:[NSValue class]]) {
        id converted = LKCStructValueToJSON(value);
        return converted ?: [value description];
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *result = [NSMutableArray array];
        for (id element in (NSArray *)value) {
            id converted = LKCJSONSafeValue(element);
            [result addObject:converted ?: [NSNull null]];
        }
        return result;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *result = [NSMutableDictionary dictionary];
        [(NSDictionary *)value enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
            id converted = LKCJSONSafeValue(obj);
            if (converted) {
                result[[key description]] = converted;
            }
        }];
        return result;
    }
    return [value description];
}

static id LKCAttributeJSONValue(LookinAttribute *attr) {
    switch (attr.attrType) {
        case LookinAttrTypeBOOL:
            return @([(NSNumber *)attr.value boolValue]);
        case LookinAttrTypeUIColor: {
            NSString *colorString = LKCColorStringFromRGBA(attr.value);
            return colorString ?: LKCJSONSafeValue(attr.value);
        }
        default:
            return LKCJSONSafeValue(attr.value);
    }
}

static NSString *LKCAttributeName(LookinAttribute *attr) {
    if (attr.displayTitle.length) {
        return attr.displayTitle;
    }
    NSString *fullTitle = [LookinDashboardBlueprint fullTitleWithAttrID:attr.identifier];
    return fullTitle.length ? fullTitle : (attr.identifier ?: @"unknown");
}

/// 输出 {"UILabel": {"text": ..., "font": ...}, ...}
static NSDictionary *LKCAttributesJSON(LookinDisplayItem *item) {
    NSArray<LookinAttributesGroup *> *groups = [item queryAllAttrGroupList];
    if (!groups.count) {
        return nil;
    }
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (LookinAttributesGroup *group in groups) {
        NSString *groupTitle = group.isUserCustom ? (group.userCustomTitle ?: @"Custom") : [LookinDashboardBlueprint groupTitleWithGroupID:group.identifier];
        if (!groupTitle.length) {
            groupTitle = group.identifier ?: @"unknown";
        }
        NSMutableDictionary *groupDict = result[groupTitle] ?: [NSMutableDictionary dictionary];
        for (LookinAttributesSection *section in group.attrSections) {
            for (LookinAttribute *attr in section.attributes) {
                id value = LKCAttributeJSONValue(attr);
                if (value) {
                    groupDict[LKCAttributeName(attr)] = value;
                }
            }
        }
        if (groupDict.count) {
            result[groupTitle] = groupDict;
        }
    }
    return result.count ? result : nil;
}

/// 按 identifier 在 item 的属性里找具体的 LookinAttribute
static LookinAttribute *LKCItemAttr(LookinDisplayItem *item, LookinAttrIdentifier identifier) {
    for (LookinAttributesGroup *group in [item queryAllAttrGroupList]) {
        for (LookinAttributesSection *section in group.attrSections) {
            for (LookinAttribute *attr in section.attributes) {
                if (attr.identifier && [attr.identifier isEqualToString:identifier]) {
                    return attr;
                }
            }
        }
    }
    return nil;
}

/// 提取文本类内容（UILabel.text 等），用于文本树里直接展示
static NSString *LKCItemTextContent(LookinDisplayItem *item) {
    for (LookinAttrIdentifier identifier in @[LookinAttr_UILabel_Text_Text, LookinAttr_UITextView_Text_Text, LookinAttr_UITextField_Text_Text]) {
        LookinAttribute *attr = LKCItemAttr(item, identifier);
        if ([attr.value isKindOfClass:[NSString class]] && [(NSString *)attr.value length]) {
            return attr.value;
        }
    }
    return nil;
}

/// 颜色属性 → "#RRGGBB"，clear(全透明)/nil 返回 nil 不展示
static NSString *LKCItemColorString(LookinDisplayItem *item, LookinAttrIdentifier identifier) {
    LookinAttribute *attr = LKCItemAttr(item, identifier);
    if (attr.attrType != LookinAttrTypeUIColor || ![attr.value isKindOfClass:[NSArray class]]) {
        return nil;
    }
    NSArray<NSNumber *> *rgba = attr.value;
    if (rgba.count >= 4 && rgba[3].doubleValue <= 0) {
        return nil; // clearColor
    }
    return LKCColorStringFromRGBA(rgba);
}

static double LKCItemNumber(LookinDisplayItem *item, LookinAttrIdentifier identifier, BOOL *found) {
    LookinAttribute *attr = LKCItemAttr(item, identifier);
    if ([attr.value isKindOfClass:[NSNumber class]]) {
        if (found) { *found = YES; }
        return [(NSNumber *)attr.value doubleValue];
    }
    if (found) { *found = NO; }
    return 0;
}

/// 构造文本树里内联展示的"关键属性"摘要（仅在 --attrs 时有数据）：
/// 背景色、文本、字体、文字颜色、圆角、边框、占位符、图片名 —— 对应 Lookin GUI 里最常看的几项
static NSString *LKCItemHeadlineAttrs(LookinDisplayItem *item) {
    if (![item queryAllAttrGroupList].count) {
        return nil;
    }
    NSMutableArray<NSString *> *parts = [NSMutableArray array];

    NSString *bg = LKCItemColorString(item, LookinAttr_ViewLayer_BgColor_BgColor);
    if (bg) {
        [parts addObject:[NSString stringWithFormat:@"bg=%@", bg]];
    }

    NSString *text = LKCItemTextContent(item);
    if (text) {
        NSString *escaped = [text stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
        if (escaped.length > 80) {
            escaped = [[escaped substringToIndex:80] stringByAppendingString:@"…"];
        }
        [parts addObject:[NSString stringWithFormat:@"text=\"%@\"", escaped]];
    }

    LookinAttribute *placeholderAttr = LKCItemAttr(item, LookinAttr_UITextField_Placeholder_Placeholder);
    if ([placeholderAttr.value isKindOfClass:[NSString class]] && [(NSString *)placeholderAttr.value length]) {
        [parts addObject:[NSString stringWithFormat:@"placeholder=\"%@\"", placeholderAttr.value]];
    }

    // 字体：名字 + 字号（UILabel）
    LookinAttribute *fontNameAttr = LKCItemAttr(item, LookinAttr_UILabel_Font_Name);
    BOOL hasFontSize = NO;
    double fontSize = LKCItemNumber(item, LookinAttr_UILabel_Font_Size, &hasFontSize);
    if (hasFontSize) {
        NSString *fontName = [fontNameAttr.value isKindOfClass:[NSString class]] ? fontNameAttr.value : nil;
        [parts addObject:fontName.length ? [NSString stringWithFormat:@"font=%@:%g", fontName, LKCRound(fontSize)] : [NSString stringWithFormat:@"font=%g", LKCRound(fontSize)]];
    }

    NSString *textColor = LKCItemColorString(item, LookinAttr_UILabel_TextColor_Color) ?: LKCItemColorString(item, LookinAttr_UITextView_TextColor_Color) ?: LKCItemColorString(item, LookinAttr_UITextField_TextColor_Color);
    if (textColor) {
        [parts addObject:[NSString stringWithFormat:@"textColor=%@", textColor]];
    }

    NSString *imageName = nil;
    LookinAttribute *imageNameAttr = LKCItemAttr(item, LookinAttr_UIImageView_Name_Name);
    if ([imageNameAttr.value isKindOfClass:[NSString class]] && [(NSString *)imageNameAttr.value length]) {
        imageName = imageNameAttr.value;
        [parts addObject:[NSString stringWithFormat:@"image=%@", imageName]];
    }

    BOOL hasCorner = NO;
    double corner = LKCItemNumber(item, LookinAttr_ViewLayer_Corner_Radius, &hasCorner);
    if (hasCorner && corner > 0) {
        [parts addObject:[NSString stringWithFormat:@"corner=%g", LKCRound(corner)]];
    }

    BOOL hasBorder = NO;
    double borderWidth = LKCItemNumber(item, LookinAttr_ViewLayer_Border_Width, &hasBorder);
    if (hasBorder && borderWidth > 0) {
        NSString *borderColor = LKCItemColorString(item, LookinAttr_ViewLayer_Border_Color);
        [parts addObject:borderColor ? [NSString stringWithFormat:@"border=%g/%@", LKCRound(borderWidth), borderColor] : [NSString stringWithFormat:@"border=%g", LKCRound(borderWidth)]];
    }

    return parts.count ? [parts componentsJoinedByString:@" "] : nil;
}

#pragma mark - Public: Details Merge

void LKCApplyDetails(NSArray<LookinDisplayItem *> *flatItems, NSArray<LookinDisplayItemDetail *> *details) {
    NSMutableDictionary<NSNumber *, LookinDisplayItem *> *itemsByOid = [NSMutableDictionary dictionary];
    for (LookinDisplayItem *item in flatItems) {
        if (item.layerObject.oid) {
            itemsByOid[@(item.layerObject.oid)] = item;
        }
    }
    for (LookinDisplayItemDetail *detail in details) {
        if (detail.failureCode != 0) {
            continue;
        }
        LookinDisplayItem *item = itemsByOid[@(detail.displayItemOid)];
        if (!item) {
            continue;
        }
        if (detail.attributesGroupList) {
            item.attributesGroupList = detail.attributesGroupList;
        }
        if (detail.customAttrGroupList) {
            item.customAttrGroupList = detail.customAttrGroupList;
        }
        if (detail.customDisplayTitle.length) {
            item.customDisplayTitle = detail.customDisplayTitle;
        }
        if (detail.soloScreenshot) {
            item.soloScreenshot = detail.soloScreenshot;
        }
        if (detail.groupScreenshot) {
            item.groupScreenshot = detail.groupScreenshot;
        }
    }
}

#pragma mark - Public: App

NSString *LKCLineForApp(LKCApp *app, NSInteger index) {
    LookinAppInfo *info = app.appInfo;
    return [NSString stringWithFormat:@"[%ld] %@ (%@) — %@ / iOS %@ / %@ / LookinServer %@",
            (long)index,
            info.appName ?: @"UnknownApp",
            info.appBundleIdentifier ?: @"unknown.bundle.id",
            info.deviceDescription ?: @"UnknownDevice",
            info.osDescription ?: @"?",
            app.transport,
            info.serverReadableVersion ?: @(app.serverVersion).stringValue];
}

NSDictionary *LKCJSONForApp(LKCApp *app, NSInteger index) {
    LookinAppInfo *info = app.appInfo;
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"index"] = @(index);
    dict[@"appName"] = info.appName ?: @"";
    dict[@"bundleId"] = info.appBundleIdentifier ?: @"";
    dict[@"device"] = info.deviceDescription ?: @"";
    dict[@"os"] = info.osDescription ?: @"";
    dict[@"isSimulator"] = @(info.deviceType == LookinAppInfoDeviceSimulator);
    dict[@"transport"] = app.transport;
    dict[@"screenSize"] = @[@(info.screenWidth), @(info.screenHeight)];
    dict[@"screenScale"] = @(info.screenScale);
    if (info.serverReadableVersion) {
        dict[@"lookinServerVersion"] = info.serverReadableVersion;
    }
    return dict;
}

#pragma mark - Public: Hierarchy

static BOOL LKCItemEffectivelyHidden(LookinDisplayItem *item) {
    return item.isHidden || item.alpha <= 0;
}

static NSDictionary *LKCJSONForItem(LookinDisplayItem *item, LookinDisplayItem *superItem, CGRect superFrameToRoot, NSInteger depth, LKCDumpOptions options) {
    CGRect frameToRoot = LKCFrameToRoot(item, superItem, superFrameToRoot);

    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"class"] = LKCItemTitle(item);
    LookinObject *object = item.displayingObject;
    if (object.rawClassName.length && ![object.rawClassName isEqualToString:LKCItemTitle(item)]) {
        dict[@"rawClass"] = object.rawClassName;
    }
    // oid 优先取 view 的（object/set/invoke 等命令大多操作 view），layerOid 单独给出
    if (object.oid) {
        dict[@"oid"] = @(object.oid);
    }
    if (item.layerObject.oid && item.layerObject.oid != object.oid) {
        dict[@"layerOid"] = @(item.layerObject.oid);
    }
    dict[@"frame"] = LKCRectJSON(item.frame);
    dict[@"frameInWindow"] = LKCRectJSON(frameToRoot);
    if (item.isHidden) {
        dict[@"hidden"] = @YES;
    }
    if (item.alpha < 1) {
        dict[@"alpha"] = @(LKCRound(item.alpha));
    }
    if (item.representedAsKeyWindow) {
        dict[@"keyWindow"] = @YES;
    }
    if (item.hostViewControllerObject) {
        dict[@"viewController"] = LKCSimpleClassName(item.hostViewControllerObject.rawClassName);
    }
    NSString *trace = LKCItemTrace(item);
    if (trace.length) {
        dict[@"relation"] = trace;
    }
    if (item.eventHandlers.count) {
        NSMutableArray *handlers = [NSMutableArray array];
        for (LookinEventHandler *handler in item.eventHandlers) {
            NSMutableDictionary *handlerDict = [NSMutableDictionary dictionary];
            handlerDict[@"event"] = handler.eventName ?: @"";
            if (handler.handlerType == LookinEventHandlerTypeGesture) {
                handlerDict[@"type"] = @"gesture";
                handlerDict[@"recognizerOid"] = @(handler.recognizerOid);
                handlerDict[@"enabled"] = @(handler.gestureRecognizerIsEnabled);
            } else {
                handlerDict[@"type"] = @"targetAction";
            }
            if (handler.targetActions.count) {
                NSMutableArray *actions = [NSMutableArray array];
                for (LookinStringTwoTuple *tuple in handler.targetActions) {
                    [actions addObject:[NSString stringWithFormat:@"%@ → %@", tuple.first, tuple.second]];
                }
                handlerDict[@"targetActions"] = actions;
            }
            [handlers addObject:handlerDict];
        }
        dict[@"eventHandlers"] = handlers;
    }
    if (options.withAttrs) {
        // 常用属性提到顶层方便快速读取，完整属性仍在 attributes 里
        NSString *text = LKCItemTextContent(item);
        if (text) {
            dict[@"text"] = text;
        }
        NSString *bg = LKCItemColorString(item, LookinAttr_ViewLayer_BgColor_BgColor);
        if (bg) {
            dict[@"backgroundColor"] = bg;
        }
        NSDictionary *attrs = LKCAttributesJSON(item);
        if (attrs) {
            dict[@"attributes"] = attrs;
        }
    }

    if (item.subitems.count) {
        if (options.maxDepth > 0 && depth + 1 >= options.maxDepth) {
            dict[@"omittedChildren"] = @(item.subitems.count);
        } else {
            NSMutableArray *children = [NSMutableArray array];
            for (LookinDisplayItem *subitem in item.subitems) {
                if (options.visibleOnly && LKCItemEffectivelyHidden(subitem)) {
                    continue;
                }
                [children addObject:LKCJSONForItem(subitem, item, frameToRoot, depth + 1, options)];
            }
            if (children.count) {
                dict[@"children"] = children;
            }
            NSUInteger filtered = item.subitems.count - children.count;
            if (filtered > 0) {
                dict[@"hiddenChildrenFiltered"] = @(filtered);
            }
        }
    }
    return dict;
}

NSDictionary *LKCJSONForHierarchy(LookinHierarchyInfo *info, LKCDumpOptions options) {
    NSMutableArray *windows = [NSMutableArray array];
    for (LookinDisplayItem *item in info.displayItems) {
        if (options.visibleOnly && LKCItemEffectivelyHidden(item)) {
            continue;
        }
        [windows addObject:LKCJSONForItem(item, nil, CGRectZero, 0, options)];
    }
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    result[@"app"] = @{@"appName": info.appInfo.appName ?: @"",
                       @"bundleId": info.appInfo.appBundleIdentifier ?: @"",
                       @"device": info.appInfo.deviceDescription ?: @"",
                       @"os": info.appInfo.osDescription ?: @"",
                       @"screenSize": @[@(info.appInfo.screenWidth), @(info.appInfo.screenHeight)]};
    result[@"windows"] = windows;
    return result;
}

static void LKCAppendTreeLine(NSMutableString *output, LookinDisplayItem *item, LookinDisplayItem *superItem, CGRect superFrameToRoot, NSInteger depth, LKCDumpOptions options) {
    CGRect frameToRoot = LKCFrameToRoot(item, superItem, superFrameToRoot);

    NSMutableString *line = [NSMutableString string];
    for (NSInteger i = 0; i < depth; i++) {
        [line appendString:@"  "];
    }
    [line appendString:LKCItemTitle(item)];
    if (item.displayingObject.oid) {
        [line appendFormat:@" #%lu", item.displayingObject.oid];
    }
    [line appendFormat:@" %@", LKCRectString(frameToRoot)];
    if (item.representedAsKeyWindow) {
        [line appendString:@" key-window"];
    }
    if (item.isHidden) {
        [line appendString:@" hidden"];
    }
    if (item.alpha < 1) {
        [line appendFormat:@" alpha=%g", LKCRound(item.alpha)];
    }
    if (item.hostViewControllerObject) {
        [line appendFormat:@" vc=%@", LKCSimpleClassName(item.hostViewControllerObject.rawClassName)];
    }
    NSString *trace = LKCItemTrace(item);
    if (trace.length) {
        [line appendFormat:@" via=%@", trace];
    }
    // 系统控件内部往往挂了几十个手势识别器，tree 模式只显示前 2 个，完整列表用 --json 查看
    NSUInteger shownGestures = 0, totalGestures = 0;
    for (LookinEventHandler *handler in item.eventHandlers) {
        if (handler.handlerType == LookinEventHandlerTypeGesture) {
            totalGestures++;
            if (shownGestures < 2) {
                [line appendFormat:@" gesture=%@#%llu%@", handler.eventName, handler.recognizerOid, handler.gestureRecognizerIsEnabled ? @"" : @"(disabled)"];
                shownGestures++;
            }
        } else if (handler.targetActions.count) {
            LookinStringTwoTuple *firstAction = handler.targetActions.firstObject;
            [line appendFormat:@" action=%@:%@", handler.eventName, firstAction.second];
        }
    }
    if (totalGestures > shownGestures) {
        [line appendFormat:@" (+%lu gestures)", totalGestures - shownGestures];
    }
    if (options.withAttrs) {
        NSString *headline = LKCItemHeadlineAttrs(item);
        if (headline) {
            [line appendFormat:@" %@", headline];
        }
    }
    [output appendString:line];
    [output appendString:@"\n"];

    if (item.subitems.count) {
        if (options.maxDepth > 0 && depth + 1 >= options.maxDepth) {
            for (NSInteger i = 0; i < depth + 1; i++) {
                [output appendString:@"  "];
            }
            [output appendFormat:@"… (%lu children omitted, increase --depth)\n", (unsigned long)item.subitems.count];
            return;
        }
        for (LookinDisplayItem *subitem in item.subitems) {
            if (options.visibleOnly && LKCItemEffectivelyHidden(subitem)) {
                continue;
            }
            LKCAppendTreeLine(output, subitem, item, frameToRoot, depth + 1, options);
        }
    }
}

NSString *LKCTreeForHierarchy(LookinHierarchyInfo *info, LKCDumpOptions options) {
    NSMutableString *output = [NSMutableString string];
    LookinAppInfo *appInfo = info.appInfo;
    [output appendFormat:@"# %@ (%@) — %@ / iOS %@ — screen %gx%g\n",
     appInfo.appName ?: @"UnknownApp",
     appInfo.appBundleIdentifier ?: @"?",
     appInfo.deviceDescription ?: @"?",
     appInfo.osDescription ?: @"?",
     appInfo.screenWidth, appInfo.screenHeight];
    [output appendString:@"# format: Class #oid (x, y, w, h in window) [flags]\n"];
    for (LookinDisplayItem *item in info.displayItems) {
        if (options.visibleOnly && LKCItemEffectivelyHidden(item)) {
            continue;
        }
        LKCAppendTreeLine(output, item, nil, CGRectZero, 0, options);
    }
    return output;
}

#pragma mark - Public: Attr Groups / Object

static NSString *LKCAttrGroupTitle(LookinAttributesGroup *group) {
    if (group.isUserCustom) {
        return group.userCustomTitle ?: @"Custom";
    }
    NSString *title = [LookinDashboardBlueprint groupTitleWithGroupID:group.identifier];
    return title.length ? title : (group.identifier ?: @"unknown");
}

NSString *LKCStringForAttributeValue(LookinAttribute *attr) {
    id jsonValue = LKCAttributeJSONValue(attr);
    if (!jsonValue) {
        return nil;
    }
    // 枚举值附带 case 名，如 "7 (left)"
    if ((attr.attrType == LookinAttrTypeEnumInt || attr.attrType == LookinAttrTypeEnumLong)
        && !attr.isUserCustom && [jsonValue isKindOfClass:[NSNumber class]]) {
        NSString *enumName = [LookinDashboardBlueprint enumListNameWithAttrID:attr.identifier];
        NSString *caseName = enumName.length ? [[LKEnumListRegistry sharedInstance] descForEnumName:enumName value:[jsonValue longValue]] : nil;
        if (caseName.length) {
            return [NSString stringWithFormat:@"%@ (%@)", [jsonValue stringValue], caseName];
        }
    }
    if ([jsonValue isKindOfClass:[NSString class]]) {
        return jsonValue;
    }
    if ([jsonValue isKindOfClass:[NSNumber class]]) {
        return [jsonValue stringValue];
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:jsonValue options:NSJSONWritingSortedKeys error:NULL];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : [jsonValue description];
}

NSString *LKCTextForAttrGroups(NSArray *attrGroups, NSArray *customAttrGroups) {
    NSMutableString *output = [NSMutableString string];
    for (NSArray *groups in @[attrGroups ?: @[], customAttrGroups ?: @[]]) {
        for (LookinAttributesGroup *group in groups) {
            for (LookinAttributesSection *section in group.attrSections) {
                for (LookinAttribute *attr in section.attributes) {
                    if ([attr.identifier isEqualToString:LookinAttr_Class_Class_Class]) {
                        continue; // class 链信息冗余（dump 已展示）
                    }
                    NSString *name;
                    BOOL settable;
                    if (attr.isUserCustom || attr.displayTitle.length) {
                        name = attr.displayTitle ?: @"?";
                        settable = (attr.customSetterID.length > 0);
                    } else {
                        name = [LookinDashboardBlueprint fullTitleWithAttrID:attr.identifier] ?: attr.identifier;
                        settable = ([LookinDashboardBlueprint setterWithAttrID:attr.identifier] != NULL);
                    }
                    NSString *value = LKCStringForAttributeValue(attr) ?: @"nil";
                    [output appendFormat:@"%@.%@ = %@%@\n", LKCAttrGroupTitle(group), name, value, settable ? @"" : @"  [read-only]"];
                }
            }
        }
    }
    return output;
}

NSDictionary *LKCJSONForAttrGroups(NSArray *attrGroups, NSArray *customAttrGroups) {
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSArray *groups in @[attrGroups ?: @[], customAttrGroups ?: @[]]) {
        for (LookinAttributesGroup *group in groups) {
            NSString *groupTitle = LKCAttrGroupTitle(group);
            NSMutableDictionary *groupDict = result[groupTitle] ?: [NSMutableDictionary dictionary];
            for (LookinAttributesSection *section in group.attrSections) {
                for (LookinAttribute *attr in section.attributes) {
                    id value = LKCAttributeJSONValue(attr);
                    if (value) {
                        groupDict[LKCAttributeName(attr)] = value;
                    }
                }
            }
            if (groupDict.count) {
                result[groupTitle] = groupDict;
            }
        }
    }
    return result;
}

NSString *LKCTextForObject(LookinObject *object, NSString *descriptionText) {
    NSMutableString *output = [NSMutableString string];
    [output appendFormat:@"Class chain: %@\n", [object.classChainList componentsJoinedByString:@" ← "] ?: @"?"];
    [output appendFormat:@"Address: %@  (oid %lu)\n", object.memoryAddress ?: @"?", object.oid];
    if (object.specialTrace.length) {
        [output appendFormat:@"Trace: %@\n", object.specialTrace];
    }
    for (LookinIvarTrace *trace in object.ivarTraces) {
        [output appendFormat:@"Ivar: %@%@.%@\n", trace.relation.length ? [NSString stringWithFormat:@"(%@) ", trace.relation] : @"", trace.hostClassName ?: @"?", trace.ivarName ?: @"?"];
    }
    if (descriptionText.length) {
        [output appendFormat:@"Description: %@\n", descriptionText];
    }
    return output;
}

NSDictionary *LKCJSONForObject(LookinObject *object, NSString *descriptionText) {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"oid"] = @(object.oid);
    dict[@"classChain"] = object.classChainList ?: @[];
    dict[@"address"] = object.memoryAddress ?: @"";
    if (object.specialTrace.length) {
        dict[@"trace"] = object.specialTrace;
    }
    if (object.ivarTraces.count) {
        NSMutableArray *traces = [NSMutableArray array];
        for (LookinIvarTrace *trace in object.ivarTraces) {
            [traces addObject:@{@"relation": trace.relation ?: @"", @"host": trace.hostClassName ?: @"", @"ivar": trace.ivarName ?: @""}];
        }
        dict[@"ivarTraces"] = traces;
    }
    if (descriptionText.length) {
        dict[@"description"] = descriptionText;
    }
    return dict;
}

LookinDisplayItem *LKCFindItemByOid(LookinHierarchyInfo *info, unsigned long oid) {
    if (!oid) {
        return nil;
    }
    NSArray<LookinDisplayItem *> *flatItems = [LookinDisplayItem flatItemsFromHierarchicalItems:info.displayItems];
    for (LookinDisplayItem *item in flatItems) {
        if (item.viewObject.oid == oid || item.layerObject.oid == oid || item.hostViewControllerObject.oid == oid) {
            return item;
        }
    }
    return nil;
}

NSString *LKCJSONStringify(id jsonObject) {
    if (!jsonObject) {
        return @"{}";
    }
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:jsonObject options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys) error:&error];
    if (!data) {
        return [NSString stringWithFormat:@"{\"error\": \"%@\"}", error.localizedDescription];
    }
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}
