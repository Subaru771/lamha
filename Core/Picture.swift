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

/// Saves the camera's own video and sound into an MP4, without lowering quality.
final class Recorder {
    let url: URL
    private let writer: AVAssetWriter, video: AVAssetWriterInput, sound: AVAssetWriterInput
    private var started = false, soundTime = CMTime.zero
    static let soundFormat: CMAudioFormatDescription = {
        var a = Sound.asbd, f: CMAudioFormatDescription?
        let cookie: [UInt8] = [0x14, 0x08]   // AAC-LC, 16 kHz, one channel
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &a, layoutSize: 0, layout: nil, magicCookieSize: 2, magicCookie: cookie, extensions: nil, formatDescriptionOut: &f)
        return f!
    }()
    init(format: CMVideoFormatDescription) throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("Lamha-\(UUID().uuidString).mp4")
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        video = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
        sound = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: Recorder.soundFormat)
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
        guard started, sound.isReadyForMoreMediaData, let s = Recorder.packet(d, at: soundTime) else { return }
        sound.append(s); soundTime = soundTime + CMTime(value: 1024, timescale: 16000)
    }
    private static func packet(_ d: Data, at t: CMTime) -> CMSampleBuffer? {
        var block: CMBlockBuffer?, s: CMSampleBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: d.count, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: d.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block else { return nil }
        d.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: d.count) }
        var p = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(d.count))
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: soundFormat, sampleCount: 1,
            presentationTimeStamp: t, packetDescriptions: &p, sampleBufferOut: &s)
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
