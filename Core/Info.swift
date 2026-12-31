import Foundation

/// Everything the camera reports about itself, kept as the bytes it sent.
struct Info: Equatable {
    enum Card: Equatable { case good, slow, needsFormat, broken, tooSmall, missing, formatting }
    enum Night: UInt8, CaseIterable { case auto = 1, day, night }

    private(set) var raw: [UInt8]
    init?(_ d: Data) { guard d.count >= 93 else { return nil }; raw = [UInt8](d) }

    private func int(_ o: Int) -> Int { Int(raw[o]) << 24 | Int(raw[o + 1]) << 16 | Int(raw[o + 2]) << 8 | Int(raw[o + 3]) }
    private mutating func put(_ o: Int, _ v: Int) { raw.replaceSubrange(o..<(o + 4), with: [UInt8](Data(be32: UInt32(clamping: v)))) }

    var card: Card {
        switch raw[2] { case 0: return .good; case 1: return .slow; case 2: return .needsFormat; case 3: return .broken; case 4: return .tooSmall; case 6: return .formatting; default: return .missing }
    }
    // Megabytes. Some cameras count in kilobytes, which would make a 32 GB card look like 30 terabytes.
    private var cardUnit: Int { int(40) > 4_000_000 ? 1024 : 1 }
    var cardSize: Int { int(40) / cardUnit }
    var cardFree: Int { int(44) / cardUnit }
    var night: Night { get { Night(rawValue: raw[10]) ?? .auto } set { raw[10] = newValue.rawValue } }
    /// 0 is the most sensitive, 2 the least.
    var sensitivity: Int { get { min(Int(raw[11]), 2) } set { raw[11] = UInt8(clamping: newValue) } }
    // For these, zero means the camera doesn't have the feature at all.
    var hasCrying: Bool { raw[15] != 0 }
    var crying: Bool { get { raw[15] == 2 } set { raw[15] = newValue ? 2 : 1 } }
    var hasLoud: Bool { raw[88] != 0 }
    var loud: Bool { get { raw[88] == 2 } set { raw[88] = newValue ? 2 : 1 } }
    var loudLevel: Int { get { Int(raw[89]) } set { raw[89] = UInt8(clamping: newValue) } }
    var peopleOnly: Bool { get { raw[90] == 1 } set { raw[90] = newValue ? 1 : 0 } }
    var microphone: Int { get { min(Int(raw[16]), 100) } set { raw[16] = UInt8(clamping: newValue) } }
    /// What the picture is at night: infrared black and white, colour with the lamp on, or colour only when something moves.
    enum Dark: UInt8 { case plain = 0, colour, clever }
    var dark: Dark { get { Dark(rawValue: raw[91]) ?? .plain } set { raw[91] = newValue.rawValue } }
    var siren: Bool { get { raw[92] == 1 } set { raw[92] = newValue ? 1 : 0 } }
    var asleep: Bool { get { raw[48] == 1 } set { raw[48] = newValue ? 1 : 0 } }
    var statusLight: Bool { get { raw[49] == 0 } set { raw[49] = newValue ? 0 : 1 } }
    var recordsAlways: Bool { get { raw[52] == 1 } set { raw[52] = newValue ? 1 : 0 } }
    var flipped: Bool { get { raw[54] == 1 } set { raw[54] = newValue ? 1 : 0 } }
    var places: [Int] { raw[60..<68].filter { $0 != 0 }.map { Int($0) } }
    var following: Bool { get { raw[68] != 0 } set { raw[68] = newValue ? 1 : 0 } }
    var patrolling: Bool { get { raw[69] != 0 } set { raw[69] = newValue ? 1 : 0 } }
    /// A full circle, or only the saved places.
    var patrolsAround: Bool { get { raw[70] == 1 } set { raw[70] = newValue ? 1 : 0 } }
    var patrolStay: Int { get { int(patrolsAround ? 76 : 72) } set { put(patrolsAround ? 76 : 72, newValue) } }
}

/// One thing to ask of the camera.
struct Order: Equatable {
    let code: UInt16, payload: Data
    init(_ code: UInt16, _ payload: Data = Data()) { self.code = code; self.payload = payload }
    init(_ code: UInt16, _ v: Int) { self.init(code, Data(be32: UInt32(clamping: v))) }

