import AVFoundation
import Observation
import Photos
import SwiftUI

/// Moves pictures and sound from the camera's thread to the screen, the speaker and the recording.
final class Feed {
    let layer = AVSampleBufferDisplayLayer()
    private let decoder = Decoder(), sound = Sound(), lock = NSLock()
    private var last: CVPixelBuffer?, recorder: Recorder?
    private var hearing = false
    init() {
        layer.videoGravity = .resizeAspect
        decoder.onPicture = { [weak self] p in self?.show(p) }
    }
    func video(_ f: Frame) {
        let s = decoder.take(f)
        lock.withLock { if let s { recorder?.add(s, isKey: f.isKey) } }
    }
    func audio(_ d: Data) {
        let hear = lock.withLock { recorder?.add(sound: d); return hearing }
        if hear { sound?.play(d) }
    }
    private func show(_ p: CVPixelBuffer) {
        lock.withLock { last = p }
        var f: CMVideoFormatDescription?, s: CMSampleBuffer?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: p, formatDescriptionOut: &f)
        guard let f else { return }
        var t = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: p, formatDescription: f, sampleTiming: &t, sampleBufferOut: &s)
        guard let s else { return }
        if let a = CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: true) as? [NSMutableDictionary] { a.first?[kCMSampleAttachmentKey_DisplayImmediately] = true }
        if layer.sampleBufferRenderer.status == .failed { layer.sampleBufferRenderer.flush() }
        layer.sampleBufferRenderer.enqueue(s)
    }
    func hear(_ on: Bool) { lock.withLock { hearing = on }; if on { sound?.start() } else { sound?.stop() } }
    func photo() -> UIImage? {
        guard let p = lock.withLock({ last }) else { return nil }
        let i = CIImage(cvPixelBuffer: p)
        return CIContext().createCGImage(i, from: i.extent).map { UIImage(cgImage: $0) }
    }
    func record() -> Bool {
        guard let f = decoder.format, let r = try? Recorder(format: f) else { return false }
        lock.withLock { recorder = r }; return true
    }
    func finish() async -> URL? { let r = lock.withLock { () -> Recorder? in defer { recorder = nil }; return recorder }; return await r?.finish() }
}

@MainActor @Observable final class AppModel {
    private(set) var cameras: [Camera] = []
    private(set) var camera: Camera?
    private(set) var state = LinkState.searching
    private(set) var recordingSince: Date?
    private(set) var turning: Turn?
    var note: String?
    var hearing = false { didSet { feed.hear(hearing && awake) } }
    var swapped = UserDefaults.standard.bool(forKey: "swapped") { didSet { UserDefaults.standard.set(swapped, forKey: "swapped") } }
    let feed = Feed()
    private var link: Link?
    private var awake = false
    private var fixed: (String, UInt16)?

    init() {
        cameras = Vault.load()
        #if DEBUG
        if let d = UserDefaults.standard.string(forKey: "demo") {
            cameras = d == "signin" ? [] : [Camera(id: "TNPTEST-123456-ABCDE", name: "Living room", password: "demopassword123", key: "TESTKEY", encrypted: true)]
            fixed = ("127.0.0.1", d == "lost" ? 9 : 32108)
        }
        #endif
        let chosen = UserDefaults.standard.string(forKey: "camera")
        camera = cameras.first { $0.id == chosen } ?? cameras.first
    }

    func signIn(email: String, password: String) async throws {
        let found = try await Cloud.cameras(email: email, password: password)
        try Vault.save(found); cameras = found; choose(found[0])
    }
    func choose(_ c: Camera) {
        UserDefaults.standard.set(c.id, forKey: "camera"); disconnect(); camera = c
        if awake { connect() }
    }
    func signOut() { hearing = false; disconnect(); Vault.clear(); cameras = []; camera = nil }

    func wake() { guard !awake else { return }; awake = true; connect(); if hearing { feed.hear(true) } }
    func sleep() { awake = false; disconnect(); feed.hear(false) }

    private func connect() {
        guard let camera, link == nil else { return }
        state = .searching
        let l = Link(camera: camera, fixed: fixed), feed = feed
        l.onVideo = { feed.video($0) }; l.onAudio = { feed.audio($0) }
        l.onState = { [weak self, weak l] s in Task { @MainActor in
            guard let self, let l, self.link === l else { return }
            self.state = s; UIApplication.shared.isIdleTimerDisabled = s == .live
            if s != .live, self.recordingSince != nil { self.record() }
        } }
        l.onAddress = { [weak self] a in Task { @MainActor in self?.remember(a, camera.id) } }
        link = l; l.start()
    }
    private func disconnect() {
        if recordingSince != nil { record() }
        turning = nil; link?.stop(); link = nil; UIApplication.shared.isIdleTimerDisabled = false
    }
    private func remember(_ a: String, _ id: String) {
        guard fixed == nil, let i = cameras.firstIndex(where: { $0.id == id }), cameras[i].lastAddress != a else { return }
        cameras[i].lastAddress = a; if camera?.id == id { camera = cameras[i] }; try? Vault.save(cameras)
    }

    func turn(_ t: Turn?) {
        guard t != turning else { return }
        turning = t
        guard let t else { link?.halt(); return }
        let real: Turn = swapped ? (t == .left ? .right : t == .right ? .left : t) : t
        link?.move(real); UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }
    func nudge(_ t: Turn) { turn(t); Task { try? await Task.sleep(for: .milliseconds(450)); turn(nil) } }

    func photo() {
        guard let i = feed.photo() else { note = "No picture yet"; return }
        Task { note = await Album.save { PHAssetChangeRequest.creationRequestForAsset(from: i) } ? "Photo saved to Photos" : Album.refused }
    }
    func record() {
        if recordingSince == nil {
            if feed.record() { recordingSince = .now } else { note = "Recording could not start" }
            return
        }
        recordingSince = nil
        Task {
            guard let u = await feed.finish() else { note = "The recording was too short to save"; return }
            note = await Album.save { PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: u) } ? "Video saved to Photos" : Album.refused
            try? FileManager.default.removeItem(at: u)
        }
    }
}

enum Album {
    static let refused = "Lamha needs permission to add to Photos. Turn it on in Settings > Apps > Lamha > Photos."
    static func save(_ change: @escaping () -> Void) async -> Bool {
        let s = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard s == .authorized || s == .limited else { return false }
        return (try? await PHPhotoLibrary.shared().performChanges(change)) != nil
    }
}

/// The camera's keys, kept in the iPhone's keychain.
enum Vault {
    struct Failed: Error {}
    private static let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.lamha.camera", kSecAttrAccount: "cameras"]
    static func load() -> [Camera] {
        var r: CFTypeRef?
        guard SecItemCopyMatching(q.merging([kSecReturnData: true]) { $1 } as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return [] }
        return (try? JSONDecoder().decode([Camera].self, from: d)) ?? []
    }
    static func save(_ c: [Camera]) throws {
        let d = try JSONEncoder().encode(c); clear()
        guard SecItemAdd(q.merging([kSecValueData: d, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 } as CFDictionary, nil) == errSecSuccess else { throw Failed() }
    }
    static func clear() { SecItemDelete(q as CFDictionary) }
}
