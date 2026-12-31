import CommonCrypto
import CryptoKit
import Foundation

struct Camera: Codable, Equatable, Identifiable {
    var id: String          // the camera's connection ID, such as TNPXXXX-123456-ABCDE
    var name: String
    var password: String
    var key: String
    var encrypted: Bool
    var lastAddress: String?
    /// Where YI's connection servers are, as YI writes it. Needed only away from home.
    var servers: String?
}

extension Data {
    init(be16 v: UInt16) { self.init([UInt8(v >> 8), UInt8(v & 255)]) }
    init(be32 v: UInt32) { self.init([UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)]) }
    func u16(_ o: Int) -> UInt16 { UInt16(self[startIndex + o]) << 8 | UInt16(self[startIndex + o + 1]) }
    func u32(_ o: Int) -> UInt32 { UInt32(u16(o)) << 16 | UInt32(u16(o + 2)) }
    func cut(_ a: Int, _ b: Int) -> Data { Data(self[(startIndex + a)..<(startIndex + b)]) }
}

enum Seal {
    static func sha1(_ key: String, _ data: Data) -> Data {
        Data(HMAC<Insecure.SHA1>.authenticationCode(for: data, using: SymmetricKey(data: Data(key.utf8))))
    }
    static func sha256(_ key: String, _ data: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: Data(key.utf8))))
    }
    /// AES-128, block by block, decrypt only.
    static func open(_ data: Data, key: Data) -> Data? {
        guard key.count == 16, data.count % 16 == 0, !data.isEmpty else { return nil }
        var out = [UInt8](repeating: 0, count: data.count), n = 0
        let r = CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                        [UInt8](key), 16, nil, [UInt8](data), data.count, &out, out.count, &n)
        return r == kCCSuccess ? Data(out.prefix(n)) : nil
    }
    /// The account lists each camera's password locked with the start of its ID.
    static func cameraPassword(uid: String, hex: String) -> String? {
        var d = Data(); var i = hex.startIndex
        while i < hex.endIndex, let j = hex.index(i, offsetBy: 2, limitedBy: hex.endIndex) {
            guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
            d.append(b); i = j
        }
        guard let p = open(d, key: Data(uid.utf8.prefix(16))), let pad = p.last, (1...16).contains(pad) else { return nil }
        return String(data: p.dropLast(Int(pad)), encoding: .utf8)
    }
}

enum Wire {
    static let search: UInt8 = 0x30, punch: UInt8 = 0x41, ready: UInt8 = 0x42, readyAck: UInt8 = 0x43
    static let data: UInt8 = 0xD0, ack: UInt8 = 0xD1, alive: UInt8 = 0xE0, aliveAck: UInt8 = 0xE1, close: UInt8 = 0xF0

    static func message(_ type: UInt8, _ body: Data = Data()) -> Data { Data([0xF1, type]) + Data(be16: UInt16(body.count)) + body }

    static func signed(_ type: UInt8, did: Data, when: UInt32, key: String) -> Data {
        var b = did
        if type == punch { b += Data([1, 0, 0, 0]) }
        b += Data(be32: when)
        return message(type, b + Seal.sha1(key, b).prefix(16))
    }

    struct Greeting: Equatable {
        let did: Data, when: UInt32, isSigned: Bool, raw: Data
        init?(_ d: Data) {
            guard d.count >= 24, d.first == 0xF1, d.cut(1, 2).first == Wire.punch else { return nil }
            did = d.cut(4, 24); isSigned = d.count >= 48; raw = d
            when = isSigned ? d.u32(28) : UInt32(Date().timeIntervalSince1970)
        }
        var id: String {
            func t(_ d: Data) -> String { String(decoding: d.prefix { $0 != 0 }, as: UTF8.self) }
            return t(did.cut(0, 8)) + "-" + String(format: "%06d", did.u32(8)) + "-" + t(did.cut(12, 20))
        }
        func matches(key: String) -> Bool { !isSigned || Seal.sha1(key, raw.cut(4, 32)).prefix(15) == raw.cut(32, 47) }
    }

