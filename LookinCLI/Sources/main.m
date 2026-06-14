//
//  main.m
//  LookinCLI
//
//  lookin-cli：让 agent / 脚本无需打开 Lookin GUI 即可读取 iOS app 的 UI 层级
//  https://lookin.work
//

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import "LKCDefines.h"
#import "LKCApp.h"
#import "LKCDiscovery.h"
#import "LKCFormat.h"
#import "LookinDefines.h"
#import "LookinAppInfo.h"
#import "LookinHierarchyInfo.h"
#import "LookinHierarchyFile.h"
#import "LookinDisplayItemDetail.h"
#import "LookinObject.h"
#import "LookinDisplayItem.h"
#import "LookinAttribute.h"
#import "LookinAttributeModification.h"
#import "LookinCustomAttrModification.h"
#import "LookinDashboardBlueprint.h"
#import "LKCValue.h"

static NSString * const LKCVersion = @"0.1.0";

static void LKCPrintUsage(void) {
    LKCPrintOut(@"\
lookin-cli %@ — inspect the UI hierarchy of iOS apps that link LookinServer\n\
\n\
USAGE:\n\
  lookin-cli list [--json]                       List connectable iOS apps\n\
  lookin-cli dump [options]                      Dump the view hierarchy of an app\n\
  lookin-cli attrs <oid> [--json]                Show all attributes of an element (like the GUI dashboard)\n\
  lookin-cli set <oid> <attribute> <value>       Modify an attribute (alpha, hidden, text, frame, backgroundColor...)\n\
  lookin-cli object <oid> [--json]               Print an object: class chain, ivar origin, description\n\
  lookin-cli invoke <oid> <selector>             Invoke a no-argument method and print the return value\n\
  lookin-cli selectors <className|oid>           List all method names of a class (incl. superclasses)\n\
  lookin-cli image <oid> [-o <file>]             Save the image shown by a UIImageView\n\
  lookin-cli gesture <recognizerOid> on|off      Enable / disable a gesture recognizer\n\
  lookin-cli export [-o <file.lookin>]           Export a .lookin file (same as GUI File - Export)\n\
  lookin-cli read <file.lookin> [options]        Dump hierarchy from an exported .lookin file\n\
  lookin-cli help | version\n\
\n\
DUMP OPTIONS:\n\
  --json              Output JSON instead of the compact text tree\n\
  --attrs             Also fetch attributes (UILabel.text, fonts, colors...). Slower\n\
  --visible-only      Skip hidden / alpha=0 subtrees\n\
  --depth <n>         Max tree depth\n\
  --screenshot <file> Also save a full-resolution screenshot (PNG) of the app\n\
  -o <file>           Write output to file instead of stdout\n\
\n\
SET:\n\
  <attribute> matches the names shown by `attrs` (case-insensitive), e.g. alpha, hidden, text,\n\
  frame, bounds, backgroundColor, textColor, fontSize, cornerRadius, contentMode, numberOfLines...\n\
  Values: numbers 0.5 | booleans true/false | strings | colors #RRGGBB / #RRGGBBAA / r,g,b,a / red / nil\n\
          rect/insets \"x,y,w,h\" | point/size \"x,y\" | enums by name (center) or raw value (1)\n\
  Raw setter escape hatch: lookin-cli set <oid> setTag: 9 --type long\n\
\n\
CONNECTION OPTIONS:\n\
  --app <query>      Select app when multiple are connected. Matches bundle id,\n\
                     app name, or transport (e.g. \"simulator:47164\") by substring\n\
  --no-usb           Only scan simulators (skips the USB device wait, faster)\n\
  --usb-wait <sec>   Seconds to wait for USB device enumeration (default 0.8)\n\
\n\
NOTES:\n\
  - The iOS app must run LookinServer (https://github.com/QMUI/LookinServer) and be in the foreground.\n\
  - Text tree node format: Class #oid (x, y, w, h in window coordinates) [flags].\n\
  - <oid> is any oid printed by dump (view oid preferred; layer / VC oids also accepted).\n\
  - oids change when the app restarts: always run `dump` first to get fresh oids.\n\
  - Exit codes: 0 ok, 1 error, 2 usage error, 3 no app / ambiguous app selection.", LKCVersion);
}

#pragma mark - Helpers

static NSString *LKCArgValue(NSArray<NSString *> *args, NSString *name) {
    NSUInteger index = [args indexOfObject:name];
    if (index == NSNotFound || index + 1 >= args.count) {
        return nil;
    }
    return args[index + 1];
}

