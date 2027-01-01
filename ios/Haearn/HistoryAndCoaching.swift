import SwiftUI

struct WorkoutHistoryPage: Decodable {
    let workouts: [WorkoutSummary]
    let nextBeforeId: Int?
    let totals: Totals?

    struct Totals: Decodable {
        let workoutCount: Int
        let workingSetCount: Int
        let volume: Double
        let unit: String
    }
}

struct WorkoutHistoryFilters: Equatable {
    var gym: CatalogItem?
    var day: String?
    var from: String?
    var to: String?
    var timeZone = TimeZone.current
    var includeActive = false

    var hasDateFilter: Bool { day != nil || from != nil || to != nil }
    var isActive: Bool { gym != nil || hasDateFilter }

    var dates: String? {
        if let day { return ProgramDate.display(day) }
        if let from, let to { return "\(ProgramDate.display(from)) – \(ProgramDate.display(to))" }
        if let from { return "From \(ProgramDate.display(from))" }
        if let to { return "Through \(ProgramDate.display(to))" }
        return nil
    }
}

struct WorkoutHistoryScreen: View {
    @ObservedObject var model: HaearnModel
    @Environment(\.dynamicTypeSize) private var typeSize
    let openWorkout: (Int) -> Void
    let calendarDay: (day: WorkoutCalendarMonth.Day, unit: String)?
    @State private var workouts: [WorkoutSummary] = []
    @State private var nextBeforeId: Int?
    @State private var totals: WorkoutHistoryPage.Totals?
    @State private var filters = WorkoutHistoryFilters()
    @State private var loadedFilters: WorkoutHistoryFilters?
    @State private var loading = true
    @State private var editingFilters = false

    init(model: HaearnModel, calendarDay: (day: WorkoutCalendarMonth.Day, unit: String)? = nil,
         timeZone: TimeZone = .current, openWorkout: @escaping (Int) -> Void) {
        self.model = model
        self.calendarDay = calendarDay
        self.openWorkout = openWorkout
        _filters = State(initialValue: WorkoutHistoryFilters(day: calendarDay?.day.date, timeZone: timeZone,
                                                            includeActive: calendarDay != nil))
    }

