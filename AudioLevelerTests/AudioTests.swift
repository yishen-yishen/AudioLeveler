import XCTest
import CoreAudio

final class AudioTests: XCTestCase {
    func testRenderLayoutsAndGain() throws {
        for planarIn in [false, true] {
            for planarOut in [false, true] {
                let src = AudioBufferList.allocate(maximumBuffers: planarIn ? 3 : 2)
                let dst = AudioBufferList.allocate(maximumBuffers: planarOut ? 2 : 1)
                let c = try XCTUnwrap(al_create(1, planarIn, planarOut, 4, 4))
                defer {
                    XCTAssertTrue(al_release(c))
                    src.unsafeMutablePointer.deallocate()
                    dst.unsafeMutablePointer.deallocate()
                }
                var samples: [Float] = planarIn ? [1,1,1,1,-1,-1,-1,-1] : [1,-1,1,-1,1,-1,1,-1]
                var result = [Float](repeating: 9, count: 8)
                func fill(_ list: UnsafeMutableAudioBufferListPointer, _ offset: Int, _ planar: Bool, _ p: UnsafeMutablePointer<Float>) {
                    for i in 0..<(planar ? 2 : 1) {
                        list[offset+i] = AudioBuffer(mNumberChannels: planar ? 1 : 2, mDataByteSize: planar ? 16 : 32, mData: p + i*4)
                    }
                }
                samples.withUnsafeMutableBufferPointer { x in
                    result.withUnsafeMutableBufferPointer { y in
                        src[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 16, mData: nil)
                        fill(src, 1, planarIn, x.baseAddress!)
                        fill(dst, 0, planarOut, y.baseAddress!)
                        func render() {
                            XCTAssertEqual(al_render(0, nil, src.unsafePointer, nil, dst.unsafeMutablePointer, nil, UnsafeMutableRawPointer(c)), 0)
                        }
                        for g: Float in [1, 0.5, 0] {
                            al_gain(c, g)
                            render()
                            if g == 1 { XCTAssertEqual(y[0], 0.25) }
                            render()
                            for i in 0..<4 {
                                XCTAssertEqual(y[planarOut ? i : 2*i], g)
                                XCTAssertEqual(y[planarOut ? i+4 : 2*i+1], -g)
                            }
                        }
                        XCTAssertEqual(al_ticks(c), 6)
                        src[1].mDataByteSize = 3
                        y[0] = 1
                        render()
                        XCTAssertTrue(y.allSatisfy { $0 == 0 })
                        XCTAssertEqual(al_errors(c), 1)
                        XCTAssertEqual(al_ticks(c), 6)
                    }
                }
            }
        }
    }

    func stream(_ start: UInt32, _ channels: UInt32) -> Stream {
        Stream(start: start, format: AudioStreamBasicDescription(mSampleRate: 48000,
            mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagsNativeFloatPacked,
            mBytesPerPacket: channels*4, mFramesPerPacket: 1, mBytesPerFrame: channels*4,
            mChannelsPerFrame: channels, mBitsPerChannel: 32, mReserved: 0))
    }

    func testDuplexBoundary() throws {
        let mic = stream(1,1), tap = stream(2,2)
        func resolve(_ ins: [Stream], _ channels: [UInt32]) throws -> Mapping {
            try Mapping(physical: [mic], physicalBuffers: [1], inputs: ins, buffers: channels,
                        outputs: [stream(1,2)], destinations: [2], rate: 48000)
        }
        XCTAssertEqual(try resolve([mic,tap], [1,2]).skip, 1)
        XCTAssertThrowsError(try resolve([tap,mic], [2,1]))
        XCTAssertThrowsError(try resolve([mic], [1]))
        XCTAssertThrowsError(try resolve([mic,stream(1,2)], [1,2]))
    }

    func testAmbiguousStereoMicRejected() {
        let mic = stream(1,2)
        XCTAssertThrowsError(try Mapping(physical: [mic], physicalBuffers: [2],
            inputs: [mic,stream(3,2)], buffers: [2,2], outputs: [mic], destinations: [2], rate: 48000))
    }

    func testInvalidFormat() {
        XCTAssertThrowsError(try stream(1,6).validate(rate: 48000))
        XCTAssertThrowsError(try stream(1,2).validate(rate: 44100))
    }

    func testPartialCleanup() {
        let s = Session()
        s.context = al_create(0, false, false, 512, 960)
        XCTAssertTrue(s.ownsResources)
        XCTAssertTrue(s.close().isEmpty)
        XCTAssertFalse(s.ownsResources)
        XCTAssertTrue(s.close().isEmpty)
    }
}

extension AudioTests {
    func testBadFrameCountsAndSamples() throws {
        let c = try XCTUnwrap(al_create(0, false, false, 2, 1))
        defer { XCTAssertTrue(al_release(c)) }
        var samples: [Float] = [.nan, .infinity, -0.25, 0.5, 1, 1]
        var result = [Float](repeating: 9, count: 6)
        samples.withUnsafeMutableBytes { x in
            result.withUnsafeMutableBytes { y in
                for (a,b): (UInt32,UInt32) in [(0,16),(8,16),(24,24),(16,16)] {
                    var src = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: a, mData: x.baseAddress))
                    var dst = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: b, mData: y.baseAddress))
                    XCTAssertEqual(al_render(0,nil,&src,nil,&dst,nil,UnsafeMutableRawPointer(c)),0)
                    XCTAssertEqual(dst.mBuffers.mDataByteSize,b)
                    if a != 16 { XCTAssertTrue(y.prefix(Int(b)).allSatisfy { $0 == 0 }) }
                }
            }
        }
        XCTAssertEqual(al_errors(c),3)
        XCTAssertEqual(al_ticks(c),1)
        XCTAssertEqual(result.prefix(4), [0,0,-0.25,0.5])
    }
}