static void LKCWriteOutput(NSString *content, NSString *outputPath) {
    if (outputPath) {
        NSError *error = nil;
        if (![content writeToFile:outputPath atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
            LKCPrintErr(@"Failed to write %@: %@", outputPath, error.localizedDescription);
            exit(1);
        }
        LKCPrintErr(@"Written to %@", outputPath);
    } else {
        fprintf(stdout, "%s", [content UTF8String]);
        if (![content hasSuffix:@"\n"]) {
            fprintf(stdout, "\n");
        }
    }
}

/// 从已发现的 app 里选择一个目标。多个候选且无法确定时打印候选列表并退出
static LKCApp *LKCSelectApp(NSArray<LKCApp *> *apps, NSString *query) {
    if (!apps.count) {
        LKCPrintErr(@"No inspectable iOS app found. Make sure the app links LookinServer and is in the foreground.");
        exit(3);
    }
    NSArray<LKCApp *> *candidates = apps;
    if (query.length) {
        NSString *lowercaseQuery = query.lowercaseString;
        candidates = [apps filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(LKCApp *app, NSDictionary *bindings) {
            return [app.appInfo.appBundleIdentifier.lowercaseString containsString:lowercaseQuery]
                || [app.appInfo.appName.lowercaseString containsString:lowercaseQuery]
                || [app.transport.lowercaseString containsString:lowercaseQuery];
        }]];
        if (!candidates.count) {
            LKCPrintErr(@"No app matches \"%@\". Connected apps:", query);
            [apps enumerateObjectsUsingBlock:^(LKCApp *app, NSUInteger index, BOOL *stop) {
                LKCPrintErr(@"%@", LKCLineForApp(app, index));
            }];
            exit(3);
        }
    }
    if (candidates.count > 1) {
        LKCPrintErr(@"Multiple apps connected. Specify one with --app <query>:");
        [candidates enumerateObjectsUsingBlock:^(LKCApp *app, NSUInteger index, BOOL *stop) {
            LKCPrintErr(@"%@", LKCLineForApp(app, index));
        }];
        exit(3);
    }
    return candidates.firstObject;
}

static void LKCDiscover(NSArray<NSString *> *args, void (^completion)(NSArray<LKCApp *> *apps)) {
    BOOL includeUSB = ![args containsObject:@"--no-usb"];
    NSTimeInterval usbWait = LKCArgValue(args, @"--usb-wait").doubleValue ?: 0.8;
    [LKCDiscovery findAppsIncludingUSB:includeUSB usbWait:usbWait completion:^(NSArray<LKCApp *> *apps, NSArray<NSString *> *notes) {
        for (NSString *note in notes) {
            LKCPrintErr(@"note: %@", note);
        }
        completion(apps);
    }];
}

static LKCDumpOptions LKCDumpOptionsFromArgs(NSArray<NSString *> *args) {
    LKCDumpOptions options;
    options.maxDepth = LKCArgValue(args, @"--depth").integerValue;
    options.visibleOnly = [args containsObject:@"--visible-only"];
    options.withAttrs = [args containsObject:@"--attrs"];
    return options;
}

static void LKCOutputHierarchy(LookinHierarchyInfo *info, NSArray<NSString *> *args, LKCDumpOptions options) {
    NSString *output;
    if ([args containsObject:@"--json"]) {
        output = LKCJSONStringify(LKCJSONForHierarchy(info, options));
    } else {
        output = LKCTreeForHierarchy(info, options);
    }
    LKCWriteOutput(output, LKCArgValue(args, @"-o"));
    exit(0);
}

/// 发现 → 选 app → 拉层级 → 按 oid 定位节点。oid 可以是 dump 输出里的 view/layer/VC 任意一个 oid
static void LKCWithItem(NSArray<NSString *> *args, NSString *oidString, void (^block)(LKCApp *app, LookinHierarchyInfo *info, LookinDisplayItem *item)) {
    unsigned long oid = strtoul(oidString.UTF8String ?: "", NULL, 10);
    if (!oid) {
        LKCPrintErr(@"Invalid oid: %@. Use an oid from `lookin-cli dump` (e.g. #123).", oidString);
        exit(2);
    }
    LKCDiscover(args, ^(NSArray<LKCApp *> *apps) {
        LKCApp *app = LKCSelectApp(apps, LKCArgValue(args, @"--app"));
        [app fetchHierarchyWithCompletion:^(LookinHierarchyInfo *info, NSError *error) {
            if (error) {
                LKCPrintErr(@"Failed to fetch hierarchy: %@", error.localizedDescription);
                exit(1);
            }
            LookinDisplayItem *item = LKCFindItemByOid(info, oid);
            if (!item) {
                LKCPrintErr(@"No element with oid %lu in the current hierarchy. Run `lookin-cli dump` to get fresh oids (they change after app restart).", oid);
                exit(1);
            }
            block(app, info, item);
        }];
    });
}

/// 命令的第 N 个位置参数（跳过 --xx 选项及其值）
static NSString *LKCPositionalArg(NSArray<NSString *> *args, NSUInteger position) {
    NSSet<NSString *> *flagsWithValue = [NSSet setWithObjects:@"--app", @"--depth", @"--usb-wait", @"-o", @"--screenshot", @"--type", @"--compression", nil];
    NSUInteger current = 0;
    for (NSUInteger i = 0; i < args.count; i++) {
        NSString *arg = args[i];
        if ([flagsWithValue containsObject:arg]) {
            i++;
            continue;
        }
        if ([arg hasPrefix:@"-"]) {
            continue;
        }
        if (current == position) {
            return arg;
        }
        current++;
    }
    return nil;
}

