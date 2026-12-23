import BackgroundTasks
import Combine
import Foundation
import SwiftData
import SwiftUI
import UIKit
import UserNotifications

/// Syncing without the user: background refresh, the held session's events, finishing a sync
/// after the app left the screen, and what follows a night (the morning summary, the sleep
/// summary for the band). The state lives in AppModel.
@MainActor
extension AppModel {
    // MARK: background sync

    static let backgroundRefreshID = "dev.cobanov.freeband.sync"
    /// A sync nobody asked for runs when the last complete one is older than this,
    static let backgroundSyncAfter: TimeInterval = 60 * 60
    /// and at most this often, so a band that can't be synced isn't asked on every event.
    static let backgroundSyncRetry: TimeInterval = 15 * 60

    /// Once, while the app launches (FreebandApp.init): iOS runs this now and then while the app
    /// is in the background, more often for an app that is opened often.
    static func registerBackgroundRefresh() {
        let now = Date()
        assert(backgroundSyncDue(lastSync: nil, lastAttempt: .distantPast, now: now))
        assert(!backgroundSyncDue(lastSync: now.addingTimeInterval(-backgroundSyncAfter + 1), lastAttempt: .distantPast, now: now))
        assert(!backgroundSyncDue(lastSync: nil, lastAttempt: now.addingTimeInterval(-backgroundSyncRetry + 1), now: now))
        assert(backgroundSyncDue(lastSync: now.addingTimeInterval(-backgroundSyncAfter), lastAttempt: now.addingTimeInterval(-backgroundSyncRetry), now: now))
        BGTaskScheduler.shared.register(forTaskWithIdentifier: backgroundRefreshID, using: .main) { task in
            MainActor.assumeIsolated {
                guard let model = AppModel.shared else { return task.setTaskCompleted(success: false) }
                model.scheduleBackgroundRefresh()
                let work = Task {
                    let success = await model.backgroundSync("background refresh")
                    task.setTaskCompleted(success: success && !Task.isCancelled)
                }
                task.expirationHandler = { work.cancel() }
            }
        }
    }

