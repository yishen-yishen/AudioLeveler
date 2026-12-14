import CoreAudio
import Foundation

struct Mapping {
    let skip: UInt32
    let planarIn: Bool
    let planarOut: Bool

    static func stereo(_ streams: [Stream], _ buffers: [UInt32], first: UInt32, rate: Double) throws -> Bool {
        if streams.count == 1, streams[0].start == first {
            try streams[0].validate(rate: rate)
            let planar = streams[0].format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
            if buffers == (planar ? [1,1] : [2]) { return planar }
        } else if streams.count == 2, streams.map(\.start) == [first, first+1], buffers == [1,1] {
            for s in streams { try s.validate(rate: rate, channels: 1) }
            return true
        }
        throw Fault("无法核实立体声映射：缓冲区 \(buffers)，起始声道 \(streams.map(\.start))，预期 \(first)")
    }

    init(physical: [Stream], physicalBuffers: [UInt32], inputs: [Stream], buffers: [UInt32],
         outputs: [Stream], destinations: [UInt32], rate: Double) throws {
        // Only accept the exact physical prefix and a distinct stereo tap suffix.
        guard physical.count == physicalBuffers.count, buffers.starts(with: physicalBuffers),
              inputs.count > physical.count else { throw Fault("输入布局不明确") }
        var first: UInt32 = 1
        for (i, s) in physical.enumerated() {
            let n = physicalBuffers[i]
            guard (1...32).contains(n), s.start == first, inputs[i].start == first,
                  s.format.mChannelsPerFrame == n, inputs[i].format.mChannelsPerFrame == n else {
                throw Fault("物理输入边界不明确")
            }
            first += n
        }
        // Equal-shaped physical and tap streams cannot be distinguished by channel order alone.
        let suffix = Array(buffers.dropFirst(physicalBuffers.count))
        guard physicalBuffers.isEmpty || (physicalBuffers == [1] && suffix == [2]) else {
            throw Fault("双工输入与 Tap 无法安全区分")
        }
        skip = UInt32(physicalBuffers.count)
        planarOut = try Self.stereo(outputs, destinations, first: 1, rate: rate)
        // On output-only Mac mini speakers HAL numbers the sole Tap stream
        // after the two output channels. Its input ABL index is still zero.
        if physical.isEmpty, inputs.count == 1, suffix == [2],
           outputs.count == 1, destinations == [2], inputs[0].start == 3 {
            first = 3
        }
        planarIn = try Self.stereo(Array(inputs.dropFirst(physical.count)), suffix, first: first, rate: rate)
    }
}

// The only supported duplex layout is one physical mono stream followed
// by one stereo Tap stream. HAL keeps a null buffer for disabled streams.
struct DuplexUsage {
    var proc: AudioDeviceIOProcID
    var count: UInt32 = 2
    var physical: UInt32 = 0
    var tap: UInt32 = 1

    static func selectTap(_ id: AudioDeviceID, _ token: AudioDeviceIOProcID) throws {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyIOProcStreamUsage,
                                                 mScope: input, mElement: kAudioObjectPropertyElementMain)
        var usage = DuplexUsage(proc: token)
        var size = UInt32(MemoryLayout<DuplexUsage>.size)
        try check(AudioObjectSetPropertyData(id, &address, 0, nil, size, &usage), "禁用物理输入流")
        usage.physical = 1
        usage.tap = 0
        try check(AudioObjectGetPropertyData(id, &address, 0, nil, &size, &usage), "核实 Tap 输入流")
        guard size == MemoryLayout<DuplexUsage>.size, usage.count == 2,
              usage.physical == 0, usage.tap != 0 else { throw Fault("未能隔离物理输入流") }
    }
}

final class Session {
    var tap: UInt32 = 0
    var aggregate: UInt32 = 0
    var proc: AudioDeviceIOProcID?
    var context: OpaquePointer?
    var started = false
    var playbackClock = PlaybackClock()
    private var own: UInt32 = 0

