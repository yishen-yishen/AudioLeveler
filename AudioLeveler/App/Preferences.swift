import SwiftUI
import ServiceManagement

struct Preferences: View {
    private let authorEmail = "yishen@mdashen.com"
    private let repository = "https://github.com/yishen-yishen/AudioLeveler.git"
    @ObservedObject var model: Delegate
    @State private var copied = false
    private var version: String {
        let info = Bundle.main.infoDictionary
        let number = info?["CFBundleShortVersionString"] as? String ?? "—"
        return number + (info?["AudioLevelerVersionSuffix"] as? String ?? "")
    }
    private var needsApproval: Bool { model.login == .requiresApproval }

    var body: some View {
        TabView {
            Form {
                Section("启动") {
                    Toggle("登录时打开 AudioLeveler", isOn: Binding(
                        get: { model.login == .enabled || needsApproval }, set: model.changeLogin))
                    if needsApproval || model.login == .notFound {
                        Text(needsApproval ? "需要在系统设置中允许登录项。" : "系统未找到登录项，请检查 App 安装位置。")
                        Button("打开登录项设置") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    if !model.loginError.isEmpty { Text(model.loginError).foregroundStyle(.red) }
                    Toggle("启动时恢复上次启用状态", isOn: $model.settings.restoreEnabledOnLaunch)
                    Toggle("隐藏菜单栏图标", isOn: $model.hideMenuBarIcon)
                    if model.hideMenuBarIcon {
                        Text("再次打开 AudioLeveler 即可回到设置。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                ShortcutPreferences(model: model.shortcuts)
                Section("自动增益") {
                    Toggle("额外限制最大增益", isOn: Binding(
                        get: { model.settings.boostLimit != nil },
                        set: { model.settings.boostLimit = $0 ? model.settings.mode.maxBoost : nil }))
                    if let limit = model.settings.boostLimit {
                        Stepper("增益上限  +\(limit) dB", value: Binding(
                            get: { model.settings.boostLimit ?? 0 },
                            set: { model.settings.boostLimit = $0 }), in: 0...15)
                    }
                    Text("当前模式最多提升 \(model.settings.effectiveBoost) dB。样本峰值上限为 −1 dBFS。")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("恢复音频默认设置") {
                        var defaults = AudioSettings()
                        defaults.restoreEnabledOnLaunch = model.settings.restoreEnabledOnLaunch
                        defaults.lastEnabled = model.settings.lastEnabled
                        model.settings = defaults
                    }
                }
                Section("隐私") {
                    Text("仅在本机实时处理默认输出的声音，不录制、不上传。停用或退出后释放音频接管。")
                    Button("系统音频录制权限…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                Section("作者信息") {
                    if let address = URL(string: "mailto:\(authorEmail)") {
                        LabeledContent("邮箱") {
                            Link(authorEmail, destination: address).textSelection(.enabled)
                        }
                    }
                    if let url = URL(string: repository) {
                        LabeledContent("GitHub") {
                            Link(repository, destination: url)
                                .font(.callout)
                                .textSelection(.enabled)
                        }
                    }
                }
            }.formStyle(.grouped).tabItem { Label("通用", systemImage: "gearshape") }
            Form {
                Section("AudioLeveler \(version)") {
                    LabeledContent("状态", value: model.status)
                    LabeledContent("设备", value: model.device)
                    if let s = model.snapshot {
                        LabeledContent("会话序号", value: "\(s.generation)")
                        if s.rate > 0 {
                            LabeledContent("采样率 / 缓冲区", value: "\(Int(s.rate)) Hz / \(s.bufferFrames) 帧")
                        }
                        LabeledContent("有效回调 / 异常", value: "\(s.ticks) / \(s.errors)")
                        if !s.reason.isEmpty { LabeledContent("最近重建", value: s.reason) }
                    }
                    if let m = model.metrics, let rate = model.snapshot?.rate, rate > 0 {
                        LabeledContent("已处理", value: "\(Int(Double(m.frames)/rate)) 秒")
                        LabeledContent("峰值 · 输入 → 输出", value: "\(reading(m.inputPeak)) → \(reading(m.outputPeak)) dBFS")
                        LabeledContent("无效样本", value: "\(m.invalid)")
                    }
                }
                if let s = model.snapshot {
                    Section {
                        Button(copied ? "已复制诊断摘要" : "复制诊断摘要") {
                            let board = NSPasteboard.general
                            board.clearContents()
                            copied = board.setString(s.diagnosticSummary(version: version), forType: .string)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                        }
                        Text("摘要不含设备名称、标识、原始日志或音频内容。").foregroundStyle(.secondary)
                    }
                }
                Section("本地设备详情 · 含设备标识") {
                    Text(model.snapshot?.details.isEmpty == false ? model.snapshot?.details ?? "" : "启用后显示音频格式与缓冲区映射。")
                        .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
                #if DEBUG
                Toggle("调试固定增益（绕过限幅）", isOn: Binding(
                    get: { !model.automatic }, set: { model.automatic = !$0 })).disabled(model.active)
                #endif
            }.formStyle(.grouped).tabItem { Label("诊断", systemImage: "waveform.path.ecg") }
        }
        .padding().frame(width: 490, height: 560)
        .onAppear { model.login = SMAppService.mainApp.status; model.refreshDevice() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.login = SMAppService.mainApp.status
        }
    }
}
