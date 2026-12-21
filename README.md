# 挖球助手 (DigBall)

线下游戏「蒙眼挖球」的陪玩小工具：一屏五个大按钮（↑ / ← / → / 空 / ●），手指一按下就立刻用中文语音分别读出 **起 / 左 / 右 / 没球 / 白球**；再按会打断上一句。

A tiny one-screen iPhone app: five big Liquid Glass buttons (left / right / just right / no ball / white ball). The cue is spoken in Chinese the moment a finger touches a button; a new press interrupts the previous cue.

## 界面 / Screen

- 顶部大标题「挖球助手」，下面一个 Liquid Glass 小胶囊显示音频状态（无障碍标识 `audio.status`）：
  - `准备中 n/5`（沙漏）：正在预渲染，已就绪的词走零延迟路径，其余临时用 TTS 兜底；
  - `已就绪 5/5`（对勾）：五个词都已预渲染、音频引擎在运行；
  - `回退语音`（三角感叹号）：有词渲染失败、没有可用输出、引擎启动失败或 10 秒内没渲染完，部分或全部按下会用实时 TTS（有合成延迟）；
  - `静音测试`（静音喇叭）：UI 测试 / 单元测试宿主用的静音引擎，永远不发声。
  状态只由音频引擎在后台回调里更新，按下路径不读也不写它。
- 按钮居中排成 1/2/2 的网格，最宽 420 pt、每个 112 pt 高，四周留白，不铺满屏幕：
  - 第一行（横跨两列）：「起」，只显示粗体向上箭头 `arrow.up`；
  - 第二行：「左」只显示向左箭头 `arrow.left` ｜「右」只显示向右箭头 `arrow.right`；
  - 第三行：「没球」只显示文字「空」｜「白球」只显示一个白色圆点 `circle.fill`（紫色玻璃：浅色底配白点看不清，石板灰已给了「没球」）。
  图标约 44 pt 粗体白色、文字 40 pt 粗体圆体，都不带其他文字。按钮显示的内容（`Cue.display`）和读出来的词（`Cue.spokenText`）互相独立；读音仍是 左 / 右 / 起 / 没球 / 白球，并且作为每个按钮的无障碍标签（VoiceOver 读的就是这个词）。
- 浅色/深色外观各有一套明确的渐变背景，从不出现白底；动态字体最大到 accessibility2，不需要滚动。
- App 图标：`DigBall/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`（1024×1024、RGB、无 alpha，单尺寸，深色/着色变体由系统生成）。

- iPhone、竖屏、最低 iOS 26.0（Liquid Glass），SwiftUI + AVFoundation，无第三方依赖。
- 语音用系统 `AVSpeechSynthesizer`（zh-CN）预先合成，`AVAudioEngine` 播放；音频会话为 `.playback`（预期静音拨片打开时也出声）。
- 只通过 TestFlight 内部测试分发，不上架 App Store；仓库里没有签名、上传或任何密钥。

## 为什么几乎零延迟 / Why near-zero latency

目标：从**按下**到出声之间没有任何可以省掉的等待。

1. **预渲染 PCM，常驻内存**：界面出现后用 `AVSpeechSynthesizer.write(_:toBufferCallback:)` 把五个词各合成一次，拼成每词一个 `AVAudioPCMBuffer`，并裁掉开头的静音。按下时不再做任何语音合成。
2. **引擎一直在跑**：单个长驻的 `AVAudioEngine` + `AVAudioPlayerNode`，音频会话在界面出现后于后台线程激活（不阻塞首帧）。第一个词渲染完（才知道音频格式）就连接节点并启动引擎，之后不再停；被打断、换路由或配置变化后自动重启。
3. **小 IO 缓冲**：`setPreferredIOBufferDuration(0.005)`，硬件缓冲约 5 ms（系统可能给出略大的值）。
4. **按下即触发**：每个按钮上挂一个 `DragGesture(minimumDistance: 0)`，手指落下的第一个事件就同步播放，而不是抬手时；`TouchGuard` 保证同一次触摸只播一次（按住、滑出再滑回都不会重播），手势结束或被取消时由 `@GestureState` 复位。VoiceOver 等辅助功能通过默认 accessibility action（`.default`）播放一次。
5. **按下路径全同步**：主线程上直接 `playerNode.stop()` → `scheduleBuffer` → `play()`，没有 `Task`、异步跳转、动画或防抖。
6. **不阻塞启动**：`App.init` 里不碰任何音频 API；`prepare()` 在界面 `onAppear` 后才开始，可能阻塞的音频会话调用放在后台队列。
7. **兜底**：启动后缓冲还没渲染好的那一瞬间，或某个词渲染失败时，退回直接 `AVSpeechSynthesizer.speak`（已预热），保证不会没声音，只是这种情况下会有合成延迟。

## 本地生成工程 / Generate the project

