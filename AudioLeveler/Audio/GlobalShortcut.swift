import AppKit
import Carbon.HIToolbox

enum ShortcutAction: UInt32, CaseIterable {
    case start = 1, stop
    var title: String { self == .start ? "启动均衡" : "停止均衡" }
    var storageKey: String { "AudioLeveler.shortcut.v1.\(rawValue)" }
}

struct GlobalShortcut: Codable, Equatable {
    let code: UInt16
    let modifiers: UInt32
    let key: String

    private static let flags: [(NSEvent.ModifierFlags, Int, String)] = [
        (.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
        (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")
    ]
    private static let functions: [UInt16] = [
        122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90
    ]
    private static let special: [UInt16:String] = [
        36:"↩",48:"⇥",49:"空格",51:"⌫",76:"⌤",115:"↖",116:"⇞",117:"⌦",
        119:"↘",121:"⇟",123:"←",124:"→",125:"↓",126:"↑"
    ]

    init(code: UInt16, flags: NSEvent.ModifierFlags, characters: String?) throws {
        self.code = code
        modifiers = Self.flags.reduce(0) { flags.contains($1.0) ? $0 | UInt32($1.1) : $0 }
        if let index = Self.functions.firstIndex(of: code) {
            key = "F\(index+1)"
        } else if let name = Self.special[code] {
            key = name
        } else {
            key = characters?.uppercased() ?? ""
        }
        guard valid else { throw Fault("请按住 ⌘、⌥ 或 ⌃ 再按一个键，也可以单独使用 F1–F20。") }
    }

    var valid: Bool {
        let mask = Self.flags.reduce(UInt32(0)) { $0 | UInt32($1.1) }
        return code < 128 && !(53...63).contains(code) &&
            modifiers & ~mask == 0 &&
            (modifiers & ~UInt32(shiftKey) != 0 || Self.functions.contains(code)) &&
            !key.isEmpty && key.count <= 8 && key.rangeOfCharacter(from: .controlCharacters) == nil
    }

    var display: String {
        Self.flags.filter { modifiers & UInt32($0.1) != 0 }.map { $0.2 }.joined() + key
    }

    static func == (a: Self, b: Self) -> Bool {
        a.code == b.code && a.modifiers == b.modifiers
    }
}

// Register a replacement before dropping the original, so a conflict leaves
// both the working binding and the saved preference intact.
@MainActor
final class ShortcutBindings {
    typealias Release = () -> Void
    typealias Register = (ShortcutAction, GlobalShortcut) throws -> Release
    private let defaults: UserDefaults
    private let register: Register
    private var releases = [ShortcutAction: Release]()
    private(set) var values = [ShortcutAction: GlobalShortcut]()

    init(defaults: UserDefaults, register: @escaping Register) {
        self.defaults = defaults
        self.register = register
    }

    func restore(_ action: ShortcutAction) throws {
        guard let data = defaults.data(forKey: action.storageKey) else { return }
        let value = try JSONDecoder().decode(GlobalShortcut.self, from: data)
        try assign(value, to: action)
    }

    func assign(_ value: GlobalShortcut?, to action: ShortcutAction) throws {
        if let value {
            guard value.valid else { throw Fault("快捷键无效，请重新录制。") }
            if values[action] == value { return }
            if let other = values.first(where: { $0.value == value }) {
                throw Fault("该组合已用于“\(other.key.title)”，请换一个。")
            }
            let data = try JSONEncoder().encode(value)
            let release = try register(action, value)
            releases.updateValue(release, forKey: action)?()
            defaults.set(data, forKey: action.storageKey)
        } else {
            releases.removeValue(forKey: action)?()
            defaults.removeObject(forKey: action.storageKey)
        }
        values[action] = value
    }

    func close() {
        for release in releases.values { release() }
        releases.removeAll()
        values.removeAll()
    }
}
