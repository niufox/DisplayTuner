#!/usr/bin/env bash
# 纯逻辑自检：只编译 Foundation + CoreGraphics 依赖的源码，不依赖 SwiftUI 宏插件。
# 用法：./scripts/run-selftest.sh [输出可执行文件路径]
set -euo pipefail

cd "$(dirname "$0")/.."

command -v swiftc >/dev/null 2>&1 || {
  echo "缺少 swiftc，请先安装 Xcode Command Line Tools：xcode-select --install" >&2
  exit 1
}

BIN="${1:-build/DisplayTunerSelfTest}"
mkdir -p "$(dirname "$BIN")"

echo "==> 编译纯逻辑自检（Foundation + CoreGraphics，无需 SwiftUI 宏插件）"
swiftc -O -parse-as-library -DPURE_SELFTEST \
  Sources/Models.swift \
  Sources/LayoutLogic.swift \
  Sources/DisplayService.swift \
  Sources/AppStore.swift \
  tools/SelfTest.swift \
  -o "$BIN"

echo "==> 运行纯逻辑自检"
"$BIN"
