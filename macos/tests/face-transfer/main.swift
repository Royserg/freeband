// MiWatchFace without a band: every command and every part against vectors that reference.py
// builds on its own (docs/WATCH-FACES.md), then the paths that end without success.
//
//   cd macos/tests/face-transfer && F=../../../ios/Freeband && python3 reference.py > /tmp/face-vectors.txt \
//     && swiftc -swift-version 5 $F/Band/MiProtocol.swift $F/Band/MiWatchFace.swift main.swift -o /tmp/facetransfer \
//     && /tmp/facetransfer /tmp/face-vectors.txt
//
// The band's answers of the main paths come from the reference too. The answers of the other paths
// are built here with PBWriter: they are inputs, and what they must lead to is written out by hand.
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

func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

func bytes(_ hex: Substring) -> Data {
    var out = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        out.append(UInt8(hex[index..<next], radix: 16)!)
        index = next
    }
    return out
}

// MARK: - Vectors

guard CommandLine.arguments.count == 2,
      let text = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8) else {
    print("usage: facetransfer <output of reference.py>")
    exit(2)
}
var vectors: [String: [Data]] = [:]
for line in text.split(separator: "\n") {
    let words = line.split(separator: " ", maxSplits: 1)
    vectors[String(words[0])] = words.count == 2 ? words[1].split(separator: ",").map(bytes) : []
}

func vector(_ name: String) -> Data {
    guard let value = vectors[name]?.first else {
        print("the reference has no \(name)")
        exit(2)
    }
    return value
}

func band(_ name: String) -> PBMessage { PBMessage(vector("band." + name))! }

let faceID = String(decoding: vector("id"), as: UTF8.self)
let otherID = String(decoding: vector("other"), as: UTF8.self)
let package = vector("package")
/// The MD5 of the file as the reference wrote it into the upload buffer (section 5.1).
let digest = vector("buffer").subdata(in: 2..<18)

// MARK: - The band's other answers

func answer(_ type: UInt64, _ subtype: UInt64, _ field: Int = 0, _ build: (inout PBWriter) -> Void = { _ in }) -> PBMessage {
    var payload = PBWriter()
    build(&payload)
    var command = PBWriter()
    command.varint(1, type)
    command.varint(2, subtype)
    if field != 0 { command.message(field, payload) }
    return PBMessage(command.data)!
}

func errorStatus(_ type: UInt64, _ subtype: UInt64, _ status: UInt64) -> PBMessage {
    var command = PBWriter()
    command.varint(1, type)
    command.varint(2, subtype)
    command.varint(100, status)
    return PBMessage(command.data)!
}

func prepareStatus(_ status: UInt64) -> PBMessage { answer(4, 4, 6) { $0.varint(5, status) } }

func prepareReply(id: String? = faceID, status: UInt64 = 0, mode: UInt64? = nil, length: UInt64? = nil) -> PBMessage {
    answer(4, 4, 6) { face in
        var reply = PBWriter()
        if let id { reply.string(1, id) }
        reply.varint(2, status)
        if let mode { reply.varint(3, mode) }
        if let length { reply.varint(4, length) }
        face.message(9, reply)
    }
}

func opened(md5: Data? = digest, status: UInt64? = 0, mode: UInt64? = nil, kept: UInt64? = nil, length: UInt64? = nil) -> PBMessage {
    answer(22, 0, 24) { upload in
        var ack = PBWriter()
        if let md5 { ack.bytes(1, md5) }
        if let status { ack.varint(2, status) }
        if let mode { ack.varint(3, mode) }
        if let kept { ack.varint(4, kept) }
        if let length { ack.varint(5, length) }
        upload.message(2, ack)
    }
}

func result(id: String? = faceID, code: UInt64? = 2) -> PBMessage {
    answer(4, 5, 6) { face in
        var result = PBWriter()
        if let id { result.string(1, id) }
        if let code { result.varint(2, code) }
        face.message(7, result)
    }
}

func setAnswer(_ success: UInt64?) -> PBMessage {
    success.map { value in answer(4, 1, 6) { $0.varint(4, value) } } ?? answer(4, 1)
}

