import Foundation

final class Controller {
    private let queue = DispatchQueue(label: "local.yishen.AudioLeveler.control")
    private var session: Session?
    private var gain: Float = 1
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

    func enable() {
        queue.async {
            guard self.session == nil else { return }
            let s = Session()
            self.session = s
            do {
                try s.prepare()
                self.ready(s, deadline: .now() + 2)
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
            try s.start(mapping, gain: gain)
            monitor(s)
        } catch { finish(error) }
    }

    private func monitor(_ s: Session) {
        guard session === s, let c = s.context else { return }
        do {
            try s.verifyDevice()
            let ticks = al_ticks(c)
            guard al_errors(c) == 0 else { throw Fault("回调缓冲区异常 ×\(al_errors(c))") }
            if ticks != s.lastTick {
                s.lastTick = ticks
                s.lastChange = .now()
                publish("运行中 · 有效回调 \(ticks)", s.report, true)
            } else if DispatchTime.now() > s.lastChange + 2 {
                throw Fault("未收到有效回调，请检查设备与授权")
            }
            queue.asyncAfter(deadline: .now() + .milliseconds(250)) { self.monitor(s) }
        } catch { finish(error) }
    }

    private func finish(_ error: Error? = nil) {
        guard let s = session else { return }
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
