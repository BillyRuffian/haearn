import SwiftUI

struct ProgramCycleHistoryPage: Decodable {
    let cycles: [ProgramCycleOverview]
    let nextBeforeId: Int?
}

struct ProgramCycleOverview: Decodable, Identifiable {
    let id: Int
    let programId: Int
    let programName: String
    let programArchived: Bool
    let status: String
    let startsOn: String
    let endsOn: String?
    let endedOn: String?

    var dateRange: String {
        [startsOn, endedOn ?? endsOn].compactMap { $0 }.map(ProgramDate.display).joined(separator: " – ")
    }
}

struct ProgramCycleHistoryDetail: Decodable {
    let cycle: ProgramCycleOverview
    let weeks: [Int]
    let selectedWeek: Int
    let unit: String
    let summary: Summary
    let sessions: [Session]

    struct Summary: Decodable {
        let scheduledCount: Int?
        let dueCount: Int?
        let completionRate: Int?
        let adherenceScore: Int?
        let completedCount: Int
        let skippedCount: Int
        let inProgressCount: Int
    }

    struct Session: Decodable, Identifiable {
        let id: Int
        let scheduledOn: String
        let name: String
        let templateName: String
        let status: String
        let execution: Execution?

        var statusLabel: String {
            status == "unlogged" ? "No workout logged" : status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    struct Execution: Decodable {
        let workoutId: Int?
        let adherenceScore: Int?
        let prescribedSets: Int
        let actualSets: Int
        let prescribedVolume: Double
        let actualVolume: Double
        let volumePercent: Int
        let intensityPercent: Int
        let skipReason: String?
        let skipNotes: String?
        let adjustmentReason: String?
        let adjustmentNotes: String?
        let exercises: [Exercise]
    }

    struct Exercise: Decodable, Identifiable {
        let id: Int
        let name: String
        let machine: String?
        let targetSets: Int
        let actualSets: Int
        let targetReps: Int?
        let targetWeight: Double
        let notes: String?
    }
}

struct ProgramCycleHistoryScreen: View {
    @ObservedObject var model: HaearnModel
    var programId: Int?
    let openWorkout: (Int) -> Void
    @State private var records: [ProgramCycleOverview]?
    @State private var nextBeforeId: Int?
    @State private var loading = false

    var body: some View {
        List {
            if let records {
                if records.isEmpty {
                    ContentUnavailableView("No program cycles yet", systemImage: "calendar.badge.clock")
                }
                ForEach(records) { cycle in
                    NavigationLink {
                        ProgramCycleDetailScreen(model: model, cycleId: cycle.id, name: cycle.programName, openWorkout: openWorkout)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(cycle.programName).font(.headline)
                            Text(cycle.dateRange)
                            Text(cycle.status.capitalized + (cycle.programArchived ? " · Archived program" : ""))
                        }
                        .foregroundStyle(.primary)
                    }
                }
                if let nextBeforeId {
                    Button("Older cycles") { Task { await load(before: nextBeforeId) } }.disabled(loading)
                }
            } else if loading {
                ProgressView("Loading program history")
            } else {
                Button("Load program history") { Task { await load() } }
            }
        }
        .navigationTitle("Program history")
        .task { if records == nil { await load() } }
        .refreshable { await load() }
    }

    private func load(before: Int? = nil) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        guard let page = await model.loadScreen({ try await $0.programCycleHistory(programId: programId, before: before) }) else { return }
        if before == nil {
            records = page.cycles
        } else {
            let displayed = Set((records ?? []).map(\.id))
            records?.append(contentsOf: page.cycles.filter { !displayed.contains($0.id) })
        }
        nextBeforeId = page.nextBeforeId
    }
}

struct ProgramCycleDetailScreen: View {
    @ObservedObject var model: HaearnModel
    let cycleId: Int
    let name: String
    let openWorkout: (Int) -> Void
    @State private var history: ProgramCycleHistoryDetail?
    @State private var requestedWeek: Int?
    @State private var failed = false

