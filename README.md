# AudioLeveler

macOS 14.4+ 开发目标。M3 自动响度均衡调试版，设备恢复与长稳仍在验收。使用 Xcode 打开 AudioLeveler.xcodeproj，选择 AudioLeveler 和 My Mac。Apple Silicon 本机构建与测试如下。

```sh
for config in Debug Release; do
  xcodebuild -project AudioLeveler.xcodeproj -scheme AudioLeveler -configuration "$config" -destination 'platform=macOS,arch=arm64' -derivedDataPath ./build build test || break
done
open build/Build/Products/Debug/AudioLeveler.app
```

菜单栏波形图标打开调试面板。首次启动保持关闭。仅在准备好试听时点击启用，按系统提示授权。更换构建后本地临时签名可能需要重新授权。测试方法见 [测试计划](docs/TEST_PLAN.md)，结果见 [实测记录](docs/HARDWARE_TEST_RESULTS.md)。

仅支持单一立体声输出流、原生 packed Float32。无物理输入时支持交错和双平面回调；双工设备仅接受单声道物理输入后接独立双声道 Tap 的布局。默认输出或流布局变化后尝试重建。若出现回声或持续静音，请立即停用。

离线内存检查可运行

```sh
xcodebuild -project AudioLeveler.xcodeproj -scheme AudioLeveler -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath ./build/asan -enableAddressSanitizer YES test
```

## M3 调试

停用时选择自动均衡或固定增益。自动模式默认 -18 LUFS，可选 -30 至 -12 LUFS。面板按输入 → 输出显示数字域测量。前 400 ms 预热，之后显示瞬时响度，满 3 秒显示短时响度。自动模式包含 5 ms 前瞻样本峰值限幅，固定增益沿用 M1 直通，不含限幅。切换模式需先停用。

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

停用后可选轻度（最大 +6 dB，无压缩）、标准（最大 +12 dB，2:1）或强力（最大 +15 dB，4:1）。标准和强力可单独关闭压缩。压缩与限幅显示各自的衰减量。待机时不会自动接管，睡前释放，唤醒后仅在此前启用时恢复。首次授权后如仍超时，请在有媒体播放时再点击一次启用，已有弹窗且已允许时无需反复重置授权。

参见 [M3 验收记录](docs/M3.md)。
