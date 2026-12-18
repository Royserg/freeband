// A Mac's sessions without a band: BandLink.MacLogin and BandLink.MacBind (docs/BIND.md section 11).
//
//   cd macos/tests/link && F=../../../ios/Freeband && swiftc -swift-version 5 -target arm64-apple-macos14 \
//     $F/Band/*.swift $F/Data/*.swift $F/Analytics/*.swift main.swift -o /tmp/maclink && /tmp/maclink
//
// The test plays the band with CryptoKit alone (its own P-256 key, ECDH, HMAC, HKDF), not with
// MiBind's functions, so the key it expects is not the code's own output. Expected ends, writes and
// waits come from docs/BIND.md sections 4, 5 and 11. No BandLink object is made: that would open
// Bluetooth. The bytes of each command are checked in ios/tests/protocol.
import CoreBluetooth
import CryptoKit
import Foundation

// MARK: - Runner

var passed = 0
var failed = 0
var group = ""

func section(_ name: String) {
    group = name
    print("-- \(name)")
}

func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok {
        passed += 1
    } else {
        failed += 1
        print("FAIL \(group) :: \(name) \(detail())")
    }
}

func hexString(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

// MARK: - The band, played by the test

/// Made-up identifiers; no status may repeat them.
let bandMAC = "AA:BB:CC:DD:5E:6F"
let bandSerial = "SERIAL-0001-TEST"
let bandDID = "did-0123456789"
let bandKey = try! P256.KeyAgreement.PrivateKey(rawRepresentation: Data(repeating: 0x11, count: 32))
let bandRandom = Data((0..<16).map { UInt8(0xA0 + $0) })

func account(_ id: UInt64, _ build: (inout PBWriter) -> Void = { _ in }) -> Data {
    var account = PBWriter()
    build(&account)
    var command = PBWriter()
    command.varint(1, 1)
    command.varint(2, id)
    command.message(3, account)
    return command.data
}

func bandError(_ id: UInt64, _ code: UInt64) -> Data { account(id) { $0.varint(3, code) } }

func bandInfo(verify: UInt64, oob: UInt64) -> Data {
    var info = PBWriter()
    info.varint(1, verify)
    info.string(2, bandSerial)
    info.string(3, bandMAC)
    info.string(4, "M2552B1")
    info.varint(5, oob)
    info.bytes(6, Data(repeating: 0x5A, count: 16))
    info.string(7, bandDID)
    return account(17) { $0.message(12, info) }
}

func bandSecret(_ appPublicKey: Data) -> Data {
    let key = try! P256.KeyAgreement.PublicKey(rawRepresentation: appPublicKey)
    return try! bandKey.sharedSecretFromKeyAgreement(with: key).withUnsafeBytes { Data($0) }
}

func hmac(_ key: Data, _ message: Data) -> Data {
    Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
}

func bandVerify(appPublicKey: Data, code: String = "") -> Data {
    var verify = PBWriter()
    verify.bytes(1, bandKey.publicKey.rawRepresentation)
    verify.bytes(2, bandRandom)
    verify.bytes(3, hmac(bandSecret(appPublicKey), bandRandom + Data(code.utf8)))
    return account(18) { $0.message(18, verify) }
}

func bandConfirm(_ accepted: Bool) -> Data {
    var confirm = PBWriter()
    confirm.bool(1, accepted)
    return account(19) { $0.message(20, confirm) }
}

/// The 64-byte block as the band derives it (docs/BIND.md section 3).
func bandBlock(appPublicKey: Data, appRandom: Data) -> Data {
    HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: bandSecret(appPublicKey)), salt: appRandom + bandRandom,
                           info: Data("miwear-bind".utf8), outputByteCount: 64).withUnsafeBytes { Data($0) }
}

