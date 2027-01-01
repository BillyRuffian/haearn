import Charts
import HealthKit
import SwiftUI

struct BodyMetricsFeed: Decodable {
    let unit: String
    let entries: [BodyMetricEntry]
    let overview: Overview?

    var latestWeight: BodyMetricEntry? { weightEntries.first }

    var weightEntries: [BodyMetricEntry] {
        overview?.weightEntries ?? entries.filter { $0.weight != nil }
    }

    var measurementEntries: [BodyMetricEntry] {
        overview?.measurementEntries ?? entries.filter { !$0.measurements.isEmpty }
    }

    var weightTrend: [WeighIn] {
        if let overview { return overview.weightTrend }
        let start = Calendar.current.date(byAdding: .day, value: -90, to: .now) ?? .now
        return entries.reversed().filter { $0.measuredAt >= start }.compactMap { entry in
            entry.weight.map { WeighIn(id: entry.id, measuredAt: entry.measuredAt, weight: $0) }
        }
    }

    struct Overview: Decodable {
        let weightEntries: [BodyMetricEntry]
        let measurementEntries: [BodyMetricEntry]
        let weightTrend: [WeighIn]
    }

    struct WeighIn: Decodable, Identifiable {
        let id: Int
        let measuredAt: Date
        let weight: Double
    }
}

enum BodyMeasurement: String, CaseIterable, CodingKey {
    case chestCm, waistCm, hipsCm, leftArmCm, rightArmCm, leftLegCm, rightLegCm

    var label: String {
        switch self {
        case .chestCm: "Chest"
        case .waistCm: "Waist"
        case .hipsCm: "Hips"
        case .leftArmCm: "Left arm"
        case .rightArmCm: "Right arm"
        case .leftLegCm: "Left leg"
        case .rightLegCm: "Right leg"
        }
    }
}

struct BodyMetricEntry: Decodable, Identifiable {
    let id: Int
    let measuredAt: Date
    let notes: String?
    let weight: Double?
    let weightChange: Double?
    let fromAppleHealth: Bool
    let measurements: [BodyMeasurement: Double]

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(Int.self, forKey: .id)
        measuredAt = try values.decode(Date.self, forKey: .measuredAt)
        notes = try values.decodeIfPresent(String.self, forKey: .notes)
        weight = try values.decodeIfPresent(Double.self, forKey: .weight)
        weightChange = try values.decodeIfPresent(Double.self, forKey: .weightChange)
        fromAppleHealth = try values.decodeIfPresent(Bool.self, forKey: .fromAppleHealth) ?? false

        let fields = try decoder.container(keyedBy: BodyMeasurement.self)
        measurements = try BodyMeasurement.allCases.reduce(into: [:]) { result, field in
            result[field] = try fields.decodeIfPresent(Double.self, forKey: field)
        }
    }

    private enum CodingKeys: String, CodingKey { case id, measuredAt, notes, weight, weightChange, fromAppleHealth }
}

struct BodyMetricEdit: Encodable {
    var measuredAt: Date
    var notes: String
    var weight: Double?
    var measurements: [BodyMeasurement: Double]
    let unit: String
    let originalWeight: Double?
    let isNew: Bool

    init(entry: BodyMetricEntry?, unit: String) {
        measuredAt = entry?.measuredAt ?? .now
        notes = entry?.notes ?? ""
        weight = entry?.weight
        measurements = entry?.measurements ?? [:]
        self.unit = unit
        originalWeight = entry?.weight
        isNew = entry == nil
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(measuredAt.formatted(.iso8601), forKey: .measuredAt)
        try values.encode(notes, forKey: .notes)
        if isNew || weight != originalWeight {
            try values.encode(weight, forKey: .weight)
            try values.encode(unit, forKey: .weightUnit)
        }
        var fields = encoder.container(keyedBy: BodyMeasurement.self)
        for field in BodyMeasurement.allCases {
            try fields.encode(measurements[field], forKey: field)
        }
    }

    private enum CodingKeys: String, CodingKey { case measuredAt, notes, weight, weightUnit }
}

struct AppleHealthWeight: Encodable {
    let sampleId: UUID
    let kilograms: Double
    let measuredAt: String
}

