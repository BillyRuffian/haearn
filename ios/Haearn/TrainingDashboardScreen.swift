import Charts
import SwiftUI

struct TrainingDashboard: Decodable {
    let unit: String
    let currentWeight: Double?
    let weekComparison: WeekComparison
    let streak: Streak
    let workoutFrequency: [CountPoint]
    let loadVolume: [VolumePoint]
    let periods: [TrainingPeriod]
    let repRanges: [CountPoint]
    let records: [Record]
    let recentWorkouts: [WorkoutSummary]
    let advanced: Advanced?

    struct Advanced: Decodable {
        let density: [DensityPoint]
        let muscleVolume: MuscleVolume
        let strengthCurves: [StrengthCurve]
        let liftRatios: LiftRatios
        let strengthScores: StrengthScores
    }

    struct DensityPoint: Decodable {
        let date: String
        let density: Int
        let volume: Int
        let duration: Int
        let gym: String
    }

    struct MuscleVolume: Decodable {
        let sevenDays: [String: Int]
        let thirtyDays: [String: Int]
        let labels: [String: String]
    }

    struct StrengthCurve: Decodable, Identifiable {
        let exerciseId: Int
        let machineId: Int?
        let name: String
        let ranges: [String: Double?]

        var id: String { "\(exerciseId):\(machineId ?? 0)" }
    }

    struct LiftRatios: Decodable {
        let labels: [String]
        let values: [Double?]
        let reason: String?
    }

    struct StrengthScores: Decodable {
        let points: [StrengthScore]
        let reason: String?
    }

    struct StrengthScore: Decodable {
        let date: String
        let wilks: Double
        let dots: Double
    }

    struct WeekComparison: Decodable {
        let thisWeek: Week
        let lastWeek: Week
    }

    struct Week: Decodable {
        let volume: Int
        let workouts: Int
        let sets: Int
        let rangeLabel: String
    }

    struct Streak: Decodable {
        let current: Int
        let longest: Int
        let lastWorkoutDaysAgo: Int?
    }

    struct CountPoint: Decodable, Identifiable {
        let label: String
        let count: Int
        var id: String { label }
    }

    struct VolumePoint: Decodable, Identifiable {
        let label: String
        let volume: Int
        var id: String { label }
    }

    struct TrainingPeriod: Decodable, Identifiable {
        let label: String
        let volume: Int
        let durationLabel: String
        let rangeLabel: String
        var id: String { label }
    }

    struct Record: Decodable {
        let context: String
        let date: String
        let type: String
        let weight: Double
        let reps: Int
        let setLoadVolume: Int
    }
}

struct TrainingDashboardScreen: View {
    @ObservedObject var model: HaearnModel
    let openWorkout: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dashboard: TrainingDashboard?
    @State private var metric = Trend.workouts
    @State private var requested = false

    private enum Trend: String, CaseIterable, Identifiable {
        case workouts = "Workouts"
        case load = "Load volume"
        var id: Self { self }
    }

    var body: some View {
        List {
            if let dashboard {
                week(dashboard)
                trends(dashboard)
                if dashboard.repRanges.contains(where: { $0.count > 0 }) {
                    reps(dashboard)
                }
                periods(dashboard)
                records(dashboard)
                recent(dashboard)
                if let advanced = dashboard.advanced {
                    Section {
                        NavigationLink("Strength, muscle volume and density") {
                            AdvancedTrainingDashboard(analytics: advanced, unit: dashboard.unit)
                        }
                    }
                }
            } else if model.busy {
                ProgressView()
            } else {
                Button("Load training dashboard") { Task { await load() } }
            }
        }
        .navigationTitle("Training dashboard")
        .task { await loadWhenReady() }
        .onChange(of: model.busy) { _, busy in
            if !busy && !requested { Task { await loadWhenReady() } }
        }
        .refreshable { await load() }
    }

    private func week(_ dashboard: TrainingDashboard) -> some View {
        Section("Week to date") {
            weekRow("This week", dashboard.weekComparison.thisWeek, unit: dashboard.unit)
            weekRow("Previous week", dashboard.weekComparison.lastWeek, unit: dashboard.unit)
            LabeledContent("Current streak", value: weeks(dashboard.streak.current))
            LabeledContent("Longest streak", value: weeks(dashboard.streak.longest))
            if let weight = dashboard.currentWeight {
                LabeledContent("Latest bodyweight", value: "\(weight.formatted()) \(dashboard.unit)")
            }
        }
    }

