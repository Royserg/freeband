import Foundation

// MacScanner's decoders and its device list, on the Mac and without Bluetooth: nothing here
// creates a CBCentralManager.
//
//   cd macos/tests/scanner
//   swiftc -swift-version 5 ../../Sources/MacScanner.swift main.swift -o /tmp/macscanner && (set -o pipefail; /tmp/macscanner | python3 check_scanner.py)
//
// Decoders: this file prints what the code produced for each input, and check_scanner.py
// recomputes every line on its own from the layouts in findings.md section 6.3.
// Device list: the expectations below are written by hand from the rules in that section.
// The address is made up (AA:BB:CC:DD:5E:6F), and so are the ids.

func hex(_ data: Data) -> String {
    data.isEmpty ? "-" : data.map { String(format: "%02x", $0) }.joined()
}

func show<T>(_ value: T?) -> String {
    value.map { "\($0)" } ?? "-"
}

// MARK: - Heart Rate Measurement

func printHeartRate(_ value: Data) {
    let sample = MacScanner.heartRateSample(value)
    let contact = sample.map { $0.contact.map { $0 ? "1" : "0" } ?? "-" } ?? "-"
    print("hr \(hex(value)) \(show(sample?.bpm)) \(contact) \(show(sample?.reading))")
}

// Every flags byte with 0 to 4 bytes after it: both value widths, each one cut short, and the optional fields present or not.
let tail: [UInt8] = [0x48, 0x01, 0x2C, 0x01]
for flags in 0...255 {
    for length in 0...tail.count {
        printHeartRate(Data([UInt8(flags)] + tail.prefix(length)))
    }
}
// The ends of both widths, and a 16-bit value that fits in 8 bits.
for bytes: [UInt8] in [
    [], [0x00, 0x00], [0x00, 0xFF], [0x01, 0xFF, 0x00], [0x01, 0x00, 0x01], [0x01, 0xFF, 0xFF], [0x01, 0x00, 0x00],
    [0x04, 0x50], [0x06, 0x50], [0x02, 0x50], [0x06, 0x00], [0x16, 0x3C, 0x00, 0x04, 0x10, 0x04],
] {
    printHeartRate(Data(bytes))
}
// A value that is a slice of a longer buffer, so its first index is not 0.
printHeartRate(Data([0xEE, 0xEE, 0x01, 0x2C, 0x01]).dropFirst(2))

// MARK: - Battery Level

for level in 0...255 {
    let value = Data([UInt8(level)])
    print("battery \(hex(value)) \(show(MacScanner.batteryLevel(value)))")
}
for value in [Data(), Data([0x64, 0xFF]), Data([0xFF, 0x64]), Data([0xEE, 0x2E]).dropFirst()] {
    print("battery \(hex(value)) \(show(MacScanner.batteryLevel(value)))")
}

// MARK: - MiBeacon

func beacon(_ control: UInt8, address: [UInt8] = [0x6F, 0x5E, 0xDD, 0xCC, 0xBB, 0xAA], length: Int = 11) -> Data {
    Data(([control, 0x59, 0x34, 0x12, 0x07] + address + [0x01, 0x02, 0x03, 0x04, 0x05, 0x06]).prefix(length))
}

for control: UInt8 in [0x00, 0x03, 0x10, 0x13, 0x30, 0xEF, 0xFF] {
    for length in [0, 1, 5, 10, 11, 12, 17] {
        let value = beacon(control, length: length)
        print("beacon \(hex(value)) \(show(MacScanner.beaconSuffix(value)))")
    }
}
for value in [beacon(0x13, address: [0x0A, 0x05, 0x00, 0x00, 0x00, 0x00]), Data([0xEE]) + beacon(0x13), (Data([0xEE]) + beacon(0x13)).dropFirst()] {
    print("beacon \(hex(value)) \(show(MacScanner.beaconSuffix(value)))")
}

// MARK: - The device list

var passed = 0
var failed = 0

func expect(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    if ok {
        passed += 1
    } else {
        failed += 1
        print("FAIL \(name) \(detail())")
    }
}

typealias Device = MacScanner.Device
typealias Advert = MacScanner.Advert