let battery: Data = {
    var level = PBWriter(); level.varint(1, 87)
    var power = PBWriter(); power.message(1, level)
    var system = PBWriter(); system.message(2, power)
    var command = PBWriter(); command.varint(1, 2); command.varint(2, 1); command.message(4, system)
    return command.data
}()

// MARK: - One probe or pairing

typealias MacBind = BandLink.MacBind
typealias MacLogin = BandLink.MacLogin

final class Scenario {
    var bind: MacBind
    var outputs: [MacBind.Output] = []
    var appPublicKey = Data()
    var appRandom = Data()
    var appSign = Data()

    init(_ mode: MacBind.Mode, code: String = "") {
        let config = MiBind.Config(userID: "mac-user", appDeviceID: "mac-device-1", deviceName: "Test Mac", dynamicCode: code)
        let key = try! P256.KeyAgreement.PrivateKey(rawRepresentation: Data(repeating: 0x22, count: 32))
        bind = MacBind(mode: mode, machine: MiBind.Machine(config: config, privateKey: key, appRandom: Data(0..<16))!)
    }

    @discardableResult
    func take(_ out: MacBind.Output?) -> MacBind.Output? {
        guard let out else { return nil }
        outputs.append(out)
        for write in out.writes {
            guard let command = PBMessage(write), let body = command.message(3) else { continue }
            if let verify = body.message(17) { appPublicKey = verify.blobs[2] ?? Data() }
            if let confirm = body.message(19) {
                appRandom = confirm.blobs[1] ?? Data()
                appSign = confirm.blobs[2] ?? Data()
            }
        }
        return out
    }

    /// Runs the bind up to and with the phone's nth command (1, 2, 3 or 4), with a band that agrees.
    @discardableResult
    func run(through sent: Int, oob: UInt64 = 3, bandCode: String = "") -> Scenario {
        take(bind.start())
        if sent >= 2 { take(bind.receive(bandInfo(verify: 2, oob: oob))) }
        if sent >= 3 { take(bind.receive(bandVerify(appPublicKey: appPublicKey, code: bandCode))) }
        if sent >= 4 { take(bind.receive(bandConfirm(true))) }
        return self
    }

    var last: MacBind.Output? { outputs.last }
    var statuses: [String] { outputs.map(\.status) }
    var bounds: [MiBind.Bound] { outputs.compactMap(\.bound) }

    /// The account id of every command written, per output.
    var ids: [[UInt64]] { outputs.map { $0.writes.map { PBMessage($0)?.varints[2] ?? 0 } } }
}

func isInconclusive(_ s: Scenario) -> Bool {
    s.bind.outcome == .failed(.pairingInconclusive) && (s.last?.status.hasPrefix("Inconclusive") ?? false)
}

// MARK: - Login replies

section("login replies")

func loginChallenge() -> Data {
    var verify = PBWriter()
    verify.bytes(1, Data(repeating: 1, count: 16))
    verify.bytes(2, Data(repeating: 2, count: 32))
    return account(26) { $0.message(31, verify) }
}

func loginConfirm(_ result: Bool?) -> Data {
    var confirm = PBWriter()
    if let result { confirm.bool(1, result) }
    confirm.varint(2, 0xFF)
    return account(27) { $0.message(33, confirm) }
}

func classify(_ command: Data, keysDerived: Bool = false, loggedIn: Bool = false) -> MacLogin.Reply {
    MacLogin.classify(PBMessage(command)!, keysDerived: keysDerived, loggedIn: loggedIn)
}

