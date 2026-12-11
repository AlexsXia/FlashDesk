# 远程应用窗口（Remote App）方案设计

> 目标：不投整块屏幕，只把一个远端应用窗口流到本地。本地看到的是一个原生窗口：独立 Dock 图标、独立 ⌘Tab 条目、原本的尺寸，一键切回传统整屏模式。
>
> 配套交互演示：同目录 [`demo.html`](demo.html)（本地起服务或用浏览器直接打开）。

---

## 0. 结论

这个模式有成熟先例，技术上可行，但要接受三个硬约束：

1. **macOS 上"每个远程窗口独立 Dock 图标 / ⌘Tab 条目"必须一个窗口一个进程、一个独立 bundle 身份。** 单个进程无法拥有多个 Dock 磁贴；这是 LaunchServices 的模型。可行路径是 Chrome App Shim 模式：为每个远程窗口生成一个轻量 `.app` 外壳，启动 FlashDesk 的 reduced 模式（只跑一个会话窗口）。Xpra、WSLg、Chrome 都验证过这条路。
2. **被控端需要真正的"单窗口捕获"API**，不能用整屏裁剪代替（遮挡、最小化都会穿帮）。三平台分别对应 Windows Graphics Capture、macOS ScreenCaptureKit、X11 Composite；Wayland 的 portal 窗口源需要被控端有人点选，首版只能标注受限。
3. **通知角标**：本地 Dock 磁贴支持角标，但"把远端应用的通知同步过来"没有通用方案，必须按平台做应用级集成。首版只交付本地角标能力，通知中继放到后续阶段并明确平台限制。

推荐架构一句话：**窗口当作一块"合成显示器"复用现有坐标/渲染管线；服务端新增独立的窗口捕获源；本地每个远程窗口一个 wrapper 进程拿 Dock/⌘Tab 身份；整屏与窗口模式在同一连接内切换。**

---

## 1. 先例调研

| 项目 | 形态 | 机制/可借鉴点 |
| --- | --- | --- |
| **Xpra seamless**（GPLv2+，Windows/macOS/Linux 客户端） | 每个远程应用在本地桌面一个独立窗口，可移动/缩放/最小化/⌘Tab | 最接近的产品形态；seamless/rootless 模式、窗口几何同步、剪贴板/通知/托盘转发。文档：<https://xpra-org.github.io/xpra/Usage/Seamless.html> |
| **FreeRDP RAIL / RemoteApp**（开源 RDP 客户端） | `xfreerdp /app:...` 把发布的应用窗口集成到本地 | MS-RDPERP(RAIL) 协议；X11 客户端 `client/X11/xf_rail.*`、SDL3/Wayland 客户端也有 rail 实现。证明"单应用远程窗口"可以做到窗口级集成，而不是整屏映射。 |
| **WSLg**（微软，MIT） | Linux GUI 应用在 Windows 上拥有独立窗口、任务栏按钮、Alt-Tab 条目 | 基于 RDP + RAIL + Weston；README 明确写 "appearing in the task bar, alt-tab experience... seamless desktop experience"。<https://github.com/microsoft/wslg> |
| **waypipe**（Wayland 代理） | 单个 Wayland 客户端转发到本地，每个应用自己的窗口 | 客户端级转发、共享内存缓冲；适用于 Wayland 生态，但不是"已有桌面会话里挑一个窗口"。<https://gitlab.freedesktop.org/mstoeckl/waypipe> |
| **XQuartz rootless** | X11 应用以独立窗口融入 macOS 桌面 | 老牌 rootless 集成；说明 macOS 上单应用窗口体验早有先例。 |
| **Chrome App Shim** | 每个 Web App 在 macOS 上是独立 `.app`，有独立 Dock/⌘Tab 身份 | 正是我们要的本地身份方案：thin helper app + 自己的 Info.plist/bundle id，窗口仍由主应用渲染。`chrome/app_shim/README.md`：<https://github.com/chromium/chromium/tree/main/chrome/app_shim> |
| **Microsoft RemoteApp（RDS/AVD）**、**Citrix Seamless**、**Parallels Coherence**、**VMware Unity** | 商业产品，体验标杆 | 证明"应用级远程窗口"是成熟交互；我们的差异是开源、跨平台、复用现有 FlashDesk 会话链路。 |
| **RustDesk 上游** | 目前只有整屏/多显示器会话、多窗口会话（PR #16962），**没有窗口级串流** | 本功能是相对上游的差异化能力；本仓库已带 `desktop_multi_window`、`window_manager`，多窗口基础设施现成。 |

> 调研说明：本会话的 WebSearch/WebFetch 被网络策略拦截，以上信息来自既有知识 + GitHub API 核实的仓库/文档；链接均可在浏览器打开复核。

---

