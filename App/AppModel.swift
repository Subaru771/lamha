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
    private(set) var patrolling = false
    var patrolStay = UserDefaults.standard.object(forKey: "patrolStay") as? Int ?? 10 { didSet { UserDefaults.standard.set(patrolStay, forKey: "patrolStay") } }
    @ObservationIgnored private var rounds: Task<Void, Never>?
    /// What the camera last said about itself, with the change just asked for already shown.
    private(set) var info: Info?
    private(set) var hasLamp = false
    private(set) var version = ""
    /// Whether the card gets recordings at all. Nil when the camera has no such choice.
    private(set) var keeps: Bool?
    private(set) var talking = false
    private(set) var voiceLevel: Float = 0
    private(set) var places: [Place] = []
    private(set) var saving = false
    private(set) var clips: [Clip]?
    /// The moment being watched from the memory card; nil while live.
    private(set) var moment: Date?
    /// Watching over the internet instead of the home Wi-Fi.
    private(set) var away = false
    private var sharpHome = UserDefaults.standard.object(forKey: "sharp") as? Bool ?? true
    private var sharpAway = UserDefaults.standard.bool(forKey: "sharpAway")
    /// Away from home the picture starts light, to save mobile data. Each place remembers its own choice.
    var sharp: Bool {
        get { away ? sharpAway : sharpHome }
        set {
            if away { sharpAway = newValue } else { sharpHome = newValue }
            UserDefaults.standard.set(newValue, forKey: away ? "sharpAway" : "sharp"); if recordingSince != nil { record() }; link?.sharpen(newValue)
        }
    }
    var note: String?
    var hearing = false { didSet { feed.hear(hearing && awake) } }
    var swapped = UserDefaults.standard.bool(forKey: "swapped") { didSet { UserDefaults.standard.set(swapped, forKey: "swapped") } }
    let feed = Feed()
    private var link: Link?
    private var awake = false
    private var fixed: (String, UInt16)?
    @ObservationIgnored private var farDemo = false
    @ObservationIgnored private var known: Info?
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var quiet = Date.distantPast
    @ObservationIgnored private var snapshot: UIImage?
    @ObservationIgnored private var newName = ""
    @ObservationIgnored private var voice: Voice?

    init() {
        cameras = Vault.load()
        #if DEBUG
        if let d = UserDefaults.standard.string(forKey: "demo") {
            cameras = d == "signin" ? [] : [Camera(id: "TNPTEST-123456-ABCDE", name: "Living room", password: "demopassword123", key: "TESTKEY", encrypted: true)]
            if d.hasPrefix("away") { farDemo = true; cameras[0].servers = "MJFBIGLGIEFAKOGEPBEPOGFKHFDFEHHFGLEBLI" }
            fixed = ("127.0.0.1", d == "lost" ? 9 : d == "asleep" ? 32110 : d == "nocard" || d == "auto" ? 32111 : 32108)
        }
        #endif
        let chosen = UserDefaults.standard.string(forKey: "camera")
        camera = cameras.first { $0.id == chosen } ?? cameras.first
    }

    func signIn(email: String, password: String) async throws {
        let (found, pass) = try await Cloud.signIn(email: email, password: password)
        try Vault.save(found); Vault.keep(pass); cameras = found; choose(found[0])
    }
    /// The camera makes itself a new password when it restarts. This fetches it, so nobody has to sign in again.
    private func renew(_ old: Camera) {
        guard let pass = Vault.pass() else { return }
        state = .renewing; let mine = link
        Task {
            for wait in [0.0, 4, 8, 15] {
                try? await Task.sleep(for: .seconds(wait))
                guard link === mine, awake else { return }
                do {
                    guard var new = try await Cloud.cameras(pass).first(where: { $0.id == old.id }) else { break }
                    guard new.password != old.password || new.key != old.key else { continue }
                    guard link === mine, let i = cameras.firstIndex(where: { $0.id == old.id }) else { return }
                    new.lastAddress = cameras[i].lastAddress ?? new.lastAddress; cameras[i] = new; camera = new; try? Vault.save(cameras)
                    link?.stop(); link = nil; connect(); return
                } catch Cloud.Problem.offline { continue } catch { break }
            }
            if link === mine { state = .refused }
        }
    }
    func choose(_ c: Camera) {
        UserDefaults.standard.set(c.id, forKey: "camera"); patrol(false); disconnect(); camera = c
        if awake { connect() }
    }
    func signOut() { patrol(false); hearing = false; disconnect(); Vault.clear(); PlaceBook.forgetAll(); places = []; cameras = []; camera = nil }

    func wake() { guard !awake else { return }; awake = true; connect(); if hearing { feed.hear(true) } }
    func sleep() { patrol(false); awake = false; disconnect(); feed.hear(false) }

    private func connect() {
        guard let camera, link == nil else { return }
        state = .searching
        let l = Link(camera: camera, fixed: fixed, home: !farDemo, sharp: sharpHome, sharpAway: sharpAway), feed = feed
        l.onVideo = { feed.video($0) }; l.onAudio = { feed.audio($0) }
        l.onState = { [weak self, weak l] s in Task { @MainActor in
            guard let self, let l, self.link === l else { return }
            self.state = s; UIApplication.shared.isIdleTimerDisabled = s == .live
            if s != .live { if self.recordingSince != nil { self.record() }; self.talk(false) }
            if s == .searching { self.moment = nil }
            if s == .refused, self.fixed == nil { self.renew(camera) }
        } }
        l.onInfo = { [weak self, weak l] i in Task { @MainActor in if let self, let l, self.link === l { self.learn(i) } } }
        l.onAway = { [weak self, weak l] v in Task { @MainActor in if let self, let l, self.link === l { self.away = v } } }
        l.onSaved = { [weak self] n in Task { @MainActor in self?.saved(n) } }
        l.onLamp = { [weak self, weak l] v in Task { @MainActor in if let self, let l, self.link === l { self.hasLamp = v } } }
        l.onKeeping = { [weak self, weak l] v in Task { @MainActor in if let self, let l, self.link === l { self.keeps = v } } }
        l.onVersion = { [weak self, weak l] v in Task { @MainActor in if let self, let l, self.link === l { self.version = v } } }
        l.onClips = { [weak self] c in Task { @MainActor in self?.clips = c } }
        l.onMoment = { [weak self] d in Task { @MainActor in
            guard let self, self.moment != nil else { return }
            if let d { self.moment = d } else { self.goLive(); self.note = "That was the last recording" }
        } }
        l.onAddress = { [weak self] a in Task { @MainActor in self?.remember(a, camera.id) } }
        link = l; l.start()
        // Cameras added before Lamha worked away from home don't know YI's servers yet.
        if camera.servers == nil, fixed == nil, let pass = Vault.pass() {
            Task { [weak l] in
                guard let s = try? await Cloud.cameras(pass).first(where: { $0.id == camera.id })?.servers else { return }
                l?.learn(servers: s)
                guard let i = cameras.firstIndex(where: { $0.id == camera.id }) else { return }
                cameras[i].servers = s; if self.camera?.id == camera.id { self.camera = cameras[i] }; try? Vault.save(cameras)
            }
        }
    }
    private func disconnect() {
        if recordingSince != nil { record() }
        talk(false); moment = nil; clips = nil; info = nil; known = nil; hasLamp = false; version = ""; keeps = nil; saving = false
        turning = nil; link?.stop(); link = nil; UIApplication.shared.isIdleTimerDisabled = false
    }
    private func remember(_ a: String, _ id: String) {
        guard fixed == nil, let i = cameras.firstIndex(where: { $0.id == id }), cameras[i].lastAddress != a else { return }
        cameras[i].lastAddress = a; if camera?.id == id { camera = cameras[i] }; try? Vault.save(cameras)
    }

    // MARK: Settings

    private func learn(_ i: Info) {
        asked += 1; known = i
        guard Date() > quiet || info == nil else { return }     // an answer to an earlier tap must not undo the latest one
        info = i
        places = i.places.map { Place(id: $0, name: PlaceBook.name(camera?.id ?? "", $0)) }
    }
    /// Shows the change at once, sends it, then checks what the camera really did.
    func change(_ o: Order, _ edit: (inout Info) -> Void) {
        guard var i = info, let link else { return }
        edit(&i); info = i; asked += 1; quiet = Date() + 1; let mine = asked
        link.send(o); UISelectionFeedbackGenerator().selectionChanged()
        Task {
            try? await Task.sleep(for: .seconds(1.2)); self.link?.send(.ask)
            try? await Task.sleep(for: .seconds(4))
            guard asked == mine, self.link === link, let k = known else { return }
            info = k; note = "The camera didn't answer, so nothing was changed"
        }
    }
    func send(_ o: Order) { link?.send(o) }
    enum Recording: Hashable { case never, moving, always }
    var recording: Recording { keeps == false ? .never : info?.recordsAlways == true ? .always : .moving }
    func record(_ r: Recording) {
        if keeps != nil, keeps != (r != .never) { keeps = r != .never; link?.send(.keeps(r != .never)); link?.send(.keeping) }
        if r != .never { change(.recordsAlways(r == .always)) { $0.recordsAlways = r == .always } } else { UISelectionFeedbackGenerator().selectionChanged() }
    }
    /// Off means the camera stops watching, recording and sending alerts. It stays on the Wi-Fi so it can be turned on again.
    func power(_ on: Bool) {
        if !on { patrol(false); turn(nil) }
        change(.asleep(!on)) { $0.asleep = !on }
    }
    func restart() { link?.send(.restart); note = "The camera is restarting. It will be back in about a minute." }

    // MARK: Saved places

    func savePlace(_ name: String) {
        guard !saving, state == .live else { return }
        saving = true; newName = name; snapshot = feed.photo(); link?.send(.savePlace)
        Task { try? await Task.sleep(for: .seconds(6)); if saving { saved(nil) } }
    }
    private func saved(_ n: Int?) {
        guard saving, let camera else { return }
        saving = false
        guard let n else { note = "The camera couldn't save this view. It can keep up to 8."; return }
        PlaceBook.keep(camera.id, n, name: newName, picture: snapshot)
        withAnimation(.snappy) { places = (places.filter { $0.id != n } + [Place(id: n, name: newName)]).sorted { $0.id < $1.id } }
        link?.send(.ask)
    }
    func go(_ p: Place) { link?.send(.goPlace(p.id)); UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    func rename(_ p: Place, _ name: String) {
        guard let camera, let i = places.firstIndex(of: p) else { return }
        PlaceBook.keep(camera.id, p.id, name: name, picture: nil); places[i].name = name
    }
    func remove(_ p: Place) {
        guard let camera else { return }
        PlaceBook.forget(camera.id, p.id); withAnimation(.snappy) { places.removeAll { $0.id == p.id } }
        link?.send(.dropPlace(p.id)); Task { try? await Task.sleep(for: .seconds(1)); link?.send(.ask) }
    }
    func picture(_ p: Place) -> UIImage? { camera.flatMap { PlaceBook.picture($0.id, p.id) } }

    // MARK: The memory card

    func loadClips() { link?.send(.clips) }
    /// Plays from this moment, or from the next recording after it.
    func play(_ d: Date) {
        guard let all = clips, let last = all.last else { return }
        let c = all.first { $0.end > d + 2 } ?? last
        if recordingSince != nil { record() }
        talk(false); moment = max(d, c.start); link?.play(max(d, c.start))
    }
    func skip(_ forward: Bool) {
        guard let all = clips, let now = moment ?? all.last?.end else { return }
        if forward { if let c = all.first(where: { $0.start > now }) { play(c.start) } else { note = "This is the newest recording" } }
        else if let c = all.last(where: { $0.start < now - 4 }) { play(c.start) } else { note = "This is the oldest recording" }
    }
    func goLive() {
        guard moment != nil else { return }
        if recordingSince != nil { record() }
        moment = nil; link?.goLive()
    }

    // MARK: Talking

    func talk(_ on: Bool) {
        guard on != talking else { return }
        guard on else {
            talking = false; voiceLevel = 0; voice?.stop(); voice = nil; link?.send(.hush); feed.hear(hearing && awake); return
        }
        guard state == .live, moment == nil else { return }
        #if DEBUG
        if UserDefaults.standard.string(forKey: "demo") == "talk" { talking = true; voiceLevel = 0.6; return }
        #endif
        switch AVAudioApplication.shared.recordPermission {
        case .granted: break
        case .denied: note = "Lamha can't hear you. Turn on the microphone in Settings > Apps > Lamha."; return
        default:
            Task { note = await AVAudioApplication.requestRecordPermission() ? "Now press the microphone again to talk" : "Lamha can't hear you without the microphone" }
            return
        }
        feed.hear(false)
        guard let v = Voice(), let link else { note = "The microphone isn't available"; feed.hear(hearing); return }
        v.onPiece = { [weak link] d in link?.say(d) }
        v.onLevel = { [weak self] l in Task { @MainActor in guard let self, self.talking else { return }; self.voiceLevel = l } }
        link.send(.talk)
        do { try v.start(); voice = v; talking = true; UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        catch { link.send(.hush); feed.hear(hearing); note = "The microphone isn't available" }
    }

    // MARK: Turning, photos and videos

    func turn(_ t: Turn?) {
        if t != nil, patrolling { patrol(false) }
        guard t != turning else { return }
        swing(t); if t != nil { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    }
    private func swing(_ t: Turn?) {
        turning = t
        guard let t else { link?.halt(); return }
        link?.move(swapped ? (t == .left ? .right : t == .right ? .left : t) : t)
    }
    /// Looks around for as long as Lamha is open. Turning by hand ends it.
    func patrol(_ on: Bool) {
        guard on != patrolling else { return }
        patrolling = on; rounds?.cancel(); rounds = nil
        guard on else { if turning != nil { swing(nil) }; return }
        if info?.following == true { change(.following(false)) { $0.following = false } }
        rounds = Task {
            var step = 0
            while !Task.isCancelled {
                if info?.following == true { patrol(false); return }
                if state == .live, moment == nil {
                    swing(Patrol.way(step)); step += 1
                    try? await Task.sleep(for: .seconds(Patrol.seconds))
                    if Task.isCancelled { return }
                    swing(nil)
                }
                try? await Task.sleep(for: .seconds(patrolStay))
            }
        }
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

struct Place: Identifiable, Equatable { let id: Int; var name: String }

/// Names and small pictures of the saved places. They stay on this iPhone; the camera only knows numbers.
enum PlaceBook {
    private static let folder: URL = {
        let u = URL.applicationSupportDirectory.appending(path: "places"); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u
    }()
    private static func names(_ cam: String) -> [String: String] { UserDefaults.standard.dictionary(forKey: "places." + cam) as? [String: String] ?? [:] }
    private static func file(_ cam: String, _ n: Int) -> URL { folder.appending(path: "\(cam)-\(n).jpg") }
    static func name(_ cam: String, _ n: Int) -> String { names(cam)["\(n)"] ?? "Place \(n)" }
    static func picture(_ cam: String, _ n: Int) -> UIImage? { UIImage(contentsOfFile: file(cam, n).path) }
    static func keep(_ cam: String, _ n: Int, name: String, picture: UIImage?) {
        var all = names(cam); all["\(n)"] = name; UserDefaults.standard.set(all, forKey: "places." + cam)
        guard let p = picture else { return }
        let size = CGSize(width: 480, height: 480 * p.size.height / max(p.size.width, 1)), plain = UIGraphicsImageRendererFormat(); plain.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: plain).jpegData(withCompressionQuality: 0.8) { _ in p.draw(in: CGRect(origin: .zero, size: size)) }
        try? small.write(to: file(cam, n), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func forget(_ cam: String, _ n: Int) {
        var all = names(cam); all["\(n)"] = nil; UserDefaults.standard.set(all, forKey: "places." + cam); try? FileManager.default.removeItem(at: file(cam, n))
    }
    static func forgetAll() {
        for k in UserDefaults.standard.dictionaryRepresentation().keys where k.hasPrefix("places.") { UserDefaults.standard.removeObject(forKey: k) }
        for u in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: u) }
    }
}

/// The iPhone's microphone, while the user is talking.
final class Voice {
    var onPiece: (Data) -> Void = { _ in }
    var onLevel: (Float) -> Void = { _ in }
    private let engine = AVAudioEngine(), coder: VoiceCoder
    init?() { guard let c = VoiceCoder() else { return nil }; coder = c }
    func start() throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers]); try s.setActive(true)
        let i = engine.inputNode, f = i.outputFormat(forBus: 0)
        guard f.sampleRate > 0, f.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
        i.installTap(onBus: 0, bufferSize: 2048, format: f) { [weak self] b, _ in
            guard let self else { return }
            for p in self.coder.take(b) { self.onPiece(p) }
            self.onLevel(self.coder.level)
        }
        engine.prepare(); try engine.start()
    }
    func stop() { engine.inputNode.removeTap(onBus: 0); engine.stop() }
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
    private static func q(_ name: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.lamha.camera", kSecAttrAccount: name] }
    private static func read<T: Decodable>(_ name: String) -> T? {
        var r: CFTypeRef?
        guard SecItemCopyMatching(q(name).merging([kSecReturnData: true]) { $1 } as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
    private static func write<T: Encodable>(_ v: T, _ name: String) throws {
        let d = try JSONEncoder().encode(v); SecItemDelete(q(name) as CFDictionary)
        guard SecItemAdd(q(name).merging([kSecValueData: d, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 } as CFDictionary, nil) == errSecSuccess else { throw Failed() }
    }
    static func load() -> [Camera] { read("cameras") ?? [] }
    static func save(_ c: [Camera]) throws { try write(c, "cameras") }
    static func pass() -> Cloud.Pass? { read("pass") }
    static func keep(_ p: Cloud.Pass) { try? write(p, "pass") }
    static func clear() { for n in ["cameras", "pass"] { SecItemDelete(q(n) as CFDictionary) } }
}