func list(_ faces: [(id: String, active: Bool)]) -> PBMessage {
    answer(4, 0, 6) { face in
        var list = PBWriter()
        for entry in faces {
            var item = PBWriter()
            item.string(1, entry.id)
            item.string(2, "Face")
            item.bool(3, entry.active)
            list.message(1, item)
        }
        face.message(1, list)
    }
}

// MARK: - Steps

func command(_ action: MiWatchFace.Action?) -> Data? {
    if case .command(let data)? = action { return data }
    return nil
}

func part(_ action: MiWatchFace.Action?) -> Data? {
    if case .upload(let data)? = action { return data }
    return nil
}

/// `face` is read when the function runs, so after the call that produced `action` changed it.
func failedWith(_ face: @autoclosure () -> MiWatchFace, _ action: MiWatchFace.Action?, _ reason: MiWatchFace.Failure) -> Bool {
    guard case .failed(let text)? = action else { return false }
    let face = face()
    return face.stage == .failed && face.failure == reason && text == reason.message && !text.isEmpty
}

func describe(_ action: MiWatchFace.Action?) -> String {
    switch action {
    case nil: return "nil"
    case .command(let data)?: return "command \(hex(data))"
    case .upload(let data)?: return "upload \(data.count) bytes"
    case .done?: return "done"
    case .failed(let text)?: return "failed: \(text)"
    }
}

/// A machine that sent 4/0.
func checking() -> MiWatchFace {
    var face = MiWatchFace(id: faceID, package: package)
    _ = face.start()
    return face
}

/// A machine that sent 4/0 and got a list without the face: it waits for the 4/4 answer.
func preparing(_ file: Data = package, id: String = faceID) -> MiWatchFace {
    var face = MiWatchFace(id: id, package: file)
    _ = face.start()
    _ = face.receive(band("list.absent"))
    return face
}

/// A machine that waits for the 22/0 answer.
func opening(_ prepare: PBMessage = band("prepare.status"), _ file: Data = package) -> MiWatchFace {
    var face = preparing(file)
    _ = face.receive(prepare)
    return face
}

/// Sends every part after `first`, acknowledging each but the last one; returns all of them.
func upload(_ face: inout MiWatchFace, from first: MiWatchFace.Action?) -> [Data] {
    var sent: [Data] = []
    var next = first
    while let data = part(next) {
        sent.append(data)
        guard let total = sent.first.map({ Int($0[2]) | Int($0[3]) << 8 }), sent.count < total else { break }
        next = face.acknowledged()
    }
    return sent
}

/// A machine whose last part is on its way.
func uploading(_ open: PBMessage = band("open.4096")) -> MiWatchFace {
    var face = opening()
    let first = face.receive(open)
    _ = upload(&face, from: first)
    return face
}

/// A machine that sent 4/1 after an install.
func activating() -> MiWatchFace {
    var face = uploading()
    _ = face.acknowledged()
    _ = face.receive(band("result"))
    return face
}

/// A machine that sent the second 4/0.
func verifying() -> MiWatchFace {
    var face = activating()
    _ = face.receive(band("set"))
    return face
}

// MARK: - Checks

