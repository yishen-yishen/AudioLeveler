import AppKit

// Run in a separate process with a graphical login. Verify the real system
// status bar, not only the preference or the existence of a Swift object.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    let menu = MenuBarItem()
    @MainActor func count() -> Int {
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        return NSApp.windows.filter { window in
            window.isVisible && window.level == .statusBar &&
                NSScreen.screens.contains { $0.frame.intersects(window.frame) }
        }.count
    }

    menu.setVisible(false, running: false)
    precondition(count() == 0)
    for _ in 0..<3 {
        menu.setVisible(true, running: false)
        menu.setVisible(true, running: true)
        precondition(count() > 0, "Status item did not appear")
        menu.setVisible(false, running: true)
        precondition(count() == 0, "Status item was not removed")
        for i in 0..<100 { menu.update(running: i.isMultiple(of: 2)) }
        precondition(count() == 0, "Status update recreated a hidden item")
    }
    print("Three show/hide cycles and 300 hidden updates passed")
}
