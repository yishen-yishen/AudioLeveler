# AudioLeveler

[简体中文](README.md) · English

AudioLeveler is a macOS menu bar app that automatically adjusts playback loudness across apps. It smooths out volume jumps between videos, music, and podcasts and can make quiet dialogue easier to hear.

Requires macOS 14.4 or later. AudioLeveler works with the default stereo output and needs no virtual audio device or extra driver. Some multichannel devices and unusual channel layouts may be incompatible. The app interface is in Chinese.

## What AudioLeveler does

- **Switch between videos.** During a silent gap on the same output, AudioLeveler keeps the previous gain. The next clip starts with that gain and gradually adapts to its own loudness.
- **Hear dialogue more clearly.** Dynamic compression brings loud scenes and quiet speech closer together. A peak limiter catches sudden spikes.
- **Start before playback.** Enable leveling at login or with a shortcut. When the first audio arrives, processing starts automatically.

AudioLeveler adjusts the combined system mix. Apps playing at the same time share one gain setting.

### [▶ Watch the 29-second demo with sound (MP4)](Promo/AudioLeveler.mp4)

Keep your volume fixed and compare the same podcast, sports commentary, and online lesson before and after leveling. The demo uses simulated audio in Chinese. Results vary with the source and settings.

## Reading the menu bar panel

| Waiting for playback | Leveling in progress |
| :---: | :---: |
| <img src="Promo/waiting.png" width="340" alt="Leveling enabled, waiting for the first audio buffer"> | <img src="Promo/panel.png" width="340" alt="Short-term loudness changes from −28.0 to −19.6 LUFS"> |

**Left** — Dashes mean there are no readings yet. Leave the switch on and start playback.

**Right** — Blue shows input loudness and teal shows output. The vertical mark is the target. In this offline test-tone example, the app adds **8.4 dB** of gain, bringing the output to **−19.6 LUFS**. The target guides gradual adjustments, so the reading can vary around it.

## Choose a sound

| Mode | Best for |
| --- | --- |
| Gentle (轻度) | Music. Keeps more of the original dynamics with compression off. |
| Standard (标准) | Everyday listening. Reduces volume jumps between videos and podcasts. |
| Strong (强力) | Late-night viewing. Narrows the gap between quiet dialogue and loud scenes. |

The target ranges from −30 to −12 LUFS. Values closer to zero generally sound louder. If background noise becomes too prominent, limit the maximum boost under Settings → General → Auto Gain (设置 → 通用 → 自动增益).

## Get started

1. Quit any older copy and double-click `AudioLeveler-0.0.1-beta.dmg`. Drag AudioLeveler on the left onto Applications on the right. Once copying finishes, eject the disk image and launch AudioLeveler from Applications.
2. Leveling is off on first launch. You can enable it before starting playback.
3. Click the waveform icon in the menu bar and turn on the switch at the top right. Allow system audio recording when macOS asks.
4. Start with Standard (标准) and the default target of **−18 LUFS**. Turn off the switch or quit the app to return to normal playback.

The current trial build is ad hoc signed and has not been notarized by Apple. macOS may block it from opening or ask for permission again after an update.

## Shortcuts and menu bar

Under Settings → General → Global Shortcuts (设置 → 通用 → 全局快捷键), record separate shortcuts to start (启动均衡) and stop (停止均衡) leveling. Press Esc to cancel or Delete to clear a binding. Shortcuts work across apps while AudioLeveler is running. A brief notification confirms the result.

Under Settings → General → Startup (设置 → 通用 → 启动), you can launch at login, restore the previous state, or hide the menu bar icon. **If the icon is hidden**, reopen AudioLeveler from Finder or Spotlight to return to Settings.

## Troubleshooting and privacy

- **No permission prompt or startup failed?** Open system audio recording permissions from Settings → General → Privacy (设置 → 通用 → 隐私). Allow AudioLeveler, then click Retry (重试) in the panel.
- **Silence or echo after switching devices?** Turn off leveling or quit the app. Check that the default output plays normally before trying again. If the issue persists, try a stereo output.
- **Reporting a problem?** Audio is processed locally in real time. AudioLeveler never saves or uploads it. Use Settings → Diagnostics → Copy Diagnostic Summary (设置 → 诊断 → 复制诊断摘要). Full screenshots can expose device identifiers.

[Contact the author](mailto:yishen@mdashen.com)

---

## For developers

Open `AudioLeveler.xcodeproj` in Xcode with the macOS 14.4 SDK or later. Select the `AudioLeveler` scheme and **My Mac**.

SwiftUI and AppKit controls live in `AudioLeveler/App`. The Swift code in `AudioLeveler/Audio` manages the Core Audio Process Tap and private aggregate device. A single IOProc routes stereo samples through the C++17 processor in `AudioDSP/src` for loudness measurement, gain, compression, and limiting.

### Build and test

Run from the repository root.

```sh
xcodebuild -project AudioLeveler.xcodeproj -scheme AudioLeveler -configuration Debug -destination 'platform=macOS' -derivedDataPath ./build build test
sh Tests/offline.sh
```

The offline suite uses synthetic signals. For system audio permissions, output changes, and playback recovery after quitting, follow the [hardware test plan](docs/TEST_PLAN.md) on a Mac.

### Build a universal DMG

```sh
xcodebuild -project AudioLeveler.xcodeproj -scheme AudioLeveler -configuration Release -destination 'generic/platform=macOS' -derivedDataPath ./build ONLY_ACTIVE_ARCH=NO 'ARCHS=arm64 x86_64' build
sh Tools/package.sh
```

The script uses Finder to arrange the installer icons and writes the DMG to `build/dist/`. Allow Finder automation if prompted. See the [architecture](docs/ARCHITECTURE.md) and [technical decisions](docs/DECISIONS.md) for details.