section("install, then activate")
do {
    var face = MiWatchFace(id: faceID, package: package)
    check("nothing before the start", face.stage == .idle && face.progress == 0 && face.acknowledged() == nil
          && face.receive(band("list.absent")) == nil)
    check("4/0 first", command(face.start()) == vector("list") && face.stage == .checking)
    let prepare = face.receive(band("list.absent"))
    check("4/4 with id, size and the file's version", command(prepare) == vector("prepare") && face.stage == .preparing, describe(prepare))
    let open = face.receive(band("prepare.status"))
    check("22/0 with type 16, MD5 and size", command(open) == vector("open") && face.stage == .opening, describe(open))

    let expected = vectors["parts.4096"]!
    var next = face.receive(band("open.4096"))
    var sent: [Data] = []
    var steps: [Double] = []
    while let data = part(next) {
        sent.append(data)
        check("part \(sent.count) waits for its ACK", face.stage == .uploading)
        next = face.acknowledged()
        steps.append(face.progress)
    }
    check("every part, byte for byte", sent == expected && expected.count == 2, "\(sent.count) parts")
    check("progress follows the ACKs", steps == [0.5, 1.0], "\(steps)")
    check("after the last ACK: nothing to send, waits for 4/5", next == nil && face.stage == .installing)
    check("a further ACK changes nothing", face.acknowledged() == nil && face.stage == .installing)
    check("no success from the upload alone", face.receive(band("list.active")) == nil && face.receive(band("set")) == nil
          && face.stage == .installing)

    let set = face.receive(band("result"))
    check("4/5 success, then 4/1", command(set) == vector("set") && face.stage == .activating, describe(set))
    check("a list before the 4/1 answer is not the read-back", face.receive(band("list.active")) == nil && face.stage == .activating)
    let readback = face.receive(band("set"))
    check("4/1 answered, then 4/0 again", command(readback) == vector("list") && face.stage == .verifying, describe(readback))
    check("done only with the face listed as active", face.receive(band("list.active")) == .done && face.stage == .done
          && face.progress == 1 && face.failure == nil)
    check("nothing after the end", face.receive(band("list.absent")) == nil && face.acknowledged() == nil && face.stage == .done)
    if case .failed = face.start() { check("a second start does not run again", face.stage == .done) } else { check("a second start fails", false) }
}

section("slice length")
do {
    func parts(_ prepare: PBMessage, _ open: PBMessage) -> [Data] {
        var face = opening(prepare)
        let first = face.receive(open)
        return upload(&face, from: first)
    }
    check("the upload answer's length", parts(band("prepare.status"), band("open.4096")) == vectors["parts.4096"]!)
    check("else the prepare reply's hint", parts(band("prepare.reply"), band("open.bare")) == vectors["parts.300"]!)
    check("the upload answer wins over the hint", parts(band("prepare.reply"), band("open.4096")) == vectors["parts.4096"]!)
    check("a length of 0 counts as none", parts(prepareReply(length: 0), opened(length: 0)) == vectors["parts.2048"]!)
    check("else 2048", parts(band("prepare.status"), band("open.bare")) == vectors["parts.2048"]!)
    check("a short length gives many parts", parts(band("prepare.status"), opened(length: 64)) == vectors["parts.64"]!
          && vectors["parts.64"]!.count == 87)

    let buffer = vector("buffer")
    for length: UInt64 in [7, 8, 64, 300, 2048, 5032, 0xFC00] {
        let sent = parts(band("prepare.status"), opened(length: length))
        let whole = sent.reduce(Data()) { $0 + $1.dropFirst(6) }
        let headers = sent.enumerated().allSatisfy { index, data in
            data.count <= Int(length) && data.prefix(2) == Data([2, 1])
                && Int(data[2]) | Int(data[3]) << 8 == sent.count && Int(data[4]) | Int(data[5]) << 8 == index + 1
        }
        check("length \(length): the parts join to the buffer", whole == buffer && headers, "\(sent.count) parts")
    }

    for length: UInt64 in [1, 6, 0xFC01, 1 << 32] {
        var face = opening()
        check("length \(length) is refused", failedWith(face, face.receive(opened(length: length)), .transferMode))
    }
    var large = package
    large.append(Data(count: 70_000))
    var face = opening(band("prepare.status"), large)
    let md5 = Data(Insecure.MD5.hash(data: large))
    check("more than 65535 parts is refused", failedWith(face, face.receive(opened(md5: md5, length: 7)), .transferMode))
}

