import Combine
import CryptoKit
import Foundation

// Synthetic account and peripheral. No Bluetooth, network, account or Keychain.
private typealias JSON = XiaomiHealth.JSON
private let address = "AA:BB:CC:DD:5E:6F"
private let loginKey = String(repeating: "ac", count: 16)
private let temporary = Data(repeating: 41, count: 16)
private let nonce = Data(0..<16)
private let point = Data(0..<64)
private let proof = Data(repeating: 255, count: 32)
private let entry: JSON = ["device": ["detail": "{\"mac\":\"aabbccdd5e6f\",\"encrypt_key\":\"\(loginKey)\"}"]]

private func hmac(_ bytes: Data) -> Data {
    Data(HMAC<SHA256>.authenticationCode(for: bytes + Data("000025".utf8), using: SymmetricKey(data: temporary)))
}

private enum Scenario { case button, numbers, declined, badProof, wrongMode, refused, finalFailure, cancelled, wrongBand }

private final class Fixture {
    let scenario: Scenario
    var writes = [UInt64]()
    var posts = [String]()
    var comparison: String?
    init(_ scenario: Scenario) { self.scenario = scenario }

    func reply(_ bytes: Data) throws -> PBMessage {
        let packet = PBMessage(bytes)!
        let id = packet.varints[2]!
        let input = packet.message(3)!
        writes.append(id)
        var account = PBWriter(), body = PBWriter()
        switch id {
        case 16:
            precondition(input.message(9)?.blobs[1] == Data(Insecure.MD5.hash(data: Data("12345".utf8))))
            body.varint(1, 2)
            account.message(10, body)
        case 17:
            body.varint(1, scenario == .wrongMode ? 2 : 1)
            body.string(2, "synthetic")
            body.string(3, address)
            body.string(4, "M2552B1")
            body.varint(5, scenario == .numbers || scenario == .declined ? 1 : 3)
            body.bytes(6, nonce)
            body.string(7, "test")
            account.message(12, body)
        case 18:
            let challenge = input.message(13)!
            precondition(challenge.blobs[1] == point && challenge.blobs[2] == proof && challenge.blobs[3] == nonce)
            body.bytes(1, point)
            body.bytes(2, proof)
            account.message(14, body)
        case 19:
            let confirmation = input.message(15)!
            precondition(confirmation.blobs[1]?.count == 16 && confirmation.blobs[2] == hmac(confirmation.blobs[1]!))
            precondition(confirmation.blobs[3] == Data("test-key".utf8))
            body.bytes(1, nonce)
            body.bytes(2, scenario == .badProof ? proof : hmac(nonce))
            body.bytes(3, proof)
            account.message(16, body)
        case 25:
            precondition(input.message(29)?.blobs[1] == PBMessage(MiBind.resultCommand(encryptionKey: temporary, userID: "12345", deviceName: "Monoband"))?.message(3)?.message(29)?.blobs[1])
            account.varint(3, scenario == .finalFailure ? 7 : 0)
        default: fatalError("unexpected command")
        }
        var envelope = PBWriter()
        envelope.varint(1, 1)
        envelope.varint(2, id)
        envelope.message(3, account)
        return PBMessage(envelope.data)!
    }

    func answer(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        var fields: [String: String] = [:]
        var result: JSON
        var encrypted: Data?
        switch url.path {
        case "/longPolling/loginUrl":
            precondition(url.host == "account.xiaomi.com")
            result = ["loginUrl": "https://account.xiaomi.com/approve", "lp": "https://sgp.lp.account.xiaomi.com/lp/s"]
        case "/lp/s":
            result = ["userId": 12345, "ssecurity": nonce.base64EncodedString(), "cUserId": "synthetic",
                      "location": "https://sts-hlth.io.mi.com/healthapp/sts"]
        case "/healthapp/sts":
            fields["Set-Cookie"] = "serviceToken=example; Path=/; Secure; HttpOnly"
            result = [:]
        default:
            precondition(url.host == "de.hlth.io.mi.com" && request.httpMethod == "POST")
            precondition(request.value(forHTTPHeaderField: "Cookie")?.contains("serviceToken=example") == true)
            let post = String(decoding: request.httpBody!, as: UTF8.self)
            let params = URLComponents(string: "?" + post)!.queryItems!
            func parameter(_ name: String) -> Data { Data(base64Encoded: params.first { $0.name == name }!.value!)! }
            let form = XiaomiForm(secret: nonce, nonce: parameter("_nonce"))
            let json = try XiaomiHealth.json(form.crypt(parameter("data")))
            posts.append(url.path)
            switch url.path {
            case "/healthapp/bind/hello":
                precondition(json["mac"] as? String == address && json["random_d"] as? String == nonce.base64EncodedString())
                if scenario == .cancelled { throw CancellationError() }
                result = ["bind_did": "example", "bind_index": "1", "pub_s": point.base64EncodedString(),
                          "sign_s": proof.base64EncodedString(), "random_s": nonce.base64EncodedString()]
            case "/healthapp/bind/ecdh":
                precondition(json["sign_d"] as? String == String(repeating: "_", count: 42) + "8=")
                result = ["device_key": temporary.base64EncodedString(), "bind_key": "test-key", "oob_code": 25]
            case "/healthapp/bind/bind":
                precondition(json["bind_index"] as? String == "1" && json["bind_sign"] != nil)
                result = ["ret": scenario == .refused ? 0 : 1]
            case "/app/v1/source/get_source_list": result = ["list": [entry]]
            default: fatalError("unexpected service")
            }
            let payload = try JSONSerialization.data(withJSONObject: ["code": 0, "result": result])
            encrypted = try form.crypt(payload).base64EncodedData()
        }
        let data = try encrypted ?? (Data("&&&START&&&".utf8) + JSONSerialization.data(withJSONObject: result))
        return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: fields)!)
    }
}