    var body: some View {
        List {
            if let calendarDay {
                Section {
                    LabeledContent("Sets", value: calendarDay.day.setCount.formatted())
                    LabeledContent("Volume", value: calendarDay.day.volumeLabel(unit: calendarDay.unit))
                }
            } else if filters.isActive {
                Section {
                    if let gym = filters.gym { LabeledContent("Gym", value: gym.name) }
                    if let dates = filters.dates { LabeledContent("Dates", value: dates) }
                }
            }

            if loadedFilters == filters {
                if calendarDay == nil, let totals, totals.workoutCount > 0 {
                    totalsSection(totals)
                }
                if workouts.isEmpty {
                    ContentUnavailableView(calendarDay != nil ? "No workouts on this day" :
                                              (filters.isActive ? "No matching workouts" : "No completed workouts"),
                                           systemImage: "calendar")
                }
                ForEach(workouts) { workout in
                    NavigationLink {
                        WorkoutScreen(model: model, id: workout.id, openWorkout: openWorkout)
                    } label: {
                        workoutRow(workout)
                    }
                    .accessibilityIdentifier("workout-history-row")
                }
                if let nextBeforeId {
                    Button("Load older workouts") {
                        let current = filters
                        Task { await load(current, before: nextBeforeId) }
                    }
                    .disabled(model.busy)
                }
            } else if loading {
                ProgressView("Loading workouts")
            } else {
                Button("Retry workout history") {
                    let current = filters
                    Task { await load(current) }
                }
            }
        }
        .navigationTitle(calendarDay.map { ProgramDate.display($0.day.date) } ?? "Workout history")
        .toolbar {
            if calendarDay == nil {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink {
                        WorkoutCalendarScreen(model: model, openWorkout: openWorkout)
                    } label: {
                        Label("Calendar", systemImage: "calendar").labelStyle(.iconOnly)
                    }
                    .accessibilityIdentifier("workout-calendar")

                    Button("Filter workouts", systemImage: filters.isActive ? "line.3.horizontal.decrease.circle.fill"
                                                                            : "line.3.horizontal.decrease.circle") {
                        editingFilters = true
                    }
                    .labelStyle(.iconOnly)
                }
            }
        }
        .sheet(isPresented: $editingFilters) {
            WorkoutHistoryFilterEditor(model: model, selection: filters) { selection in
                if selection != filters {
                    loading = true
                    filters = selection
                }
            }
        }
        .task(id: filters) { await load(filters) }
        .refreshable { await load(filters) }
    }

    private func totalsSection(_ totals: WorkoutHistoryPage.Totals) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return Section("History totals") {
            layout {
                total("Workouts", value: totals.workoutCount.formatted(), id: "history-total-workouts")
                total("Working sets", value: totals.workingSetCount.formatted(), id: "history-total-sets")
                total("Volume", value: "\(totals.volume.formatted()) \(totals.unit)·reps", id: "history-total-volume")
            }
            .padding(.vertical, 4)
        }
    }

    private func total(_ name: String, value: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.subheadline.monospacedDigit().weight(.semibold))
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value)
        .accessibilityIdentifier(id)
    }

    private func workoutRow(_ workout: WorkoutSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent {
                Text(workout.startedAt.formatted(date: calendarDay == nil ? .abbreviated : .omitted, time: .shortened))
            } label: {
                Text(workout.gym).font(.headline)
                if workout.finishedAt == nil {
                    Text("In progress").foregroundStyle(.orange)
                }
            }
            if let history = workout.history {
                Text(rowMetrics(history)).font(.subheadline).foregroundStyle(.secondary)
                if !history.muscleGroups.isEmpty {
                    let visible = history.muscleGroups.prefix(5).joined(separator: " · ")
                    let remaining = history.muscleGroups.count - 5
                    Text(remaining > 0 ? "\(visible) · +\(remaining)" : visible)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func rowMetrics(_ history: WorkoutSummary.HistoryMetrics) -> String {
        let exercises = history.exerciseCount == 1 ? "exercise" : "exercises"
        let sets = history.setCount == 1 ? "set" : "sets"
        var parts = ["\(history.exerciseCount.formatted()) \(exercises)", "\(history.setCount.formatted()) \(sets)"]
        if let duration = history.durationMinutes { parts.append("\(duration.formatted()) min") }
        if let unit = totals?.unit ?? calendarDay?.unit { parts.append("\(history.volume.formatted()) \(unit)·reps") }
        return parts.joined(separator: " · ")
    }

    private func load(_ request: WorkoutHistoryFilters, before: Int? = nil) async {
        guard request == filters else { return }
        if before == nil { loading = true }
        let result = await model.loadScreen { try await $0.workoutHistory(before: before, filters: request) }
        guard request == filters, !Task.isCancelled else { return }
        if before == nil { loading = false }
        guard let result else { return }

        if let before {
            guard loadedFilters == request, before == nextBeforeId else { return }
            let existing = Set(workouts.map(\.id))
            workouts.append(contentsOf: result.workouts.filter { !existing.contains($0.id) })
        } else {
            workouts = result.workouts
            totals = result.totals
            loadedFilters = request
        }
        nextBeforeId = result.nextBeforeId
    }
}

struct WorkoutCalendarMonth: Decodable {
    struct Day: Decodable, Hashable, Identifiable {
        let date: String
        let workoutCount: Int
        let activeCount: Int
        let setCount: Int
        let volume: Double

        var id: String { date }
        var number: String { String(Int(date.suffix(2)) ?? 0) }

        func volumeLabel(unit: String) -> String {
            "\(volume.formatted(.number.precision(.fractionLength(0...2)))) \(unit)·reps"
        }
    }

    let month: String
    let today: String
    let previousMonth: String?
    let nextMonth: String?
    let unit: String
    let workoutCount: Int
    let trainingDays: Int
    let volume: Double
    let days: [Day]

    var title: String {
        ProgramDate.date(month + "-01")?.formatted(.dateTime.month(.wide).year()) ?? month
    }
}

private struct WorkoutCalendarScreen: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    @ObservedObject var model: HaearnModel
    let openWorkout: (Int) -> Void
    @State private var timeZone = TimeZone.current
    @State private var requestedMonth: String?
    @State private var page: WorkoutCalendarMonth?
    @State private var loading = true
    @State private var selectedDay: WorkoutCalendarMonth.Day?

    private let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 3), count: 7)

    private var weekdays: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let days = calendar.shortStandaloneWeekdaySymbols
        return Array(days.dropFirst()) + days.prefix(1)
    }

    var body: some View {
        List {
            if let page, requestedMonth == nil || page.month == requestedMonth {
                Section {
                    monthHeader(page)
                    if typeSize.isAccessibilitySize {
                        ForEach(page.days) { day in
                            dayButton(day, in: page) {
                                LabeledContent(ProgramDate.display(day.date), value: "\(day.workoutCount) workouts")
                            }
                        }
                    } else {
                        LazyVGrid(columns: columns, spacing: 4) {
                            ForEach(Array(weekdays.enumerated()), id: \.offset) { _, day in
                                Text(day).font(.caption2).foregroundStyle(.secondary).accessibilityHidden(true)
                            }
                            ForEach(page.days) { day in
                                dayButton(day, in: page) { dayCell(day, in: page) }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 6, bottom: 8, trailing: 6))
                    }
                }
                Section("Month summary") {
                    LabeledContent("Workouts", value: page.workoutCount.formatted())
                    LabeledContent("Training days", value: page.trainingDays.formatted())
                    LabeledContent("Volume", value: "\(page.volume.formatted(.number.precision(.fractionLength(0...2)))) \(page.unit)·reps")
                }
            } else if loading {
                ProgressView("Loading calendar")
            } else {
                Button("Retry calendar") { Task { await load(requestedMonth) } }
            }
        }
        .navigationTitle("Workout calendar")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $selectedDay) { day in
            if let page {
                WorkoutHistoryScreen(model: model, calendarDay: (day, page.unit), timeZone: timeZone, openWorkout: openWorkout)
            }
        }
        .task(id: requestedMonth) { await load(requestedMonth) }
        .refreshable { await load(requestedMonth) }
    }

    private func monthHeader(_ page: WorkoutCalendarMonth) -> some View {
        HStack {
            monthButton("Previous month", icon: "chevron.left", month: page.previousMonth)
            Text(page.title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("workout-calendar-month")
            monthButton("Next month", icon: "chevron.right", month: page.nextMonth)
        }
    }

    private func monthButton(_ title: String, icon: String, month: String?) -> some View {
        Button {
            guard let month else { return }
            loading = true
            requestedMonth = month
        } label: {
            Label(title, systemImage: icon)
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderless)
        .disabled(month == nil)
    }

    private func dayButton<Label: View>(_ day: WorkoutCalendarMonth.Day, in page: WorkoutCalendarMonth,
                                        @ViewBuilder label: () -> Label) -> some View {
        Button {
            selectedDay = day
        } label: {
            label()
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(ProgramDate.display(day.date))
        .accessibilityValue("\(day.workoutCount) workouts, \(day.activeCount) in progress, \(day.setCount) sets, \(day.volumeLabel(unit: page.unit))")
        .accessibilityIdentifier(day.date == page.today ? "workout-calendar-today" : "workout-calendar-day-\(day.date)")
    }

    private func dayCell(_ day: WorkoutCalendarMonth.Day, in page: WorkoutCalendarMonth) -> some View {
        VStack(spacing: 2) {
            Text(day.number).font(.subheadline.weight(day.date == page.today ? .bold : .medium))
            HStack(spacing: 2) {
                if day.activeCount > 0 {
                    Image(systemName: "bolt.fill").font(.system(size: 7))
                }
                Text(day.workoutCount > 0 ? day.workoutCount.formatted() : " ")
                    .font(.caption2)
            }
            .foregroundStyle(.orange)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .foregroundStyle(day.date.hasPrefix(page.month) ? .primary : .secondary)
        .background(.orange.opacity(day.workoutCount > 0 ? 0.14 : 0), in: .rect(cornerRadius: 8))
        .overlay {
            if day.date == page.today {
                RoundedRectangle(cornerRadius: 8).strokeBorder(.orange.opacity(0.65))
            }
        }
        .contentShape(.rect)
    }

    private func load(_ request: String?) async {
        loading = true
        let zone = timeZone
        let result = await model.loadScreen(quietly: true) { try await $0.workoutCalendar(month: request, timeZone: zone) }
        guard !Task.isCancelled, requestedMonth == request else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            loading = false
            if let result { page = result }
        }
    }
}

private struct WorkoutHistoryFilterEditor: View {
    private enum Dates: String, CaseIterable, Identifiable {
        case any = "Any date"
        case day = "One day"
        case range = "Date range"

        var id: Self { self }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let apply: (WorkoutHistoryFilters) -> Void
    @State private var gyms: [CatalogItem]?
    @State private var loadingGyms = true
    @State private var gym: CatalogItem?
    @State private var dates: Dates
    @State private var day: Date
    @State private var from: Date
    @State private var to: Date
    @State private var includeFrom: Bool
    @State private var includeTo: Bool

    init(model: HaearnModel, selection: WorkoutHistoryFilters, apply: @escaping (WorkoutHistoryFilters) -> Void) {
        self.model = model
        self.apply = apply
        _gym = State(initialValue: selection.gym)
        let mode: Dates
        if selection.day != nil { mode = .day }
        else if selection.hasDateFilter { mode = .range }
        else { mode = .any }
        _dates = State(initialValue: mode)
        _day = State(initialValue: selection.day.flatMap(ProgramDate.date) ?? .now)
        _from = State(initialValue: selection.from.flatMap(ProgramDate.date) ?? .now)
        _to = State(initialValue: selection.to.flatMap(ProgramDate.date) ?? .now)
        _includeFrom = State(initialValue: selection.from != nil || selection.to == nil)
        _includeTo = State(initialValue: selection.to != nil || selection.from == nil)
    }

    private var reversed: Bool {
        dates == .range && includeFrom && includeTo && ProgramDate.day(from) > ProgramDate.day(to)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let gyms {
                        Picker("Gym", selection: $gym) {
                            Text("All gyms").tag(CatalogItem?.none)
                            ForEach(gyms) { Text($0.name).tag(Optional($0)) }
                        }
                        .accessibilityIdentifier("workout-history-gym")
                    } else if loadingGyms {
                        ProgressView("Loading gyms")
                    } else {
                        Button("Retry loading gyms") { Task { await loadGyms() } }
                    }
                }
                Section {
                    Picker("Dates", selection: $dates) {
                        ForEach(Dates.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .accessibilityIdentifier("workout-history-dates")
                    switch dates {
                    case .any:
                        EmptyView()
                    case .day:
                        DatePicker("Workout date", selection: $day, displayedComponents: .date)
                            .datePickerStyle(.graphical)
                    case .range:
                        Toggle("Filter from a date", isOn: $includeFrom)
                        if includeFrom {
                            DatePicker("From", selection: $from, displayedComponents: .date)
                        }
                        Toggle("Filter through a date", isOn: $includeTo)
                        if includeTo {
                            DatePicker("Through", selection: $to, displayedComponents: .date)
                        }
                    }
                } footer: {
                    if reversed { Text("The end date must be on or after the start date.").foregroundStyle(.red) }
                }
                Section {
                    Button("Clear filters") { finish(WorkoutHistoryFilters()) }
                }
            }
            .navigationTitle("Filter workouts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        let zone = TimeZone.current
                        finish(WorkoutHistoryFilters(gym: gym,
                            day: dates == .day ? ProgramDate.day(day, timeZone: zone) : nil,
                            from: dates == .range && includeFrom ? ProgramDate.day(from, timeZone: zone) : nil,
                            to: dates == .range && includeTo ? ProgramDate.day(to, timeZone: zone) : nil,
                            timeZone: zone))
                    }
                    .disabled(reversed)
                }
            }
            .task { await loadGyms() }
        }
    }

    private func loadGyms() async {
        loadingGyms = true
        let items = await model.loadScreen(quietly: true) { try await $0.gyms() }
        guard !Task.isCancelled else { return }
        gyms = items
        if let items, let gym, !items.contains(gym) {
            self.gym = items.first { $0.id == gym.id }
        }
        loadingGyms = false
    }

    private func finish(_ selection: WorkoutHistoryFilters) {
        apply(selection)
        dismiss()
    }
}

struct SaveWorkoutTemplateScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let workoutId: Int
    @State private var name = ""
    @State private var description = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                TextField("Description", text: $description, axis: .vertical)
            }
            .navigationTitle("Save as template")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            if await model.performPlanning({
                                try await $0.saveWorkoutTemplate(workoutId, name: name, description: description)
                            }) != nil { dismiss() }
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.busy)
                }
            }
        }
    }
}

struct CoachingFeed: Decodable {
    let review: CoachingReview?
    let versions: [Version]
    let liveUpdates: Bool?

    struct Version: Decodable, Identifiable {
        let id: Int
        let status: String
        let createdAt: Date
    }
}

enum CoachingStatus: String, Decodable {
    case none, pending, processing, completed, failed

    var label: String {
        switch self {
        case .none: "No review yet"
        case .pending: "Queued"
        case .processing: "In progress"
        case .completed: "Ready"
        case .failed: "Unavailable"
        }
    }

    var icon: String {
        switch self {
        case .none: "sparkles"
        case .pending: "clock"
        case .processing: "gearshape"
        case .completed: "checkmark.circle.fill"
        case .failed: "exclamationmark.circle"
        }
    }
}

struct WorkoutCoachingLink: View {
    @ObservedObject var model: HaearnModel
    let workout: WorkoutDetail
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var status: CoachingStatus?

