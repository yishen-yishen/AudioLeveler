import XCTest

final class RecoveryTests: XCTestCase {
    func testCancellationAndDebounce() {
        var r = Recovery()
        for _ in 0..<50 {
            r.enable()
            let initial = r.generation
            r.running(uid: "a")
            var tokens = [UInt64]()
            for _ in 0..<20 {
                r.rebuild()
                tokens.append(r.generation)
            }
            XCTAssertFalse(r.accepts(initial))
            XCTAssertEqual(tokens.filter { r.accepts($0) }.count, 1)
            r.stop()
            XCTAssertFalse(r.accepts(r.generation))
            XCTAssertEqual(r.phase, .idle)
        }
    }

    func testBoundedReconnect() {
        var r = Recovery()
        r.enable()
        for delay in [500,1000,2000] {
            r.running(uid: "a")
            XCTAssertEqual(r.nextRetry(), delay)
        }
        XCTAssertNil(r.nextRetry())
        r.running(uid: "b")
        XCTAssertEqual(r.nextRetry(), 500)
        r.stop(failed: true)
        XCTAssertNil(r.nextRetry())
        XCTAssertEqual(r.phase, .failed)
    }

    func testWakeRespectsIntent() {
        var r = Recovery()
        r.enable()
        for _ in 0..<5 {
            let before = r.generation
            r.sleep()
            XCTAssertFalse(r.accepts(before))
            XCTAssertNil(r.nextRetry())
            XCTAssertTrue(r.wake())
            XCTAssertFalse(r.wake())
            XCTAssertFalse(r.accepts(before))
            XCTAssertEqual(r.phase, .rebuilding)
        }
        r.sleep()
        r.stop()
        XCTAssertFalse(r.wake())
        XCTAssertEqual(r.phase, .idle)
    }
}

extension RecoveryTests {
    func testOverloadBurst() {
        var window = OverloadWindow()
        let start = DispatchTime.now()
        for _ in 0..<4 { XCTAssertFalse(window.record(start)) }
        for _ in 0..<4 { XCTAssertFalse(window.record(start + 3)) }
        XCTAssertTrue(window.record(start + 3))
    }
}
