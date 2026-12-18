// Checks MacCredentials against a Keychain in memory and a synthetic Mi Fitness cache.
// The default run never calls the Security framework's item functions.
// Build: B=../../../ios/Freeband/Band && swiftc -swift-version 5 -target arm64-apple-macos14.0 $B/KeyStore.swift $B/MiProtocol.swift $B/MiBind.swift ../../Sources/MacCredentials.swift main.swift -o /tmp/creds && /tmp/creds
// `/tmp/creds --login-keychain-read` also asks the real login Keychain for a random identifier
// (a lookup that finds nothing; it writes and deletes nothing).
import Foundation
import Security
import SQLite3

typealias Failure = MacCredentials.Failure

final class FakeKeychain {
    var items: [String: Data] = [:]
    var calls: [String] = []
    var lastAdded: [String: Any] = [:]
    var failing: [String: OSStatus] = [:]
    var beforeAdd: (() -> Void)?

    static func slot(_ query: [String: Any]) -> String {
        precondition(query[kSecClass as String] as! CFString == kSecClassGenericPassword, "class")
        return (query[kSecAttrService as String] as! String) + "|" + (query[kSecAttrAccount as String] as! String)
    }

    var keychain: MacCredentials.Keychain {
        MacCredentials.Keychain(
            copy: { [self] query in
                calls.append("copy")
                if let status = failing["copy"] { return (status, nil) }
                precondition(query[kSecReturnData as String] as? Bool == true, "copy without kSecReturnData")
                guard let data = items[Self.slot(query)] else { return (errSecItemNotFound, nil) }
                return (errSecSuccess, data)
            },
            add: { [self] item in
                calls.append("add")
                beforeAdd?()
                if let status = failing["add"] { return status }
                let slot = Self.slot(item)
                guard items[slot] == nil else { return errSecDuplicateItem }
                items[slot] = (item[kSecValueData as String] as! Data)
                lastAdded = item
                return errSecSuccess
            },
            update: { [self] query, changes in
                calls.append("update")
                if let status = failing["update"] { return status }
                let slot = Self.slot(query)
                guard items[slot] != nil else { return errSecItemNotFound }
                items[slot] = (changes[kSecValueData as String] as! Data)
                return errSecSuccess
            },
            delete: { [self] query in
                calls.append("delete")
                if let status = failing["delete"] { return status }
                return items.removeValue(forKey: Self.slot(query)) == nil ? errSecItemNotFound : errSecSuccess
            })
    }
}

func expect(_ failure: Failure, _ label: String, _ body: () throws -> Void) {
    do {
        try body()
        preconditionFailure("\(label): no error")
    } catch let error as Failure {
        precondition(error == failure, "\(label): \(error)")
    } catch {
        preconditionFailure("\(label): \(error)")
    }
}

let keyA = Data([0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF])
let keyB = Data([0xFE, 0xDC, 0xBA, 0x98, 0x76, 0x54, 0x32, 0x10, 0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF])
let keyC = Data(repeating: 0xC3, count: 16)
let hexA = "00112233445566778899aabbccddeeff"
let hexB = "fedcba98765432100123456789abcdef"
let hexC = String(repeating: "c3", count: 16)

// 1. a typed key: exactly 32 ASCII hex digits
for text in [hexA, hexA.uppercased(), "00112233445566778899AABBccddEEff", "  \(hexA)\n", "\t\(hexA)\r\n"] {
    let record = try! MacCredentials.manual(text)
    precondition(record.keys == [keyA] && record.appDeviceID == nil, "manual \(text.debugDescription)")
}
precondition(try! MacCredentials.manual(hexB).keys == [keyB], "manual B")
let refused: [(String, String)] = [
    ("empty", ""),
    ("31 digits", String(hexA.dropLast())),
    ("33 digits", hexA + "0"),
    ("0x prefix", "0x" + hexA),
    ("0x prefix, 32 long", "0x" + hexA.dropLast(2)),
    ("space inside", "00112233 445566778899aabbccddeeff"),
    ("space inside, 32 long", "00112233 45566778899aabbccddeeff"),
    ("colons", "00:11:22:33:44:55:66:77:88:99:aa:bb:cc:dd:ee:ff"),
    ("g", "g0112233445566778899aabbccddeeff"),
    ("slash, colon, at, backtick", "/:@`2233445566778899aabbccddeeff"),
    ("32 full-width digits", String(repeating: "１", count: 32)),
    ("one full-width digit", "１0112233445566778899aabbccddeeff"),
    ("32 bytes in 16 characters", String(repeating: "é", count: 16)),
    ("NUL", "\u{0}0112233445566778899aabbccddeeff"),
    ("two keys", hexA + "\n" + hexB),
]
for (label, text) in refused {
    expect(.invalidKey, "manual, \(label)") { _ = try MacCredentials.manual(text) }
}
print("OK manual: 6 accepted, \(refused.count) refused")

