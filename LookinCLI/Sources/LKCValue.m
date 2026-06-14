//
//  LKCValue.m
//  LookinCLI
//
//  https://lookin.work
//

#import "LKCValue.h"
#import <AppKit/AppKit.h>
#import "LookinAttribute.h"
#import "LookinAttributesGroup.h"
#import "LookinAttributesSection.h"
#import "LookinDashboardBlueprint.h"
#import "LKEnumListRegistry.h"

#pragma mark - Parsing Helpers

static BOOL LKCParseDoubles(NSString *input, NSUInteger count, double *output) {
    NSArray<NSString *> *parts = [input componentsSeparatedByString:@","];
    if (parts.count != count) {
        return NO;
    }
    for (NSUInteger i = 0; i < count; i++) {
        NSString *part = [parts[i] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (!part.length) {
            return NO;
        }
        char *end = NULL;
        output[i] = strtod(part.UTF8String, &end);
        if (end && *end != '\0') {
            return NO;
        }
    }
    return YES;
}

static NSNumber *LKCParseNumber(NSString *input) {
    double value[1];
    return LKCParseDoubles(input, 1, value) ? @(value[0]) : nil;
}

static NSNumber *LKCParseBool(NSString *input) {
    NSString *lower = input.lowercaseString;
    if ([@[@"yes", @"true", @"1", @"on"] containsObject:lower]) {
        return @YES;
    }
    if ([@[@"no", @"false", @"0", @"off"] containsObject:lower]) {
        return @NO;
    }
    return nil;
}

/// "#RGB" / "#RRGGBB" / "#RRGGBBAA" / "r,g,b,a"(0~1) / 常用颜色名 / "nil" → RGBA 数组（0~1），与 GUI 客户端发送格式一致
static id LKCParseColor(NSString *input) {
    NSString *lower = input.lowercaseString;
    NSDictionary<NSString *, NSArray<NSNumber *> *> *named = @{
        @"clear": @[@0, @0, @0, @0], @"white": @[@1, @1, @1, @1], @"black": @[@0, @0, @0, @1],
        @"red": @[@1, @0, @0, @1], @"green": @[@0, @1, @0, @1], @"blue": @[@0, @0, @1, @1],
        @"yellow": @[@1, @1, @0, @1], @"gray": @[@0.5, @0.5, @0.5, @1],
    };
    if ([lower isEqualToString:@"nil"] || [lower isEqualToString:@"null"]) {
        // server 端 lks_colorFromRGBAComponents 对空数组返回 nil，即清除颜色
        return @[];
    }
    if (named[lower]) {
        return named[lower];
    }
    if ([input hasPrefix:@"#"]) {
        NSString *hex = [input substringFromIndex:1];
        if (hex.length == 3) {
            NSMutableString *expanded = [NSMutableString string];
            for (NSUInteger i = 0; i < 3; i++) {
                NSString *c = [hex substringWithRange:NSMakeRange(i, 1)];
                [expanded appendFormat:@"%@%@", c, c];
            }
            hex = expanded;
        }
        if (hex.length != 6 && hex.length != 8) {
            return nil;
        }
        unsigned long long hexValue = 0;
        NSScanner *scanner = [NSScanner scannerWithString:hex];
        if (![scanner scanHexLongLong:&hexValue] || !scanner.isAtEnd) {
            return nil;
        }
        double alpha = 1;
        if (hex.length == 8) {
            alpha = (hexValue & 0xFF) / 255.0;
            hexValue >>= 8;
        }
        return @[@(((hexValue >> 16) & 0xFF) / 255.0), @(((hexValue >> 8) & 0xFF) / 255.0), @((hexValue & 0xFF) / 255.0), @(alpha)];
    }
    double rgba[4];
    if (LKCParseDoubles(input, 4, rgba)) {
        return @[@(rgba[0]), @(rgba[1]), @(rgba[2]), @(rgba[3])];
    }
    return nil;
}

#pragma mark - Public

id LKCParseValue(NSString *input, LookinAttrType attrType, NSString *enumName, NSString **errorMessage) {
    #define LKC_PARSE_FAIL(msg) do { if (errorMessage) { *errorMessage = msg; } return nil; } while (0)
    switch (attrType) {
        case LookinAttrTypeChar:
        case LookinAttrTypeInt:
        case LookinAttrTypeShort:
        case LookinAttrTypeLong:
        case LookinAttrTypeLongLong:
        case LookinAttrTypeUnsignedChar:
        case LookinAttrTypeUnsignedInt:
        case LookinAttrTypeUnsignedShort:
        case LookinAttrTypeUnsignedLong:
        case LookinAttrTypeUnsignedLongLong:
        case LookinAttrTypeFloat:
        case LookinAttrTypeDouble: {
            NSNumber *number = LKCParseNumber(input);
            if (!number) LKC_PARSE_FAIL(@"expected a number");
            return number;
        }
        case LookinAttrTypeBOOL: {
            NSNumber *boolValue = LKCParseBool(input);
            if (!boolValue) LKC_PARSE_FAIL(@"expected true/false");
            return boolValue;
        }
        case LookinAttrTypeEnumInt:
        case LookinAttrTypeEnumLong: {
            NSNumber *number = LKCParseNumber(input);
            if (number) {
                return number;
            }
            // 按枚举 case 名查值，如 "center" → NSTextAlignmentCenter(1)
            if (enumName.length) {
                NSArray<LKEnumListRegistryKeyValueItem *> *items = [[LKEnumListRegistry sharedInstance] itemsForEnumName:enumName];
                for (LKEnumListRegistryKeyValueItem *item in items) {
                    if ([item.desc caseInsensitiveCompare:input] == NSOrderedSame) {
                        return @(item.value);
                    }
                }
                NSString *allCases = [[items valueForKey:@"desc"] componentsJoinedByString:@", "];
                LKC_PARSE_FAIL(([NSString stringWithFormat:@"unknown enum case. Available: %@", allCases]));
            }
            LKC_PARSE_FAIL(@"expected an enum raw value (number)");
        }
        case LookinAttrTypeNSString:
        case LookinAttrTypeCustomObj:
            return input;
        case LookinAttrTypeSel:
        case LookinAttrTypeClass:
            return input;
        case LookinAttrTypeUIColor: {
            id color = LKCParseColor(input);
            if (!color) LKC_PARSE_FAIL(@"expected a color: #RRGGBB, #RRGGBBAA, \"r,g,b,a\" (0~1), color name, or nil");
            return color;
        }
        case LookinAttrTypeCGPoint: {
            double v[2];
            if (!LKCParseDoubles(input, 2, v)) LKC_PARSE_FAIL(@"expected \"x,y\"");
            return [NSValue valueWithPoint:NSMakePoint(v[0], v[1])];
        }
        case LookinAttrTypeCGVector: {
            double v[2];
            if (!LKCParseDoubles(input, 2, v)) LKC_PARSE_FAIL(@"expected \"dx,dy\"");
            CGVector vector = CGVectorMake(v[0], v[1]);
            return [NSValue value:&vector withObjCType:@encode(CGVector)];
        }
        case LookinAttrTypeUIOffset: {
            double v[2];
            if (!LKCParseDoubles(input, 2, v)) LKC_PARSE_FAIL(@"expected \"horizontal,vertical\"");
            // UIOffset 在 macOS 上没有定义，按相同内存布局构造
            double offset[2] = {v[0], v[1]};
            return [NSValue value:&offset withObjCType:"{UIOffset=dd}"];
        }
        case LookinAttrTypeCGSize: {
            double v[2];
            if (!LKCParseDoubles(input, 2, v)) LKC_PARSE_FAIL(@"expected \"width,height\"");
            return [NSValue valueWithSize:NSMakeSize(v[0], v[1])];
        }
        case LookinAttrTypeCGRect: {
            double v[4];
            if (!LKCParseDoubles(input, 4, v)) LKC_PARSE_FAIL(@"expected \"x,y,width,height\"");
            return [NSValue valueWithRect:NSMakeRect(v[0], v[1], v[2], v[3])];
        }
        case LookinAttrTypeUIEdgeInsets: {
            double v[4];
            if (!LKCParseDoubles(input, 4, v)) LKC_PARSE_FAIL(@"expected \"top,left,bottom,right\"");
            // 与 GUI 客户端一致用 NSEdgeInsets（内存布局与 UIEdgeInsets 相同）
            return [NSValue valueWithEdgeInsets:NSEdgeInsetsMake(v[0], v[1], v[2], v[3])];
        }
        case LookinAttrTypeCGAffineTransform: {
            double v[6];
            if (!LKCParseDoubles(input, 6, v)) LKC_PARSE_FAIL(@"expected \"a,b,c,d,tx,ty\"");
            CGAffineTransform transform = CGAffineTransformMake(v[0], v[1], v[2], v[3], v[4], v[5]);
            return [NSValue value:&transform withObjCType:@encode(CGAffineTransform)];
        }
        default:
            LKC_PARSE_FAIL(@"this value type is not modifiable via CLI");
    }
    #undef LKC_PARSE_FAIL
}

LookinAttrType LKCAttrTypeFromName(NSString *name) {
    static NSDictionary<NSString *, NSNumber *> *map;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = @{@"bool": @(LookinAttrTypeBOOL),
                @"char": @(LookinAttrTypeChar),
                @"int": @(LookinAttrTypeInt),
                @"short": @(LookinAttrTypeShort),
                @"long": @(LookinAttrTypeLong),
                @"longlong": @(LookinAttrTypeLongLong),
                @"uint": @(LookinAttrTypeUnsignedInt),
                @"ulong": @(LookinAttrTypeUnsignedLong),
                @"float": @(LookinAttrTypeFloat),
                @"double": @(LookinAttrTypeDouble),
                @"cgfloat": @(LookinAttrTypeDouble),
                @"string": @(LookinAttrTypeNSString),
                @"sel": @(LookinAttrTypeSel),
                @"class": @(LookinAttrTypeClass),
                @"color": @(LookinAttrTypeUIColor),
                @"point": @(LookinAttrTypeCGPoint),
                @"size": @(LookinAttrTypeCGSize),
                @"rect": @(LookinAttrTypeCGRect),
                @"insets": @(LookinAttrTypeUIEdgeInsets),
                @"offset": @(LookinAttrTypeUIOffset),
                @"enum": @(LookinAttrTypeEnumLong)};
    });
    NSNumber *type = map[name.lowercaseString];
    return type ? (LookinAttrType)type.integerValue : LookinAttrTypeNone;
}

