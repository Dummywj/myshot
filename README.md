# myshot

myshot 是一款原生 macOS 菜单栏截图工具，基于 SwiftPM、AppKit 与 ScreenCaptureKit，不依赖第三方库。区域选取、标注和图像合成均在本机完成。

## 构建、签名与安装

需要 macOS 14 或更新版本，以及 Swift 5.9 或更新版本的 Xcode。

    swift test
    ./scripts/build-app.sh
    open build/myshot.app

构建脚本优先使用本机有效的 Apple Development 证书。可通过 MYSHOT_SIGN_IDENTITY 指定证书名称。没有有效证书时，脚本会提示并回退到 ad-hoc 签名。Apple Development 签名的稳定代码身份有助于 macOS 在更新后继续识别屏幕录制授权。

安装或更新到 ~/Applications/myshot.app 并启动：

    ./scripts/install-app.sh

也可运行 ./scripts/build-app.sh --install。

首次截图时，macOS 会请求屏幕录制权限。可在系统设置的「隐私与安全性」中为 myshot 启用权限，然后重新打开应用。

## 使用

- 按 ⇧⌘A，或从菜单栏取景框菜单选择「区域截图」。
- 拖出区域。拖选框内部可移动区域，8 个控制点可调整边缘和角落。未选择工具时可操作区域。
- 顶部 HUD 显示像素尺寸，可调整圆角与导出阴影。
- 工具栏提供矩形/椭圆、箭头、画笔、文字、序号、马赛克、撤销、重做、钉图、保存 PNG 与复制。
- 标注状态下可设三档尺寸和红、橙、绿、蓝、白、黑颜色。使用 ⌘Z 撤销、⇧⌘Z 重做、⌘S 保存、⌘C 或回车复制、Esc 取消。

启动选区时会先记录当前应用和屏幕上的窗口。鼠标悬停时显示最上层窗口边界和像素尺寸，点击窗口即可选中，短距离拖动仍会选中窗口，较长拖动进入自由区域选择。截图在应用激活前采集，macOS 26 及更新版本优先保留系统合成的窗口阴影和背景效果。

钉图是图片尺寸的无边框非激活浮动面板。默认只显示图片，鼠标悬停时关闭按钮和随面板尺寸变化的控件会淡入。拖动图片可移动面板，滚轮、触控板捏合和边缘拖动可缩放，⌘+ / ⌘- 调整大小。双击恢复原始尺寸，⌘0 恢复 100%，Esc 或 ⌘W 关闭。右键菜单提供置顶切换、恢复大小、顺逆时针旋转、复制、保存为 PNG 和关闭。

每个显示器使用自己的屏幕快照与坐标系。选区合成保持 Retina 像素尺寸，矢量标注、马赛克、圆角与可选阴影由复制、保存和钉图共用的导出服务处理。

## 架构

- MyShotCore library target 包含 AppKit 界面、截图流程、图像模型和导出服务，可从 XCTest 直接导入。
- myshot executable target 只包含应用入口。
- MyShotCoreTests 覆盖多显示器 Retina 和 Quartz 坐标、窗口遮挡顺序、选区几何、标注历史、图像合成、钉图缩放和旋转像素。
- scripts/build-app.sh 构建和签名 build/myshot.app。
- scripts/install-app.sh 使用同目录 staging 目录更新 ~/Applications/myshot.app。

## 设计参考

- [QQ 截图交互参考与 myshot 实现思路](docs/qq-screenshot-inspired-design.md)

长截图可从选区 HUD 的长截图入口启动。启动后回到原应用手动滚动页面，myshot 会逐帧识别重叠并拼接，完成后将带有原选区圆角与阴影设置的 PNG 复制到剪贴板。按 Esc 或点取消可退出，重来会清空拼接结果。
