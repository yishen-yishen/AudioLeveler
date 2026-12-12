# AudioLeveler

macOS 14.4+ 开发目标。M1 固定增益实验，尚未验收。使用 Xcode 打开 AudioLeveler.xcodeproj，选择 AudioLeveler 和 My Mac。Apple Silicon 本机构建与测试如下。

```sh
for config in Debug Release; do
  xcodebuild -project AudioLeveler.xcodeproj -scheme AudioLeveler -configuration "$config" -destination 'platform=macOS,arch=arm64' -derivedDataPath ./build build test || break
done
open build/Build/Products/Debug/AudioLeveler.app
```

菜单栏波形图标打开调试面板。首次启动保持关闭。仅在准备好试听时点击启用，按系统提示授权。更换构建后本地临时签名可能需要重新授权。测试方法见 [测试计划](docs/TEST_PLAN.md)，结果见 [实测记录](docs/HARDWARE_TEST_RESULTS.md)。

仅支持单一立体声输出流、原生 packed Float32。无物理输入时支持交错和双平面回调；双工设备仅接受单声道物理输入后接独立双声道 Tap 的布局。启用后若出现回声、持续静音或设备变化，请立即停用。没有自动增益、限幅或设备自动重建。

离线内存检查可运行

```sh
xcodebuild -project AudioLeveler.xcodeproj -scheme AudioLeveler -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath ./build/asan -enableAddressSanitizer YES test
```
