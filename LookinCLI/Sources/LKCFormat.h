//
//  LKCFormat.h
//  LookinCLI
//
//  https://lookin.work
//

#import <Foundation/Foundation.h>

@class LKCApp, LookinHierarchyInfo, LookinDisplayItem, LookinDisplayItemDetail, LookinObject, LookinAttribute;

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    /// <= 0 表示不限制深度
    NSInteger maxDepth;
    /// 过滤掉 hidden / alpha == 0 的子树
    BOOL visibleOnly;
    /// 输出 attributesGroupList（须先通过 LKCApplyDetails 合并详情）
    BOOL withAttrs;
} LKCDumpOptions;

/// 把 LookinRequestTypeHierarchyDetails 拉回来的详情（属性等）按 oid 合并进 hierarchy 节点
void LKCApplyDetails(NSArray<LookinDisplayItem *> *flatItems, NSArray<LookinDisplayItemDetail *> *details);

/// app 简介，单行文本（用于 list 命令）
NSString *LKCLineForApp(LKCApp *app, NSInteger index);
/// app 简介，JSON 字典
NSDictionary *LKCJSONForApp(LKCApp *app, NSInteger index);

/// 层级 → 紧凑文本树（默认输出格式，对 agent 的 token 消耗友好）
NSString *LKCTreeForHierarchy(LookinHierarchyInfo *info, LKCDumpOptions options);
/// 层级 → JSON 字典
NSDictionary *LKCJSONForHierarchy(LookinHierarchyInfo *info, LKCDumpOptions options);

/// 带 sorted keys 的 JSON 序列化（保证输出稳定）
NSString *LKCJSONStringify(id jsonObject);

/// 属性组列表（NSArray<LookinAttributesGroup *>）→ 文本（每行 "Group.Attr = value"，标注可修改性）
NSString *LKCTextForAttrGroups(NSArray *attrGroups, NSArray *_Nullable customAttrGroups);
/// 属性组列表 → JSON 字典 {"GroupTitle": {"AttrTitle": value}}
NSDictionary *LKCJSONForAttrGroups(NSArray *attrGroups, NSArray *_Nullable customAttrGroups);

/// LookinObject → 文本/JSON（class 链、地址、ivar 来源）
NSString *LKCTextForObject(LookinObject *object, NSString *_Nullable descriptionText);
NSDictionary *LKCJSONForObject(LookinObject *object, NSString *_Nullable descriptionText);

/// 单个属性的当前值 → 适合人读的字符串（set 命令确认输出用）
NSString *_Nullable LKCStringForAttributeValue(LookinAttribute *attr);

/// 在 hierarchy 中按 oid 查找节点（view oid / layer oid / VC oid 均可命中）
LookinDisplayItem *_Nullable LKCFindItemByOid(LookinHierarchyInfo *info, unsigned long oid);

NS_ASSUME_NONNULL_END