    private func weekRow(_ title: String, _ week: TrainingDashboard.Week, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent(title, value: week.rangeLabel).font(.subheadline.weight(.semibold))
            Text("\(week.workouts) \(week.workouts == 1 ? "workout" : "workouts") · \(week.sets) working \(week.sets == 1 ? "set" : "sets")")
                .foregroundStyle(.secondary)
            Text("\(week.volume.formatted()) \(unit)·reps").foregroundStyle(.orange)
        }
        .accessibilityElement(children: .combine)
    }

    private func trends(_ dashboard: TrainingDashboard) -> some View {
        let title = metric == .workouts ? "Completed workouts over 8 weeks" : "Load volume over 12 weeks"
        return Section("Trends") {
            Picker("Trend", selection: $metric) {
                ForEach(Trend.allCases) { item in Text(item.rawValue).tag(item) }
            }
            .pickerStyle(.segmented)
            Text(title).font(.subheadline.weight(.semibold))
            switch metric {
            case .workouts:
                Chart(dashboard.workoutFrequency) { week in
                    BarMark(x: .value("Week", week.label), y: .value("Workouts", week.count))
                        .foregroundStyle(.orange.gradient)
                        .accessibilityLabel(week.label)
                        .accessibilityValue("\(week.count) completed workouts")
                }
                .frame(height: 168)
                .accessibilityLabel(title)
            case .load:
                Chart(dashboard.loadVolume) { week in
                    BarMark(x: .value("Week", week.label), y: .value("Load volume", week.volume))
                        .foregroundStyle(.orange.gradient)
                        .accessibilityLabel(week.label)
                        .accessibilityValue("\(week.volume.formatted()) \(dashboard.unit)·reps")
                }
                .frame(height: 168)
                .accessibilityLabel(title)
                .chartYAxisLabel("\(dashboard.unit)·reps")
                Text("Load volume is weight × reps across completed working sets.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: metric)
    }

    private func reps(_ dashboard: TrainingDashboard) -> some View {
        Section("Rep ranges · last 30 days") {
            Chart(dashboard.repRanges) { bucket in
                BarMark(x: .value("Working sets", bucket.count), y: .value("Reps", bucket.label))
                    .foregroundStyle(.orange.gradient)
                    .accessibilityLabel("\(bucket.label) reps")
                    .accessibilityValue("\(bucket.count) working sets")
            }
            .frame(height: 132)
            .accessibilityLabel("Working sets by rep range")
        }
    }

    private func periods(_ dashboard: TrainingDashboard) -> some View {
        Section("Training totals") {
            ForEach(dashboard.periods) { period in
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(period.label, value: period.rangeLabel).font(.subheadline.weight(.semibold))
                    Text("\(period.volume.formatted()) \(dashboard.unit)·reps · \(period.durationLabel)")
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func records(_ dashboard: TrainingDashboard) -> some View {
        Section("Recent personal records") {
            if dashboard.records.isEmpty {
                Text("No personal records yet").foregroundStyle(.secondary)
            }
            ForEach(Array(dashboard.records.enumerated()), id: \.offset) { _, record in
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.context).font(.subheadline.weight(.semibold))
                    Text(recordDetail(record, unit: dashboard.unit)).foregroundStyle(.secondary)
                    Text(record.date).font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func recent(_ dashboard: TrainingDashboard) -> some View {
        Section("Recent completed workouts") {
            if dashboard.recentWorkouts.isEmpty {
                Text("No completed workouts yet").foregroundStyle(.secondary)
            }
            ForEach(dashboard.recentWorkouts) { workout in
                NavigationLink {
                    WorkoutScreen(model: model, id: workout.id, openWorkout: openWorkout)
                } label: {
                    LabeledContent(workout.gym, value: (workout.finishedAt ?? workout.startedAt)
                        .formatted(date: .abbreviated, time: .omitted))
                }
            }
        }
    }

    private func weeks(_ count: Int) -> String { "\(count) \(count == 1 ? "week" : "weeks")" }

    private func recordDetail(_ record: TrainingDashboard.Record, unit: String) -> String {
        switch record.type {
        case "volume":
            return "Set load record · \(record.setLoadVolume.formatted()) \(unit)·reps"
        default:
            return "Weight record · \(record.weight.formatted()) \(unit) × \(record.reps)"
        }
    }

    private func loadWhenReady() async {
        guard !model.busy, !requested else { return }
        requested = true
        await load()
    }

    private func load() async {
        if let result = await model.performPlanning({ try await $0.trainingDashboard() }) {
            dashboard = result
        }
    }
}

private struct AdvancedTrainingDashboard: View {
    let analytics: TrainingDashboard.Advanced
    let unit: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showThirtyDays = false

    var body: some View {
        List {
            muscleVolume
            density
            strengthCurves
            liftRatios
            strengthScores
        }
        .navigationTitle("Training analytics")
    }

    private var muscleVolume: some View {
        let period = showThirtyDays ? analytics.muscleVolume.thirtyDays : analytics.muscleVolume.sevenDays
        let rows = period.sorted { ($0.value, $0.key) > ($1.value, $1.key) }
        return Section("Muscle load volume") {
            Picker("Period", selection: $showThirtyDays) {
                Text("7 days").tag(false)
                Text("30 days").tag(true)
            }
            .pickerStyle(.segmented)
            if rows.isEmpty {
                Text("Log weighted sets with a primary muscle group to see the distribution.")
                    .foregroundStyle(.secondary)
            } else {
                Chart(rows, id: \.key) { row in
                    let name = analytics.muscleVolume.labels[row.key] ?? row.key
                    BarMark(x: .value("Load volume", row.value), y: .value("Muscle group", name))
                        .foregroundStyle(.orange.gradient)
                        .accessibilityLabel(name)
                        .accessibilityValue("\(row.value.formatted()) \(unit)·reps")
                }
                .frame(height: max(132, CGFloat(rows.count) * 34))
                .chartXAxisLabel("\(unit)·reps")
                .accessibilityLabel("Load volume by primary muscle group")
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: showThirtyDays)
    }

    private var density: some View {
        Section("Training density") {
            if analytics.density.isEmpty {
                Text("Complete a workout of at least five minutes to see training density.")
                    .foregroundStyle(.secondary)
            } else {
                Chart(Array(analytics.density.enumerated()), id: \.offset) { index, point in
                    BarMark(x: .value("Session", index + 1), y: .value("Load per minute", point.density))
                        .foregroundStyle(.orange.gradient)
                        .accessibilityLabel("\(point.date), \(point.gym)")
                        .accessibilityValue("\(point.density.formatted()) \(unit)·reps per minute")
                }
                .frame(height: 160)
                .chartYAxisLabel("\(unit)·reps per minute")
                .accessibilityLabel("Training density by session")
                if let latest = analytics.density.last {
                    Text("Latest · \(latest.volume.formatted()) \(unit)·reps over \(latest.duration) minutes")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var strengthCurves: some View {
        Section("Best load by rep range") {
            if analytics.strengthCurves.isEmpty {
                Text("No qualifying working sets in the last year.").foregroundStyle(.secondary)
            }
            ForEach(analytics.strengthCurves) { curve in
                DisclosureGroup(curve.name) {
                    ForEach(["1-3", "4-6", "7-10", "11-15"], id: \.self) { range in
                        if let weight = curve.ranges[range] ?? nil {
                            LabeledContent("\(range) reps", value: "\(weight.formatted()) \(unit)")
                        }
                    }
                }
            }
        }
    }

    private var liftRatios: some View {
        Section("Lift to bodyweight ratios") {
            if let reason = analytics.liftRatios.reason {
                Text(reason).foregroundStyle(.secondary)
            }
            ForEach(Array(zip(analytics.liftRatios.labels, analytics.liftRatios.values)), id: \.0) { label, value in
                if let value { LabeledContent(label, value: "\(value.formatted())×") }
            }
        }
    }

    private var strengthScores: some View {
        Section("Wilks and DOTS") {
            if let reason = analytics.strengthScores.reason {
                Text(reason).foregroundStyle(.secondary)
            }
            if !analytics.strengthScores.points.isEmpty {
                Chart(Array(analytics.strengthScores.points.enumerated()), id: \.offset) { index, point in
                    LineMark(x: .value("Entry", index + 1), y: .value("Score", point.wilks))
                        .foregroundStyle(by: .value("Scoring method", "Wilks"))
                        .symbol(by: .value("Scoring method", "Wilks"))
                        .accessibilityLabel("Wilks, \(point.date)")
                        .accessibilityValue(point.wilks.formatted())
                    LineMark(x: .value("Entry", index + 1), y: .value("Score", point.dots))
                        .foregroundStyle(by: .value("Scoring method", "DOTS"))
                        .symbol(by: .value("Scoring method", "DOTS"))
                        .accessibilityLabel("DOTS, \(point.date)")
                        .accessibilityValue(point.dots.formatted())
                }
                .frame(height: 172)
                .accessibilityLabel("Wilks and DOTS score trend")
            }
        }
    }
}