#pragma mark - Commands

static void LKCRunList(NSArray<NSString *> *args) {
    LKCDiscover(args, ^(NSArray<LKCApp *> *apps) {
        if ([args containsObject:@"--json"]) {
            NSMutableArray *jsonApps = [NSMutableArray array];
            [apps enumerateObjectsUsingBlock:^(LKCApp *app, NSUInteger index, BOOL *stop) {
                [jsonApps addObject:LKCJSONForApp(app, index)];
            }];
            LKCPrintOut(@"%@", LKCJSONStringify(jsonApps));
        } else if (!apps.count) {
            LKCPrintErr(@"No inspectable iOS app found. Make sure the app links LookinServer and is in the foreground.");
            exit(3);
        } else {
            [apps enumerateObjectsUsingBlock:^(LKCApp *app, NSUInteger index, BOOL *stop) {
                LKCPrintOut(@"%@", LKCLineForApp(app, index));
            }];
        }
        exit(0);
    });
}

static BOOL LKCWritePNG(NSImage *image, NSString *path) {
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    NSData *pngData = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return pngData && [pngData writeToFile:path atomically:YES];
}

/// 把各 window 的全分辨率 groupScreenshot 按屏幕坐标合成为整屏图（iOS 上→下坐标转 AppKit 下→上坐标）
static NSImage *LKCCompositeWindows(NSArray<LookinDisplayItem *> *windows, NSDictionary<NSNumber *, NSImage *> *imagesByOid, CGSize screenSize, CGFloat scale) {
    if (screenSize.width <= 0 || screenSize.height <= 0) {
        return nil;
    }
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:(NSInteger)(screenSize.width * scale)
                                                                    pixelsHigh:(NSInteger)(screenSize.height * scale)
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:0];
    rep.size = NSMakeSize(screenSize.width, screenSize.height);
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
    BOOL drewAnything = NO;
    for (LookinDisplayItem *window in windows) {
        NSImage *image = imagesByOid[@(window.layerObject.oid)];
        if (!image || window.isHidden || window.alpha <= 0) {
            continue;
        }
        CGRect frame = window.frame;
        NSRect destination = NSMakeRect(frame.origin.x, screenSize.height - CGRectGetMaxY(frame), frame.size.width, frame.size.height);
        [image drawInRect:destination fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:window.alpha];
        drewAnything = YES;
    }
    [NSGraphicsContext restoreGraphicsState];
    if (!drewAnything) {
        return nil;
    }
    NSImage *result = [[NSImage alloc] initWithSize:rep.size];
    [result addRepresentation:rep];
    return result;
}

static void LKCRunDump(NSArray<NSString *> *args) {
    LKCDiscover(args, ^(NSArray<LKCApp *> *apps) {
        LKCApp *app = LKCSelectApp(apps, LKCArgValue(args, @"--app"));
        LKCPrintErr(@"Fetching hierarchy from %@ (%@)...", app.appInfo.appName, app.transport);
        [app fetchHierarchyWithCompletion:^(LookinHierarchyInfo *info, NSError *error) {
            if (error) {
                LKCPrintErr(@"Failed to fetch hierarchy: %@", error.localizedDescription);
                exit(1);
            }
            LKCDumpOptions options = LKCDumpOptionsFromArgs(args);

            // 三步链：可选拉属性 → 可选存截图 → 输出层级
            void (^outputStep)(void) = ^{
                LKCOutputHierarchy(info, args, options);
            };

            void (^screenshotStep)(void) = ^{
                NSString *screenshotPath = LKCArgValue(args, @"--screenshot");
                if (!screenshotPath) {
                    outputStep();
                    return;
                }
                [app fetchGroupScreenshotsForItems:info.displayItems completion:^(NSArray *details, NSError *detailError) {
                    NSMutableDictionary<NSNumber *, NSImage *> *imagesByOid = [NSMutableDictionary dictionary];
                    for (LookinDisplayItemDetail *detail in details) {
                        if (detail.groupScreenshot) {
                            imagesByOid[@(detail.displayItemOid)] = detail.groupScreenshot;
                        }
                    }
                    CGSize screenSize = CGSizeMake(info.appInfo.screenWidth, info.appInfo.screenHeight);
                    CGFloat scale = info.appInfo.screenScale > 0 ? info.appInfo.screenScale : 2;
                    NSImage *composited = LKCCompositeWindows(info.displayItems, imagesByOid, screenSize, scale);
                    if (composited && LKCWritePNG(composited, screenshotPath)) {
                        LKCPrintErr(@"Screenshot written to %@", screenshotPath);
                    } else {
                        LKCPrintErr(@"warning: failed to save screenshot (%@)", detailError.localizedDescription ?: @"no image data");
                    }
                    outputStep();
                }];
            };

            if (!options.withAttrs) {
                screenshotStep();
                return;
            }
            NSArray<LookinDisplayItem *> *flatItems = [LookinDisplayItem flatItemsFromHierarchicalItems:info.displayItems];
            LKCPrintErr(@"Fetching attributes of %lu elements...", (unsigned long)flatItems.count);
            [app fetchAttributesForItems:flatItems completion:^(NSArray *details, NSError *detailError) {
                if (detailError) {
                    LKCPrintErr(@"warning: failed to fetch attributes (%@), falling back to structure-only output", detailError.localizedDescription);
                } else {
                    LKCApplyDetails(flatItems, details);
                }
                screenshotStep();
            }];
        }];
    });
}

