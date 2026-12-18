import CryptoKit
import Foundation

/// Puts one watch face file on a band and makes it the active face, as a state machine without
/// I/O: the caller sends what an `Action` carries and feeds back the band's commands and the
/// transport's acknowledgements. Every layout, rule and source is in docs/WATCH-FACES.md.
///
/// The caller has logged in on the V2 channel, knows the band is the model the file was made for,
/// sends one frame at a time and ends the transfer itself on a NACK, a timeout or a lost link.
struct MiWatchFace: Sendable {
    enum Action: Equatable, Sendable {
        /// A `Command` protobuf, to send encrypted on the command channel.
        case command(Data)
        /// The whole payload of one data frame (`02 01 | total | number | slice`), to send as it is.
        /// Report its ACK with `acknowledged()`.
        case upload(Data)
        /// The band lists the face as the active one.
        case done
        /// The transfer is over; the text is for the user.
        case failed(String)
    }

    /// What the machine waits for. A stage other than `idle`, `done` and `failed` has exactly one
    /// awaited event, so the caller can pick a time limit by stage.
    enum Stage: Equatable, Sendable {
        case idle
        /// Sent 4/0, waits for the installed list.
        case checking
        /// Sent 4/4, waits for the band's prepare answer.
        case preparing
        /// Sent 22/0, waits for the upload answer.
        case opening
        /// A part is on its way, waits for `acknowledged()`.
        case uploading
        /// Every part is acknowledged, waits for the band's install result (4/5).
        case installing
        /// Sent 4/1, waits for its answer.
        case activating
        /// Sent 4/0 again, waits for the list that must show the face as active.
        case verifying
        case done
        case failed
    }

    enum Failure: Equatable, Sendable {
        /// The id or the file can't be sent, or `start()` was called twice. The word is for the log:
        /// `id`, `size`, `format`, `state`.
        case file(String)
        /// An awaited answer (named `type/subtype`) lacks what it must carry, or came out of order.
        case unreadable(String)
        /// An answer (named `type/subtype`) with an error status.
        case refused(String, UInt64)
        /// An answer for another id or another file.
        case otherTransfer
        case busy
        case noRoom
        case lowBattery
        case newerInstalled
        case notSupported
        case tooManyFaces
        /// Any other prepare status of 4/4 or 22/0.
        case notReady(UInt64)
        /// The band kept bytes of an earlier transfer and wants the rest only.
        case interrupted
        /// The band chose a compression mode or a slice length this code does not have.
        case transferMode
        /// Install result 0: the band did not accept the file.
        case invalidFile
        /// Install result 1.
        case installFailed
        /// The band answered 4/1 with `success` 0.
        case notSwitched
        /// The list after the switch does not have the face.
        case notListed
        /// The list after the switch has the face, not active.
        case notActive

        var message: String {
            switch self {
            case .file(let reason):
                return String(localized: "This watch face file can't be used (\(reason)). Update Freeband and try again.")
            case .unreadable(let answer):
                return String(localized: "The band's answer was not understood (\(answer)). Try again.")
            case .refused(let answer, let status):
                return String(localized: "The band refused the request (\(answer), status \(Int(clamping: status))). Try again.")
            case .otherTransfer:
                return String(localized: "The band answered for another transfer. Close Mi Fitness and try again.")
            case .busy:
                return String(localized: "The band is busy. Wait a moment and try again.")
            case .noRoom:
                return String(localized: "The band has no room for this watch face. Delete a watch face on the band and try again.")
            case .lowBattery:
                return String(localized: "The band's battery is too low to install a watch face. Charge the band and try again.")
            case .newerInstalled:
                return String(localized: "The band already has this watch face in the same or a newer version.")
            case .notSupported:
                return String(localized: "This band does not accept this watch face.")
            case .tooManyFaces:
                return String(localized: "The band has as many watch faces as it can keep. Delete one on the band and try again.")
            case .notReady(let status):
                return String(localized: "The band is not ready for the watch face (status \(Int(clamping: status))). Try again.")
            case .interrupted:
                return String(localized: "The band kept part of an earlier transfer, and Freeband can't continue one. Restart the band and try again.")
            case .transferMode:
                return String(localized: "The band asked for a transfer mode Freeband doesn't have.")
            case .invalidFile:
                return String(localized: "The band received the watch face and rejected it as not valid.")
            case .installFailed:
                return String(localized: "The band received the watch face but could not install it. Try again.")
            case .notSwitched:
                return String(localized: "The band did not switch to the watch face. Choose it on the band, or try again.")
            case .notListed:
                return String(localized: "The band does not list the watch face. Try again.")
            case .notActive:
                return String(localized: "The watch face is on the band but is not the active one. Choose it on the band, or try again.")
            }
        }
    }

