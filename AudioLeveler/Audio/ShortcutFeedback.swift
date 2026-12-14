// Only requests made with a shortcut produce a completion message.
// Startup may span an authorization prompt and multiple HAL retries.
struct ShortcutFeedback {
    enum Result: Equatable {
        case started, waiting, stopped, startFailed, stopFailed
        var title: String {
            switch self {
            case .waiting: "已启用 · 等待播放声音"
            case .started: "响度均衡已启动"
            case .stopped: "响度均衡已停用"
            case .startFailed: "启动失败，请检查音频设置"
            case .stopFailed: "停用失败，请检查音频设置"
            }
        }
    }

    private var pending: ShortcutAction?

    mutating func request(_ action: ShortcutAction) {
        pending = action
    }

    mutating func cancel() { pending = nil }

    mutating func receive(_ phase: Recovery.Phase) -> Result? {
        guard let action = pending else { return nil }
        let result: Result
        switch (action, phase) {
        case (.start, .waiting): result = .waiting
        case (.start, .running): result = .started
        case (.stop, .idle): result = .stopped
        case (.start, .failed): result = .startFailed
        case (.stop, .failed): result = .stopFailed
        default: return nil
        }
        pending = nil
        return result
    }
}
