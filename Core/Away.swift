import Foundation

/// The way to the camera when this iPhone isn't at home. YI's connection servers name a relay, the camera joins it,
/// and from then on the relay carries the same messages that would otherwise cross the home Wi-Fi.
enum Away {
    private static let table: [UInt8] = [
        0xC1, 0x6B, 0x8B, 0x95, 0x97, 0x6D, 0xA3, 0x47, 0xE3, 0x71, 0xE9, 0x67, 0x7F, 0x11, 0x53, 0x4F, 0x61, 0x65,
        0xAD, 0xB3, 0x89, 0x2B, 0x2F, 0x35, 0xE5, 0xA7, 0x0D, 0xEF, 0xF1, 0x05, 0x07, 0x83, 0xFB, 0x9D, 0x3B, 0xC5,
        0xC7, 0x13, 0x17, 0x1D, 0x1F, 0x25, 0x29, 0xD3, 0xDF, 0x49, 0x59, 0x43, 0x3D, 0xB5, 0xBF, 0x02, 0x03, 0x0B]

    /// YI hands out its server addresses scrambled.
    static func servers(_ s: String) -> [String] {
        let c = [UInt8](s.utf8); var out: [UInt8] = [], mask: UInt8 = 0x39
        for i in 0..<(c.count / 2) {
            let b = (c[2 * i] &* 16 &+ c[2 * i + 1] &+ 0xAF) ^ mask ^ table[i % table.count]
            out.append(b); mask ^= b
        }
        var seen = Set<String>(), a = in_addr()
        return String(decoding: out, as: UTF8.self).split(separator: ",").map(String.init).filter { inet_pton(AF_INET, $0, &a) == 1 && seen.insert($0).inserted }
    }
    static func did(_ id: String) -> Data? {
        let p = id.split(separator: "-"); guard p.count == 3, p[0].utf8.count <= 8, p[2].utf8.count <= 8, let n = UInt32(p[1]) else { return nil }
        func pad(_ s: Substring) -> Data { Data(s.utf8) + Data(count: 8 - s.utf8.count) }
        return pad(p[0]) + Data(be32: n) + pad(p[2])
    }
    /// An address the way these servers write it inside a message: port and address back to front.
    private static func wrap(_ p: Peer) -> Data { Data([0, 2]) + Data(Data(be16: p.port).reversed()) + Data(p.bytes.reversed()) + Data(count: 8) }
    private static func unwrap(_ d: Data) -> Peer { Peer(Data(d.cut(4, 8).reversed()), UInt16(d[d.startIndex + 3]) << 8 | UInt16(d[d.startIndex + 2])) }

    /// Finds a relay and meets the camera there. `heard` says whether the internet answered at all.
    static func reach(_ camera: Camera, _ servers: [String], _ s: Socket, heard: inout Bool, on: () -> Bool) -> Peer? {
        guard let me = did(camera.id) else { return nil }
        let gates = servers.map { Peer($0, 32100) }, began = Date()
        var relays: [Peer] = [], chosen: Peer?, door: Peer?, called: Peer?, magic: UInt32 = 0, last = Date.distantPast
        while on(), Date().timeIntervalSince(began) < 14 {
            if Date().timeIntervalSince(last) > 0.4 {
                last = Date()
                if relays.isEmpty { for g in gates { s.send(Wire.message(0x87, me), g) } }
                else if chosen == nil { for r in relays { s.send(Wire.message(0x70), r) } }
                else if let c = chosen, door == nil {
                    let n = String((String(Int(Date().timeIntervalSince1970 * 1000)) + ":" + Wire.nonce() + Wire.nonce()).prefix(32))
                    let proof = Seal.sha1(camera.key, Data("\(n):\(camera.id)".utf8)).map { String(format: "%02X", $0) }.joined().prefix(32)
                    s.send(Wire.message(0x74, me + Data(n.utf8) + Data(proof.utf8)), c)
                } else if let d = door {
                    if called == nil { for g in gates { s.send(Wire.message(0x80, me + wrap(d) + Data(be32: magic)), g) } }
                    for p in [d, called].compactMap({ $0 }) { s.send(Wire.message(0x83, Data(be32: magic) + me + Data(count: 4)), p) }
                }
            }
            guard let (d, p) = s.receive(), d.count >= 4, d.first == 0xF1 else { continue }
            let b = d.cut(4, d.count), gate = gates.contains { $0.host == p.host && $0.port == p.port }
            switch d[1] {
            case 0x87 where gate && relays.isEmpty && b.count >= 4:
                heard = true
                for i in 0..<Int(b.cut(0, 1).first ?? 0) where b.count >= 24 + 20 * i {
                    let e = b.cut(4 + 20 * i, 24 + 20 * i)
                    if e.cut(16, 17).first == 0 { relays.append(Peer(Data(e.cut(4, 8)), UInt16(e.u16(2)))) }
                }
            case 0x71 where chosen == nil: chosen = relays.first { $0.host == p.host && $0.port == p.port }
            case 0x75 where door == nil && chosen?.host == p.host && b.count >= 7:
                if b.cut(6, 7).first == 0 { magic = b.u32(0); door = Peer(p.bytes, UInt16(b.u16(4))) } else { relays = []; chosen = nil }
            case 0x81 where gate && b.count >= 1:
                // Anything but "fine" or "wait" means the camera itself isn't online.
                if let r = b.first, r != 0, r != 0xFE { return nil }
            case 0x82 where gate && door != nil && b.count >= 20: called = unwrap(b.cut(0, 16)); magic = b.u32(16)
            case 0x84 where b.count >= 40 && (door?.host == p.host || called?.host == p.host):
                if Seal.sha1(camera.key, b.cut(0, 24)).prefix(15) == b.cut(24, 39) { return p }
            default: break
            }
        }
        return nil
    }
}
