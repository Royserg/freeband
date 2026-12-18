import CommonCrypto
import CryptoKit
import Foundation

// Xiaomi Health wire format and references: docs/BIND.md §12.1.
enum XiaomiError: Error, Equatable {
    case response, network, expired, refused(Int), noKey, wrongMode, confirmation, device(UInt64), proof
    case wrongBand

    var message: String {
        switch self {
        case .wrongBand: return "The Bluetooth address does not match. Check the band and scan again."
        case .response: return "Unexpected or incomplete response."
        case .network: return "Could not reach Xiaomi. Check the network and account region."
        case .expired: return "Sign-in expired or was not approved."
        case .refused(let code): return "Xiaomi refused the request (code \(code)). Check your account region."
        case .noKey: return "No unique key for this band. Check that you used the original Xiaomi account and region. Do not reset the band."
        case .wrongMode: return "This band did not request server pairing. Ask the band how it pairs."
        case .confirmation: return "The band did not confirm, or needs a different confirmation method."
        case .device(1): return "The band is already paired (1). Use its existing key, or select Connect new phone on the band to switch devices."
        case .device(8): return "The band is not ready (8). Check that its pairing screen is still open."
        case .device(9): return "The band reported a different user (9). Sign in with the original Xiaomi account."
        case .device(10): return "Connection limit reached (10). Disconnect the other device first."
        case .device(let code): return "The band refused the request (code \(code))."
        case .proof: return "The band’s confirmation did not match."
        }
    }
}

enum XiaomiRegion: String, CaseIterable {
    case sg, de, us, cn, ru, india = "in"

    var prefix: String { self == .cn ? "" : rawValue + "." }
    var title: String {
        switch self {
        case .sg: return "Global / Singapore"
        case .de: return "Europe"
        case .us: return "United States"
        case .cn: return "China mainland"
        case .ru: return "Russia"
        case .india: return "India"
        }
    }
}

struct XiaomiForm {
    private let key: Data
    private let nonce: Data

    init(secret: Data, nonce: Data) {
        self.nonce = nonce
        key = Data(SHA256.hash(data: secret + nonce))
    }

    static func nonce() -> Data {
        var minutes = UInt32(Date().timeIntervalSince1970 / 60).bigEndian
        var data = Data((0..<8).map { _ in UInt8.random(in: .min ... .max) })
        withUnsafeBytes(of: &minutes) { data.append(contentsOf: $0) }
        return data
    }

    // Xiaomi uses a continuous stream for the two request values and a new one for the reply.
    func crypt(_ data: Data) throws -> Data {
        var cipher: CCCryptorRef?
        let status = key.withUnsafeBytes {
            CCCryptorCreate(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmRC4), 0, $0.baseAddress, key.count, nil, &cipher)
        }
        guard status == kCCSuccess, let cipher else { throw XiaomiError.response }
        defer { CCCryptorRelease(cipher) }
        var skip = [UInt8](repeating: 0, count: 1024)
        var n = 0
        let dropped = skip.withUnsafeMutableBytes { p in
            CCCryptorUpdate(cipher, p.baseAddress, p.count, p.baseAddress, p.count, &n)
        }
        guard dropped == kCCSuccess, n == 1024, !data.isEmpty else { throw XiaomiError.response }
        var output = Data(count: data.count)
        let result = output.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                CCCryptorUpdate(cipher, src.baseAddress, src.count, dst.baseAddress, dst.count, &n)
            }
        }
        guard result == kCCSuccess, n == data.count else { throw XiaomiError.response }
        return output
    }

    func body(path: String, json: String) throws -> Data {
        func signature(_ fields: String) -> String {
            let text = "POST&\(path)&\(fields)&\(key.base64EncodedString())"
            return Data(Insecure.SHA1.hash(data: Data(text.utf8))).base64EncodedString()
        }
        let hash = signature("data=" + json)
        let stream = try crypt(Data((json + hash).utf8))
        let encoded = stream.prefix(json.utf8.count).base64EncodedString()
        let check = stream.dropFirst(json.utf8.count).base64EncodedString()
        let signed = signature("data=\(encoded)&rc4_hash__=\(check)")
        return Data(Self.encode([("data", encoded), ("rc4_hash__", check), ("signature", signed),
                                 ("_nonce", nonce.base64EncodedString())]).utf8)
    }

    static func encode(_ fields: [(String, String)]) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return fields.map { name, value in name + "=" + (value.addingPercentEncoding(withAllowedCharacters: safe) ?? "") }
            .joined(separator: "&")
    }
}