/// object <oid>：打印对象信息（class 链、ivar 来源）+ description（即“打印变量”）
static void LKCRunObject(NSArray<NSString *> *args) {
    NSString *oidString = LKCPositionalArg(args, 0);
    LKCWithItem(args, oidString, ^(LKCApp *app, LookinHierarchyInfo *info, LookinDisplayItem *item) {
        unsigned long oid = strtoul(oidString.UTF8String, NULL, 10);
        [app fetchObjectWithOid:oid completion:^(LookinObject *object, NSError *error) {
            if (error) {
                LKCPrintErr(@"Failed to fetch object: %@", error.localizedDescription);
                exit(1);
            }
            [app invokeMethodWithOid:oid selector:@"description" completion:^(NSString *description, LookinObject *returned, NSError *invokeError) {
                if ([args containsObject:@"--json"]) {
                    LKCPrintOut(@"%@", LKCJSONStringify(LKCJSONForObject(object, description)));
                } else {
                    fprintf(stdout, "%s", LKCTextForObject(object, description).UTF8String);
                }
                exit(0);
            }];
        }];
    });
}

/// attrs <oid>：打印元素的全部属性（内置 + 自定义），等价于 GUI 右侧 dashboard
static void LKCRunAttrs(NSArray<NSString *> *args) {
    LKCWithItem(args, LKCPositionalArg(args, 0), ^(LKCApp *app, LookinHierarchyInfo *info, LookinDisplayItem *item) {
        [app fetchAttributesForItems:@[item] completion:^(NSArray *details, NSError *error) {
            if (error) {
                LKCPrintErr(@"Failed to fetch attributes: %@", error.localizedDescription);
                exit(1);
            }
            LookinDisplayItemDetail *detail = details.firstObject;
            if ([args containsObject:@"--json"]) {
                LKCPrintOut(@"%@", LKCJSONStringify(LKCJSONForAttrGroups(detail.attributesGroupList, detail.customAttrGroupList)));
            } else {
                fprintf(stdout, "%s", LKCTextForAttrGroups(detail.attributesGroupList, detail.customAttrGroupList).UTF8String);
            }
            exit(0);
        }];
    });
}

/// invoke <oid> <selector>：调用无参方法并打印返回值
static void LKCRunInvoke(NSArray<NSString *> *args) {
    NSString *oidString = LKCPositionalArg(args, 0);
    NSString *selectorName = LKCPositionalArg(args, 1);
    unsigned long oid = strtoul(oidString.UTF8String ?: "", NULL, 10);
    if (!oid || !selectorName.length) {
        LKCPrintErr(@"Usage: lookin-cli invoke <oid> <selector>   (methods with arguments are not supported)");
        exit(2);
    }
    LKCDiscover(args, ^(NSArray<LKCApp *> *apps) {
        LKCApp *app = LKCSelectApp(apps, LKCArgValue(args, @"--app"));
        [app invokeMethodWithOid:oid selector:selectorName completion:^(NSString *description, LookinObject *returned, NSError *error) {
            if (error) {
                LKCPrintErr(@"Invoke failed: %@ %@", error.localizedDescription, error.localizedRecoverySuggestion ?: @"");
                exit(1);
            }
            if ([description isEqualToString:LookinStringFlag_VoidReturn]) {
                LKCPrintOut(@"(void) — invoked successfully");
            } else {
                LKCPrintOut(@"%@", description ?: @"nil");
            }
            if (returned) {
                LKCPrintErr(@"Returned object oid: %lu (inspect with `lookin-cli object %lu`)", returned.oid, returned.oid);
            }
            exit(0);
        }];
    });
}

