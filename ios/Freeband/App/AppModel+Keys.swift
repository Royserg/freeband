import BackgroundTasks
import Combine
import Foundation
import SwiftData
import SwiftUI
import UIKit
import UserNotifications

/// Adding and removing bands and their keys, and deleting everything.
@MainActor
extension AppModel {
    // MARK: keys

    /// Adds one band per MAC for the chosen keys, or adds the keys to a band already added.
    /// Keys that worked before stay first; new ones are tried after them.
    @discardableResult
    func add(keys: [BandKey]) -> [Band] {
        guard !isDemo else { return [] }
        var bands = (try? context.fetch(FetchDescriptor<Band>())) ?? []
        var result: [Band] = []
        for group in BandKey.groupedByBand(keys) {
            let lead = group[0]
            let match = bands.first { band in
                if let a = band.mac.flatMap(BandKey.address), let b = lead.mac.flatMap(BandKey.address) { return a == b }
                return band.name == lead.name.trimmingCharacters(in: .whitespaces)
            }
            let band = match ?? Band(name: BandKey.bestName(group), mac: lead.mac)
            if match == nil {
                context.insert(band)
                bands.append(band)
            } else if BandKey.bestName(group).localizedCaseInsensitiveContains("pro"), !band.name.localizedCaseInsensitiveContains("pro") {
                band.name = BandKey.bestName(group)
                band.model = Band.modelCode(for: band.name)
            }
            Vault.setBandKeys(Vault.bandKeys(band.id) + group.map(\.hex), for: band.id)
            if !result.contains(where: { $0.id == band.id }) { result.append(band) }
        }
        try? context.save()
        return result
    }

    enum PairingSaveError: LocalizedError {
        case storage
        var errorDescription: String? { String(localized: "Could not save the band. Unlock this iPhone and try saving again.") }
    }

    func savePairing(name: String, address: String, key: Data, peripheral: UUID?, appDeviceID: String?) throws -> Band {
        guard !isDemo, let mac = BandKey.address(address), key.count == 16 else { throw PairingSaveError.storage }
        let bands = try context.fetch(FetchDescriptor<Band>())
        let existing = bands.first { $0.mac.flatMap(BandKey.address) == mac }
        let band = existing ?? Band(name: name, mac: mac)
        let hex = key.map { String(format: "%02x", $0) }.joined()
        guard Vault.storePairingKey(hex, for: band.id) else { throw PairingSaveError.storage }
        if existing == nil {
            context.insert(band)
            do { try context.save() } catch {
                context.delete(band)
                Vault.removeBandKey(band.id)
                throw PairingSaveError.storage
            }
        }
        if let peripheral {
            UserDefaults.standard.set(appDeviceID, forKey: "localPairing.\(band.id.uuidString)")
            UserDefaults.standard.set(peripheral.uuidString, forKey: "pairedPeripheral.\(band.id.uuidString)")
        }
        UserDefaults.standard.set(band.id.uuidString, forKey: "selectedBand")
        return band
    }

    /// Removes the band with everything stored for it: samples, raw files, derived rows, scores.
    func remove(_ band: Band) {
        let id = band.id
        Vault.removeBandKey(id)
        UserDefaults.standard.removeObject(forKey: "localPairing.\(id.uuidString)")
        UserDefaults.standard.removeObject(forKey: "pairedPeripheral.\(id.uuidString)")
        try? context.delete(model: Sample.self, where: #Predicate { $0.bandID == id })
        try? context.delete(model: ActivityBlob.self, where: #Predicate { $0.bandID == id })
        ActivityIngest.deleteDerived(context: context, bandID: id, includingScores: true)
        pendingRollup[id] = nil
        monitoring = monitoring.filter { !$0.key.hasPrefix(id.uuidString) }
        context.delete(band)
        try? context.save()
        updateHold()
    }

    /// Deletes every observation, raw file, derived row and score; bands, keys and webhooks stay.
    func deleteAllData() {
        try? context.delete(model: Sample.self)
        try? context.delete(model: ActivityBlob.self)
        ActivityIngest.deleteDerived(context: context, bandID: nil, includingScores: true)
        pendingRollup = [:]
        try? context.save()
        setCalibration(nil)
    }
}
