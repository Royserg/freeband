import Foundation
import SwiftData

/// The history of the bands on this Mac: the raw activity files as the band sent them, the rows
/// parsed from them and the live readings, all keyed by the band's UUID in one local store
/// (Application Support, no CloudKit).
///
/// A session calls `store` for each file and reading, then `finish`. A file is on disk when
/// `store` returns, so the caller can let the band forget it. `finish` parses the new files
/// (ActivityIngest) and scores the days they touch (DailyRollup) off the caller's path;
/// `settle()` waits for that. Nothing here talks to a band.
@MainActor
final class MacHistory: ObservableObject {
    /// Goes up when stored history changed; `snapshot(_:)` then reads the store again.
    @Published private(set) var revision = 0
    /// Files are being parsed or days scored.
    @Published private(set) var isProcessing = false
    /// The last failure to save or to read the store, in words, until `clearError()`.
    @Published private(set) var lastError: String?

    let context: ModelContext
    private let container: ModelContainer
    private let ingest: ActivityIngest
    private let now: () -> Date
    private var cache: [UUID: MacHistorySnapshot] = [:]
    private var queued: Set<UUID> = []
    private var queuedAll = false
    private var worker: Task<Void, Never>?

    convenience init() throws {
        try self.init(storeURL: Self.defaultStoreURL())
    }