    func hasExternalOutput() throws -> Bool {
        let processes = try HAL.system.ids(kAudioHardwarePropertyProcessObjectList)
        return processes.contains { id in
            guard id != own else { return false }
            let process = HAL(id)
            return (try? process.value(kAudioProcessPropertyIsRunningOutput)) == 1 &&
                (try? process.ids(kAudioProcessPropertyDevices, output))?.contains(device.id) == true
        }
    }
    var uid = ""
    var tapUID = ""
    var rate = 0.0
    var device = HAL(0)
    var report = ""
    var deviceName = ""
    var bufferFrames: UInt32 = 0
    var metrics = ALMetrics()
    var automatic = false
    private var baseline = [UInt64]()
    private func layout() throws -> [UInt64] {
        var result = [UInt64]()
        for d in [device, HAL(aggregate)] {
            result.append(UInt64(try d.value(kAudioDevicePropertyBufferFrameSize)))
            result.append(try d.value(kAudioDevicePropertyNominalSampleRate, Double.self).bitPattern)
            for scope in [input, output] {
                let buffers = try d.channels(scope)
                result.append(UInt64(buffers.count))
                result += buffers.map(UInt64.init)
                let ids = try d.ids(kAudioDevicePropertyStreams, scope)
                result.append(UInt64(ids.count))
                for id in ids {
                    let stream = HAL(id)
                    let f = try stream.value(kAudioStreamPropertyVirtualFormat, AudioStreamBasicDescription.self)
                    result.append(f.mSampleRate.bitPattern)
                    let start: UInt32 = try stream.value(kAudioStreamPropertyStartingChannel)
                    result += [id, start, f.mFormatID, f.mFormatFlags, f.mBytesPerFrame,
                               f.mChannelsPerFrame, f.mBitsPerChannel, f.mBytesPerPacket,
                               f.mFramesPerPacket].map(UInt64.init)
                }
            }
        }
        return result
    }

    func layoutChanged() throws -> Bool { try layout() != baseline }

    var lastTick: UInt64 = 0
    var lastChange = DispatchTime.now()

