# 挖球助手 (DigBall)

线下游戏「蒙眼挖球」的陪玩小工具：一屏四个大按钮 **左 / 右 / 正好 / 没球**，手指一按下就立刻用中文语音读出来；再按会打断上一句。

A tiny one-screen iPhone app: four big Liquid Glass buttons (left / right / just right / no ball). The cue is spoken in Chinese the moment a finger touches a button; a new press interrupts the previous cue.

- iPhone、竖屏、最低 iOS 26.0（Liquid Glass），SwiftUI + AVFoundation，无第三方依赖。
- 语音用系统 `AVSpeechSynthesizer`（zh-CN）预先合成，`AVAudioEngine` 播放；音频会话为 `.playback`（预期静音拨片打开时也出声）。
- 只通过 TestFlight 内部测试分发，不上架 App Store；仓库里没有签名、上传或任何密钥。

## 为什么几乎零延迟 / Why near-zero latency

目标：从**按下**到出声之间没有任何可以省掉的等待。

1. **预渲染 PCM，常驻内存**：启动时用 `AVSpeechSynthesizer.write(_:toBufferCallback:)` 把四个词各合成一次，拼成每词一个 `AVAudioPCMBuffer`，并裁掉开头的静音。按下时不再做任何语音合成。
2. **引擎一直在跑**：单个长驻的 `AVAudioEngine` + `AVAudioPlayerNode`，音频会话在启动时就激活。第一个词渲染完（才知道音频格式）就连接节点并启动引擎，之后不再停；被打断、换路由或配置变化后自动重启。
3. **小 IO 缓冲**：`setPreferredIOBufferDuration(0.005)`，硬件缓冲约 5 ms（系统可能给出略大的值）。
4. **按下即触发**：自定义 `ButtonStyle` 在 `configuration.isPressed` 变为 true（touch-down）时播放，而不是抬手时；按住不会重复播放（抬手动作本身不播放）。VoiceOver 等辅助功能通过 accessibility action 播放。
5. **按下路径全同步**：主线程上直接 `playerNode.stop()` → `scheduleBuffer` → `play()`，没有 `Task`、异步跳转、动画或防抖。
6. **兜底**：启动后缓冲还没渲染好的那一瞬间，或某个词渲染失败时，退回直接 `AVSpeechSynthesizer.speak`（已预热），保证不会没声音，只是这种情况下会有合成延迟。

## 本地生成工程 / Generate the project

仓库只提交 `project.yml`，`.xcodeproj` 由 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 生成：

```sh
brew install xcodegen && xcodegen generate
open DigBall.xcodeproj
```

## 测试 / Tests

- `DigBallTests`：用 `MockSpeechEngine` 验证每次按下都是「先 stop 再 play(cue)」、四个词及其文本/标识符，以及纯 Swift 的开头静音检测（`PCM.leadingSilenceCount`）。作为单元测试宿主时 App 使用静音引擎。
- `DigBallUITests`：以启动参数 `-uiTesting` 启动（不发声，并显示一个 `lastSpoken` 标签），依次点四个按钮并校验。正常启动时没有这个标签。

## CI

`.github/workflows/ios-ci.yml` 在 GitHub Actions 的 `xcode-27` runner 上生成工程、构建、跑单元测试和 UI 冒烟测试，并把模拟器截图 `screen.png` 作为 artifact 上传。CI 只能验证能编译、能启动、按钮可点。

## 未验证 / UNVERIFIED（需要真机确认）

- **真机上按下到出声的实际延迟**（未测量；建议用慢动作录像或录音对比触屏声与语音起点）。
- 实际是否出声、读音是否正确（预渲染路径和 TTS 兜底路径都要听）。
- 设备上是否有 zh-CN 语音（没有时退回任意 zh 语音，再退回系统默认语音）。
- 静音拨片打开时是否仍然出声。
- 一次点按是否恰好播放一次（手指滑出按钮再滑回可能会重新触发，需真机确认）；VoiceOver 激活是否恰好播放一次。
- 预渲染是否真的生效：看 Xcode 控制台的 `Pre-rendered …` 日志；若合成器没有送出结束缓冲，会一直停留在 TTS 兜底而界面上看不出来。
- 来电/闹钟打断、插拔耳机或切换蓝牙后引擎是否自动恢复。
