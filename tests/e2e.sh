#!/bin/sh
# 待办标题编辑 键盘端到端:编译成独立 .app 并运行(测什么见 tests/e2e/main.swift 文件头)。
#
# 本机运行:测试壳先等你空闲 20 秒(等待期间不显示任何界面),开始后屏幕左侧出现测试面板约 10 秒;
#          你一碰键鼠它立刻让出键盘并中止(退出码 3),空闲后再跑一次即可。
# 用法:tests/e2e.sh                编译 + 运行,截图在 /tmp/sidedock-e2e
#      tests/e2e.sh --build-only  只编译,输出 .app 路径(给带外部辅助功能入口的驱动脚本用)
# 环境:SIDEDOCK_E2E_DIR 截图 / 信号文件目录   SIDEDOCK_DATA_DIR 数据目录(默认新建临时目录)
#      CI=true 直接开始            SIDEDOCK_E2E_AX=1 入口交给外部辅助功能客户端
set -eu
cd "$(dirname "$0")/.."

OUT=${SIDEDOCK_E2E_BUILD:-/tmp/sidedock-e2e-app}
APP="$OUT/SideDockE2E.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# 除入口(main.swift 有顶层启动代码)和 MediaHelper(以源码分发)外的全部源文件 + 测试壳(tests/e2e/main.swift)
SRCS=$(ls Sources/*.swift | grep -v -e '/main.swift$' -e '/MediaHelper.swift$')
# shellcheck disable=SC2086  # 文件清单要按空格拆开
swiftc -O $SRCS tests/e2e/main.swift -o "$APP/Contents/MacOS/SideDockE2E"

cp Sources/MediaHelper.swift "$APP/Contents/Resources/MediaHelper.swift"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key><string>SideDockE2E</string>
	<key>CFBundleIdentifier</key><string>com.xiaohao003.SideDock.e2e</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>CFBundleShortVersionString</key><string>1</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleExecutable</key><string>SideDockE2E</string>
	<key>LSMinimumSystemVersion</key><string>14.0</string>
	<key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

[ "${1:-}" = "--build-only" ] && { echo "$APP"; exit 0; }

mkdir -p "${SIDEDOCK_E2E_DIR:-/tmp/sidedock-e2e}"
# 每次运行用全新的数据目录(用例会往里写测试待办)
: "${SIDEDOCK_DATA_DIR:=$(mktemp -d /tmp/sidedock-e2e-data.XXXXXX)}"
export SIDEDOCK_DATA_DIR
exec "$APP/Contents/MacOS/SideDockE2E"