func id(_ head: String) -> UUID {
    UUID(uuidString: "\(head)0000-0000-4000-8000-000000000000")!
}

let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

let band = id("AAAA"), strap = id("1A2B"), other = id("9F00"), tagged = id("C3D4"), held = id("7E57")
let withAddress = beacon(0x13)
let fullName = "Xiaomi Smart Band 10 Pro 5E6F"

do {
    var roster = MacScanner.Roster()

    // A band whose phone is away: FE95 service data, no name (findings.md section 2).
    expect("nameless beacon is listed", roster.heard(band, Advert(xiaomi: true, beacon: withAddress, rssi: -60), at: t0) == .listed)
    expect("it is named by the end of its address", roster.devices == [Device(id: band, name: "Xiaomi device 5E6F", rssi: -60)], "\(roster.devices)")

    // The same service data from a sensor that takes no connection, and a device that is neither kind.
    expect("non-connectable beacon is ignored", roster.heard(other, Advert(xiaomi: true, beacon: withAddress, connectable: false, rssi: -50), at: t0) == .ignored)
    expect("unrelated device is ignored", roster.heard(other, Advert(name: "Keyboard", rssi: -40), at: t0) == .ignored)
    expect("a name that only contains Xiaomi is ignored", roster.heard(other, Advert(name: "My Xiaomi", rssi: -40), at: t0) == .ignored)
    expect("ignored devices leave no row", roster.devices.map(\.id) == [band])

    // Two nameless heart rate sensors must be told apart.
    expect("180D advert is listed", roster.heard(strap, Advert(heartRate: true, rssi: -70), at: t0) == .listed)
    expect("a blank name counts as none", roster.heard(other, Advert(name: " \n", heartRate: true, rssi: -71), at: t0) == .listed)
    expect("nameless sensors differ", roster.devices.dropFirst().map(\.name) == ["Heart rate sensor #1A2B", "Heart rate sensor #9F00"], "\(roster.devices)")
    expect("rows keep the order they appeared in", roster.devices.map(\.id) == [band, strap, other])
}

do {
    // A row's name only ever improves: id, then address, then the real name.
    var roster = MacScanner.Roster()
    expect("FE95 without service data is listed", roster.heard(tagged, Advert(xiaomi: true, rssi: -80), at: t0) == .listed)
    expect("it is named by its id", roster.name(of: tagged) == "Xiaomi device #C3D4", "\(roster.devices)")
    expect("a beacon without an address changes only the signal", roster.heard(tagged, Advert(xiaomi: true, beacon: beacon(0x03), rssi: -79), at: at(1)) == .signal)
    expect("a short beacon changes only the signal", roster.heard(tagged, Advert(xiaomi: true, beacon: beacon(0x13, length: 10), rssi: -79), at: at(1)) == .signal)
    expect("still named by its id", roster.name(of: tagged) == "Xiaomi device #C3D4")
    expect("a beacon with an address renames it", roster.heard(tagged, Advert(xiaomi: true, beacon: withAddress, rssi: -78), at: at(2)) == .listed)
    expect("named by the address", roster.name(of: tagged) == "Xiaomi device 5E6F")
    // The scan response with the name can arrive alone, without the service data.
    expect("the real name renames it", roster.heard(tagged, Advert(name: fullName, rssi: -77), at: at(3)) == .listed)
    expect("a later nameless advert changes only the signal", roster.heard(tagged, Advert(xiaomi: true, beacon: withAddress, rssi: -76), at: at(4)) == .signal)
    expect("a later different name does not replace the first", roster.heard(tagged, Advert(name: "Band", rssi: -75), at: at(5)) == .signal)
    expect("the name is kept and the signal is the latest", roster.devices == [Device(id: tagged, name: fullName, rssi: -75)], "\(roster.devices)")

    // HR broadcast may advertise the name alone (findings.md section 6.3).
    expect("a Xiaomi name alone is a candidate", roster.heard(band, Advert(name: fullName, rssi: -60), at: at(5)) == .listed)
    expect("whatever its case", roster.heard(strap, Advert(name: "xiaomi band", rssi: -60), at: at(5)) == .listed)
}