    /// A limit of this code, not of the protocol.
    static let maxPackageSize = 16 << 20

    private(set) var stage: Stage = .idle
    /// Why the transfer ended, when `stage` is `failed`.
    private(set) var failure: Failure?
    /// The share of the file's parts the band has acknowledged, 0 to 1. It is 1 from the install
    /// result on, and when the transfer is done; a face the band already had goes from 0 to 1 at the end.
    private(set) var progress: Double = 0

    private let id: String
    private var package: Data
    private var digest = Data()
    private var sliceHint: UInt64?
    /// docs/WATCH-FACES.md section 5.1.
    private var buffer = Data()
    private var slice = 0
    private var parts = 0
    private var sent = 0
    private var acked = 0

    init(id: String, package: Data) {
        self.id = id
        self.package = package
    }

    // MARK: Events

    mutating func start() -> Action {
        guard stage == .idle else {
            let again = Failure.file("state")
            return stage == .done || stage == .failed ? .failed(again.message) : fail(again)
        }
        let name = Array(id.utf8)
        guard (1...Self.idField.count).contains(name.count), name.allSatisfy(Self.isLetterOrDigit) else {
            return fail(.file("id"))
        }
        guard package.count >= Self.idField.upperBound, package.count <= Self.maxPackageSize else {
            return fail(.file("size"))
        }
        let header = [UInt8](package.prefix(Self.idField.upperBound))
        guard header.starts(with: Self.magic) else { return fail(.file("format")) }
        guard Self.names(name, in: header[Self.idField]) else { return fail(.file("id")) }
        digest = Data(Insecure.MD5.hash(data: package))
        stage = .checking
        return .command(Self.command(4, 0))
    }

    /// One decrypted `Command` from the band. Nil: not the awaited answer, nothing to do.
    mutating func receive(_ command: PBMessage) -> Action? {
        let type = command.varints[1]
        let subtype = command.varints[2] ?? 0
        switch (stage, type, subtype) {
        case (.checking, 4, 0), (.verifying, 4, 0):
            return refusal(command, "4/0") ?? listed(command)
        case (.preparing, 4, 4):
            return refusal(command, "4/4") ?? prepared(command)
        case (.opening, 22, 0):
            return refusal(command, "22/0") ?? opened(command)
        case (.uploading, 4, 5), (.installing, 4, 5):
            return refusal(command, "4/5") ?? installed(command)
        case (.activating, 4, 1):
            return refusal(command, "4/1") ?? activated(command)
        default:
            return nil
        }
    }

    /// The band acknowledged the frame of the last `.upload`. Nil: nothing to send; after the last
    /// part the machine then waits for the install result (`stage` is `installing`).
    mutating func acknowledged() -> Action? {
        guard stage == .uploading, acked < sent else { return nil }
        acked += 1
        progress = Double(acked) / Double(parts)
        if sent < parts { return nextPart() }
        stage = .installing
        return nil
    }

    // MARK: Answers

    private mutating func refusal(_ command: PBMessage, _ answer: String) -> Action? {
        guard let status = command.varints[100], status != 0 else { return nil }
        return fail(.refused(answer, status))
    }

