import Foundation
import OSLog

enum LevelingMode: UInt32, Codable, CaseIterable, Sendable {
    case gentle, standard, strong
    var name: String {
        switch self { case .gentle: "轻度"; case .standard: "标准"; case .strong: "强力" }
    }
    var maxBoost: Int {
        switch self { case .gentle: 6; case .standard: 12; case .strong: 15 }
    }
}

struct AudioSettings: Codable, Equatable, Sendable {
    var schemaVersion = 1
    var targetLUFS = -18.0
    var mode: LevelingMode = .standard
    var compression = true
    var boostLimit: Int?
    var restoreEnabledOnLaunch = false
    var lastEnabled = false

    var effectiveBoost: Int { min(mode.maxBoost, boostLimit ?? mode.maxBoost) }
    var shouldResume: Bool { restoreEnabledOnLaunch && lastEnabled }
    var valid: Bool {
        schemaVersion == 1 && (-30 ... -12).contains(targetLUFS) &&
        targetLUFS.rounded() == targetLUFS && (0...15).contains(boostLimit ?? 0)
    }
}

struct SettingsStore {
    let defaults: UserDefaults
    static let key = "AudioLeveler.preferences"
    func load() -> AudioSettings {
        guard let data = defaults.data(forKey: Self.key) else { return AudioSettings() }
        guard let value = try? JSONDecoder().decode(AudioSettings.self, from: data), value.valid else {
            logHAL.error("配置无法读取或版本不支持，使用默认值")
            return AudioSettings()
        }
        return value
    }
    func save(_ settings: AudioSettings) {
        guard settings.valid, let data = try? JSONEncoder().encode(settings) else {
            logHAL.error("配置无效，未写入")
            return
        }
        defaults.set(data, forKey: Self.key)
    }
}

extension AudioSettings {
    func parameters(revision: UInt64) -> ALParams {
        ALParams(targetLUFS: targetLUFS, mode: mode.rawValue,
                 compression: compression && mode != .gentle ? 1 : 0,
                 boostLimit: UInt32(effectiveBoost), revision: revision)
    }
}