section("already on the band")
do {
    var face = MiWatchFace(id: faceID, package: package)
    _ = face.start()
    let set = face.receive(band("list.present"))
    check("listed: 4/1, no upload", command(set) == vector("set") && face.stage == .activating, describe(set))
    check("the answers of an install are not awaited", face.receive(band("prepare.status")) == nil && face.receive(band("open.4096")) == nil
          && face.receive(band("result")) == nil && face.acknowledged() == nil)
    check("then the read-back", command(face.receive(band("set"))) == vector("list"))
    check("done, no part was sent", face.receive(band("list.active")) == .done && face.progress == 1)

    var active = MiWatchFace(id: faceID, package: package)
    _ = active.start()
    check("listed and active: done, nothing written", active.receive(band("list.active")) == .done && active.stage == .done)

    var duplicate = preparing()
    check("4/4 says the band has it: 4/1", command(duplicate.receive(prepareStatus(2))) == vector("set") && duplicate.stage == .activating)
    _ = duplicate.receive(band("set"))
    check("and the read-back still decides", failedWith(duplicate, duplicate.receive(band("list.absent")), .notListed))

    var twice = MiWatchFace(id: faceID, package: package)
    _ = twice.start()
    check("an id listed twice, once active", twice.receive(list([(faceID, false), (faceID, true)])) == .done)
    var prefix = MiWatchFace(id: faceID, package: package)
    _ = prefix.start()
    check("another id that starts the same is not this face",
          command(prefix.receive(list([(faceID + "0", true), (String(faceID.dropLast()), true)]))) == vector("prepare"))
    var empty = MiWatchFace(id: faceID, package: package)
    _ = empty.start()
    check("a list without faces", command(empty.receive(answer(4, 0))) == vector("prepare"))
}

section("another id or file")
do {
    var face = preparing()
    check("a prepare reply for another id", failedWith(face, face.receive(prepareReply(id: otherID)), .otherTransfer))
    face = preparing()
    check("a prepare reply without an id is taken", command(face.receive(prepareReply(id: nil))) == vector("open"))
    face = opening()
    check("an upload answer for another file", failedWith(face, face.receive(opened(md5: Data(repeating: 0xAB, count: 16))), .otherTransfer))
    face = opening()
    check("an upload answer with a shorter digest", failedWith(face, face.receive(opened(md5: digest.prefix(15))), .otherTransfer))
    face = opening()
    check("an upload answer without a digest", failedWith(face, face.receive(opened(md5: nil)), .unreadable("22/0")))
    face = uploading()
    _ = face.acknowledged()
    check("an install result for another id", failedWith(face, face.receive(result(id: otherID)), .otherTransfer))
    face = uploading()
    _ = face.acknowledged()
    check("an install result without an id", failedWith(face, face.receive(result(id: nil)), .unreadable("4/5")))
}