// 2. the chosen group of a Mi Fitness import
let group = [BandKey(name: "Xiaomi Smart Band 10 5E6F", mac: "AA:BB:CC:DD:5E:6F", hex: hexB),
             BandKey(name: "Xiaomi Smart Band 10", mac: "aa:bb:cc:dd:5e:6f", hex: hexA),
             BandKey(name: "Xiaomi Smart Band 10", mac: "AA:BB:CC:DD:5E:6F", hex: hexB.uppercased())]
let imported = try! MacCredentials.imported(group)
precondition(imported.keys == [keyB, keyA] && imported.appDeviceID == nil, "imported")
expect(.noKeys, "imported, empty group") { _ = try MacCredentials.imported([]) }
expect(.invalidKey, "imported, odd length") { _ = try MacCredentials.imported([BandKey(hex: hexA), BandKey(hex: "abc")]) }
expect(.invalidKey, "imported, full-width") { _ = try MacCredentials.imported([BandKey(hex: String(repeating: "１", count: 32))]) }
print("OK imported: order kept, duplicate dropped, bad hex refused")

// 3. groups from the folder the user chose; the caller picks one
let root = FileManager.default.temporaryDirectory.appendingPathComponent("mac-credentials-\(UUID().uuidString)")
let cache = root.appendingPathComponent("MHWCahe/123/VirtualDevice_registerList")
try! FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
let devices: [[String: String]] = [
    ["name": "Xiaomi Smart Band 10 5E6F", "mac": "AA:BB:CC:DD:5E:6F", "encryptKey": hexA],
    ["name": "Xiaomi Smart Band 9 Pro 1A2B", "mac": "AA:BB:CC:DD:1A:2B", "encryptKey": hexC],
    ["name": "Xiaomi Smart Band 10", "mac": "aa:bb:cc:dd:5e:6f", "encryptKey": hexB],
]
let blob = try! JSONSerialization.data(withJSONObject: devices)
var db: OpaquePointer?
sqlite3_open(cache.appendingPathComponent("manifest.sqlite").path, &db)
let sql = "CREATE TABLE manifest (key text, filename text, size integer, inline_data blob, primary key(key)); INSERT INTO manifest(key, inline_data) VALUES ('registerList_de', x'\(blob.map { String(format: "%02x", $0) }.joined())');"
precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "fixture")
sqlite3_close(db)
for url in [root, cache.appendingPathComponent("manifest.sqlite")] {
    let groups = try! MacCredentials.groups(from: url)
    precondition(groups.map { $0.map(\.hex) } == [[hexA, hexB], [hexC]], "groups from \(url.lastPathComponent)")
    precondition(try! MacCredentials.imported(groups[0]).keys == [keyA, keyB], "first group")
    precondition(try! MacCredentials.imported(groups[1]).keys == [keyC], "second group")
}
let empty = root.appendingPathComponent("empty")
try! FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
do {
    _ = try MacCredentials.groups(from: empty)
    preconditionFailure("groups, no manifest: no error")
} catch KeyLoader.Failure.noManifest {
} catch {
    preconditionFailure("groups, no manifest: \(error)")
}
try! FileManager.default.removeItem(at: root)
print("OK groups: 2 bands from the folder and from the manifest, each imports only its own keys")