#pragma mark - Attribute Lookup

/// "Opacity / Alpha" → ["opacity", "alpha"]；同时提供去空格小写形式
static NSArray<NSString *> *LKCNormalizedNames(NSString *title) {
    if (!title.length) {
        return @[];
    }
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *part in [title componentsSeparatedByString:@"/"]) {
        NSString *normalized = [[part stringByReplacingOccurrencesOfString:@" " withString:@""] lowercaseString];
        if (normalized.length) {
            [names addObject:normalized];
        }
    }
    return names;
}

static NSArray<NSString *> *LKCNamesForAttribute(LookinAttribute *attr) {
    if (attr.isUserCustom || attr.displayTitle.length) {
        return LKCNormalizedNames(attr.displayTitle);
    }
    NSMutableArray *names = [NSMutableArray array];
    [names addObjectsFromArray:LKCNormalizedNames([LookinDashboardBlueprint fullTitleWithAttrID:attr.identifier])];
    [names addObjectsFromArray:LKCNormalizedNames([LookinDashboardBlueprint briefTitleWithAttrID:attr.identifier])];
    return names;
}

static void LKCEnumerateAttributes(NSArray *attrGroups, NSArray *customAttrGroups, void (^block)(LookinAttribute *attr)) {
    for (NSArray *groups in @[attrGroups ?: @[], customAttrGroups ?: @[]]) {
        for (LookinAttributesGroup *group in groups) {
            for (LookinAttributesSection *section in group.attrSections) {
                for (LookinAttribute *attr in section.attributes) {
                    block(attr);
                }
            }
        }
    }
}

