import AppKit
import XCTest

final class ShortcutTests: XCTestCase {
    func testModifiersAndKeyNames() throws {
        XCTAssertThrowsError(try GlobalShortcut(code: 0, flags: [], characters: "a"))
        XCTAssertThrowsError(try GlobalShortcut(code: 1, flags: [.shift], characters: "S"))
        XCTAssertThrowsError(try GlobalShortcut(code: 53, flags: [.command], characters: "x"))
        XCTAssertEqual(try GlobalShortcut(code: 122, flags: [.function], characters: nil).display, "F1")
        XCTAssertEqual(try GlobalShortcut(code: 49, flags: [.control,.option,.capsLock], characters: " ").display, "⌃⌥空格")
    }

    @MainActor func testReplaceConflictRestoreAndClear() throws {
        let name = "AudioLevelerTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var live = 0
        let bindings = ShortcutBindings(defaults: defaults) { _, key in
            if key.code == 11 { throw Fault("occupied") }
            live += 1
            return { live -= 1 }
        }
        let a = try GlobalShortcut(code: 0, flags: [.command,.shift], characters: "A")
        let b = try GlobalShortcut(code: 11, flags: [.command,.shift], characters: "b")
        let c = try GlobalShortcut(code: 8, flags: [.option,.control], characters: "c")
        try bindings.restore(.start)
        XCTAssertTrue(bindings.values.isEmpty)
        try bindings.assign(a, to: .start)
        XCTAssertThrowsError(try bindings.assign(a, to: .stop))
        XCTAssertThrowsError(try bindings.assign(b, to: .start))
        XCTAssertEqual(bindings.values[.start], a)
        XCTAssertEqual(live, 1)
        bindings.close()
        try bindings.restore(.start)
        XCTAssertEqual(bindings.values[.start], a)
        try bindings.assign(c, to: .start)
        try bindings.assign(a, to: .stop)
        XCTAssertEqual(live, 2)
        try bindings.assign(nil, to: .start)
        bindings.close()
        XCTAssertEqual(live, 0)
        try bindings.restore(.start)
        try bindings.restore(.stop)
        XCTAssertNil(bindings.values[.start])
        XCTAssertEqual(bindings.values[.stop], a)
        bindings.close()
    }
}

extension ShortcutTests {
    func testFeedbackRequiresCompletionAndDoesNotRepeat() {
        var feedback = ShortcutFeedback()
        XCTAssertNil(feedback.receive(.running))
        feedback.request(.start)
        XCTAssertNil(feedback.receive(.starting))
        XCTAssertNil(feedback.receive(.rebuilding))
        XCTAssertEqual(feedback.receive(.running), .started)
        XCTAssertNil(feedback.receive(.running))
        feedback.request(.stop)
        XCTAssertNil(feedback.receive(.running))
        XCTAssertEqual(feedback.receive(.idle), .stopped)
        XCTAssertNil(feedback.receive(.idle))
    }

    func testFeedbackSupersededAndFailedActions() {
        var feedback = ShortcutFeedback()
        feedback.request(.start)
        feedback.request(.stop)
        XCTAssertNil(feedback.receive(.running))
        XCTAssertEqual(feedback.receive(.failed), .stopFailed)
        feedback.request(.start)
        XCTAssertEqual(feedback.receive(.failed), .startFailed)
        feedback.request(.stop)
        feedback.cancel()
        XCTAssertNil(feedback.receive(.idle))
    }
}
