import Foundation

/// A QR is an address hint, never an authorization or a URL to open (docs/BIND.md §13).
enum BandQR {
    static func address(_ payload: String) -> String? {
        guard payload.utf8.count <= 2048 else { return nil }
        let text = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        if let address = BandKey.address(text) { return address }
        guard let parts = URLComponents(string: text), let host = parts.host?.lowercased(),
              parts.scheme == "https" || parts.scheme == "http", parts.user == nil, parts.password == nil,
              ["mi.com", "xiaomi.com", "mi.cn"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
        var fields = parts.queryItems ?? []
        if let fragment = parts.fragment, let query = fragment.split(separator: "?").last {
            fields += URLComponents(string: "?" + query)?.queryItems ?? []
        }
        let candidates = fields.filter { ["mac", "macaddress", "mac_address", "ble_mac", "m"].contains($0.name.lowercased()) }
        guard candidates.count == 1, let value = candidates.first?.value else { return nil }
        return BandKey.address(value)
    }
}