/// set 的内置属性路径：构造 LookinAttributeModification 发 204
static void LKCSubmitInbuiltSet(LKCApp *app, LookinDisplayItem *item, LookinAttribute *attr, NSString *valueString) {
    SEL setter = [LookinDashboardBlueprint setterWithAttrID:attr.identifier];
    if (!setter) {
        LKCPrintErr(@"Attribute \"%@\" is read-only.", [LookinDashboardBlueprint fullTitleWithAttrID:attr.identifier]);
        exit(1);
    }
    NSString *enumName = [LookinDashboardBlueprint enumListNameWithAttrID:attr.identifier];
    NSString *parseError = nil;
    id value = LKCParseValue(valueString, attr.attrType, enumName, &parseError);
    if (!value) {
        LKCPrintErr(@"Cannot parse value \"%@\": %@", valueString, parseError);
        exit(2);
    }

    LookinAttributeModification *modification = [LookinAttributeModification new];
    modification.clientReadableVersion = LKCClientReadableVersion;
    BOOL isViewProperty = [LookinDashboardBlueprint isUIViewPropertyWithAttrID:attr.identifier];
    modification.targetOid = isViewProperty ? item.viewObject.oid : item.layerObject.oid;
    if (!modification.targetOid) {
        LKCPrintErr(@"This element has no %@ object to modify.", isViewProperty ? @"view" : @"layer");
        exit(1);
    }
    modification.setterSelector = setter;
    modification.attrType = attr.attrType;
    modification.value = value;

    [app submitInbuiltModification:modification completion:^(LookinDisplayItemDetail *detail, NSError *error) {
        if (error) {
            LKCPrintErr(@"Modification failed: %@ %@", error.localizedDescription, error.localizedRecoverySuggestion ?: @"");
            exit(1);
        }
        // 服务端会回传该 layer 最新的属性值，找到同一属性打印确认
        NSString *confirmedValue = nil;
        NSArray *groups = [detail isKindOfClass:[LookinDisplayItemDetail class]] ? detail.attributesGroupList : nil;
        LookinAttribute *updated = LKCFindAttribute(groups, nil, [LookinDashboardBlueprint fullTitleWithAttrID:attr.identifier] ?: @"", NULL);
        if (updated) {
            confirmedValue = LKCStringForAttributeValue(updated);
        }
        LKCPrintOut(@"OK. %@ = %@", [LookinDashboardBlueprint fullTitleWithAttrID:attr.identifier], confirmedValue ?: valueString);
        exit(0);
    }];
}

/// set 的自定义属性路径（lookin_customDebugInfos 提供的属性）：发 214
static void LKCSubmitCustomSet(LKCApp *app, LookinAttribute *attr, NSString *valueString) {
    if (!attr.customSetterID.length) {
        LKCPrintErr(@"Custom attribute \"%@\" is read-only (no retained setter).", attr.displayTitle);
        exit(1);
    }
    NSString *parseError = nil;
    id value = LKCParseValue(valueString, attr.attrType, nil, &parseError);
    if (!value) {
        LKCPrintErr(@"Cannot parse value \"%@\": %@", valueString, parseError);
        exit(2);
    }
    LookinCustomAttrModification *modification = [LookinCustomAttrModification new];
    modification.attrType = attr.attrType;
    modification.customSetterID = attr.customSetterID;
    modification.value = value;
    [app submitCustomModification:modification completion:^(NSError *error) {
        if (error) {
            LKCPrintErr(@"Modification failed: %@", error.localizedDescription);
            exit(1);
        }
        LKCPrintOut(@"OK. %@ = %@", attr.displayTitle, valueString);
        exit(0);
    }];
}

/// set <oid> <attribute> <value>：修改属性。attribute 可以是 dashboard 属性名（alpha/hidden/text/...）、
/// 自定义属性名，或裸 setter（如 setTag:，需配 --type）
static void LKCRunSet(NSArray<NSString *> *args) {
    NSString *oidString = LKCPositionalArg(args, 0);
    NSString *name = LKCPositionalArg(args, 1);
    NSString *valueString = LKCPositionalArg(args, 2);
    if (!oidString || !name.length || !valueString) {
        LKCPrintErr(@"Usage: lookin-cli set <oid> <attribute> <value> [--type <t>]\nExamples:\n  lookin-cli set 123 alpha 0.5\n  lookin-cli set 123 text \"new title\"\n  lookin-cli set 123 backgroundColor #FF0000\n  lookin-cli set 123 setTag: 9 --type long");
        exit(2);
    }

    // 裸 setter 路径：不查 dashboard，直接按 --type 构造
    if ([name hasSuffix:@":"]) {
        NSString *typeName = LKCArgValue(args, @"--type");
        LookinAttrType attrType = LKCAttrTypeFromName(typeName ?: @"");
        if (attrType == LookinAttrTypeNone) {
            LKCPrintErr(@"Raw setter requires --type. One of: bool, int, long, float, double, string, color, point, size, rect, insets, offset, sel, class, enum");
            exit(2);
        }
        NSString *parseError = nil;
        id value = LKCParseValue(valueString, attrType, nil, &parseError);
        if (!value) {
            LKCPrintErr(@"Cannot parse value \"%@\": %@", valueString, parseError);
            exit(2);
        }
        unsigned long oid = strtoul(oidString.UTF8String, NULL, 10);
        LKCDiscover(args, ^(NSArray<LKCApp *> *apps) {
            LKCApp *app = LKCSelectApp(apps, LKCArgValue(args, @"--app"));
            LookinAttributeModification *modification = [LookinAttributeModification new];
            modification.clientReadableVersion = LKCClientReadableVersion;
            modification.targetOid = oid;
            modification.setterSelector = NSSelectorFromString(name);
            modification.attrType = attrType;
            modification.value = value;
            [app submitInbuiltModification:modification completion:^(id detail, NSError *error) {
                if (error) {
                    LKCPrintErr(@"Modification failed: %@ %@", error.localizedDescription, error.localizedRecoverySuggestion ?: @"");
                    exit(1);
                }
                LKCPrintOut(@"OK. Invoked %@ with %@", name, valueString);
                exit(0);
            }];
        });
        return;
    }

    LKCWithItem(args, oidString, ^(LKCApp *app, LookinHierarchyInfo *info, LookinDisplayItem *item) {
        [app fetchAttributesForItems:@[item] completion:^(NSArray *details, NSError *error) {
            if (error) {
                LKCPrintErr(@"Failed to fetch attributes: %@", error.localizedDescription);
                exit(1);
            }
            LookinDisplayItemDetail *detail = details.firstObject;
            NSArray<NSString *> *candidates = nil;
            LookinAttribute *attr = LKCFindAttribute(detail.attributesGroupList, detail.customAttrGroupList, name, &candidates);
            if (!attr) {
                if (candidates.count) {
                    LKCPrintErr(@"\"%@\" is ambiguous: %@", name, [candidates componentsJoinedByString:@", "]);
                } else {
                    LKCPrintErr(@"No attribute named \"%@\" on this element. Available: %@", name, [LKCAllAttributeNames(detail.attributesGroupList, detail.customAttrGroupList) componentsJoinedByString:@", "]);
                }
                exit(1);
            }
            if (attr.isUserCustom) {
                LKCSubmitCustomSet(app, attr, valueString);
            } else {
                LKCSubmitInbuiltSet(app, item, attr, valueString);
            }
        }];
    });
}

