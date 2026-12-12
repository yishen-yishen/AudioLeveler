import XCTest

final class SettingsTests: XCTestCase {
    func testPersistenceAndOptIn() throws {
        let name = "AudioLevelerTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        var value = store.load()
        XCTAssertEqual(value, AudioSettings())
        value.lastEnabled = true
        XCTAssertFalse(value.shouldResume)
        value.restoreEnabledOnLaunch = true
        value.targetLUFS = -22
        value.boostLimit = 8
        store.save(value)
        XCTAssertTrue(store.load().shouldResume)
        XCTAssertEqual(store.load(), value)
        value.mode = .gentle
        XCTAssertEqual(value.effectiveBoost, 6)
        value.mode = .strong
        XCTAssertEqual(value.effectiveBoost, 8)
        value.boostLimit = 0
        XCTAssertEqual(value.effectiveBoost, 0)
    }

    func testCorruptOrUnsupportedSettingsCannotStartCapture() throws {
        let name = "AudioLevelerTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults)
        for value in [AudioSettings(schemaVersion: 2), AudioSettings(targetLUFS: -31),
                      AudioSettings(targetLUFS: -12.5), AudioSettings(boostLimit: 16)] {
            defaults.set(try JSONEncoder().encode(value), forKey: SettingsStore.key)
            XCTAssertEqual(store.load(), AudioSettings())
        }
        defaults.set(Data([0,255]), forKey: SettingsStore.key)
        XCTAssertFalse(store.load().shouldResume)
    }
}

extension SettingsTests {
    func testLiveUpdateAndAcknowledgement() throws {
        let d = try XCTUnwrap(al_dsp_create(48000, 4800))
        defer { al_dsp_destroy(d) }
        var config = AudioSettings()
        var values = [Float](repeating: 0, count: 9600)
        var m = ALMetrics()
        for block in 0..<100 {
            if block == 0 || block == 50 {
                if block == 50 { config.boostLimit = 0 }
                XCTAssertEqual(al_dsp_publish(d, config.parameters(revision: UInt64(block+1))), 1)
            }
            for i in values.indices { values[i] = i % 48 < 24 ? 0.01 : -0.01 }
            XCTAssertEqual(al_dsp_process(d, &values, 4800), 1)
            XCTAssertEqual(al_dsp_read(d, &m), 1)
            XCTAssertEqual(m.revision, block < 50 ? 1 : 51)
            if block == 49 { XCTAssertGreaterThan(m.gainDB, 5) }
        }
        XCTAssertEqual(m.gainDB, 0, accuracy: 0.01)
        XCTAssertEqual(m.frames, 480000)
    }
}
