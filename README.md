# 挖球提示 (DigBall)

线下游戏「蒙眼挖球」的陪玩小工具：一屏四个大按钮 **左 / 右 / 正好 / 没球**，点一下立刻用中文语音读出来；连点会打断上一句。

A tiny one-screen iPhone app: four big Liquid Glass buttons (left / right / just right / no ball). Tap one and it is spoken immediately in Chinese; a new tap interrupts the previous cue.

- iPhone、竖屏、最低 iOS 26.0（Liquid Glass），SwiftUI + AVFoundation，无第三方依赖。
- 语音用系统 `AVSpeechSynthesizer`（zh-CN），静音拨片打开时也会出声。

## 本地生成工程 / Generate the project

仓库只提交 `project.yml`，`.xcodeproj` 由 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 生成：

```sh
brew install xcodegen && xcodegen generate
open DigBall.xcodeproj
```

## 测试 / Tests

- `DigBallTests`：用 `MockSpeechEngine` 验证每次点击都是「先 stop 再 speak」。
- `DigBallUITests`：以启动参数 `-uiTesting` 启动（不发声，并显示一个 `lastSpoken` 标签），依次点四个按钮并校验。正常启动时没有这个标签。

## CI

`.github/workflows/ios-ci.yml` 在 GitHub Actions 的 `xcode-27` runner 上生成工程、构建、跑单元测试和 UI 冒烟测试，并把模拟器截图 `screen.png` 作为 artifact 上传。CI 只能验证能编译、能启动、按钮可点；真实的声音、读音和延迟需要在真机上确认。