check("the band's random and proof go on to step 3", classify(loginChallenge()) == .challenge)
check("NO_BOUND at step 1 is its own error, not a wrong key", classify(bandError(26, 4)) == .failed(.notBound))
check("NO_BOUND at step 3", classify(bandError(27, 4), keysDerived: true) == .failed(.notBound))
check("another error code keeps its number", classify(bandError(26, 7)) == .failed(.loginRejected(code: 7)))
check("no proof and no error code", classify(account(26)) == .failed(.bandHeldByMiFitness))
check("a proof without the random is no challenge", classify(account(26) { a in
    var verify = PBWriter()
    verify.bytes(2, Data(repeating: 2, count: 32))
    a.message(31, verify)
}) == .failed(.bandHeldByMiFitness))
check("confirm_result true", classify(loginConfirm(true), keysDerived: true) == .confirmed(explicit: true))
check("confirm_result false is a refusal", classify(loginConfirm(false), keysDerived: true) == .failed(.loginRejected(code: nil)))
check("a reply without a result is accepted, and marked", classify(account(27), keysDerived: true) == .confirmed(explicit: false))
check("a confirmation without its result field", classify(loginConfirm(nil), keysDerived: true) == .confirmed(explicit: false))
check("error code 0 is no refusal", classify(bandError(27, 0), keysDerived: true) == .confirmed(explicit: false))
check("a confirmation before the band's proof was checked", classify(loginConfirm(true), keysDerived: false) == .ignored)
check("an error code before the proof still ends the login", classify(bandError(27, 4), keysDerived: false) == .failed(.notBound))
check("a challenge after the login", classify(loginChallenge(), keysDerived: true, loggedIn: true) == .ignored)
check("a confirmation after the login", classify(loginConfirm(true), keysDerived: true, loggedIn: true) == .ignored)
check("a bind reply in a login session", classify(bandInfo(verify: 2, oob: 3)) == .ignored)
check("a battery reply is no login reply", classify(battery, keysDerived: true) == .ignored)

check("battery before the login is not read", !MacLogin.mayProcess(type: 2, loggedIn: false))
check("health before the login is not read", !MacLogin.mayProcess(type: 8, loggedIn: false))
check("a command without a type before the login is not read", !MacLogin.mayProcess(type: 0, loggedIn: false))
check("account commands are read before the login", MacLogin.mayProcess(type: 1, loggedIn: false))
check("battery after the login", MacLogin.mayProcess(type: 2, loggedIn: true))

let macErrors: [BandLink.LinkError] = [.wrongKey, .timeout, .notRead, .connectTimeout, .noKey, .notBound,
                                       .loginRejected(code: 7), .pairingFailed, .pairingInconclusive]
check("every way to fail has its own code", Set(macErrors.map(\.code)).count == macErrors.count)
check("a refusal's code is in its sentence", BandLink.LinkError.loginRejected(code: 9).message.contains("9"))

section("transfer Bluetooth handoff")
do {
    let selected = UUID(), other = UUID()
    let expected = "AABBCCDD5E6F"
    func match(_ id: UUID, _ mac: String?, connectable: Bool = true) -> BandLink.ServerChannel.Match {
        BandLink.ServerChannel.match(selected: selected, expected: expected, found: id, advertised: mac, connectable: connectable)
    }
    check("selected advertisement hides its address", match(selected, nil) == .connect)
    check("selected device must be connectable", match(selected, expected, connectable: false) == .ignore)
    check("another device with same suffix is ignored", match(other, "000000005E6F") == .ignore)
    check("new identifier requires selection", match(other, expected) == .changed)
    check("selected device changed address", match(selected, "000000005E6F") == .changed)
    let removed = NSError(domain: CBErrorDomain, code: 14, userInfo: [NSLocalizedDescriptionKey: bandMAC])
    let failure = BandLink.LinkError.connectionFailure(removed)
    check("removed pairing reported on either callback", failure == .connectFailed(bluetoothCode: 14)
          && BandLink.LinkError.connectionFailure(removed, disconnected: true) == failure)
    check("diagnostic keeps code but no identifiers", failure.message.contains("14") && !failure.message.contains(bandMAC))
    let att = NSError(domain: CBATTErrorDomain, code: 14)
    check("ATT error 14 is not a removed bond", BandLink.LinkError.connectionFailure(att) == .connectFailed(bluetoothCode: nil))
    check("disconnect without a code stays a disconnect", BandLink.LinkError.connectionFailure(nil, disconnected: true) == .disconnected)
}

