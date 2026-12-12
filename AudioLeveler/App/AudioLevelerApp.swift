import SwiftUI

final class Delegate: NSObject, NSApplicationDelegate, ObservableObject {
    let engine = Controller()
    @Published var active = false
    @Published var status = "已停用"
    @Published var details = ""
    @Published var automatic = true
    @Published var mode: UInt32 = 1
    @Published var compression = true
    @Published var target = -18.0
    @Published var levels = "—"
    @Published var gain: Float = 1

    override init() {
        super.init()
        engine.meter = { [weak self] value, rate in
            guard let value else { self?.levels = "—"; return }
            func display(_ v: Double) -> String {
                v.isFinite ? String(format: "%.1f", v) : "−∞"
            }
            let seconds = Double(value.frames) / rate
            let window = seconds < 0.4 ? "预热" : seconds < 3 ? "瞬时" : "短时"
            self?.levels = """
            \(window) LUFS   \(display(value.inputLUFS)) → \(display(value.outputLUFS))
            RMS dBFS   \(display(value.inputRMS)) → \(display(value.outputRMS))
            峰值 dBFS   \(display(value.inputPeak)) → \(display(value.outputPeak))
            AGC \(display(value.gainDB)) dB    压缩 \(display(value.compressorDB)) dB    限幅 \(display(value.reductionDB)) dB
            """
        }
        engine.update = { [weak self] state, report, running in
            self?.status = state
            self?.details = report
            self?.active = running
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleepSoon(_:)),
                           name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(woke(_:)),
                           name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func sleepSoon(_ notification: Notification) { engine.willSleep() }
    @objc private func woke(_ notification: Notification) { engine.didWake() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        engine.stop { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

@main struct AudioLevelerApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        MenuBarExtra("AudioLeveler", systemImage: "waveform") {
            Panel(model: delegate)
        }.menuBarExtraStyle(.window)
    }
}

struct Panel: View {
    @ObservedObject var model: Delegate
    var engine: Controller { model.engine }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AudioLeveler · M3.2").font(.headline)
            Text(model.status).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Picker("处理", selection: $model.automatic) {
                Text("自动均衡").tag(true)
                Text("固定增益").tag(false)
            }.pickerStyle(.segmented).disabled(model.active)
            if model.automatic {
                Picker("强度", selection: $model.mode) {
                    Text("轻度").tag(UInt32(0))
                    Text("标准").tag(UInt32(1))
                    Text("强力").tag(UInt32(2))
                }.pickerStyle(.segmented).disabled(model.active)
                if model.mode != 0 {
                    Toggle(model.mode == 1 ? "动态压缩 2:1" : "动态压缩 4:1",
                           isOn: $model.compression).disabled(model.active)
                }
                Stepper("目标 \(Int(model.target)) LUFS", value: $model.target,
                        in: -30 ... -12, step: 1).disabled(model.active)
                Text(model.levels).font(.system(.caption, design: .monospaced))
                Text("停用后可切换模式和目标。固定增益模式不经过限幅。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Picker("固定增益", selection: $model.gain) {
                    Text("1 直通").tag(Float(1))
                    Text("0.5").tag(Float(0.5))
                    Text("0 静音").tag(Float(0))
                }.pickerStyle(.segmented).onChange(of: model.gain) { _, g in engine.setGain(g) }
            }
            Text("仅处理系统声音，不录制或上传。无声时请停用。").font(.caption)
            if !model.details.isEmpty {
                ScrollView { Text(model.details).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                    .frame(height: 144)
            }
            HStack {
                Button(model.active ? "停用" : "启用") {
                    if model.active {
                        model.status = "停止中…"
                        engine.stop()
                    } else {
                        model.active = true
                        model.status = "启动中，请留意系统授权提示…"
                        engine.setGain(model.gain)
                        let params = ALParams(targetLUFS: model.target, mode: model.mode,
                                              compression: model.compression && model.mode != 0 ? 1 : 0, boostLimit: 15, revision: 0)
                        engine.enable(params: model.automatic ? params : nil)
                    }
                }
                Button("权限设置") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
            }
        }.padding().frame(width: 370)
    }
}
