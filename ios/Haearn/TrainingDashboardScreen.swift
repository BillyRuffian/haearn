import Charts
import SwiftUI

struct TrainingDashboard: Decodable {
    let unit: String
    let currentWeight: Double?
    let prsThisMonth: Int?
    let todaySession: TodaySession?
    let weekComparison: WeekComparison
    let streak: Streak
    let workoutFrequency: [CountPoint]
    let loadVolume: [VolumePoint]
    let periods: [TrainingPeriod]
    let repRanges: [CountPoint]
    let records: [Record]
    let personalRecordTimeline: [Record]?
    let recentWorkouts: [WorkoutSummary]
    let advanced: Advanced?

    struct TodaySession: Decodable {
        let programName: String
        let week: Int?
        let startsOn: String
        let status: String
        let sessions: [String]
        let exerciseCount: Int

        var headline: String {
            switch status {
            case "upcoming": "Starts \(ProgramDate.display(startsOn))"
            case "scheduled": sessions.joined(separator: " · ")
            case "rest_day": "Rest day"
            case "cycle_ended": "Cycle complete"
            default: "Today’s training"
            }
        }
    }

    struct Advanced: Decodable {
        let density: [DensityPoint]
        let muscleVolume: MuscleVolume
        let strengthCurves: [StrengthCurve]
        let liftRatios: LiftRatios
        let strengthScores: StrengthScores
        let historySignals: HistorySignals?
    }

    struct HistorySignals: Decodable {
        let weeks: [CountPoint]
        let weekdays: [CountPoint]
        let exerciseFrequency: [CountPoint]
        let sessionDurations: [SessionDuration]
        let muscleRecency: [MuscleRecency]
        let muscleBalance: [MuscleBalance]
    }

    struct SessionDuration: Decodable {
        let date: String
        let duration: Int
        let gym: String
    }

    struct MuscleRecency: Decodable {
        let muscle: String
        let daysSince: Int
    }

    struct MuscleBalance: Decodable {
        let muscle: String
        let value: Double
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
        enum Kind: String, CaseIterable, Decodable {
            case weight
            case volume

            var title: String {
                switch self {
                case .weight: "Heavier set"
                case .volume: "Set load"
                }
            }
        }

        let context: String
        let exerciseId: Int?
        let machineId: Int?
        let date: String
        let type: Kind
        let weight: Double
        let reps: Int
        let setLoadVolume: Int

        var contextID: String {
            guard let exerciseId else { return context }
            return "\(exerciseId):\(machineId ?? 0)"
        }

        func workingSet(unit: String) -> String {
            "\(weight.formatted()) \(unit) × \(reps)"
        }

        func detail(unit: String) -> String {
            switch type {
            case .weight: workingSet(unit: unit)
            case .volume: "\(setLoadVolume.formatted()) \(unit)·reps"
            }
        }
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
                if let todaySession = dashboard.todaySession {
                    today(todaySession, unit: dashboard.unit)
                }
                week(dashboard)
                trends(dashboard)
                if let signals = dashboard.advanced?.historySignals {
                    Section {
                        NavigationLink("Training history and muscle balance") {
                            TrainingHistoryAnalyticsScreen(signals: signals)
                        }
                        .accessibilityIdentifier("training-history-analytics")
                    }
                }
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