extension AppleHealthWeight {
    init?(sample: HKQuantitySample) {
        guard sample.quantityType == HKQuantityType(.bodyMass) else { return nil }
        let kg = sample.quantity.doubleValue(for: .gramUnit(with: .kilo))
        guard kg.isFinite, kg > 0, kg < 500 else { return nil }
        self.init(sampleId: sample.uuid, kilograms: kg, measuredAt: sample.startDate.formatted(.iso8601))
    }

    @MainActor
    static func upload(_ weights: [Self], accountID: Int, consentedAccount: () -> Int?,
                       send: (Int, [Self]) async throws -> Int) async throws -> Int {
        func checkAccess() throws {
            try Task.checkCancellation()
            guard consentedAccount() == accountID else { throw CancellationError() }
        }

        var total = 0
        for start in stride(from: 0, to: weights.count, by: 100) {
            try checkAccess()
            let batch = Array(weights[start..<min(start + 100, weights.count)])
            total += try await send(accountID, batch)
            try checkAccess()
        }
        return total
    }
}

private struct AppleHealthBodyWeight {
    private let store = HKHealthStore()
    private let weightType = HKQuantityType(.bodyMass)

    func requestReadAccess() async throws {
        try await store.requestAuthorization(toShare: [], read: [weightType])
    }

    func recentWeights(now: Date = .now) async throws -> [AppleHealthWeight] {
        let start = Calendar.current.date(byAdding: .day, value: -90, to: now) ?? now
        let period = HKQuery.predicateForSamples(withStart: start, end: now, options: .strictStartDate)
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: weightType, predicate: period)],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        let weights = try await query.result(for: store)
        return weights.compactMap { AppleHealthWeight(sample: $0) }
    }
}

struct BodyMetricsScreen: View {
    @ObservedObject var model: HaearnModel
    @State private var feed: BodyMetricsFeed?
    @State private var entryFilter: EntryFilter = .all
    @State private var deleting: BodyMetricEntry?
    @State private var confirmingHealthSync = false
    @State private var syncingHealth = false
    @State private var healthSyncStatus: String?
    @AppStorage("appleHealthWeightAccountID") private var healthAccountID = 0

    private var account: MobileProfile? {
        guard case let .signedIn(profile) = model.screen else { return nil }
        return profile
    }

    private var accountID: Int? { account?.id }

    private enum EntryFilter: String, CaseIterable {
        case all = "All entries", weight = "Weight", measurements = "Measurements"

