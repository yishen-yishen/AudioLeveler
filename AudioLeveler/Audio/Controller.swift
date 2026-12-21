import Foundation

struct StartupRecovery {
    private var attempted = false

    // A prompt may return before the HAL route can start. The original
    // attempt and its immediate retry can both have zero callbacks.
    func shouldRetrySilentStart(ticks: UInt64, waited: UInt64, retries: Int) -> Bool {
        attempted && ticks == 0 && retries > 0 && retries < 3 && waited >= 4_000_000_000
    }

    // A slow AudioDeviceStart can include a system prompt. No permission
    // decision is inferred. Never restart an already running stream.
    mutating func consume(startDuration: UInt64, ticks: UInt64, waited: UInt64) -> Bool {
        guard !attempted, ticks == 0, startDuration >= 500_000_000,
              waited >= 2_000_000_000 else { return false }
        attempted = true
        return true
    }
}

struct EngineSnapshot {
    let phase: Recovery.Phase
    let status: String
    let details: String
    let enabled: Bool
    let device: String
    let rate: Double
    let bufferFrames: UInt32
    let ticks: UInt64
    let generation: UInt64
    let errors: UInt64
    let reason: String
}

final class Controller {
    private var startup = StartupRecovery()
    private var state = Recovery()
    private var startDuration: UInt64 = 0
    private let queue = DispatchQueue(label: "local.yishen.AudioLeveler.control")
    private var session: Session?
    private var route: DeviceEventMonitor?
    private var devices: DeviceEventMonitor?
    private var gain: Float = 1
    private var params: ALParams?
    private var pending: ALParams?
    private var overloads = OverloadWindow()
    private var lastReport = ""
    var meter: (ALMetrics?, Double) -> Void = { _,_ in }
    private var reason = ""
    private var lastErrors: UInt64 = 0
    var update: (EngineSnapshot) -> Void = { _ in }

    func currentOutput(_ receive: @escaping (String) -> Void) {
        queue.async {
            let name = (try? HAL.current().object(kAudioObjectPropertyName)) ?? "无可用输出"
            DispatchQueue.main.async { receive(name) }
        }
    }

    private func publish(_ status: String) {
        let report = session?.report ?? lastReport
        let enabled = state.desiredEnabled || session != nil
        let snapshot = EngineSnapshot(phase: state.phase, status: status, details: report,
            enabled: enabled, device: session?.deviceName ?? "", rate: session?.rate ?? 0,
            bufferFrames: session?.bufferFrames ?? 0, ticks: session?.lastTick ?? 0,
            generation: state.generation, errors: lastErrors + (session?.context.map { al_errors($0) } ?? 0),
            reason: reason)
        DispatchQueue.main.async { self.update(snapshot) }
    }

    func setGain(_ value: Float) {
        queue.async {
            self.gain = value
            if let c = self.session?.context { al_gain(c, value) }
        }
    }

    func adjust(_ value: ALParams) {
        queue.async {
            guard self.state.desiredEnabled, self.params != nil else { return }
            self.params = value
            self.pending = value
            self.flushParameters()
        }
    }

    private func flushParameters() {
        guard let pending, let c = session?.context, session?.automatic == true else { return }
        if al_update(c, pending) != 0 { self.pending = nil }
    }

    func enable(params: ALParams? = nil) {
        queue.async {
            guard self.session == nil, !self.state.desiredEnabled else { return }
            self.pending = nil
            self.params = params
            self.startup = StartupRecovery()
            self.state.enable()
            self.lastReport = ""
            self.reason = ""
            self.lastErrors = 0
            if self.state.asleep { self.publish("睡眠中"); return }
            self.begin()
        }
    }

    private func begin() {
        guard state.desiredEnabled, !state.asleep, session == nil else { return }
        let s = Session()
        session = s
        do {
            if route == nil {
                let watcher = DeviceEventMonitor(queue: queue) { [weak self] event in
                    self?.handle(event)
                }
                route = watcher
                try watcher.watchRoute()
            }
            try s.prepare()
            ready(s, deadline: .now() + 2)
        } catch { startupFailed(error) }
    }

