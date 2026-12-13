# 2026-12-12 开发记录

## M0

Mac mini，Apple M4 arm64，macOS 27.2.1 (26B131)，Xcode 27.2 (27B52)，SDK 27.2，Apple Swift 6.4.2。沙盒内 system_profiler 列表为空，获准在沙盒外只读查询后确认 BT818Pro 为默认输出，48 kHz，1 入 2 出。另有 PHL 288E2 和内建扬声器。14.4 和 26 未测。

xcodebuild -list 确认三个 target 及共享 scheme。首次构建缺少 PRODUCT_NAME，Swift 模块名为空且找不到宿主，改为 TARGET_NAME。

静态库符号未被宿主引用时测试链接失败，已让测试直接链接 AudioDSP。宿主 Debug 1/1 通过，Release 编译成功但 ad hoc 签名下 Hardened Runtime 拒绝加载不同 Team 的 XCTest。改用独立测试 bundle，共享音频源文件，保留 App 安全设置。
最终 Debug / Release 均 BUILD SUCCEEDED，独立 XCTest 各 1/1 通过（C ABI 版本）。

## M1

独立只读探针调用项目 HAL.swift，得到当前设备 ID 80、BT818Pro、AppleUSBAudioEngine UID（省略硬件序列号）、512 frames。当前进程 PID 翻译返回非零对象 130。ID 仅供本次记录。未创建 Tap。

| 方向 | ABL | 起始声道 | ASBD |
|---|---|---|---|
| 设备输出 | [2] | 1 | 48000 Hz, lpcm flags 9, Float32, 2 ch, 8 B/frame, 1 frame/packet, 8 B/packet |
| 设备输入 | [1] | 1 | 48000 Hz, lpcm flags 9, Float32, 1 ch, 4 B/frame, 1 frame/packet, 4 B/packet |

初次编译 IOProc 指针签名不匹配，改为 C 侧提供 AudioDeviceIOProc 后修复。Debug 首轮 5/5 通过。已发起打开 Debug App，默认不接管。

进程查询确认 Debug App 启动。Release codesign 显示 adhoc,runtime。Xcode 报告 AppIntents 元数据提取跳过，工程未使用 AppIntents。第二轮 Debug、Release 及 Debug Address Sanitizer 各 6/6 通过。随后增加拒绝同形双工流的测试。

| 实机项目 | 状态 | 证据或待采集内容 |
|---|---|---|
| 默认设备查询、虚拟格式、PID 翻译 | PASS | 仅限上面的只读探针 |
| 系统音频授权、拒绝和撤销 | NOT TESTED | 等待手动启用及系统提示 |
| Tap ASBD、私有聚合设备、实际 IOProc ABL | NOT TESTED | 预期 [1,2] → [2]、Tap 索引 1，尚无实测 |
| 1 / 0.5 / 0、无原声泄漏、无回环、无麦克风混入 | NOT TESTED | 需要回调计数、数字幅度与人工听感 |
| 停用及正常退出恢复原声、默认 UID 保持 | NOT TESTED | 分别记录两次结果 |
| 强退、模拟崩溃及 HAL 分阶段失败回滚 | NOT TESTED | 离线上下文释放测试不覆盖 HAL |
| §11.2 其余外设、长稳及压力项目 | NOT TESTED | 未开展 |

M1 实机门槛未通过，暂停 M2–M4。

最终版本 Debug / Release 构建成功，XCTest 各 7/7，Debug Address Sanitizer 7/7，均 0 失败。覆盖 ABI、四种交错/平面转换与固定增益、双工映射、同形拒绝、格式拒绝、上下文幂等清理、异常帧数和非有限样本。已打开的初版进程先于同形拒绝修改，正式试听请退出后重开最新构建。

### M1 后续用户反馈

用户实机确认音频接管、回放和退出恢复可行，授权进入 M2。以上三项按用户反馈记录。具体设备、Tap ASBD、增益实测值、无串音、强退与长稳等未单独反馈的项目保留待测。

### M2.1 授权排查

已备份旧版，安装并核验 1bda805 的 Release 构建，按用户授权仅对 local.yishen.AudioLeveler 重置 AudioCapture。21:17:56 系统记录 AudioCapture 提示，21:18:03 返回 authValue=2，随后首轮 10 秒无回调并清理。21:18:43 和 21:19:19 再次 Started，分别约 19 秒、14 秒后 Stopped，未再记录 HAL 超时。日志不能证明听感。未开启麦克风权限。

单独布局探针未启动音频，设置 channels-in=0 后仍为 [1] 入 [2] 出，设备 hog owner 为 -1，聚合设备销毁返回 0。不能依赖该键去掉物理输入。已授权后的启动仍有麦克风检查，不能据此断言缺少麦克风授权导致启动失败。

用户确认已安装 M2.1 弹出授权提示，允许后有声音。系统音频授权与可闻回放 PASS。跨视频自动均衡听感、长稳及 M2.2 自动重试仍待验证。为保留已授权签名，未再次替换 /Applications 版本。