section("watch face model and frame acknowledgements")
do {
    func modelReply(_ model: String, product: String = "", error: UInt64 = 0) -> PBMessage {
        var device = PBWriter(), system = PBWriter(), reply = PBWriter()
        device.string(1, bandSerial)
        device.string(4, model)
        device.string(5, product)
        system.message(3, device)
        reply.varint(1, 2)
        reply.varint(2, 2)
        reply.message(4, system)
        reply.varint(100, error)
        return PBMessage(reply.data)!
    }
    let face = PixelFace.plus.install
    var session = WatchFaceSession()
    check("no transfer before model response", session.receive(PBMessage(MiAuth.systemGet(78))!, face: face) == nil)
    for wrong in [modelReply("Xiaomi Smart Band 10"), modelReply("M2552B1X"), modelReply(""),
                  modelReply("M2552B1", error: 1), modelReply("Another watch", product: "p67gl")] {
        if case .failed(let reason) = session.receive(wrong, face: face) {
            check("refusal omits the serial", !reason.contains(bandSerial))
        } else { check("unknown or refused model must not send a face", false) }
    }
    check("global product if model is absent", WatchFaceSession.supports(modelReply("", product: "miwear.watch.p67gl")))
    guard case .command(let list) = session.receive(modelReply("M2552B1"), face: face),
          let request = PBMessage(list) else { fatalError("missing watch face list request") }
    check("real package starts with a list, not an upload", request.varints[1] == 4 && request.varints[2, default: 0] == 0)
    check("a command ACK cannot finish an install", session.acknowledge(0) == nil && !session.confirmed)

    func reply(_ type: UInt64, _ subtype: UInt64, _ payload: PBWriter) -> PBMessage {
        var message = PBWriter()
        message.varint(1, type)
        message.varint(2, subtype)
        message.message(type == 4 ? 6 : 24, payload)
        return PBMessage(message.data)!
    }
    var installed = PBWriter(), prepared = PBWriter()
    installed.message(1, PBWriter())
    prepared.varint(5, 0)
    _ = session.receive(reply(4, 0, installed), face: face)
    _ = session.receive(reply(4, 4, prepared), face: face)
    let package = face.package
    var ack = PBWriter(), mass = PBWriter()
    ack.bytes(1, Data(Insecure.MD5.hash(data: package)))
    ack.varint(2, 0)
    ack.varint(5, 1024)
    mass.message(2, ack)
    var next = session.receive(reply(22, 0, mass), face: face)
    var sequence: UInt8 = 255
    var received = Data()
    var ignoredWrongACKs = true
    while case .upload(let payload) = next {
        session.sending(.upload(payload), sequence: sequence)
        received.append(payload.dropFirst(6))
        let before = session.progress
        if session.acknowledge(sequence &- 1) != nil || session.progress != before { ignoredWrongACKs = false }
        next = session.acknowledge(sequence)
        sequence &+= 1
    }
    check("stale ACKs never advance the file across sequence rollover", ignoredWrongACKs && received.count == package.count + 26)
    check("file on the wire matches the selected design", received.dropFirst(22).dropLast(4).elementsEqual(package))
    check("all parts acknowledged is not installation", session.progress == 1 && !session.confirmed && session.timeout == 120)
    var result = PBWriter(), outcome = PBWriter(), switched = PBWriter()
    result.string(1, face.id)
    result.varint(2, 2)
    outcome.message(7, result)
    switched.bool(4, true)
    _ = session.receive(reply(4, 5, outcome), face: face)
    _ = session.receive(reply(4, 1, switched), face: face)
    check("the switch still needs active readback", !session.confirmed)
    var item = PBWriter(), faces = PBWriter(), report = PBWriter()
    item.string(1, face.id)
    item.bool(3, true)
    faces.message(1, item)
    report.message(1, faces)
    check("the band confirms the requested face", session.receive(reply(4, 0, report), face: face) == .done && session.confirmed)
}