## 2. 现状与可复用资产

关键结论（基于本仓库代码勘察）：

- **协议实际定义在 `libs/base/protos/message.proto`**（`libs/base/build.rs`），不是 `hbb_common`。新增字段不需要动子模块，成本低。
- `DisplayInfo` 本身就是"桌面矩形 + scale + name"（`x/y/width/height/scale`），`VideoFrame.display` 只是索引；客户端在 `input_model.dart` 里把指针坐标加上 `rect.left/top`，服务端直接把全局坐标交给 enigo。**"窗口 = 一个合成显示器"在坐标数学上成立。**
- 既有 `CapturerMag` 已经证明"任意屏幕矩形 → 编码 → 客户端"这条链路可用（隐私模式用它抓取矩形区域），`CapturerInfo` 里也已有 `origin/width/height`。
- 但 `scrap::Display` 是**显示器身份**（DXGI output / CGDirectDisplayID / RandR monitor / PipeWire stream），不能塞窗口 id；`monitor{idx}` 服务、`switch_display` 校验、显示器变化广播都假设它是显示器。**窗口必须作为独立的视频源，不能混进 `Display::all()`。**
- 客户端已有 `desktop_multi_window`：每个会话窗口是**同进程的独立 FlutterEngine**，共享 Rust 全局；`main.dart` 有 `multi_window` 分支和 `runMultiWindow`，`RemotePage` 已有按 display 排列的 `Texture` 渲染。**单进程多窗口已具备**，但一个进程只有一个 Dock 磁贴。
- macOS 主进程默认 `LSUIElement=1`（无 Dock 图标），`setDockIconVisible` 只能切整个进程的 `.regular/.accessory`；没有运行时换应用图标的代码，但 `NSApp.applicationIconImage` / `dockTile.badgeLabel` 可直接补。
- 服务端 macOS 目前是 `CGDisplayStream`（quartz），没有任何 ScreenCaptureKit 视频路径；Windows 是 DXGI Duplication + GDI/Magnifier；Linux X11 是 root SHM；Wayland portal 只申请了 monitor（`types=1`，窗口类型被注释掉）。
- 输入：客户端算好远端全局坐标，服务端 `handle_mouse` 直接调用 enigo 的绝对坐标 API（Windows 虚拟桌面、macOS 全局 CGPoint、X11 root 坐标）。**窗口模式只需要在服务端做"窗口移动后的坐标校正"和"输入前置前窗口"。**

---

## 3. 总体架构

```
┌────────────────────────── 本地 Mac ──────────────────────────┐
│  主 App（设备列表/整屏会话）                                  │
│    │ ① 选窗口（复用一条控制连接）                             │
│    ▼                                                         │
│  Remote App 宿主进程 × N（每个远程窗口一个 wrapper .app）      │
│    ├─ Flutter：RemotePage 渲染单窗口纹理 + 远程工具栏          │
│    ├─ Rust core：一条独立会话（窗口模式）                      │
│    └─ macOS：独立 bundle 身份 → Dock 图标 / ⌘Tab / 角标        │
└───────────────────────┬──────────────────────────────────────┘
                        │ 现有 rendezvous / 加密会话
┌───────────────────────▼──────────────────────────────────────┐
│  被控端 FlashDesk Server                                      │
│   connection.rs ── 窗口模式状态（window_id / rect / 焦点策略）  │
│        │                                                      │
│        ├─ video_service：VideoSource::Window(WindowTarget)    │
│        │     └─ WindowCapturer（WGC / SCK / XComposite / ...） │
│        │           + 窗口枚举、几何跟踪、关闭/最小化事件        │
│        ├─ input_service：全局坐标注入 + 窗口置前               │
│        └─ 发送：合成 DisplayInfo + VideoFrame（display=0）     │
└──────────────────────────────────────────────────────────────┘
```

### 3.1 关键决策

**D1. 窗口 = 合成的单显示器，但捕获源独立。**
复用 `DisplayInfo` / `VideoFrame.display` / 客户端坐标 / enigo 全局坐标，不改现有输入协议。服务端在"窗口模式"连接内维护一个虚拟 `DisplayInfo`（x/y 为客户区左上角，width/height 为客户区物理像素，scale 为 DPI/Retina 比例），窗口移动只更新 x/y，缩放触发重建并更新 w/h。**不把窗口塞进 `Display::all()`，不影响其他会话和显示器切换。**

**D2. 窗口模式是连接级状态，整屏 ↔ 窗口在同一连接内切换。**
新增 `set_window_mode` 请求；服务端把该连接的视频服务从 `monitor{idx}` 换成 `window{id}`，并发送合成几何。切回来就是 `window_id = 0` → 主显示器。这样"一键切回传统模式"不需要重连、不换进程，窗口原地变成整屏会话窗口。