do {
    // 127 means the radio gave no signal value.
    var roster = MacScanner.Roster()
    _ = roster.heard(strap, Advert(heartRate: true), at: t0)
    expect("no signal value is nil", roster.devices.first?.rssi == nil)
    _ = roster.heard(strap, Advert(heartRate: true, rssi: -70), at: at(1))
    _ = roster.heard(strap, Advert(heartRate: true, rssi: 127), at: at(2))
    expect("a missing value keeps the last one", roster.devices.first?.rssi == -70)
}

do {
    // A row leaves when it was not heard for longer than Roster.expiry (15 s).
    var roster = MacScanner.Roster()
    _ = roster.heard(band, Advert(xiaomi: true, beacon: withAddress, rssi: -60), at: t0)
    _ = roster.heard(strap, Advert(heartRate: true, rssi: -70), at: at(10))
    expect("nothing leaves at exactly the limit", roster.prune(at: at(15), keeping: nil) == [] && roster.devices.count == 2)
    var kept = roster
    expect("the silent row leaves just after it", roster.prune(at: at(15.5), keeping: nil) == [band] && roster.devices == [Device(id: strap, name: "Heart rate sensor #1A2B", rssi: -70)], "\(roster.devices)")
    // The monitored band stops advertising once connected; its row must stay, without a signal it no longer has.
    expect("the monitored row stays", kept.prune(at: at(15.5), keeping: band) == [])
    expect("but loses its stale signal", kept.devices == [Device(id: band, name: "Xiaomi device 5E6F", rssi: nil), Device(id: strap, name: "Heart rate sensor #1A2B", rssi: -70)], "\(kept.devices)")
    expect("and leaves once it is not monitored", kept.prune(at: at(15.5), keeping: nil) == [band])
}

do {
    // A device the system already holds a connection to does not advertise.
    var roster = MacScanner.Roster()
    expect("connected device is listed", roster.connected(held, name: nil, at: t0) == .listed)
    expect("without name or signal", roster.devices == [Device(id: held, name: "Bluetooth device #7E57", rssi: nil)], "\(roster.devices)")
    expect("its name arrives later", roster.connected(held, name: fullName, at: at(1)) == .listed)
    expect("seeing it connected again changes nothing", roster.connected(held, name: fullName, at: at(20)) == .signal)
    expect("it stays while it is connected", roster.prune(at: at(21), keeping: nil) == [] && roster.devices == [Device(id: held, name: fullName, rssi: nil)], "\(roster.devices)")
    _ = roster.heard(held, Advert(heartRate: true, rssi: -55), at: at(22))
    expect("an advert gives it a signal", roster.devices.first?.rssi == -55)
    _ = roster.connected(held, name: fullName, at: at(40))
    expect("still connected, so it stays", roster.prune(at: at(41), keeping: nil) == [])
    expect("but its signal is too old", roster.devices.first?.rssi == nil)
    expect("it leaves when it is neither connected nor heard", roster.prune(at: at(56), keeping: nil) == [held] && roster.devices.isEmpty)
}

do {
    // Stopping the search keeps the rows to pick from; a new search starts from the monitored one alone.
    var roster = MacScanner.Roster()
    _ = roster.heard(band, Advert(xiaomi: true, beacon: withAddress, rssi: -60), at: t0)
    _ = roster.heard(strap, Advert(heartRate: true, rssi: -70), at: t0)
    roster.quiet()
    expect("stopping keeps the rows without signal", roster.devices == [Device(id: band, name: "Xiaomi device 5E6F", rssi: nil), Device(id: strap, name: "Heart rate sensor #1A2B", rssi: nil)], "\(roster.devices)")
    roster.reset(keeping: strap)
    expect("a new search keeps only the monitored row", roster.devices == [Device(id: strap, name: "Heart rate sensor #1A2B", rssi: nil)], "\(roster.devices)")
    roster.reset(keeping: nil)
    expect("or none", roster.devices.isEmpty)
}

print("roster \(passed) \(failed)")
exit(failed == 0 ? 0 : 1)
