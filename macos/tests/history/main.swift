import Foundation
import SwiftData

// MacHistory on an in-memory (and, once, an on-disk) store, fed with the synthetic activity
// fixtures of ios/tests/activity/fixtures. The expected numbers are worked out from the
// fixtures' own `expect` values (see the comments), not from what the Swift code prints.
//
//   cd macos/tests/history
//   F=../../../ios/Freeband
//   swiftc ../../../ios/tests/ingest/store/stub.swift $F/Band/ActivityFiles.swift $F/Analytics/*.swift $F/Data/*.swift \
//          ../../Sources/MacHistory.swift ../../Sources/MacHistorySnapshot.swift ../../Sources/MacHistoryExport.swift \
//          main.swift -o /tmp/machistory
//   /tmp/machistory [FIXTURE_DIR]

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

func equal<T: Equatable>(_ name: String, _ got: T, _ want: T) {
    check(name, got == want, "got \(got) want \(want)")
}

func hexData(_ hex: String) -> Data {
    var out: [UInt8] = []
    var high: UInt8?
    for c in hex.utf8 {
        let v: UInt8
        switch c {
        case UInt8(ascii: "0") ... UInt8(ascii: "9"): v = c - UInt8(ascii: "0")
        case UInt8(ascii: "a") ... UInt8(ascii: "f"): v = c - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A") ... UInt8(ascii: "F"): v = c - UInt8(ascii: "A") + 10
        default: continue
        }
        if let h = high {
            out.append(h << 4 | v)
            high = nil
        } else {
            high = v
        }
    }
    return Data(out)
}

func withCRC(_ body: [UInt8]) -> Data {
    let crc = ActivityCRC32.checksum(body)
    return Data(body + [UInt8(crc & 0xFF), UInt8(crc >> 8 & 0xFF), UInt8(crc >> 16 & 0xFF), UInt8(crc >> 24)])
}

let fixtureDir: URL = {
    if CommandLine.arguments.count > 1 { return URL(fileURLWithPath: CommandLine.arguments[1]) }
    return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../ios/tests/activity/fixtures").standardized
}()