**D3. 本地每个远程窗口一个进程。**
用 wrapper `.app`（克隆主 bundle + 改 Info.plist + 独立 bundle id + 远程应用名/图标）启动 FlashDesk 的 reduced 模式。每个进程内复用 `runMultiWindow` + `RemotePage`，只跑一个会话。Dock 图标、⌘Tab 名称、角标、Dock 右键菜单都由这个 bundle 身份决定。Chrome App Shim 已验证该模式。

**D4. 默认裁剪远端标题栏，用本地原生标题栏。**
窗口捕获默认只取客户区（Windows 用 client rect、X11 天然只有客户区、macOS 用 AX/已知 inset 裁掉 titlebar），本地窗口用 macOS 原生 traffic lights + 标题，尺寸 = 远端客户区逻辑尺寸。这样最像原生窗口；遇到自绘标题栏的应用可切换"包含远端标题栏"模式（本地窗口改为无边框 + 悬浮工具条）。

**D5. 焦点策略：输入前置前远端窗口，可关。**
全局按键注入要求目标窗口在前台。默认在每次键盘/点击输入前 raise 目标窗口（Windows `SetForegroundWindow`、macOS AXRaise、X11 `_NET_ACTIVE_WINDOW`），设置项可关闭。macOS 可实验 `CGEventPostToPid` 直接投递到目标进程，减少抢焦点。

---

## 4. 协议设计（`libs/base/protos/message.proto`）

全部加在 `libs/base`，不需要改 `hbb_common` 子模块。字段号为示意，实现时取下一个可用编号。

```proto
message WindowInfo {
  uint64 id = 1;            // HWND / CGWindowID / X11 window id
  uint32 pid = 2;
  string title = 3;
  string app_name = 4;
  bytes  app_icon_png = 5;  // 可选；客户端兜底用通用图标
  sint32 x = 6;             // 客户区左上角（逻辑点）
  sint32 y = 7;
  int32  width = 8;         // 客户区物理像素
  int32  height = 9;
  double scale = 10;        // DPI / Retina backing scale
  bool   minimized = 11;
  bool   focused = 12;
  bool   client_area = 13;  // true = 几何已裁到客户区
}

message WindowList { repeated WindowInfo windows = 1; }
message WindowMode { uint64 window_id = 1; bool raise_on_input = 2; }
```

- **能力协商**：`PeerInfo` 增加 `bool supports_window_capture = N`；老版本不展示"应用窗口"入口，服务端收到未知请求直接忽略。
- **枚举**：客户端 → `MessageQuery { bool window_list_request = N; }`；服务端 → `Misc { WindowList window_list = N; }`（只发给请求连接）。
- **进入/切换**：客户端 → `MessageQuery { WindowMode window_mode = N; }`；`window_id = 0` 表示切回主显示器。登录时也可在 `LoginRequest` 里带 `window_id`，避免先闪一下整屏。
- **几何更新**：复用 `Misc.SwitchDisplay`（`display=0`，携带 x/y/width/height），窗口移动/缩放时发送；分辨率变化沿用现有编码器重建路径。
- **生命周期**：`Misc { uint64 window_closed = N; }`；客户端显示"应用已退出 / 重新选择窗口"，会话不立即断。
- **视频帧**：不改，`VideoFrame.display = 0`。

兼容性：以上均为新增字段，旧客户端/服务端忽略即可；窗口模式入口按能力位显示。

## 5. 服务端设计

### 5.1 窗口枚举

新增 `libs/scrap/src/window/`（按平台 cfg 分文件），提供 `list_windows() -> Vec<WindowInfo>` 与 `WindowCapturer` 工厂。枚举只读，不需要额外权限（macOS 标题需要已有屏幕录制权限）。

- **Windows**：`EnumWindows`；过滤不可见、`WS_EX_TOOLWINDOW`、无标题、`DWMWA_CLOAKED`；`GetWindowThreadProcessId` 取进程名；`DwmGetWindowAttribute(DWMWA_EXTENDED_FRAME_BOUNDS)` + `GetClientRect`/`ClientToScreen` 得到客户区矩形；图标用 `WM_GETICON`/`GetClassLongPtr`（可选）。
- **macOS**：`CGWindowListCopyWindowInfo(.optionOnScreenOnly, .excludeDesktopElements)`；`kCGWindowLayer == 0`、owner pid 有效、alpha > 0；标题在屏幕录制权限下可用。客户区 = 窗口 frame 减标题栏，用 AX (`AXPosition/AXSize`) 或标准 titlebar 高度估算；失败则回退"包含标题栏"。
- **X11**：`_NET_CLIENT_LIST` + `_NET_WM_NAME` + `_NET_WM_PID`；`XGetWindowAttributes` + `XTranslateCoordinates`；跳过 override-redirect；X11 的客户区天然不含 WM 装饰。
- **Wayland**：portal 只能弹选择器（`types=2`），无法静默枚举；且窗口没有全局坐标。首版不支持，见 §10。

