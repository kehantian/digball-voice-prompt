# 挖球助手 (DigBall)

线下游戏「蒙眼挖球」的陪玩小工具：一屏四个大按钮 **左 / 右 / 正好 / 没球**，手指一按下就立刻用中文语音读出来；再按会打断上一句。

A tiny one-screen iPhone app: four big Liquid Glass buttons (left / right / just right / no ball). The cue is spoken in Chinese the moment a finger touches a button; a new press interrupts the previous cue.

- iPhone、竖屏、最低 iOS 26.0（Liquid Glass），SwiftUI + AVFoundation，无第三方依赖。
- 语音用系统 `AVSpeechSynthesizer`（zh-CN）预先合成，`AVAudioEngine` 播放；音频会话为 `.playback`（预期静音拨片打开时也出声）。
- 只通过 TestFlight 内部测试分发，不上架 App Store；仓库里没有签名、上传或任何密钥。

## 为什么几乎零延迟 / Why near-zero latency

目标：从**按下**到出声之间没有任何可以省掉的等待。

1. **预渲染 PCM，常驻内存**：界面出现后用 `AVSpeechSynthesizer.write(_:toBufferCallback:)` 把四个词各合成一次，拼成每词一个 `AVAudioPCMBuffer`，并裁掉开头的静音。按下时不再做任何语音合成。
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

- `DigBallTests`：用 `MockSpeechEngine` 验证每次按下都是「先 stop 再 play(cue)」、四个词及其文本/标识符，纯 Swift 的开头静音检测（`PCM.leadingSilenceCount`），以及单次触摸防重放（`TouchGuard`）。作为单元测试宿主时 App 使用静音引擎。
- `DigBallUITests`：以启动参数 `-uiTesting` 启动（不发声，并显示一个 `lastSpoken` 标签），依次点四个按钮并校验。正常启动时没有这个标签。另有两个截图测试以 `-silentAudio` 启动（真实界面、不发声），确认四个按钮可见后分别在浅色/深色外观下截图，作为附件 `simulator-screen` / `dark-simulator-screen` 保存。

## CI

`.github/workflows/ios-ci.yml` 在 GitHub Actions 的 `xcode-27` runner 上生成工程、构建、跑单元测试和 UI 冒烟测试，再用 `xcresulttool export attachments` + `ci/pick_attachment.py` 从 UI 测试结果里导出截图，上传 `screen.png`（浅色）和 `screen-dark.png`（深色）以及 `.xcresult`。CI 只能验证能编译、能启动、按钮可见可点；**真实音频引擎的启动路径在 CI 上不会运行**（测试都用静音引擎）。

## 未验证 / UNVERIFIED（需要真机确认）

- **真机上按下到出声的实际延迟**（未测量；建议用慢动作录像或录音对比触屏声与语音起点）。
- 实际是否出声、读音是否正确（预渲染路径和 TTS 兜底路径都要听）。
- 设备上是否有 zh-CN 语音（没有时退回任意 zh 语音，再退回系统默认语音）。
- 静音拨片打开时是否仍然出声。
- 一次点按是否恰好播放一次、滑出再滑回是否确实不重播；VoiceOver 激活是否恰好播放一次。
- 真实音频路径下首帧是否立即出现（CI 截图用的是静音引擎）。
- 预渲染是否真的生效：看 Xcode 控制台的 `Pre-rendered …` 日志；若合成器没有送出结束缓冲，会一直停留在 TTS 兜底而界面上看不出来。
- 来电/闹钟打断、插拔耳机或切换蓝牙后引擎是否自动恢复。