section("the band says no")
do {
    let statuses: [(UInt64, MiWatchFace.Failure)] = [
        (1, .busy), (3, .noRoom), (4, .lowBattery), (5, .newerInstalled), (6, .notSupported), (7, .tooManyFaces),
        (8, .notReady(8)), (255, .notReady(255)), (77, .notReady(77)),
    ]
    for (status, reason) in statuses {
        var face = preparing()
        check("4/4 status \(status)", failedWith(face, face.receive(prepareStatus(status)), reason))
        face = preparing()
        check("4/4 reply status \(status)", failedWith(face, face.receive(prepareReply(status: status, length: 4096)), reason))
        face = opening()
        check("22/0 status \(status)", failedWith(face, face.receive(opened(status: status, length: 4096)), reason))
    }
    var face = opening()
    check("22/0 status 2", failedWith(face, face.receive(opened(status: 2)), .notReady(2)))
    face = opening()
    check("22/0 without a status", failedWith(face, face.receive(opened(status: nil)), .unreadable("22/0")))
    face = opening()
    check("the band kept part of an earlier transfer", failedWith(face, face.receive(opened(kept: 1024, length: 4096)), .interrupted))
    face = opening()
    check("the band wants compression", failedWith(face, face.receive(opened(mode: 1, length: 4096)), .transferMode))
    face = preparing()
    check("the prepare reply wants compression", failedWith(face, face.receive(prepareReply(mode: 1)), .transferMode))
    face = preparing()
    check("a 4/4 answer without a status", failedWith(face, face.receive(answer(4, 4, 6) { $0.varint(4, 1) }), .unreadable("4/4")))
    face = preparing()
    check("a 4/4 answer without a payload", failedWith(face, face.receive(answer(4, 4)), .unreadable("4/4")))

    for (code, reason) in [(0, .invalidFile), (1, .installFailed), (4, .unreadable("4/5"))] as [(UInt64, MiWatchFace.Failure)] {
        face = uploading()
        _ = face.acknowledged()
        check("install result \(code)", failedWith(face, face.receive(result(code: code)), reason))
    }
    face = uploading()
    _ = face.acknowledged()
    check("an install result without a code", failedWith(face, face.receive(result(code: nil)), .unreadable("4/5")))
    face = opening()
    let first = face.receive(band("open.4096"))
    check("a failed install while parts remain", part(first) != nil && failedWith(face, face.receive(result(code: 0)), .invalidFile))

    face = activating()
    check("4/1 not done", failedWith(face, face.receive(setAnswer(0)), .notSwitched))
    face = activating()
    check("4/1 answered without the field: the read-back decides", command(face.receive(setAnswer(nil))) == vector("list"))
    face = verifying()
    check("read-back: not listed", failedWith(face, face.receive(band("list.absent")), .notListed))
    face = verifying()
    check("read-back: listed, not active", failedWith(face, face.receive(band("list.present")), .notActive))
    face = verifying()
    check("read-back: no list", failedWith(face, face.receive(answer(4, 0)), .notListed))

    let stages: [(String, UInt64, UInt64, () -> MiWatchFace)] = [
        ("4/0", 4, 0, { checking() }),
        ("4/4", 4, 4, { preparing() }), ("22/0", 22, 0, { opening() }), ("4/5", 4, 5, { uploading() }),
        ("4/1", 4, 1, { activating() }), ("4/0", 4, 0, { verifying() }),
    ]
    for (name, type, subtype, make) in stages {
        var face = make()
        check("an error status in \(name) at \(face.stage)", failedWith(face, face.receive(errorStatus(type, subtype, 3)), .refused(name, 3)))
        face = make()
        let action = face.receive(errorStatus(type, subtype, 0))
        var refused = false
        if case .refused? = face.failure { refused = true }
        check("status 0 in \(name) at \(make().stage) is no error", action != nil && !refused, describe(action))
    }
}

section("order")
do {
    var face = uploading()
    let set = face.receive(band("result"))
    check("4/5 before the last ACK counts", command(set) == vector("set") && face.stage == .activating && face.progress == 1)
    check("the late ACK is ignored", face.acknowledged() == nil && face.stage == .activating)

    face = opening()
    _ = face.receive(opened(length: 64))
    check("a success before the last part was given out", failedWith(face, face.receive(band("result")), .unreadable("4/5")))

    face = opening()
    let first = face.receive(opened(length: 64))
    let second = face.acknowledged()
    check("one part per ACK, in order", part(first) == vectors["parts.64"]![0] && part(second) == vectors["parts.64"]![1])

    let others = [answer(2, 1), answer(8, 47, 10) { $0.varint(1, 1) }, answer(4, 2, 6) { $0.varint(4, 1) }, answer(22, 1),
                  answer(4, 12), PBMessage(Data())!]
    let waiting: [(String, () -> MiWatchFace, [String])] = [
        ("checking", { checking() }, ["prepare.status", "open.4096", "result", "set"]),
        ("preparing", { preparing() }, ["list.active", "open.4096", "result", "set"]),
        ("opening", { opening() }, ["list.active", "prepare.status", "result", "set"]),
        ("uploading", { var f = opening(); _ = f.receive(opened(length: 64)); return f }, ["list.active", "prepare.status", "open.4096", "set"]),
        ("activating", { activating() }, ["list.active", "prepare.status", "open.4096", "result"]),
        ("verifying", { verifying() }, ["prepare.status", "open.4096", "result", "set"]),
    ]
    for (name, make, answers) in waiting {
        var face = make()
        let stage = face.stage
        let ignored = others.allSatisfy { face.receive($0) == nil } && answers.allSatisfy { face.receive(band($0)) == nil }
        check("\(name): other messages are ignored", ignored && face.stage == stage && face.failure == nil)
        if name != "uploading" { check("\(name): an ACK is ignored", face.acknowledged() == nil && face.stage == stage) }
    }

    var ended = preparing()
    _ = ended.receive(prepareStatus(1))
    check("nothing after a failure", ended.receive(band("prepare.status")) == nil && ended.acknowledged() == nil && ended.failure == .busy)
    if case .failed = ended.start() { check("a start after a failure keeps its reason", ended.failure == .busy) } else { check("a start after a failure fails", false) }
    var running = preparing()
    check("a second start ends a running transfer", failedWith(running, running.start(), .file("state")) && running.receive(band("prepare.status")) == nil)
}