    /// - storeURL: the store file; nil keeps the store in memory.
    /// - now: the clock (fetch times, and which day is today for the scores).
    init(storeURL: URL?, now: @escaping () -> Date = Date.init) throws {
        let schema = Schema([ActivityBlob.self, MinuteDay.self, DaySummary.self, SleepRecord.self, SleepRR.self,
                             ManualReading.self, DailyScore.self, Workout.self, Sample.self])
        let configuration: ModelConfiguration
        if let storeURL {
            configuration = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, groupContainer: .none,
                                               cloudKitDatabase: .none)
        }
        container = try ModelContainer(for: schema, configurations: configuration)
        context = container.mainContext
        ingest = ActivityIngest(context: context)
        self.now = now
        // Files a session stored but never finished, and files parsed by an older parser.
        queuedAll = true
        startWorker()
    }

    /// `~/Library/Application Support/Freeband/History.store`; the folder is the user's alone.
    static func defaultStoreURL() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        let folder = support.appendingPathComponent("Freeband", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return folder.appendingPathComponent("History.store")
    }

    // MARK: a session

    /// Keeps a complete, CRC-checked activity file. A file that comes again under the same id
    /// replaces the stored copy (today's files grow between fetches) and is parsed again.
    func store(_ id: UUID, file: ActivityFileID, data: Data) throws {
        try saving {
            if let existing = try blob(id, file.hex) {
                if existing.data != data {
                    // A manual samples file keeps its id and carries only the readings taken since
                    // the last fetch, so a copy that was never parsed gives up its readings first.
                    if existing.parsedAt == nil { try keepManualReadings(of: existing) }
                    existing.data = data
                    existing.parsedAt = nil
                    existing.parserVersion = 0
                    existing.parseStatus = ParseStatus.pending.rawValue
                    existing.parseNote = nil
                }
                existing.fetchedAt = now()
            } else {
                let blob = ActivityBlob(bandID: id, id: file, data: data)
                blob.fetchedAt = now()
                context.insert(blob)
            }
        }
    }

    /// Keeps one reading. A reading that comes again (same band, kind and second) updates the
    /// stored one, so a repeated session adds nothing.
    func store(_ id: UUID, sample: SampleDraft) throws {
        try saving {
            let kind = sample.kind
            let from = Date(timeIntervalSince1970: sample.ts.timeIntervalSince1970.rounded(.down))
            let to = from.addingTimeInterval(1)
            let same = try context.fetch(FetchDescriptor<Sample>(
                predicate: #Predicate { $0.bandID == id && $0.kind == kind && $0.ts >= from && $0.ts < to }))
            if let row = same.first {
                row.ts = sample.ts
                row.steps = sample.steps
                row.calories = sample.calories
                row.heartRate = sample.heartRate
                row.standingHours = sample.standingHours
                row.level = sample.level
                for extra in same.dropFirst() { context.delete(extra) }
            } else {
                context.insert(Sample(bandID: id, draft: sample))
            }
        }
    }

    /// When the stored copy of a file was fetched; nil when there is none (or the store cannot
    /// be read, so the file is fetched again rather than taken for stored).
    func fetchedAt(_ id: UUID, fileID: String) -> Date? {
        do {
            return try blob(id, fileID.lowercased())?.fetchedAt
        } catch {
            lastError = Self.describe(error)
            return nil
        }
    }

    /// The session is over: the band's new files are parsed and their days scored.
    func finish(_ id: UUID) throws {
        try saving {}
        changed(id)
        queued.insert(id)
        startWorker()
    }

    /// Returns when everything stored so far has been parsed and scored.
    func settle() async {
        while let worker { await worker.value }
    }

    func clearError() {
        lastError = nil
    }

    // MARK: reading

    /// What the store holds for one band, read once per change.
    func snapshot(_ id: UUID) -> MacHistorySnapshot {
        if let hit = cache[id] { return hit }
        var made: MacHistorySnapshot
        do {
            made = try load(id)
        } catch {
            made = MacHistorySnapshot()
            made.loadError = Self.describe(error)
        }
        cache[id] = made
        return made
    }

    static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    // MARK: rows

    private func blob(_ bandID: UUID, _ hex: String) throws -> ActivityBlob? {
        try context.fetch(FetchDescriptor<ActivityBlob>(predicate: #Predicate { $0.bandID == bandID && $0.fileID == hex })).first
    }

    private func keepManualReadings(of blob: ActivityBlob) throws {
        guard blob.type == Int(ActivityFileID.FileType.activity), blob.subtype == Int(ActivityFileID.Subtype.manualSamples) else { return }
        let bandID = blob.bandID
        for reading in IngestMapper.map(ActivityParser.parse(blob.data), fileHex: blob.fileID).manual {
            let ts = reading.ts
            let kind = reading.kind
            let stored = try context.fetchCount(FetchDescriptor<ManualReading>(
                predicate: #Predicate { $0.bandID == bandID && $0.ts == ts && $0.kind == kind }))
            if stored == 0 { context.insert(ManualReading(bandID: bandID, draft: reading)) }
        }
    }

    /// Runs `change` and saves. On a failure nothing of it stays in the context, so a file that
    /// did not reach the disk is not reported as stored.
    private func saving(_ change: () throws -> Void) throws {
        do {
            try change()
            try context.save()
        } catch {
            context.rollback()
            lastError = Self.describe(error)
            throw error
        }
    }

    private func changed(_ id: UUID?) {
        if let id { cache[id] = nil } else { cache = [:] }
        revision += 1
    }

    // MARK: parsing and scoring

    private func startWorker() {
        guard worker == nil else { return }
        isProcessing = true
        worker = Task { await self.drain() }
    }

    private func drain() async {
        while queuedAll || !queued.isEmpty {
            if queuedAll {
                queuedAll = false
                queued = []
                await process(nil)
            } else {
                await process(queued.removeFirst())
            }
        }
        worker = nil
        isProcessing = false
    }

    /// Parses the pending files of one band (nil: of every band) and scores from the earliest
    /// day they touch. A file the parser rejects keeps its status and note (`snapshot.problems`).
    private func process(_ bandID: UUID?) async {
        let summary = await ingest.ingestPending(bandID: bandID)
        var from = summary.earliestTouched
        do {
            if bandID == nil, DailyRollup.isStale(context: context) {
                let first = DayKey.current(now()).adding(days: -(DailyRollup.maxDays - 1))
                for band in Set(try context.fetch(FetchDescriptor<DailyScore>()).map(\.bandID)) { from[band] = first }
            }
            let profile = Profile.load()
            for (band, day) in from {
                DailyRollup.recompute(context: context, bandID: band, from: day, now: now(), profile: profile)
            }
            try context.save()
        } catch {
            context.rollback()
            lastError = Self.describe(error)
        }
        changed(bandID)
    }
}
