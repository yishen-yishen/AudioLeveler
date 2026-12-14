import SwiftUI

@MainActor
final class ShortcutToast {
    private let panel: NSPanel = {
        let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        return window
    }()
    private var dismissal: Task<Void, Never>?

    func show(_ result: ShortcutFeedback.Result) {
        dismiss()
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        let content = NSHostingView(rootView: ToastLabel(result: result))
        let size = content.fittingSize
        let area = screen.visibleFrame
        panel.contentView = content
        panel.setFrame(NSRect(x: (area.midX - size.width/2).rounded(),
                              y: area.minY + 70, width: size.width, height: size.height),
                       display: true)
        panel.orderFrontRegardless()
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            self?.panel.orderOut(nil)
        }
    }

    func dismiss() {
        dismissal?.cancel()
        dismissal = nil
        panel.orderOut(nil)
    }
}

private struct ToastLabel: View {
    let result: ShortcutFeedback.Result
    var body: some View {
        HStack(spacing: 10) {
            switch result {
            case .started, .waiting: Image(systemName: "waveform.circle.fill").foregroundStyle(.mint)
            case .stopped: Image(systemName: "stop.circle.fill").foregroundStyle(.white)
            case .startFailed, .stopFailed:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Text(result.title).font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
        }
        .font(.system(size: 23))
        .padding(.horizontal, 20).padding(.vertical, 13)
        .background(Color(white: 0.10).opacity(0.93), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.16)))
        .fixedSize()
    }
}