### 5.2 单窗口捕获

| 平台 | 实现 | 说明 |
| --- | --- | --- |
| Windows | Windows Graphics Capture：`IGraphicsCaptureItemInterop::CreateForWindow(hwnd)` + `Direct3D11CaptureFramePool` | Win10 1903+；Win11 关掉捕获黄框（`IsBorderRequired=false`）；WGC 输出整窗，按客户区裁剪；受保护内容/UWP 可能黑屏；最小化时无帧。 |
| macOS | ScreenCaptureKit：`SCShareableContent` → `SCWindow` → `SCContentFilter(desktopIndependentWindow:)` + `SCStream` | macOS 12.3+；输出窗口内容（含标题栏，按客户区裁剪）；需要屏幕录制权限；最小化时通常无帧。老系统回退 `CGWindowListCreateImage` 轮询（已废弃但可用）。 |
| Linux X11 | XComposite：`XCompositeNameWindowPixmap` + `XShmGetImage`，监听 `ConfigureNotify` | 不受遮挡影响；需要 Composite 扩展；Wayland 会话下不可用。 |
| Linux Wayland | portal ScreenCast `types=2`（window） | 需要被控端弹出选择器；窗口无全局坐标，输入要改用 portal RemoteDesktop 的 stream-local 坐标。首版不做。 |

游标：沿用现有游标形状/位置流；窗口模式下只绘制落在窗口客户区内的情况，窗口外不显示远端游标。本地窗口内隐藏系统光标或使用远端形状，按现有 `cursor_embedded` 逻辑处理。

### 5.3 视频服务

- `VideoSource` 增加 `Window(WindowTarget)`（`src/server/video_service.rs`）；`get_service_name()` 返回 `window{id}`，与 `monitor{idx}` 隔离。
- `CapturerInfo` 复用 `origin/width/height`，增加 `window: Option<WindowTarget>`。捕获循环、编码器配置、`VideoFrame.display` 都不变。
- **窗口移动**：只更新 `origin`，并向该连接发 `SwitchDisplay`（x/y 变化），不重建编码器。
- **窗口缩放**：防抖 300ms 后按新 w/h 重建 capturer/encoder（沿用分辨率变化/`switch_display` 的重建路径）；重建期间客户端保持最后一帧。
- **窗口关闭/最小化**：捕获器回调 → `Misc.window_closed` / `minimized` 状态；关闭后停止视频服务但保留会话，客户端可重新选窗口或切整屏。
- **不碰**：`Display::all()`、`monitor{idx}` 服务、`switch_display` 校验、隐私模式 `CapturerMag`、显示器变化广播。窗口模式全部走新分支。

### 5.4 输入与焦点

客户端仍然发送**远端全局坐标**（`input_model.dart` 在指针坐标上加 `rect.left/top`，服务端 `handle_mouse` 直接交给 enigo）。窗口模式需要两件事：

1. **移动校正**：服务端记住"发给客户端的窗口原点"和"当前窗口原点"，注入前做 `screen = evt - sent_origin + current_origin`。窗口在两次几何同步之间被拖动也不会点偏。
2. **前置窗口**：键盘是全局注入，目标窗口必须在前台。默认在输入前 raise：
   - Windows：`SetForegroundWindow`（必要时 `AttachThreadInput`/`AllowSetForegroundWindow` 绕过前台锁）。
   - macOS：AX `kAXRaiseAction` + `NSRunningApplication.activate`；实验 `CGEventPostToPid` 直接投递键盘事件，减少抢焦点（SDK 已确认存在）。
   - X11：`_NET_ACTIVE_WINDOW` client message / `XRaiseWindow`。
   - 设置项 `raise_on_input` 默认开；用户可在远程窗口工具条里关闭。

Wayland 被控端：uinput 是整块布局的绝对坐标，但窗口没有全局原点，无法可靠映射；需要 portal RemoteDesktop 的 stream-local 输入路径，首版不支持窗口模式。

### 5.5 服务端文件与回归面

新增：

- `libs/scrap/src/window/mod.rs`、`win/window.rs`、`quartz/window.rs`、`x11/window.rs`（按平台 cfg）
- `src/server/` 内窗口模式辅助（枚举响应、几何跟踪、生命周期）优先放在 `video_service`/`connection` 的新函数里

修改（只应是薄钩子）：

