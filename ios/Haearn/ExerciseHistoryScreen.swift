import Charts
import SwiftUI

struct ExerciseHistoryPage: Decodable {
    let exercise: ExerciseRecord
    let equipment: String
    let unit: String
    let summary: Summary?
    let sessions: [Session]
    let nextBeforeId: Int?

    struct Summary: Decodable {
        let sessionCount: Int
        let workingSets: Int
        let totalVolume: Double
        let equipmentOptions: [Equipment]
        let records: [Record]
        let trend: [TrendPoint]
    }

    struct Equipment: Decodable, Identifiable {
        let id: String
        let name: String
    }

    struct Record: Decodable, Identifiable {
        let id: String
        let value: Double
        let date: String?
        let reps: Int?
        let weight: Double?
        let bodyweight: Double?

        var title: String {
            switch id {
            case "heaviest_set": "Heaviest set"
            case "single_set_volume": "Best single set"
            case "session_volume": "Best session volume"
            case "estimated_one_rep_max": "Best estimated 1RM"
            case "bodyweight_relative": "Bodyweight relative"
            default: "Personal record"
            }
        }

        func detail(unit: String) -> String {
            if let bodyweight, let weight {
                return "\(weight.formatted()) \(unit) at \(bodyweight.formatted()) \(unit) bodyweight"
            }
            if let reps, let weight {
                return ["\(weight.formatted()) \(unit) × \(reps) reps", date].compactMap { $0 }.joined(separator: " · ")
            }
            return date ?? ""
        }

        func displayValue(unit: String) -> String {
            if id == "bodyweight_relative" { return "\(value.formatted())×" }
            if id == "single_set_volume" || id == "session_volume" {
                return "\(value.formatted()) \(unit)·reps"
            }
            return "\(value.formatted()) \(unit)"
        }
    }

    struct Session: Decodable, Identifiable {
        let id: Int
        let workoutId: Int
        let startedAt: Date
        let finished: Bool
        let gym: String?
        let machine: String?
        let unit: String
        let volume: Double
        let notes: String?
        let sets: [WorkoutDetail.LoggedSet]
    }

    struct TrendPoint: Decodable, Identifiable {
        let id: Int
        let startedAt: Date
        let weight: Double
        let volume: Double
        let estimatedOneRepMax: Double?
    }
}

