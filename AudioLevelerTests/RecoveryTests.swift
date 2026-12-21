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

extension RecoveryTests {
    func testControllerStopCancelsWake() {
        let engine = Controller()
        let stopped = expectation(description: "stopped")
        let unexpected = expectation(description: "stale start")
        unexpected.isInverted = true
        var statuses = [String]()
        engine.update = { snapshot in
            if statuses.last == "已停用" { unexpected.fulfill() }
            statuses.append(snapshot.status)
        }
        engine.willSleep()
        engine.enable()
        engine.didWake()
        engine.stop { stopped.fulfill() }
        wait(for: [stopped, unexpected], timeout: 0.7)
        XCTAssertEqual(statuses.count, 3)
        XCTAssertEqual(statuses.first, "睡眠中")
        XCTAssertEqual(statuses.last, "已停用")
    }
}

extension RecoveryTests {
    func testReverseRollbackAfterEachAcquisition() throws {
        for phase in 1...5 {
            let s = Session()
            s.tap = 10
            if phase >= 2 { s.aggregate = 11 }
            if phase >= 3 { s.context = try XCTUnwrap(al_create(0, false, false, 512, 960)) }
            if phase >= 4 { s.proc = try XCTUnwrap(al_callback()) }
            s.started = phase == 5
            var events = [String]()
            let calls = Session.Cleanup(
                stop: { _,_ in events.append("stop"); return 0 },
                unregister: { _,_ in events.append("unregister"); return 0 },
                destroyDevice: { _ in events.append("device"); return 0 },
                destroyTap: { _ in events.append("tap"); return 0 })
            XCTAssertTrue(s.close(using: calls).isEmpty)
            XCTAssertFalse(s.ownsResources)
            XCTAssertTrue(s.close(using: calls).isEmpty)
            let expected = ["stop","unregister","device","tap"]
            XCTAssertEqual(events, Array(expected.suffix([1,2,2,3,4][phase-1])))
        }
    }

    func testFailedUnregistrationRetainsContext() throws {
        let s = Session()
        s.tap = 10
        s.aggregate = 11
        s.proc = try XCTUnwrap(al_callback())
        s.context = try XCTUnwrap(al_create(0, false, false, 512, 960))
        s.started = true
        var calls = Session.Cleanup(stop: { _,_ in -1 }, unregister: { _,_ in -2 },
                                    destroyDevice: { _ in -3 }, destroyTap: { _ in 0 })
        XCTAssertEqual(s.close(using: calls).count, 3)
        XCTAssertNotNil(s.context)
        XCTAssertEqual(s.tap, 0)
        XCTAssertTrue(s.ownsResources)
        calls.stop = { _,_ in 0 }
        calls.unregister = { _,_ in 0 }
        calls.destroyDevice = { _ in 0 }
        XCTAssertTrue(s.close(using: calls).isEmpty)
        XCTAssertFalse(s.ownsResources)
    }
}

extension RecoveryTests {
    func testSlowStartFollowUpUsesSharedBudget() {
        var startup = StartupRecovery()
        var state = Recovery()
        state.enable()
        XCTAssertFalse(startup.shouldRetrySilentStart(ticks: 0, waited: 5_000_000_000, retries: 1))
        XCTAssertTrue(startup.consume(startDuration: 3_000_000_000, ticks: 0, waited: 2_000_000_000))
        XCTAssertEqual(state.nextRetry(), 500)
        for delay in [1000, 2000] {
            XCTAssertFalse(startup.shouldRetrySilentStart(ticks: 0, waited: 3_999_999_999, retries: state.retries))
            XCTAssertFalse(startup.shouldRetrySilentStart(ticks: 1, waited: 5_000_000_000, retries: state.retries))
            XCTAssertTrue(startup.shouldRetrySilentStart(ticks: 0, waited: 4_000_000_000, retries: state.retries))
            XCTAssertEqual(state.nextRetry(), delay)
        }
        XCTAssertFalse(startup.shouldRetrySilentStart(ticks: 0, waited: 5_000_000_000, retries: state.retries))
    }
}

extension RecoveryTests {
    func testIdleDoesNotConsumeFirstCallbackTimeout() {
        var clock = PlaybackClock()
        XCTAssertNil(clock.elapsed(active: false, now: 0))
        XCTAssertNil(clock.elapsed(active: false, now: 3600_000_000_000))
        XCTAssertEqual(clock.elapsed(active: true, now: 3601_000_000_000), 0)
        XCTAssertEqual(clock.elapsed(active: true, now: 3611_000_000_000), 10_000_000_000)
        XCTAssertNil(clock.elapsed(active: false, now: 3612_000_000_000))
        XCTAssertEqual(clock.elapsed(active: true, now: 3613_000_000_000), 0)
    }

    func testWaitingForPlaybackPreservesSessionAndCanStop() {
        var state = Recovery()
        state.enable()
        let token = state.generation
        state.waitForPlayback()
        XCTAssertTrue(state.accepts(token))
        XCTAssertEqual(state.retries, 0)
        var feedback = ShortcutFeedback()
        feedback.request(.start)
        XCTAssertEqual(feedback.receive(state.phase), .waiting)
        state.running(uid: "speaker")
        XCTAssertEqual(state.phase, .running)
        XCTAssertNil(feedback.receive(state.phase))
        state.rebuild()
        state.waitForPlayback()
        state.stop()
        state.running(uid: "speaker")
        XCTAssertEqual(state.phase, .idle)
    }
}

extension RecoveryTests {
    func testPausedOutputResumesWithoutRebuilding() {
        var state = Recovery()
        state.enable()
        state.running(uid: "same-output")
        let generation = state.generation
        state.waitForPlayback()
        XCTAssertTrue(state.accepts(generation))
        XCTAssertEqual(state.phase, .waiting)
        state.running(uid: "same-output")
        XCTAssertEqual(state.phase, .running)
        XCTAssertTrue(state.accepts(generation))
        XCTAssertEqual(state.retries, 0)
    }
}
