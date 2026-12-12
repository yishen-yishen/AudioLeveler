import SwiftUI

func reading(_ value: Double?, signed: Bool = false) -> String {
    guard let value else { return "—" }
    guard value.isFinite else { return "−∞" }
    let v = abs(value) < 0.05 ? 0 : value
    return String(format: signed ? "%+.1f" : "%.1f", v)
}

private struct MeterRow: View {
    let name: String
    let value: Double?
    let target: Double
    let color: Color

    private func position(_ number: Double) -> CGFloat {
        guard number.isFinite else { return 0 }
        return CGFloat(min(1, max(0, (number + 60) / 60)))
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(name).font(.callout)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.secondary.opacity(0.15))
                    Capsule().fill(color.gradient)
                        .frame(width: geo.size.width * position(value ?? -.infinity))
                    Rectangle().fill(.primary.opacity(0.65)).frame(width: 1, height: 13)
                        .offset(x: geo.size.width * position(target))
                }.frame(height: 8)
            }.frame(height: 8)
            Text(reading(value)).font(.body.monospacedDigit().weight(.medium))
                .frame(width: 45, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name + "响度")
        .accessibilityValue(value == nil ? "暂无数据" : reading(value) + " LUFS")
    }
}

private struct GainReadout: View {
    let name: String
    let value: Double?
    var signed = false
    var body: some View {
        VStack(spacing: 4) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(reading(value, signed: signed)).font(.system(size: 17, weight: .medium).monospacedDigit())
                Text("dB").font(.caption2).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}

struct Panel: View {
    @ObservedObject var model: Delegate
    @Environment(\.openSettings) private var openSettings
    private var m: ALMetrics? { model.running ? model.metrics : nil }
    private var window: String {
        guard let frames = m?.frames, let rate = model.snapshot?.rate, rate > 0 else { return "响度" }
        let elapsed = Double(frames) / rate
        return elapsed < 0.4 ? "预热中" : elapsed < 3 ? "瞬时响度" : "短时响度"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 11) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 42, height: 42).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("AudioLeveler").font(.system(size: 16, weight: .semibold))
                    Label(model.device, systemImage: "speaker.wave.2")
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).font(.caption)
                        .help(model.device)
                }
                Spacer()
                Toggle("启用音频处理", isOn: Binding(get: { model.active && !model.stopping },
                                                set: model.setEnabled))
                    .labelsHidden().toggleStyle(.switch).disabled(model.stopping)
            }
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: model.running ? "checkmark.circle.fill" :
                        model.snapshot?.phase == .failed ? "exclamationmark.triangle.fill" : "circle")
                    .foregroundStyle(model.running ? Color.green : model.snapshot?.phase == .failed ? .orange : .secondary)
                Text(model.status).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if model.snapshot?.phase == .failed && !model.active {
                    Button("重试") { model.setEnabled(true) }
                }
            }.font(.callout)
            if model.automatic {
                VStack(spacing: 12) {
                    HStack {
                        Text(window).fontWeight(.medium)
                        Spacer()
                        Text("LUFS").foregroundStyle(.secondary).font(.caption)
                    }
                    MeterRow(name: "输入", value: m?.inputLUFS, target: model.settings.targetLUFS, color: .blue)
                    MeterRow(name: "输出", value: m?.outputLUFS, target: model.settings.targetLUFS, color: .teal)
                    Divider()
                    HStack(spacing: 0) {
                        GainReadout(name: "自动增益", value: m?.gainDB, signed: true)
                        Divider()
                        GainReadout(name: "压缩衰减", value: m?.compressorDB)
                        Divider()
                        GainReadout(name: "限幅衰减", value: m?.reductionDB)
                    }.fixedSize(horizontal: false, vertical: true)
                }.padding(14).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 13))
                VStack(spacing: 7) {
                    HStack {
                        Text("目标响度")
                        Spacer()
                        Text("\(Int(model.settings.targetLUFS)) LUFS").monospacedDigit().fontWeight(.medium)
                    }
                    Slider(value: $model.settings.targetLUFS, in: -30 ... -12, step: 1) {
                        Text("目标响度")
                    } minimumValueLabel: { Text("−30") } maximumValueLabel: { Text("−12") }
                    .labelsHidden().font(.caption)
                    .accessibilityValue("\(Int(model.settings.targetLUFS)) LUFS")
                }
                Picker("均衡强度", selection: $model.settings.mode) {
                    ForEach(LevelingMode.allCases, id: \.self) { mode in Text(mode.name).tag(mode) }
                }.pickerStyle(.segmented)
                if model.settings.mode != .gentle {
                    HStack {
                        Text("动态压缩")
                        Spacer()
                        Text(model.settings.mode == .standard ? "2:1" : "4:1").foregroundStyle(.secondary)
                        Toggle("动态压缩", isOn: $model.settings.compression)
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                } else {
                    Text("轻度模式保留原始动态，关闭压缩。").foregroundStyle(.secondary).font(.caption)
                }
            } else {
                Picker("调试增益", selection: $model.gain) {
                    Text("直通").tag(Float(1))
                    Text("半幅").tag(Float(0.5))
                    Text("静音").tag(Float(0))
                }.pickerStyle(.segmented)
            }
            Divider()
            HStack {
                Button("设置…", systemImage: "gearshape") {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                }.keyboardShortcut(",", modifiers: .command)
                Spacer()
                Button("退出", systemImage: "power") { NSApp.terminate(nil) }
                    .keyboardShortcut("q", modifiers: .command)
            }.buttonStyle(.borderless)
        }.padding(18).frame(width: 354)
        .onAppear { model.refreshDevice() }
    }
}
