# AudioLeveler — macOS 全局自动响度均衡技术与实现方案

- 文档版本：v1.0
- 日期：2026-12-12
- 使用对象：Codex / macOS 原生开发人员
- 项目暂定名：AudioLeveler（可更名）
- 目标平台：macOS 26，Apple Silicon 优先；Deployment Target 暂定 macOS 14.4，旧系统兼容性需单独验收
- 交付形态：独立安装的原生菜单栏 `.app`，个人使用优先，不依赖第三方虚拟声卡

> 本文为开发规格，不是已经运行验证的代码。Apple API 与参考实现已做资料核对，但实际 SDK 签名、权限行为、音频设备兼容性及延迟必须在目标 Mac 上验证。本文中的数值属于初始设计参数或验收目标，不是实测数据。

## 1. 项目背景与目标

用户在电脑上观看网页视频、使用播放器或其他 App 时，经常遇到同样的系统音量下，不同内容的听感响度差距过大的问题。尤其是同一网站的不同视频，单纯的按应用音量管理无法解决。

目标是在不修改媒体文件、不依赖浏览器插件、不频繁手动调整系统音量的情况下，对当前默认输出设备的普通系统播放音频做实时响度控制：较响内容自动衰减，较轻内容缓慢增益，突然出现的峰值受到保护，同时尽量保留自然声音动态。

### 1.1 MVP 功能范围

| ID | 功能 | 优先级 | 要求 |
|---|---|---|---|
| F01 | 系统音频接管 | P0 | 捕获当前默认输出设备的混音，排除自身，原声不重复播放 |
| F02 | 实时 PCM 回放 | P0 | 不修改默认设备，处理后写回实际设备 |
| F03 | 自动响度均衡 | P0 | 短时响度分析 + 平滑 AGC，可自动增益和衰减 |
| F04 | 峰值保护 | P0 | 立体声联动限幅，无数字削波；默认开启 |
| F05 | 总开关 | P0 | 关闭后完整释放音频接管链，恢复原生声音 |
| F06 | 设备变化恢复 | P0 | 跟随默认输出，处理断开、采样率变化和睡眠唤醒 |
| F07 | 菜单栏交互 | P1 | 状态、目标响度、均衡模式、实时增益及输入输出响度 |
| F08 | 动态压缩 | P1 | 可选，默认标准模式开启轻度压缩 |
| F09 | 参数保存与登录启动 | P1 | 本地存储，用户明确选择是否登录启动 |
| F10 | 诊断 | P1 | 状态、设备、格式、回调异常与错误信息，不记录音频内容 |

### 1.2 不做的功能

- 不做完整 EQ、音效市场、录音、音频文件编辑、云端服务、账号系统。
- 不做按应用独立 AGC、多输出设备独立处理、环绕声、音频流转码。
- 不安装 BlackHole，不开发内核驱动或 Audio Server Plug-in，不关闭 SIP，不使用私有 TCC API。
- 不主动绕过 DRM 或系统音频保护，不承诺所有系统提示音及特殊独占输出均可接管。
- 不直接修改系统或应用音量滑块来实现 AGC；系统音量继续由用户控制。

### 1.3 产品语义

- **启用**：接管当前默认输出并处理音频；**停用**：停止 IOProc、销毁聚合设备与 Tap，恢复系统原生输出。
- **调试直通**：仅开发模式，保持接管但 DSP 为 unity gain，用于对照测试，和停用不是同一状态。
- 目标响度为数字音频域指标，不是实际音箱声压；Limiter 也不是听力保护硬件。
- 同时播放两个 App 时，MVP 对混合信号整体调节；不能让安静 App 独立变大而响亮 App 独立变小。
- 实时算法无法预知视频未来内容；切换视频后有收敛时间，不能承诺所有内容瞬时等响。

## 2. 技术方案选择

| 方案 | 优点 | 缺点 | 决策 |
|---|---|---|---|
| Core Audio Process Tap + 私有 Aggregate Device + 单 IOProc | 原生公开 API、不需要虚拟声卡安装、可实现原声静音与同链路回放 | HAL 生命周期和设备兼容性需实测 | 主方案 |
| BlackHole + AUHAL/AVAudioEngine | 成熟的虚拟路由方式，便于测试 | 依赖驱动，改变默认输出，需处理恢复与时钟差异 | 仅作为独立备选实验，不打入 MVP |
| 自研 Audio Server Plug-in | 完整控制虚拟设备 | 安装、维护、权限及驱动调试成本高 | 不采用 |
| ScreenCaptureKit | 可捕获系统音频 | 捕获本身不能完整替代原始播放路径 | 不采用 |

Apple 从 macOS 14.2 提供公开的 Process Tap API；官方示例说明 Tap 可以让原播放流静音，并作为聚合设备的输入流使用。[1–4] 单 IOProc 回放属于本项目采用的工程设计，参考开源实现 [5]，不是 Apple 对全部硬件的兼容保证。

### 2.1 确定技术栈

| 模块 | 选型 |
|---|---|
| IDE / 构建 | Xcode，原生 `.xcodeproj`，共享 Scheme，macOS SDK；记录实际 Xcode / Swift 版本 |
| UI | SwiftUI + MenuBarExtra + Settings，必要时使用 AppKit 生命周期桥接 |
| 音频控制 | Swift + CoreAudio + AudioToolbox |
| 音频接管 | CATapDescription / AudioHardwareCreateProcessTap |
| 路由及回放 | Private Aggregate Device / AudioDeviceIOProc |
| DSP | 轻量 C++17 核心 + C ABI（Swift 调用）；可使用 Accelerate/vDSP，先保证正确性 |
| 响度分析 | 第一阶段 RMS；正式 MVP 使用固定窗口 K-weighted BS.1770 短时响度，配合 libebur128 或独立参考测量验证 |
| 压缩 / 限幅 | DSP Core 自研固定状态、无分配实现；Apple Audio Unit 作为后续可选实现，不混入首版音频回调架构 |
| 跨线程通信 | C++ lock-free atomics / 有界 SPSC 队列；控制线程串行化 |
| 数据存储 | UserDefaults / Codable，配置版本化 |
| 登录启动 | ServiceManagement.SMAppService.mainApp |
| 日志 | OSLog，仅非实时线程输出 |
| 测试 | XCTest + DSP 离线测试 + macOS 实机测试；Debug / Release 都验证 |

**设计取舍：** 与此前讨论的纯 Swift DSP、Apple 内置压缩/限幅 Audio Unit 相比，本文选择 Swift 管理 HAL、C++ 管理实时 DSP，以避免首版在 IOProc 内额外接入 AU render graph，并便于未来移植。C++ 不是必需的系统接入条件，而是本规格的实现决策；不要因此引入大型跨平台框架、JUCE、Electron 或 Tauri。

