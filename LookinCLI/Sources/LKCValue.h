//
//  LKCValue.h
//  LookinCLI
//
//  https://lookin.work
//

#import <Foundation/Foundation.h>
#import "LookinAttrType.h"

@class LookinAttribute, LookinDisplayItem;

NS_ASSUME_NONNULL_BEGIN

/// 把命令行输入的字符串按 attrType 解析成可发给 LookinServer 的值
/// （NSNumber / NSString / NSValue / RGBA 数组）。失败时返回 nil 并给出 errorMessage。
/// 数字: "0.5"；布尔: "true/false/yes/no/1/0"；颜色: "#RRGGBB[AA]" 或 "r,g,b,a"(0~1)；
/// 结构体: 逗号分隔，如 rect "x,y,w,h"、insets "top,left,bottom,right"；
/// 枚举: 数字，或枚举 case 名（enumName 非空时经 LKEnumListRegistry 转换）
id _Nullable LKCParseValue(NSString *input, LookinAttrType attrType, NSString * _Nullable enumName, NSString * _Nullable * _Nullable errorMessage);

/// 命令行 --type 参数名 → LookinAttrType（bool/int/long/float/double/string/color/rect/point/size/insets/offset/sel/class/enum）
LookinAttrType LKCAttrTypeFromName(NSString *name);

/// 在 item 的内置 + 自定义属性里按名字找属性。
/// 内置属性匹配 blueprint 的 fullTitle / briefTitle（大小写不敏感、忽略空格，支持 "Opacity / Alpha" 里的任一别名），
/// 自定义属性匹配 displayTitle。找不到返回 nil；找到多个时返回 candidatesOut 供报错提示。
LookinAttribute * _Nullable LKCFindAttribute(NSArray *attrGroups, NSArray * _Nullable customAttrGroups, NSString *name, NSArray<NSString *> * _Nullable * _Nullable candidatesOut);

/// 列出 item 所有可用属性名（供 set 报错时提示）
NSArray<NSString *> *LKCAllAttributeNames(NSArray *attrGroups, NSArray * _Nullable customAttrGroups);

NS_ASSUME_NONNULL_END