LookinAttribute *LKCFindAttribute(NSArray *attrGroups, NSArray *customAttrGroups, NSString *name, NSArray<NSString *> **candidatesOut) {
    NSString *query = [[name stringByReplacingOccurrencesOfString:@" " withString:@""] lowercaseString];
    NSMutableArray<LookinAttribute *> *matched = [NSMutableArray array];
    LKCEnumerateAttributes(attrGroups, customAttrGroups, ^(LookinAttribute *attr) {
        if ([LKCNamesForAttribute(attr) containsObject:query]) {
            [matched addObject:attr];
        }
    });
    if (matched.count == 1) {
        return matched.firstObject;
    }
    if (matched.count > 1 && candidatesOut) {
        NSMutableArray *candidates = [NSMutableArray array];
        for (LookinAttribute *attr in matched) {
            [candidates addObject:attr.isUserCustom ? (attr.displayTitle ?: @"?") : ([LookinDashboardBlueprint fullTitleWithAttrID:attr.identifier] ?: attr.identifier)];
        }
        *candidatesOut = candidates;
    }
    return nil;
}

NSArray<NSString *> *LKCAllAttributeNames(NSArray *attrGroups, NSArray *customAttrGroups) {
    NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
    LKCEnumerateAttributes(attrGroups, customAttrGroups, ^(LookinAttribute *attr) {
        if (attr.isUserCustom || attr.displayTitle.length) {
            if (attr.displayTitle.length) {
                [names addObject:attr.displayTitle];
            }
            return;
        }
        // 只列出可修改的（blueprint 里有 setter 的）
        if ([LookinDashboardBlueprint setterWithAttrID:attr.identifier]) {
            NSString *title = [LookinDashboardBlueprint fullTitleWithAttrID:attr.identifier];
            if (title.length) {
                [names addObject:title];
            }
        }
    });
    return names.array;
}