## 3. 总体架构

```mermaid
flowchart TD
    A[浏览器 / 播放器 / 其他应用] --> B[Core Audio 默认输出混音]
    B --> C[设备范围 Process Tap：排除自身并静音原声]
    C --> D[Private Aggregate Device / IOProc 输入]
    D --> E[PCM 格式适配]
    E --> F[输入响度分析]
    F --> G[AGC + 增益平滑]
    G --> H[可选 Compressor]
    H --> I[Lookahead Peak Limiter]
    I --> J[输出响度与峰值测量]
    J --> K[IOProc 输出缓冲区]
    K --> L[实际默认输出设备]
    M[SwiftUI 菜单栏] --> N[AudioEngineController 串行控制]
    N --> C
    N --> D
    N --> O[原子参数快照]
    O --> G
    J --> P[有界指标快照]
    P --> M
```

控制面负责资源和设备生命周期；实时数据面负责处理 PCM，两者不共享可变 Swift 对象。整个音频链位于当前用户进程，无后台守护进程，无外部网络，无音频文件落盘。

### 3.1 模块职责

| 模块 | 职责 |
|---|---|
| AudioEngineController | 串行状态机，start/stop/rebuild，事务式初始化与回滚 |
| AudioDeviceManager | HAL 属性读写、默认输出查询、UID 与实际格式解析 |
| DeviceEventMonitor | 默认设备、设备存活、格式、睡眠唤醒等变化监听 |
| ProcessTap | PID 翻译、Tap 创建、静音策略、销毁 |
| AggregateDevice | 构建私有聚合设备、主设备时钟、漂移补偿 |
| AudioIOProc | IOProc 注册与停止，回调上下文生命周期管理 |
| PCMAdapter | AudioBufferList 与内部 stereo float 布局转换 |
| DSPCore | 响度分析、AGC、压缩、限幅、输入输出测量 |
| AudioTelemetry | 跨线程指标、错误计数、心跳与诊断快照 |
| SettingsStore | 参数校验、保存、迁移 |
| AppModel | MainActor 状态映射和用户操作，不参与实时处理 |

## 4. Core Audio 接管实现

### 4.1 第一步：实机最小验证（必须先完成）

先建最小 macOS App 和调试面板，仅实现 start/stop、直通、固定增益（1.0、0.5、0.0）。禁止先写完整 UI 或复杂算法。

1. 查询默认输出设备 ID 与 UID，打印设备实际格式（仅控制线程）。
2. 将当前 PID 转换为 Core Audio process object ID。
3. 创建只捕获当前输出设备的 Tap，排除本进程，设置 `.mutedWhenTapped`。
4. 把真实输出设备与 Tap 放入同一个私有聚合设备，创建一个 IOProc。
5. 将 Tap 输入映射到真实输出缓冲，乘固定增益。
6. 验证 Chrome/Safari/播放器声音正常，0.5 时数字幅度减半（-6.02 dB），0.0 时不再听到原声，退出后恢复。
7. 检查默认系统输出 UID 前后一致，无回环，无麦克风捕获，无重复播放。

若单 IOProc 在当前设备上不能稳定工作，先记录 OSStatus、设备型号、stream 布局及可复现步骤；不得用静默安装驱动或关闭系统安全功能掩盖问题。

### 4.2 读取 HAL 属性

使用 `AudioObjectGetPropertyDataSize` / `AudioObjectGetPropertyData` / `AudioObjectHasProperty`。封装带 selector、scope、element 的类型安全读取函数；所有调用检查 OSStatus，不使用 force try。

重点属性（以当前 SDK 头文件为准）：

| 对象 | 属性 |
|---|---|
| System object | `kAudioHardwarePropertyDefaultOutputDevice`、`kAudioHardwarePropertyDevices` |
| System object | `kAudioHardwarePropertyTranslatePIDToProcessObject`（PID 作为 qualifier） |
| Device | `kAudioDevicePropertyDeviceUID`、`kAudioObjectPropertyName`、`kAudioDevicePropertyDeviceIsAlive` |
| Device | `kAudioDevicePropertyNominalSampleRate`、`kAudioDevicePropertyBufferFrameSize`、`kAudioDevicePropertyBufferFrameSizeRange` |
| Device | `kAudioDevicePropertyStreams`、`kAudioDevicePropertyStreamConfiguration`（output/input scope 分别查询） |
| Stream | `kAudioStreamPropertyVirtualFormat`、`kAudioStreamPropertyStartingChannel`（用于映射时核对） |
| Tap | `kAudioTapPropertyFormat`、Tap UID 相关属性（核对 SDK） |

`AudioDeviceID` 不跨重启持久化，使用设备 UID 做稳定标识。默认设备失效时重新查询，不能把缓存 ID 当作有效设备。MVP 只跟随默认 output，不额外修改 default system output（系统提示音路径）。

### 4.3 创建 Process Tap

优先采用 **device-scoped tap**，而不是直接全局捕获所有输出：这样不会为了处理默认设备而将其他设备上的播放错误静音或混入。[2, 3, 5]

```swift
// API 示意：不是完整可编译实现。必须根据目标 SDK 核对类型及 stream 语义。
import CoreAudio
import Foundation

let tapDescription = CATapDescription(
    excludingProcesses: [ownProcessObjectID],
    deviceUID: outputDeviceUID,
    stream: selectedOutputStreamIndex
)
tapDescription.name = "AudioLeveler System Tap"
tapDescription.uuid = UUID()
tapDescription.isPrivate = true
tapDescription.muteBehavior = .mutedWhenTapped

var tapID = AudioObjectID(kAudioObjectUnknown)
let status = AudioHardwareCreateProcessTap(tapDescription, &tapID)
// check status, query actual tap format and UID, retain lifecycle data
```

- `stream` 是目标设备的 stream 选择值，不能直接传 AudioStreamID 代替索引；普通单立体声输出常为 0，须读取实际流并验证。
- 自己的 PID 必须翻译成功，失败不得启用静音接管；避免将本进程的重放再次捕获。
- `.mutedWhenTapped` 用于接管期间静音，停止后预期恢复原声；正常、强退和 crash 均需验收。[4]
- 若设备范围 Tap 在某些环境无法创建，可在开发诊断中试验 `CATapDescription(stereoGlobalTapButExcludeProcesses:)`，仅在确认系统单一输出并接受其全局语义时使用。正式版不要静默退化为全局静音。
- 创建后读取真实 ASBD 和 tap UID；若 UID 与 description UUID 不一致，采用 SDK/API 实际返回值，不靠字符串猜测。

