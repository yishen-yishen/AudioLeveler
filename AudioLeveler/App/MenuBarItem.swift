import SwiftUI

/// The item exists only while the user wants the icon. Audio and shortcut
/// callbacks can refresh its image but cannot recreate a removed item.
@MainActor
final class MenuBarItem: NSObject {
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var lastRunning: Bool?
    var makeContent: (() -> NSViewController)?

    func setVisible(_ visible: Bool, running: Bool) {
        guard visible else {
            closePanel()
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            lastRunning = nil
            return
        }
        if item == nil {
            let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            status.button?.target = self
            status.button?.action = #selector(togglePanel)
            item = status
        }
        update(running: running)
    }

    func update(running: Bool) {
        guard let button = item?.button, lastRunning != running else { return }
        let title = running ? "AudioLeveler，运行中" : "AudioLeveler"
        let image = NSImage(systemSymbolName: running ? "waveform.circle.fill" : "waveform",
                            accessibilityDescription: title)
        image?.isTemplate = true
        button.image = image
        button.toolTip = title
        lastRunning = running
    }

    @objc private func togglePanel() {
        guard let button = item?.button else { return }
        if popover.isShown {
            closePanel()
            return
        }
        guard let controller = makeContent?() else { return }
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.contentSize = controller.view.fittingSize
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func closePanel() {
        popover.close()
        popover.contentViewController = nil
    }
}
