// MacAppLogic: which keys the Mac app keeps after a login or a pairing, and what the user reads
// when a session ends. No Bluetooth, no Keychain, no view.
//
//   cd macos/tests/app && F=../../../ios/Freeband && swiftc -swift-version 5 -target arm64-apple-macos14 \
//     $F/Band/*.swift $F/Data/*.swift $F/Analytics/*.swift ../../Sources/MacCredentials.swift ../../Sources/MacAppLogic.swift \
//     main.swift -o /tmp/macapp && /tmp/macapp
//
// The expectations are written by hand from docs/BIND.md sections 7, 11.3, 11.4 and 11.5. The
// statuses are the sentences `BandLink.MacBind` gives (macos/tests/link checks those).
import Foundation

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

func key(_ byte: UInt8) -> Data { Data(repeating: byte, count: 16) }

func bound(_ authKey: Data, appDeviceID: String) -> MiBind.Bound {
    let keys = MiAuth.SessionKeys(decryptionKey: key(1), encryptionKey: key(2), decryptionNonce: Data(count: 4), encryptionNonce: Data(count: 4))
    let info = MiBind.BandInfo(verifyMode: 2, oobMode: 3, serialNumber: "SERIAL-0001-TEST", mac: "AA:BB:CC:DD:5E:6F", model: "M0000", did: "did-0123456789")
    return MiBind.Bound(authKey: authKey, keys: keys, appDeviceID: appDeviceID, info: info)
}

section("the key order after a confirmed login")
do {
    let record = MacCredentials.Record(keys: [key(0xA1), key(0xB2), key(0xC3)], appDeviceID: "mac-1")
    let third = MacAppLogic.confirmed(record, keyIndex: 2)
    check("the key that worked is first, the others keep their order", third.keys == [key(0xC3), key(0xA1), key(0xB2)])
    check("the app device id stays", third.appDeviceID == "mac-1")
    check("the first key: nothing changes", MacAppLogic.confirmed(record, keyIndex: 0) == record)
    check("an index outside the record: nothing changes", MacAppLogic.confirmed(record, keyIndex: 3) == record)
}

section("the record after a confirmed pairing")
do {
    let fresh = MacAppLogic.bound(bound(key(0xD4), appDeviceID: "mac-1"), replacing: nil)
    check("only the new key", fresh == MacCredentials.Record(keys: [key(0xD4)], appDeviceID: "mac-1"))

    let old = MacCredentials.Record(keys: [key(0xA1), key(0xB2)], appDeviceID: nil)
    let merged = MacAppLogic.bound(bound(key(0xD4), appDeviceID: "mac-1"), replacing: old)
    check("the new key is tried first and the earlier keys stay", merged.keys == [key(0xD4), key(0xA1), key(0xB2)])
    check("the new app device id", merged.appDeviceID == "mac-1")

    let again = MacAppLogic.bound(bound(key(0xA1), appDeviceID: "mac-2"), replacing: old)
    check("a key is not kept twice", again.keys == [key(0xA1), key(0xB2)] && again.appDeviceID == "mac-2")
}

typealias Facts = MacSessionFacts

section("a probe")
do {
    let server = "Probe: " + BandLink.MacBind.explain(.serverBindRequired)
    let answered = MacAppLogic.verdict(.probe, .complete, Facts(status: server))
    check("an answered probe is never a success, also when the link says complete", answered.tone == .info && answered.title == "The band answered")
    check("the band's answer is the text", answered.detail == server)

    let silent = MacAppLogic.verdict(.probe, .failed(.pairingInconclusive),
                                     Facts(status: "Inconclusive: The band did not answer in time. The band did not say how it pairs."))
    check("no answer is inconclusive", silent.tone == .warning && silent.title == "Inconclusive")

    let off = MacAppLogic.verdict(.probe, .failed(.bluetoothOff), Facts())
    check("a probe that could not run says so, with the Mac's sentence",
          off.tone == .error && off.title == "The band was not asked" && off.detail.contains("System Settings"))
}