- `src/server/video_service.rs`：`VideoSource` 新变体 + 窗口捕获分支 + 缩放重建
- `src/server/connection.rs`：`window_list` / `set_window_mode` / `window_closed` 处理；鼠标坐标校正；raise 调用
- `src/server/input_service.rs`：无改动（或仅一个 raise 钩子）
- `libs/base/protos/message.proto`、`libs/base/src/config/keys.rs`（新设置项）
- `src/lang/*.rs`：按仓库规则追加新文案（`it.rs` 留空）

回归面（必须逐项确认）：

- 整屏/多显示器会话、`switch_display`、`capture_displays`、隐私模式（`CapturerMag`）、`follow_remote_window`
- 多窗口会话（`desktop_multi_window`）与标签页
- 托盘/Dock 显隐（`LSUIElement`、`setDockIconVisible`）
- 登录时的 displays 列表与主显示器选择

窗口模式关闭时，以上路径必须走原代码，不经过新分支。

---

## 6. 客户端设计（macOS 优先）

### 6.1 Reduced 启动模式

wrapper 进程不启动主窗口、托盘、服务器、连接管理器，只跑一个远程应用窗口：

- 启动检测：wrapper 的 `Contents/Resources/remote-app.json`（会话参数）或自定义 Info.plist key；Flutter `main()` 在 `runMainApp` 之前分流，Rust `core_main`/`rustdesk_core_main()` 同步跳过 tray/server（`src/flutter.rs`、`src/tray.rs`）。
- 复用 `runMultiWindow` 的单会话 UI（`main.dart:193-299`），但不经过主窗口 hub；子窗口注册/坐标同步逻辑裁剪为单窗口。
- `NSApplication.setActivationPolicy(.regular)`（Info.plist `LSUIElement=false` 或启动时设置）；关闭窗口即结束会话、退出进程。

### 6.2 Wrapper `.app` 生成

对每个远程窗口：

1. `~/Library/Application Support/FlashDesk/RemoteApps/<uuid>/<AppName>.app`，用 APFS clone（`cp -cR`）复制 `FlashDesk.app`，共享磁盘块。
2. 改写 `Info.plist`：唯一 `CFBundleIdentifier`（`com.xiashisong.flashdesk.remoteapp.<uuid>`）、`CFBundleName/CFBundleDisplayName` = 远程应用名、`LSUIElement=false`、`CFBundleIconFile` 指向生成的 icns。
3. 图标：远端 `WindowInfo.app_icon_png` → `sips` + `iconutil` 生成 icns；也可运行时 `NSApp.applicationIconImage` 兜底。
4. 写 `remote-app.json`（0600）：peer id、`connToken`（优先）或临时密码、window id、几何、应用名；helper 读取后尽快删除。
5. `open -n -a <wrapper>` 启动；主 App 记录 pid/路径，退出时清理。

风险：改 Info.plist 会破坏 bundle 签名封条。本地构建/自签名、无 quarantine 的场景通常可直接启动（本仓库就是自签名）；分发版若要求 notarization，需要实测或改为"预置一个通用 Remote Window 宿主 app + 唯一 bundle id 克隆"。这是 P0/P2 必须验证的第一风险项。

### 6.3 Flutter 页面

- 新增 `flutter/lib/desktop/pages/remote_app_page.dart`，作为 `RemotePage` 的薄包装：注入 `isRemoteAppWindow` 标志，隐藏标签栏/原工具栏，改用远程应用工具条；不改 `RemotePage` 主路径。
- **合成 display**：用 `WindowInfo` 构造一个本地 `Display(x,y,w,h,scale)` 注入 `ffiModel.displays`，复用现有 `Texture` 渲染与 `input_model` 坐标数学（`remote_page.dart:1331-1369`、`input_model.dart:2399`）。
- **窗口尺寸**：本地窗口内容区逻辑尺寸 = 远端客户区逻辑尺寸（`width/scale`）；远端 resize 时同步改窗口 frame。用户手动 resize 默认不允许（锁定原始尺寸）；全屏只是本地缩放显示。
- **原生标题栏**：`.titled` + `titlebarAppearsTransparent` + `titleVisibility=.visible`，保留 traffic lights 的原生行为（红=断开、黄=最小化、绿=全屏）；内容区下移 titlebar 高度。这样不用自绘按钮，Mission Control/Stage Manager/窗口贴边都原生。
- **工具条**：悬停右上角出现（`应用窗口` 标记 + 选窗口 / 全屏 / 整屏 / 断开），与 demo 一致。
- **整屏切换**：发送 `set_window_mode(0)`，收到主显示器几何后把窗口放大到显示器比例、内容切到多显示器画布；反向发送 `set_window_mode(window_id)`。
- **多窗口**：一个 wrapper 进程一个窗口；主 App 的窗口注册表记录所有 wrapper，Dock 右键菜单提供断开/整屏/选择窗口。
- **输入法**：复用现有键盘模式；窗口模式需回归中文输入、组合键、`Cmd` 映射（macOS 本地 ⌘ 与远端修饰键的现有映射不变）。

