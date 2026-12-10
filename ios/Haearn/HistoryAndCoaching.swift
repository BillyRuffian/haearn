import SwiftUI

struct WorkoutHistoryPage: Decodable {
    let workouts: [WorkoutSummary]
    let nextBeforeId: Int?
}

struct WorkoutHistoryFilters: Equatable {
    var gym: CatalogItem?
    var day: String?
    var from: String?
    var to: String?
    var timeZone = TimeZone.current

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
    let openWorkout: (Int) -> Void
    @State private var workouts: [WorkoutSummary] = []
    @State private var nextBeforeId: Int?
    @State private var filters = WorkoutHistoryFilters()
    @State private var loadedFilters: WorkoutHistoryFilters?
    @State private var loading = true
    @State private var editingFilters = false

    var body: some View {
        List {
            if filters.isActive {
                Section {
                    if let gym = filters.gym { LabeledContent("Gym", value: gym.name) }
                    if let dates = filters.dates { LabeledContent("Dates", value: dates) }
                }
            }

            if loadedFilters == filters {
                if workouts.isEmpty {
                    ContentUnavailableView(filters.isActive ? "No matching workouts" : "No completed workouts",
                                           systemImage: "calendar")
                }
                ForEach(workouts) { workout in
                    NavigationLink {
                        WorkoutScreen(model: model, id: workout.id, openWorkout: openWorkout)
                    } label: {
                        LabeledContent(workout.gym, value: workout.startedAt.formatted(date: .abbreviated, time: .shortened))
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
        .navigationTitle("Workout history")
        .toolbar {
            Button("Filter workouts", systemImage: filters.isActive ? "line.3.horizontal.decrease.circle.fill"
                                                                    : "line.3.horizontal.decrease.circle") {
                editingFilters = true
            }
            .labelStyle(.iconOnly)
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
            loadedFilters = request
        }
        nextBeforeId = result.nextBeforeId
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

struct CoachingReview: Decodable, Identifiable {
    let id: Int
    let status: String
    let createdAt: Date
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
                    Text("Coaching is unavailable for this attempt.")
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
                        Button(review == nil ? "Analyse workout" : "Request another review") {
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
