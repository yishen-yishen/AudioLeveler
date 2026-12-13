# AudioLeveler

macOS 14.4+ 开发目标。0.4.2（M4）本地试用版，长稳与多设备兼容性仍在验收。使用 Xcode 打开 AudioLeveler.xcodeproj，选择 AudioLeveler 和 My Mac。Apple Silicon 本机构建与测试如下。

```sh
for config in Debug Release; do
  xcodebuild -project AudioLeveler.xcodeproj -scheme AudioLeveler -configuration "$config" -destination 'platform=macOS,arch=arm64' -derivedDataPath ./build build test || break
done
sh Tools/package.sh
```

解压 build/dist/AudioLeveler-0.4.2.zip，将 AudioLeveler.app 放入“应用程序”，退出旧版后打开。请勿同时运行多个副本。本地临时签名，未做 Developer ID 签名或公证。点击菜单栏波形图标打开面板。首次启动保持关闭。仅在准备好试听时点击启用，按系统提示授权。更换构建后本地临时签名可能需要重新授权。测试方法见 [测试计划](docs/TEST_PLAN.md)，结果见 [实测记录](docs/HARDWARE_TEST_RESULTS.md)。

仅支持单一立体声输出流、原生 packed Float32。无物理输入时支持交错和双平面回调；双工设备仅接受单声道物理输入后接独立双声道 Tap 的布局。默认输出或流布局变化后尝试重建。若出现回声或持续静音，请立即停用。

离线内存检查可运行

```sh
xcodebuild -project AudioLeveler.xcodeproj -scheme AudioLeveler -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath ./build/asan -enableAddressSanitizer YES test
```

## 全局快捷键

从菜单栏打开「设置 → 通用 → 全局快捷键」，分别点击「启动均衡」「停止均衡」右侧的录制按钮。默认均不绑定。可用 ⌃⌥S 和 ⌃⌥X 等组合，或单独使用 F1–F20。系统将功能键用于亮度、音量等操作时可能需要同时按 Fn。按 Esc 取消，按 Delete 或点击清除按钮解绑。修改立即保存，应用重启后重新注册。

快捷键仅在 AudioLeveler 运行时生效。停止均衡会恢复原声，应用仍在后台运行。重复按同一动作不会反向切换。使用系统全局热键注册，不安装全局键盘监听。若新组合注册失败，原绑定保留。系统保留组合可能直接被拦截，请避开其他应用的常用快捷键。

快捷键启动或停用后，鼠标所在屏幕下方会显示约 1.6 秒的状态提示。录制时不会触发启停操作。

## 菜单栏与设置

「设置 → 通用 → 启动」可隐藏菜单栏图标。应用运行时，从访达或 Spotlight 再次打开 AudioLeveler 即可返回设置，关闭此开关恢复图标。

在菜单栏开启均衡。自动模式默认 -18 LUFS，可选 -30 至 -12 LUFS。面板按输入 → 输出显示数字域测量。前 400 ms 预热，之后显示瞬时响度，满 3 秒显示短时响度。自动模式包含 5 ms 前瞻样本峰值限幅，固定增益仅在 Debug 的设置 → 诊断中可选，需先停用，调试直通不含限幅。

执行 `sh Tests/offline.sh` 运行 C++17 离线测试。如需独立响度对照，把 [libebur128 v1.2.6](https://github.com/jiixyj/libebur128/releases/tag/v1.2.6) 解压至临时目录，将 EBUR128_SRC 指向含 ebur128.c 的目录。

```sh
EBUR128_SRC=/tmp/al-ref/libebur128-1.2.6/ebur128 sh Tests/offline.sh
```

参见 [M2 结果与测试条件](docs/M2.md)。

### 本地更新后没有授权弹窗

本地 ad hoc 签名随构建内容变化。若之前允许过，升级后连续出现首个回调超时，先确认运行的是预期版本，检查“系统设置 → 隐私与安全性 → 屏幕与系统音频录制”。仅当需要清除本应用旧的系统音频授权决定时，退出 AudioLeveler 后执行以下命令，再重开并点击启用。此操作不会自动批准授权。

```sh
tccutil reset AudioCapture local.yishen.AudioLeveler
```

不要重置全部隐私设置。使用同一稳定开发签名可减少升级时的身份变化。没有首个回调也可能是设备原因，请保留调试面板首行和完整错误。

播放期间可直接选择轻度（最大 +6 dB，无压缩）、标准（最大 +12 dB，2:1）或强力（最大 +15 dB，4:1）。标准和强力可单独关闭压缩。压缩与限幅显示各自的衰减量。待机时不会自动接管，睡前释放，唤醒后仅在此前启用时恢复。首次授权后如仍超时，请在有媒体播放时再点击一次启用，已有弹窗且已允许时无需反复重置授权。

打开“设置 → 通用”可选择登录启动、恢复上次启用状态或进一步限制最大增益。两项启动选项默认关闭。恢复音频默认设置不会修改它们。“设置 → 诊断”显示实时回调、错误、版本与设备详情。需要反馈时使用“复制诊断摘要”，本地详情含设备标识，请勿直接公开。

参见 [M3 验收记录](docs/M3.md) 与 [M4 实施与测试](docs/M4.md)。