仓库只提交 `project.yml`，`.xcodeproj` 由 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 生成：

```sh
brew install xcodegen && xcodegen generate
open DigBall.xcodeproj
```

## 测试 / Tests

- `DigBallTests`：用 `MockSpeechEngine` 验证每次按下都是「先 stop 再 play(cue)」、五个词的读音/标识符（含 `cue.whiteBall`）和各自显示的图标或文字（只有「没球」显示文字「空」），状态镜像（初始状态、转发变化、`play` 不改状态、静音引擎报 `静音测试`），`AudioStatus.derive` 的规则、文案和图标，纯 Swift 的开头静音检测（`PCM.leadingSilenceCount`），以及单次触摸防重放（`TouchGuard`）。作为单元测试宿主时 App 使用静音引擎。
- `DigBallUITests`：
  - 以启动参数 `-uiTesting` 启动（不发声，并在底部显示一个 `lastSpoken` 标签），确认标题和 `audio.status`（标签 `音频状态：静音测试`）存在、五个按钮的无障碍标签等于读音，按屏幕顺序依次点五个按钮并校验 `lastSpoken`，再点一次「左」。正常启动时没有这个标签。
  - 三个截图测试以 `-silentAudio` 启动（真实界面、不发声），检查标题、状态胶囊和五个按钮都在、按钮可点、按钮的无障碍标签等于读音，并做布局断言（都在窗口内、按钮至少 100 pt 高且离左右边至少 16 pt、标题在状态上方、状态在按钮上方、按钮区不超过屏高 75%；「起」在「左」「右」上方，「左」「右」同一行，「没球」「白球」在其下方且同一行），然后截图：浅色 `simulator-screen`、深色 `dark-simulator-screen`、最大无障碍字号 `ax-simulator-screen`。
  - `testHomeScreen`：回到主屏截一张 `home-screen` 方便看图标，不做断言（图标可能在第二页）。

## CI

`.github/workflows/ios-ci.yml` 在 GitHub Actions 的 `xcode-27` runner 上先用 `ci/check_icon.py` 检查图标 PNG（1024×1024、8 位 RGB、无 alpha/tRNS），再生成工程、构建（日志存为 `build.log`），并校验产物里的图标：`Assets.car` 存在、`Info.plist` 的 `CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName` 为 `AppIcon`、`assetutil --info` 里有 `AppIcon`、构建日志里没有图标相关的 warning/error（这些是硬性检查；包里没有散落的 `AppIcon*.png` 只给警告）。然后跑单元测试和 UI 冒烟测试，再用 `xcresulttool export attachments` + `ci/pick_attachment.py` 从 UI 测试结果里导出截图，上传 `screen.png`（浅色）、`screen-dark.png`（深色）、`screen-ax.png`（最大字号）、`screen-home.png`（主屏，尽力而为）以及 `.xcresult`。CI 只能验证能编译、能启动、按钮可见可点；**真实音频引擎的启动路径在 CI 上不会运行**（测试都用静音引擎）。

## 未验证 / UNVERIFIED（需要真机确认）

- **真机上按下到出声的实际延迟**（未测量；建议用慢动作录像或录音对比触屏声与语音起点）。
- 实际是否出声、读音是否正确（预渲染路径和 TTS 兜底路径都要听）。
- 设备上是否有 zh-CN 语音（没有时退回任意 zh 语音，再退回系统默认语音）。
- 静音拨片打开时是否仍然出声。
- 一次点按是否恰好播放一次、滑出再滑回是否确实不重播；VoiceOver 激活是否恰好播放一次。
- 真实音频路径下首帧是否立即出现（CI 截图用的是静音引擎）。
- 预渲染是否真的生效：看状态胶囊是否在几秒内从 `准备中 0/5` 变成 `已就绪 5/5`，并对照 Xcode 控制台的 `Pre-rendered …` 日志；若合成器没有送出结束缓冲，10 秒后会显示 `回退语音`。
- **状态胶囊在真机上的实际变化**（CI 只用静音引擎，只见过 `静音测试`）：10 秒超时是否合适、慢设备上先显示 `回退语音` 再变 `已就绪` 的情况、断开/恢复音频路由后是否回到 `已就绪`。
- 「白球」的读音是否正确。
- 箭头/圆点/「空」在真机上的大小和观感，以及 VoiceOver 在纯图标按钮上是否读出 左 / 右 / 起 / 白球。
- 主屏上的图标外观（含系统生成的深色/着色变体）；CI 只验证了图标被编译进包里。
- 最小屏幕（iPhone SE / 16e）上的布局：CI 用的是第一个可用的 iPhone 模拟器；`-UIPreferredContentSizeCategoryName` 若被忽略，`screen-ax.png` 并不能证明大字号可用，需要肉眼看。
- 来电/闹钟打断、插拔耳机或切换蓝牙后引擎是否自动恢复。