// MARK: - Probe

section("probe")

do {
    let s = Scenario(.probe)
    check("nothing is read before step 1 is out", s.bind.receive(bandInfo(verify: 2, oob: 3)) == nil && !s.bind.isUnderway)
    s.take(s.bind.start())
    check("step 1 and nothing else", s.ids == [[17]])
    check("waits 15 s for the answer", s.last?.wait == 15)
    check("a second session start writes nothing", s.bind.start() == nil)
    check("a battery reply is not an answer", s.bind.receive(battery) == nil && s.bind.isUnderway)
    s.take(s.bind.receive(bandInfo(verify: 2, oob: 3)))
    check("local mode with the button: answered", s.bind.outcome == .complete)
    check("the probe never writes step 3", s.ids == [[17], []])
    check("says local mode and the button", s.last.map { $0.status.contains("APP_LOCAL") && $0.status.contains("BUTTON_CONFIRM") } ?? false)
    check("no key from a probe", s.bounds.isEmpty)
    check("over: a later reply is not read", s.bind.receive(bandVerify(appPublicKey: bandKey.publicKey.rawRepresentation)) == nil)
    check("over: no second end", s.bind.timedOut() == nil && s.bind.cancelled() == nil && s.bind.interrupted(by: .disconnected) == nil)
}

do {
    let bound = Scenario(.probe).run(through: 1)
    bound.take(bound.bind.receive(bandError(17, 1)))
    check("HAVE_BOUND is an answer", bound.bind.outcome == .complete && bound.ids == [[17], []])
    check("HAVE_BOUND is named", bound.last?.status.contains("HAVE_BOUND") ?? false)

    let server = Scenario(.probe).run(through: 1)
    server.take(server.bind.receive(bandInfo(verify: 1, oob: 0)))
    check("SERVER_PSK is an answer", server.bind.outcome == .complete && server.last?.status.contains("SERVER_PSK") == true)

    let serverError = Scenario(.probe).run(through: 1)
    serverError.take(serverError.bind.receive(bandError(17, 5)))
    check("SERVER_ERROR is reported as itself, not as SERVER_PSK", serverError.bind.outcome == .complete
          && serverError.last.map { $0.status.contains("SERVER_ERROR") && !$0.status.contains("SERVER_PSK") } == true)

    let silent = Scenario(.probe).run(through: 1)
    silent.take(silent.bind.timedOut())
    check("no answer is inconclusive, not a refusal", isInconclusive(silent))

    let odd = Scenario(.probe).run(through: 1)
    odd.take(odd.bind.receive(account(17) { $0.string(4, "x") }))
    check("an answer that is not understood is inconclusive", isInconclusive(odd))

    let dropped = Scenario(.probe).run(through: 1)
    dropped.take(dropped.bind.interrupted(by: .disconnected))
    check("a lost connection keeps its error", dropped.bind.outcome == .failed(.disconnected))
    check("a lost connection is inconclusive in words", dropped.last?.status.hasPrefix("Inconclusive") ?? false)
}

// MARK: - Pairing

section("pairing, button on the band")

do {
    let s = Scenario(.pair)
    s.bind.expectedAddress = "000000005E6F"
    s.take(s.bind.start())
    s.take(s.bind.receive(bandInfo(verify: 2, oob: 3)))
    check("wrong QR address stops before local key exchange", s.ids == [[17], []] && s.bind.outcome == .failed(.pairingFailed))
}