    private func today(_ session: TrainingDashboard.TodaySession, unit: String) -> some View {
        Section("Today’s session") {
            NavigationLink {
                TodayTrainingScreen(model: model, weightUnit: PlanningWeightUnit(rawValue: unit) ?? .kg,
                                    openWorkout: openWorkout)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.headline).font(.headline)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(session.programName)
                        if let week = session.week {
                            Text("· Week \(week)")
                        }
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                    if session.status == "scheduled" {
                        Text("\(session.exerciseCount) prescribed \(session.exerciseCount == 1 ? "exercise" : "exercises")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityIdentifier("dashboard-today-session")
        }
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
            if let count = dashboard.prsThisMonth {
                LabeledContent("This month", value: count.formatted())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Personal records this month")
                    .accessibilityValue(count.formatted())
                    .accessibilityIdentifier("dashboard-monthly-records")
            }
            if let timeline = dashboard.personalRecordTimeline {
                NavigationLink("Personal record timeline") {
                    PersonalRecordTimelineScreen(records: timeline, unit: dashboard.unit)
                }
                .accessibilityIdentifier("personal-record-timeline")
            }
            if dashboard.records.isEmpty {
                Text("No personal records yet").foregroundStyle(.secondary)
            }
            ForEach(Array(dashboard.records.enumerated()), id: \.offset) { _, record in
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.context).font(.subheadline.weight(.semibold))
                    Text("\(record.type.title) · \(record.detail(unit: dashboard.unit))").foregroundStyle(.secondary)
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

private struct PersonalRecordTimelineScreen: View {
    let records: [TrainingDashboard.Record]
    let unit: String
    @State private var contextID: String?
    @State private var kind: TrainingDashboard.Record.Kind?
    @State private var showChart = true

    private var contextLabels: [String: String] {
        records.reduce(into: [:]) { $0[$1.contextID] = $1.context }
    }

    private var matchingRecords: [TrainingDashboard.Record] {
        records.filter { (contextID == nil || $0.contextID == contextID) && (kind == nil || $0.type == kind) }
    }

    var body: some View {
        let labels = contextLabels
        let selected = matchingRecords
        List {
            if records.isEmpty {
                ContentUnavailableView("No personal records yet", systemImage: "trophy",
                    description: Text("Set records in completed workouts to build a timeline."))
            } else {
                Section {
                    Picker("Exercise and equipment", selection: $contextID) {
                        Text("All contexts").tag(String?.none)
                        ForEach(labels.sorted { ($0.value, $0.key) < ($1.value, $1.key) }, id: \.key) { context in
                            Text(context.value).tag(Optional(context.key))
                        }
                    }
                    .accessibilityIdentifier("personal-record-context")
                    Picker("Record type", selection: $kind) {
                        Text("All records").tag(TrainingDashboard.Record.Kind?.none)
                        ForEach(TrainingDashboard.Record.Kind.allCases, id: \.self) { type in
                            Text(type.title).tag(Optional(type))
                        }
                    }
                    .accessibilityIdentifier("personal-record-type")
                } footer: {
                    Text("Up to 100 records from the last 12 months.")
                }

                if selected.isEmpty {
                    Text("No records match these filters.").foregroundStyle(.secondary)
                } else {
                    Section {
                        DisclosureGroup("Timeline chart", isExpanded: $showChart) {
                            chart(selected, labels: labels)
                        }
                    }
                    Section("Record details") {
                        ForEach(Array(selected.enumerated().reversed()), id: \.offset) { _, record in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.context).font(.subheadline.weight(.semibold))
                                Text("\(record.type.title) · \(record.detail(unit: unit))")
                                if record.type == .volume {
                                    Text(record.workingSet(unit: unit)).foregroundStyle(.secondary)
                                }
                                Text(ProgramDate.display(record.date)).font(.caption).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("personal-record-event")
                        }
                    }
                }
            }
        }
        .navigationTitle("Personal records")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func chart(_ records: [TrainingDashboard.Record], labels: [String: String]) -> some View {
        let points = records.enumerated().compactMap { index, record -> (id: Int, day: Date, record: TrainingDashboard.Record)? in
            guard let day = ProgramDate.date(record.date) else { return nil }
            return (index, day, record)
        }
        if let first = points.map(\.day).min(), let last = points.map(\.day).max() {
            let padding = max(last.timeIntervalSince(first) * 0.04, 86_400)
            let contextCount = Set(points.map(\.record.contextID)).count
            Chart(points, id: \.id) { point in
                let record = point.record
                PointMark(x: .value("Day", point.day), y: .value("Context", record.contextID))
                    .symbol(by: .value("Record type", record.type.title))
                    .foregroundStyle(by: .value("Record type", record.type.title))
                    .symbolSize(50)
                    .position(by: .value("Record type", record.type.title), axis: .vertical)
                    .accessibilityLabel("\(record.context), \(ProgramDate.display(record.date)), \(record.type.title)")
                    .accessibilityValue(record.detail(unit: unit))
            }
            .chartForegroundStyleScale(["Heavier set": Color.orange, "Set load": Color.yellow])
            .chartXScale(domain: first.addingTimeInterval(-padding)...last.addingTimeInterval(padding))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) {
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    if let id = value.as(String.self), let label = labels[id] {
                        AxisValueLabel {
                            Text(label).lineLimit(1).frame(width: 96, alignment: .trailing)
                        }
                    }
                }
            }
            .frame(height: max(142, 60 + CGFloat(contextCount) * 36))
            .accessibilityLabel("Personal records by date and equipment")
        }
    }
}

private struct TrainingHistoryAnalyticsScreen: View {
    let signals: TrainingDashboard.HistorySignals

    var body: some View {
        List {
            cadence
            sessionDurations
            exerciseFrequency
            muscleRecency
            muscleBalance
        }
        .navigationTitle("Training history")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var cadence: some View {
        Section("Training cadence") {
            if signals.weeks.contains(where: { $0.count > 0 }) {
                Chart(signals.weeks) { row in
                    BarMark(x: .value("Week", row.label), y: .value("Completed workouts", row.count))
                        .foregroundStyle(.orange.gradient)
                        .accessibilityLabel("Week of \(row.label)")
                        .accessibilityValue(row.count.formatted())
                }
                .chartXAxis(.hidden)
                .frame(height: 148)
                .accessibilityLabel("Completed workouts over 12 calendar weeks")
                if let first = signals.weeks.first, let last = signals.weeks.last {
                    LabeledContent("Weeks of", value: "\(first.label) – \(last.label)")
                }
            } else {
                Text("No completed workouts in the last 12 calendar weeks.").foregroundStyle(.secondary)
            }
        }

        Section("Training days · last 90 days") {
            ForEach(signals.weekdays) { row in
                LabeledContent(row.label, value: row.count.formatted())
            }
        }
    }

    private var sessionDurations: some View {
        Section("Session duration") {
            if signals.sessionDurations.isEmpty {
                Text("No completed sessions to compare.").foregroundStyle(.secondary)
            } else {
                Chart(Array(signals.sessionDurations.enumerated()), id: \.offset) { index, row in
                    BarMark(x: .value("Session", index + 1), y: .value("Minutes", row.duration))
                        .foregroundStyle(.orange.gradient)
                        .accessibilityLabel("\(row.date), \(row.gym)")
                        .accessibilityValue("\(row.duration.formatted()) minutes")
                }
                .frame(height: 150)
                .chartYAxisLabel("Minutes")
                .accessibilityLabel("Start-to-finish duration by session")
                if let last = signals.sessionDurations.last {
                    LabeledContent("Latest · \(last.gym)", value: "\(last.duration.formatted()) min")
                }
            }
        }
    }

    private var exerciseFrequency: some View {
        Section {
            if signals.exerciseFrequency.isEmpty {
                Text("No logged exercises in the last 90 days.").foregroundStyle(.secondary)
            }
            ForEach(signals.exerciseFrequency) { row in
                LabeledContent(row.label, value: row.count.formatted())
            }
        } header: {
            Text("Most frequently logged exercises")
        } footer: {
            Text("Exercise occurrences with at least one set in the last 90 days.")
        }
    }

    private var muscleRecency: some View {
        Section("Primary-muscle training recency") {
            if signals.muscleRecency.isEmpty {
                Text("No recent working sets with an assigned primary muscle.").foregroundStyle(.secondary)
            }
            ForEach(signals.muscleRecency.sorted { ($0.daysSince, $0.muscle) < ($1.daysSince, $1.muscle) }, id: \.muscle) { row in
                LabeledContent(row.muscle, value: recencyLabel(row.daysSince))
            }
        }
    }

    private var muscleBalance: some View {
        Section {
            if signals.muscleBalance.isEmpty {
                Text("No weighted working sets with an assigned primary muscle.").foregroundStyle(.secondary)
            }
            ForEach(signals.muscleBalance.sorted { (-$0.value, $0.muscle) < (-$1.value, $1.muscle) }, id: \.muscle) { row in
                LabeledContent(row.muscle, value: (row.value / 100).formatted(.percent.precision(.fractionLength(0...1))))
            }
        } header: {
            Text("Share of assigned load")
        } footer: {
            Text("Working load over the last 30 days, grouped by each exercise’s primary muscle.")
        }
    }

    private func recencyLabel(_ days: Int) -> String {
        if days == 0 { return "Today" }
        return days == 1 ? "1 day ago" : "\(days.formatted()) days ago"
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
