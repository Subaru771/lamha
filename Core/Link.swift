import Foundation

enum LinkState: Equatable { case searching, connecting, live, asleep, renewing, notFound, refused, noNetwork }
enum Turn: UInt32 { case up = 1, down, left, right }

/// Lamha's own patrol, for cameras that accept the built-in one but never move. It sweeps to one side,
/// across to the other and back to the middle.
enum Patrol {
    static let reach = 3, seconds = 1.0
    static func way(_ step: Int) -> Turn { (reach..<3 * reach).contains(step % (4 * reach)) ? .left : .right }
}

/// Talks to the camera on its own thread, and keeps trying until stopped.
final class Link {
    var onState: (LinkState) -> Void = { _ in }
    /// True when the picture comes over the internet instead of the home Wi-Fi.
    var onAway: (Bool) -> Void = { _ in }
    var onAddress: (String) -> Void = { _ in }
    var onVideo: (Frame) -> Void = { _ in }
    var onAudio: (Data) -> Void = { _ in }
    var onInfo: (Info) -> Void = { _ in }
    /// The number of the place just saved, or nil if the camera could not save it.
    var onSaved: (Int?) -> Void = { _ in }
    var onClips: ([Clip]) -> Void = { _ in }
    var onLamp: (Bool) -> Void = { _ in }
    var onKeeping: (Bool) -> Void = { _ in }
    var onVersion: (String) -> Void = { _ in }
    /// The moment being played from the memory card, once a second; nil when there is nothing more to play.
    var onMoment: (Date?) -> Void = { _ in }

    private enum Job { case order(Order), voice(Data), play(Date), live, sharp(Bool) }
    private let camera: Camera, fixed: (String, UInt16)?, home: Bool
    private let lock = NSLock()
    private var running = false, jobs: [Job] = [], sharp: Bool, sharpAway: Bool, away = false, servers: String?

    /// `home: false` skips the search on the Wi-Fi, for trying the way over the internet.
    init(camera: Camera, fixed: (String, UInt16)? = nil, home: Bool = true, sharp: Bool = true, sharpAway: Bool = false) {
        self.camera = camera; self.fixed = fixed; self.home = home; self.sharp = sharp; self.sharpAway = sharpAway; servers = camera.servers
    }
    func learn(servers s: String) { lock.withLock { servers = s } }

    func start() { lock.withLock { running = true }; let t = Thread { [self] in run() }; t.qualityOfService = .userInteractive; t.start() }
    func stop() { lock.withLock { running = false } }
    func move(_ t: Turn) { send(Order(0x4012, Data(be32: t.rawValue) + Data(be32: 0))) }
    func halt() { send(Order(0x4013)) }
    func send(_ o: Order) { add(.order(o)) }
    /// One piece of the user's voice, as AAC with its ADTS wrapper.
    func say(_ aac: Data) { add(.voice(aac)) }
    func play(_ at: Date) { add(.play(at)) }
    func goLive() { add(.live) }
    func sharpen(_ on: Bool) { lock.withLock { if away { sharpAway = on } else { sharp = on } }; add(.sharp(on)) }
    private func add(_ j: Job) { lock.withLock { jobs.append(j) } }
    private var on: Bool { lock.withLock { running } }