section("what is not sent")
do {
    func refused(_ id: String, _ file: Data, _ reason: String) -> Bool {
        var face = MiWatchFace(id: id, package: file)
        return failedWith(face, face.start(), .file(reason)) && face.receive(band("list.absent")) == nil
    }
    check("no id", refused("", package, "id"))
    check("an id with other characters", refused("12345-789", package, "id") && refused("1234567é9", package, "id"))
    check("an id longer than the field", refused(String(repeating: "1", count: 25), package, "id"))
    check("a file that names another id", refused(otherID, package, "id"))
    check("a file that names a longer id", refused(String(faceID.dropLast()), package, "id") && refused(String(faceID.dropFirst()), package, "id"))
    check("no file", refused(faceID, Data(), "size"))
    check("a file shorter than its header", refused(faceID, package.prefix(57), "size"))
    check("a file above the limit", refused(faceID, package + Data(count: MiWatchFace.maxPackageSize), "size"))
    var other = package
    other[2] = 0x35
    check("not a face file", refused(faceID, other, "format"))
    var zip = package
    zip.replaceSubrange(0..<4, with: Data("PK\u{3}\u{4}".utf8))
    check("a zip package", refused(faceID, zip, "format"))

    var short = MiWatchFace(id: faceID, package: package.prefix(58))
    check("the shortest file starts", command(short.start()) == vector("list"))

    let padded = Data([0xEE, 0xEE, 0xEE]) + package + Data([0xEE])
    var face = opening(band("prepare.status"), padded[3..<(3 + package.count)])
    let first = face.receive(band("open.4096"))
    check("a file given as a slice of other data", upload(&face, from: first) == vectors["parts.4096"]!)
}

section("no trap")
do {
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    func random() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }
    let makers: [() -> MiWatchFace] = [
        { MiWatchFace(id: faceID, package: package) },
        { checking() },
        { preparing() }, { opening() }, { uploading() }, { activating() }, { verifying() },
    ]
    let routes: [(UInt64, UInt64, Int)] = [(4, 0, 6), (4, 4, 6), (22, 0, 24), (4, 5, 6), (4, 1, 6)]
    var runs = 0
    for _ in 0..<4000 {
        var face = makers[Int(random() % UInt64(makers.count))]()
        let route = routes[Int(random() % UInt64(routes.count))]
        var body = Data((0..<Int(random() % 40)).map { _ in UInt8(truncatingIfNeeded: random()) })
        if random() % 3 == 0 {
            // A well-formed nest of the fields the machine reads, with random values.
            var inner = PBWriter()
            for field in [1, 2, 3, 4, 5] where random() % 2 == 0 {
                if random() % 2 == 0 { inner.varint(field, random() << (random() % 32)) } else { inner.bytes(field, body) }
            }
            var outer = PBWriter()
            for field in [1, 2, 5, 7, 9] where random() % 2 == 0 {
                if random() % 3 == 0 { outer.varint(field, random()) } else { outer.message(field, inner) }
            }
            body = outer.data
        }
        var command = PBWriter()
        command.varint(1, route.0)
        command.varint(2, route.1)
        command.bytes(route.2, body)
        guard let message = PBMessage(command.data) else { continue }
        var next = face.receive(message)
        var parts = 0
        while part(next) != nil, parts < 70_000 {
            parts += 1
            next = face.acknowledged()
        }
        runs += 1
    }
    check("random answers at every stage end or are ignored", runs == 4000, "\(runs)")
}

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
