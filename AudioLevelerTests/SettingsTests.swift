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