    private func run() {
        var address = camera.lastAddress
        /// After a miss the advice stays on the screen while the search goes on.
        var missed = false
        while on {
            if !missed { onState(.searching) }
            let wifi = Network.wifi(), gates = Away.servers(lock.withLock { servers } ?? "")
            if home, wifi != nil || fixed != nil, let s = Socket(home: true) {
                defer { s.shut() }
                if let (from, hello) = find(s, first: address, rounds: gates.isEmpty ? 8 : 4) {
                    address = from.text; settle(false); onAddress(from.text); missed = false; onState(.connecting)
                    if talk(s, from, hello) { onState(.refused); return }
                    pause(1); continue
                }
            }
            var heard = false
            if on, !gates.isEmpty, fixed == nil || !home, let s = Socket(home: false) {
                defer { s.shut() }
                if let relay = Away.reach(camera, gates, s, heard: &heard, on: { self.on }) {
                    settle(true); missed = false; onState(.connecting)
                    if talk(s, relay, nil) { onState(.refused); return }
                    pause(1); continue
                }
            }
            missed = true
            if on { onState(wifi == nil && fixed == nil && !heard && !gates.isEmpty ? .noNetwork : .notFound) }
            pause(3)
        }
    }
    private func settle(_ far: Bool) { lock.withLock { away = far }; onAway(far) }
    private func pause(_ s: Double) { let end = Date() + s; while on, Date() < end { Thread.sleep(forTimeInterval: 0.1) } }

    private func find(_ s: Socket, first: String?, rounds: Int) -> (Peer, Wire.Greeting)? {
        let ask = Wire.message(Wire.search)
        for round in 0..<rounds where on {
            if let f = fixed { s.send(ask, Peer(f.0, f.1)) } else {
                if let a = first { s.send(ask, Peer(a, 32108)) }
                if round % 2 == 1 || first == nil {
                    for (i, a) in Network.neighbours().enumerated() { s.send(ask, Peer(a, 32108)); if i % 32 == 31 { Thread.sleep(forTimeInterval: 0.004) } }
                }
            }
            let end = Date() + 1
            while on, Date() < end {
                if let (d, p) = s.receive(), let g = Wire.Greeting(d), g.id == camera.id, g.matches(key: camera.key) { return (p, g) }
            }
        }
        return nil
    }