### 6.4 主 App → wrapper 的交接

1. 主 App 在现有连接上请求窗口列表（或连接后立即请求）。
2. 选择窗口 → 写 wrapper 配置 → 启动 helper。
3. helper 登录并进入窗口模式，回报 ready（文件/本地 socket/进程信号任选）。
4. 主 App 关闭控制会话（避免双路流），保留设备列表主窗口。

认证优先用 `connToken`；没有 token 时临时文件传密码并立即删除。需确认账号服务允许同账号并发会话（见 §10）。

### 6.5 Dock、⌘Tab、角标

- **Dock 图标/名称**：来自 wrapper bundle 的 Info.plist；`NSApp.applicationIconImage` 运行时可再校正。
- **⌘Tab**：独立 bundle 身份自动获得；同一远程应用多个窗口用不同 uuid，避免合并。
- **角标**：`NSApp.dockTile.badgeLabel` 已可用（`window_manager` 也暴露了 badge API）。**通知内容中继**另算：Linux 可监听 D-Bus `org.freedesktop.Notifications`；Windows 可实验 UIA 通知事件/`UserNotificationListener`（受打包身份限制）；macOS 远端无法通用拦截。首版只做本地角标显示，不承诺通知镜像（见 §10）。
- **Dock 右键菜单**：断开、切换到完整桌面、选择其他窗口。
- **菜单栏**：wrapper 激活时菜单栏显示远程应用名（bundle 决定）；提供"选择窗口 / 完整桌面 / 断开"菜单项。

### 6.6 客户端文件与回归面

新增：

- `flutter/lib/desktop/pages/remote_app_page.dart`、`remote_app_toolbar.dart`、`remote_window_picker.dart`
- `flutter/lib/utils/remote_app_launcher.dart`（wrapper 生成/启动/清理）
- macOS Runner 的 reduced 模式/窗口配置/角标/Dock 菜单（Swift）
- `src/flutter_ffi.rs` 的启动参数/窗口模式辅助函数（手写 Dart 桥接，遵守仓库规则）

修改（薄钩子）：

- `flutter/lib/main.dart`：reduced 模式分流
- `flutter/lib/models/model.dart`：`FFI.start` 增加 window 参数、合成 display 注入
- `flutter/lib/utils/multi_window_manager.dart`：主 App 与 wrapper 的交接
- `flutter/macos/Runner/*`、`flutter/lib/web/bridge.dart`（Web 端对应空实现）

回归面：主窗口、托盘、单/多窗口会话、标签页、显示器切换、Dock 显隐逻辑。

---

## 7. UI / 交互规范（与 demo 对应）

### 7.1 入口

- 设备卡片更多菜单：**打开应用窗口…**
- 整屏会话工具条：新增 **应用窗口** 按钮
- wrapper 窗口工具条：**选择窗口 / 全屏 / 整屏 / 断开**
- Dock 右键菜单、菜单栏 FlashDesk 状态项

### 7.2 窗口选择器

- 半透明浮层，标题"选择远程应用窗口"，副标题 = 设备名 + 系统 + 延迟
- 搜索框（按窗口标题/应用名过滤）
- 行：应用图标 + 窗口标题 + 应用名/尺寸；当前窗口标"已打开"
- 底部：整屏连接 / 刷新；说明"窗口列表实时来自被控端枚举"
- 多选（后续）：⌘ 点击多个窗口 → 多个 wrapper

### 7.3 远程应用窗口

- 本地原生标题栏：traffic lights + 远端窗口标题；尺寸锁定远端客户区
- 悬停右上角工具条：模式标记（应用窗口）+ 窗口 / 全屏 / 整屏 / 断开
- 拖拽标题栏移动；黄灯最小化到 Dock；绿灯本地全屏；红灯断开（远端应用继续运行，可设置"同时关闭远端窗口"）
- 状态：
  - 连接中：应用图标 + "正在连接 <设备>…"
  - 远端窗口关闭：居中卡片"应用已退出" + [重新选择窗口] [整屏连接]
  - 远端最小化：保留最后一帧 + 提示"远端窗口已最小化"
  - 网络断开：现有重连提示，窗口保留
  - 权限/不支持：说明原因（如 macOS 12.3 以下、Wayland 被控端）

### 7.4 整屏 ↔ 应用窗口

- 应用窗口工具条"整屏" → 同一窗口放大为完整桌面，工具条变为"应用窗口"（点击回到上次窗口）
- 整屏工具条"应用窗口" → 打开选择器；选中后原地缩小回窗口
- 切换期间显示短暂"切换中"，保留最后一帧；不重连

