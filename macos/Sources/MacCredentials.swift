import Foundation
import Security

/// The auth keys of one band on this Mac, filed under the CoreBluetooth identifier of the
/// peripheral the user picked. They stay in the login Keychain of this Mac: no account, no
/// server, no iCloud. Nothing here logs, and no error carries key material.
enum MacCredentials {
    struct Record: Equatable {
        /// Candidate 16-byte auth keys, the one to try first at the front.
        let keys: [Data]
        /// The id a local bind gave the band, sent again at every login (docs/BIND.md section 6).
        /// nil for a key from the vendor app.
        let appDeviceID: String?
    }

    enum Failure: LocalizedError, Equatable {
        case invalidKey
        case noKeys
        case invalidAppDeviceID
        /// The stored entry is not a record this version wrote. It is left in place.
        case unreadable
        case keychain(OSStatus)

        var errorDescription: String? {
            switch self {
            case .invalidKey: return String(localized: "The key must be exactly 32 hexadecimal characters (0-9, a-f).")
            case .noKeys: return String(localized: "There is no key to store.")
            case .invalidAppDeviceID: return String(localized: "The app device ID from pairing is not valid.")
            case .unreadable: return String(localized: "The stored key for this band can't be read. Remove it and add the key again.")
            case .keychain(let status):
                let reason = SecCopyErrorMessageString(status, nil) as String? ?? ""
                return String(localized: "Keychain error \(Int(status)): \(reason)")
            }
        }
    }

    /// The four Keychain calls, so the tests run against a store in memory.
    struct Keychain {
        var copy: (_ query: [String: Any]) -> (OSStatus, Data?)
        var add: (_ item: [String: Any]) -> OSStatus
        var update: (_ query: [String: Any], _ changes: [String: Any]) -> OSStatus
        var delete: (_ query: [String: Any]) -> OSStatus

        static let login = Keychain(
            copy: { query in
                var result: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                return (status, result as? Data)
            },
            add: { SecItemAdd($0 as CFDictionary, nil) },
            update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
            delete: { SecItemDelete($0 as CFDictionary) })
    }

    static let service = "dev.cobanov.freeband.mac.band-credentials"
    static let keyLength = 16

    private struct Stored: Codable {
        static let currentVersion = 1
        let version: Int
        let keys: [Data]
        let appDeviceID: String?
    }

    // MARK: Keychain

    static func load(_ id: UUID, in keychain: Keychain = .login) throws -> Record? {
        var query = query(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, data) = keychain.copy(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        guard let data,
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.version == Stored.currentVersion else { throw Failure.unreadable }
        let record = Record(keys: stored.keys, appDeviceID: stored.appDeviceID)
        guard (try? check(record)) != nil else { throw Failure.unreadable }
        return record
    }

    /// Replaces the record of `id` in place. An entry that is there is never deleted first, so
    /// a failure leaves it as it was.
    static func save(_ record: Record, for id: UUID, in keychain: Keychain = .login) throws {
        try check(record)
        let data = try JSONEncoder().encode(Stored(version: Stored.currentVersion, keys: record.keys, appDeviceID: record.appDeviceID))
        let changes: [String: Any] = [kSecValueData as String: data]
        var status = keychain.update(query(id), changes)
        if status == errSecItemNotFound {
            var item = query(id)
            item[kSecValueData as String] = data
            item[kSecAttrSynchronizable as String] = false
            status = keychain.add(item)
            if status == errSecDuplicateItem { status = keychain.update(query(id), changes) }
        }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
    }

    static func remove(_ id: UUID, in keychain: Keychain = .login) throws {
        let status = keychain.delete(query(id))
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
    }

    private static func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString]
    }

    // MARK: Sources of a record

    /// A key the user typed or pasted: exactly 32 ASCII hex digits. Whitespace around it is
    /// dropped; separators, a "0x" prefix and non-ASCII digits are refused.
    static func manual(_ text: String) throws -> Record {
        guard let key = BandKey.bytes(fromHex: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw Failure.invalidKey }
        return Record(keys: [key], appDeviceID: nil)
    }

    /// The bands in the Mi Fitness folder or manifest the user chose, one group of keys per
    /// band. Only `url` is read. The caller shows the groups and passes the chosen one to `imported`.
    static func groups(from url: URL) throws -> [[BandKey]] {
        BandKey.groupedByBand(try KeyLoader.load(from: url))
    }

    static func imported(_ group: [BandKey]) throws -> Record {
        var keys: [Data] = []
        for entry in group {
            guard let key = BandKey.bytes(fromHex: entry.hex) else { throw Failure.invalidKey }
            if !keys.contains(key) { keys.append(key) }
        }
        guard !keys.isEmpty else { throw Failure.noKeys }
        return Record(keys: keys, appDeviceID: nil)
    }

    static func bound(_ result: MiBind.Bound) -> Record {
        Record(keys: [result.authKey], appDeviceID: result.appDeviceID)
    }

    // MARK: Validation

    private static func check(_ record: Record) throws {
        guard !record.keys.isEmpty else { throw Failure.noKeys }
        guard record.keys.allSatisfy({ $0.count == keyLength }) else { throw Failure.invalidKey }
        if let id = record.appDeviceID {
            // The limits of MiBind.Config.isValid: the band gets this string at every login.
            guard (1...64).contains(id.utf8.count), !id.utf8.contains(0) else { throw Failure.invalidAppDeviceID }
        }
    }
}
