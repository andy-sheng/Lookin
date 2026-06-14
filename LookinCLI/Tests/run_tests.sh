#!/bin/bash
#
# lookin-cli 端到端测试：
# 启动一个讲真实协议的 mock LookinServer（监听模拟器端口 47164），
# 然后用 lookin-cli 的各个命令打它并断言输出。
#
set -uo pipefail

CLI_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TESTS_DIR="$CLI_DIR/Tests"
BUILD_DIR="$CLI_DIR/.build"
SERVER_ROOT="${LOOKIN_SERVER_ROOT:-$CLI_DIR/../../LookinServer}"
TMP_DIR="$(mktemp -d)"
FAILURES=0

cleanup() {
    [[ -n "${MOCK_PID:-}" ]] && kill "$MOCK_PID" 2>/dev/null
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "==> Building lookin-cli"
"$CLI_DIR/build.sh" >/dev/null || { echo "FAIL: build"; exit 1; }

echo "==> Building mock server"
clang -fobjc-arc -mmacosx-version-min=11.0 -w \
    -DSHOULD_COMPILE_LOOKIN_SERVER=1 \
    -I"$SERVER_ROOT/Src/Main/Shared" \
    -I"$SERVER_ROOT/Src/Main/Shared/Peertalk" \
    -I"$SERVER_ROOT/Src/Main/Shared/Category" \
    -I"$SERVER_ROOT/Src/Base" \
    -I"$CLI_DIR/Sources/Shim" \
    -c "$TESTS_DIR/LKCMockServerMain.m" -o "$BUILD_DIR/LKCMockServerMain.o" || { echo "FAIL: mock build"; exit 1; }

SHARED_OBJECTS=()
for obj in "$BUILD_DIR"/*.o; do
    base="$(basename "$obj")"
    case "$base" in
        main.o|LKCApp.o|LKCDiscovery.o|LKCFormat.o|LKCMockServerMain.o) ;;
        *) SHARED_OBJECTS+=("$obj") ;;
    esac
done
clang -mmacosx-version-min=11.0 -framework Foundation -framework AppKit -framework CoreGraphics -framework QuartzCore \
    "${SHARED_OBJECTS[@]}" "$BUILD_DIR/LKCMockServerMain.o" -o "$BUILD_DIR/mock-server" || { echo "FAIL: mock link"; exit 1; }

echo "==> Starting mock server"
"$BUILD_DIR/mock-server" > "$TMP_DIR/mock.log" 2>&1 &
MOCK_PID=$!
for i in $(seq 1 50); do
    grep -q READY "$TMP_DIR/mock.log" 2>/dev/null && break
    kill -0 "$MOCK_PID" 2>/dev/null || { echo "FAIL: mock server died"; cat "$TMP_DIR/mock.log"; exit 1; }
    sleep 0.1
done

CLI="$CLI_DIR/bin/lookin-cli"

check() {
    local name="$1"; shift
    if "$@" >/dev/null 2>&1; then
        echo "PASS: $name"
    else
        echo "FAIL: $name"
        FAILURES=$((FAILURES+1))
    fi
}

run() { "$CLI" "$@" 2>"$TMP_DIR/stderr.log"; }

# list
LIST_OUT="$(run list --no-usb)"
check "list shows MockApp"            grep -q "MockApp (com.lookin.mockapp)" <<<"$LIST_OUT"
LIST_JSON="$(run list --no-usb --json)"
check "list --json valid"             python3 -c "import json,sys; apps=json.loads(sys.argv[1]); assert apps[0]['bundleId']=='com.lookin.mockapp' and apps[0]['isSimulator']" "$LIST_JSON"

# dump（文本树；#oid 为 view oid）
DUMP_OUT="$(run dump --no-usb)"
check "dump contains UIWindow"        grep -q "^UIWindow #1002 (0, 0, 390, 844) key-window" <<<"$DUMP_OUT"
check "dump contains UILabel + ivar"  grep -q "UILabel #3002 (20, 100, 200, 40) via=MockViewController._titleLabel" <<<"$DUMP_OUT"
check "dump contains vc="             grep -q "UIView #2002 (0, 0, 390, 844) vc=MockViewController" <<<"$DUMP_OUT"
check "dump strips swift module"      grep -q "SwiftCellView #6002" <<<"$DUMP_OUT"
check "dump scroll offset applied"    grep -q "SwiftCellView #6002 (0, 250, 390, 44)" <<<"$DUMP_OUT"
check "dump shows hidden flag"        grep -q "UIImageView #4002 (0, 0, 50, 50) hidden" <<<"$DUMP_OUT"
check "dump shows gesture"            grep -q "gesture=UITapGestureRecognizer#7001" <<<"$DUMP_OUT"

# dump --visible-only
VISIBLE_OUT="$(run dump --no-usb --visible-only)"
check "visible-only hides hidden"     bash -c '! grep -q "UIImageView" <<<"$1"' _ "$VISIBLE_OUT"

# dump --depth
DEPTH_OUT="$(run dump --no-usb --depth 2)"
check "depth limits output"           grep -q "children omitted" <<<"$DEPTH_OUT"

# dump --json
JSON_OUT="$(run dump --no-usb --json)"
check "dump --json structure"         python3 -c "
import json,sys
data = json.loads(sys.argv[1])
window = data['windows'][0]
assert window['class'] == 'UIWindow' and window['keyWindow'] is True
view = window['children'][0]
assert view['viewController'] == 'MockViewController'
label = view['children'][0]
assert label['class'] == 'UILabel' and label['frameInWindow'] == [20, 100, 200, 40]
cell = view['children'][2]['children'][0]
assert cell['frameInWindow'] == [0, 250, 390, 44], cell['frameInWindow']
" "$JSON_OUT"

# dump --attrs（203 多帧聚合 + 属性合并；树内联 headline 属性）
ATTRS_OUT="$(run dump --no-usb --attrs)"
check "attrs tree shows text"         grep -q 'text="Hello Lookin"' <<<"$ATTRS_OUT"
check "attrs tree shows bg color"     grep -q 'bg=#FFFF00' <<<"$ATTRS_OUT"
check "attrs tree shows font"         grep -q 'font=17' <<<"$ATTRS_OUT"
check "attrs tree shows textColor"    grep -q 'textColor=#000000' <<<"$ATTRS_OUT"
ATTRS_JSON="$(run dump --no-usb --attrs --json)"
check "attrs json has UILabel group"  python3 -c "
import json,sys
data = json.loads(sys.argv[1])
label = data['windows'][0]['children'][0]['children'][0]
assert label['text'] == 'Hello Lookin'
assert label['backgroundColor'] == '#FFFF00', label.get('backgroundColor')
assert label['attributes']['UILabel']['Text'] == 'Hello Lookin', label['attributes']
" "$ATTRS_JSON"

# dump --screenshot（203 GroupScreenshot + 全分辨率合成，390x844 @3x = 1170x2532）
SHOT_PATH="$TMP_DIR/shot.png"
SHOT_OUT="$(run dump --no-usb --screenshot "$SHOT_PATH")"
check "dump --screenshot still dumps" grep -q "^UIWindow #1002" <<<"$SHOT_OUT"
check "screenshot composited at 3x"   bash -c 'file "$1" | grep -q "1170 x 2532"' _ "$SHOT_PATH"

# --app 过滤不命中
run dump --no-usb --app not-exists >/dev/null 2>&1
check "unknown --app exits 3"         test "$?" -eq 3

# object（207 + description）
OBJECT_OUT="$(run object 3002 --no-usb)"
check "object shows class chain"      grep -q "Class chain: UILabel ← UIView" <<<"$OBJECT_OUT"
check "object shows ivar"             grep -q "Ivar: MockViewController._titleLabel" <<<"$OBJECT_OUT"
check "object shows description"      grep -q "Description: <MockObject oid=3002>" <<<"$OBJECT_OUT"

# attrs（203 单元素）
ATTRS_CMD_OUT="$(run attrs 3002 --no-usb)"
check "attrs lists label text"        grep -q "UILabel.Text = Hello Lookin" <<<"$ATTRS_CMD_OUT"

# invoke（206）
check "invoke returns value"          bash -c '"$1" invoke 3002 text --no-usb 2>/dev/null | grep -q "Hello Lookin"' _ "$CLI"
check "invoke void method"            bash -c '"$1" invoke 3002 removeFromSuperview --no-usb 2>/dev/null | grep -q "(void)"' _ "$CLI"

# set（204：名字匹配 + 类型解析 + 新值确认）
SET_OUT="$(run set 3002 text "New Text" --no-usb)"
check "set text works"                grep -q "OK. Text = New Text" <<<"$SET_OUT"
run set 3002 nosuchattr 1 --no-usb >/dev/null
check "set unknown attr exits 1"      bash -c 'grep -q "No attribute named" "$1"' _ "$TMP_DIR/stderr.log"

# selectors（213，class 名 / oid 两种入参）
check "selectors by class"            bash -c '"$1" selectors UILabel --no-usb 2>/dev/null | grep -q "setText:"' _ "$CLI"
check "selectors by oid"              bash -c '"$1" selectors 3002 --no-usb 2>/dev/null | grep -q "classWasUILabel"' _ "$CLI"

# image（208）
run image 3002 --no-usb -o "$TMP_DIR/imageview.png" >/dev/null
check "image saves png"               bash -c 'file "$1" | grep -q "PNG image data"' _ "$TMP_DIR/imageview.png"

# gesture（209）
check "gesture off"                   bash -c '"$1" gesture 7001 off --no-usb 2>/dev/null | grep -q "now disabled"' _ "$CLI"

# export + read 回环（203 全量 + .lookin 归档）
EXPORT_PATH="$TMP_DIR/exported.lookin"
run export --no-usb -o "$EXPORT_PATH" >/dev/null
READ_OUT=$("$CLI" read "$EXPORT_PATH" 2>/dev/null)
check "export file created"           test -s "$EXPORT_PATH"
check "read roundtrip shows tree"     grep -q "^UIWindow #1002" <<<"$READ_OUT"
check "read roundtrip keeps attrs"    grep -q 'text="Hello Lookin"' <<<"$READ_OUT"

if [[ "$FAILURES" -eq 0 ]]; then
    echo "All tests passed."
else
    echo "$FAILURES test(s) failed."
    exit 1
fi
