import CoreAudio
import Foundation
import OSLog

let logHAL = Logger(subsystem: "local.yishen.AudioLeveler", category: "HAL")
struct Fault: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func check(_ status: OSStatus, _ step: String) throws {
    guard status != noErr else { return }
    let bytes = withUnsafeBytes(of: status.bigEndian) { Array($0) }
    let code = bytes.allSatisfy { (32...126).contains($0) } ? String(decoding: bytes, as: UTF8.self) : ""
    throw Fault("\(step) OSStatus \(status) \(code)")
}

let input = kAudioObjectPropertyScopeInput
let output = kAudioObjectPropertyScopeOutput
struct HAL {
    let id: AudioObjectID
    init(_ id: AudioObjectID) { self.id = id }
    static let system = HAL(AudioObjectID(kAudioObjectSystemObject))

    private func read<T>(_ selector: UInt32, _ scope: UInt32, qualifier: UnsafeRawPointer? = nil,
                         decode: (UnsafeMutableRawPointer, Int) throws -> T) throws -> T {
        var a = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        let key = "HAL \(id)/\(selector)/\(scope)"
        guard id != 0, AudioObjectHasProperty(id, &a) else { throw Fault("\(key) 无属性") }
        let q: UInt32 = qualifier == nil ? 0 : 4
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(id, &a, q, qualifier, &size), key)
        guard size <= 1048576 else { throw Fault("\(key) 长度异常") }
        let capacity = Int(size)
        let p = UnsafeMutableRawPointer.allocate(byteCount: max(1, capacity), alignment: 16)
        defer { p.deallocate() }
        if size > 0 { try check(AudioObjectGetPropertyData(id, &a, q, qualifier, &size, p), key) }
        guard size <= capacity else { throw Fault("\(key) 长度变化") }
        return try decode(p, Int(size))
    }

    func value<T: BitwiseCopyable>(_ sel: UInt32, _ type: T.Type = UInt32.self,
                                   qualifier: UnsafeRawPointer? = nil) throws -> T {
        try read(sel, kAudioObjectPropertyScopeGlobal, qualifier: qualifier) { p, n in
            guard n == MemoryLayout<T>.size else { throw Fault("属性长度错误 \(sel)") }
            return p.load(as: T.self)
        }
    }

    func object<T>(_ sel: UInt32, _ type: T.Type = String.self) throws -> T {
        try read(sel, kAudioObjectPropertyScopeGlobal) { p, n in
            guard n == MemoryLayout<UnsafeRawPointer>.size,
                  let ref = p.load(as: Unmanaged<AnyObject>?.self),
                  let result = ref.takeRetainedValue() as? T else { throw Fault("CF 属性无效 \(sel)") }
            return result
        }
    }

    func ids(_ sel: UInt32, _ scope: UInt32 = kAudioObjectPropertyScopeGlobal) throws -> [UInt32] {
        try read(sel, scope) { p, n in
            guard n % 4 == 0 else { throw Fault("ID 列表无效") }
            return Array(UnsafeBufferPointer(start: p.assumingMemoryBound(to: UInt32.self), count: n/4))
        }
    }

    func channels(_ scope: UInt32) throws -> [UInt32] {
        try read(kAudioDevicePropertyStreamConfiguration, scope) { p, n in
            guard n >= 8, Int(p.load(as: UInt32.self)) <= (n-8)/MemoryLayout<AudioBuffer>.stride else {
                throw Fault("ABL 长度错误")
            }
            return UnsafeMutableAudioBufferListPointer(p.assumingMemoryBound(to: AudioBufferList.self)).map(\.mNumberChannels)
        }
    }

    static func current() throws -> HAL {
        let device = HAL(try system.value(kAudioHardwarePropertyDefaultOutputDevice))
        guard try device.value(kAudioDevicePropertyDeviceIsAlive) == 1 else { throw Fault("输出不可用") }
        return device
    }

    static func ownProcess() throws -> UInt32 {
        var pid = getpid()
        let process: UInt32 = try system.value(kAudioHardwarePropertyTranslatePIDToProcessObject, qualifier: &pid)
        guard process != 0 else { throw Fault("无法排除本进程") }
        return process
    }

    func streams(_ scope: UInt32) throws -> [Stream] {
        try ids(kAudioDevicePropertyStreams, scope).map {
            let s = HAL($0)
            return Stream(start: try s.value(kAudioStreamPropertyStartingChannel),
                          format: try s.value(kAudioStreamPropertyVirtualFormat, AudioStreamBasicDescription.self))
        }
    }
}

struct Stream {
    let start: UInt32
    let format: AudioStreamBasicDescription

    func validate(rate: Double, channels: UInt32 = 2) throws {
        let f = format
        let flags = kAudioFormatFlagsNativeFloatPacked
        guard rate.isFinite, (8000...384000).contains(rate), f.mSampleRate == rate,
              f.mFormatID == kAudioFormatLinearPCM,
              f.mFormatFlags & ~kAudioFormatFlagIsNonInterleaved == flags,
              f.mBitsPerChannel == 32, f.mChannelsPerFrame == channels,
              f.mBytesPerFrame == (f.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0 ? channels*4 : 4),
              f.mFramesPerPacket == 1, f.mBytesPerPacket == f.mBytesPerFrame else {
            throw Fault("不支持的 PCM \(f)")
        }
    }
}