        func entries(in feed: BodyMetricsFeed) -> [BodyMetricEntry] {
            switch self {
            case .all: feed.entries
            case .weight: feed.weightEntries
            case .measurements: feed.measurementEntries
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                NavigationLink("Progress photos") { ProgressPhotosScreen(model: model) }
                if let accountID, HKHealthStore.isHealthDataAvailable() {
                    appleHealthControls(accountID: accountID)
                }
                if let feed {
                    if let latest = feed.latestWeight, let weight = latest.weight {
                        Section("Latest weigh-in") {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(weight.formatted(.number.precision(.fractionLength(0...1)))) \(feed.unit)")
                                    .font(.title.weight(.semibold).monospacedDigit())
                                Text(latest.measuredAt, format: .dateTime.day().month().year())
                                    .foregroundStyle(.secondary)
                                if latest.fromAppleHealth {
                                    Label("Apple Health", systemImage: "heart").font(.caption)
                                }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Latest bodyweight")
                            .accessibilityValue("\(weight.formatted()) \(feed.unit), \(latest.measuredAt.formatted(date: .abbreviated, time: .omitted))")
                            .accessibilityIdentifier("latest-bodyweight")
                        }
                    }
                    if !feed.weightTrend.isEmpty {
                        Section("90-day bodyweight trend (\(feed.unit))") {
                            Chart(feed.weightTrend) { item in
                                LineMark(x: .value("Date", item.measuredAt), y: .value("Bodyweight", item.weight))
                                PointMark(x: .value("Date", item.measuredAt), y: .value("Bodyweight", item.weight))
                                    .accessibilityLabel(item.measuredAt.formatted(date: .abbreviated, time: .omitted))
                                    .accessibilityValue("\(item.weight.formatted()) \(feed.unit)")
                            }
                            .chartYScale(domain: .automatic(includesZero: false))
                            .frame(height: 180)
                        }
                    }
                    Section("Recent entries") {
                        Picker("Show", selection: $entryFilter) {
                            ForEach(EntryFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .accessibilityIdentifier("body-metric-filter")
                        let entries = entryFilter.entries(in: feed)
                        if entries.isEmpty {
                            Text("No matching entries").foregroundStyle(.secondary)
                        }
                        ForEach(entries) { entry in
                            NavigationLink {
                                BodyMetricEditor(model: model, entry: entry, unit: feed.unit, refresh: load)
                            } label: {
                                entryLabel(entry, unit: feed.unit)
                            }
                            .accessibilityIdentifier("body-metric-entry")
                            .swipeActions(allowsFullSwipe: false) {
                                Button("Delete", role: .destructive) { deleting = entry }
                            }
                        }
                    }
                } else if model.busy {
                    ProgressView()
                } else {
                    Button("Load body metrics") { Task { await load() } }
                }
            }
            .navigationTitle("Progress")
            .toolbar {
                if let unit = feed?.unit {
                    NavigationLink {
                        BodyMetricEditor(model: model, entry: nil, unit: unit, refresh: load)
                    } label: {
                        Label("Log body metrics", systemImage: "plus")
                    }
                }
            }
            .task(id: accountID) {
                feed = nil
                entryFilter = .all
                healthSyncStatus = nil
                await load()
                if let accountID, healthAccountID == accountID {
                    await syncAppleHealth(accountID: accountID, justLoaded: true)
                }
            }
            .refreshable {
                await load()
                if let accountID, healthAccountID == accountID {
                    await syncAppleHealth(accountID: accountID, justLoaded: true)
                }
            }
            .confirmationDialog("Sync weight from Apple Health?", isPresented: $confirmingHealthSync,
                                titleVisibility: .visible) {
                Button("Allow weight sync") {
                    if let accountID { Task { await syncAppleHealth(accountID: accountID, requestingAccess: true) } }
                }
            } message: {
                if let account {
                    Text("Haearn copies weight readings from the last 90 days to the Haearn account for \(account.name). You can see them in the app and on the website.")
                }
            }
            .alert("Delete this entry?", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }
            ), presenting: deleting) { entry in
                Button("Delete", role: .destructive) { Task { await delete(entry) } }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func entryLabel(_ entry: BodyMetricEntry, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.measuredAt.formatted(date: .abbreviated, time: .shortened))
            if let weight = entry.weight { Text("\(weight.formatted()) \(unit)") }
            if let change = entry.weightChange {
                let magnitude = abs(change).formatted(.number.precision(.fractionLength(1)))
                let rounded = (change * 10).rounded()
                Label(rounded == 0 ? "No weight change" : "\(magnitude) \(unit) since previous weigh-in",
                      systemImage: rounded == 0 ? "equal" : (rounded > 0 ? "arrow.up" : "arrow.down"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(rounded == 0 ? "No weight change" : "\(rounded > 0 ? "Up" : "Down") \(magnitude) \(unit) since previous weigh-in")
                    .accessibilityIdentifier("body-metric-weight-change")
            }
            if entry.fromAppleHealth {
                Label("Apple Health", systemImage: "heart")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(BodyMeasurement.allCases, id: \.self) { field in
                if let value = entry.measurements[field] {
                    Text("\(field.label) \(value.formatted()) cm").foregroundStyle(.secondary)
                }
            }
            if let notes = entry.notes, !notes.isEmpty {
                Text(notes).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    private func appleHealthControls(accountID: Int) -> some View {
        Section("Apple Health") {
            if syncingHealth {
                ProgressView("Syncing weight")
            } else if healthAccountID == accountID {
                Button("Sync weight now", systemImage: "arrow.clockwise") {
                    Task { await syncAppleHealth(accountID: accountID) }
                }
                .disabled(model.busy)
            } else {
                Button("Sync weight from Apple Health", systemImage: "heart") {
                    confirmingHealthSync = true
                }
                .disabled(model.busy)
            }
            if healthAccountID == accountID {
                Button("Stop syncing weight") {
                    healthAccountID = 0
                    healthSyncStatus = nil
                }
            }
            if let healthSyncStatus {
                Text(healthSyncStatus).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func syncAppleHealth(accountID: Int, requestingAccess: Bool = false, justLoaded: Bool = false) async {
        guard !syncingHealth, HKHealthStore.isHealthDataAvailable(), self.accountID == accountID else { return }
        guard requestingAccess || healthAccountID == accountID else { return }
        syncingHealth = true
        healthSyncStatus = nil
        defer { syncingHealth = false }

        do {
            let health = AppleHealthBodyWeight()
            if requestingAccess {
                try await health.requestReadAccess()
                try Task.checkCancellation()
                guard self.accountID == accountID else { return }
                healthAccountID = accountID
            }
            let weights = try await health.recentWeights()
            try Task.checkCancellation()
            guard self.accountID == accountID, healthAccountID == accountID else { return }
            if weights.isEmpty {
                healthSyncStatus = "No readable weight entries were found in the last 90 days."
                return
            }
            let imported = await model.loadScreen(quietly: true) { api in
                try await AppleHealthWeight.upload(weights, accountID: accountID, consentedAccount: {
                    healthAccountID == accountID ? self.accountID : nil
                }, send: { try await api.importAppleHealthWeights(accountID: $0, weights: $1) })
            }
            guard !Task.isCancelled, self.accountID == accountID, healthAccountID == accountID else { return }
            if let imported {
                healthSyncStatus = imported == 0 ? "Weight is up to date." : "New weight readings imported."
            } else {
                healthSyncStatus = "Weight sync was interrupted. Some readings may already be saved. Tap Sync weight now to retry."
            }
            // A previous request may have committed even if its reply never arrived.
            if imported != 0 || feed == nil || !justLoaded {
                await load(quietly: imported == nil)
            }
        } catch is CancellationError {
            return
        } catch {
            if self.accountID == accountID {
                healthSyncStatus = "Couldn’t read weight from Apple Health. Try again when your device is unlocked."
            }
        }
    }

    private func load() async {
        await load(quietly: false)
    }

    private func load(quietly: Bool) async {
        guard let accountID,
              let result = await model.loadScreen(quietly: quietly, { try await $0.bodyMetrics() }),
              self.accountID == accountID else { return }
        feed = result
    }

    private func delete(_ entry: BodyMetricEntry) async {
        if await model.performPlanning({ try await $0.deleteBodyMetric(entry.id); return true }) == true {
            await load()
        }
    }

}

private struct BodyMetricEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let entry: BodyMetricEntry?
    let refresh: () async -> Void
    @State private var draft: BodyMetricEdit

    init(model: HaearnModel, entry: BodyMetricEntry?, unit: String, refresh: @escaping () async -> Void) {
        self.model = model
        self.entry = entry
        self.refresh = refresh
        _draft = State(initialValue: BodyMetricEdit(entry: entry, unit: unit))
    }

    var body: some View {
        Form {
            DatePicker("Measured at", selection: $draft.measuredAt)
            TextField("Bodyweight (\(draft.unit))", value: $draft.weight, format: .number)
                .keyboardType(.decimalPad)
                .accessibilityIdentifier("body-metric-weight")

            Section("Measurements (cm)") {
                ForEach(BodyMeasurement.allCases, id: \.self) { field in
                    TextField(field.label, value: Binding(
                        get: { draft.measurements[field] },
                        set: { draft.measurements[field] = $0 }
                    ), format: .number)
                    .keyboardType(.decimalPad)
                }
            }

            TextField("Notes", text: $draft.notes, axis: .vertical)
                .accessibilityIdentifier("body-metric-notes")
        }
        .navigationTitle(entry == nil ? "Log body metrics" : "Edit body metrics")
        .toolbar {
            Button("Save") {
                Task {
                    if await model.performPlanning({ try await $0.saveBodyMetric(id: entry?.id, edit: draft) }) != nil {
                        dismiss()
                        await refresh()
                    }
                }
            }
            .disabled(model.busy || (draft.weight == nil && draft.measurements.isEmpty))
        }
    }
}