### 4.4 创建 Private Aggregate Device

聚合设备包含真实输出子设备和 Tap。真实输出为主时钟，Tap 开启 drift compensation。聚合设备仅当前进程可见，不设为系统默认输出。[1, 5]

```swift
// 配置字典示意；实际键值类型和 subdevice 字典须对照 SDK 与官方示例。
let aggregateUID = "com.audioleveler.aggregate.\(UUID().uuidString)"
let config: [String: Any] = [
    kAudioAggregateDeviceNameKey: "AudioLeveler Private Audio",
    kAudioAggregateDeviceUIDKey: aggregateUID,
    kAudioAggregateDeviceIsPrivateKey: true,
    kAudioAggregateDeviceMainSubDeviceKey: outputDeviceUID,
    kAudioAggregateDeviceSubDeviceListKey: [
        [kAudioSubDeviceUIDKey: outputDeviceUID]
    ],
    kAudioAggregateDeviceTapListKey: [
        [kAudioSubTapUIDKey: actualTapUID,
         kAudioSubTapDriftCompensationKey: true]
    ],
    kAudioAggregateDeviceTapAutoStartKey: true
]
var aggregateID = AudioObjectID(kAudioObjectUnknown)
let status = AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregateID)
```

创建并不代表可立即开始 IO：在控制队列上等待设备存活且 stream configuration/format 可用，使用属性监听或有上限的异步重试（建议 2 秒起步，允许设备差异）；禁止在实时线程等待。失败必须回滚。检查主设备、Tap、输入输出流映射符合预期。不启用 stacked 模式来假定多个输出会镜像；MVP 只有一个真实输出设备。

不要因为聚合设备同时包含输入流就请求麦克风权限；双工设备可能带有物理输入 buffer，必须准确识别 Tap buffer，并只读取 Tap 数据。绝不把整个聚合设备输入列表直接混音。

### 4.5 IOProc：同一个回调完成捕获与回放

建议优先采用 C 风格 `AudioDeviceCreateIOProcID` + 稳定的 context pointer，减少 Swift closure 生命周期及 ARC 风险；Swift 封装控制面。也可以采用 `AudioDeviceCreateIOProcIDWithBlock`，但必须保证实时回调不被任意队列调度拖慢。通过 `AudioDeviceStart` 启动。

```cpp
// 伪代码：展示处理顺序，不代表完整 HAL 回调签名。
OSStatus render(Context* ctx, const AudioBufferList* in, AudioBufferList* out) noexcept {
    zeroAllOutputBuffers(out);
    if (!ctx || !ctx->formatIsValid(in, out)) {
        if (ctx) ctx->formatErrors.fetch_add(1, std::memory_order_relaxed);
        return noErr;
    }
    const auto frames = ctx->validatedFrameCount(in, out);
    if (frames == 0 || frames > ctx->capacity) {
        ctx->badFrameCount.fetch_add(1, std::memory_order_relaxed);
        return noErr;
    }
    ctx->adapter.readTapOnly(in, ctx->scratch, frames);
    ctx->dsp.process(ctx->scratch, frames);  // in-place stereo Float32
    ctx->adapter.writeOutput(ctx->scratch, out, frames);
    ctx->heartbeat.fetch_add(1, std::memory_order_relaxed);
    return noErr;
}
```

要求：

- 启动前准备 format/stream/buffer 映射、scratch buffer、DSP state、context；不假定总是 48 kHz、Float32 interleaved 或只有一个 input buffer。
- 支持 Float32 stereo interleaved 与两声道 planar；根据 ASBD 的 format ID/flags、bytes per frame、channels per frame 与 ABL 的 mDataByteSize 安全计算帧数。MVP 不支持的格式或多声道应停止接管并提示，不要强制 reinterpret cast。
- 基于聚合设备子设备顺序、stream/channel 属性确认 Tap 输入位置和输出位置；尤其测试带麦克风的 USB/蓝牙双工设备，不允许把物理输入当成 Tap。
- 每次写满有效输出或预先清零；不得修改输入 buffer 或 `mDataByteSize`，不越界。帧数不一致且不能安全处理时输出静音并上报控制线程恢复。
- 在同一 IOProc 中完成读、处理、写，正常情况下不额外引入跨时钟音频 RingBuffer；漂移补偿由聚合设备处理，仍需测量实际稳定性。
- 不擅自修改物理设备的 buffer size 或采样率。首次以设备实际设置工作；如后续提供调试设置，须检测支持范围并恢复原值。
- 控制线程监测回调心跳，格式错误时停止接管，不能持续吞掉声音。

### 4.6 启停顺序及回滚

资源由一个 session 对象独占管理，禁止同时存在两个启用的 session。

```text
start:
  query default output / validate device
  -> resolve own process
  -> create tap
  -> create aggregate
  -> await ready and resolve buffers
  -> allocate DSP/context
  -> register IOProc
  -> start IOProc
  -> verify callback and publish running

stop / rollback:
  stop IOProc (if started)
  -> destroy IOProc ID (if registered)
  -> ensure callback quiescence before releasing context
  -> destroy aggregate (if created)
  -> destroy tap (if created)
  -> release DSP/context and session listeners
  -> verify original playback recovered on target machine
```

所有清理步骤检查返回值，并尽最大努力继续清理其他资源；若无法确认实时回调已停止，不释放它仍可能访问的 context，记录故障并要求安全退出/重试，优先防止 use-after-free。资源 ID 初始为无效值，仅在成功创建后标记 ownership；重复 stop 应幂等。每次 start 失败都要执行相应逆序回滚。禁止销毁其他程序的聚合设备或 Tap。

启动 / DSP 参数切换时使用 10–30 ms 增益渐变，避免 DSP 自身引入点击声。停用接管时不依赖 Fade 保证无缝原声切换；HAL 路由切换本身可能有短暂间隙，实际验收。

## 5. 权限、签名与隐私

`Info.plist`：

```xml
<key>NSAudioCaptureUsageDescription</key>
<string>用于实时调整系统播放声音的响度，不录制或上传音频。</string>
<key>LSUIElement</key>
<true/>
```

