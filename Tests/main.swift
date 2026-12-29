import AVFoundation
import Foundation

var failed = 0, passed = 0
func check(_ n: String, _ ok: Bool) { print((ok ? "pass  " : "FAIL  ") + n); if ok { passed += 1 } else { failed += 1 } }
func hex(_ s: String) -> Data { var d = Data(), t = Substring(s); while !t.isEmpty { d.append(UInt8(t.prefix(2), radix: 16)!); t = t.dropFirst(2) }; return d }

check("AES matches the published example", Seal.open(hex("69c4e0d86a7b0430d8cdb78070b4c55a"), key: Data(0..<16)) == hex("00112233445566778899aabbccddeeff"))
check("HMAC-SHA1 matches the published example", Seal.sha1("Jefe", Data("what do ya want for nothing?".utf8)) == hex("effcdf6ae5eb2fa2d27416d5f184df9c259a7c79"))
check("bad key text is refused", Seal.cameraPassword(uid: "TNPTEST-123456-ABCDE", hex: "zz") == nil)

func part(_ n: Int, _ v: UInt8) -> Data { Data([1, 1, 0, 0]) + Data(be32: UInt32(n)) + Data(repeating: v, count: n) }
var ch = Channel(); let whole = part(10, 1) + part(5, 2)
check("early packet waits", ch.take(1, whole.cut(12, whole.count)).isEmpty)
check("late packet completes both", ch.take(0, whole.cut(0, 12)).map(\.count) == [10, 5])
check("repeated packet is ignored", ch.take(0, whole).isEmpty)
var big = Channel(), count = 0
for i in 0..<70000 { count += big.take(UInt16(truncatingIfNeeded: i), part(1, 1)).count }
check("packet numbers wrap past 65535", count == 70000)

func f(_ n: Int, _ k: Bool = false) -> Frame { Frame(number: UInt16(truncatingIfNeeded: n), isKey: k, bytes: Data()) }
var sq = Sequencer(); var seen: [UInt16] = []
for x in [f(3), f(65535), f(0), f(65534, true), f(2), f(1)] { seen += sq.take(x).map(\.number) }
check("frames start at a full picture and stay in order", seen == [65534, 65535, 0, 1, 2, 3])
var gap = Sequencer(); seen = []; for x in [f(1, true)] + (3...20).map({ f($0) }) { seen += gap.take(x).map(\.number) }
check("a missing frame does not stop the picture", seen.last == 20)
check("picture parts are split", Media.units(hex("0000000109f0000001658800000001419a")).map { $0[0] } == [9, 0x65, 0x41])

func reply(_ u: URL) -> Data {
    let s = u.absoluteString, asia = s.contains("gw-sg")
    if s.contains("login") { return Data(#"{"code":"20000","data":{"token":"t","token_secret":"s","userid":7}}"#.utf8) }
    if s.contains("list") { return Data((asia ? #"{"code":"20200"}"# : #"{"code":"20000","data":[{"uid":"TNPTEST-123456-ABCDE","name":"Hall","password":"\#(locked)","ipcParam":"{\"p2p_encrypt\":\"true\",\"ip\":\"10.0.0.9\"}"}]}"#).utf8) }
    return Data(#"{"data":{"DID":"TNPTEST-123456-ABCDE","License":"TESTKEY:xx"}}"#.utf8)
}
let locked = ProcessInfo.processInfo.environment["LOCKED"] ?? ""
let wait = DispatchSemaphore(value: 0)
Task {
    let c = try? await Cloud.cameras(email: "a@b.c", password: "x", fetch: { reply($0) })
    check("sign-in moves on to the region that has the camera", c == [Camera(id: "TNPTEST-123456-ABCDE", name: "Hall", password: "demopassword123", key: "TESTKEY", encrypted: true, lastAddress: "10.0.0.9")])
    var why: Cloud.Problem?
    do { _ = try await Cloud.cameras(email: "a", password: "x", fetch: { _ in Data(#"{"code":"20261"}"#.utf8) }) } catch { why = error as? Cloud.Problem }
    check("wrong password is reported", why == .wrong("20261"))
    check("sign-in text is safe to send", Cloud.encode([("a", "x+y/z=&")]) == "a=x%2By%2Fz%3D%26")
    wait.signal()
}
wait.wait()

// A whole visit to the pretend camera.
let good = Camera(id: "TNPTEST-123456-ABCDE", name: "Test", password: "demopassword123", key: "TESTKEY", encrypted: true)
let link = Link(camera: good, fixed: ("127.0.0.1", 32108)), dec = Decoder(), sound = Sound()
var pictures = 0, width = 0, tones = 0, loud: Float = 0, states: [LinkState] = [], rec: Recorder?, lk = NSLock()
dec.onPicture = { p in pictures += 1; width = CVPixelBufferGetWidth(p) }
link.onState = { s in lk.withLock { states.append(s) } }
link.onVideo = { x in let s = dec.take(x); if rec == nil, let f = dec.format { rec = try? Recorder(format: f) }; if let s { rec?.add(s, isKey: x.isKey) } }
link.onAudio = { a in rec?.add(sound: a); if let b = sound?.decode(a) { tones += 1; for i in 0..<Int(b.frameLength) { loud = max(loud, abs(b.floatChannelData![0][i])) } } }
link.start(); Thread.sleep(forTimeInterval: 3); link.move(.left); Thread.sleep(forTimeInterval: 0.6); link.halt(); Thread.sleep(forTimeInterval: 5.4)
link.stop(); Thread.sleep(forTimeInterval: 0.6)
check("connected and live", states == [.searching, .connecting, .live])
check("pictures decoded at full width (\(pictures))", pictures > 100 && width == 1280)
check("sound decoded (\(tones) pieces, level \(loud))", tones > 90 && loud > 0.008 && loud < 0.03)
Task {
    let u = await rec?.finish(); var v = 0.0, a = 0.0, playable = false
    if let u {
        let m = AVURLAsset(url: u); playable = (try? await m.load(.isPlayable)) ?? false
        if let t = try? await m.loadTracks(withMediaType: .video).first { v = (try? await t.load(.timeRange).duration.seconds) ?? 0 }
        if let t = try? await m.loadTracks(withMediaType: .audio).first { a = (try? await t.load(.timeRange).duration.seconds) ?? 0 }
        try? FileManager.default.removeItem(at: u)
    }
    check("recording plays, with picture (\(v) s) and sound (\(a) s)", playable && v > 6 && a > 6 && abs(v - a) < 1)
    wait.signal()
}
wait.wait()
let log = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))) as? [Any] ?? []
let orders = log.compactMap { $0 as? [Any] }
check("camera accepted every order", orders.count >= 6 && orders.allSatisfy { $0[1] as? Bool == true })
check("turn left, then stop", orders.contains { $0[0] as? Int == 0x4012 && $0[2] as? String == "0000000300000000" } && orders.contains { $0[0] as? Int == 0x4013 })
check("said goodbye", log.last as? String == "closed")

var refused = false; var bad = good; bad.password = "wrongpassword12"
let second = Link(camera: bad, fixed: ("127.0.0.1", 32108)); second.onState = { if $0 == .refused { refused = true } }
second.start(); Thread.sleep(forTimeInterval: 3); second.stop()
check("wrong camera password is noticed", refused)
print("\(passed) passed, \(failed) failed"); exit(failed == 0 ? 0 : 1)
