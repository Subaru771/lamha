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
    let r = try? await Cloud.signIn(email: "a@b.c", password: "x", fetch: { reply($0) }), c = r?.0
    check("sign-in moves on to the region that has the camera", c == [Camera(id: "TNPTEST-123456-ABCDE", name: "Hall", password: "demopassword123", key: "TESTKEY", encrypted: true, lastAddress: "10.0.0.9")])
    var why: Cloud.Problem?
    do { _ = try await Cloud.signIn(email: "a", password: "x", fetch: { _ in Data(#"{"code":"20261"}"#.utf8) }) } catch { why = error as? Cloud.Problem }
    check("wrong password is reported", why == .wrong("20261"))
    let pass = Cloud.Pass(gate: "https://gw-eu.xiaoyi.com", user: "7", token: "t", secret: "s")
    check("the sign-in is kept for later", r?.1 == pass)
    let again = try? await Cloud.cameras(pass, fetch: { reply($0) })
    check("a new camera password can be fetched later", again == c && c != nil)
    why = nil; do { _ = try await Cloud.cameras(pass, fetch: { _ in Data(#"{"code":"20202"}"#.utf8) }) } catch { why = error as? Cloud.Problem }
    check("an old sign-in is noticed", why == .expired)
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

// Settings, saved places, recordings and talking.
check("times are written the camera's way", Clip.stamp(Date(timeIntervalSince1970: 1_700_000_000)) == hex("07e70b0e02160d14") && Clip.date(hex("07e70b0e02160d14")) == Date(timeIntervalSince1970: 1_700_000_000))
let two = hex("0002") + Data(count: 10) + Clip.stamp(Date(timeIntervalSince1970: 1_700_000_060)) + Data(be32: 60) + Clip.stamp(Date(timeIntervalSince1970: 1_700_000_000)) + Data(be32: 60)
check("recordings that touch become one", Clip.list(two) == [Clip(start: Date(timeIntervalSince1970: 1_700_000_000), end: Date(timeIntervalSince1970: 1_700_000_120))])
check("a cut-off list is safe", Clip.list(hex("0009") + Data(count: 15)).isEmpty && Info(Data(count: 40)) == nil)

let coder = VoiceCoder(), stereo = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
var pieces: [Data] = []
for n in 0..<100 {
    let b = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 2048)!; b.frameLength = 2048
    for i in 0..<2048 { let v = Float(sin(Double(n * 2048 + i) / 48000 * 440 * 2 * Double.pi)) * 0.3; b.floatChannelData![0][i] = v; b.floatChannelData![1][i] = v }
    pieces += coder?.take(b) ?? []
}
let ear = Sound(); var heard: Float = 0
for p in pieces { if let a = Media.audio(Data(count: 24) + p), let b = ear?.decode(a) { for i in 0..<Int(b.frameLength) { heard = max(heard, abs(b.floatChannelData![0][i])) } } }
check("voice becomes clean sound (\(pieces.count) pieces, level \(heard))", pieces.count > 58 && pieces.allSatisfy { $0.count < 960 } && heard > 0.2 && heard < 0.45)

var infos: [Info] = [], saved: [Int?] = [], clips: [Clip] = [], moments: [Date?] = [], visit: [LinkState] = [], shown = 0
var at = 0, far: [Int] = []; for n in 0..<24 { at += Patrol.way(n) == .right ? 1 : -1; far.append(at) }
check("patrol looks both ways and comes back", far.max() == 3 && far.min() == -3 && far[11] == 0 && far[23] == 0)
var kilo = [UInt8](repeating: 0, count: 100); kilo.replaceSubrange(40..<48, with: [0x01, 0xD6, 0xAF, 0x00, 0x01, 0xD6, 0x98, 0x10])
check("a card counted in kilobytes reads right", Info(Data(kilo)).map { $0.cardSize == 30123 && $0.cardFree == 30118 } == true)
let all = Link(camera: good, fixed: ("127.0.0.1", 32108))
all.onState = { s in lk.withLock { visit.append(s) } }; all.onInfo = { i in lk.withLock { infos.append(i) } }; all.onSaved = { n in lk.withLock { saved.append(n) } }
var lamp = false, version = ""; all.onLamp = { v in lk.withLock { lamp = v } }; all.onVersion = { v in lk.withLock { version = v } }
var keeping: [Bool] = []; all.onKeeping = { v in lk.withLock { keeping.append(v) } }
all.onClips = { c in lk.withLock { clips = c } }; all.onMoment = { m in lk.withLock { moments.append(m) } }; all.onVideo = { _ in lk.withLock { shown += 1 } }
func rest(_ s: Double) { Thread.sleep(forTimeInterval: s) }
func now() -> Info? { lk.withLock { infos.last } }
func total() -> Int { lk.withLock { shown } }
all.start(); rest(2.5)
check("camera describes itself", now().map { $0.places == [1, 2, 3] && $0.card == .good && $0.microphone == 80 && $0.night == .auto && $0.patrolsAround && $0.patrolStay == 10 && !$0.asleep && $0.hasCrying } == true)
for o in [Order.night(.night), .sensitivity(2), .crying(true), .loud(true), .loudLevel(60), .peopleOnly(true), .microphone(35), .statusLight(false), .recordsAlways(true), .flipped(true), .dark(.colour), .siren(true)] { all.send(o) }
rest(1)
check("every setting reaches the camera", now().map { $0.night == .night && $0.sensitivity == 2 && $0.crying && $0.loud && $0.loudLevel == 60 && $0.peopleOnly && $0.microphone == 35 && !$0.statusLight && $0.recordsAlways && $0.flipped && $0.dark == .colour && $0.siren } == true)
check("the lamp and the camera's software are recognised", lk.withLock { lamp && version == "6.0.24.10_202607130958" })
all.send(.keeps(false)); all.send(.keeping); rest(0.6); all.send(.keeps(true)); all.send(.keeping); rest(0.6)
check("recording to the card stops and starts", lk.withLock { keeping } == [true, false, true])
all.send(.following(true)); all.send(.patrol(around: false, stay: 30)); all.send(.patrolling(true)); all.send(.savePlace); all.send(.dropPlace(2)); all.send(.goPlace(3)); all.send(.centre); rest(0.5); all.send(.ask); rest(0.6)
check("moving by itself", now().map { $0.following && $0.patrolling && !$0.patrolsAround && $0.patrolStay == 30 } == true)
check("a place is saved and another removed", lk.withLock { saved } == [4] && now()?.places == [1, 3, 4])
all.send(.talk); for p in pieces.prefix(30) { all.say(p) }; all.send(.hush); all.send(.clips); rest(1)
let list = lk.withLock { clips }
check("list of recordings (\(list.count))", list.count == 21)
if let c = list.dropLast().last {
    let before = total(); all.play(c.start + 30); rest(2.5)
    let m = lk.withLock { moments }.compactMap { $0 }
    check("a recording plays from the chosen moment", total() - before > 20 && m.first.map { abs($0.timeIntervalSince(c.start) - 30) < 2 } == true && m == m.sorted())
}
all.goLive(); all.sharpen(false); var mark = total(); rest(1.5); check("back to live, in the lighter picture", total() - mark > 10)
all.send(.asleep(true)); rest(10.5); mark = total(); rest(0.5)
check("a sleeping camera is left in peace", lk.withLock { visit } == [.searching, .connecting, .live, .asleep] && total() == mark)
all.send(.asleep(false)); rest(1.5); check("and wakes up again", lk.withLock { visit }.last == .live && total() > mark)
all.stop(); rest(0.5)
let later = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))) as? [Any] ?? []).compactMap { $0 as? [Any] }
check("the camera understood the voice", later.contains { $0[0] as? String == "voice" && $0[2] as? Int == 20 } && !later.contains { $0[0] as? String == "voice" && $0[1] as? Bool == false })

var refused = false; var bad = good; bad.password = "wrongpassword12"
let second = Link(camera: bad, fixed: ("127.0.0.1", 32108)); second.onState = { if $0 == .refused { refused = true } }
second.start(); Thread.sleep(forTimeInterval: 3); second.stop()
check("wrong camera password is noticed", refused)

check("YI's server list is unscrambled", Away.servers("MJFBIGLGIEFAKOGEPBEPOGFKHFDFEHHFGLEBLI") == ["127.0.0.1"] && Away.servers("nonsense").isEmpty)
check("the camera's number is written as YI wants it", Away.did(good.id) == Data("TNPTEST".utf8) + Data([0, 0, 1, 0xE2, 0x40]) + Data("ABCDE".utf8) + Data(count: 3))
var abroad = good; abroad.servers = "MJFBIGLGIEFAKOGEPBEPOGFKHFDFEHHFGLEBLI"
var trip: [LinkState] = [], isFar = false, arrived = 0, told: Info?
let roam = Link(camera: abroad, home: false)
roam.onState = { s in lk.withLock { trip.append(s) } }; roam.onAway = { v in lk.withLock { isFar = v } }
roam.onVideo = { _ in lk.withLock { arrived += 1 } }; roam.onInfo = { i in lk.withLock { told = i } }
roam.start(); rest(6)
check("the picture arrives over the internet (\(lk.withLock { arrived }) pictures)", lk.withLock { isFar && trip == [.searching, .connecting, .live] && arrived > 25 && told != nil })
let lit = lk.withLock { told?.statusLight ?? false }
roam.send(.statusLight(!lit)); rest(1)
check("settings work from far away", lk.withLock { told?.statusLight == !lit })
// A sharper picture starts with the next full one, which the pretend camera sends every few seconds.
roam.sharpen(true); mark = lk.withLock { arrived }; var waited = 0.0
while waited < 8, lk.withLock({ arrived }) < mark + 20 { rest(0.25); waited += 0.25 }
check("sharpness works from far away (after \(waited) s)", lk.withLock { arrived } >= mark + 20)
roam.stop(); rest(0.6)
let calls = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))) as? [Any] ?? []).compactMap { $0 as? [Any] }
check("away from home the picture starts light", calls.last { $0[0] as? Int == 0x2345 }?[2] as? String == "01020100")
var forged = abroad; forged.key = "WRONGKEY"; trip = []
let thief = Link(camera: forged, home: false); thief.onState = { s in lk.withLock { trip.append(s) } }; thief.start(); rest(4); thief.stop()
check("a wrong key gets nowhere at the relay", lk.withLock { trip } == [.searching])
print("\(passed) passed, \(failed) failed"); exit(failed == 0 ? 0 : 1)