    func prepare() throws {
        device = try HAL.current()
        uid = try device.object(kAudioDevicePropertyDeviceUID)
        rate = try device.value(kAudioDevicePropertyNominalSampleRate, Double.self)
        let streams = try device.streams(output)
        deviceName = try device.object(kAudioObjectPropertyName)
        report = "\(deviceName) #\(device.id) \(uid)\n\(rate) Hz · \(try device.value(kAudioDevicePropertyBufferFrameSize)) frames\n\(streams)"
        logHAL.info("\(self.report, privacy: .private)")
        guard !uid.isEmpty, streams.count == 1 else { throw Fault("需要单一立体声输出流") }
        _ = try Mapping.stereo(streams, device.channels(output), first: 1, rate: rate)
        own = try HAL.ownProcess()
        let desc = CATapDescription(excludingProcesses: [own], deviceUID: uid, stream: 0)
        desc.name = "AudioLeveler System Tap"
        desc.uuid = UUID()
        desc.isPrivate = true
        desc.muteBehavior = .mutedWhenTapped
        var id: UInt32 = 0
        try check(AudioHardwareCreateProcessTap(desc, &id), "创建 Tap")
        guard id != 0 else { throw Fault("Tap ID 无效") }
        tap = id
        tapUID = try HAL(tap).object(kAudioTapPropertyUID)
        guard !tapUID.isEmpty else { throw Fault("Tap UID 无效") }
        let format = try HAL(tap).value(kAudioTapPropertyFormat, AudioStreamBasicDescription.self)
        report += "\nTap \(format)"
        try Stream(start: 1, format: format).validate(rate: rate)
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "AudioLeveler Private Audio",
            kAudioAggregateDeviceUIDKey: "local.yishen.AudioLeveler.\(UUID())",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: uid,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID, kAudioSubTapDriftCompensationKey: true] as [String: Any]],
            kAudioAggregateDeviceTapAutoStartKey: true
        ]
        id = 0
        try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &id), "创建聚合设备")
        guard id != 0 else { throw Fault("聚合设备 ID 无效") }
        aggregate = id
    }

    func verifyDevice() throws {
        let d = try HAL.current()
        guard d.id == device.id, try d.object(kAudioDevicePropertyDeviceUID) == uid,
              try d.value(kAudioDevicePropertyNominalSampleRate, Double.self) == rate else {
            throw Fault("输出设备或采样率已变化，请重新启用")
        }
    }

    func resolve() throws -> Mapping {
        let a = HAL(aggregate)
        guard try a.value(kAudioDevicePropertyDeviceIsAlive) == 1,
              try a.object(kAudioAggregateDevicePropertyMainSubDevice) == uid,
              try a.object(kAudioAggregateDevicePropertyTapList, [String].self) == [tapUID],
              try a.ids(kAudioAggregateDevicePropertySubTapList).count == 1,
              try a.ids(kAudioAggregateDevicePropertyActiveSubDeviceList).count == 1,
              try a.value(kAudioDevicePropertyNominalSampleRate, Double.self) == rate else {
            throw Fault("主设备、Tap 或时钟未就绪")
        }
        baseline = try layout()
        let ins = try a.streams(input), outs = try a.streams(output)
        let src = try a.channels(input), dst = try a.channels(output)
        report = String(report.components(separatedBy: "\nABL")[0]) + "\nABL \(src) → \(dst)\n\(ins)\n\(outs)"
        return try Mapping(physical: device.streams(input), physicalBuffers: device.channels(input),
                           inputs: ins, buffers: src, outputs: outs, destinations: dst, rate: rate)
    }

    func start(_ map: Mapping, gain: Float, params: ALParams?) throws {
        try verifyDevice()
        let size: UInt32 = try HAL(aggregate).value(kAudioDevicePropertyBufferFrameSize)
        guard size > 0, size <= 65536,
              let c = al_create(map.skip, map.planarIn, map.planarOut, size, UInt32(rate * 0.02)) else {
            throw Fault("无效缓冲区容量")
        }
        bufferFrames = size
        context = c
        if let params {
            guard rate.rounded() == rate, al_prepare_leveler(c, UInt32(rate), params) else {
                throw Fault("无法初始化自动响度处理器")
            }
            automatic = true
        } else {
            al_gain(c, gain)
        }
        report += "\nTap buffer #\(map.skip) → #0 · \(size) frames"
        var token: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcID(aggregate, al_callback(), UnsafeMutableRawPointer(c), &token), "注册 IOProc")
        guard let token else { throw Fault("缺失 IOProc ID") }
        proc = token
        if map.skip == 1 {
            try DuplexUsage.selectTap(aggregate, token)
            report += "\n物理输入流已关闭，仅使用 Tap"
        }
        guard try !layoutChanged() else { throw Fault("启动时设备格式改变") }
        try check(AudioDeviceStart(aggregate, token), "启动 IOProc")
        started = true
        lastChange = .now()
    }

    var ownsResources: Bool { proc != nil || aggregate != 0 || tap != 0 || context != nil }

    // Inject only the four HAL teardown calls for deterministic failure tests.
    struct Cleanup {
        var stop: (AudioDeviceID, AudioDeviceIOProcID) -> OSStatus = { AudioDeviceStop($0, $1) }
        var unregister: (AudioDeviceID, AudioDeviceIOProcID) -> OSStatus = AudioDeviceDestroyIOProcID
        var destroyDevice: (AudioDeviceID) -> OSStatus = AudioHardwareDestroyAggregateDevice
        var destroyTap: (AudioObjectID) -> OSStatus = AudioHardwareDestroyProcessTap
    }

    func close(using calls: Cleanup = Cleanup()) -> [String] {
        var issues = [String]()
        func cleanup(_ status: OSStatus, _ step: String) -> Bool {
            do { try check(status, step); return true }
            catch { issues.append(error.localizedDescription); return false }
        }
        if let proc {
            if started && cleanup(calls.stop(aggregate, proc), "停止 IOProc") { started = false }
            if cleanup(calls.unregister(aggregate, proc), "注销 IOProc") {
                self.proc = nil
                started = false
            }
        }
        if aggregate != 0 && cleanup(calls.destroyDevice(aggregate), "销毁聚合设备") { aggregate = 0 }
        if tap != 0 && cleanup(calls.destroyTap(tap), "销毁 Tap") { tap = 0 }
        if let context, proc == nil {
            if al_release(context) { self.context = nil } else { issues.append("回调未退出") }
        }
        if !uid.isEmpty {
            do {
                let current = try HAL.current().object(kAudioDevicePropertyDeviceUID)
                report += "\n停止后 UID \(current == uid ? "一致" : "变化")"
            } catch { report += "\n停止后暂无可核对的默认输出：" + error.localizedDescription }
        }
        return issues
    }
}
