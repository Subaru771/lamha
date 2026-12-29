import AVFoundation
import VideoToolbox

/// Turns the camera's H.264 into pictures.
final class Decoder {
    var onPicture: (CVPixelBuffer) -> Void = { _ in }
    private(set) var format: CMVideoFormatDescription?
    private var session: VTDecompressionSession?, sets: [Data] = []

    /// Also returns the compressed sample, for recording.
    @discardableResult func take(_ f: Frame) -> CMSampleBuffer? {
        var body = Data(), newSets: [Data] = []
        for u in Media.units(f.bytes) {
            switch u[0] & 31 {
            case 7, 8: newSets.append(u)
            case 1, 5: body += Data(be32: UInt32(u.count)) + u
            default: break
            }
        }
        if newSets.count >= 2, newSets != sets || session == nil { sets = newSets; rebuild() }
        guard let format, !body.isEmpty, let s = Decoder.sample(body, format, key: f.isKey) else { return nil }
        if let session {
            let r = VTDecompressionSessionDecodeFrame(session, sampleBuffer: s, flags: [], infoFlagsOut: nil) { [weak self] st, _, img, _, _ in
                if st == noErr, let img { self?.onPicture(img) }
            }
            if r == kVTInvalidSessionErr { self.session = nil }
        }
        return s
    }
    private func rebuild() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil; format = nil
        let a = [UInt8](sets[0]), b = [UInt8](sets[1])
        a.withUnsafeBufferPointer { p in b.withUnsafeBufferPointer { q in
            _ = CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: 2, parameterSetPointers: [p.baseAddress!, q.baseAddress!],
                parameterSetSizes: [a.count, b.count], nalUnitHeaderLength: 4, formatDescriptionOut: &format)
        } }
        guard let format else { return }
        let want = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: want, outputCallback: nil, decompressionSessionOut: &session)
    }
    static func sample(_ d: Data, _ format: CMFormatDescription, key: Bool) -> CMSampleBuffer? {
        var block: CMBlockBuffer?, s: CMSampleBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: d.count, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: d.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block else { return nil }
        d.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: d.count) }
        var t = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid), n = d.count
        CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
            sampleTimingArray: &t, sampleSizeEntryCount: 1, sampleSizeArray: &n, sampleBufferOut: &s)
        if let s, !key, let l = CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: true) as? [NSMutableDictionary] { l.first?[kCMSampleAttachmentKey_NotSync] = true }
        return s
    }
}

/// Saves the camera's own video, unchanged, and its sound into an MP4.
final class Recorder {
    let url: URL
    private let writer: AVAssetWriter, video: AVAssetWriterInput, sound: AVAssetWriterInput
    private var started = false, soundTime = CMTime.zero
    private let ears = Sound()
    init(format: CMVideoFormatDescription) throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("Lamha-\(UUID().uuidString).mp4")
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        video = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
        sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32000])
        for i in [video, sound] { i.expectsMediaDataInRealTime = true; writer.add(i) }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
    func add(_ s: CMSampleBuffer, isKey: Bool) {
        if !started {
            guard isKey else { return }
            started = true; soundTime = s.presentationTimeStamp; writer.startSession(atSourceTime: s.presentationTimeStamp)
        }
        if video.isReadyForMoreMediaData { video.append(s) }
    }
    func add(sound d: Data) {
        guard started, let b = ears?.decode(d), sound.isReadyForMoreMediaData, let s = Recorder.packet(b, at: soundTime) else { return }
        if sound.append(s) { soundTime = soundTime + CMTime(value: CMTimeValue(b.frameLength), timescale: 16000) }
    }
    private static func packet(_ b: AVAudioPCMBuffer, at t: CMTime) -> CMSampleBuffer? {
        var s: CMSampleBuffer?
        var time = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 16000), presentationTimeStamp: t, decodeTimeStamp: .invalid)
        guard CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: b.format.formatDescription,
                sampleCount: CMItemCount(b.frameLength), sampleTimingEntryCount: 1, sampleTimingArray: &time, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &s) == noErr, let s,
              CMSampleBufferSetDataBufferFromAudioBufferList(s, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: b.audioBufferList) == noErr else { return nil }
        return s
    }
    func finish() async -> URL? {
        guard started else { writer.cancelWriting(); return nil }
        video.markAsFinished(); sound.markAsFinished(); await writer.finishWriting()
        return writer.status == .completed ? url : nil
    }
}

