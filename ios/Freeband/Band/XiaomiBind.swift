import CryptoKit
import Foundation

/// One owner-approved transaction (docs/BIND.md §12). The temporary device key never leaves this transaction.
@MainActor
struct XiaomiBind {
    typealias JSON = XiaomiHealth.JSON
    let exchange: (Data) async throws -> PBMessage
    let service: (XiaomiHealth.Step, JSON) async throws -> JSON
    let progress: (String) -> Void
    let compare: (String) -> Void
    let comparisonAccepted: () async throws -> Bool
    let committing: (String) -> Void

    private static func packet(_ id: UInt64, _ field: Int, _ values: [Data]) -> Data {
        var fields = PBWriter()
        for (index, value) in values.enumerated() { fields.bytes(index + 1, value) }
        var account = PBWriter()
        account.message(field, fields)
        var command = PBWriter()
        command.varint(1, MiBind.commandType)
        command.varint(2, id)
        command.message(3, account)
        return command.data
    }

    private func request(_ data: Data, id: UInt64) async throws -> PBMessage {
        try Task.checkCancellation()
        let reply = try await exchange(data)
        try Task.checkCancellation()
        guard reply.varints[1] == MiBind.commandType, reply.varints[2] == id,
              let account = reply.message(3) else { throw XiaomiError.response }
        if let code = account.varints[3], code != 0 { throw XiaomiError.device(code) }
        return account
    }

    private static func binary(_ value: Any?, count: Int) throws -> Data {
        guard var string = value as? String else { throw XiaomiError.response }
        string = string.replacingOccurrences(of: "_", with: "/").replacingOccurrences(of: "-", with: "+")
        guard let data = Data(base64Encoded: string), data.count == count else { throw XiaomiError.response }
        return data
    }

    private static func encode(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
    }

    func run(userID: String, deviceID: String, expectedAddress: String? = nil) async throws -> String {
        progress("Connecting. Confirm the Bluetooth request on both devices if asked.")
        let owner = Data(Insecure.MD5.hash(data: Data(userID.utf8)))
        let bond = try await request(Self.packet(16, 9, [owner]), id: 16)
        guard let status = bond.message(10)?.varints[1], status == 1 || status == 2 else { throw XiaomiError.confirmation }

        progress("Reading the band’s pairing mode…")
        let start = try await request(MiBind.startCommand(userID: userID, deviceName: "Monoband"), id: 17)
        guard let info = MiBind.bandInfo(start), let challenge = start.message(12)?.blobs[6], challenge.count == 16,
              let address = BandKey.address(info.mac), !info.model.isEmpty, !info.serialNumber.isEmpty else { throw XiaomiError.response }
        if let expectedAddress, address != BandKey.address(expectedAddress) { throw XiaomiError.wrongBand }
        guard info.verifyMode == MiBind.verifyModeServer else { throw XiaomiError.wrongMode }
        guard [0, 1, MiBind.oobButton].contains(info.oobMode) else { throw XiaomiError.confirmation }

        progress("Requesting Xiaomi’s pairing challenge…")
        let challengeReply = try await service(.hello, ["mode": 1, "model": info.model, "mac": info.mac,
            "randomMac": info.mac, "phone_id": deviceID, "node_id": "", "sn": info.serialNumber,
            "did": info.did, "random_d": Self.encode(challenge), "is_support_find": false])
        guard let did = challengeReply["bind_did"] as? String, !did.isEmpty,
              let index = challengeReply["bind_index"] as? String, !index.isEmpty else { throw XiaomiError.response }
        let verify = try Self.packet(18, 13, [Self.binary(challengeReply["pub_s"], count: 64),
            Self.binary(challengeReply["sign_s"], count: 32), Self.binary(challengeReply["random_s"], count: 16)])
        progress("Waiting for the band’s verification…")
        let verified = try await request(verify, id: 18)
        guard let answer = verified.message(14), let point = answer.blobs[1], point.count == 64,
              let signature = answer.blobs[2], signature.count == 32 else { throw XiaomiError.response }

        progress("Checking the band with Xiaomi…")
        let parameters = try await service(.ecdh, ["bind_did": did, "bind_index": index,
            "pub_d": Self.encode(point), "sign_d": Self.encode(signature)])
        try Task.checkCancellation()
        let secret = try Self.binary(parameters["device_key"], count: 16)
        guard let bindKey = parameters["bind_key"] as? String, (1...512).contains(bindKey.utf8.count),
              let number = Int(XiaomiHealth.text(parameters["oob_code"])), (0...999999).contains(number)
        else { throw XiaomiError.response }
        let code = String(format: "%06d", number)
        let random = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        let proof = MiBind.proof(sharedSecret: secret, random: random, dynamicCode: code)
        let confirm = Self.packet(19, 15, [random, proof, Data(bindKey.utf8)])
        progress(info.oobMode == 0 ? "Waiting for confirmation…" : "Check the band and confirm the pairing.")
        if info.oobMode == 1 { compare(code) }
        let confirmation = try await request(confirm, id: 19)
        guard let fields = confirmation.message(16), let nonce = fields.blobs[1], nonce.count == 16,
              let mac = fields.blobs[2], let signed = fields.blobs[3], signed.count == 32,
              HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: nonce + Data(code.utf8), using: SymmetricKey(data: secret))
        else { throw XiaomiError.proof }
        if info.oobMode == 1 {
            guard try await comparisonAccepted() else { throw XiaomiError.confirmation }
        }
        try Task.checkCancellation()
        progress("Registering the band with Xiaomi…")
        committing(info.mac)
        let result = try await service(.bind, ["bind_did": did, "bind_index": index, "bind_sign": Self.encode(signed)])
        guard XiaomiHealth.text(result["ret"]) == "1" else { throw XiaomiError.confirmation }
        progress("Waiting for the band to finish setup…")
        let final = MiBind.resultCommand(encryptionKey: secret, userID: userID, deviceName: "Monoband")
        let done = try await request(final, id: 25)
        guard done.varints[3] == 0 else { throw XiaomiError.response }
        return info.mac
    }
}