do {
    let s = Scenario(.pair)
    s.take(s.bind.start())
    s.take(s.bind.receive(bandInfo(verify: 2, oob: 3)))
    check("step 3 after local mode was offered", s.ids == [[17], [18]])
    check("asks for the button", s.last?.status.contains("Confirm the pairing on the band") ?? false)
    check("waits 30 s for step 4 with a button", s.last?.wait == 30)
    s.take(s.bind.receive(bandVerify(appPublicKey: s.appPublicKey)))
    check("step 5 after the band's proof", s.ids.last == [19])
    check("the Mac's proof is HMAC(secret, its random)", s.appSign == hmac(bandSecret(s.appPublicKey), s.appRandom), hexString(s.appSign))
    check("waits 30 s for step 6 with a button", s.last?.wait == 30)
    s.take(s.bind.receive(bandConfirm(true)))
    check("step 7 after the band confirmed", s.ids.last == [25] && s.last?.wait == 15)
    check("no key before step 8", s.bounds.isEmpty && s.bind.outcome == nil)
    s.take(s.bind.receive(bandError(25, 0)))
    let block = bandBlock(appPublicKey: s.appPublicKey, appRandom: s.appRandom)
    check("bound at step 8", s.bind.outcome == .complete && s.bounds.count == 1 && s.last?.writes.isEmpty == true)
    check("the key is bytes 40..56 of the band's block", s.bounds.first?.authKey == block.subdata(in: 40..<56), hexString(s.bounds.first?.authKey ?? Data()))
    check("the app device id comes back with the key", s.bounds.first?.appDeviceID == "mac-device-1")
    check("a repeated step 8 gives no second key", s.bind.receive(bandError(25, 0)) == nil)

    let secrets = [bandMAC, bandSerial, bandDID, hexString(block.subdata(in: 40..<56)), hexString(s.appPublicKey)]
    check("no status carries an identifier or the key", !s.statuses.contains { status in
        secrets.contains { status.localizedCaseInsensitiveContains($0) }
    })
}

do {
    let s = Scenario(.pair).run(through: 4)
    s.take(s.bind.receive(account(25)))
    check("step 8 without an error code is bound too", s.bind.outcome == .complete && s.bounds.count == 1)

    let plain = Scenario(.pair).run(through: 3, oob: 0)
    check("without a button: 20 s for step 4, 15 s for step 6", plain.outputs.dropFirst().map(\.wait) == [20, 15])
}

section("pairing, code")

do {
    let s = Scenario(.pair, code: "123456").run(through: 4, oob: 2, bandCode: "123456")
    s.take(s.bind.receive(bandError(25, 0)))
    check("the code is in both proofs", s.bind.outcome == .complete
          && s.appSign == hmac(bandSecret(s.appPublicKey), s.appRandom + Data("123456".utf8)))
    check("a code waits 30 s for steps 4 and 6", s.outputs[1].wait == 30 && s.outputs[2].wait == 30)

    let none = Scenario(.pair).run(through: 2, oob: 2)
    check("says that no code was entered", none.last?.status.contains("none was entered") ?? false)
    none.take(none.bind.receive(bandVerify(appPublicKey: none.appPublicKey, code: "123456")))
    check("a band that used a code: not paired", none.bind.outcome == .failed(.pairingFailed) && none.bounds.isEmpty)
    check("the band is told about the wrong proof (id 19, code 7)", none.last?.writes == [account(19) { $0.varint(3, 7) }])
    check("points at the code", none.last?.status.contains("code") ?? false)
}

section("pairing, refusals")

