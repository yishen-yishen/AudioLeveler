import AppKit
import Carbon.HIToolbox
MainActor.assumeIsolated {
    _ = NSApplication.shared
    let hotkeys = HotKeyRegistry()
    defer { hotkeys.close() }
    var seen = [ShortcutAction]()
    hotkeys.onPress = { seen.append($0) }
    do {
        let key = try GlobalShortcut(code: 90, flags: [.control,.option,.shift,.command], characters: nil)
        let release = try hotkeys.register(.start,key)
        do {
            _ = try hotkeys.register(.stop,key)
            fatalError("Duplicate registration succeeded")
        } catch { print("duplicate refused") }
        func send(_ id: UInt32) {
            var event: EventRef?
            var token = EventHotKeyID(signature: 0x414C564C,id:id)
            precondition(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0,0,&event) == noErr)
            defer { ReleaseEvent(event) }
            precondition(SetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),MemoryLayout<EventHotKeyID>.size,&token) == noErr)
            _ = SendEventToEventTarget(event,GetApplicationEventTarget())
        }
        send(1)
        release()
        let stop = try hotkeys.register(.stop,key)
        send(1)
        send(3)
        stop()
        precondition(seen == [.start,.stop])
        print("exclusive registration, synthetic routing and unregister OK")
    } catch { print(error); exit(1) }
}