/// Fixture files by name; files stored without a CRC get one, as the assembler would deliver them.
func fixture(_ nameContains: String) -> Data {
    for f in ["synthetic.json", "gb_daily_summary.json", "gb_manual_samples_v1.json"] {
        guard let data = try? Data(contentsOf: fixtureDir.appendingPathComponent(f)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cases = json["cases"] as? [[String: Any]] else { continue }
        for c in cases where (c["name"] as? String ?? "").contains(nameContains) {
            let bytes = [UInt8](hexData(c["hex"] as? String ?? ""))
            return c["has_crc"] as? Bool == false ? withCRC(bytes) : Data(bytes)
        }
    }
    fatalError("no fixture named \(nameContains) in \(fixtureDir.path)")
}

final class Clock {
    var date: Date
    init(_ date: Date) { self.date = date }
}

@MainActor
func send(_ history: MacHistory, _ band: UUID, _ data: Data) throws {
    guard let id = ActivityFileID(data.prefix(7)) else { fatalError("a fixture without a file id") }
    try history.store(band, file: id, data: data)
}

@MainActor
func day(_ history: MacHistory, _ band: UUID, _ name: String) -> MacHistoryDay? {
    history.snapshot(band).days.first { $0.day.string == name }
}

func json(_ data: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
}

// The same files the phone's store test uses. The workout is Gadgetbridge's treadmill v11 test file.
let fileNames = ["daily details v4", "daily details v3", "sleep details v5 (SUMMARY)", "sleep details v2",
                 "sleep stages v2, five", "manual samples v2", "v5 all bits set", "v1 SpO2 97"]
let workoutFile = hexData("12b1eb69080b8d00fbffefef91ffc0003f12b1eb6930b8eb69180700007f1100008900950100005801000013030000271300005800a300a800a7b35e66668640000000002800e9010000c70400003d0000000e00000010000000ba00170700006666e63f0003000000000000000000a00f0000000000000000000000009411000068000300000000000000000000000000000c0000000000000000000000000000000000000000000000000000000000f2b84b9a")
/// The manual samples file again under the same id with one other reading in it (a heart rate of
/// 88 at 23:02 on 2024-01-18, UTC+1), as a Band 10 Pro sends it.
let manualAgain = hexData("0090a9650402180000a0a96511589fd678b1")

@MainActor
func run() async throws {
    // 2025-10-15 09:00 UTC: the fixture days are in October 2025, and scores reach back 90 days.
    let clock = Clock(Date(timeIntervalSince1970: 1_760_518_800))
    let band = UUID()
    let other = UUID()

    // MARK: nothing stored

    section("empty")
    let history = try MacHistory(storeURL: nil, now: { clock.date })
    await history.settle()
    equal("no days", history.snapshot(band).days.count, 0)
    equal("no files", history.snapshot(band).fileCount, 0)
    equal("no error", history.snapshot(band).loadError, nil)
    equal("no fetch time", history.fetchedAt(band, fileID: "5068ed680c0400"), nil)
    let emptyExport = json(try history.exportJSON(band))
    equal("export schema", emptyExport["schema"] as? String, "freeband.history.v1")
    equal("export of nothing has no days", (emptyExport["days"] as? [Any])?.count, 0)
    equal("export of nothing has no samples", (emptyExport["samples"] as? [Any])?.count, 0)

    // MARK: one session

    section("one sync")
    for name in fileNames { try send(history, band, fixture(name)) }
    try send(history, band, workoutFile)
    equal("stored at once", history.fetchedAt(band, fileID: "5068ed680c0400"), clock.date)
    equal("hex in capitals finds it too", history.fetchedAt(band, fileID: "5068ED680C0400"), clock.date)
    equal("another band has no copy", history.fetchedAt(other, fileID: "5068ed680c0400"), nil)
    try history.finish(band)
    await history.settle()
    check("idle after settle", !history.isProcessing)
    equal("no error", history.lastError, nil)

    let first = history.snapshot(band)
    equal("files kept", first.fileCount, fileNames.count + 1)
    // The v3 minute file ends in 3 stray bytes: read, and reported as read in part.
    equal("the file with stray bytes is reported", first.problems.map(\.id), ["d0b9ee680c0300"])
    equal("as read in part", first.problems.map(\.status), ["partial"])
    equal("last fetch", first.lastFetched, clock.date)
    equal("days, newest first", first.days.map(\.day.string),
          ["2026-08-19", "2026-04-24", "2025-10-15", "2025-10-14", "2025-10-13", "2024-01-18", "2023-11-14"])
    equal("another band sees nothing", history.snapshot(other).days.count, 0)

    // 2025-10-14 (UTC+3), minute file v4: steps 12 + 16383 + 0, metres 9 + 1234 + 0, kcal 3 + 63 + 0.
    // Heart rate 72 and 180 in the minute file (0 = not measured), and 58, 55, 60 from the next
    // night's sleep file, which starts at 22:20 that evening: lowest 55, highest 180, mean 85.
    // SpO2 97 and 98 (0 = not measured): mean 97.5; stress 30 (0 = not measured).
    if let d = day(history, band, "2025-10-14") {
        equal("14th offset", d.tzOffsetMinutes, 180)
        equal("14th steps", d.steps, 16395)
        equal("14th distance", d.distanceMeters, 1243)
        equal("14th active kcal", d.activeCalories, 66)
        equal("14th total kcal: the band sent none", d.totalCalories, nil)
        equal("14th heart rate", [d.hrMin, d.hrAvg, d.hrMax], [55, 85, 180])
        equal("14th SpO2", [d.spo2Avg, d.spo2Min], [98, 97])
        equal("14th stress", [d.stressAvg, d.stressMin, d.stressMax], [30, 30, 30])
        equal("14th hourly steps", d.hourlySteps, [16395] + [Int](repeating: 0, count: 23))
        // Minutes 0-2 in one ten-minute mean ((72 + 180) / 2), 22:20-22:22 in another ((58 + 55 + 60) / 3).
        equal("14th heart rate curve", d.heartRate, [MacHistoryPoint(minute: 5, bpm: 126), MacHistoryPoint(minute: 1345, bpm: 173.0 / 3)])
        // The sleep stages file: bed 00:13, up 07:13, deep 90, light 240, REM 70, awake 20.
        equal("14th one night", d.sleeps.count, 1)
        if let night = d.night {
            equal("14th asleep", night.metrics.totalSleepMinutes, 400)
            equal("14th in bed", night.metrics.inBedMinutes, 420)
            equal("14th stages", [night.metrics.deepMinutes, night.metrics.lightMinutes, night.metrics.remMinutes, night.metrics.awakeMinutes],
                  [90, 240, 70, 20])
            equal("14th bed time", night.metrics.bedTime, Date(timeIntervalSince1970: 1_760_390_000))
            equal("14th stage timeline", night.segments.count, 5)
        } else {
            check("14th night", false)
        }
        check("14th scored", d.strain != nil || d.sleepScore != nil)
    } else {
        check("14th present", false)
    }

    // 2025-10-15: minute file v3 with one record (42 steps, 30 m, 7 kcal, heart rate 88, SpO2 95,
    // stress 45), and the v5 night: asleep 135 minutes, woke twice.
    if let d = day(history, band, "2025-10-15") {
        equal("15th activity", [d.steps, d.distanceMeters, d.activeCalories], [42, 30, 7])
        equal("15th heart rate", [d.hrMin, d.hrAvg, d.hrMax], [88, 88, 88])
        equal("15th SpO2 and stress", [d.spo2Avg, d.stressAvg], [95, 45])
        equal("15th asleep", d.night?.metrics.totalSleepMinutes, 135)
        equal("15th wakings", d.night?.metrics.wakeCount, 2)
        // The night's own heart rate: 58, 55, 60.
        equal("15th sleeping heart rate", d.night?.metrics.hrMinimum, 55)
        check("15th night scored", d.sleepScore != nil)
    } else {
        check("15th present", false)
    }

    // 2025-10-13: only the v2 night, 21:26 to 23:16, deep 50 and light 60.
    if let d = day(history, band, "2025-10-13") {
        equal("13th has no activity", [d.steps, d.distanceMeters, d.activeCalories, d.standingHours], [nil, nil, nil, nil])
        equal("13th no hourly steps", d.hourlySteps, [])
        equal("13th has no heart rate", [d.hrMin, d.hrAvg, d.hrMax, d.hrResting], [nil, nil, nil, nil])
        equal("13th asleep", d.night?.metrics.totalSleepMinutes, 110)
    } else {
        check("13th present", false)
    }

    // 2023-11-14 (UTC+1): the band's own daily summary. Standing mask 65793 = 0x010101: 3 hours.
    if let d = day(history, band, "2023-11-14") {
        equal("summary steps", d.steps, 12345)
        equal("summary energy", [d.activeCalories, d.totalCalories], [250, 2200])
        equal("summary heart rate", [d.hrResting, d.hrMin, d.hrAvg, d.hrMax], [60, 55, 80, 180])
        equal("summary SpO2", [d.spo2Avg, d.spo2Min], [95, 92])
        equal("summary stress", [d.stressAvg, d.stressMin, d.stressMax], [40, 10, 90])
        equal("summary standing", d.standingHours, 3)
        equal("too old for a score", [d.sleepScore, d.recoveryScore], [nil, nil])
        equal("no minute file: no curve", d.heartRate, [])
    } else {
        check("summary day present", false)
    }

    // 2024-01-18 (UTC+1): four readings started on the band: SpO2 99, stress 28, 36.74 and 36.73 °C.
    if let d = day(history, band, "2024-01-18") {
        equal("manual kinds", d.readings.map(\.kind), ["spo2", "stress", "temperature", "temperature"])
        equal("manual values", d.readings.map(\.value), [99, 28, 3674, 3673])
        equal("manual temperature", d.readings.compactMap(\.celsius), [36.74, 36.73])
        equal("a reading is not a day's total", [d.steps, d.spo2Avg, d.hrAvg], [nil, nil, nil])
    } else {
        check("manual day present", false)
    }
    equal("v1 reading", day(history, band, "2026-08-19")?.readings.map(\.value), [97])

    // Gadgetbridge's asserted values for the treadmill file: 4500 m calibrated, average heart rate 167.
    if let w = day(history, band, "2026-04-24")?.workouts.first {
        equal("workout", [w.distanceMeters, w.hrAvg], [4500, 167])
        equal("workout sport", w.sport, "treadmill")
    } else {
        check("workout present", false)
    }

    // MARK: the same session again

    section("repeated sync")
    let before = history.snapshot(band)
    clock.date = clock.date.addingTimeInterval(600)
    for name in fileNames { try send(history, band, fixture(name)) }
    try send(history, band, workoutFile)
    try history.finish(band)
    await history.settle()
    let again = history.snapshot(band)
    equal("fetch time moved", history.fetchedAt(band, fileID: "5068ed680c0400"), clock.date)
    equal("same number of files", again.fileCount, fileNames.count + 1)
    equal("last fetch moved", again.lastFetched, clock.date)
    equal("same days", again.days, before.days)
    equal("same reported files", again.problems.map(\.id), before.problems.map(\.id))
    equal("battery still unknown", again.battery, nil)
    try history.finish(band)
    await history.settle()
    equal("a finish with nothing new changes nothing", history.snapshot(band).days, before.days)

    // MARK: a file that grows

    section("growing file")
    // The minute file of the 14th comes again under its id with one more record: a copy of its
    // first one (16 bytes after the id, a pad byte and the 6-byte header: 12 steps, 9 m, 3 kcal,
    // heart rate 72), which is then the fourth minute of the day.
    do {
        let v4 = [UInt8](fixture("daily details v4").dropLast(4))
        try send(history, band, withCRC(v4 + Array(v4[14 ..< 30])))
        try history.finish(band)
        await history.settle()
        equal("still one row for the day", history.snapshot(band).days.filter { $0.day.string == "2025-10-14" }.count, 1)
        let d = day(history, band, "2025-10-14")
        equal("the new minute counts", [d?.steps, d?.distanceMeters, d?.activeCalories], [16407, 1252, 69])
        // 72, 180, 72 and the evening's 58, 55, 60: mean 82.8.
        equal("and its heart rate", [d?.hrMin, d?.hrAvg, d?.hrMax], [55, 83, 180])
        equal("same number of files", history.snapshot(band).fileCount, fileNames.count + 1)
        equal("the other days are as before", history.snapshot(band).days.filter { $0.day.string != "2025-10-14" },
              before.days.filter { $0.day.string != "2025-10-14" })
    }

    // MARK: manual readings

    section("manual readings")
    // The band sends the manual samples file again under the same id with another reading in
    // it: that reading is added, the four from before stay.
    try send(history, band, manualAgain)
    try history.finish(band)
    await history.settle()
    equal("reading added", day(history, band, "2024-01-18")?.readings.map(\.value), [99, 28, 3674, 3673, 88])
    equal("its kind", day(history, band, "2024-01-18")?.readings.last?.kind, "heart_rate")
    try send(history, band, manualAgain)
    try history.finish(band)
    await history.settle()
    equal("the same file twice adds nothing", day(history, band, "2024-01-18")?.readings.count, 5)

    // Both copies arrive before either was parsed (two fetches in one session): nothing is lost.
    do {
        let quick = try MacHistory(storeURL: nil, now: { clock.date })
        try send(quick, band, fixture("manual samples v2"))
        try send(quick, band, manualAgain)
        try quick.finish(band)
        await quick.settle()
        equal("replaced before parsing: all five", day(quick, band, "2024-01-18")?.readings.map(\.value), [99, 28, 3674, 3673, 88])
        equal("one file", quick.snapshot(band).fileCount, 1)
    }

    // MARK: live readings

    section("samples")
    do {
        let live = try MacHistory(storeURL: nil, now: { clock.date })
        let noon = clock.date
        let reading = SampleDraft(kind: "live", ts: noon, steps: 1200, calories: 90, heartRate: 71, standingHours: 2)
        try live.store(band, sample: reading)
        try live.store(band, sample: reading)
        try live.store(band, sample: SampleDraft(kind: "live", ts: noon.addingTimeInterval(0.4), steps: 1210, calories: 91, heartRate: 73, standingHours: 2))
        try live.store(band, sample: SampleDraft(kind: "live", ts: noon.addingTimeInterval(120), steps: 1500, calories: 99, heartRate: 255, standingHours: 2))
        try live.store(band, sample: .battery(64, at: noon))
        try live.store(band, sample: .battery(63, at: noon.addingTimeInterval(120)))
        try live.store(other, sample: SampleDraft(kind: "live", ts: noon, steps: 7, calories: 1, heartRate: 60, standingHours: 0))
        try live.finish(band)
        await live.settle()
        let exported = json(try live.exportJSON(band))
        // Two live rows (the first second was sent three times) and two battery rows.
        equal("one row per second and kind", (exported["samples"] as? [[String: Any]])?.count, 4)
        let liveRows = (exported["samples"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "live" }
        equal("the later reading of a second wins", liveRows.map { $0["steps"] as? Int }, [1210, 1500])
        equal("out-of-range pulse exports as missing without dropping steps", liveRows.map { $0["heart_rate"] as? Int }, [73, 0])
        let snapshot = live.snapshot(band)
        equal("one day", snapshot.days.count, 1)
        equal("latest step count", snapshot.days.first?.steps, 1500)
        equal("standing hours", snapshot.days.first?.standingHours, 2)
        // 73 bpm in one minute; the reading without a pulse adds none.
        equal("heart rate from live readings", [snapshot.days.first?.hrMin, snapshot.days.first?.hrMax], [73, 73])
        equal("battery", snapshot.battery, MacHistoryBattery(level: 63, at: noon.addingTimeInterval(120)))
        equal("the other band's reading stays its own", live.snapshot(other).days.first?.steps, 7)
        // A battery level alone is not a day of history.
        let quiet = try MacHistory(storeURL: nil, now: { clock.date })
        try quiet.store(band, sample: .battery(50, at: noon))
        try quiet.finish(band)
        await quiet.settle()
        equal("battery only: no day", quiet.snapshot(band).days.count, 0)
        equal("battery only: level shown", quiet.snapshot(band).battery?.level, 50)
    }

    // MARK: files that cannot be read

    section("unreadable files")
    do {
        let broken = try MacHistory(storeURL: nil, now: { clock.date })
        // One byte of the body changed after the CRC was made.
        var bytes = [UInt8](fixture("daily details v4"))
        bytes[20] ^= 0x40
        try send(broken, band, Data(bytes))
        // A file kind the parser does not know (version 99 of the daily summary) is kept, not a problem.
        try send(broken, band, fixture("unsupported version 99"))
        try broken.finish(band)
        await broken.settle()
        let snapshot = broken.snapshot(band)
        equal("both files kept", snapshot.fileCount, 2)
        equal("the damaged one is reported", snapshot.problems.map(\.status), ["crc"])
        equal("by its id", snapshot.problems.first?.id, "5068ed680c0400")
        equal("and gives no day", snapshot.days.count, 0)
        check("it counts as stored", broken.fetchedAt(band, fileID: "5068ed680c0400") != nil)
        equal("no store error", broken.lastError, nil)
        // The band sends it whole the next time: the problem goes away.
        try send(broken, band, fixture("daily details v4"))
        try broken.finish(band)
        await broken.settle()
        equal("whole again", broken.snapshot(band).problems.count, 0)
        equal("and shown", broken.snapshot(band).days.first?.steps, 16395)
    }

    // MARK: export

    section("export")
    let exportedData = try history.exportJSON(band, at: clock.date)
    let exported = json(exportedData)
    let text = String(decoding: exportedData, as: UTF8.self)
    equal("schema", exported["schema"] as? String, "freeband.history.v1")
    equal("export time", exported["exported_at"] as? String, "2025-10-15T09:10:00Z")
    check("the band's identifier is not in it", !text.contains(band.uuidString))
    let days = exported["days"] as? [[String: Any]] ?? []
    equal("days, oldest first", days.compactMap { $0["day"] as? String },
          ["2023-11-14", "2024-01-18", "2025-10-13", "2025-10-14", "2025-10-15", "2026-04-24", "2026-08-19"])
    if let d = days.first(where: { $0["day"] as? String == "2025-10-14" }) {
        equal("steps", d["steps"] as? Int, 16407)
        equal("distance", d["distance_m"] as? Int, 1252)
        equal("offset", d["utc_offset_minutes"] as? Int, 180)
        equal("heart rate", (d["heart_rate"] as? [String: Any])?["max"] as? Int, 180)
        check("a value the band did not send is left out", d["total_kcal"] == nil && d["standing_hours"] == nil)
        let minutes = d["minutes"] as? [String: Any]
        let steps = minutes?["steps"] as? [Any] ?? []
        equal("1440 minutes", steps.count, 1440)
        equal("minute values", steps.prefix(4).map { $0 as? Int }, [12, 16383, 0, 12])
        check("a minute without a record is null", steps.count > 4 && steps[4] is NSNull)
        // The second minute has no SpO2 (the band wrote 0).
        check("an unmeasured minute is null", ((minutes?["spo2"] as? [Any])?[1]) is NSNull)
    } else {
        check("the 14th is exported", false)
    }
    let sleeps = exported["sleeps"] as? [[String: Any]] ?? []
    equal("three sleeps", sleeps.count, 3)
    equal("bed times", sleeps.compactMap { $0["bed_time"] as? String }.first, "2025-10-13T18:26:40Z")
    equal("stage names", ((sleeps.first?["stages"] as? [[String: Any]]) ?? []).compactMap { $0["stage"] as? String }, ["deep", "light"])
    equal("sleeping heart rate", ((sleeps.last?["heart_rate"] as? [String: Any])?["values"] as? [Int]), [58, 55, 60])
    equal("manual readings", (exported["manual_readings"] as? [Any])?.count, 6)
    equal("workouts", ((exported["workouts"] as? [[String: Any]])?.first?["distance_m"]) as? Int, 4500)

    // MARK: on disk

    section("on disk")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("machistory-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("History.store")
    do {
        let disk = try MacHistory(storeURL: url, now: { clock.date })
        await disk.settle()
        try send(disk, band, fixture("daily details v4"))
        try disk.store(band, sample: .battery(80, at: clock.date))
        // The app quits before the session finished.
        equal("stored, not yet parsed", disk.snapshot(band).days.count, 0)
    }
    do {
        let reopened = try MacHistory(storeURL: url, now: { clock.date })
        equal("the file survived", reopened.fetchedAt(band, fileID: "5068ed680c0400"), clock.date)
        await reopened.settle()
        equal("parsed at the next launch", day(reopened, band, "2025-10-14")?.steps, 16395)
        equal("the reading survived", reopened.snapshot(band).battery?.level, 80)
    }
    check("the store is a local file", FileManager.default.fileExists(atPath: url.path))
}

Task { @MainActor in
    do {
        try await run()
    } catch {
        failed += 1
        print("FAIL \(group) :: threw \(error)")
    }
    print("\(passed) passed, \(failed) failed")
    exit(failed == 0 ? 0 : 1)
}
dispatchMain()