- 个人使用采用非沙盒 macOS App，保留 SIP 和 Gatekeeper，开发时使用固定 bundle ID 与稳定签名。Apple 官方 Tap 示例在开始捕获时触发系统授权。[1, 6]
- 首次由用户点击启用触发系统授权，不在首次启动时直接静音接管。授权提示等待期间不阻塞主线程；超时与回调未到达不能直接断言用户拒绝。
- 被拒绝、授权撤销、初始化失败或无有效 PCM 时，显示可诊断的状态并停止接管；引导至「系统设置 → 隐私与安全性」的屏幕/系统音频录制相关入口（名称随系统版本变化）。
- 不依赖私有 TCC API、不用屏幕截图权限作为音频权限的代用判断、不请求无关麦克风权限。
- 不创建音频文件，不上传 PCM，不记录音频内容或应用播放历史；诊断日志只记录格式、状态和错误。
- 个人调试可使用 Xcode Run 或本地签名；给朋友分发时优先 Developer ID Application 签名、Hardened Runtime、公证及 stapling。Mac App Store 沙盒适配不属于 MVP。

## 6. DSP 设计（核心算法）

### 6.1 信号链与单位

```text
PCM float stereo
  ├─> Input Loudness Analyzer (未处理输入)
  └─> AGC Gain -> Optional Compressor -> Lookahead Limiter
      -> Output Loudness Analyzer / Peak Meter -> PCM output
```

AGC 测量未处理输入（feed-forward），不能将处理后响度直接套入同一绝对增益公式形成反馈振荡。内部样本为浮点，允许中间值超出 ±1，最终限制峰值。RMS 用 dBFS，响度用 LUFS，增益用 dB，样本峰值用 dBFS；没有 true-peak 检测时不得显示 dBTP 或声称 true-peak 合规。

DSPCore 不引用 Core Audio / SwiftUI，可在离线测试程序中输入同样的 float stereo buffers。所有状态在 `prepare` 阶段分配；process 不分配、不抛异常、不加锁。

### 6.2 响度分析

第一阶段实现 RMS 来验证处理链：

```text
energy = sum(L[i]^2 + R[i]^2) / (2 * frameCount)
rmsDBFS = 10 * log10(max(energy, epsilon))
```

不能把各块 dB 直接平均；应在能量域累加并按帧数加权。用滑动窗口跟踪 400 ms 与 3 s 的能量（按实际 sample rate 换算）；不足窗口时按有效数据计算 RMS，并标记 warm-up。RMS 调试默认目标 -20 dBFS，与 LUFS 参数分开，不将 RMS 数值假装成 LUFS。

正式 MVP 使用 ITU-R BS.1770 K-weighting：每声道高频 shelving 与高通滤波，立体声能量按标准加权并相加（不是简单除以 2），再转换 `L = -0.691 + 10 * log10(weightedEnergySum)`。以 400 ms momentary 和 3 s short-term 窗口计算，非 integrated 全程平均；短时指标不用 integrated gating 逻辑。滤波器系数须适配 44.1/48/96 kHz 等实测采样率，用标准/可信实现验证，不要只复制 48 kHz 系数用于所有采样率。[8, 9]

实现建议：固定大小能量环（例如 100 ms 子块 + 当前部分块，精确帧数统计），每声道独立 K-weighting 状态，控制更新周期 100 ms，回调内无 heap。若使用 libebur128，先核对许可、固定版本及实时路径是否发生动态分配；优先在离线测试或非实时分析线程用它校验。只有审计过相应模式实时安全后才能放在 IOProc 内；正式 LUFS UI 上线必须通过参考测量对照。

不足 400 ms 时保持初始增益（快速压缩/限幅仍有效）；400 ms 至 3 s 用 momentary 进行有限启动估计，3 s 之后以 short-term 为主。遇到静音、NaN、Inf 时指标用无有效值标记，不把 -∞ 参与增益计算。

### 6.3 AGC 自动增益

```text
errorDB = targetLUFS - measuredInputLUFS
requestedGainDB = clamp(strength * errorDB, minGainDB, maxGainDB)
```

实现时使用死区（±1.5 dB）：误差在死区内目标增益为 0，死区外可采用连续 soft-deadband：`sign(error) * max(abs(error)-deadZone, 0)`，防止跳变。注意这允许输出响度存在约 1.5 dB 稳态偏差，是刻意保留动态的设计。

增益控制在 dB 域做一阶平滑。每次更新以实际经过音频时间 `dt` 计算：

```text
tau = desiredGainDB < smoothedGainDB ? reductionTime : increaseTime
alpha = 1 - exp(-dt / tau)
smoothedGainDB += alpha * (desiredGainDB - smoothedGainDB)
linearGain = pow(10, smoothedGainDB / 20)
```

- `tau` 是时间常数，到达 95% 约需 3 tau；不要将它误当作精确收敛时长。
- 控制目标每 100 ms 更新，渲染端每帧/子块做连续 ramp，左右声道同增益。参数变更也应平滑，避免 zipper noise。
- 快速变响：当 momentary 明显高于 short-term（初值 6 dB）时，可用更高的估计限制增益上调或触发衰减；不得因瞬间峰值就重置整个 3 s 状态。此处是需调音的启发式，不是标准响度算法。
- 静音与弱信号：400 ms RMS 低于 -55 dBFS 时禁止增加增益；低于阈值持续 2 s 后进入 silence hold，维持或缓慢回归 0 dB（本规格默认回归，时间常数 3 s）；恢复有效音频后重新 warm-up 或重置过期窗口，先保护大声再慢慢增益。
- 防止低噪声被无限放大：max boost 限制、静音判定、无效值保护。短暂停顿不立即重置；不试图区分所有背景噪音和真实轻声内容。
- 开始播放新的内容时没有可靠的媒体边界 API；以持续响度变化和静音策略判断，不依赖网站识别。

### 6.4 默认参数

| 参数 | 标准模式初值 | 备注 |
|---|---:|---|
| targetLUFS | -18 | UI -30 至 -12，步进 1 |
| shortTermWindow | 3 s | BS.1770 短时响度 |
| momentaryWindow | 400 ms | 启动和快速变化辅助 |
| gainUpdate | 100 ms | 与回调块大小解耦 |
| maxBoost | +12 dB | 硬上限，不允许无限放大 |
| minGain | -24 dB | 最大衰减 |
| reductionTau | 0.25 s | AGC 衰减时间常数 |
| increaseTau | 2.0 s | AGC 增益时间常数 |
| deadZone | 1.5 dB | 连续死区 |
| silenceThreshold | -55 dBFS RMS | 初始值，按实测调整 |
| silenceHold | 2 s | 回归基线触发 |
| startupGain | 0 dB | 仍经过峰值保护 |
| compressor | enabled | 标准模式轻度压缩 |
| limiterCeiling | -1 dBFS | 样本峰值，不是 dBTP |
| lookahead | 5 ms | 预分配延迟线 |
| limiterRelease | 100 ms | 初始时间常数 |

模式参数（用户只需选模式，目标响度独立保持）：