### 7.5 快捷键与设置

- `⌘W` 断开并关闭本地窗口（可确认）
- `⌘Q` 退出宿主（会话断开）
- `Esc` 退出本地全屏
- 设置 → 远程控制：应用窗口模式开关、输入时前置远端窗口、包含远端标题栏、锁定原始尺寸、本地缩放（100%/适应）

---

## 8. 分阶段实施

| 阶段 | 范围 | 验收 |
| --- | --- | --- |
| **P0 技术验证（macOS 回环）** | SCK 单窗口捕获 + 窗口枚举；`VideoSource::Window`；合成 display；客户端单窗口渲染 + 输入；客户区裁剪；焦点/raise | 本机同时跑 server/client，能把一个 TextEdit/Chrome 窗口作为独立会话窗口操作；拖动/缩放/关闭行为正确 |
| **P1 Windows 被控端** | WGC 窗口捕获 + 枚举 + 图标；窗口选择器 UI；resize 重建；多显示器窗口 | Windows 11 上任选 Chrome/资源管理器窗口可用；遮挡、移动、缩放正确 |
| **P2 独立身份** | wrapper `.app` 生成 + reduced 模式；Dock/⌘Tab/角标；整屏切换；主 App 交接 | 每个远程窗口独立 Dock 图标/⌘Tab；关闭/重连/切换整屏完整 |
| **P3 打磨** | 多窗口管理、IME、设置项与本地化、通知角标（能力范围内）、性能/内存 | 日常使用无明显回归；多窗口并行稳定 |
| **P4 Linux** | X11 Composite；Wayland 标注受限或 portal 方案 | X11 被控端可用；Wayland 文档化限制 |

P0 的关键验证项（按风险排序）：SCK 客户区裁剪精度、AX raise + 输入注入、窗口移动坐标校正、12.3 以下回退、bundle 克隆签名。

---

## 9. 测试计划

- **Rust 单测**：窗口几何/坐标校正纯函数；窗口过滤规则（cloaked/tool window/无标题）；合成 DisplayInfo 的 scale 换算。捕获本身不进 CI（无显示环境）。
- **Dart 测试**：`flutter/test/` 下测合成 display 的尺寸/输入映射；窗口 picker 过滤逻辑。
- **手工矩阵**：macOS 12.3/13/14/15 被控端 × macOS 本地；Windows 10 1903+/11 被控端；X11；Wayland（预期不支持）。
- **回归**：整屏会话、显示器切换、隐私模式、多窗口、托盘/Dock、登录。
- **CI**：`cargo test --workspace` 默认特性；`flutter test`；不新增测试基础设施。

---

## 10. 风险与开放问题

1. **账号/服务端并发**：每个 wrapper 一条独立会话，需要确认 Xia 账号服务与 hbbs 允许同账号多连接、被控端是否自动接受（否则每个窗口弹一次确认）。若不允许，退化方案是单进程多窗口（一个 Dock 磁贴）。
2. **wrapper 签名**：改 Info.plist 破坏签名封条；自签名/本地构建通常可运行，notarized 分发需实测。备选：预置通用宿主 app + 运行时图标/标题（名称可能仍是"FlashDesk Remote"）。
3. **通知角标**：本地角标能力有，远端通知镜像没有通用方案；macOS 被控端基本不可行，Windows 受打包身份限制，Linux 可做 D-Bus 监听。首版明确不承诺。
4. **焦点**：全局注入要求 raise，可能打扰被控端本人使用；`CGEventPostToPid`/窗口消息注入需要逐应用验证（Chrome/Electron、UWP、游戏）。
5. **Wayland 被控端**：窗口无全局坐标 + portal 选择器需要现场操作；首版不支持，文档标注。
6. **最小化/遮挡/受保护内容**：WGC/SCK 对最小化窗口通常停帧；DRM/受保护内容黑屏；需产品提示。
7. **窗口客户区裁剪**：macOS 自绘标题栏/工具栏应用 inset 不固定；需要 AX 或按应用白名单，失败回退"包含远端标题栏"模式。
8. **多进程成本**：每个 wrapper 约 150–250MB（Flutter + Rust），N 个窗口 N 条流；需要主 App 的窗口管理/清理。
9. **协议兼容**：能力位 + 新字段；老版本必须完全走旧路径。
10. **本地窗口身份细节**：同一 remote app 多窗口的 bundle id 唯一性、Dock 合并、菜单栏名称、卸载清理；P2 验证。

---

## 11. 参考

