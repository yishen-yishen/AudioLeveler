import CoreAudio
import Foundation

// Listener registration and removal run on the same serial queue as session teardown.
final class DeviceEventMonitor {
    enum Event { case defaultOutput, route, layout, overload }
    private struct Entry {
        let id: AudioObjectID
        var address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }
    private let queue: DispatchQueue
    private var entries = [Entry]()
    private let receive: (Event) -> Void
    init(queue: DispatchQueue, receive: @escaping (Event) -> Void) {
        self.queue = queue
        self.receive = receive
    }

    private func watch(_ object: HAL, _ selector: UInt32,
                       _ scope: UInt32 = kAudioObjectPropertyScopeGlobal,
                       event: Event) throws {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                                  mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(object.id, &address) else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.enqueue(event)
        }
        try check(AudioObjectAddPropertyListenerBlock(object.id, &address, queue, block),
                  "监听 HAL \(object.id)/\(selector)")
        entries.append(Entry(id: object.id, address: address, block: block))
    }

    private func enqueue(_ event: Event) {
        queue.async { [weak self] in self?.receive(event) }
    }

    func watchRoute() throws {
        try watch(.system, kAudioHardwarePropertyDefaultOutputDevice, event: .defaultOutput)
        try watch(.system, kAudioHardwarePropertyDevices, event: .route)
    }

    func watchDevice(_ device: HAL) throws {
        try watch(device, kAudioDevicePropertyDeviceIsAlive, event: .route)
        try watch(device, kAudioDevicePropertyNominalSampleRate, event: .layout)
        try watch(device, kAudioDevicePropertyBufferFrameSize, event: .layout)
        for scope in [input, output] {
            try watch(device, kAudioDevicePropertyStreamConfiguration, scope, event: .layout)
            try watch(device, kAudioDevicePropertyStreams, scope, event: .layout)
            for id in try device.ids(kAudioDevicePropertyStreams, scope) {
                try watch(HAL(id), kAudioStreamPropertyVirtualFormat, event: .layout)
                try watch(HAL(id), kAudioStreamPropertyStartingChannel, event: .layout)
            }
        }
    }

    func watchOverload(_ device: HAL) throws {
        try watch(device, kAudioDeviceProcessorOverload, event: .overload)
    }

    private(set) var removalFailures = 0
    var count: Int { entries.count }

    func close() {
        for var entry in entries.reversed() {
            let status = AudioObjectRemovePropertyListenerBlock(entry.id, &entry.address, queue, entry.block)
            if status != noErr { removalFailures += 1; logHAL.error("移除监听失败 id=\(entry.id) status=\(status)") }
        }
        entries.removeAll()
    }
}
