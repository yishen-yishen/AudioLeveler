# AudioLeveler

简体中文 · [English](README.en.md)

AudioLeveler 是一款 macOS 菜单栏应用，可自动调节系统播放声音的响度。切换视频、音乐和播客时，它能减小音量落差，也能让电影里较轻的对白更容易听清。

支持 macOS 14.4 及以上版本，处理当前默认输出的立体声音频。无需安装虚拟声卡或额外驱动。部分多声道或特殊布局的设备可能无法启用。

## 主要功能

- **连续看视频**　同一输出设备上，两段视频之间静音时会保留上一段的增益。下一段从这个增益开始播放，再根据新内容逐渐调整。
- **听清对白**　动态压缩可以缩小对白和响亮场景的音量差，峰值限幅会压住突发尖峰。
- **先启用，后播放**　可以登录后自动恢复均衡，也可以用快捷键启用。暂时没有声音时，应用会等待播放。

AudioLeveler 调节的是系统混合后的声音。多个应用同时播放时，共用同一份增益。

### [▶ 观看 29 秒介绍视频，建议打开声音（MP4）](Promo/AudioLeveler.mp4)

保持播放音量不变，听听同一段播客、赛事解说和网课在均衡前后的差别。视频为模拟试听，实际效果取决于音源和设置。

## 运行截图与读数说明

| 等待播放 | 运行中 |
| :---: | :---: |
| <img src="Promo/waiting.png" width="340" alt="均衡已启用，等待播放声音，响度暂无读数"> | <img src="Promo/panel.png" width="340" alt="运行中，短时响度从 −28.0 调整到 −19.6 LUFS"> |

**左图**　开关已打开，横线表示暂无读数。直接播放音频即可，无需再次启用。

**右图**　蓝色代表输入，青色代表输出，竖线标出目标响度。图中的离线测试音输入为 −28.0 LUFS，应用增加了 **8.4 dB** 增益，输出达到 **−19.6 LUFS**。均衡会逐渐调整，读数会在目标附近变化。

## 调到合适的响度

| 模式 | 适用场景 |
| --- | --- |
| 轻度 | 听音乐，保留更多强弱变化，关闭动态压缩 |
| 标准 | 日常看视频、听播客，减小不同内容之间的音量差 |
| 强力 | 夜间观影，进一步缩小对白和响亮片段之间的差距 |

目标响度可在 −30 到 −12 LUFS 之间调节。数值越接近 0，声音通常越响。如果安静片段的背景声被放大，可在「设置 → 通用 → 自动增益」中限制最大增益。

## 安装与首次使用

1. 退出旧版，双击打开下载的 `AudioLeveler-0.0.1-beta.dmg`。将左侧的 AudioLeveler 拖到右侧的「应用程序」文件夹。复制完成后推出磁盘映像，从「应用程序」打开新版本。
2. 首次打开时均衡默认关闭。可以先启用均衡，再播放一段熟悉的音频。
3. 点击菜单栏的波形图标，打开面板右上角的开关。首次启用时，请允许 macOS 提示的系统音频录制权限。
4. 从「标准」和默认目标 **−18 LUFS** 开始试听。关闭开关或退出应用即可恢复原声。

当前试用版使用临时签名，未经 Apple 公证。macOS 可能阻止打开，更新后也可能要求重新授权。

## 快捷键与菜单栏

在「设置 → 通用 → 全局快捷键」中，分别为「启动均衡」和「停止均衡」录制组合键。按 Esc 取消录制，按 Delete 清除绑定。应用运行时，快捷键在其他应用中也可用，操作后会显示短暂提示。

在「设置 → 通用 → 启动」中可选择登录时打开、恢复上次启用状态或隐藏菜单栏图标。**图标隐藏后**，从访达或 Spotlight 再次打开 AudioLeveler 即可回到设置。

## 故障排查与隐私

- **启用失败或没有授权提示**　从「设置 → 通用 → 隐私」打开系统音频录制权限，确认已允许 AudioLeveler，再返回面板点击「重试」。
- **切换设备后无声或有回声**　先停用均衡或退出应用。确认默认输出能正常播放后再启用。如果问题持续，请换用立体声输出设备。
- **反馈问题**　音频只在本机实时处理，不保存或上传。请使用「设置 → 诊断 → 复制诊断摘要」，避免分享含设备标识的完整截图。

[联系作者](mailto:yishen@mdashen.com)

---

## 开发者指南

使用带有 macOS 14.4 或更高版本 SDK 的 Xcode 打开 `AudioLeveler.xcodeproj`，选择 `AudioLeveler` 方案和 **My Mac**。

`AudioLeveler/App` 包含 SwiftUI 和 AppKit 界面。`AudioLeveler/Audio` 管理 Core Audio Process Tap 和私有聚合设备。单个 IOProc 将立体声样本交给 `AudioDSP/src` 中的 C++17 处理器，依次完成响度测量、增益调整、动态压缩和限幅。

### 构建和测试

在项目根目录运行以下命令。

```sh
xcodebuild -project AudioLeveler.xcodeproj -scheme AudioLeveler -configuration Debug -destination 'platform=macOS' -derivedDataPath ./build build test
sh Tests/offline.sh
```

离线测试使用合成信号。系统音频授权、输出设备切换和退出后恢复原声需要在 Mac 上按[测试计划](docs/TEST_PLAN.md)实测。

### 打包通用版 DMG

```sh
xcodebuild -project AudioLeveler.xcodeproj -scheme AudioLeveler -configuration Release -destination 'generic/platform=macOS' -derivedDataPath ./build ONLY_ACTIVE_ARCH=NO 'ARCHS=arm64 x86_64' build
sh Tools/package.sh
```

脚本使用访达排列安装图标，生成的 DMG 位于 `build/dist/`。如系统提示，请允许自动控制访达。更多细节见[架构说明](docs/ARCHITECTURE.md)和[技术决策](docs/DECISIONS.md)。