    func scheduleBackgroundRefresh() {
        guard !isDemo else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundRefreshID)
        request.earliestBeginDate = Date().addingTimeInterval(Self.backgroundSyncAfter)
        do { try BGTaskScheduler.shared.submit(request) }
        catch { link.note("background refresh scheduling unavailable") }
    }

    /// With Stay connected on, Bluetooth events wake the app: the held session opening (the band
    /// came back in range) and the band reporting a change (put on, woke up, on the charger).
    /// Each is a chance to sync before the user opens the app.
    func watchHeldSession() {
        link.$holdState.removeDuplicates().filter { $0 == .connected }
            .sink { [weak self] _ in Task { await self?.backgroundSync("held session opened") } }
            .store(in: &watchers)
        link.$deviceState.dropFirst().removeDuplicates()
            .sink { [weak self] _ in Task { await self?.backgroundSync("band state changed") } }
            .store(in: &watchers)
    }

    /// Syncs the selected band if its last complete sync is old. Returns when the session ended.
    @discardableResult
    func backgroundSync(_ reason: String, now: Date = Date()) async -> Bool {
        guard !Task.isCancelled, Self.shared === self, !isDemo, UserDefaults.standard.bool(forKey: "onboarded"),
              let band = selectedBand(), !link.phase.isBusy else { return false }
        guard Self.backgroundSyncDue(lastSync: band.lastSyncAt, lastAttempt: lastBackgroundSync, now: now) else { return true }
        guard start(band, .sync) else { return false }
        let token = link.sessionToken
        lastBackgroundSync = now
        link.note("background sync: \(reason)")
        return await finishInBackground(token)
    }

    /// The morning summary: once a day, the first time a sync that ran in the background brings
    /// today's scores, a notification says how the day starts. Nothing while the app is in front
    /// (the scores are on screen) and nothing unless notifications are allowed (Stay connected
    /// asks for them).
    func notifyMorningSummary(_ bandID: UUID) async {
        guard !isDemo, Self.shared === self, UIApplication.shared.applicationState == .background else { return }
        let today = DayKey.current(Date()).index
        let lastAccepted = UserDefaults.standard.object(forKey: "morningSummaryDay") as? Int
        guard summaryDelivery.begin(day: today, lastAccepted: lastAccepted) else { return }
        var accepted = false
        defer {
            if let day = summaryDelivery.finish(accepted: accepted) {
                UserDefaults.standard.set(day, forKey: "morningSummaryDay")
            }
        }
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard [.authorized, .provisional, .ephemeral].contains(status),
              Self.shared === self, UIApplication.shared.applicationState == .background,
              DayKey.current().index == today else { return }
        let scores = try? context.fetch(FetchDescriptor<DailyScore>(predicate: #Predicate { $0.bandID == bandID && $0.dayIndex == today }))
        guard let score = scores?.first, score.recoveryScore != nil || score.sleepScore != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = score.recoveryScore.map { DayVerdict(recovery: Double($0)).word }
            ?? score.sleepScore.map { ScoreBand.sleep(Double($0)).word } ?? ""
        content.body = [score.recoveryScore.map { "\(ScoreKind.recovery.name) \($0)" }, score.sleepScore.map { "\(ScoreKind.sleep.name) \($0)" }]
            .compactMap { $0 }.joined(separator: " · ")
        do {
            try await center.add(UNNotificationRequest(identifier: "morning-summary", content: content, trigger: nil))
            accepted = true
        } catch {
            link.note("morning summary unavailable, retry on next sync")
        }
    }


    func writeBackSleep(_ bandID: UUID) {
        guard !isDemo, UserDefaults.standard.bool(forKey: Self.sleepToBandKey) else { return }
        let today = DayKey.current(Date()).index
        let nights = (try? context.fetch(FetchDescriptor<SleepRecord>(
            predicate: #Predicate { $0.bandID == bandID && $0.dayIndex == today && !$0.isNap }))) ?? []
        guard let night = nights.max(by: { $0.wakeTime.timeIntervalSince($0.bedTime) < $1.wakeTime.timeIntervalSince($1.bedTime) }),
              UserDefaults.standard.double(forKey: "sleepToBandWake.\(bandID.uuidString)") != night.wakeTime.timeIntervalSince1970 else { return }
        let scores = try? context.fetch(FetchDescriptor<DailyScore>(predicate: #Predicate { $0.bandID == bandID && $0.dayIndex == today }))
        let metrics = scores?.first?.result?.sleep.metrics
        guard let asleep = metrics.map({ Int($0.totalSleepMinutes.rounded()) }) ?? night.totalSleepMinutes, asleep > 0 else { return }
        let section = SleepResultSection(bedTime: night.bedTime, wakeTime: night.wakeTime, tzQuarterHours: night.tzOffsetMinutes / 15,
                                         minutesAsleep: asleep, averageHeartRate: metrics?.hrAverage.map { Int($0.rounded()) },
                                         averageSpO2: metrics?.spo2Average.map { Int($0.rounded()) }, extra: nil)
        let wake = night.wakeTime.timeIntervalSince1970
        let token = link.lastCompletedToken
        // After the session that just ended has let go of the band.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, Self.shared === self, !self.link.phase.isBusy, self.link.lastCompletedToken == token,
                  UserDefaults.standard.bool(forKey: Self.sleepToBandKey), let band = self.band(bandID) else { return }
            self.sleepWriteBack = (bandID, wake)
            guard self.start(band, .send([MiAuth.sleepResultCommand([section])])) else {
                self.sleepWriteBack = nil
                return
            }
            self.link.note("sleep summary → band: \(asleep) min asleep")
        }
    }

    static func backgroundSyncDue(lastSync: Date?, lastAttempt: Date, now: Date) -> Bool {
        if let lastSync, now.timeIntervalSince(lastSync) < backgroundSyncAfter { return false }
        return now.timeIntervalSince(lastAttempt) >= backgroundSyncRetry
    }

    private func ownsSession(_ token: Int) -> Bool {
        SessionPolicy.owns(token, current: link.sessionToken, busy: link.phase.isBusy)
    }

    @discardableResult
    func waitForSession(_ token: Int) async -> BandLink.Outcome? {
        guard !Task.isCancelled else { return nil }
        guard ownsSession(token) else { return link.lastCompletedToken == token ? link.lastOutcome : nil }
        let result = link.$lastOutcome.filter { [link] _ in link.lastCompletedToken == token }
        for await outcome in result.values { return outcome }
        return nil
    }

    /// A scene transition can join the refresh handler's work. Only its owner may expire it.
    @discardableResult
    func finishInBackground(_ token: Int) async -> Bool {
        guard ownsSession(token), protectedRun != token else {
            return await waitForSession(token) == .complete
        }
        endSyncBackgroundTask()
        protectedRun = token
        syncBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Sync") { [weak self] in
            guard let self, self.protectedRun == token else { return }
            if self.ownsSession(token) { self.stop() }
            self.endSyncBackgroundTask()
        }
        let outcome = await waitForSession(token)
        if Task.isCancelled, ownsSession(token) { stop() }
        // A released channel takes two seconds to reopen. A sleep write-back can start meanwhile.
        if !Task.isCancelled, protectedRun == token { try? await Task.sleep(for: .seconds(3)) }
        if protectedRun == token { endSyncBackgroundTask() }
        return !Task.isCancelled && outcome == .complete
    }

    func endSyncBackgroundTask() {
        protectedRun = nil
        guard syncBackgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(syncBackgroundTask)
        syncBackgroundTask = .invalid
    }
}
