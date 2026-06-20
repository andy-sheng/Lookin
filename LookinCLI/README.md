# lookin-cli

一个面向 **AI agent / 脚本** 的命令行工具：无需打开 Lookin GUI，即可读取 iOS app 的 UI 视图层级。

它直接复用 LookinServer 仓库里的共享协议代码（数据模型 + vendored PeerTalk），通过和 Lookin.app 完全相同的协议与嵌入 iOS app 的 [LookinServer](https://github.com/QMUI/LookinServer) 通信：

- **模拟器**：扫描 loopback 的 `47164 ~ 47169` 端口
- **USB 真机**：通过 usbmuxd 枚举设备，连接每台设备的 `47175 ~ 47179` 端口

## 构建

要求 [LookinServer](https://github.com/QMUI/LookinServer) 仓库与本仓库（Lookin）为兄弟目录，或用 `LOOKIN_SERVER_ROOT` 环境变量指定其位置。不需要 CocoaPods、不需要打开 Xcode 工程：

```bash
./build.sh            # 产出 bin/lookin-cli
```

## 用法

前提：目标 iOS app 链接了 LookinServer 并处于前台。

```bash
# 列出当前可连接的 app
lookin-cli list [--json]

# 输出 UI 层级（默认是紧凑文本树，对 LLM 的 token 消耗友好）
lookin-cli dump
lookin-cli dump --json                 # 结构化 JSON
lookin-cli dump --attrs                # 同时拉取属性（UILabel.text、字体、颜色等），较慢
lookin-cli dump --visible-only         # 过滤 hidden / alpha=0 的子树
lookin-cli dump --depth 6              # 限制树深度
lookin-cli dump --app weread           # 多个 app 同时连接时，按 bundle id / 名称 / 端口选择

# dump 的同时保存全分辨率整屏截图（各 window 的渲染图按屏幕坐标合成；失败只告警，不影响层级输出）
lookin-cli dump --screenshot screen.png

# 查看某个元素的全部属性（等价 GUI 右侧 dashboard；oid 来自 dump 输出的 #123）
lookin-cli attrs 123 [--json]

# 修改属性（GUI dashboard 里能改的这里都能改）
lookin-cli set 123 alpha 0.5
lookin-cli set 123 hidden true
lookin-cli set 123 text "新文案"
lookin-cli set 123 backgroundColor "#FF0000"      # 也支持 r,g,b,a / red / nil
lookin-cli set 123 frame "20,100,200,40"
lookin-cli set 123 textAlignment center           # 枚举支持 case 名或原始值
lookin-cli set 123 setTag: 9 --type long          # 裸 setter 逃生通道（任意单参数 setter）

# 打印对象/变量：class 链、ivar 来源、description
lookin-cli object 123 [--json]

# 调用无参方法并打印返回值（即 GUI 的 Method 面板；getter 即“打印变量”）
lookin-cli invoke 123 text
lookin-cli invoke 123 sizeToFit

# 列出某个 class（含父类）的全部方法名（GUI Method 面板的自动补全数据源）
lookin-cli selectors UILabel [--with-args]
lookin-cli selectors 123                          # 也可以传 oid

# 导出 UIImageView 正在显示的图片
lookin-cli image 123 -o image.png

# 开关手势识别器（recognizer oid 见 dump 输出的 gesture=UITapGestureRecognizer#456）
lookin-cli gesture 456 off

# 导出 .lookin 文件（含截图和属性，等价 GUI 的 File - Export；可被 GUI 或 read 命令打开）
lookin-cli export [-o snapshot.lookin] [--compression 0.5]

# 解析 .lookin 文件（GUI 导出的或本 CLI export 的）
lookin-cli read MyApp_ios17_06121200.lookin --json
```

通用连接选项：`--no-usb`（只扫模拟器，跳过约 0.8 秒的 USB 设备枚举等待）、`--usb-wait <秒>`。

### 输出说明

文本树每行格式：`Class #oid (x, y, w, h) [flags]`

- 坐标是**窗口坐标系**（已按各级 frame 和滚动偏移换算）
- `#oid` 是该元素在 iOS app 内的对象 id（view 优先，纯 layer 时为 layer oid）。`attrs`/`set`/`object`/`invoke`/`image` 等命令都吃这个 oid（layer、VC 的 oid 也能识别）。**oid 在 app 重启后会变**，操作前先 `dump` 拿新值
- flags 包括 `key-window`、`hidden`、`alpha=0.5`、`vc=SomeViewController`（该 view 所属的 ViewController）、`via=Host.ivarName`（来源 ivar）、`gesture=UITapGestureRecognizer#oid`（手势，最多显示 2 个，全量看 `--json`）、`action=Event:selector`（target-action）
- 加 `--attrs` 后还会内联展示关键视觉属性：`bg=#FF0000`（backgroundColor）、`text="..."`、`font=Helvetica:17`、`textColor=#000000`、`placeholder="..."`、`image=名字`、`corner=8`、`border=1/#000000`。完整属性用 `attrs <oid>` 或 `--json`

JSON 输出按 key 排序，保证 diff 稳定。`frame` 为父坐标系，`frameInWindow` 为窗口坐标系，均为 `[x, y, w, h]`。

退出码：`0` 成功；`1` 错误；`2` 用法错误；`3` 没找到 app 或 `--app` 无法唯一确定目标。进度与告警输出到 stderr，stdout 只有数据本身，方便管道处理。

### 给 agent 的典型工作流

```bash
lookin-cli list                            # 1. 确认 app 已连上
lookin-cli dump --visible-only             # 2. 看整体结构（核心能力）
lookin-cli dump --attrs --json -o ui.json  # 3. 需要文本/样式时拉全量
lookin-cli attrs 123                       # 4. 细看某个元素的全部属性
lookin-cli set 123 backgroundColor red     # 5. 实时改属性调试布局
lookin-cli invoke 123 sizeToFit            # 6. 调方法 / 打印变量
lookin-cli dump --screenshot screen.png    # 7. 截图肉眼核对
```

## 给 Claude Code 用的 Skill

配套一个 Claude Code skill（源码在 `skill/SKILL.md`，随 CLI 一起版本管理），当对话里涉及"看 iOS 屏幕上有什么 / 调试布局 / 检查某个 view 的属性 / 实时改属性"等场景时会自动触发，指导 agent 用本 CLI 完成检视。

### 安装（npx）

```bash
# 从仓库本地安装（会顺带构建二进制并软链到 ~/.local/bin）
cd Lookin/LookinCLI && npx .

# 或发布到 npm 后，任意机器一行安装：
npx @andy-sheng/lookin-cli-skill
```

`install.mjs` 做两件事：① 把 `skill/SKILL.md` 拷到 `~/.claude/skills/lookin-cli/`；② 若 `lookin-cli` 不在 PATH 且能找到 LookinServer 源码，则 `build.sh` 构建并软链 `bin/lookin-cli` 到 `~/.local/bin/`（找不到源码时打印手动构建指引）。重新运行即可更新 skill。

> 说明：从 npm registry 安装时只保证 skill 落地；二进制需要 LookinServer 源码才能编译，因此真正能自动构建的是「在完整 checkout 里跑 `npx .`」这条路径，否则按提示用 `build.sh` 手动构建。

## 测试

```bash
Tests/run_tests.sh
```

会启动一个讲真实协议的 mock LookinServer（监听 47164 端口）并对所有命令做端到端断言。

## 实现说明

- 源码在 `Sources/`，纯 Objective-C，无第三方依赖（GUI 客户端连接层用的 ReactiveObjC 在这里被 block 回调替代）
- `LKCApp`：对应 GUI 的 `LKConnectionManager` + `LKInspectableApp` —— ping、协议版本校验、请求收发、按 `dataTotalCount/currentDataCount` 聚合多帧响应
- `LKCDiscovery`：对应 `LKAppsManager` —— 端口扫描 + 设备枚举 + 拉取 `LookinAppInfo`
- `LKCFormat`：层级 → 文本树 / JSON，复刻了 GUI 客户端 `calculateFrameToRoot` 的窗口坐标换算
- `LKCValue`：`set` 命令的值解析（数字/布尔/颜色/结构体/枚举 case 名），枚举表复用 GUI 的 `LKEnumListRegistry`
- 协议覆盖（类型常量见 `LookinServer/Src/Main/Shared/LookinDefines.h`）：

  | 请求 | CLI 命令 |
  |---|---|
  | 201 App | `list` |
  | 202 Hierarchy | `dump` / 各命令的 oid 定位 |
  | 203 HierarchyDetails | `dump --attrs` / `attrs` / `dump --screenshot` / `export` |
  | 204 InbuiltAttrModification | `set`（含裸 setter 模式） |
  | 206 InvokeMethod | `invoke` / `object` 的 description |
  | 207 FetchObject | `object` |
  | 208 FetchImageViewImage | `image` |
  | 209 ModifyRecognizerEnable | `gesture` |
  | 213 AllSelectorNames | `selectors` |
  | 214 CustomAttrModification | `set`（lookin_customDebugInfos 自定义属性） |

  未覆盖：205 AttrModificationPatch（GUI 改属性后刷新截图用，CLI 直接用 204 响应确认）、210 AllAttrGroups（`attrs` 用 203 一次拿到内置 + 自定义属性，信息是其超集）
- `set` 的属性名匹配 dashboard 的标题（大小写不敏感，"Opacity / Alpha" 任一别名均可）；内置属性的 view/layer 目标对象、setter、类型都由 `LookinDashboardBlueprint` 决定，与 GUI 完全一致
- 任务打包逻辑与 GUI 的 `LKStaticAsyncUpdateManager` 一致（每包 ≤ 100 个任务）；`export` 的截图压缩/归档复刻 `LKExportManager`，产物可被 GUI 打开
- `Sources/Shim/` 里有一个空的 `LKS_MultiplatformAdapter.h`：上游 `LookinAppInfo.m` 无条件 import 了这个 iOS-only 头文件（用处都在 `#if TARGET_OS_IPHONE` 内），shim 让共享源码能在 macOS 上编译