用户随后确认 M2 日常试听测试正常，进入 M3。未逐项反馈的稳定性和外设矩阵仍待验证。

### M3（2026-12-12）

- 0375ae0 Release 安装到 /Applications，旧 M2.1 备份位于 build/backups/AudioLeveler-M2.1-20261212-2136.zip，压缩包检验通过。新签名和可执行文件比对通过，仅重置本应用系统音频授权。
- 工作区 Debug、Release、Debug ASan 各 18/18。独立 git archive Release 构建成功，加载测试包时 dyld 等待文件操作，等待结束后 Xcode 和直接 xctest 均 18/18 通过。三采样率离线 ASan/UBSan 通过，libebur128 最大偏差 4.29e-8 LU。
- 21:37:39 触发系统授权，首次启动及紧接的一次自动重试没有成功，21:37:55 报错。21:38:54 与 21:39:00 两次手动启用均出现 Started 和后续 Stopped。仅凭日志无法确认听感。实机多轮启停、设备拔插、强退、睡眠唤醒及长稳待验收。

### M3.2 内建扬声器

用户在切换至 Mac mini Speakers 时报告“无法核实立体声映射 [2]”。实测 BuiltInSpeakerDevice 无输入，输出和聚合 Tap 均为 48 kHz 双声道 Float32。聚合输出起始声道 1、输入起始声道 3。旧代码回归测试确实失败。修复后同机非静音探针通过 Session.resolve，未启动 IO，详细数据见 M3.md。

已校验旧版备份 build/backups/AudioLeveler-M3-20261212-2144.zip。已安装 71b686b Release，核对签名和二进制，单独重置本应用 AudioCapture 并启动。实际听感与探针结果分别记录。

用户确认 M3.2 内建扬声器实机测试正常。多轮设备切换、强退、长稳等未逐项确认的测试继续保留。

### M4 本地安装与待验收项

已备份 M3.2，安装 0.4.0 (4)，从压缩包解出的程序与本地 Release 可执行文件一致，签名验证通过。进程已进入首次用途说明窗口。按用户选择只重置 AudioLeveler 的系统音频授权，没有更改系统登录项。未观察到新版实际回放和登录启动，继续待用户验证。

工作区 Debug、Release、ASan 各 24/24。独立 git archive c68cfee 的 Release 构建图标完整，Xcode 加载测试包时报告等待诊断设置警告，最终测试 24/24 通过。模拟界面快照使用合成数值，不能替代真实音频实测。

### 2026-12-13 · 0.4.1 全局快捷键

Debug、Release、Debug ASan 各 26/26。系统注册探针临时注册 ⌃⌥⇧⌘F20，验证重复注册失败、注销、重新注册和过期事件过滤。独立 AppKit 进程通过本地合成按键验证 Esc、录制、冲突、重建控制器恢复和 Delete 清除。已离屏检查快捷键页。真实键盘跨应用操作与声音变化仍待人工确认。

已校验 build/backups/AudioLeveler-0.4.0-20261213-1929.zip 和 build/dist/AudioLeveler-0.4.1.zip。按用户选择安装 0.4.1 (5)，仅重置本应用 AudioCapture。已验证签名、安装后二进制、版本和运行路径。无预设组合，未开启全局输入监听。

### 2026-12-13 · 0.4.2 通用设置与快捷键反馈

- Debug、Release、Debug ASan 各 28/28。核对通用页离屏预览，快捷键位于启动和自动增益之间。独立 AppKit 进程检查隐藏偏好保存和两次重开设置窗口。
- 独立测试进程展示模拟启停提示，确认替换旧提示、约 1.6 秒后自动消失且未抢焦点。测试未操控真实音频。实际跨应用热键及访达重开联动待用户确认。
- 已验证 0.4.1 备份 build/backups/AudioLeveler-0.4.1-20261213-1940.zip，安装 build/dist/AudioLeveler-0.4.2.zip。核对签名、二进制、版本 0.4.2 (6) 和运行路径，仅重置本应用 AudioCapture。

### 2026-12-13 · 0.4.3 隐藏图标回归

隔离运行 0.4.2 的菜单栏场景并设置隐藏，偏好已为 true，屏幕内仍存在一个可见状态栏窗口，复现用户问题。上次只验证偏好和重开窗口，未验证实际图标。改用 AppKit 后，同样测试显示可见状态栏窗口 1 → 0 → 1，隐藏后再启动为 0。已验证模拟点击打开面板、打开设置、隐藏时重开设置。新增独立回归探针通过 3 轮显隐和 300 次隐藏后的图标刷新。未覆盖多显示器。

Debug、Release、ASan 各 28/28。已校验 build/backups/AudioLeveler-0.4.2-20261213-1947.zip，安装 0.4.3 (7)，仅重置本应用 AudioCapture。已验证安装版本、签名、可执行文件及运行进程。安装后读取隐藏开关为关闭，未替用户改变该偏好。
