#!/bin/bash
#
# 构建 lookin-cli。
# 直接用 clang 编译 LookinServer 仓库里的共享源码（协议模型 + PeerTalk）+ CLI 源码，
# 不依赖 CocoaPods / Xcode 工程。
#
# 要求 LookinServer 仓库与 Lookin 仓库为兄弟目录（与 Podfile 里本地引用的约定一致），
# 或通过 LOOKIN_SERVER_ROOT 环境变量指定其路径。
#
# 用法: ./build.sh [输出路径，默认 bin/lookin-cli]

set -euo pipefail

CLI_DIR="$(cd "$(dirname "$0")" && pwd)"
SERVER_ROOT="${LOOKIN_SERVER_ROOT:-$CLI_DIR/../../LookinServer}"
SHARED_DIR="$SERVER_ROOT/Src/Main/Shared"
BASE_DIR="$SERVER_ROOT/Src/Base"
OUTPUT="${1:-$CLI_DIR/bin/lookin-cli}"
BUILD_DIR="$CLI_DIR/.build"

if [[ ! -d "$SHARED_DIR" ]]; then
    echo "error: LookinServer shared sources not found at $SHARED_DIR" >&2
    echo "       Checkout https://github.com/QMUI/LookinServer next to the Lookin repo," >&2
    echo "       or set LOOKIN_SERVER_ROOT to its path." >&2
    exit 1
fi

mkdir -p "$BUILD_DIR" "$(dirname "$OUTPUT")"

COMMON_FLAGS=(
    -fobjc-arc
    -mmacosx-version-min=11.0
    -DSHOULD_COMPILE_LOOKIN_SERVER=1
    -I"$SHARED_DIR"
    -I"$SHARED_DIR/Peertalk"
    -I"$SHARED_DIR/Category"
    -I"$BASE_DIR"
    -I"$CLI_DIR/Sources/Shim"
    -I"$CLI_DIR/../LookinClient/Dashboard"
)

OBJECTS=()

compile() {
    local src="$1"; shift
    local obj="$BUILD_DIR/$(basename "${src%.m}").o"
    # 简单的增量编译：源文件没变就跳过
    if [[ ! -f "$obj" || "$src" -nt "$obj" ]]; then
        clang "${COMMON_FLAGS[@]}" "$@" -c "$src" -o "$obj"
    fi
    OBJECTS+=("$obj")
}

# 共享源码（vendored，屏蔽其告警；部分文件依赖外部先 import AppKit，这里强制 include Cocoa）
for src in "$SHARED_DIR"/*.m "$SHARED_DIR"/Category/*.m "$SHARED_DIR"/Peertalk/*.m "$BASE_DIR"/*.m; do
    compile "$src" -w -include Cocoa/Cocoa.h
done

# 复用 GUI 客户端的枚举注册表（enum case 名 → 值，set 命令解析枚举用），
# 它依赖 NSArray+Lookin 分类，强制 include 共享版
compile "$CLI_DIR/../LookinClient/Dashboard/LKEnumListRegistry.m" -w -include "$SHARED_DIR/Category/NSArray+Lookin.h"

# CLI 源码
for src in "$CLI_DIR"/Sources/*.m; do
    compile "$src" -Wall
done

clang -mmacosx-version-min=11.0 \
    -framework Foundation \
    -framework AppKit \
    -framework CoreGraphics \
    -framework QuartzCore \
    "${OBJECTS[@]}" \
    -o "$OUTPUT"

echo "Built $OUTPUT"