@main
struct Test {
    @MainActor static func checkSetup(_ operation: XiaomiSetup.Operation, confirm: Bool = false) async {
        let fixture = Fixture(.button)
        let setup = XiaomiSetup(label: "Test band", operation: operation)
        setup.region = .de
        var offered = false
        var connecting = false
        var saved = false
        let subscription = setup.$addresses.sink { addresses in
            guard !addresses.isEmpty else { return }
            precondition(!connecting && !saved && addresses == ["AABBCCDD5E6F"])
            offered = true
            Task { @MainActor in
                if confirm { setup.choose(addresses[0]) } else { setup.stop() }
            }
        }
        setup.start(transport: fixture.answer, prepare: {
            precondition(confirm && offered)
            connecting = true
            throw CancellationError()
        }, receive: { key, mac, confirmed in
            precondition(!confirmed && key == Data(repeating: 0xac, count: 16) && mac == address)
            saved = true
            return "saved"
        })
        for await busy in setup.$busy.values where !busy { break }
        subscription.cancel()
        precondition(fixture.posts == ["/app/v1/source/get_source_list"])
        switch operation {
        case .transfer(_, let expected):
            precondition(offered == (expected == nil || expected == address))
            precondition(connecting == confirm && !saved && setup.failure != nil)
        case .retrieve:
            precondition(!offered && !connecting && saved && setup.completion != nil)
        case .pair: fatalError("first registration is not a transfer")
        }
    }

    @MainActor static func main() async throws {
        let form = XiaomiForm(secret: nonce, nonce: Data(0..<12))
        let body = try form.body(path: "/bind/hello", json: #"{"mode":1,"model":"M2552B1"}"#)
        let reference = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        precondition(body == reference, "signing/RC4 differs from Python")
        for url in ["http://account.xiaomi.com/lp/s", "https://account.xiaomi.com.bad.invalid/lp/s",
                    "https://other.invalid@account.xiaomi.com/lp/s", "https://account.xiaomi.com/pass/"] {
            precondition((try? XiaomiHealth.validated(url, for: .poll)) == nil)
        }
        precondition((try? XiaomiHealth.validated("https://example.org/healthapp/sts", for: .service)) == nil)
        let conflict = ["mac": address, "encryptKey": String(repeating: "bb", count: 16)]
        let qr = "https://www.mi.com/wear?mac=AA%3ABB%3ACC%3ADD%3A5E%3A6F"
        precondition(BandQR.address(qr) == "AABBCCDD5E6F")
        precondition(BandQR.address(address) == "AABBCCDD5E6F")
        for invalid in [qr + "&mac=000000005E6F", "https://mi.com.example.org/?mac=" + address,
                        "https://mi.com/?mac=5E6F", "https://mi.com/download", loginKey] {
            precondition(BandQR.address(invalid) == nil)
        }
        let other: JSON = ["mac": "000000005E6F", "authKey": String(repeating: "ab", count: 16)]
        let devices = try XiaomiHealth.devices(["list": [entry, conflict, other]])
        precondition(devices == ["000000005E6F": Data(repeating: 0xab, count: 16)])
        precondition((try? XiaomiHealth.matchingKey(["list": [entry, conflict]], mac: address)) == nil)
        precondition((try? XiaomiHealth.matchingKey(["list": [entry]], mac: "5E6F")) == nil)
        precondition((try? XiaomiHealth.matchingKey(["list": [entry]], mac: "000000005E6F")) == nil)
        let id = UUID()
        await checkSetup(.transfer(id, expectedAddress: address), confirm: true)
        await checkSetup(.transfer(id, expectedAddress: nil))
        await checkSetup(.transfer(id, expectedAddress: "000000005E6F"))
        await checkSetup(.retrieve(address))
        for scenario in [Scenario.button, .numbers, .badProof, .wrongMode, .declined, .refused, .finalFailure, .cancelled, .wrongBand] {
            let fixture = Fixture(scenario)
            let service = XiaomiHealth(region: .de, transport: fixture.answer)
            let login = try await service.signIn { url in precondition(url.host == "account.xiaomi.com") }
            let pairing = XiaomiBind(exchange: fixture.reply, service: { try await service.call($0, $1, login: login) },
                progress: { _ in }, compare: { fixture.comparison = $0 }, comparisonAccepted: { scenario != .declined },
                committing: { precondition($0 == address) })
            do {
                let mac = try await pairing.run(userID: login.userID, deviceID: login.deviceID,
                                                expectedAddress: scenario == .wrongBand ? "000000005E6F" : BandQR.address(qr))
                let key = try await service.key(for: mac, login: login)
                precondition(scenario == .numbers || scenario == .button)
                precondition(fixture.comparison == (scenario == .numbers ? "000025" : nil))
                precondition(fixture.writes == [16, 17, 18, 19, 25] && fixture.posts.count == 4)
                precondition(key == Data(repeating: 0xac, count: 16) && key != temporary)
            } catch is CancellationError {
                precondition(scenario == .cancelled && fixture.writes == [16, 17])
            } catch let error as XiaomiError {
                switch (scenario, error) {
                case (.wrongBand, .wrongBand): precondition(fixture.posts.isEmpty && fixture.writes == [16, 17])
                case (.wrongMode, .wrongMode): precondition(fixture.posts.isEmpty)
                case (.badProof, .proof), (.declined, .confirmation): precondition(fixture.posts.count == 2)
                case (.refused, .confirmation): precondition(fixture.writes.last == 19)
                case (.finalFailure, .device(7)): precondition(fixture.posts.count == 3)
                default: throw error
                }
            }
        }
        print("Xiaomi: signed form, QR, 4 account checks and 9 synthetic sessions passed")
    }
}
