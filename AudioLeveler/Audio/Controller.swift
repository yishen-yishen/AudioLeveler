import Foundation

struct StartupRecovery {
    private var attempted = false

    // A slow AudioDeviceStart can include a system prompt. No permission
    // decision is inferred. Never restart an already running stream.
    mutating func consume(startDuration: UInt64, ticks: UInt64, waited: UInt64) -> Bool {
        guard !attempted, ticks == 0, startDuration >= 500_000_000,
              waited >= 2_000_000_000 else { return false }
        attempted = true
        return true
    }
}

final class Controller {
    private var recovery = StartupRecovery()
    private var startDuration: UInt64 = 0
    private let queue = DispatchQueue(label: "local.yishen.AudioLeveler.control")
    private var session: Session?
    private var gain: Float = 1
    private var params: ALParams?
    var meter: (ALMetrics?, Double) -> Void = { _,_ in }
    var update: (String, String, Bool) -> Void = { _,_,_ in }

    private func publish(_ status: String, _ report: String, _ enabled: Bool) {
        DispatchQueue.main.async { self.update(status, report, enabled) }
    }

    func setGain(_ value: Float) {
        queue.async {
            self.gain = value
            if let c = self.session?.context { al_gain(c, value) }
        }
    }

    func enable(params: ALParams? = nil) {
        queue.async {
            guard self.session == nil else { return }
            self.params = params
            self.recovery = StartupRecovery()
            self.begin()
        }
    }

    private func begin() {
        let s = Session()
        session = s
        do {
            try s.prepare()
            ready(s, deadline: .now() + 2)
        } catch { finish(error) }
    }

    private func retryStartup(_ s: Session) {
        let issues = s.close()
        guard issues.isEmpty, !s.ownsResources else {
            let reason = issues.isEmpty ? "清理未完成，请停用" : issues.joined(separator: " · ")
            if !s.ownsResources { session = nil }
            publish(reason, s.report, s.ownsResources)
            return
        }
        publish("首个回调未到达，正在重新连接一次…", s.report, true)
        // Keep the closed session as a cancellation token until the next start.
        queue.asyncAfter(deadline: .now() + .milliseconds(500)) {
            guard self.session === s else { return }
            do {
                try s.verifyDevice()
                self.begin()
            } catch { self.finish(error) }
        }
    }

    private func ready(_ s: Session, deadline: DispatchTime) {
        guard session === s else { return }
        let mapping: Mapping
        do { mapping = try s.resolve() }
        catch {
            if DispatchTime.now() >= deadline { finish(error); return }
            queue.asyncAfter(deadline: .now() + .milliseconds(100)) { self.ready(s, deadline: deadline) }
            return
        }
        do {
            let before = DispatchTime.now()
            try s.start(mapping, gain: gain, params: params)
            startDuration = s.lastChange.uptimeNanoseconds - before.uptimeNanoseconds
            publish("等待首个回调，请留意系统音频授权提示…", s.report, true)
            monitor(s)
        } catch { finish(error) }
    }

    private func monitor(_ s: Session) {
        guard session === s, let c = s.context else { return }
        do {
            try s.verifyDevice()
            let ticks = al_ticks(c)
            guard al_errors(c) == 0 else { throw Fault("回调缓冲区异常 ×\(al_errors(c))") }
            if s.automatic && al_metrics(c, &s.metrics) != 0 {
                let snapshot = s.metrics
                DispatchQueue.main.async { self.meter(snapshot, s.rate) }
            }
            if ticks != s.lastTick {
                s.lastTick = ticks
                s.lastChange = .now()
                publish("运行中 · 有效回调 \(ticks)", s.report, true)
            } else if recovery.consume(startDuration: startDuration, ticks: ticks,
                                       waited: DispatchTime.now().uptimeNanoseconds - s.lastChange.uptimeNanoseconds) {
                retryStartup(s)
                return
            } else if DispatchTime.now() > s.lastChange + (ticks == 0 ? 10 : 2) {
                let running = try HAL(s.aggregate).value(kAudioDevicePropertyDeviceIsRunning)
                s.report = "AudioDeviceStart 成功 · running=\(running) · 回调=\(ticks)\n" + s.report
                if ticks == 0 {
                    throw Fault("10 秒未收到首个回调。请检查系统音频录制权限。若刚完成授权，请再次启用。若更新后无弹窗，请核对旧授权。")
                }
                throw Fault("音频回调中断超过 2 秒，请检查输出设备")
            }
            queue.asyncAfter(deadline: .now() + .milliseconds(100)) { self.monitor(s) }
        } catch { finish(error) }
    }

    private func finish(_ error: Error? = nil) {
        guard let s = session else { return }
        DispatchQueue.main.async { self.meter(nil, 0) }
        let issues = [error?.localizedDescription].compactMap { $0 } + s.close()
        if !s.ownsResources { session = nil }
        let status = issues.isEmpty ? "已停用" : issues.joined(separator: " · ")
        if !issues.isEmpty { logHAL.error("\(status, privacy: .private)") }
        publish(status, s.report, s.ownsResources)
    }

    func stop(then completion: (() -> Void)? = nil) {
        queue.async {
            self.finish()
            if let completion { DispatchQueue.main.async { completion() } }
        }
    }
}
