#!/usr/bin/env bash
# 编译并打包 DisplayTuner.app
#   ./build.sh            构建 App（需完整 Xcode，含 SwiftUI 宏插件）
#   ./build.sh --install  构建后安装到 ~/Applications
#   ./build.sh --selftest 构建 App 后运行纯逻辑自检（Xcode 环境）；若 GUI 构建不可用则运行独立纯逻辑自检
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="DisplayTuner"
DISPLAY_NAME="显示器调节器"
BUNDLE_ID="io.github.displaytuner.app"
VERSION="1.0.0"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"

command -v swiftc >/dev/null 2>&1 || {
  echo "缺少 swiftc，请先安装 Xcode Command Line Tools：xcode-select --install" >&2
  exit 1
}

rm -rf "$BUILD_DIR"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译 Swift 源码（GUI 构建，需要完整 Xcode 的 SwiftUIMacros 插件）"
if ! swiftc -O -parse-as-library \
  Sources/*.swift \
  Sources/Views/*.swift \
  tools/SelfTest.swift \
  -o "$APP/Contents/MacOS/$APP_NAME"; then
  echo "==> GUI 构建失败" >&2
  if [ "${1:-}" = "--selftest" ]; then
    echo "==> 当前工具链不满足 SwiftUI 宏插件要求，改用独立纯逻辑自检（不构建 App）" >&2
    bash scripts/run-selftest.sh "$BUILD_DIR/DisplayTunerSelfTest"
    exit $?
  fi
  exit 1
fi

echo "==> 生成应用图标"
if [ -f assets/icon.png ]; then
  bash scripts/make-icon.sh assets/icon.png "$APP/Contents/Resources/AppIcon.icns"
else
  echo "    跳过：assets/icon.png 不存在"
fi

echo "==> 写入 Info.plist"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>
	<string>$APP_NAME</string>
	<key>CFBundleDisplayName</key>
	<string>$DISPLAY_NAME</string>
	<key>CFBundleExecutable</key>
	<string>$APP_NAME</string>
	<key>CFBundleIdentifier</key>
	<string>$BUNDLE_ID</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.utilities</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
	<key>NSHumanReadableCopyright</key>
	<string>MIT License</string>
</dict>
</plist>
PLIST

echo "==> 本地临时签名"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || \
  echo "    签名失败，但不影响本机运行"

case "${1:-}" in
  --install)
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/$APP_NAME.app"
  cp -R "$APP" "$HOME/Applications/"
  echo "==> 已安装到 ~/Applications/$APP_NAME.app"
  ;;
  --selftest)
  echo "==> 运行纯逻辑自检（App 内 --selftest）"
  "$APP/Contents/MacOS/$APP_NAME" --selftest
  ;;
esac

echo "完成：$APP"