    private mutating func listed(_ command: PBMessage) -> Action {
        var found = false
        var active = false
        if let face = command.blobs[6] {
            guard let face = PBMessage(face) else { return fail(.unreadable("4/0")) }
            if let list = face.blobs[1] {
                guard let list = PBFields(list) else { return fail(.unreadable("4/0")) }
                let name = Data(id.utf8)
                for field in list.fields where field.number == 1 && field.wire == 2 {
                    guard let item = PBMessage(field.bytes) else { return fail(.unreadable("4/0")) }
                    guard item.blobs[1] == name else { continue }
                    found = true
                    active = active || (item.varints[3] ?? 0) != 0
                }
            }
        }
        if active { return finish() }
        if stage == .verifying { return fail(found ? .notActive : .notListed) }
        return found ? activate() : prepare()
    }

    private mutating func prepared(_ command: PBMessage) -> Action {
        guard let face = command.blobs[6].flatMap(PBMessage.init) else { return fail(.unreadable("4/4")) }
        let status: UInt64
        var mode: UInt64 = 0
        if let reply = face.blobs[9] {
            guard let reply = PBMessage(reply), let value = reply.varints[2] else { return fail(.unreadable("4/4")) }
            if let name = reply.blobs[1], name != Data(id.utf8) { return fail(.otherTransfer) }
            status = value
            mode = reply.varints[3] ?? 0
            sliceHint = reply.varints[4]
        } else if let value = face.varints[5] {
            status = value
        } else {
            return fail(.unreadable("4/4"))
        }
        switch status {
        case 0:
            guard mode == 0 else { return fail(.transferMode) }
            var request = PBWriter()
            request.varint(1, Self.uploadType)
            request.bytes(2, digest)
            request.varint(3, UInt64(package.count))
            var upload = PBWriter()
            upload.message(1, request)
            stage = .opening
            return .command(Self.command(22, 0, 24, upload))
        case 2:
            return activate()
        default:
            return fail(Self.notReady(status))
        }
    }

    private mutating func opened(_ command: PBMessage) -> Action {
        guard let answer = command.blobs[24].flatMap(PBMessage.init)?.blobs[2].flatMap(PBMessage.init),
              let file = answer.blobs[1], let status = answer.varints[2] else { return fail(.unreadable("22/0")) }
        guard file == digest else { return fail(.otherTransfer) }
        guard status == 0 else { return fail(Self.notReady(status)) }
        guard (answer.varints[3] ?? 0) == 0 else { return fail(.transferMode) }
        guard (answer.varints[4] ?? 0) == 0 else { return fail(.interrupted) }

        let length = [answer.varints[5], sliceHint].compactMap { $0 }.first { $0 > 0 } ?? Self.defaultSliceLength
        let total = Self.uploadHeader + package.count + 4
        guard length > Self.partHeader, length <= Self.maxFramePayload else { return fail(.transferMode) }
        slice = Int(length) - Self.partHeader
        parts = (total + slice - 1) / slice
        guard parts <= Int(UInt16.max) else { return fail(.transferMode) }

        buffer.reserveCapacity(total)
        buffer.append(contentsOf: [0x00, UInt8(Self.uploadType)])
        buffer.append(digest)
        Self.append(UInt32(package.count), to: &buffer)
        buffer.append(package)
        Self.append(Self.crc32(buffer), to: &buffer)
        package = Data()
        stage = .uploading
        return nextPart()
    }

    private mutating func installed(_ command: PBMessage) -> Action {
        guard let result = command.blobs[6].flatMap(PBMessage.init)?.blobs[7].flatMap(PBMessage.init),
              let name = result.blobs[1], let code = result.varints[2] else { return fail(.unreadable("4/5")) }
        guard name == Data(id.utf8) else { return fail(.otherTransfer) }
        switch code {
        case 2, 3:
            guard sent == parts else { return fail(.unreadable("4/5")) }
            progress = 1
            return activate()
        case 0: return fail(.invalidFile)
        case 1: return fail(.installFailed)
        default: return fail(.unreadable("4/5"))
        }
    }

