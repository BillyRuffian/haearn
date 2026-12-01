import Charts
import SwiftUI

struct BodyMetricsFeed: Decodable {
    let unit: String
    let entries: [BodyMetricEntry]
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
    let measurements: [BodyMeasurement: Double]

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(Int.self, forKey: .id)
        measuredAt = try values.decode(Date.self, forKey: .measuredAt)
        notes = try values.decodeIfPresent(String.self, forKey: .notes)
        weight = try values.decodeIfPresent(Double.self, forKey: .weight)

        let fields = try decoder.container(keyedBy: BodyMeasurement.self)
        measurements = try BodyMeasurement.allCases.reduce(into: [:]) { result, field in
            result[field] = try fields.decodeIfPresent(Double.self, forKey: field)
        }
    }

    private enum CodingKeys: String, CodingKey { case id, measuredAt, notes, weight }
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

struct BodyMetricsScreen: View {
    @ObservedObject var model: HaearnModel
    @State private var feed: BodyMetricsFeed?
    @State private var deleting: BodyMetricEntry?

    var body: some View {
        NavigationStack {
            List {
                NavigationLink("Progress photos") { ProgressPhotosScreen(model: model) }
                if let feed {
                    let weights = feed.entries.reversed().compactMap { entry in
                        entry.weight.map { WeighIn(id: entry.id, date: entry.measuredAt, weight: $0) }
                    }
                    if !weights.isEmpty {
                        Section("Bodyweight (\(feed.unit))") {
                            Chart(weights) { item in
                                LineMark(x: .value("Date", item.date), y: .value("Bodyweight", item.weight))
                                PointMark(x: .value("Date", item.date), y: .value("Bodyweight", item.weight))
                                    .accessibilityLabel(item.date.formatted(date: .abbreviated, time: .omitted))
                                    .accessibilityValue("\(item.weight.formatted()) \(feed.unit)")
                            }
                            .chartYScale(domain: .automatic(includesZero: false))
                            .frame(height: 180)
                        }
                    }
                    if feed.entries.isEmpty {
                        ContentUnavailableView("No body metrics", systemImage: "chart.xyaxis.line")
                    } else {
                        Section("Recent entries") {
                            ForEach(feed.entries) { entry in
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
            .task { await load() }
            .refreshable { await load() }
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

    private func load() async {
        if let result = await model.performPlanning({ try await $0.bodyMetrics() }) {
            feed = result
        }
    }

    private func delete(_ entry: BodyMetricEntry) async {
        if await model.performPlanning({ try await $0.deleteBodyMetric(entry.id); return true }) == true {
            await load()
        }
    }

    private struct WeighIn: Identifiable {
        let id: Int
        let date: Date
        let weight: Double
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
