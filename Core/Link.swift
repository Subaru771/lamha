import Foundation

enum LinkState: Equatable { case searching, connecting, live, notFound, refused, noNetwork }
enum Turn: UInt32 { case up = 1, down, left, right }

/// Talks to the camera on its own thread, and keeps trying until stopped.
final class Link {
    var onState: (LinkState) -> Void = { _ in }
    var onAddress: (String) -> Void = { _ in }
    var onVideo: (Frame) -> Void = { _ in }
    var onAudio: (Data) -> Void = { _ in }

    private let camera: Camera, fixed: (String, UInt16)?
    private let lock = NSLock()
    private var running = false, orders: [(UInt16, Data)] = []

    init(camera: Camera, fixed: (String, UInt16)? = nil) { self.camera = camera; self.fixed = fixed }

    func start() { lock.withLock { running = true }; let t = Thread { [self] in run() }; t.qualityOfService = .userInteractive; t.start() }
    func stop() { lock.withLock { running = false } }
    func move(_ t: Turn) { order(0x4012, Data(be32: t.rawValue) + Data(be32: 0)) }
    func halt() { order(0x4013, Data()) }
    private func order(_ c: UInt16, _ p: Data) { lock.withLock { orders.append((c, p)) } }
    private var on: Bool { lock.withLock { running } }

    private func run() {
        var address = camera.lastAddress
        while on {
            onState(.searching)
            if let s = Socket() {
                if let (from, hello) = find(s, first: address) {
                    address = from.text; onAddress(from.text); onState(.connecting)
                    if talk(s, from, hello) { onState(.refused); s.shut(); return }
                    s.shut(); pause(1)
                } else {
                    s.shut(); if on { onState(Network.wifi() == nil && fixed == nil ? .noNetwork : .notFound) }; pause(3)
                }
            } else { onState(.noNetwork); pause(3) }
        }
    }
    private func pause(_ s: Double) { let end = Date() + s; while on, Date() < end { Thread.sleep(forTimeInterval: 0.1) } }

    private func find(_ s: Socket, first: String?) -> (Peer, Wire.Greeting)? {
        let ask = Wire.message(Wire.search)
        for round in 0..<8 where on {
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

    /// Returns true if the camera refused the password.
    private func talk(_ s: Socket, _ start: Peer, _ g: Wire.Greeting) -> Bool {
        var peer = start, open = false, sentHello = Date.distantPast, live = false
        var waiting: [UInt16: (Data, Date, Int)] = [:], out: UInt16 = 0, number: UInt16 = 0
        var channels: [UInt8: Channel] = [:], order = Sequencer()
        let began = Date(); var lastVideo = Date()
        func command(_ c: UInt16, _ p: Data) {
            number &+= 1
            let m = Wire.message(Wire.data, Data([0xD1, 0]) + Data(be16: out) + Wire.command(c, number: number, payload: p, camera: camera))
            waiting[out] = (m, Date(), 0); out &+= 1; s.send(m, peer)
        }
        lock.withLock { orders.removeAll() }
        defer {
            if open {
                command(0x4013, Data()); command(767, Data(count: 8)); Thread.sleep(forTimeInterval: 0.05)
                s.send(Wire.message(Wire.close), peer)
            }
        }
        while on {
            let now = Date()
            if !open {
                if now.timeIntervalSince(began) > 8 { return false }
                if now.timeIntervalSince(sentHello) > 0.4 {
                    sentHello = now
                    if g.isSigned {
                        s.send(Wire.signed(Wire.punch, did: g.did, when: g.when, key: camera.key), peer)
                        s.send(Wire.signed(Wire.ready, did: g.did, when: g.when, key: camera.key), peer)
                    } else { s.send(Wire.message(Wire.punch, g.did), peer); s.send(Wire.message(Wire.ready, g.did), peer) }
                }
            } else {
                if now.timeIntervalSince(lastVideo) > 9 { return false }
                for (c, p) in lock.withLock({ () -> [(UInt16, Data)] in defer { orders.removeAll() }; return orders }) { command(c, p) }
                for (i, w) in waiting where now.timeIntervalSince(w.1) > 0.4 {
                    if w.2 > 15 { waiting[i] = nil } else { waiting[i] = (w.0, now, w.2 + 1); s.send(w.0, peer) }
                }
            }
            guard let (d, p) = s.receive(), p.host == peer.host, d.count >= 4, d.first == 0xF1 else { continue }
            let b = d.cut(4, d.count)
            switch d[1] {
            case Wire.punch where !open: peer = p
            case Wire.ready, Wire.readyAck:
                if d[1] == Wire.ready { s.send(Wire.message(Wire.readyAck), p) }
                if !open {
                    peer = p; open = true; lastVideo = Date()
                    command(4881, Data(be32: 1) + Data(be32: 1)); command(9029, Data([1, 1, 1, 0])); command(768, Data(count: 8))
                }
            case Wire.alive: s.send(Wire.message(Wire.aliveAck), peer)
            case Wire.close: open = false; return false
            case Wire.ack where b.count >= 4:
                for k in 0..<min(Int(b.u16(2)), (b.count - 4) / 2) { waiting[b.u16(4 + 2 * k)] = nil }
            case Wire.data where b.count >= 4:
                let ch = b[1], i = b.u16(2)
                s.send(Wire.message(Wire.ack, Data([0xD1, ch]) + Data(be16: 1) + Data(be16: i)), peer)
                for m in channels[ch, default: Channel()].take(i, b.cut(4, b.count)) {
                    switch ch {
                    case 0: if m.count >= 12, m.u16(0) == 4882, m.u32(8) == 1 { return true }
                    case 1: if let a = Media.audio(m) { onAudio(a) }
                    case 2, 3:
                        lastVideo = Date()
                        guard let f = Media.video(m, isKey: ch == 2, password: camera.password) else { break }
                        for x in order.take(f) { if !live { live = true; onState(.live) }; onVideo(x) }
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
    var host: UInt32 { a.sin_addr.s_addr }
    var text: String { String(cString: inet_ntoa(a.sin_addr)) }
}

final class Socket {
    private let fd: Int32
    private var buffer = [UInt8](repeating: 0, count: 65536)
    init?() {
        fd = socket(AF_INET, SOCK_DGRAM, 0); guard fd >= 0 else { return nil }
        var size: Int32 = 1 << 20; setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, 4)
        var t = timeval(tv_sec: 0, tv_usec: 30_000); setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
        #if os(iOS) && !targetEnvironment(simulator)
        // Stay on Wi-Fi even when a VPN is on.
        var i = if_nametoindex("en0"); if i > 0 { setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &i, 4) }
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