// 4. a local bind
let session = MiAuth.SessionKeys(decryptionKey: Data(repeating: 1, count: 16), encryptionKey: Data(repeating: 2, count: 16),
                                 decryptionNonce: Data(repeating: 3, count: 4), encryptionNonce: Data(repeating: 4, count: 4))
let info = MiBind.BandInfo(verifyMode: MiBind.verifyModeLocal, oobMode: MiBind.oobButton, serialNumber: "00000/00000000", mac: "AA:BB:CC:DD:5E:6F", model: "M0000X0", did: "0")
let bound = MacCredentials.bound(MiBind.Bound(authKey: keyB, keys: session, appDeviceID: "freeband-mac-0123", info: info))
precondition(bound.keys == [keyB] && bound.appDeviceID == "freeband-mac-0123", "bound")
print("OK bound: auth key and app device id")

// 5. round trip, one entry per identifier
let band = UUID(), other = UUID()
let fake = FakeKeychain()
precondition(try! MacCredentials.load(band, in: fake.keychain) == nil, "load, nothing stored")
try! MacCredentials.save(bound, for: band, in: fake.keychain)
precondition(fake.calls == ["copy", "update", "add"], "first save: \(fake.calls)")
precondition(fake.lastAdded[kSecAttrService as String] as? String == "dev.cobanov.freeband.mac.band-credentials", "service")
precondition(fake.lastAdded[kSecAttrAccount as String] as? String == band.uuidString, "account")
precondition(fake.lastAdded[kSecAttrSynchronizable as String] as? Bool == false, "synchronizable")
precondition(try! MacCredentials.load(band, in: fake.keychain) == bound, "load after save")
precondition(try! MacCredentials.load(other, in: fake.keychain) == nil, "another identifier")

try! MacCredentials.save(imported, for: other, in: fake.keychain)
let both = MacCredentials.Record(keys: [keyA, keyB, keyC], appDeviceID: String(repeating: "ş", count: 32))
fake.calls = []
try! MacCredentials.save(both, for: band, in: fake.keychain)
precondition(fake.calls == ["update"], "second save: \(fake.calls)")
precondition(try! MacCredentials.load(band, in: fake.keychain) == both, "load after update")
precondition(try! MacCredentials.load(other, in: fake.keychain) == imported, "the other entry is untouched")

try! MacCredentials.remove(band, in: fake.keychain)
precondition(try! MacCredentials.load(band, in: fake.keychain) == nil, "load after remove")
precondition(try! MacCredentials.load(other, in: fake.keychain) == imported, "remove takes one entry")
try! MacCredentials.remove(band, in: fake.keychain)
print("OK round trip: save, update in place, remove, two identifiers apart")

// 6. a save that fails leaves the stored entry as it was
try! MacCredentials.save(bound, for: band, in: fake.keychain)
let kept = fake.items
fake.calls = []
let invalid: [(String, MacCredentials.Record, Failure)] = [
    ("no keys", .init(keys: [], appDeviceID: nil), .noKeys),
    ("15 bytes", .init(keys: [keyA, keyA.dropLast()], appDeviceID: nil), .invalidKey),
    ("17 bytes", .init(keys: [keyA + [0]], appDeviceID: nil), .invalidKey),
    ("empty id", .init(keys: [keyA], appDeviceID: ""), .invalidAppDeviceID),
    ("65-byte id", .init(keys: [keyA], appDeviceID: String(repeating: "a", count: 65)), .invalidAppDeviceID),
    ("33 two-byte characters", .init(keys: [keyA], appDeviceID: String(repeating: "ş", count: 33)), .invalidAppDeviceID),
    ("NUL in id", .init(keys: [keyA], appDeviceID: "a\u{0}b"), .invalidAppDeviceID),
]
for (label, record, failure) in invalid {
    expect(failure, "save, \(label)") { try MacCredentials.save(record, for: band, in: fake.keychain) }
}
precondition(fake.calls.isEmpty, "an invalid record reached the Keychain: \(fake.calls)")

