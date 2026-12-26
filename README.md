# 显示器调节器 · DisplayTuner

[![build](https://github.com/niufox/DisplayTuner/actions/workflows/build.yml/badge.svg)](https://github.com/niufox/DisplayTuner/actions/workflows/build.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black.svg)](#系统要求)

一个给 macOS 用的**多显示器分辨率 / 旋转 / 排列调节工具**：一块屏横放、一块屏竖放，或者三块、四块随便拼，都能在同一个窗口里点几下就配好。

macOS 自带的「显示器」设置能改分辨率，但改不了排列的精确坐标，也不方便在几套组合之间来回切。这个工具把这些事收进一个窗口：每块屏单独选分辨率、刷新率、旋转角度，拖不动的排列用「左移/右移 + 主屏 + 对齐方式」描述，一次应用全部生效。

![界面截图](docs/screenshot.png)

## 特性

- **多屏统一管理**：最多 6 块屏，逐屏设置后一次性下发
- **分辨率分档**：自动过滤 macOS 枚举出的几十个废模式，只留日常可用的档位，HiDPI 与原生清晰标注
- **旋转任意角度**：0° / 90° / 180° / 270°，横竖混排互不影响
- **排列可视化**：按真实比例画出每块屏的相对位置，点一下方块即可设为主屏
- **对齐方式**：顶部 / 居中 / 底部对齐，竖屏比横屏高时也不会出现诡异的错位
- **不想要界面也能用**：内置命令行 `--list` / `--apply`，方便写进脚本
- **可复制命令**：配置好之后一键生成等价的 `displayplacer` 命令，便于固化成脚本

## 系统要求

- macOS 14 或更高（在 macOS 26 上验证）
- Apple Silicon 或 Intel Mac
- [displayplacer](https://github.com/jakehilborn/displayplacer)：所有实际的显示模式切换都由它完成

```bash
brew install displayplacer
```

## 安装

> **首次打开被 Gatekeeper 拦下？**
> 本项目未做 Apple 公证（Developer ID 证书需 99 美元/年会员费），所以第一次打开会提示「无法验证开发者」。这不是损坏，**右键点击应用 → 打开**即可，或执行一次：
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/DisplayTuner.app
> ```
>
> 自己编译的版本不受此限制。

### 方式一：自行编译（推荐，无需信任未知来源）

```bash
git clone https://github.com/niufox/DisplayTuner.git
cd DisplayTuner
./build.sh --install      # 编译并安装到 ~/Applications
open ~/Applications/DisplayTuner.app
```

只编译不安装用 `./build.sh`，产物在 `build/DisplayTuner.app`。本地编译的包不受 Gatekeeper 限制。

### 方式二：下载 Release

从 [Releases](https://github.com/niufox/DisplayTuner/releases) 下载 `DisplayTuner.app.zip`，解压后拖进「应用程序」——**首次打开需要上面那步解围操作**。

## 使用

1. 打开应用，它会读取当前所有显示器的状态
2. 在「排列预览」里点方块选主屏；用卡片上的 ← → 调整左右顺序
3. 每块屏选择分辨率、刷新率、旋转角度
4. 底部选择对齐方式，点右上角「应用布局」

应用后 macOS 会重新协商显示链路，屏幕可能闪一下，属正常现象，约两秒后状态栏会回读确认。

### 命令行

```bash
# 列出所有显示器与可选分辨率
DisplayTuner.app/Contents/MacOS/DisplayTuner --list

# 把主屏切到 2304×1296
DisplayTuner.app/Contents/MacOS/DisplayTuner --apply 2304x1296

# 指定刷新率与旋转
DisplayTuner.app/Contents/MacOS/DisplayTuner --apply 1080x1920 --rot 90 --hz 165
```

## 一些说明

**HiDPI 与原生不是一回事。** 4K 面板上的「1920 × 1080 HiDPI」仍然是 4K 信号输出，只是界面按 200% 渲染，比「1920 × 1080 原生」清晰得多。工具里两者会明确标注，选错会觉得「怎么糊了」。

**竖屏建议用高 PPI 的屏。** 竖屏主要拿来看长文档、代码、日志，像素密度越高越舒服；低 PPI 面板竖过来文字会发虚。

**排列的 y 轴方向。** macOS 里坐标原点在主屏左上角，y 向下增大，所以副屏跑到主屏上方时 y 是负数。工具会替你算好，只在「复制命令」里会看到原始值。

**显示器休眠后排列跑偏。** 这是 macOS 的老问题，用「刷新」重新读取后再点「应用布局」，或把生成的命令存成脚本，登录时跑一次。

## 目录结构

```
DisplayTuner/
├── Sources/
│   ├── App.swift              # 入口 + 命令行
│   ├── Models.swift           # 数据模型、分辨率档位筛选
│   ├── DisplayService.swift   # displayplacer 解析与调用
│   ├── AppStore.swift         # 状态与布局计算
│   └── Views/
│       ├── ContentView.swift
│       ├── DisplayCardView.swift
│       └── ArrangePreviewView.swift
├── assets/icon.png            # 应用图标源图（1024×1024）
├── scripts/make-icon.sh       # PNG → icns
├── scripts/run-selftest.sh    # 纯逻辑自检（无需 Xcode 宏插件）
├── tools/SelfTest.swift       # 纯逻辑自检用例
├── build.sh                   # 一键编译打包
└── docs/screenshot.png
```

## 开发与测试

```bash
./scripts/run-selftest.sh   # 纯逻辑自检（Foundation + CoreGraphics，无需 Xcode 宏插件）
make selftest               # 同上
./build.sh                  # 构建 GUI App（需完整 Xcode，见下）
./build.sh --selftest       # 完整 Xcode 下构建 App 并运行自检；CLT 环境下自动回退到纯逻辑自检
./build.sh --install        # 构建并安装到 ~/Applications
```

`./scripts/run-selftest.sh` 只编译 `Models.swift`、`LayoutLogic.swift`、`DisplayService.swift`、`AppStore.swift` 与 `tools/SelfTest.swift`，覆盖 displayplacer 输出解析、模式筛选、排列坐标与真实 `ox/oy`、命令生成与转义、CLI 参数解析、超时与错误码、状态机竞态，不调用 `displayplacer` 修改任何显示器设置。

**GUI 构建环境要求**：`ContentView.swift` 等视图使用 SwiftUI 的 `@State` 宏，完整 Xcode（含 `SwiftUIMacros` 宏插件）是构建 `DisplayTuner.app` 的必要条件。仅安装 Xcode Command Line Tools 时无法编译 GUI，但可以直接运行上面的纯逻辑自检。

## 已知限制

- 旋转后可用模式由系统决定，极个别面板在非当前角度下枚举不出模式，此时按横竖换算给出估算值
- 不支持 `Sidecar` / 隔空播放这类虚拟屏的特殊排列
- 不修改 HDR、色彩描述文件、亮度等设置

## License

[MIT](LICENSE)

## 致谢

显示模式的读写完全依赖 [displayplacer](https://github.com/jakehilborn/displayplacer)，感谢作者 Jake Hilborn。