| 模式 | AGC strength | 最大增益 | 死区 | Compressor |
|---|---:|---:|---:|---|
| 轻度 | 0.65 | +6 dB | 2 dB | off |
| 标准 | 1.0 | +12 dB | 1.5 dB | 2:1 |
| 强力 | 1.0 | +15 dB | 0.5 dB | 4:1 |

所有模式保留 limiter 和静音保护。默认标准；强力模式可能明显减少原始动态或抬高底噪，不声称无音质影响。参数都需要实机试听调整。

### 6.5 Compressor（P1）

在 AGC 之后使用 stereo-linked feed-forward compressor。以两声道较大的包络或明确规定的立体声检测值做控制；建议先用峰值包络，后续可换 RMS。阈值 -18 dBFS、ratio 2:1、soft knee 6 dB、attack 10 ms、release 250 ms、makeup 0 dB 为标准模式起始值。

硬拐点参考公式：

```text
if level <= threshold: gainReduction = 0
else: gainReduction = (threshold + (level - threshold) / ratio) - level
```

软拐点区间 T±W/2，区间内采用二次插值：`GR = (1/R - 1)*(level - T + W/2)^2/(2*W)`，上下区间分别为 0 与硬拐点公式；W=0 时避免除零。平滑增益衰减并应用于左右声道；attack/release 以时间常数解释。压缩会改变最终响度，AGC 不必强行补偿所有压缩损失；避免不断追逐压缩增益。

Apple `kAudioUnitSubType_DynamicsProcessor` 是可选备选，不直接复用上述阈值参数假定其参数完全对应；若采用 AU，须单独验证参数 ID、render graph、最大帧数、延迟与实时安全。[10]

### 6.6 Lookahead Limiter（P0）

目的：避免高增益后出现的峰值超过允许数字幅度。采用 5 ms stereo delay + lookahead peak envelope，始终使用一个 gain 处理左右声道。

```text
C = pow(10, ceilingDBFS/20)
N = max(1, round(sampleRate * lookaheadSeconds))
peak[n] = max(abs(L[n]), abs(R[n]))
windowPeak = max(peak[n-N ... n])
requiredGain = min(1, C / max(windowPeak, epsilon))
```

实现方式：固定容量单调队列维护 N+1 个峰值（或先用简单扫描参考实现用于离线测试，实时版避免 O(N) 每样本扫描）。延迟线输出 x[n-N]，初始填 0。限制器增益必须始终小于等于当前 requiredGain：衰减立即生效或用经过验证的 lookahead ramp，释放按 100 ms 时间常数缓慢恢复且不能超过 requiredGain。确保延迟样本被包含在峰值窗口中。最终输出做有限值检查与极小误差 clamp 作为兜底，记录任何 clamp 触发；正常不依赖硬剪切。

- 延迟固定在 prepare 阶段确定，模式切换不绕过延迟线；修改 lookahead 或采样率需重建并平滑启停。
- 在任意输入阶跃、高增益、block 分割下保证 `max(abs(y)) <= C + tolerance`（单元测试）。
- 此为 sample-peak limiter；未来可增加过采样/true peak 检测，未完成前不声称 -1 dBTP 保证。系统其他未接管的流也不在该限幅保证内。

## 7. 实时线程与性能设计

| 执行域 | 可执行任务 | 禁止事项 |
|---|---|---|
| MainActor | UI、设置、授权说明、状态展示 | 同步等待音频线程或 HAL 初始化 |
| Serial audio-control queue | HAL 创建/销毁、监听、状态机、prepare、日志 | 与 IOProc 竞争可变状态 |
| HAL realtime IOProc | PCM 转换、DSP、指标计数 | 锁、内存分配、ARC 复杂操作、日志、I/O、Task/await |

### 7.1 Swift / C++ 接口

建议建立本地 C++ target 或本地 Swift Package，使用 opaque C ABI；不要将 SwiftUI、Foundation 对象带入 C++ 回调。

```c
// AudioDSP.h — 接口示意，实际实现需补充状态码和版本约束
#include <stdint.h>
#include <stddef.h>
typedef struct ALDSP ALDSP;
typedef struct {
    float target_lufs, strength, max_boost_db, min_gain_db;
    float dead_zone_db, reduction_tau, increase_tau;
    float silence_dbfs, compressor_ratio, limiter_ceiling_dbfs;
    uint32_t compressor_enabled;
} ALDSPParams;
typedef struct {
    float input_lufs, output_lufs, input_rms_dbfs;
    float agc_gain_db, compressor_gr_db, limiter_gr_db, output_peak_dbfs;
    uint64_t processed_frames, invalid_samples, dropped_updates;
    uint32_t valid_mask;
} ALDSPMetrics;
ALDSP* al_dsp_create(double sample_rate, uint32_t max_frames);
int al_dsp_publish_params(ALDSP*, const ALDSPParams*); // control producer
int al_dsp_process(ALDSP*, float* interleaved_stereo, uint32_t frames); // RT
int al_dsp_read_metrics(ALDSP*, ALDSPMetrics*); // control consumer
void al_dsp_destroy(ALDSP*); // only after callback stopped
```

- 参数通过固定容量 SPSC 队列传送完整快照（一个控制线程生产、一个 IOProc 消费）。队列满时在控制端保留最新待发配置并重试，UI 不假装参数已应用。
- 指标反向使用独立 SPSC 队列，满时丢弃本次指标而非阻塞；控制端取最新有效值；UI 每秒 10–20 次即可。
- 心跳/计数使用明确 lock-free 的原子类型，编译或初始化时验证 `is_lock_free()`；不要把普通 struct 与 atomic sequence 混用造成 C++ 数据竞争。
- 参数校验在控制端完成：NaN、越界、非法时间常数必须被拒绝或修正。回调端使用固定配置和已准备状态。
- 回调中无日志、无动态对象析构、无异常、无文件读写、无内存扩容。所有 buffer 预分配，并用 sanitizers 在离线或调试环境排查越界与竞态；不要把 sanitizer 构建的性能当成 Release 结果。

### 7.2 延迟及性能目标

48 kHz 下 256 frames 约 5.33 ms、512 frames 约 10.67 ms；lookahead 5 ms。一个缓冲区时长并不等于端到端延迟，HAL、安全偏移、聚合设备及实际音箱还会增加延迟。

MVP 目标（需记录测试设备及方法）：有线常见设备额外延迟 ≤30 ms，尽量 ≤20 ms；蓝牙只记录实测，不用总蓝牙延迟作为软件自身延迟。Release 在目标 Mac mini 上持续播放 30 分钟，无可闻卡顿、回环或新增爆音，回调处理 p99 小于 buffer budget 的 50%，CPU 平均目标 ≤5% 单核（以 Activity Monitor 定义及实测为准）。性能不达标时先分析格式转换、DSP 循环与回调阻塞，不盲目调小 buffer。