    /// Returns true if the camera refused the password. Without a greeting, the camera is already waiting at a relay.
    private func talk(_ s: Socket, _ start: Peer, _ g: Wire.Greeting?) -> Bool {
        var peer = start, open = false, sentHello = Date.distantPast, live = false
        var waiting: [UInt32: (Data, Date, Int)] = [:], out: [UInt8: UInt16] = [:], number: UInt16 = 0, spoken: UInt32 = 0
        var channels: [UInt8: Channel] = [:], order = Sequencer()
        var use: UInt8 = 1, echoes = false, playing = false, moment: UInt32 = 0, asleep = false
        let began = Date(); var lastVideo = Date(), looked = Date(), lastWord = Date()
        /// After a change of sharpness: the old mark, which stays welcome until the new picture starts.
        var before: UInt8?, early: [Frame] = []
        func post(_ ch: UInt8, _ body: Data) {
            let i = out[ch, default: 0]; out[ch] = i &+ 1
            let m = Wire.message(Wire.data, Data([0xD1, ch]) + Data(be16: i) + body)
            waiting[UInt32(ch) << 16 | UInt32(i)] = (m, Date(), 0); s.send(m, peer)
        }
        func command(_ c: UInt16, _ p: Data) { number &+= 1; post(0, Wire.command(c, number: number, payload: p, camera: camera)) }
        func quality() -> UInt8 { lock.withLock { away ? sharpAway : sharp } ? 1 : 2 }
        /// Every switch of picture gets a new mark, so leftovers of the old one can be told apart.
        func mark() { use = use == 255 ? 2 : use + 1; lastVideo = Date() }
        func fresh() { mark(); before = nil; early = []; order = Sequencer(); moment = 0 }
        func begin() {
            open = true; lastVideo = Date()
            command(0x1311, Data(be32: UInt32(quality())) + Data(be32: 1)); command(0x2345, Data([1, quality(), 1, 0])); command(0x300, Data(count: 8))
            for o in [Order.ask, .lamp, .version, .keeping] { command(o.code, o.payload) }
        }
        let network = Network.wifi()
        lock.withLock { jobs.removeAll() }
        if g == nil { begin() }
        defer {
            if open {
                command(0x4013, Data()); command(767, Data(count: 8)); Thread.sleep(forTimeInterval: 0.05)
                s.send(Wire.message(Wire.close), peer)
            }
        }
        while on {
            let now = Date()
            if let g, !open {
                if now.timeIntervalSince(began) > 8 { return false }
                if now.timeIntervalSince(sentHello) > 0.4 {
                    sentHello = now
                    if g.isSigned {
                        s.send(Wire.signed(Wire.punch, did: g.did, when: g.when, key: camera.key), peer)
                        s.send(Wire.signed(Wire.ready, did: g.did, when: g.when, key: camera.key), peer)
                    } else { s.send(Wire.message(Wire.punch, g.did), peer); s.send(Wire.message(Wire.ready, g.did), peer) }
                }
            } else {
                if asleep { lastVideo = now }
                // Coming home, leaving home, or changing Wi-Fi: look for the shortest way again.
                if now.timeIntervalSince(looked) > 3 { looked = now; if Network.wifi() != network { return false } }
                if playing, now.timeIntervalSince(lastVideo) > 6 { lastVideo = now; onMoment(nil) }
                if now.timeIntervalSince(lastVideo) > 9 { return false }
                for j in lock.withLock({ () -> [Job] in defer { jobs.removeAll() }; return jobs }) {
                    switch j {
                    case .order(let o): command(o.code, o.payload)
                    case .voice(let a): spoken &+= 1; post(1, Wire.voice(a, number: spoken))
                    case .play(let d): fresh(); playing = true; command(0x2346, Data([use, quality(), 1, 0]) + Clip.stamp(d))
                    case .live: fresh(); playing = false; command(0x2345, Data([use, quality(), 1, 0]))
                    case .sharp:
                        if echoes { before = use; early = []; mark() } else { fresh() }
                        command(0x1311, Data(be32: UInt32(quality())) + Data(be32: UInt32(use)))
                    }
                }
                for (i, w) in waiting where now.timeIntervalSince(w.1) > 0.4 {
                    if w.2 > 15 { if now.timeIntervalSince(lastWord) > 5 { return false }; waiting[i] = nil } else { waiting[i] = (w.0, now, w.2 + 1); s.send(w.0, peer) }
                }
            }
            guard let (d, p) = s.receive(), p.host == peer.host, d.count >= 4, d.first == 0xF1 else { continue }
            let b = d.cut(4, d.count); lastWord = Date()
            switch d[1] {
            case Wire.punch where !open: peer = p
            case Wire.ready, Wire.readyAck:
                if d[1] == Wire.ready { s.send(Wire.message(Wire.readyAck), p) }
                if !open { peer = p; begin() }
            case Wire.alive: s.send(Wire.message(Wire.aliveAck), peer)
            case Wire.close: open = false; return false
            case Wire.ack where b.count >= 4:
                for k in 0..<min(Int(b.u16(2)), (b.count - 4) / 2) { waiting[UInt32(b[1]) << 16 | UInt32(b.u16(4 + 2 * k))] = nil }
            case Wire.data where b.count >= 4:
                let ch = b[1], i = b.u16(2)
                s.send(Wire.message(Wire.ack, Data([0xD1, ch]) + Data(be16: 1) + Data(be16: i)), peer)
                for m in channels[ch, default: Channel()].take(i, b.cut(4, b.count)) {
                    switch ch {
                    case 0:
                        if m.count >= 12, m.u32(8) == 1 { return true }
                        guard m.count >= 40 else { break }
                        let code = m.u16(0), said = m.cut(40, m.count)
                        if Order.infoReplies.contains(code), let i = Info(said) {
                            onInfo(i)
                            if i.asleep { if !asleep { asleep = true; live = false; onState(.asleep) } }
                            else if asleep { asleep = false; playing = false; fresh(); onState(.connecting); command(0x2345, Data([use, quality(), 1, 0])) }
                        } else if code == 0x4001, said.count >= 4 { onSaved(said.u16(0) == 1 ? Int(said.u16(2)) : nil) }
                        else if code == 0x139B, said.count >= 4 { onLamp((1...2).contains(said.u32(0))) }
                        else if code == 0x137A, said.count >= 4 { onKeeping(said.u32(0) != 0) }
                        else if code == 0x1301 { onVersion(String(decoding: said.prefix { $0 > 32 && $0 < 127 }.prefix(40), as: UTF8.self)) }
                        else if code == 0x2348 { onClips(Clip.list(said)) }
                    case 1: if let a = Media.audio(m) { onAudio(a) }
                    case 2, 3, 4, 5:
                        guard playing == (ch > 3), m.count > 28 else { break }
                        if m[5] == use, use > 1 { echoes = true } else if echoes, m[5] != before { break }
                        lastVideo = Date()
                        if playing, m.u32(12) > moment { moment = m.u32(12); onMoment(Date(timeIntervalSince1970: Double(moment))) }
                        guard let f = Media.video(m, isKey: ch % 2 == 0, password: camera.password) else { break }
                        var ready: [Frame] = []
                        if before != nil, m[5] == use {
                            if f.isKey {
                                order = Sequencer(); ready = order.take(f)
                                for e in early { ready += order.take(e) }
                                before = nil; early = []
                            } else { early = Array(early.suffix(11)); early.append(f); ready = order.take(f) }
                        } else { ready = order.take(f) }
                        for x in ready { if !live, !asleep { live = true; onState(.live) }; onVideo(x) }
                    default: break
                    }
                }
                if channels[ch]?.broken == true { return false }
            default: break
            }
        }
        return false
    }
}

