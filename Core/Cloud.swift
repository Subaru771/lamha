import Foundation

/// Signs in to YI only to learn the camera's own keys. Video never goes through here.
enum Cloud {
    enum Problem: Error, Equatable { case wrong(String), noCamera, offline, unusable, expired }
    /// Lets the app ask for a camera's new password later, since a camera changes it when it restarts. Not the user's password.
    struct Pass: Codable, Equatable { var gate: String, user: String, token: String, secret: String }
    static let gates = ["https://gw-sg.xiaoyi.com", "https://gw-eu.xiaoyi.com", "https://gw-us.xiaoyi.com"]
    private static let seal = "KXLiUdAsO81ycDyEJAeETC$KklXdz3AC"
    typealias Fetch = (URL) async throws -> Data

    static func encode(_ p: [(String, String)]) -> String {
        var ok = CharacterSet.alphanumerics; ok.insert(charactersIn: "-._~")
        return p.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: ok) ?? "")" }.joined(separator: "&")
    }
    static func sign(_ p: [(String, String)], _ secret: String) -> [(String, String)] {
        p + [("hmac", Seal.sha1(secret, Data(p.map { "\($0.0)=\($0.1)" }.joined(separator: "&").utf8)).base64EncodedString())]
    }
    static func live(_ url: URL) async throws -> Data {
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.setValue("yihome/4.70.1_20200727 (Nexus 6P; Android 8.1.0; en-US)", forHTTPHeaderField: "User-Agent")
        r.setValue("android;241;4.70.1_20200727", forHTTPHeaderField: "x-xiaoyi-appversion")
        return try await URLSession(configuration: .ephemeral).data(for: r).0
    }
    private static func get(_ g: String, _ path: String, _ p: [(String, String)], _ fetch: Fetch) async throws -> [String: Any] {
        guard let u = URL(string: g + path + "?" + encode(p)), let d = try? await fetch(u) else { throw Problem.offline }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
    }
    private static func text(_ v: Any?) -> String { v.map { "\($0)" } ?? "" }

    static func signIn(email: String, password: String, fetch: Fetch = live) async throws -> ([Camera], Pass) {
        let hidden = Seal.sha256(seal, Data(password.utf8)).base64EncodedString()
        var signedIn = false, code = "", reached = false, unusable = false
        for g in gates {
            guard let r = try? await get(g, "/v4/users/login", [("seq", "1"), ("account", email), ("password", hidden), ("dev_name", "google"), ("dev_type", "Nexus 6P"), ("dev_os_version", "Android_Neutral")], fetch) else { continue }
            reached = true; code = text(r["code"])
            guard code == "20000", let d = r["data"] as? [String: Any], d["token"] != nil else { continue }
            signedIn = true
            let pass = Pass(gate: g, user: text(d["userid"]), token: text(d["token"]), secret: text(d["token_secret"]))
            do { let found = try await cameras(pass, fetch: fetch); if !found.isEmpty { return (found, pass) } } catch Problem.unusable { unusable = true } catch {}
        }
        if !reached { throw Problem.offline }
        if unusable { throw Problem.unusable }
        throw signedIn ? Problem.noCamera : Problem.wrong(code)
    }
    /// The account's cameras with their keys as they are now.
    static func cameras(_ pass: Pass, fetch: Fetch = live) async throws -> [Camera] {
        let secret = pass.token + "&" + pass.secret, user = pass.user, g = pass.gate
        let l = try await get(g, "/v4/devices/list", sign([("seq", "1"), ("userid", user)], secret), fetch)
        guard let list = l["data"] as? [[String: Any]] else { throw Problem.expired }
        var found: [Camera] = [], unusable = false
        for c in list {
            let uid = text(c["uid"])
            var ipc = c["ipcParam"] as? [String: Any] ?? [:]
            if let s = c["ipcParam"] as? String, let o = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] { ipc = o }
            let t = (try? await get(g, "/v4/tnp/device_info", sign([("seq", "1"), ("userid", user), ("uid", uid)], secret), fetch))?["data"] as? [String: Any] ?? [:]
            let key = text(t["License"]).split(separator: ":").first.map(String.init) ?? ""
            guard !key.isEmpty, let pw = Seal.cameraPassword(uid: uid, hex: text(c["password"])) else { unusable = true; continue }
            let did = text(t["DID"]).isEmpty ? uid : text(t["DID"]), e = ipc["p2p_encrypt"]
            let plain = (e as? Bool) == false || text(e).lowercased() == "false"
            let name = text(c["nickname"]).isEmpty ? text(c["name"]) : text(c["nickname"])
            found.append(Camera(id: did, name: name.isEmpty ? "Camera" : name, password: pw, key: key, encrypted: !plain, lastAddress: ipc["ip"] as? String, servers: text(t["InitString"]).isEmpty ? nil : text(t["InitString"])))
        }
        if found.isEmpty, unusable { throw Problem.unusable }
        return found
    }
}