## 8. 生命周期、设备切换及故障恢复

### 8.1 状态机

```text
idle -> starting -> running -> stopping -> idle
             |          |
             |          +-> rebuilding -> running
             |                 |
             +-----------------+-> failed (resources released)
```

附加信息：desiredEnabled、sessionGeneration、activeDeviceUID、lastError、permission guidance。用户开关表示期望状态，实际状态独立显示。只有成功启动且收到有效回调后进入 running；无音乐播放时全零 PCM 是正常情况，不能要求非零才能启动。等待授权时显示 starting 子状态而非伪造系统权限判定。

- 所有 start/stop/rebuild 事件进入同一串行控制队列；generation token 使过期回调、异步重试与旧 session 事件失效。
- 连续设备变化做 200–300 ms debounce，真正断开可立即释放接管；重建前销毁旧 session，不同时静音两条链。
- 用户关闭后取消任何自动重建，不得因为监听事件再次开启。
- 监听 `kAudioHardwarePropertyDefaultOutputDevice`、device alive、nominal sample rate、stream config/format 与设备列表变化；属性回调只提交事件，不直接销毁设备。
- NSWorkspace willSleep / didWake：睡前释放接管，唤醒后重新查询默认设备并按用户期望恢复。处理耳机拔插、蓝牙连接、USB DAC 热插拔、HDMI 切换。
- 只跟随默认设备；MVP UI 显示它，不另设任意输出路由，避免与系统设置冲突。

### 8.2 故障保护

| 故障 | 行为 |
|---|---|
| 无默认设备 / 不支持的 stream 布局 | 不启动或立即释放接管，提示原因 |
| Tap/Aggregate/IOProc 创建失败 | 记录阶段与 OSStatus，逆序回滚，保持原生输出 |
| PCM 格式变化 / 连续 buffer 错误 | 控制线程重建，期间不继续使用旧映射 |
| 回调不再到达 | 在确认设备应运行时触发有界恢复；静音不等于故障 |
| 有回调但长时间全零 | 默认不视为故障；只有额外活跃播放证据与曾成功捕获等条件才可启用有界 watchdog；无法可靠区分则提示诊断 |
| 权限被撤销 / 受保护内容 | 停止或提示手动关闭，恢复正常路由，不绕过保护 |
| 出现回环、持续过载或多路冲突 | 立即停用，提示用户检查其他全局音效工具 |
| crash / Force Quit | 验证 OS 清理私有 Tap 与 aggregate 后原声恢复；不要把正常退出测试等同强退测试 |

重试建议最多 3 次（例如 0.5、1、2 s），随后停止接管并进入 failed，提供手动重试；真实设备变化或用户主动操作才开启新一轮。不要无限重建造成声音反复断续。错误恢复不能依赖实时线程同步调用 HAL。若实测强退会导致持续无声，阻止正式发布并排查，不把强制重启 coreaudiod 作为正常产品功能。

## 9. UI 与用户交互

采用原生 macOS 菜单栏 App，`MenuBarExtra` window style + Settings Scene。首次启动显示简短用途与权限说明，默认未启用，用户主动开启。

```text
┌──────────────────────────────────┐
│ AudioLeveler           [ 启用 ]  │
│ ● 正在运行 / 启动中 / 已停用      │
│ 输出：Mac mini 扬声器             │
│ 输入响度   ▓▓▓▓▓░░  -11.6 LUFS   │
│ 输出响度   ▓▓▓░░░░  -17.9 LUFS   │
│ AGC 增益                -6.4 dB  │
│ Limiter                 -0.0 dB  │
│ 目标响度 [-30 ──●── -12]  -18    │
│ 均衡强度 [轻度] [标准] [强力]      │
│ 设置…             退出 AudioLeveler│
└──────────────────────────────────┘
```

- 实际状态与期望开关分开；starting/rebuilding 展示说明，允许用户关闭；failed 时明确显示失败原因和重试。
- 停止时指标显示 `—`，RMS 调试阶段显示 dBFS 而非 LUFS。静音时显示无有效响度或 `−∞`，不是伪造固定读数。
- 输入输出响度取各自信号路径测量，输出指数字域（系统音量之前/之后的实际位置需实机验证），不是估算值；AGC gain 和 limiter reduction 分开。
- 设置页：登录启动、启动时恢复上次启用状态（默认关闭）、最大增益等高级参数、恢复默认、诊断、版本号。
- `SMAppService.mainApp.register()/unregister()` 配合真实 status，用户授权或系统设置禁用时正确显示，不用 LaunchDaemon 强制常驻。[7]
- 可访问性：VoiceOver labels、键盘可操作、跟随浅色/深色，不仅通过颜色表示状态；不做自定义沉重动画。

## 10. 工程结构

```text
AudioLeveler/
├── AudioLeveler.xcodeproj/
├── AudioLeveler/
│   ├── App/
│   │   ├── AudioLevelerApp.swift
│   │   ├── AppDelegate.swift
│   │   └── AppModel.swift
│   ├── Audio/
│   │   ├── AudioEngineController.swift
│   │   ├── AudioSession.swift
│   │   ├── CoreAudioProperty.swift
│   │   ├── ProcessTap.swift
│   │   ├── AggregateDevice.swift
│   │   ├── AudioIOProc.swift
│   │   ├── AudioDeviceManager.swift
│   │   ├── DeviceEventMonitor.swift
│   │   └── AudioEngineError.swift
│   ├── Models/
│   │   ├── AudioSettings.swift
│   │   ├── AudioEngineState.swift
│   │   └── AudioMetrics.swift
│   ├── Services/
│   │   ├── SettingsStore.swift
│   │   ├── LoginItemService.swift
│   │   └── DiagnosticsService.swift
│   ├── Views/
│   │   ├── MenuBarView.swift
│   │   ├── SettingsView.swift
│   │   ├── MeterView.swift
│   │   └── DiagnosticsView.swift
│   ├── Assets.xcassets/
│   └── Info.plist
├── AudioDSP/                      # 本地 C/C++ target 或 Swift Package
│   ├── include/AudioDSP.h
│   ├── src/
│   │   ├── AudioDSP.cpp
│   │   ├── PCMAdapter.cpp
│   │   ├── LoudnessAnalyzer.cpp
│   │   ├── AGC.cpp
│   │   ├── Compressor.cpp
│   │   ├── PeakLimiter.cpp
│   │   └── RealtimeQueue.hpp
│   └── tests/
├── AudioLevelerTests/
├── docs/
│   ├── ARCHITECTURE.md
│   ├── DECISIONS.md
│   ├── TEST_PLAN.md
│   └── HARDWARE_TEST_RESULTS.md
├── README.md
└── THIRD_PARTY_NOTICES.md
```