section("a pairing")
do {
    let paired = MacAppLogic.verdict(.pair, .complete, Facts(status: "Paired with the band. Connect again to log in with the new key."))
    check("the band's confirmation is the only success", paired.tone == .good && paired.title == "Paired")

    let already = "The band is already paired with a phone or an app (HAVE_BOUND). Freeband does not unpair or reset a band: use the key of that pairing. No key was saved."
    let refused = MacAppLogic.verdict(.pair, .failed(.pairingFailed), Facts(status: already))
    check("a refusal", refused.tone == .error && refused.title == "Not paired" && refused.detail == already)

    let open = MacAppLogic.verdict(.pair, .failed(.pairingInconclusive), Facts(status: "Inconclusive: …"))
    check("inconclusive is neither a success nor a refusal", open.tone == .warning && open.title == "Inconclusive")

    let stoppedLate = MacAppLogic.verdict(.pair, .failed(.pairingInconclusive), Facts(stopped: true, status: "Inconclusive: Stopped by the user. …"))
    check("a stop after the proof was sent stays inconclusive", stoppedLate.title == "Inconclusive" && stoppedLate.tone == .warning)

    let stoppedEarly = MacAppLogic.verdict(.pair, .failed(.notRead), Facts(stopped: true, status: "Stopped by the user. No pairing command was sent."))
    check("a stop before that is a stop", stoppedEarly.tone == .info && stoppedEarly.title == "Stopped")

    let lost = MacAppLogic.verdict(.pair, .failed(.disconnected), Facts(status: "The connection ended (disconnected). …"))
    check("a lost link before the proof", lost.tone == .error && lost.title == "Not paired")
}

// The link ends a check or a live session as complete at its time limit also when nothing
// arrived (BandLink.completion), so the words follow what arrived.
section("a check")
do {
    let both = MacAppLogic.verdict(.check, .complete, Facts(battery: true, stats: true, readingsStored: 2))
    check("battery and statistics arrived", both.tone == .good && both.title == "Check complete"
          && both.detail.contains("2 readings are stored in the history."))

    let nothing = MacAppLogic.verdict(.check, .complete, Facts())
    check("complete with nothing read is not a complete check", nothing.tone == .warning && nothing.title == "Logged in, nothing read")

    let batteryOnly = MacAppLogic.verdict(.check, .complete, Facts(battery: true, readingsStored: 1))
    check("the missing reading is named", batteryOnly.tone == .warning && batteryOnly.title == "Logged in, readings missing"
          && batteryOnly.detail.contains("no live statistics") && batteryOnly.detail.contains("1 reading is stored"))

    let statsOnly = MacAppLogic.verdict(.check, .complete, Facts(stats: true))
    check("the other way round", statsOnly.title == "Logged in, readings missing" && statsOnly.detail.contains("no battery level"))

    let stopped = MacAppLogic.verdict(.check, .complete, Facts(stopped: true, battery: true, stats: true))
    check("a stop after the readings is a stop, not a success", stopped.title == "Stopped" && stopped.tone == .info)

    let stoppedEmpty = MacAppLogic.verdict(.check, .complete, Facts(stopped: true))
    check("a stop with nothing read keeps the warning", stoppedEmpty.title == "Stopped" && stoppedEmpty.tone == .warning
          && stoppedEmpty.detail.contains("no battery level and no live statistics"))

    let unsaved = MacAppLogic.verdict(.check, .complete, Facts(battery: true, stats: true, readingsStored: 1, storeFailures: 1))
    check("a reading that was not stored", unsaved.tone == .warning && unsaved.title == "Not everything was stored"
          && unsaved.detail.contains("1 item could not be stored"))

    let noStore = MacAppLogic.verdict(.check, .complete, Facts(battery: true, stats: true, historyOpen: false))
    check("no history store", noStore.detail.contains("Nothing was stored: the history store did not open."))

    let dropped = MacAppLogic.verdict(.check, .failed(.disconnected), Facts(battery: true, readingsStored: 1))
    check("a failure after a reading says what was kept", dropped.tone == .error && dropped.detail.contains("1 reading is stored"))
}

section("a live session")
do {
    let live = MacAppLogic.verdict(.live, .complete, Facts(battery: true, stats: true, readingsStored: 40))
    check("statistics arrived", live.tone == .good && live.title == "Live reading ended" && live.detail.contains("40 readings are stored"))

    let silent = MacAppLogic.verdict(.live, .complete, Facts(battery: true, readingsStored: 1))
    check("complete without statistics is not a live reading", silent.tone == .warning && silent.title == "Logged in, no live readings")

    let stopped = MacAppLogic.verdict(.live, .complete, Facts(stopped: true, stats: true, readingsStored: 3))
    check("a stop", stopped.title == "Stopped" && stopped.tone == .info && stopped.detail.contains("3 readings are stored"))

    let early = MacAppLogic.verdict(.live, .failed(.notRead), Facts(stopped: true))
    check("a stop before the login", early.tone == .info && early.title == "Stopped")
    check("no read without a stop is a failure", MacAppLogic.verdict(.live, .failed(.notRead), Facts()).tone == .error)
}

