import SwiftUI

struct WorkoutHistoryPage: Decodable {
    let workouts: [WorkoutSummary]
    let nextBeforeId: Int?
}

struct WorkoutHistoryScreen: View {
    @ObservedObject var model: HaearnModel
    let openWorkout: (Int) -> Void
    @State private var workouts: [WorkoutSummary] = []
    @State private var nextBeforeId: Int?
    @State private var filterByDate = false
    @State private var date = Date.now
    @State private var loaded = false

    var body: some View {
        List {
            Section {
                Toggle("Filter by date", isOn: $filterByDate).disabled(model.busy)
                if filterByDate {
                    DatePicker("Workout date", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .disabled(model.busy)
                }
            }
            if workouts.isEmpty {
                if loaded {
                    ContentUnavailableView("No completed workouts", systemImage: "calendar")
                } else if model.busy {
                    ProgressView()
                } else {
                    Button("Load workouts") { Task { await load() } }
                }
            }
            ForEach(workouts) { workout in
                NavigationLink {
                    WorkoutScreen(model: model, id: workout.id, openWorkout: openWorkout)
                } label: {
                    LabeledContent(workout.gym, value: workout.startedAt.formatted(date: .abbreviated, time: .shortened))
                }
            }
            if let nextBeforeId {
                Button("Load older workouts") { Task { await load(before: nextBeforeId) } }
                    .disabled(model.busy)
            }
        }
        .navigationTitle("Workout history")
        .task(id: filterByDate ? date : nil) { await load() }
        .refreshable { await load() }
    }

    private func load(before: Int? = nil) async {
        let queryDay = filterByDate ? ProgramDate.day(date) : nil
        if let result = await model.loadScreen({ try await $0.workoutHistory(before: before, day: queryDay) }) {
            if before == nil { workouts = result.workouts }
            else { workouts.append(contentsOf: result.workouts) }
            nextBeforeId = result.nextBeforeId
            loaded = true
        }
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