    static let ask = Order(0x330, Data(count: 8))
    static let clips = Order(0x2347, Data(count: 24))
    static let format = Order(0x1315, Data(count: 8))
    static let restart = Order(0x1404, Data(count: 4))
    static let centre = Order(0x4014)
    static let savePlace = Order(0x4000, Data(count: 4))
    static let talk = Order(0x350, 2)
    static let hush = Order(0x351, Data(count: 8))
    static func goPlace(_ id: Int) -> Order { Order(0x4006, id) }
    static func dropPlace(_ id: Int) -> Order { Order(0x4002, id) }
    static func night(_ m: Info.Night) -> Order { Order(0x1321, Data(be32: UInt32(m.rawValue)) + Data(count: 28)) }
    static func sensitivity(_ v: Int) -> Order { Order(0x1335, v) }
    static func crying(_ on: Bool) -> Order { Order(0x133F, on ? 2 : 1) }
    static func loud(_ on: Bool) -> Order { Order(0x136B, on ? 2 : 1) }
    static func loudLevel(_ v: Int) -> Order { Order(0x135D, v) }
    static func peopleOnly(_ on: Bool) -> Order { Order(0x132D, on ? 1 : 0) }
    static func microphone(_ v: Int) -> Order { Order(0x133B, v) }
    static func asleep(_ on: Bool) -> Order { Order(0x1304, on ? 1 : 0) }
    static func statusLight(_ on: Bool) -> Order { Order(0x1305, on ? 0 : 1) }
    static func dark(_ d: Info.Dark) -> Order { Order(0x1380, Int(d.rawValue)) }
    static func siren(_ on: Bool) -> Order { Order(0x1382, on ? 1 : 0) }
    /// Whether anything goes on the card at all. The camera also takes hours here, but this model ignores them.
    static func keeps(_ on: Bool) -> Order { Order(0x1375, Data(be32: on ? 1 : 0) + Data(count: 36)) }
    static let keeping = Order(0x1379, Data(count: 8))
    static let lamp = Order(0x139A, Data(count: 8)), version = Order(0x1300, Data(count: 8))
    static func recordsAlways(_ on: Bool) -> Order { Order(0x130A, on ? 1 : 0) }
    static func flipped(_ on: Bool) -> Order { Order(0x131F, on ? 1 : 0) }
    static func following(_ on: Bool) -> Order { Order(0x400B, on ? 1 : 0) }
    static func patrolling(_ on: Bool) -> Order { Order(0x4010, on ? 1 : 0) }
    static func patrol(around: Bool, stay: Int) -> Order { Order(0x4007, Data(be32: around ? 1 : 0) + Data(be32: UInt32(clamping: stay))) }

    /// Replies that carry a fresh `Info`.
    static let infoReplies: Set<UInt16> = [0x331, 0x130B, 0x130C, 0x130D, 0x1316, 0x1320, 0x1322, 0x132E, 0x1336, 0x133C, 0x1340, 0x135E, 0x136C, 0x1381, 0x1383, 0x1376]
}

/// A stretch of video on the camera's memory card.
struct Clip: Equatable, Identifiable {
    var start: Date, end: Date
    var id: Date { start }

    /// The camera writes times as year, month, day, weekday, hour, minute, second, in UTC.
    static func stamp(_ d: Date) -> Data {
        let c = calendar.dateComponents([.year, .month, .day, .weekday, .hour, .minute, .second], from: d)
        return Data(be16: UInt16(c.year!)) + Data([UInt8(c.month!), UInt8(c.day!), UInt8(c.weekday! - 1), UInt8(c.hour!), UInt8(c.minute!), UInt8(c.second!)])
    }
    static func date(_ d: Data) -> Date? {
        guard d.count >= 8, (2000...2100).contains(d.u16(0)) else { return nil }
        let b = [UInt8](d)
        return calendar.date(from: DateComponents(year: Int(d.u16(0)), month: Int(b[2]), day: Int(b[3]), hour: Int(b[5]), minute: Int(b[6]), second: Int(b[7])))
    }
    /// Reads the camera's list and joins pieces that follow each other.
    static func list(_ d: Data) -> [Clip] {
        guard d.count >= 12 else { return [] }
        var all: [Clip] = []
        for i in 0..<min(Int(d.u16(0)), (d.count - 12) / 12) {
            let e = d.cut(12 + i * 12, 24 + i * 12)
            if let s = date(e), e.u32(8) > 0, e.u32(8) < 86400 { all.append(Clip(start: s, end: s + Double(e.u32(8)))) }
        }
        return all.sorted { $0.start < $1.start }.reduce(into: []) { out, c in
            if let l = out.last, c.start.timeIntervalSince(l.end) < 5 { out[out.count - 1].end = max(l.end, c.end) } else { out.append(c) }
        }
    }
    private static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
}