- Xpra seamless：<https://xpra-org.github.io/xpra/Usage/Seamless.html>
- WSLg：<https://github.com/microsoft/wslg>
- FreeRDP（RAIL 客户端实现）：<https://github.com/FreeRDP/FreeRDP>（`client/X11/xf_rail.*`、`client/SDL/SDL3/sdl_rail.*`）
- waypipe：<https://gitlab.freedesktop.org/mstoeckl/waypipe>
- Chrome App Shim：<https://github.com/chromium/chromium/tree/main/chrome/app_shim>
- ScreenCaptureKit `desktopIndependentWindow`：<https://developer.apple.com/documentation/screencapturekit/sccontentfilter/init(desktopindependentwindow:)>
- Windows Graphics Capture：<https://learn.microsoft.com/en-us/uwp/api/windows.graphics.capture.graphicscaptureitem>
- XQuartz：<https://www.xquartz.org/>
- RustDesk 多窗口 PR：<https://github.com/rustdesk/rustdesk/pull/16962>

---

## 12. 演示说明

- 打开 `docs/remote-app/demo.html`（或在本目录起一个静态服务）。
- 可操作：拖动标题栏、红黄绿按钮、悬停右上角工具条、Dock 图标、窗口选择器、⌘⇥ 切换器、通知角标、整屏 ↔ 应用窗口切换、断开/重连。
- 演示是交互原型，不代表真实串流；通知/角标为概念效果。

---

## 13. P0 实现状态（macOS 被控端）

### 13.1 已落地

| 位置 | 内容 |
| --- | --- |
| `libs/base/protos/message.proto` | `WindowInfo` / `WindowList` / `WindowModeRequest` / `WindowMode`；`Misc` 新增 42–46 |
| `src/platform/macos/window_capture.rs` | SCK 枚举（layer 0、在屏、非自身进程、≥80×60）；`SCContentFilter initWithDesktopIndependentWindow` + `SCScreenshotManager` 抓帧；每帧用 `CGWindowListCopyWindowInfo` 读实时几何；`activate_app` 经主队列激活目标应用 |
| `src/server/video_service.rs` | `VideoSource::Window` + `window{id}` 服务；窗口帧统一按合成 display 0 发送；不支持的分支（显示器切换消息、分辨率列表）显式返回 |
| `src/server/connection.rs` | 窗口列表/进入/退出窗口模式；合成 `DisplayInfo`（点位尺寸、scale=1）；鼠标全局坐标 → 实时窗口坐标映射，按下时激活应用；窗口模式期间忽略显示器切换、CaptureDisplays 与分辨率修改 |
| `libs/scrap` | `Frame` 支持无 IOSurface 的 BGRA 帧；`PixelBuffer::from_bgra` |
| Flutter | 工具栏「Window mode」按钮（仅 macOS 对端）；窗口选择器；`window_mode` 事件驱动按钮状态；进入时记住原显示器、退出恢复，兼容多 UI 会话；退出后服务端重发真实显示器列表 |
| Web | `bridge.dart` 三个空实现（Web 端不启用窗口模式） |

### 13.2 本机验证

- 探针（临时示例，验证后已删除）：枚举到 10–11 个在屏窗口；捕获 Chrome 1512×859，方向与内容正确；捕获系统设置窗口 740×623，确认包含系统标题栏与红绿灯；静态窗口下 `would_block_if_equal` 正常去重（10 帧仅 1 帧输出）。
- `flutter analyze`（改动文件）通过；`cargo check --release --features hwcodec,flutter,unix-file-copy-paste,screencapturekit` 通过；完整构建产出 `FlashDesk.app` 并已安装。
- **交互式端到端回环（进入窗口模式 → 单窗口画面 → 输入 → 退出）尚未执行**：同机回环时注入事件会落到本机前台窗口，键盘可能回环；且验收要求在被控端与主控端各有一台设备/一个空闲桌面。当前账号版设备列表中的 Windows/iOS 设备均离线。

### 13.3 已知限制

- 仅 macOS 被控端；Windows/Linux 返回空窗口列表，进入窗口模式无效。抓帧依赖 `SCScreenshotManager`（macOS 14+），macOS 12.3–13 需改用 `SCStream` 取帧。
- 捕获分辨率为窗口点位尺寸（1x），Retina 客户端上显示偏软；窗口缩放后输出仍为进入时尺寸（画面拉伸）。
- 抓帧包含系统标题栏与红绿灯（实测系统设置窗口 740×623 完整包含），客户区裁剪未实现（见 §10.7）；红绿灯点击经注入生效但本地无原生标题栏。
- 被控窗口关闭后视频源报错，客户端停留在最后一帧；不自动退出窗口模式或提示。
- 滚轮、触控板、相对移动事件不做坐标映射（依赖当前光标位置）。
- 窗口选择器与工具条按钮文案暂为英文硬编码，未接入 `src/lang` 本地化。
- 同一台机器回环测试时注入输入会落到本机前台窗口，键盘事件可能形成回环；端到端输入验证需要第二台设备。


