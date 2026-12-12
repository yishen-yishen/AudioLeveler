import SwiftUI

final class Delegate: NSObject, NSApplicationDelegate, ObservableObject {
    let engine = Controller()
    @Published var active = false
    @Published var status = "已停用"
    @Published var details = ""
    @Published var gain: Float = 1

    override init() {
        super.init()
        engine.update = { [weak self] state, report, running in
            self?.status = state
            self?.details = report
            self?.active = running
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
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
            Text("AudioLeveler · M1").font(.headline)
            Text(model.status).textSelection(.enabled)
            Picker("固定增益", selection: $model.gain) {
                Text("1 直通").tag(Float(1))
                Text("0.5").tag(Float(0.5))
                Text("0 静音").tag(Float(0))
            }.pickerStyle(.segmented).onChange(of: model.gain) { _, g in engine.setGain(g) }
            Text("仅实时处理系统播放声音，不录制或上传。若无声请停用，并检查系统设置 → 隐私与安全性 → 屏幕与系统音频录制。").font(.caption)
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
                        engine.enable()
                    }
                }
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
            }
        }.padding().frame(width: 370)
    }
}
