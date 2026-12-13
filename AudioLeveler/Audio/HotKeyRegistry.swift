import Carbon.HIToolbox
import OSLog

// Carbon delivers application hot-key events on the main event loop.
// No keyboard event tap or global input monitor is installed.
@MainActor
final class HotKeyRegistry {
    private var handler: EventHandlerRef?
    private var serial: UInt32 = 0
    private static let signature: UInt32 = 0x414C564C // ALVL
    private var entries: [UInt32: (EventHotKeyRef, ShortcutAction)] = [:]
    var onPress: (ShortcutAction) -> Void = { _ in }

    func install() throws {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, raw in
            guard let raw, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard result == noErr else { return result }
            let registry = Unmanaged<HotKeyRegistry>.fromOpaque(raw).takeUnretainedValue()
            return MainActor.assumeIsolated {
                guard id.signature == HotKeyRegistry.signature,
                      let (_, action) = registry.entries[id.id] else { return OSStatus(eventNotHandledErr) }
                registry.onPress(action)
                return noErr
            }
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        try check(status, "安装快捷键处理器")
    }

    func register(_ action: ShortcutAction, _ value: GlobalShortcut) throws -> ShortcutBindings.Release {
        try install()
        serial &+= 1
        let id = EventHotKeyID(signature: Self.signature, id: serial)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(value.code), value.modifiers, id,
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else {
            throw Fault("无法注册 \(value.display)，可能已被占用。请换一个组合。系统代码 \(status)")
        }
        entries[id.id] = (ref,action)
        return { [weak self] in self?.remove(id.id) }
    }

    private func remove(_ id: UInt32) {
        guard let (ref,_) = entries.removeValue(forKey: id) else { return }
        let status = UnregisterEventHotKey(ref)
        if status != noErr { logHAL.error("注销快捷键失败 \(status)") }
    }

    func close() {
        for id in Array(entries.keys) { remove(id) }
        if let handler {
            let status = RemoveEventHandler(handler)
            if status != noErr { logHAL.error("移除快捷键处理器失败 \(status)") }
            self.handler = nil
        }
    }
}