extension AudioTests {
    func testAutomaticIOProc() throws {
        let c = try XCTUnwrap(al_create(1, false, true, 512, 960))
        defer { XCTAssertTrue(al_release(c)) }
        XCTAssertTrue(al_prepare_leveler(c, 48000, ALParams(targetLUFS: -18, mode: 1, compression: 0, boostLimit: 15, revision: 0)))
        let src = AudioBufferList.allocate(maximumBuffers: 2)
        let dst = AudioBufferList.allocate(maximumBuffers: 2)
        defer {
            src.unsafeMutablePointer.deallocate()
            dst.unsafeMutablePointer.deallocate()
        }
        var data = (0..<1024).map { Float($0 % 2 == 0 ? 2 : -1) }
        var result = [Float](repeating: 0, count: 1024)
        data.withUnsafeMutableBytes { x in
            result.withUnsafeMutableBytes { y in
                src[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 2048, mData: nil)
                src[1] = AudioBuffer(mNumberChannels: 2, mDataByteSize: 4096, mData: x.baseAddress)
                for i in 0...1 {
                    dst[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 2048, mData: y.baseAddress?.advanced(by: i*2048))
                }
                for _ in 0..<10 {
                    XCTAssertEqual(al_render(0,nil,src.unsafePointer,nil,dst.unsafeMutablePointer,nil,UnsafeMutableRawPointer(c)),0)
                }
            }
        }
        var metrics = ALMetrics()
        XCTAssertEqual(al_metrics(c,&metrics),1)
        XCTAssertEqual(metrics.frames,4800)
        XCTAssertEqual(metrics.outputPeak,-1,accuracy:0.001)
        XCTAssertEqual(metrics.inputPeak,6.0206,accuracy:0.001)
        XCTAssertEqual(result[0],0.89125,accuracy:0.0001)
        XCTAssertEqual(result[512],-result[0]/2)
        XCTAssertEqual(al_errors(c),0)
    }
}

extension AudioTests {
    func testDuplexStreamUsageLayout() throws {
        let usage = DuplexUsage(proc: try XCTUnwrap(al_callback()))
        let offset = try XCTUnwrap(MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn))
        XCTAssertEqual(MemoryLayout<DuplexUsage>.offset(of: \.physical), offset)
        XCTAssertEqual(MemoryLayout<DuplexUsage>.size, offset + 8)
        XCTAssertEqual(usage.count, 2)
        XCTAssertEqual(usage.physical, 0)
        XCTAssertEqual(usage.tap, 1)
    }
}

extension AudioTests {
    func testSlowStartupRetriesOnlyOnceBeforeFirstCallback() {
        var recovery = StartupRecovery()
        XCTAssertFalse(recovery.consume(startDuration: 50_000_000, ticks: 0, waited: 3_000_000_000))
        XCTAssertFalse(recovery.consume(startDuration: 6_000_000_000, ticks: 1, waited: 3_000_000_000))
        XCTAssertFalse(recovery.consume(startDuration: 6_000_000_000, ticks: 0, waited: 100_000_000))
        XCTAssertTrue(recovery.consume(startDuration: 6_000_000_000, ticks: 0, waited: 2_000_000_000))
        XCTAssertFalse(recovery.consume(startDuration: 6_000_000_000, ticks: 0, waited: 3_000_000_000))
    }
}

extension AudioTests {
    func testPresetsThroughABI() throws {
        for mode: UInt32 in 0...2 {
            let dsp = try XCTUnwrap(al_dsp_create(48000, 4800))
            defer { al_dsp_destroy(dsp) }
            XCTAssertEqual(al_dsp_publish(dsp, ALParams(targetLUFS: -18, mode: 3, compression: 1, boostLimit: 15, revision: 0)), 0)
            XCTAssertEqual(al_dsp_publish(dsp, ALParams(targetLUFS: -18, mode: mode, compression: 1, boostLimit: 15, revision: 0)), 1)
            var samples = [Float](repeating: 1, count: 9600)
            XCTAssertEqual(al_dsp_process(dsp, &samples, 4800), 1)
            var m = ALMetrics()
            XCTAssertEqual(al_dsp_read(dsp, &m), 1)
            XCTAssertEqual(m.compressorDB, [0, 9, 13.5][Int(mode)], accuracy: 0.01)
        }
    }
}

extension AudioTests {
    func testOutputOnlyTapChannelNumbering() throws {
        func mapping(_ starts: [UInt32], outputStart: UInt32 = 1) throws -> Mapping {
            try Mapping(physical: [], physicalBuffers: [],
                        inputs: starts.map { stream($0, 2) }, buffers: starts.map { _ in 2 },
                        outputs: [stream(outputStart,2)], destinations: [2], rate: 48000)
        }
        for channel: UInt32 in [1,3] {
            let m = try mapping([channel])
            XCTAssertEqual(m.skip, 0)
            XCTAssertFalse(m.planarIn)
            XCTAssertFalse(m.planarOut)
        }
        XCTAssertThrowsError(try mapping([2]))
        XCTAssertThrowsError(try mapping([4]))
        XCTAssertThrowsError(try mapping([3,5]))
        XCTAssertThrowsError(try mapping([3], outputStart: 3))
        let mic = stream(1,1)
        XCTAssertThrowsError(try Mapping(physical: [mic], physicalBuffers: [1],
            inputs: [mic,stream(3,2)], buffers: [1,2],
            outputs: [stream(1,2)], destinations: [2], rate: 48000))
    }
}