fake.failing["update"] = errSecInteractionNotAllowed
expect(.keychain(errSecInteractionNotAllowed), "save, update refused") { try MacCredentials.save(both, for: band, in: fake.keychain) }
fake.failing = [:]
precondition(!fake.calls.contains("delete") && !fake.calls.contains("add"), "failed update: \(fake.calls)")
precondition(fake.items == kept && (try! MacCredentials.load(band, in: fake.keychain)) == bound, "the entry changed after a failed save")

let fresh = UUID()
fake.failing["add"] = errSecNotAvailable
expect(.keychain(errSecNotAvailable), "save, add refused") { try MacCredentials.save(both, for: fresh, in: fake.keychain) }
fake.failing = [:]
precondition(fake.items == kept, "a failed add stored something")

fake.beforeAdd = { fake.items[MacCredentials.service + "|" + fresh.uuidString] = Data("another writer".utf8) }
fake.calls = []
try! MacCredentials.save(both, for: fresh, in: fake.keychain)
fake.beforeAdd = nil
precondition(fake.calls == ["update", "add", "update"], "save against another writer: \(fake.calls)")
precondition(try! MacCredentials.load(fresh, in: fake.keychain) == both, "load after the second update")
precondition(!fake.calls.contains("delete"), "save deleted an entry")
print("OK failed saves: \(invalid.count) invalid records stopped before the Keychain, the stored entry stays")

// 7. Keychain errors and entries this version did not write
fake.failing["copy"] = errSecAuthFailed
expect(.keychain(errSecAuthFailed), "load, refused") { _ = try MacCredentials.load(band, in: fake.keychain) }
fake.failing = ["delete": errSecInteractionNotAllowed]
expect(.keychain(errSecInteractionNotAllowed), "remove, refused") { try MacCredentials.remove(band, in: fake.keychain) }
fake.failing = [:]
precondition(try! MacCredentials.load(band, in: fake.keychain) == bound, "the entry is there after a failed remove")

let slot = MacCredentials.service + "|" + band.uuidString
let unreadable: [(String, String)] = [
    ("not JSON", hexA),
    ("a later version", #"{"version":2,"keys":["ABEiM0RVZneImaq7zN3u/w=="]}"#),
    ("no version", #"{"keys":["ABEiM0RVZneImaq7zN3u/w=="]}"#),
    ("no keys", #"{"version":1,"keys":[]}"#),
    ("a 15-byte key", #"{"version":1,"keys":["ABEiM0RVZneImaq7zN3u"]}"#),
    ("an empty id", #"{"version":1,"keys":["ABEiM0RVZneImaq7zN3u/w=="],"appDeviceID":""}"#),
]
for (label, text) in unreadable {
    fake.items[slot] = Data(text.utf8)
    expect(.unreadable, "load, \(label)") { _ = try MacCredentials.load(band, in: fake.keychain) }
    precondition(fake.items[slot] == Data(text.utf8), "load changed an unreadable entry")
}
fake.items[slot] = Data(#"{"version":1,"keys":["ABEiM0RVZneImaq7zN3u/w=="],"appDeviceID":"freeband-mac-0123"}"#.utf8)
precondition(try! MacCredentials.load(band, in: fake.keychain) == .init(keys: [keyA], appDeviceID: "freeband-mac-0123"), "the stored format")
fake.items[slot] = Data("not JSON".utf8)
try! MacCredentials.save(bound, for: band, in: fake.keychain)
precondition(try! MacCredentials.load(band, in: fake.keychain) == bound, "save over an unreadable entry")
for failure in [Failure.invalidKey, .noKeys, .invalidAppDeviceID, .unreadable, .keychain(errSecInteractionNotAllowed)] {
    precondition(!(failure.errorDescription ?? "").isEmpty, "\(failure)")
}
print("OK errors: Keychain statuses thrown, \(unreadable.count) unreadable entries reported and left in place")

if CommandLine.arguments.contains("--login-keychain-read") {
    precondition(try! MacCredentials.load(UUID()) == nil, "login Keychain lookup")
    print("OK login Keychain: a lookup for a random identifier finds nothing and raises no error")
}