struct ExerciseHistoryScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let exerciseId: Int
    let exerciseName: String
    let openWorkout: (Int) -> Void
    var refreshLibrary: (() async -> Void)?

    @State private var equipment: String
    @State private var page: ExerciseHistoryPage?
    @State private var sessions: [ExerciseHistoryPage.Session] = []
    @State private var nextBeforeId: Int?
    @State private var editing = false
    @State private var loadingMore = false
    @State private var failed = false

    init(model: HaearnModel, exerciseId: Int, exerciseName: String, initialEquipment: String = "all",
         openWorkout: @escaping (Int) -> Void, refreshLibrary: (() async -> Void)? = nil) {
        self.model = model
        self.exerciseId = exerciseId
        self.exerciseName = exerciseName
        self.openWorkout = openWorkout
        self.refreshLibrary = refreshLibrary
        _equipment = State(initialValue: initialEquipment)
    }

    var body: some View {
        List {
            if let exercise = page?.exercise {
                exerciseInfo(exercise)
            }
            if let options = page?.summary?.equipmentOptions, options.count > 1 {
                Picker("Equipment", selection: $equipment) {
                    ForEach(options) { option in Text(option.name).tag(option.id) }
                }
                .accessibilityIdentifier("exercise-history-equipment")
            }
            if failed {
                Button("Retry exercise history", systemImage: "arrow.clockwise") { Task { await load() } }
            } else if let page, page.equipment == equipment, let summary = page.summary {
                if sessions.isEmpty {
                    ContentUnavailableView("No recorded sets", systemImage: "dumbbell",
                                           description: Text("Sets logged for this equipment will appear here."))
                } else {
                    trainingSummary(summary, unit: page.unit, weighted: page.exercise.hasWeight)
                    if !summary.records.isEmpty { recordSection(summary.records, unit: page.unit) }
                    if summary.trend.count > 1 {
                        Section {
                            DisclosureGroup("Progress trends") {
                                ExerciseHistoryChart(points: summary.trend, unit: page.unit)
                            }
                        }
                    }
                    Section("Sessions") {
                        ForEach(sessions) { session in
                            sessionRow(session, volumeUnit: page.unit, weighted: page.exercise.hasWeight)
                        }
                        if let cursor = nextBeforeId {
                            Button("Load older sessions") { Task { await more(before: cursor) } }
                                .disabled(loadingMore || model.busy)
                        }
                    }
                }
            } else {
                ProgressView("Loading exercise history")
            }
        }
        .navigationTitle(page?.exercise.name ?? exerciseName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if refreshLibrary != nil && page?.exercise.owned == true {
                Button("Edit", systemImage: "pencil") { editing = true }
            }
        }
        .task(id: equipment) { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $editing) {
            if let exercise = page?.exercise {
                ExerciseLibraryEditor(model: model, record: exercise, onChange: { _ in
                    await refreshLibrary?()
                    await load()
                }, afterDelete: {
                    await refreshLibrary?()
                    dismiss()
                })
            }
        }
    }

    @ViewBuilder
    private func exerciseInfo(_ exercise: ExerciseRecord) -> some View {
        Section {
            LabeledContent("Measurement", value: exercise.exerciseType.capitalized)
            if let description = exercise.description, !description.isEmpty { Text(description) }
            if let cues = exercise.formCues, !cues.isEmpty { LabeledContent("Form cues", value: cues) }
        }
    }

    private func trainingSummary(_ summary: ExerciseHistoryPage.Summary, unit: String, weighted: Bool) -> some View {
        Section("Training totals") {
            LabeledContent("Exercise sessions", value: summary.sessionCount.formatted())
            LabeledContent("Working sets", value: summary.workingSets.formatted())
            if weighted { LabeledContent("Total volume", value: "\(summary.totalVolume.formatted()) \(unit)·reps") }
        }
    }

    private func recordSection(_ records: [ExerciseHistoryPage.Record], unit: String) -> some View {
        Section("Personal records") {
            ForEach(records) { record in
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(record.title, value: record.displayValue(unit: unit))
                    if !record.detail(unit: unit).isEmpty {
                        Text(record.detail(unit: unit)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func sessionRow(_ session: ExerciseHistoryPage.Session, volumeUnit: String, weighted: Bool) -> some View {
        DisclosureGroup {
            if weighted { LabeledContent("Volume", value: "\(session.volume.formatted()) \(volumeUnit)·reps") }
            ForEach(Array(session.sets.enumerated()), id: \.element.id) { index, set in
                SetRow(set: set, number: index + 1, unit: session.unit, isRecord: false)
            }
            if session.sets.isEmpty { Text("Warm-up only").foregroundStyle(.secondary) }
            if let notes = session.notes, !notes.isEmpty { Text(notes).foregroundStyle(.secondary) }
            Button("Open workout", systemImage: "arrow.up.right") { openWorkout(session.workoutId) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.startedAt, format: .dateTime.day().month().year())
                    .font(.headline)
                let details = [session.machine ?? "No equipment", session.gym, session.finished ? nil : "In progress"]
                Text(details.compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("exercise-history-session")
    }

    private func load() async {
        let requestedEquipment = equipment
        failed = false
        let newPage = await model.loadScreen {
            try await $0.exerciseHistory(exerciseId, equipment: requestedEquipment)
        }
        guard !Task.isCancelled, equipment == requestedEquipment else { return }
        if let newPage {
            page = newPage
            sessions = newPage.sessions
            nextBeforeId = newPage.nextBeforeId
        } else {
            failed = true
        }
    }

    private func more(before cursor: Int) async {
        guard !loadingMore else { return }
        let requestedEquipment = equipment
        loadingMore = true
        defer { loadingMore = false }
        guard let more = await model.loadScreen({
            try await $0.exerciseHistory(exerciseId, equipment: requestedEquipment, before: cursor)
        }), requestedEquipment == equipment, nextBeforeId == cursor else { return }
        let displayed = Set(sessions.map(\.id))
        sessions.append(contentsOf: more.sessions.filter { !displayed.contains($0.id) })
        nextBeforeId = more.nextBeforeId
    }
}

private struct ExerciseHistoryChart: View {
    let points: [ExerciseHistoryPage.TrendPoint]
    let unit: String
    @State private var metric = Metric.weight

    private enum Metric: String, CaseIterable {
        case weight = "Max weight"
        case volume = "Session volume"
        case estimatedMax = "Estimated 1RM"

        func value(for point: ExerciseHistoryPage.TrendPoint) -> Double? {
            switch self {
            case .weight: point.weight
            case .volume: point.volume
            case .estimatedMax: point.estimatedOneRepMax
            }
        }
    }

    var body: some View {
        Picker("Trend", selection: $metric) {
            ForEach(Metric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        let metricUnit = metric == .volume ? "\(unit)·reps" : unit
        Chart(points) { point in
            if let value = metric.value(for: point) {
                LineMark(x: .value("Session", point.startedAt), y: .value(metric.rawValue, value))
                    .foregroundStyle(.orange)
                    .symbol(.circle)
                    .accessibilityLabel(point.startedAt.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue("\(value.formatted()) \(metricUnit)")
            }
        }
        .chartYAxisLabel(metricUnit)
        .frame(height: 180)
        .accessibilityLabel("\(metric.rawValue) by session")
        if metric == .estimatedMax { Text("Epley estimate").font(.caption).foregroundStyle(.secondary) }
    }
}