可按 Xcode 工程组织微调文件名，但保持控制面与实时数据面、DSP 与 UI 的边界。不要构造只存在于文档中的空模块或大量无用抽象。禁止未经同意引入额外服务和依赖。

### 10.1 设置数据模型

```swift
struct AudioSettings: Codable, Sendable {
    var schemaVersion: Int = 1
    var targetLUFS: Double = -18
    var mode: LevelingMode = .standard
    var restoreEnabledOnLaunch: Bool = false
    var lastEnabled: Bool = false
}
```

高级参数应通过明确 override 字段保存，避免 preset 与高级参数互相覆盖；开机启动状态从 `SMAppService` 查询，不以 UserDefaults 作为唯一真实来源。损坏配置回退默认并记录，不因配置错误导致 App 无法启动。

### 10.2 调试信息

控制面记录阶段、generation、OSStatus（十进制及可打印 FourCC）、设备 UID（仅本地诊断）、采样率、buffer frames、Tap 与 output channel layout、错误计数、rebuild 原因。实时指标包含 input/output loudness、peak、AGC gain、limiter/compressor gain reduction、回调心跳及运行时间。导出诊断由用户主动触发，默认移除不必要的设备标识与个人信息；不导出 PCM。

## 11. 测试与验收

### 11.1 DSP 离线自动测试

固定随机种子、合成音频（不需要外部版权媒体），覆盖 44.1 / 48 / 96 kHz 与不同块长（128/256/512/非固定）。同一输入不同分块结果在数值容差内一致，控制周期按帧计数而非调用次数。

| 用例 | 验收目标 |
|---|---|
| RMS 正弦 | 峰值 -6 dBFS 正弦 RMS 约 -9.01 dBFS，误差 ≤0.1 dB |
| LUFS 对照 | 稳态立体声测试信号与独立 libebur128 参考短时/瞬时结果误差 ≤0.3 LU，含不同频率/采样率 |
| AGC 稳态 | 输入 -26/-18/-10 LUFS，标准模式稳定段输出接近目标；关闭 compressor 单测，稳态误差 ≤2 LU（含死区，未触发增益上限/limiter） |
| 增益限制 | 极轻/极响输入不会超过模式指定 boost 或 attenuation |
| 音量阶跃 | -28 到 -10 LUFS 及反向切换，记录收敛曲线；变响衰减快于变轻增益 |
| 静音 | 10 秒零输入保持无声，不出现 NaN、无限增益或异常抬升 |
| 低电平噪声 | 阈值以下不自动增加增益，恢复音频无异常跳变 |
| Limiter | 高幅 impulse、阶跃、双声道峰值及跨块脉冲，输出 sample peak ≤-1 dBFS + 0.05 dB |
| 声道联动 | 左右不同幅度信号共享 gain，不因处理改变相对声像 |
| 异常值 | NaN/Inf 及无效 frame count 安全处理，无越界、崩溃 |
| 性能 | process 内不分配内存，长时间无状态无界增长 |

建议增加离线命令生成 quiet/loud/quiet 10–15 秒分段样本，用同一输入跑 DSP 并输出响度指标 CSV；不要默认在正常 App 中写音频文件。FFmpeg ebur128 滤镜可用于独立测量参考（开发工具，不作为运行依赖）。

### 11.2 HAL 与实机测试矩阵

| 场景 | 验收 |
|---|---|
| Mac mini 内置/模拟外接输出 | start、unity、0.5、0、stop，声音正确、原声恢复 |
| USB DAC/音箱（若有） | 44.1/48 kHz、拔插、播放中切换；双工设备不读取麦克风 |
| Bluetooth 耳机/音箱（若有） | 播放中断开重连、无持续回环或越积越大的延迟 |
| HDMI / Display Audio（若有） | 支持立体声 PCM 时正常；不支持时安全停用 |
| 权限拒绝 | 不长期静音，UI 有真实错误与设置指引 |
| 浏览器同站不同视频 | 切换后响度趋于一致，记录输入输出测量 |
| Safari/Chrome/播放器同时播放 | 混音处理，无自反馈、无重复播放 |
| 系统音量与静音 | 原生控制依然可用；不承诺特殊设备硬件音量控件存在 |
| 设备变化 20 次 | 无资源积累，无旧 session 复活 |
| 启停 50 次 | 无崩溃，原声恢复，私有设备正常清理 |
| 睡眠/唤醒 5 次 | 按用户启用状态恢复，不重启 App |
| Force Quit / 模拟 crash | 原生音频恢复，系统默认设备未被修改 |
| 连续播放 30 min / 常驻 8 h | 无可闻异常、无明显内存增长；记录 CPU、回调延迟 |
| 不支持的多声道格式/受保护内容 | 安全退出接管，不承诺全部兼容 |

没有实际硬件的项目标记 NOT TESTED，不得伪造通过。建议先测试实际 Mac mini 与用户日常音箱；所有核心验收必须真实完成后再宣称 MVP 可用。

## 12. 开发实施计划（给 Codex）

### M0：环境确认与工程骨架

- [ ] 检查当前仓库是否已有工程；有则保留，不覆盖无关代码。
- [ ] 记录 `xcodebuild -version`、SDK、系统版本、CPU 架构与默认输出设备。
- [ ] 创建原生 SwiftUI App、共享 scheme、本地 DSP target 和 XCTest target。
- [ ] 设置 deployment target、Info.plist、固定 bundle ID、非沙盒开发配置。
- [ ] 写 README 构建命令、DECISIONS.md 与测试记录模板。

### M1：音频接管 POC（关键门槛）

- [ ] HAL 属性读取及错误处理、进程 ID 翻译。
- [ ] device-scoped Tap、私有 aggregate、单 IOProc、正确 buffer 映射。
- [ ] 实现固定增益调试开关及正常 stop、部分失败回滚。
- [ ] 实机验证 unity/0.5/0、无回环、默认设备不变、退出原声恢复。
- [ ] 将实际 ASBD、buffer mapping、权限行为、已知问题写入 HARDWARE_TEST_RESULTS.md。

**M1 未通过时不要进入正式 DSP 或 UI。** Codex 可以完成编译和测试脚手架，但音频授权、实际听感和外设操作需要用户配合；没有观察到声音结果时标注待人工验证。

### M2：DSP Core 与峰值保护

- [ ] C ABI、固定大小缓冲区、PCM 格式适配、离线测试。
- [ ] RMS 调试、AGC 平滑/死区/静音、stereo-linked limiter。
- [ ] 接入 LUFS 短时分析并完成参考测量对照。
- [ ] 输入输出真实 meter、参数与指标跨线程队列。
- [ ] 通过 DSP 自动测试和实际连续视频切换试听。