private final class XiaomiHTTPS: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// A single, explicitly requested sign-in. No shared URL cache, cookie jar or saved login.
final class XiaomiHealth {
    typealias JSON = [String: Any]
    typealias Transport = (URLRequest) async throws -> (Data, HTTPURLResponse)
    enum Step: String { case hello, ecdh, bind, list }
    struct Login {
        let userID: String
        let deviceID: String
        fileprivate let secret: Data
        fileprivate let cookie: String
    }

    private let region: XiaomiRegion
    private let send: Transport
    private let session: URLSession?

    init(region: XiaomiRegion, transport: Transport? = nil) {
        self.region = region
        if let transport {
            session = nil
            send = transport
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.httpShouldSetCookies = false
            config.timeoutIntervalForResource = 310
            let session = URLSession(configuration: config, delegate: XiaomiHTTPS(), delegateQueue: nil)
            self.session = session
            send = { request in
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw XiaomiError.response }
                return (data, http)
            }
        }
    }

    deinit { session?.invalidateAndCancel() }

    private func request(_ request: URLRequest, sts: Bool = false) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        let reply: (Data, HTTPURLResponse)
        do { reply = try await send(request) }
        catch let error as URLError {
            try Task.checkCancellation()
            if error.code == .timedOut && request.timeoutInterval > 60 { throw XiaomiError.expired }
            throw XiaomiError.network
        }
        try Task.checkCancellation()
        switch reply.1.statusCode {
        case 302 where sts: break
        case 200: break
        case 401, 403: throw XiaomiError.expired
        default: throw XiaomiError.refused(reply.1.statusCode)
        }
        return reply
    }

    static func json(_ data: Data) throws -> JSON {
        let prefix = Data("&&&START&&&".utf8)
        let body = data.starts(with: prefix) ? data.dropFirst(prefix.count) : data
        guard let object = try? JSONSerialization.jsonObject(with: body) as? JSON else { throw XiaomiError.response }
        return object
    }

    enum Destination { case login, poll, service }
    static func validated(_ text: String?, for destination: Destination) throws -> URL {
        guard let text, let url = URL(string: text), let host = url.host?.lowercased(),
              url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              url.fragment == nil else { throw XiaomiError.response }
        switch destination {
        case .service:
            guard XiaomiRegion.allCases.contains(where: { host == $0.prefix + "sts-hlth.io.mi.com" }),
                  url.path == "/healthapp/sts" else { throw XiaomiError.response }
        case .login, .poll:
            guard host == "account.xiaomi.com" || host.hasSuffix(".account.xiaomi.com") else { throw XiaomiError.response }
            if destination == .poll, !url.path.hasPrefix("/lp/"), !url.path.hasPrefix("/longPolling/") {
                throw XiaomiError.response
            }
        }
        return url
    }

    func signIn(show: @MainActor (URL) -> Void) async throws -> Login {
        let query = XiaomiForm.encode([("sid", "miothealth"), ("_qrsize", "480"), ("_hasLogo", "false"),
            ("callback", "https://sts-hlth.io.mi.com/healthapp/sts"), ("qs", "%3Fsid%3Dmiothealth%26_json%3Dtrue"),
            ("serviceParam", ""), ("_locale", "en_GB"), ("_dc", String(Int(Date().timeIntervalSince1970 * 1000)))])
        guard let url = URL(string: "https://account.xiaomi.com/longPolling/loginUrl?" + query) else { throw XiaomiError.response }
        let start = try Self.json(await request(URLRequest(url: url, timeoutInterval: 20)).0)
        let approval = try Self.validated(start["loginUrl"] as? String, for: .login)
        let poll = try Self.validated(start["lp"] as? String, for: .poll)
        await show(approval)
        let data = try await request(URLRequest(url: poll, timeoutInterval: 300)).0
        let ticket = try Self.json(data)
        let userID = Self.text(ticket["userId"])
        let cUser = Self.text(ticket["cUserId"])
        guard !userID.isEmpty, userID.utf8.allSatisfy({ (48...57).contains($0) }), userID.utf8.count <= 64,
              let encoded = ticket["ssecurity"] as? String, let secret = Data(base64Encoded: encoded), !secret.isEmpty
        else { throw XiaomiError.expired }
        let sts = try Self.validated(ticket["location"] as? String, for: .service)
        let response = try await request(URLRequest(url: sts, timeoutInterval: 20), sts: true).1
        guard let header = response.value(forHTTPHeaderField: "Set-Cookie"),
              let token = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: sts)
                .first(where: { $0.name == "serviceToken" })?.value, !token.isEmpty,
              [token, cUser].allSatisfy({ $0.utf8.allSatisfy { (33...126).contains($0) && $0 != 59 && $0 != 44 } })
        else { throw XiaomiError.expired }
        let deviceID = String((0..<6).compactMap { _ in "abcdefghijklmnopqrstuvwxyz".randomElement() })
        var cookie = "sdkVersion=accountsdk-18.8.15; locale=en_us; deviceId=\(deviceID); userId=\(userID); serviceToken=\(token)"
        if !cUser.isEmpty { cookie += "; cUserId=\(cUser)" }
        return Login(userID: userID, deviceID: deviceID, secret: secret, cookie: cookie)
    }

    static func text(_ value: Any?) -> String {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.stringValue }
        return value as? String ?? ""
    }

    func call(_ step: Step, _ payload: JSON, login: Login) async throws -> JSON {
        let path = step == .list ? "/app/v1/source/get_source_list" : "/bind/" + step.rawValue
        let route = step == .list ? path : "/healthapp" + path
        let query = step == .bind ? "?locale=en_US" : ""
        guard let url = URL(string: "https://\(region.prefix)hlth.io.mi.com\(route)\(query)") else { throw XiaomiError.response }
        let form = XiaomiForm(secret: login.secret, nonce: XiaomiForm.nonce())
        let json = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])
        var post = URLRequest(url: url, timeoutInterval: 20)
        post.httpMethod = "POST"
        post.setValue(login.cookie, forHTTPHeaderField: "Cookie")
        post.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        post.setValue(region.rawValue, forHTTPHeaderField: "region_tag")
        post.setValue("true", forHTTPHeaderField: "HandleParams")
        post.httpBody = try form.body(path: path, json: String(decoding: json, as: UTF8.self))
        let bytes = try await request(post).0
        let raw = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let encoded = raw.first == "\"" ? try JSONDecoder().decode(String.self, from: bytes) : raw
        guard let encrypted = Data(base64Encoded: encoded) else { throw XiaomiError.response }
        let envelope = try Self.json(form.crypt(encrypted))
        guard let code = Int(Self.text(envelope["code"])) else { throw XiaomiError.response }
        guard code == 0 || code == 200 else { throw XiaomiError.refused(code) }
        guard let result = envelope["result"] as? JSON else { throw XiaomiError.response }
        return result
    }

    static func devices(_ result: JSON) throws -> [String: Data] {
        func object(_ value: Any?) -> JSON? {
            if let text = value as? String { return try? json(Data(text.utf8)) }
            return value as? JSON
        }
        guard let list = result["list"] as? [JSON] else { throw XiaomiError.noKey }
        var matches: [String: Set<Data>] = [:]
        for entry in list {
            let root = object(entry["deviceInfo"]) ?? entry
            let device = object(root["device"]) ?? root
            let detail = object(device["detail"]) ?? object(root["detail"]) ?? [:]
            let layers = [detail, device, root]
            let addresses = layers.flatMap { fields in ["mac", "macAddress", "mac_address"].compactMap { BandKey.address(text(fields[$0])) } }
            guard let target = addresses.first, Set(addresses).count == 1 else { continue }
            for fields in layers {
                for name in ["encrypt_key", "encryptKey", "auth_key", "authKey"] {
                    if let hex = fields[name] as? String, let key = BandKey.bytes(fromHex: hex.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        matches[target, default: []].insert(key)
                    }
                }
            }
        }
        return matches.compactMapValues { $0.count == 1 ? $0.first : nil }
    }

    static func matchingKey(_ result: JSON, mac: String) throws -> Data {
        guard let target = BandKey.address(mac), let key = try devices(result)[target] else { throw XiaomiError.noKey }
        return key
    }

    func accountBands(matching address: String?, login: Login) async throws -> [String: Data] {
        let result = try await call(.list, ["page_size": 50, "status": 1], login: login)
        let bands = try Self.devices(result)
        guard !bands.isEmpty else { throw XiaomiError.noKey }
        guard let address else { return bands }
        guard let mac = BandKey.address(address), let key = bands[mac] else { throw XiaomiError.noKey }
        return [mac: key]
    }

    func key(for mac: String, login: Login) async throws -> Data {
        let result = try await call(.list, ["page_size": 50, "status": 1], login: login)
        return try Self.matchingKey(result, mac: mac)
    }
}