/// selectors <className|oid>：列出某个 class（含父类）的全部方法名
static void LKCRunSelectors(NSArray<NSString *> *args) {
    NSString *target = LKCPositionalArg(args, 0);
    if (!target.length) {
        LKCPrintErr(@"Usage: lookin-cli selectors <className|oid> [--with-args]");
        exit(2);
    }
    BOOL hasArg = [args containsObject:@"--with-args"];
    void (^request)(LKCApp *, NSString *) = ^(LKCApp *app, NSString *className) {
        [app fetchSelectorNamesWithClass:className hasArg:hasArg completion:^(NSArray<NSString *> *names, NSError *error) {
            if (error) {
                LKCPrintErr(@"Failed: %@ %@", error.localizedDescription, error.localizedRecoverySuggestion ?: @"");
                exit(1);
            }
            LKCPrintOut(@"%@", [names componentsJoinedByString:@"\n"]);
            exit(0);
        }];
    };

    unsigned long oid = strtoul(target.UTF8String, NULL, 10);
    BOOL isOid = oid > 0 && [target rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location == NSNotFound;
    if (isOid) {
        LKCWithItem(args, target, ^(LKCApp *app, LookinHierarchyInfo *info, LookinDisplayItem *item) {
            request(app, item.displayingObject.rawClassName);
        });
    } else {
        LKCDiscover(args, ^(NSArray<LKCApp *> *apps) {
            request(LKCSelectApp(apps, LKCArgValue(args, @"--app")), target);
        });
    }
}

/// image <oid> [-o file]：导出 UIImageView 正在显示的图片
static void LKCRunImage(NSArray<NSString *> *args) {
    LKCWithItem(args, LKCPositionalArg(args, 0), ^(LKCApp *app, LookinHierarchyInfo *info, LookinDisplayItem *item) {
        unsigned long viewOid = item.viewObject.oid;
        if (!viewOid) {
            LKCPrintErr(@"This element has no UIView (it's a plain CALayer), so it can't be a UIImageView.");
            exit(1);
        }
        [app fetchImageWithImageViewOid:viewOid completion:^(NSData *imageData, NSError *error) {
            if (error) {
                LKCPrintErr(@"Failed to fetch image: %@", error.localizedDescription);
                exit(1);
            }
            NSString *path = LKCArgValue(args, @"-o") ?: @"lookin-image.png";
            if (![imageData writeToFile:path atomically:YES]) {
                LKCPrintErr(@"Failed to write %@", path);
                exit(1);
            }
            LKCPrintOut(@"%@", path);
            exit(0);
        }];
    });
}

/// gesture <recognizerOid> on|off：开关手势识别器（oid 见 dump 输出的 gesture=Xxx#oid）
static void LKCRunGesture(NSArray<NSString *> *args) {
    NSString *oidString = LKCPositionalArg(args, 0);
    NSString *state = LKCPositionalArg(args, 1).lowercaseString;
    unsigned long oid = strtoul(oidString.UTF8String ?: "", NULL, 10);
    BOOL enable = [@[@"on", @"enable", @"true", @"yes", @"1"] containsObject:state ?: @""];
    BOOL disable = [@[@"off", @"disable", @"false", @"no", @"0"] containsObject:state ?: @""];
    if (!oid || (!enable && !disable)) {
        LKCPrintErr(@"Usage: lookin-cli gesture <recognizerOid> on|off   (find recognizer oids in `dump` output: gesture=UITapGestureRecognizer#123)");
        exit(2);
    }
    LKCDiscover(args, ^(NSArray<LKCApp *> *apps) {
        LKCApp *app = LKCSelectApp(apps, LKCArgValue(args, @"--app"));
        [app modifyRecognizer:oid enabled:enable completion:^(NSNumber *newEnabled, NSError *error) {
            if (error) {
                LKCPrintErr(@"Failed: %@", error.localizedDescription);
                exit(1);
            }
            LKCPrintOut(@"OK. Recognizer %lu is now %@", oid, newEnabled.boolValue ? @"enabled" : @"disabled");
            exit(0);
        }];
    });
}

/// 复刻 LKExportManager 的图片压缩：按 compression 缩放后转 LZW TIFF
static NSData *LKCCompressedImageData(NSImage *sourceImage, CGFloat compression) {
    if (!sourceImage) {
        return nil;
    }
    compression = MAX(MIN(compression, 1), 0.01);
    NSSize targetSize = NSMakeSize(sourceImage.size.width * compression, sourceImage.size.height * compression);
    if (targetSize.width < 1 || targetSize.height < 1) {
        return nil;
    }
    NSRect targetFrame = NSMakeRect(0, 0, targetSize.width, targetSize.height);
    NSImageRep *sourceRep = [sourceImage bestRepresentationForRect:targetFrame context:nil hints:nil];
    NSImage *resized = [[NSImage alloc] initWithSize:targetSize];
    [resized lockFocus];
    [sourceRep drawInRect:targetFrame];
    [resized unlockFocus];
    NSBitmapImageRep *bitmapRep = [[NSBitmapImageRep alloc] initWithData:resized.TIFFRepresentation];
    return [bitmapRep TIFFRepresentationUsingCompression:NSTIFFCompressionLZW factor:1];
}

/// export [-o file.lookin]：拉取全量数据（属性 + 截图）并导出 .lookin 文件，与 GUI 的 File - Export 等价
static void LKCRunExport(NSArray<NSString *> *args) {
    LKCDiscover(args, ^(NSArray<LKCApp *> *apps) {
        LKCApp *app = LKCSelectApp(apps, LKCArgValue(args, @"--app"));
        LKCPrintErr(@"Fetching hierarchy from %@ (%@)...", app.appInfo.appName, app.transport);
        [app fetchHierarchyWithCompletion:^(LookinHierarchyInfo *info, NSError *error) {
            if (error) {
                LKCPrintErr(@"Failed to fetch hierarchy: %@", error.localizedDescription);
                exit(1);
            }
            NSArray<LookinDisplayItem *> *flatItems = [LookinDisplayItem flatItemsFromHierarchicalItems:info.displayItems];
            LKCPrintErr(@"Fetching attributes and screenshots of %lu elements (this can take a while)...", (unsigned long)flatItems.count);
            [app fetchExportDetailsForItems:flatItems completion:^(NSArray *details, NSError *detailError) {
                if (detailError) {
                    LKCPrintErr(@"Failed to fetch details: %@", detailError.localizedDescription);
                    exit(1);
                }
                LKCApplyDetails(flatItems, details);

                CGFloat compression = LKCArgValue(args, @"--compression").doubleValue ?: 1.0;
                NSMutableDictionary<NSNumber *, NSData *> *soloScreenshots = [NSMutableDictionary dictionary];
                NSMutableDictionary<NSNumber *, NSData *> *groupScreenshots = [NSMutableDictionary dictionary];
                for (LookinDisplayItem *item in flatItems) {
                    // 截图放进字典、不随 displayItem 归档（与 LKExportManager 一致）
                    item.screenshotEncodeType = LookinDisplayItemImageEncodeTypeNone;
                    NSData *soloData = LKCCompressedImageData(item.soloScreenshot, compression);
                    NSData *groupData = LKCCompressedImageData(item.groupScreenshot, compression);
                    if (soloData) {
                        soloScreenshots[@(item.layerObject.oid)] = soloData;
                    }
                    if (groupData) {
                        groupScreenshots[@(item.layerObject.oid)] = groupData;
                    }
                }

                LookinHierarchyFile *file = [LookinHierarchyFile new];
                file.serverVersion = info.serverVersion;
                file.hierarchyInfo = info;
                file.soloScreenshots = soloScreenshots;
                file.groupScreenshots = groupScreenshots;

                NSError *archiveError = nil;
                NSData *data = [NSKeyedArchiver archivedDataWithRootObject:file requiringSecureCoding:YES error:&archiveError];
                if (!data) {
                    LKCPrintErr(@"Failed to archive: %@", archiveError.localizedDescription);
                    exit(1);
                }

                NSString *path = LKCArgValue(args, @"-o");
                if (!path) {
                    NSDateFormatter *formatter = [NSDateFormatter new];
                    formatter.dateFormat = @"MMddHHmm";
                    NSString *iOSVersion = [info.appInfo.osDescription componentsSeparatedByString:@"."].firstObject ?: @"0";
                    path = [NSString stringWithFormat:@"%@_ios%@_%@.lookin", info.appInfo.appName ?: @"App", iOSVersion, [formatter stringFromDate:[NSDate date]]];
                }
                if (![data writeToFile:path atomically:YES]) {
                    LKCPrintErr(@"Failed to write %@", path);
                    exit(1);
                }
                LKCPrintOut(@"%@", path);
                exit(0);
            }];
        }];
    });
}

static void LKCRunRead(NSArray<NSString *> *args) {
    NSString *path = nil;
    for (NSString *arg in args) {
        if (![arg hasPrefix:@"-"] && [arg.pathExtension isEqualToString:@"lookin"]) {
            path = arg;
            break;
        }
    }
    if (!path) {
        LKCPrintErr(@"Usage: lookin-cli read <file.lookin> [--json] [--depth n] [--visible-only]");
        exit(2);
    }
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) {
        LKCPrintErr(@"Cannot read file: %@", path);
        exit(1);
    }
    NSError *error = nil;
    LookinHierarchyFile *file = [NSKeyedUnarchiver unarchivedObjectOfClass:[NSObject class] fromData:data error:&error];
    if (![file isKindOfClass:[LookinHierarchyFile class]] || !file.hierarchyInfo) {
        LKCPrintErr(@"Not a valid .lookin file: %@", error.localizedDescription ?: path);
        exit(1);
    }
    LKCDumpOptions options = LKCDumpOptionsFromArgs(args);
    // 导出的 .lookin 文件里已带属性，直接允许展示
    options.withAttrs = YES;
    LKCOutputHierarchy(file.hierarchyInfo, args, options);
}

