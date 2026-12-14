import SwiftUI
import ServiceManagement

@MainActor
final class Delegate: NSObject, NSApplicationDelegate, ObservableObject {
    let engine = Controller()
    let shortcuts = ShortcutController()
    let menuBar = MenuBarItem()
    static let iconPreference = "AudioLeveler.hideMenuBarIcon"
    @Published var hideMenuBarIcon = UserDefaults.standard.bool(forKey: Delegate.iconPreference) {
        didSet {
            guard hideMenuBarIcon != oldValue else { return }
            UserDefaults.standard.set(hideMenuBarIcon, forKey: Self.iconPreference)
            menuBar.setVisible(!hideMenuBarIcon, running: running)
        }
    }
    private var preferencesWindow: NSWindow?
    private let store = SettingsStore(defaults: .standard)
    private var revision: UInt64 = 1
    private var terminating = false
    private var feedback = ShortcutFeedback()
    private lazy var toast = ShortcutToast()
    @Published var settings: AudioSettings {
        didSet {
            guard settings != oldValue else { return }
            store.save(settings)
            guard active, automatic, settings.targetLUFS != oldValue.targetLUFS ||
                  settings.mode != oldValue.mode || settings.compression != oldValue.compression ||
                  settings.boostLimit != oldValue.boostLimit else { return }
            revision &+= 1
            engine.adjust(settings.parameters(revision: revision))
        }
    }
    @Published private(set) var snapshot: EngineSnapshot?
    @Published private(set) var metrics: ALMetrics?
    @Published private(set) var active = false
    @Published private(set) var stopping = false
    @Published private(set) var device = "系统默认输出"
    @Published var automatic = true
    @Published var gain: Float = 1 { didSet { engine.setGain(gain) } }
    @Published var login = SMAppService.mainApp.status
    @Published var loginError = ""
    var applying: Bool { active && automatic && metrics?.revision != revision }
    var running: Bool { active && !stopping && snapshot?.phase == .running }
    var status: String {
        if stopping { return "正在停用…" }
        if running { return applying ? "正在应用参数…" : "运行中" }
        if active && snapshot?.enabled != true { return "正在启动…" }
        return snapshot?.status ?? "已停用"
    }

    override init() {
        settings = store.load()
        super.init()
        engine.meter = { [weak self] value, _ in self?.metrics = value }
        engine.update = { [weak self] value in
            guard let self, !self.terminating else { return }
            self.snapshot = value
            self.menuBar.update(running: value.phase == .running)
            if let result = self.feedback.receive(value.phase) {
                self.toast.show(result)
            }
            if !value.device.isEmpty { self.device = value.device }
            if !self.stopping {
                self.active = value.enabled
                if (value.phase == .running || value.phase == .waiting) && self.settings.lastEnabled != self.automatic {
                    self.settings.lastEnabled = self.automatic
                }
                if value.phase == .failed { self.settings.lastEnabled = false }
            }
        }
    }

    func refreshDevice() {
        engine.currentOutput { [weak self] name in self?.device = name }
    }

    func setEnabled(_ on: Bool) {
        feedback.cancel()
        applyEnabled(on)
    }

    private func handleShortcut(_ action: ShortcutAction) {
        guard !terminating, !stopping else { return }
        let on = action == .start
        if on == active {
            if running { toast.show(.started) }
            else if snapshot?.phase == .waiting && active { toast.show(.waiting) }
            else if !active { toast.show(.stopped) }
            else { feedback.request(action) }
            return
        }
        toast.dismiss()
        feedback.request(action)
        applyEnabled(on)
    }

    private func applyEnabled(_ on: Bool) {
        guard !terminating, !stopping, on != active else { return }
        if on {
            active = true
            metrics = nil
            engine.setGain(gain)
            engine.enable(params: automatic ? settings.parameters(revision: revision) : nil)
        } else {
            stopping = true
            settings.lastEnabled = false
            engine.stop { [weak self] in
                guard let self else { return }
                self.active = self.snapshot?.enabled ?? false
                self.stopping = false
                self.refreshDevice()
            }
        }
    }

    func changeLogin(_ enabled: Bool) {
        loginError = ""
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { loginError = error.localizedDescription }
        login = SMAppService.mainApp.status
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar.makeContent = { [weak self] in
            guard let self else { return NSViewController() }
            let host = NSHostingController(rootView: Panel(model: self))
            host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
            return host
        }
        menuBar.setVisible(!hideMenuBarIcon, running: running)
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleepSoon(_:)),
                           name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(woke(_:)),
                           name: NSWorkspace.didWakeNotification, object: nil)
        refreshDevice()
        if !UserDefaults.standard.bool(forKey: "introShown") {
            let alert = NSAlert()
            alert.messageText = "从菜单栏开始使用 AudioLeveler"
            alert.informativeText = "点击菜单栏的波形图标，开启自动均衡。首次启用时，请允许系统音频录制。声音仅在本机实时处理，不保存、不上传。关闭开关即可恢复原声。"
            alert.addButton(withTitle: "知道了")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            UserDefaults.standard.set(true, forKey: "introShown")
        }
        shortcuts.start { [weak self] action in
            self?.handleShortcut(action)
        }
        if settings.shouldResume { setEnabled(true) }
    }

    @objc private func sleepSoon(_ notification: Notification) { engine.willSleep() }
    @objc private func woke(_ notification: Notification) { engine.didWake() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // Finder sends a reopen event when the app is already running. Keep the
    // user's hidden preference and give them a way back even without hotkeys.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard hideMenuBarIcon else { return true }
        showPreferences()
        return false
    }

    func showPreferences() {
        menuBar.closePanel()
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: {
            $0.canBecomeKey && ($0.isVisible || $0.isMiniaturized) && !($0 is NSPanel)
        }) ?? preferencesWindow {
            window.makeKeyAndOrderFront(nil)
        } else {
            let window = NSWindow(contentViewController: NSHostingController(rootView: Preferences(model: self)))
            window.title = "AudioLeveler 设置"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            preferencesWindow = window
            window.makeKeyAndOrderFront(nil)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        terminating = true
        menuBar.setVisible(false, running: false)
        feedback.cancel()
        toast.dismiss()
        shortcuts.close()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        engine.stop { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

@main struct AudioLevelerApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        Settings { Preferences(model: delegate) }
    }
}