    var body: some View {
        List {
            if let history {
                Section {
                    LabeledContent("Dates", value: history.cycle.dateRange)
                    LabeledContent("Status", value: history.cycle.status.capitalized)
                    if history.cycle.programArchived { Text("Archived program").foregroundStyle(.secondary) }
                }
                progress(history.summary)
                Section("Schedule") {
                    Picker("Week", selection: Binding(
                        get: { requestedWeek ?? history.selectedWeek },
                        set: { requestedWeek = $0 }
                    )) {
                        ForEach(history.weeks, id: \.self) { week in Text("Week \(week)").tag(week) }
                    }
                    .accessibilityIdentifier("program-history-week")
                    if failed {
                        Button("Retry week") { Task { await load() } }
                    } else if requestedWeek != nil && requestedWeek != history.selectedWeek {
                        ProgressView("Loading week")
                    } else if history.sessions.isEmpty {
                        Text("No sessions in this week").foregroundStyle(.secondary)
                    } else {
                        ForEach(history.sessions) { session in
                            NavigationLink {
                                CycleSessionHistoryScreen(session: session, unit: history.unit, openWorkout: openWorkout)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(session.name).font(.headline)
                                    Text("\(ProgramDate.display(session.scheduledOn)) · \(session.statusLabel)")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityIdentifier("cycle-history-session")
                        }
                    }
                }
            } else if failed {
                Button("Retry cycle") { Task { await load() } }
            } else {
                ProgressView("Loading cycle")
            }
        }
        .navigationTitle(history?.cycle.programName ?? name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: requestedWeek) { await load() }
        .refreshable { await load() }
    }

    private func progress(_ metrics: ProgramCycleHistoryDetail.Summary) -> some View {
        Section("Cycle progress") {
            if let rate = metrics.completionRate, let due = metrics.dueCount, let planned = metrics.scheduledCount {
                LabeledContent("Completion", value: "\(rate)%")
                    .accessibilityIdentifier("cycle-history-completion")
                ProgressView(value: Double(rate), total: 100)
                    .accessibilityHidden(true)
                Text("\(due) of \(planned) scheduled sessions due").font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("This cycle closed before schedules were saved. Recorded sessions are shown below.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            LabeledContent("Completed", value: metrics.completedCount.formatted())
            LabeledContent("Skipped", value: metrics.skippedCount.formatted())
            if metrics.inProgressCount > 0 {
                LabeledContent("In progress", value: metrics.inProgressCount.formatted())
            }
            if let score = metrics.adherenceScore {
                LabeledContent("Adherence to saved targets", value: "\(score)%")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Adherence to saved targets")
                    .accessibilityValue("\(score)%")
                    .accessibilityIdentifier("cycle-history-adherence")
            }
        }
    }

    private func load() async {
        let week = requestedWeek
        failed = false
        let result = await model.loadScreen { try await $0.programCycleHistory(cycleId, week: week) }
        guard !Task.isCancelled, week == requestedWeek else { return }
        if let result { history = result } else { failed = true }
    }
}

private struct CycleSessionHistoryScreen: View {
    let session: ProgramCycleHistoryDetail.Session
    let unit: String
    let openWorkout: (Int) -> Void

    var body: some View {
        List {
            Section {
                LabeledContent("Scheduled", value: ProgramDate.display(session.scheduledOn))
                LabeledContent("Status", value: session.statusLabel)
                LabeledContent("Template", value: session.templateName)
            }
            if let execution = session.execution {
                if let reason = execution.skipReason {
                    Section("Skipped session") {
                        LabeledContent("Reason", value: readableReason(reason))
                        if let notes = execution.skipNotes, !notes.isEmpty { Text(notes) }
                    }
                }
                if let reason = execution.adjustmentReason {
                    Section("Adjustment") {
                        LabeledContent("Reason", value: readableReason(reason))
                        LabeledContent("Set volume", value: "\(execution.volumePercent)%")
                        LabeledContent("Template load", value: "\(execution.intensityPercent)%")
                        if let notes = execution.adjustmentNotes, !notes.isEmpty { Text(notes) }
                    }
                }
                if let workoutId = execution.workoutId {
                    Section("Logged workout") {
                        LabeledContent("Working sets", value: "\(execution.actualSets) / \(execution.prescribedSets)")
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Working sets")
                            .accessibilityValue("\(execution.actualSets) / \(execution.prescribedSets)")
                            .accessibilityIdentifier("cycle-history-working-sets")
                        if execution.actualVolume > 0 || execution.prescribedVolume > 0 {
                            LabeledContent("Load volume", value: "\(execution.actualVolume.formatted()) / \(execution.prescribedVolume.formatted()) \(unit)·reps")
                        }
                        if let score = execution.adherenceScore { LabeledContent("Adherence", value: "\(score)%") }
                        Button("Open workout", systemImage: "arrow.up.right") { openWorkout(workoutId) }
                    }
                } else if session.status == "completed" {
                    Text("Workout no longer available").foregroundStyle(.secondary)
                }
                if !execution.exercises.isEmpty {
                    Section("Saved prescription") {
                        ForEach(execution.exercises) { exercise in exerciseRow(exercise) }
                    }
                }
            }
        }
        .navigationTitle(session.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func exerciseRow(_ exercise: ProgramCycleHistoryDetail.Exercise) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(exercise.name).font(.headline)
            if let machine = exercise.machine { Text(machine).foregroundStyle(.secondary) }
            Text("\(exercise.actualSets) / \(exercise.targetSets) sets")
            if let reps = exercise.targetReps { LabeledContent("Target reps", value: reps.formatted()) }
            if exercise.targetWeight > 0 {
                LabeledContent("Target weight", value: "\(exercise.targetWeight.formatted()) \(unit)")
            }
            if let notes = exercise.notes, !notes.isEmpty { Text(notes).foregroundStyle(.secondary) }
        }
    }

    private func readableReason(_ value: String) -> String {
        value.replacingOccurrences(of: "_", with: " ").capitalized
    }
}