#pragma mark - Main

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSMutableArray<NSString *> *args = [NSMutableArray array];
        for (int i = 1; i < argc; i++) {
            [args addObject:[NSString stringWithUTF8String:argv[i]]];
        }
        NSString *command = args.firstObject ?: @"help";

        if ([command isEqualToString:@"help"] || [command isEqualToString:@"--help"] || [command isEqualToString:@"-h"]) {
            LKCPrintUsage();
            return 0;
        }
        if ([command isEqualToString:@"version"] || [command isEqualToString:@"--version"]) {
            LKCPrintOut(@"lookin-cli %@ (protocol %d)", LKCVersion, LOOKIN_CLIENT_VERSION);
            return 0;
        }

        void (^commandBlock)(NSArray<NSString *> *) = nil;
        if ([command isEqualToString:@"list"]) {
            commandBlock = ^(NSArray<NSString *> *commandArgs) { LKCRunList(commandArgs); };
        } else if ([command isEqualToString:@"dump"]) {
            commandBlock = ^(NSArray<NSString *> *commandArgs) { LKCRunDump(commandArgs); };
        } else if ([command isEqualToString:@"object"]) {
            commandBlock = ^(NSArray<NSString *> *commandArgs) { LKCRunObject(commandArgs); };
        } else if ([command isEqualToString:@"attrs"]) {
            commandBlock = ^(NSArray<NSString *> *commandArgs) { LKCRunAttrs(commandArgs); };
        } else if ([command isEqualToString:@"set"]) {
            commandBlock = ^(NSArray<NSString *> *commandArgs) { LKCRunSet(commandArgs); };
        } else if ([command isEqualToString:@"invoke"]) {
            commandBlock = ^(NSArray<NSString *> *commandArgs) { LKCRunInvoke(commandArgs); };
        } else if ([command isEqualToString:@"selectors"]) {
            commandBlock = ^(NSArray<NSString *> *commandArgs) { LKCRunSelectors(commandArgs); };
        } else if ([command isEqualToString:@"image"]) {
            commandBlock = ^(NSArray<NSString *> *commandArgs) { LKCRunImage(commandArgs); };
        } else if ([command isEqualToString:@"gesture"]) {
            commandBlock = ^(NSArray<NSString *> *commandArgs) { LKCRunGesture(commandArgs); };
        } else if ([command isEqualToString:@"export"]) {
            commandBlock = ^(NSArray<NSString *> *commandArgs) { LKCRunExport(commandArgs); };
        } else if ([command isEqualToString:@"read"]) {
            commandBlock = ^(NSArray<NSString *> *commandArgs) { LKCRunRead(commandArgs); };
        } else {
            LKCPrintErr(@"Unknown command: %@\n", command);
            LKCPrintUsage();
            return 2;
        }

        NSArray<NSString *> *commandArgs = [args subarrayWithRange:NSMakeRange(1, args.count - 1)];
        dispatch_async(dispatch_get_main_queue(), ^{
            commandBlock(commandArgs);
        });

        // 全局兜底超时，防止 CLI 因协议异常挂死（单个请求的卡死保护由 LKCApp 的逐帧超时负责）
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(300 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            LKCPrintErr(@"Global timeout (300s), aborting.");
            exit(1);
        });

        CFRunLoopRun();
    }
    return 0;
}