// A complete sync says that the band sent the files the sync asked for. Whether this Mac
// stored them is counted by the app.
section("a sync")
do {
    let synced = MacAppLogic.verdict(.sync, .complete, Facts(battery: true, stats: true, readingsStored: 2, filesStored: 3))
    check("every file stored", synced.tone == .good && synced.title == "Sync complete"
          && synced.detail.contains("3 files are stored on this Mac.") && synced.detail.contains("Nothing was deleted on the band."))

    let lostFile = MacAppLogic.verdict(.sync, .complete, Facts(stats: true, filesStored: 2, storeFailures: 1))
    check("a file that was not stored: no complete sync", lostFile.title == "Not everything was stored" && lostFile.tone == .warning
          && lostFile.detail.contains("2 files are stored") && lostFile.detail.contains("1 item could not be stored")
          && lostFile.detail.contains("stays on the band"))

    let none = MacAppLogic.verdict(.sync, .complete, Facts(stats: true))
    check("no file was due", none.title == "Sync complete" && none.detail.contains("No file was stored on this Mac."))

    let noPulse = MacAppLogic.verdict(.sync, .complete, Facts(filesStored: 1))
    check("files without statistics", noPulse.detail.contains("1 file is stored") && noPulse.detail.contains("No live statistics arrived."))

    let partial = MacAppLogic.verdict(.sync, .partial("3 of 5 files received."), Facts(filesStored: 3))
    check("a partial sync keeps its reason", partial.tone == .warning && partial.title == "Partly done"
          && partial.detail == "3 of 5 files received. 3 files are stored on this Mac.")

    let stopped = MacAppLogic.verdict(.sync, .partial("1 of 5 files received."), Facts(stopped: true, filesStored: 1))
    check("a stopped sync", stopped.title == "Stopped" && stopped.tone == .warning && stopped.detail.contains("1 file is stored"))
}

section("logins")
do {
    let verified = MacAppLogic.verdict(.verifyKey, .complete, Facts())
    check("a key is verified by the login, whatever was read", verified.tone == .good && verified.title == "Key verified")

    let wrong = MacAppLogic.verdict(.check, .failed(.wrongKey), Facts())
    check("a wrong key says that nothing stored changed", wrong.tone == .error && wrong.detail.contains("was not changed"))

    let unknown = MacAppLogic.verdict(.verifyKey, .failed(.notBound), Facts())
    let rejected = MacAppLogic.verdict(.verifyKey, .failed(.wrongKey), Facts())
    check("NO_BOUND has a distinct explanation from a wrong key",
          unknown.title != rejected.title && unknown.detail != rejected.detail && unknown.detail == BandLink.LinkError.notBound.message)

    check("the pairing status is not used outside a pairing",
          MacAppLogic.verdict(.check, .failed(.notBound), Facts(status: "Paired with the band.")).detail == BandLink.LinkError.notBound.message)
}

section("commands and settings")
do {
    let action = MacAction.watchFace(.plus)
    let cancelled = MacAppLogic.verdict(action, .failed(.watchFace("Stopped")), Facts(stopped: true))
    check("stopping after login does not claim installation", cancelled.tone != .good && cancelled.detail == "Stopped")
    let applied = MacAppLogic.verdict(action, .complete, Facts())
    check("confirmed face is identified, not counted as a sync", applied.tone == .good && applied.detail.contains(PixelFace.plus.title))
    let probe = MacAppLogic.verdict(.checkQuickApps, .complete, Facts(quickAppSummary: "2 packages"))
    check("an app list is not an installed face or a completed install",
          probe.tone == .info && probe.detail == "2 packages" && MacAction.checkQuickApps.face == nil
          && MacAction.checkQuickApps.catalog == .nativeApps && action.catalog == .watchFaces)
    let unavailable = MacAppLogic.verdict(.checkQuickApps, .failed(.appInventory("No response")), Facts())
    check("no app reply is an error", unavailable.tone == .error && unavailable.detail == "No response")

    let sent = MacAppLogic.verdict(.findBand(start: true), .complete, Facts())
    check("a command is sent, not confirmed", sent.title == "Sent" && sent.tone == .info && sent.detail.contains("does not confirm"))

    let noSetting = MacAppLogic.verdict(.readSettings, .complete, Facts())
    check("a read that returned nothing", noSetting.tone == .warning && noSetting.title == "No setting returned")

    let some = MacAppLogic.verdict(.readSettings, .complete, Facts(settingsReturned: 2))
    check("a read that returned part", some.title == "Settings read" && some.tone == .info && some.detail.contains("2 of 3"))
    check("a read that returned all", MacAppLogic.verdict(.readSettings, .complete, Facts(settingsReturned: 3)).tone == .good)

    let written = MacAppLogic.verdict(.writeSetting, .complete, Facts(settingsReturned: 1))
    check("a write the band read back", written.tone == .good && written.title == "Written and read back")

    let blind = MacAppLogic.verdict(.writeSetting, .complete, Facts())
    check("a write without the band's answer", blind.tone == .warning && blind.title == "Written, not read back")
}

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