    @ViewBuilder
    private var statusLabel: some View {
        if let status {
            Label(status.label, systemImage: status.icon)
                .labelStyle(.titleAndIcon)
                .font(.subheadline)
                .foregroundStyle(status == .completed ? Color.green : Color.secondary)
                .transition(.opacity)
        }
    }

    var body: some View {
        NavigationLink {
            WorkoutCoachingScreen(model: model, workoutId: workout.id)
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Workout coaching").fixedSize()
                    Spacer(minLength: 10)
                    statusLabel.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Workout coaching")
                    statusLabel
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: status)
        }
        .accessibilityLabel("Workout coaching")
        .accessibilityValue(status?.label ?? "")
        .task(id: scenePhase) {
            guard scenePhase == .active, workout.supportsCoachingStatus == true, !model.usingOfflineData else { return }
            var delay = 8
            while !Task.isCancelled {
                guard let latest = await model.coachingStatus(workout.id) else {
                    if !Task.isCancelled { status = nil }
                    return
                }
                status = latest
                guard latest == .pending || latest == .processing else { return }
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                delay = min(delay * 2, 30)
            }
        }
    }
}

struct CoachingReview: Decodable, Identifiable {
    let id: Int
    let status: String
    let createdAt: Date
    let retryLater: Bool?
    let summary: String?
    let rating: String?
    let confidence: String?
    let observations: [String]
    let recommendations: [String]
    let exercises: [Feedback]