do {
    func refused(_ name: String, through sent: Int, _ reply: Data, writes: Int = 0) {
        let s = Scenario(.pair).run(through: sent)
        let before = s.outputs.count
        s.take(s.bind.receive(reply))
        check(name, s.outputs.count == before + 1 && s.bind.outcome == .failed(.pairingFailed) && s.bounds.isEmpty
              && s.last?.writes.count == writes && s.last?.wait == nil, s.last?.status ?? "no output")
    }
    refused("SERVER_PSK stops after step 2", through: 1, bandInfo(verify: 1, oob: 0))
    refused("an unknown verify mode", through: 1, bandInfo(verify: 3, oob: 0))
    refused("numeric comparison", through: 1, bandInfo(verify: 2, oob: 1))
    refused("HAVE_BOUND", through: 1, bandError(17, 1))
    refused("declined on the band", through: 3, bandConfirm(false))
    refused("CANCEL from the band", through: 3, bandError(19, 6))
    refused("CANCEL while the band's proof is awaited", through: 2, bandError(18, 6))
    refused("STATE_NOT_MATCH", through: 2, bandError(18, 8))
    refused("an error code at step 8 is not bound", through: 4, bandError(25, 3))

    let wrong = Scenario(.pair).run(through: 2)
    wrong.take(wrong.bind.receive(bandVerify(appPublicKey: bandKey.publicKey.rawRepresentation)))
    check("a proof made for another key", wrong.bind.outcome == .failed(.pairingFailed) && wrong.ids.last == [19])

    check("an invalid config starts nothing", MacBind(mode: .pair, config: MiBind.Config(userID: "", appDeviceID: "a", deviceName: "")) == nil)
}

section("pairing, ends without the band's word")

do {
    func ended(_ name: String, through sent: Int, _ end: (inout MacBind) -> MacBind.Output?, _ want: BandLink.Outcome) -> Scenario {
        let s = Scenario(.pair)
        if sent > 0 { s.run(through: sent) }
        s.take(end(&s.bind))
        check(name, s.bind.outcome == want && s.bounds.isEmpty && s.last?.writes.isEmpty == true && s.last?.wait == nil,
              "\(String(describing: s.bind.outcome)) \(s.last?.status ?? "no output")")
        return s
    }
    _ = ended("no answer to step 1", through: 1, { $0.timedOut() }, .failed(.pairingFailed))
    _ = ended("no answer to step 3", through: 2, { $0.timedOut() }, .failed(.pairingFailed))
    check("no answer to step 5 is inconclusive", isInconclusive(ended("after step 5", through: 3, { $0.timedOut() }, .failed(.pairingInconclusive))))
    let late = ended("a lost connection after step 7", through: 4, { $0.interrupted(by: .disconnected) }, .failed(.pairingInconclusive))
    check("after step 7 is inconclusive in words", isInconclusive(late))
    check("a late step 8 gives no key", late.bind.receive(bandError(25, 0)) == nil && late.bounds.isEmpty)

    _ = ended("a lost connection before step 5 keeps its error", through: 2, { $0.interrupted(by: .disconnected) }, .failed(.disconnected))
    _ = ended("a stop before step 5 writes nothing", through: 2, { $0.cancelled() }, .failed(.notRead))
    check("a stop after step 5 is inconclusive", isInconclusive(ended("stop after step 5", through: 3, { $0.cancelled() }, .failed(.pairingInconclusive))))
    _ = ended("a stop before the connection", through: 0, { $0.cancelled() }, .failed(.notRead))
    let unreached = ended("no connection", through: 0, { $0.interrupted(by: .connectTimeout) }, .failed(.connectTimeout))
    check("no connection: says why", unreached.last?.status.contains(BandLink.LinkError.connectTimeout.message) ?? false)
    check("no connection: no wait of the bind ran", Scenario(.pair).bind.timedOut() == nil)
    _ = ended("the older channel", through: 0, { $0.unsupportedChannel() }, .failed(.channelUnavailable))

    let done = Scenario(.pair).run(through: 1)
    done.take(done.bind.timedOut())
    check("one end only", done.bind.timedOut() == nil && done.bind.cancelled() == nil
          && done.bind.interrupted(by: .disconnected) == nil && done.bind.unsupportedChannel() == nil
          && done.bind.receive(bandInfo(verify: 2, oob: 3)) == nil && done.bind.outcome == .failed(.pairingFailed))
    check("the bind's waits apply only while it runs", !Scenario(.pair).bind.isUnderway && Scenario(.pair).run(through: 2).bind.isUnderway && !done.bind.isUnderway)
}

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