### M3：稳定性与压缩

- [ ] 可选 Compressor、轻度/标准/强力模式。
- [ ] 串行生命周期状态机、默认设备/格式监听、generation 管理。
- [ ] 睡眠唤醒、失败回滚、有限重试、健康监控。
- [ ] 实机启停、强退及外设测试，记录未覆盖项。

### M4：正式 UI 与分发

- [ ] 原生菜单栏与设置页面，真实状态和指标。
- [ ] UserDefaults 配置版本化、SMAppService 登录启动。
- [ ] 诊断视图、错误信息、隐私说明、App 图标。
- [ ] Debug/Release 编译与测试，生成可安装 .app，按需签名公证。

## 13. 构建、交付与 Codex 工作约定

工程/目标名若按本文创建，可使用：

```bash
xcodebuild -version
xcodebuild -list -project AudioLeveler.xcodeproj
xcodebuild -project AudioLeveler.xcodeproj -scheme AudioLeveler \
  -configuration Debug -destination 'platform=macOS' build
xcodebuild -project AudioLeveler.xcodeproj -scheme AudioLeveler \
  -destination 'platform=macOS' test
xcodebuild -project AudioLeveler.xcodeproj -scheme AudioLeveler \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath ./build build
```

签名团队由实际开发环境决定，不写死个人 Team ID，不为解决编译问题关闭系统安全。Release 构建产物通常位于 `build/Build/Products/Release/AudioLeveler.app`，以实际 Xcode 输出为准。若需要对外分发，再按 Apple 公证流程执行；不得声称未签名构建已公证。[11]

每阶段交付：实际源代码、可重复执行的 build/test 命令、测试通过/失败/未测试记录、技术决策及变更、已知问题。优先小步实现和提交，不做与需求无关重构。若仓库内已有 AGENTS.md，遵循其约束并在冲突处记录决策。

### Definition of Done

- [ ] 主方案不安装虚拟声卡、不要求 root、不改变系统默认输出设备。
- [ ] 单 IOProc 正确处理所声明支持的立体声格式；无原声双播、回环、麦克风混入。
- [ ] 真实 LUFS、AGC、静音保护、峰值限制通过离线测试与日常视频试听。
- [ ] 启停、设备切换、异常回滚与强退恢复已实测并记录。
- [ ] 用户可清楚判断运行状态、设置目标响度、彻底停用或退出。
- [ ] Release 编译成功，项目无无关运行依赖，不上传或保存用户音频。
- [ ] README 可指导另一位开发者运行、构建和测试，未支持设备及剩余风险已披露。

### 可直接交给 Codex 的启动指令

> 以本 Markdown 为项目需求与技术规格，开发 macOS 原生 AudioLeveler。先检查当前仓库、Xcode 和 SDK，遵循已有项目约束。采用 SwiftUI + Core Audio device-scoped Process Tap + private Aggregate Device + single IOProc + C++ DSP Core。先完成 M0、M1 的最小音频接管 POC，验证 unity/0.5/0 与 stop 恢复；不要先实现完整 UI。API 签名、Aggregate 字典、stream 映射以本机 SDK 和 Apple 官方示例为准，不把文档伪代码直接当完整实现。所有 HAL 调用检查 OSStatus，初始化失败必须逆序回滚，实时线程禁止阻塞和动态分配。之后按 M2–M4 实施，持续执行 build/test 并记录结果。不能通过自动化验证的真实音频、权限或硬件测试标记待人工验证；如果 M1 阻塞，先修复或报告具体错误，不擅自改成 BlackHole、驱动或私有 API 方案。

## 14. 参考资料与风险

### 官方与技术参考

1. Apple：[Capturing system audio with Core Audio taps](https://developer.apple.com/documentation/CoreAudio/capturing-system-audio-with-core-audio-taps) — Tap 生命周期、授权、官方示例。
2. Apple：[CATapDescription](https://developer.apple.com/documentation/coreaudio/catapdescription) — 全局/进程/设备范围 Tap API。
3. Apple：[init(excludingProcesses:deviceUID:stream:)](https://developer.apple.com/documentation/coreaudio/catapdescription/init%28excludingprocesses%3Adeviceuid%3Astream%3A%29) — 设备范围捕获与排除进程。
4. Apple：[CATapMuteBehavior](https://developer.apple.com/documentation/coreaudio/catapmutebehavior) — 静音行为定义。
5. [CoreAudioTapKit documentation](https://github.com/CJStanfield/CoreAudioTapKit/blob/main/docs/README.md) — 同一 aggregate/IOProc 回放、buffer 映射及设备范围捕获的参考实现；不作为必选依赖，复制前核查许可证。
6. Apple：[NSAudioCaptureUsageDescription](https://developer.apple.com/documentation/bundleresources/information-property-list/nsaudiocaptureusagedescription) — 系统音频授权用途声明。
7. Apple：[SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice) — 登录启动管理。
8. ITU：[Recommendation ITU-R BS.1770](https://www.itu.int/rec/R-REC-BS.1770/en) — 音频响度与 true peak 算法标准；实施时查阅适用版本。
9. [libebur128 API header](https://github.com/jiixyj/libebur128/blob/master/ebur128/ebur128.h) — 响度测量参考库与短时指标接口，使用时固定版本并核查许可证。
10. Apple：[Audio Unit](https://developer.apple.com/documentation/audiotoolbox/audio-unit) — 可选系统 DSP 实现参考，实际参数以 SDK 为准。
11. Apple：[Notarizing macOS software before distribution](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) — 独立分发签名公证。
12. [BlackHole](https://github.com/ExistentialAudio/BlackHole) — 备选虚拟音频路由方案，不是本项目运行依赖。

### 必须保留的技术风险

- macOS 14.2 为官方 Tap API 起点；本文最低支持 14.4 是工程选择，尚未实机验证该版本与 macOS 26 的差异。首发只对实测系统和设备作兼容承诺。
- 单 aggregate 单 IOProc 能减少独立时钟同步难题，但不保证每个 USB、Bluetooth、HDMI 或双工设备均正常。
- 数字响度不等于物理音量；实时控制、短时窗、压缩和增益上限存在取舍；动态参数需要试听迭代。
- Tap 静音恢复、设备路由、权限撤销以及 macOS 26 的潜在音频异常必须实测，不能仅凭 API 文档或参考项目判定可用。
- 参考资料用于指导 API 与算法，本文没有实际编译工程、验证代码签名或完成硬件测试。代码片段为接口/逻辑示意。