    static func proof(_ c: Camera, nonce: String) -> Data {
        let t = c.encrypted
            ? nonce + "," + Seal.sha1(c.password, Data("user=xiaoyiuser&nonce=\(nonce)".utf8)).base64EncodedString().prefix(15)
            : "admin," + c.password
        var d = Data(t.utf8.prefix(32)); d.append(Data(count: 32 - d.count)); return d
    }
    static func nonce() -> String { String((0..<15).map { _ in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".randomElement()! }) }

    static func command(_ code: UInt16, number: UInt16, payload: Data, camera: Camera) -> Data {
        Data([1, 3]) + Data(be16: 0) + Data(be32: UInt32(40 + payload.count)) + Data(be16: code) + Data(be16: number)
            + Data(be16: 0) + Data(be16: UInt16(payload.count)) + proof(camera, nonce: nonce()) + payload
    }
    /// The camera ignores sound whose time is zero.
    static func voice(_ aac: Data, number: UInt32) -> Data {
        var d = Data([1, 2, 0, 0]); d += Data(be32: UInt32(24 + aac.count))
        d += Data([0, 138, 2, 0, 0, 0]); d += Data(be16: UInt16(truncatingIfNeeded: number)); d += Data(count: 4)
        d += Data(be32: (number &* 64) | 1); d += Data(count: 8)
        return d + aac
    }
}

/// Puts one channel's packets back in order and cuts them into whole messages.
struct Channel {
    private var next: UInt16 = 0, held: [UInt16: Data] = [:], buffer = Data()
    private(set) var broken = false
    mutating func take(_ index: UInt16, _ body: Data) -> [Data] {
        guard index &- next < 32768, !broken else { return [] }
        held[index] = body
        while let d = held.removeValue(forKey: next) { buffer.append(d); next &+= 1 }
        var out: [Data] = []
        while buffer.count >= 8 {
            let n = Int(buffer.u32(4))
            if n > 4_000_000 { broken = true; break }
            guard buffer.count >= 8 + n else { break }
            out.append(buffer.cut(8, 8 + n)); buffer = Data(buffer.dropFirst(8 + n))
        }
        return out
    }
}

struct Frame { let number: UInt16, isKey: Bool, bytes: Data }

enum Media {
    static func video(_ m: Data, isKey: Bool, password: String) -> Frame? {
        guard m.count > 28 else { return nil }
        var b = m
        if m.cut(2, 3).first! & 1 == 1 {
            for o in [28, 44] where m.count >= o + 16 {
                if let p = Seal.open(m.cut(o, o + 16), key: Data((password + "0").utf8)) { b.replaceSubrange((b.startIndex + o)..<(b.startIndex + o + 16), with: p) }
            }
        }
        return Frame(number: m.u16(6), isKey: isKey, bytes: b.cut(24, b.count))
    }
    /// One AAC frame without its ADTS wrapper.
    static func audio(_ m: Data) -> Data? {
        guard m.count > 31 else { return nil }
        let a = m.cut(24, m.count)
        guard a[0] == 0xFF, a[1] & 0xF0 == 0xF0 else { return nil }
        let head = a[1] & 1 == 1 ? 7 : 9, n = Int(a[3] & 3) << 11 | Int(a[4]) << 3 | Int(a[5]) >> 5
        guard n > head, n <= a.count else { return nil }
        return a.cut(head, n)
    }
    static func units(_ d: Data) -> [Data] {
        let a = [UInt8](d); var starts: [(Int, Int)] = [], i = 0
        while i + 3 <= a.count {
            if a[i] == 0, a[i + 1] == 0, a[i + 2] == 1 { starts.append((i > 0 && a[i - 1] == 0 ? i - 1 : i, i + 3)); i += 3 } else { i += 1 }
        }
        return starts.enumerated().compactMap { k, s in
            let end = k + 1 < starts.count ? starts[k + 1].0 : a.count
            return end > s.1 ? Data(a[s.1..<end]) : nil
        }
    }
}

/// Full pictures and changes arrive on two channels; this joins them in the right order.
struct Sequencer {
    private var next: UInt16?, held: [UInt16: Frame] = [:], misses = 0
    mutating func take(_ f: Frame) -> [Frame] {
        if next == nil {
            held[f.number] = f
            guard f.isKey else { if held.count > 40 { held.removeAll() }; return [] }
            next = f.number; held = held.filter { $0.key &- f.number < 32768 }
        } else if f.number &- next! < 32768 { held[f.number] = f }
        else if f.isKey, next! &- f.number > 300 || misses > 15 { next = f.number; held = [f.number: f] }
        else { misses += 1; return [] }
        misses = 0
        if held.count > 12 { next = held.keys.min { $0 &- next! < $1 &- next! } }
        var out: [Frame] = []
        while let n = next, let g = held.removeValue(forKey: n) { out.append(g); next = n &+ 1 }
        return out
    }
}
