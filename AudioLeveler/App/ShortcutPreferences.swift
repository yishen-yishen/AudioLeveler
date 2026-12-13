import SwiftUI

@MainActor
final class ShortcutController: ObservableObject {
    private let registry = HotKeyRegistry()
    private lazy var bindings = ShortcutBindings(defaults: .standard, register: registry.register)
    private var monitor: Any?
    @Published private(set) var shortcuts = [ShortcutAction: GlobalShortcut]()
    @Published private(set) var recording: ShortcutAction?
    @Published private(set) var errors = [ShortcutAction: String]()

    func start(perform: @escaping (ShortcutAction) -> Void) {
        registry.onPress = { [weak self] action in
            guard let self else { return }
            if let recording = self.recording {
                // Already registered combinations can bypass the local NSEvent monitor.
                if let value = self.shortcuts[action] { self.save(value, for: recording) }
            } else {
                perform(action)
            }
        }
        for action in ShortcutAction.allCases {
            do { try bindings.restore(action) }
            catch { errors[action] = error.localizedDescription }
        }
        shortcuts = bindings.values
    }

    func record(_ action: ShortcutAction) {
        cancel()
        recording = action
        errors[action] = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let action = self.recording else { return event }
            if event.isARepeat { return nil }
            if event.keyCode == 53 { self.cancel(); return nil }
            if event.keyCode == 51 && event.modifierFlags.intersection([.control,.shift,.command,.option]).isEmpty {
                self.save(nil, for: action)
                return nil
            }
            do {
                let shortcut = try GlobalShortcut(code: event.keyCode, flags: event.modifierFlags,
                                                  characters: event.charactersIgnoringModifiers)
                self.save(shortcut, for: action)
            } catch { self.errors[action] = error.localizedDescription }
            return nil
        }
    }

    func save(_ value: GlobalShortcut?, for action: ShortcutAction) {
        do {
            try bindings.assign(value, to: action)
            shortcuts = bindings.values
            errors[action] = nil
            cancel()
        } catch { errors[action] = error.localizedDescription }
    }

    func cancel() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
    }

    func close() {
        cancel()
        bindings.close()
        registry.close()
    }
}

struct ShortcutPreferences: View {
    @ObservedObject var model: ShortcutController

    var body: some View {
        Form {
            Section {
                ForEach(ShortcutAction.allCases, id: \.self) { action in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(action.title)
                            Spacer()
                            if model.recording == action {
                                Text("请按快捷键…").foregroundStyle(Color.accentColor)
                                Button("取消") { model.cancel() }
                            } else {
                                Button {
                                    model.record(action)
                                } label: {
                                    Text(model.shortcuts[action]?.display ?? "录制快捷键")
                                        .fontWeight(.medium).frame(minWidth: 108)
                                }.accessibilityLabel(action.title + "，" + (model.shortcuts[action]?.display ?? "录制快捷键"))
                                .help("点击录制新快捷键")
                                Button {
                                    model.save(nil, for: action)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                }.buttonStyle(.borderless)
                                .disabled(model.shortcuts[action] == nil && model.errors[action] == nil)
                                .help("清除快捷键").accessibilityLabel("清除" + action.title + "快捷键")
                            }
                        }
                        if let error = model.errors[action] {
                            Text(error).font(.callout).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } header: {
                Text("全局快捷键")
            } footer: {
                Text("AudioLeveler 运行时，在其他应用中也能启动或停止均衡。停止均衡会恢复原声，应用仍保留在菜单栏。")
            }
            Section("录制方式") {
                Text("点击录制按钮，按住 ⌘、⌥ 或 ⌃ 再按一个键。也可以使用 F1–F20。")
                Text("按 Esc 取消，按 Delete 清除。请避开系统或常用应用的快捷键。")
            }
        }
        .formStyle(.grouped)
        .onDisappear { model.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            model.cancel()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            model.cancel()
        }
    }
}