    private mutating func activated(_ command: PBMessage) -> Action {
        if let face = command.blobs[6] {
            guard let face = PBMessage(face) else { return fail(.unreadable("4/1")) }
            if face.varints[4] == 0 { return fail(.notSwitched) }
        }
        stage = .verifying
        return .command(Self.command(4, 0))
    }

    // MARK: Steps

    private mutating func prepare() -> Action {
        var info = PBWriter()
        info.string(1, id)
        info.varint(2, UInt64(package.count))
        info.varint(3, UInt64(Self.uint32(package, at: 4)))
        var face = PBWriter()
        face.message(6, info)
        stage = .preparing
        return .command(Self.command(4, 4, 6, face))
    }

    private mutating func activate() -> Action {
        var face = PBWriter()
        face.string(2, id)
        release()
        stage = .activating
        return .command(Self.command(4, 1, 6, face))
    }

    private mutating func nextPart() -> Action {
        let start = sent * slice
        let end = min(start + slice, buffer.count)
        sent += 1
        var payload = Data(capacity: Self.partHeader + end - start)
        payload.append(contentsOf: [0x02, 0x01, UInt8(parts & 0xFF), UInt8(parts >> 8), UInt8(sent & 0xFF), UInt8(sent >> 8)])
        payload.append(buffer[start..<end])
        return .upload(payload)
    }

    private mutating func finish() -> Action {
        release()
        progress = 1
        stage = .done
        return .done
    }

    private mutating func fail(_ reason: Failure) -> Action {
        release()
        failure = reason
        stage = .failed
        return .failed(reason.message)
    }

    private mutating func release() {
        package = Data()
        buffer = Data()
    }

    // MARK: Layouts

    private static let magic: [UInt8] = [0x5A, 0xA5, 0x34, 0x12]
    /// Where a face file names its id.
    private static let idField = 34..<58
    private static let uploadType: UInt64 = 16
    /// `00 | type | MD5 | length`, before the file.
    private static let uploadHeader = 22
    /// `channel | opcode | total | number`, before the slice.
    private static let partHeader = 6
    private static let defaultSliceLength: UInt64 = 2048
    /// The largest frame payload the session offers (`MiFrame.startSessionPayload`).
    private static let maxFramePayload: UInt64 = 0xFC00

    private static func notReady(_ status: UInt64) -> Failure {
        switch status {
        case 1: return .busy
        case 3: return .noRoom
        case 4: return .lowBattery
        case 5: return .newerInstalled
        case 6: return .notSupported
        case 7: return .tooManyFaces
        default: return .notReady(status)
        }
    }

    private static func command(_ type: UInt64, _ subtype: UInt64) -> Data {
        var command = PBWriter()
        command.varint(1, type)
        command.varint(2, subtype)
        return command.data
    }

    private static func command(_ type: UInt64, _ subtype: UInt64, _ field: Int, _ payload: PBWriter) -> Data {
        var command = PBWriter()
        command.varint(1, type)
        command.varint(2, subtype)
        command.message(field, payload)
        return command.data
    }

    private static func isLetterOrDigit(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
    }

    /// True when `id` is one whole run of letters and digits in `field`.
    private static func names(_ id: [UInt8], in field: ArraySlice<UInt8>) -> Bool {
        field.split(whereSeparator: { !isLetterOrDigit($0) }).contains { $0.elementsEqual(id) }
    }

    private static func uint32(_ data: Data, at offset: Int) -> UInt32 {
        data.dropFirst(offset).prefix(4).reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func append(_ value: UInt32, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { crc, _ in crc & 1 != 0 ? crc >> 1 ^ 0xEDB8_8320 : crc >> 1 }
    }

    /// CRC-32/ISO-HDLC, as zlib computes it.
    private static func crc32(_ data: Data) -> UInt32 {
        let table = crcTable
        return data.withUnsafeBytes { bytes in
            ~bytes.reduce(~UInt32(0)) { crc, byte in table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ crc >> 8 }
        }
    }
}