    private func startupFailed(_ error: Error) {
        if state.phase == .rebuilding {
            reconnect(error.localizedDescription)
        } else {
            finish(error)
        }
    }

    private func ready(_ s: Session, deadline: DispatchTime) {
        guard session === s, state.desiredEnabled else { return }
        let mapping: Mapping
        do { mapping = try s.resolve() }
        catch {
            if DispatchTime.now() >= deadline { startupFailed(error); return }
            queue.asyncAfter(deadline: .now() + .milliseconds(100)) { self.ready(s, deadline: deadline) }
            return
        }
        do {
            let watcher = DeviceEventMonitor(queue: queue) { [weak self, weak s] event in
                guard let self, let s, self.session === s else { return }
                self.handle(event)
            }
            devices = watcher
            try watcher.watchDevice(s.device)
            try watcher.watchDevice(HAL(s.aggregate))
            try watcher.watchOverload(HAL(s.aggregate))
            let before = DispatchTime.now()
            try s.start(mapping, gain: gain, params: params)
            pending = nil
            startDuration = s.lastChange.uptimeNanoseconds - before.uptimeNanoseconds
            publish("等待首个回调，请留意系统音频授权提示…")
            monitor(s)
        } catch { startupFailed(error) }
    }

    private func handle(_ event: DeviceEventMonitor.Event) {
        guard state.desiredEnabled, !state.asleep else { return }
        if event == .defaultOutput && session == nil && state.phase == .rebuilding {
            rebuildRoute()
            return
        }
        guard let s = session else { return }
        switch event {
        case .defaultOutput, .route:
            // Creating our own private aggregate also changes the device list.
            do { try s.verifyDevice() } catch { rebuildRoute() }
        case .layout:
            do {
                try s.verifyDevice()
                if try s.layoutChanged() { reconnect("设备格式或缓冲区变化") }
            } catch { reconnect(error.localizedDescription) }
        case .overload:
            if overloads.record(.now()) { finish(Fault("持续音频过载，已停止处理")) }
        }
    }

    private func monitor(_ s: Session) {
        guard session === s, state.desiredEnabled, let c = s.context else { return }
        do { try s.verifyDevice() } catch { rebuildRoute(); return }
        let ticks = al_ticks(c)
        guard al_errors(c) == 0 else { reconnect("回调缓冲区异常 ×\(al_errors(c))"); return }
        flushParameters()
        if s.automatic && al_metrics(c, &s.metrics) != 0 {
            let snapshot = s.metrics, rate = s.rate
            DispatchQueue.main.async { self.meter(snapshot, rate) }
        }
        if ticks != s.lastTick {
            if s.lastTick == 0 || state.phase == .waiting {
                startup = StartupRecovery()
                state.running(uid: s.uid)
            }
            s.lastTick = ticks
            s.lastChange = .now()
            publish("运行中 · 有效回调 \(ticks)")
        } else if ticks == 0 {
            let active: Bool
            let now = DispatchTime.now()
            do {
                active = try s.hasExternalOutput()
                s.lastChange = now
            } catch {
                _ = s.playbackClock.elapsed(active: false, now: now.uptimeNanoseconds)
                if now > s.lastChange + 10 {
                    finish(Fault("无法检查播放状态，请检查音频设备及权限"))
                    return
                }
                queue.asyncAfter(deadline: .now() + .milliseconds(500)) { self.monitor(s) }
                return
            }
            if let waited = s.playbackClock.elapsed(active: active, now: now.uptimeNanoseconds) {
                if startup.consume(startDuration: startDuration, ticks: ticks, waited: waited) ||
                    startup.shouldRetrySilentStart(ticks: ticks, waited: waited, retries: state.retries) {
                    reconnect("检测到播放，仍未收到首个回调")
                    return
                }
                if waited >= 10_000_000_000 {
                    finish(Fault("检测到持续播放但未收到回调，请检查系统音频录制权限及设备"))
                    return
                }
            } else if state.phase != .waiting {
                state.waitForPlayback()
                publish("已启用 · 等待播放声音")
            }
        } else if DispatchTime.now() > s.lastChange + 2 {
            // Some outputs stop delivering buffers between clips. Keep the
            // same DSP while idle, but recover if playback has actually stalled.
            guard (try? s.hasExternalOutput()) == false else {
                reconnect("音频回调中断超过 2 秒")
                return
            }
            if state.phase != .waiting {
                state.waitForPlayback()
                publish("已启用 · 等待播放声音")
            }
            s.lastChange = .now()
        }
        let delay = ticks == 0 ? 500 : 100
        queue.asyncAfter(deadline: .now() + .milliseconds(delay)) { self.monitor(s) }
    }