struct Peer {
    var a = sockaddr_in()
    init(_ host: String, _ port: UInt16) {
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian
        inet_pton(AF_INET, host, &a.sin_addr)
    }
    init(_ s: sockaddr_in) { a = s }
    init(_ four: Data, _ port: UInt16) { self.init(four.map(String.init).joined(separator: "."), port) }
    var port: UInt16 { UInt16(bigEndian: a.sin_port) }
    var bytes: Data { withUnsafeBytes(of: a.sin_addr.s_addr) { Data($0) } }
    var host: UInt32 { a.sin_addr.s_addr }
    var text: String { String(cString: inet_ntoa(a.sin_addr)) }
}

final class Socket {
    private let fd: Int32
    private var buffer = [UInt8](repeating: 0, count: 65536)
    init?(home: Bool) {
        fd = socket(AF_INET, SOCK_DGRAM, 0); guard fd >= 0 else { return nil }
        var size: Int32 = 1 << 20; setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, 4)
        var t = timeval(tv_sec: 0, tv_usec: 30_000); setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
        #if os(iOS) && !targetEnvironment(simulator)
        // At home, stay on Wi-Fi even when a VPN is on.
        var i = home ? if_nametoindex("en0") : 0; if i > 0 { setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &i, 4) }
        #endif
    }
    func send(_ d: Data, _ p: Peer) {
        var a = p.a
        d.withUnsafeBytes { b in withUnsafePointer(to: &a) { q in q.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            _ = sendto(fd, b.baseAddress, d.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } }
    }
    func receive() -> (Data, Peer)? {
        var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
        let r = withUnsafeMutablePointer(to: &a) { q in q.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buffer, buffer.count, 0, $0, &n) } }
        return r > 0 ? (Data(buffer[0..<r]), Peer(a)) : nil
    }
    func shut() { close(fd) }
}

enum Network {
    static func wifi() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var p = list
        while let i = p {
            if String(cString: i.pointee.ifa_name) == "en0", let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) {
                return a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { String(cString: inet_ntoa($0.pointee.sin_addr)) }
            }
            p = i.pointee.ifa_next
        }
        return nil
    }
    static func neighbours() -> [String] {
        guard let me = wifi(), let dot = me.lastIndex(of: ".") else { return [] }
        return (1...254).map { "\(me[..<dot]).\($0)" }.filter { $0 != me }
    }
}