    var pending: Bool { status == "pending" || status == "processing" }

    struct Feedback: Decodable {
        let exercise: String
        let machine: String?
        let status: String?
        let summary: String?
        let observations: [String]
        let targetWeight: Double?
        let unit: String
        let targetSets: Int?
        let targetReps: [Int]?
        let instruction: String?
    }
}

struct WorkoutCoachingScreen: View {
    @ObservedObject var model: HaearnModel
    let workoutId: Int
    @Environment(\.scenePhase) private var scenePhase
    @State private var versions: [CoachingFeed.Version] = []
    @State private var review: CoachingReview?
    @State private var selectedId: Int?
    @State private var loaded = false
    @State private var marked: Set<Int> = []
    @State private var supportsLiveUpdates = false
    @State private var loadID = UUID()

    init(model: HaearnModel, workoutId: Int, initialReviewId: Int? = nil) {
        self.model = model
        self.workoutId = workoutId
        _selectedId = State(initialValue: initialReviewId)
    }

    private var visibleCompletedReview: Int? {
        guard scenePhase == .active, let review, review.status == "completed" else { return nil }
        return review.id
    }

    var body: some View {
        List {
            if let review {
                switch review.status {
                case "completed":
                    completed(review)
                case "pending", "processing":
                    ProgressView(review.status == "pending" ? "Review queued" : "Review in progress")
                default:
                    Label("Your workout is saved.", systemImage: "checkmark.circle")
                    Text(review.retryLater == true
                         ? "Coaching is unavailable right now. Try again later."
                         : "Coaching is unavailable for this attempt.")
                }
            } else if loaded {
                Text("No review yet").foregroundStyle(.secondary)
            } else if model.busy {
                ProgressView()
            } else {
                Button("Load workout coaching") { Task { await load() } }
            }
            if loaded {
                Section {
                    if review?.pending != true {
                        Button(review == nil ? "Analyse workout" : review?.status == "failed" ? "Retry coaching" : "Request another review") {
                            Task {
                                if let result = await model.performPlanning({ try await $0.requestCoaching(workoutId) }) {
                                    selectedId = nil
                                    review = result
                                    await load()
                                }
                            }
                        }
                        .disabled(model.busy)
                    }
                    Button("Refresh") { Task { await load() } }.disabled(model.busy)
                }
            }
            if versions.count > 1 {
                Section("Previous reviews") {
                    Button("Latest review") { selectedId = nil; Task { await load() } }
                    ForEach(versions) { version in
                        Button {
                            selectedId = version.id
                            Task { await load() }
                        } label: {
                            LabeledContent(version.createdAt.formatted(date: .abbreviated, time: .shortened),
                                value: version.status.capitalized)
                        }
                        .accessibilityIdentifier("coaching-version-\(version.id)")
                    }
                }
                .disabled(model.busy)
            }
        }
        .navigationTitle("Workout coaching")
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await load(quietly: loaded)
            if supportsLiveUpdates { await watchCoaching() }
        }
        .task(id: visibleCompletedReview) { await markReadIfVisible() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private func completed(_ review: CoachingReview) -> some View {
        Section("Review") {
            if let summary = review.summary { Text(summary) }
            if let rating = review.rating { LabeledContent("Session", value: humanize(rating)) }
            if let confidence = review.confidence { LabeledContent("Confidence", value: humanize(confidence)) }
        }
        ForEach(Array(review.exercises.enumerated()), id: \.offset) { _, item in
            Section(item.exercise) {
                if let machine = item.machine { LabeledContent("Equipment", value: machine) }
                if let status = item.status { LabeledContent("Status", value: humanize(status)) }
                if let summary = item.summary { Text(summary) }
                lines(item.observations)
                if let weight = item.targetWeight {
                    LabeledContent("Target weight", value: "\(weight.formatted()) \(item.unit)")
                }
                if let sets = item.targetSets { LabeledContent("Target sets", value: "\(sets)") }
                if let reps = item.targetReps {
                    LabeledContent("Target reps", value: reps.map(String.init).joined(separator: " / "))
                }
                if let instruction = item.instruction { Text(instruction) }
            }
        }
        if !review.observations.isEmpty { Section("Observations") { lines(review.observations) } }
        if !review.recommendations.isEmpty { Section("Programme recommendations") { lines(review.recommendations) } }
    }

    private func lines(_ items: [String]) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in Text(item) }
    }

    private func humanize(_ value: String) -> String { value.replacingOccurrences(of: "_", with: " ").capitalized }

    private func load(quietly: Bool = false) async {
        let selected = selectedId
        let requestID = UUID()
        loadID = requestID
        if let result = await model.loadScreen(quietly: quietly, { api in
            let feed = try await api.coaching(workoutId)
            let selectedReview: CoachingReview?
            if let selected { selectedReview = try await api.coachingReview(workoutId, reviewId: selected) }
            else { selectedReview = feed.review }
            return (feed, selectedReview)
        }), loadID == requestID, !Task.isCancelled {
            versions = result.0.versions
            supportsLiveUpdates = result.0.liveUpdates == true
            review = result.1
            loaded = true
        }
    }

    private func watchCoaching() async {
        let account = model.signedInAccountId
        var delay = 2
        while !Task.isCancelled, supportsLiveUpdates, account != nil, model.signedInAccountId == account {
            do {
                try await model.observeCoaching(workoutId) {
                    delay = 2
                    await load(quietly: true)
                }
                return
            } catch {
                do { try await Task.sleep(for: .seconds(delay)) }
                catch { return }
                delay = min(delay * 2, 30)
                await load(quietly: true)
            }
        }
    }

    private func markReadIfVisible() async {
        guard let reviewID = visibleCompletedReview, !marked.contains(reviewID) else { return }
        marked.insert(reviewID)
        let succeeded = await model.loadScreen(quietly: true) { api in
            try await api.markCoachingRead(workoutId, reviewId: reviewID)
            return true
        }
        if succeeded == true { await model.loadNotifications(quietly: true) }
        else { marked.remove(reviewID) }
    }
}