    private func rebuildRoute() {
        state.rebuild()
        schedule("输出设备变化", delay: 250)
    }

    private func reconnect(_ reason: String) {
        guard let delay = state.nextRetry() else {
            finish(Fault("重试已达上限 · " + reason))
            return
        }
        schedule("\(reason) · 第 \(state.retries) 次重试", delay: delay)
    }

    private func schedule(_ reason: String, delay: Int) {
        guard releaseSession() else { return }
        self.reason = reason
        let token = state.generation
        logHAL.info("重建 generation=\(token) \(reason, privacy: .private)")
        publish("重新连接 · " + reason)
        queue.asyncAfter(deadline: .now() + .milliseconds(delay)) {
            guard self.state.accepts(token) else { return }
            self.begin()
        }
    }

    // A failed teardown must never be followed by a second live session.
    private func releaseSession() -> Bool {
        devices?.close()
        devices = nil
        DispatchQueue.main.async { self.meter(nil, 0) }
        guard let s = session else { return true }
        if let c = s.context { lastErrors += al_errors(c) }
        let issues = s.close()
        lastReport = s.report
        if !s.ownsResources { session = nil }
        guard session == nil && issues.isEmpty else {
            state.stop(failed: true)
            route?.close()
            route = nil
            let reason = issues.isEmpty ? "资源尚未释放" : issues.joined(separator: " · ")
            logHAL.error("清理异常 \(reason, privacy: .private)")
            publish(reason)
            return false
        }
        return true
    }

    private func finish(_ error: Error? = nil) {
        state.stop(failed: error != nil)
        route?.close()
        route = nil
        overloads = OverloadWindow()
        guard releaseSession() else { return }
        if let error { logHAL.error("\(error.localizedDescription, privacy: .private)") }
        publish(error?.localizedDescription ?? "已停用")
    }

    func willSleep() {
        queue.async {
            self.state.sleep()
            self.route?.close()
            self.route = nil
            self.overloads = OverloadWindow()
            if self.state.desiredEnabled && self.releaseSession() {
                self.publish("睡眠中 · 已释放音频接管")
            }
        }
    }

    func didWake() {
        queue.async {
            guard self.state.wake() else { return }
            self.schedule("唤醒后重新查询默认输出", delay: 500)
        }
    }

    func stop(then completion: (() -> Void)? = nil) {
        queue.async {
            self.finish()
            if let completion { DispatchQueue.main.async { completion() } }
        }
    }
}

extension EngineSnapshot {
    // Allowlist only structured fields. Never copy the raw HAL text or the device name.
    func diagnosticSummary(version: String) -> String {
        """
        AudioLeveler \(version)
        \(ProcessInfo.processInfo.operatingSystemVersionString)
        phase=\(phase) generation=\(generation)
        sampleRate=\(rate) bufferFrames=\(bufferFrames)
        callbacks=\(ticks) bufferErrors=\(errors)
        """
    }
}