/// Plays the camera's AAC sound.
final class Sound {
    static var asbd: AudioStreamBasicDescription {
        AudioStreamBasicDescription(mSampleRate: 16000, mFormatID: kAudioFormatMPEG4AAC, mFormatFlags: 2, mBytesPerPacket: 0, mFramesPerPacket: 1024,
            mBytesPerFrame: 0, mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
    }
    private let input: AVAudioFormat, output = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!, converter: AVAudioConverter
    private var engine: AVAudioEngine?, player: AVAudioPlayerNode?
    private let lock = NSLock(); private var queued = 0
    init?() {
        var a = Sound.asbd
        guard let f = AVAudioFormat(streamDescription: &a), let c = AVAudioConverter(from: f, to: output) else { return nil }
        input = f; converter = c
    }
    func start() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers); try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        let e = AVAudioEngine(), p = AVAudioPlayerNode(); e.attach(p); e.connect(p, to: e.mainMixerNode, format: output)
        do { try e.start() } catch { return }
        p.play(); lock.withLock { engine = e; player = p; queued = 0 }
    }
    func stop() { let (e, p) = lock.withLock { () -> (AVAudioEngine?, AVAudioPlayerNode?) in defer { engine = nil; player = nil }; return (engine, player) }; p?.stop(); e?.stop() }
    func decode(_ d: Data) -> AVAudioPCMBuffer? {
        let c = AVAudioCompressedBuffer(format: input, packetCapacity: 1, maximumPacketSize: max(d.count, 1))
        d.copyBytes(to: c.data.assumingMemoryBound(to: UInt8.self), count: d.count)
        c.byteLength = UInt32(d.count); c.packetCount = 1
        c.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(d.count))
        guard let o = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 2048) else { return nil }
        var given = false, err: NSError?
        converter.convert(to: o, error: &err) { _, s in if given { s.pointee = .noDataNow; return nil }; given = true; s.pointee = .haveData; return c }
        return err == nil && o.frameLength > 0 ? o : nil
    }
    func play(_ d: Data) {
        guard let p = lock.withLock({ queued < 10 ? player : nil }), let b = decode(d) else { return }
        lock.withLock { queued += 1 }
        p.scheduleBuffer(b) { [weak self] in guard let self else { return }; self.lock.withLock { self.queued -= 1 } }
    }
}

/// Turns microphone sound into the small AAC pieces the camera plays.
final class VoiceCoder {
    private let pcm = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private let aac: AVAudioFormat, squeeze: AVAudioConverter
    private var resample: AVAudioConverter?, held: [Int16] = []
    /// How loud the last piece was, from 0 to 1.
    private(set) var level: Float = 0
    init?() {
        guard let f = AVAudioFormat(settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1]),
              let c = AVAudioConverter(from: pcm, to: f) else { return nil }
        aac = f; squeeze = c; c.bitRate = 32000
    }
    func take(_ b: AVAudioPCMBuffer) -> [Data] {
        if resample?.inputFormat != b.format { resample = AVAudioConverter(from: b.format, to: pcm); resample?.downmix = true }
        let room = AVAudioFrameCount(Double(b.frameLength) * 16000 / b.format.sampleRate) + 64
        guard let r = resample, let o = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: room) else { return [] }
        var given = false, err: NSError?
        r.convert(to: o, error: &err) { _, s in if given { s.pointee = .noDataNow; return nil }; given = true; s.pointee = .haveData; return b }
        guard err == nil, let p = o.int16ChannelData else { return [] }
        held += UnsafeBufferPointer(start: p[0], count: Int(o.frameLength))
        var out: [Data] = []
        while held.count >= 1024 { out += piece(Array(held.prefix(1024))); held.removeFirst(1024) }
        return out
    }
    private func piece(_ x: [Int16]) -> [Data] {
        level = min(1, Float(x.reduce(0.0) { $0 + Double($1) * Double($1) } / 1024).squareRoot() / 6000)
        guard let i = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 1024) else { return [] }
        i.frameLength = 1024; x.withUnsafeBufferPointer { i.int16ChannelData![0].update(from: $0.baseAddress!, count: 1024) }
        let o = AVAudioCompressedBuffer(format: aac, packetCapacity: 4, maximumPacketSize: max(squeeze.maximumOutputPacketSize, 768))
        var given = false, err: NSError?
        squeeze.convert(to: o, error: &err) { _, s in if given { s.pointee = .noDataNow; return nil }; given = true; s.pointee = .haveData; return i }
        guard err == nil, let d = o.packetDescriptions else { return [] }
        return (0..<Int(o.packetCount)).compactMap { k in
            let n = Int(d[k].mDataByteSize); guard n > 0, n < 960 else { return nil }
            return VoiceCoder.wrap(Data(bytes: o.data + Int(d[k].mStartOffset), count: n))
        }
    }
    static func wrap(_ d: Data) -> Data {
        let n = d.count + 7
        return Data([0xFF, 0xF1, 0x60, 0x40 | UInt8(n >> 11), UInt8(n >> 3 & 255), UInt8(n & 7) << 5 | 0x1F, 0xFC]) + d
    }
}
