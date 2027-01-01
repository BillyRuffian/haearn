import SwiftUI
import WatchKit

@main
struct HaearnWatchApp: App {
    @State private var session = WatchSession()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            WatchHome(session: session)
                .tint(.orange)
                .privacySensitive()
                .task(id: phase) {
                    guard phase == .active else { return }
                    #if IOS_FIXTURE && targetEnvironment(simulator)
                    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
                    #endif
                    WorkoutCompanion.shared.activate()
                    if session.recording == nil { await session.restore() }
                    else { await session.run { try await session.refresh() } }
                }
                .onReceive(NotificationCenter.default.publisher(for: WorkoutCompanion.refresh)) { _ in
                    guard phase == .active, session.recording != nil else { return }
                    Task { await session.run { try await session.refresh() } }
                }
                .task(id: phase == .active && session.recording != nil) {
                    while phase == .active, !Task.isCancelled, session.recording != nil {
                        try? await Task.sleep(for: .seconds(session.offline ? 45 : 30))
                        guard !Task.isCancelled, session.recording != nil else { return }
                        await session.run { try await session.refresh() }
                    }
                }
        }
    }
}

struct WatchHome: View {
    @Bindable var session: WatchSession
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var finishing = false
    @State private var signingOut = false
    @State private var discarding = false

    var body: some View {
        NavigationStack {
            List {
                if let state = session.recording {
                    if session.offline || state.unsynced {
                        Button { Task { await session.run { try await session.refresh() } } } label: {
                            Label(state.unsynced ? "Sync pending" : "Offline · Retry", systemImage: "arrow.triangle.2.circlepath")
                        }
                        if state.unsynced {
                            Button("Review pending") { discarding = true }
                        }
                    }
                    if let workout = state.workout {
                        HStack {
                            Image(systemName: "dumbbell.fill").foregroundStyle(.orange)
                            Text(workout.gym).font(.headline)
                        }.listRowBackground(Color.clear)
                        if let until = state.restUntil, until > .now {
                            Label { Text(timerInterval: min(Date.now, until)...until).monospacedDigit() }
                                icon: { Image(systemName: "figure.cooldown") }
                                .foregroundStyle(.mint).font(.title2)
                        }
                        ForEach(workout.exercises) { entry in
                            NavigationLink {
                                WatchLogger(session: session, entry: entry)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(entry.name).font(.headline)
                                    if let machine = entry.machine { Text(machine).font(.caption2) }
                                    let queued = state.pending.filter { $0.entryID == entry.id }
                                    let count = entry.sets.count + queued.count
                                    if let last = queued.last?.input ?? entry.sets.last?.input {
                                        Text("#\(count) · \(last.summary(unit: entry.loggingContext.unit))")
                                            .font(.caption).foregroundStyle(.orange)
                                    } else {
                                        Text("Log first set").font(.caption).foregroundStyle(.orange)
                                    }
                                }
                            }.disabled(state.finishID != nil)
                        }
                        if state.finishID == nil {
                            NavigationLink("Add exercise") { WatchExercises(session: session, workoutID: workout.id) }
                                .disabled(session.offline || state.unsynced)
                            Button("Finish workout", systemImage: "checkmark.circle") { finishing = true }
                        } else {
                            Text("Finish queued").foregroundStyle(.orange)
                        }
                    } else {
                        Section("Start workout") {
                            ForEach(session.gyms) { gym in
                                Button(gym.name) {
                                    Task { await session.run { try session.accept(try await session.api.start(gymId: gym.id)) } }
                                }
                            }
                            if session.gyms.isEmpty { Text("Add a gym in Haearn first.") }
                        }
                    }
                    Button("Refresh") { Task { await session.run { try await session.refresh() } } }
                    Button("Sign out", role: .destructive) { signingOut = true }
                } else if let challenge = session.challenge {
                    Text("Enter the code from your email.")
                    TextField("Email code", text: $code)
                    Button("Verify") {
                        Task {
                            await session.run {
                                let user = try await session.api.verify(challengeId: challenge, code: code)
                                code = ""
                                try await session.connect(user)
                            }
                        }
                    }
                    Button("Cancel") { session.challenge = nil; code = "" }
                } else {
                    if session.offline {
                        Button("Reconnect") { Task { await session.restore() } }
                    }
                    TextField("Email", text: $email).textContentType(.emailAddress)
                    SecureField("Password", text: $password)
                    Button("Sign in") {
                        Task {
                            await session.run {
                                defer { password = "" }
                                session.challenge = try await session.api.challenge(email: email, password: password)
                            }
                        }
                    }.disabled(email.isEmpty || password.isEmpty)
                }
            }
            .navigationTitle("Haearn")
            .confirmationDialog("Finish workout?", isPresented: $finishing) {
                Button("Finish") { Task { await session.finish() } }
            }
            .confirmationDialog("Sign out and remove unsynced changes?", isPresented: $signingOut) {
                Button("Sign out", role: .destructive) { Task { await session.signOut() } }
            }
            .confirmationDialog("Pending changes", isPresented: $discarding) {
                Button("Discard pending changes", role: .destructive) {
                    Task {
                        await session.run {
                            guard var next = session.recording else { return }
                            next.pending = []
                            next.finishID = nil
                            try session.save(next)
                            try await session.refresh()
                        }
                    }
                }
            } message: {
                Text(session.recording?.pending.map { $0.input.summary(unit: $0.context.unit) }.joined(separator: "\n") ?? "")
            }
        }
        .id(session.recording?.workout?.id)
        .disabled(session.busy)
        .overlay { if session.busy { ProgressView().allowsHitTesting(false) } }
        .alert("Haearn", isPresented: Binding(get: { session.message != nil }, set: { if !$0 { session.message = nil } })) {
            Button("OK") { session.message = nil }
        } message: { Text(session.message ?? "") }
    }
}

struct WatchExercises: View {
    let session: WatchSession
    let workoutID: Int
    @State private var search = ""
    @State private var selected: CatalogItem?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            TextField("Find exercise", text: $search)
            ForEach(session.exercises) { exercise in
                Button(exercise.name) {
                    Task {
                        await session.run {
                            session.equipment = try await session.api.equipment(workoutID, exerciseId: exercise.id)
                            selected = exercise
                        }
                    }
                }
            }
        }
        .task(id: search) {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await session.run { session.exercises = try await session.api.exercises(search: search) }
        }
        .sheet(item: $selected) { item in
            List {
                Button("No equipment") { add(item, nil) }
                ForEach(session.equipment) { machine in Button(machine.name) { add(item, machine.id) } }
            }.disabled(session.busy)
        }
    }

    func add(_ exercise: CatalogItem, _ machine: Int?) {
        Task {
            await session.run {
                try session.accept(try await session.api.addExercise(workoutID, exerciseId: exercise.id, machineId: machine, blockId: nil))
                selected = nil
                dismiss()
            }
        }
    }
}

struct WatchLogger: View {
    let session: WatchSession
    let entry: WorkoutDetail.Entry
    @State private var weight = 0.0
    @State private var amount = 1
    @State private var warmup = false
    @State private var reserve: Int?
    @State private var adjustingWeight = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let machine = entry.machine { Text(machine).font(.caption) }
            if entry.hasWeight {
                Button { adjustingWeight = true } label: {
                    HStack {
                        Text("\(weight.formatted()) \(entry.loggingContext.unit)")
                            .font(.title3.bold().monospacedDigit())
                        Spacer()
                        Image(systemName: "digitalcrown.horizontal.arrow.clockwise").foregroundStyle(.orange)
                    }
                }
                .accessibilityLabel("Weight, \(weight.formatted()) \(entry.loggingContext.unit)")
                .sheet(isPresented: $adjustingWeight) {
                    CrownWeight(weight: $weight, unit: entry.loggingContext.unit)
                }
            }
            let suffix = entry.exerciseType == "time" ? "sec" : entry.exerciseType == "distance" ? "m" : "reps"
            Stepper("\(amount) \(suffix)", value: $amount, in: 1...99999)
            Button("Log set", systemImage: "plus.circle.fill") {
                let input = SetInput(weightValue: entry.hasWeight ? weight : nil,
                    reps: entry.exerciseType == "reps" ? amount : nil,
                    durationSeconds: entry.exerciseType == "time" ? amount : nil,
                    distanceMeters: entry.exerciseType == "distance" ? Double(amount) : nil, isWarmup: warmup,
                    details: reserve.map { SetTrackingDetails(rir: $0) })
                Task {
                    await session.log(input, entry: entry)
                    if session.message == nil { WKInterfaceDevice.current().play(.success); dismiss() }
                }
            }.buttonStyle(.borderedProminent)
            Toggle("Warm-up", isOn: $warmup)
            Picker("RIR", selection: $reserve) {
                Text("None").tag(nil as Int?)
                ForEach(0...10, id: \.self) { value in Text("\(value)").tag(Optional(value)) }
            }.pickerStyle(.navigationLink)
            if let current = session.recording?.workout?.exercises.first(where: { $0.id == entry.id }) {
                ForEach(session.recording?.pending.filter { $0.entryID == entry.id } ?? []) { set in
                    Label(set.input.summary(unit: set.context.unit), systemImage: "clock")
                }
                ForEach(current.sets.reversed()) { set in Text(set.input.summary(unit: current.loggingContext.unit)) }
            }
        }
        .navigationTitle(entry.name)
        .onAppear {
            let last = session.recording?.pending.last(where: { $0.entryID == entry.id })?.input ?? entry.sets.last?.input
            weight = last?.weightValue ?? 0
            amount = last?.reps ?? last?.durationSeconds ?? Int(min(99999, max(1, last?.distanceMeters ?? 1)))
        }
    }
}

struct CrownWeight: View {
    @Binding var weight: Double
    let unit: String
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        VStack {
            Text("Weight · \(unit)").font(.caption).foregroundStyle(.secondary)
            Text(weight.formatted())
                .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                .minimumScaleFactor(0.6)
                .foregroundStyle(.orange)
                .focusable()
                .focused($focused)
                .digitalCrownRotation($weight, from: 0, through: 2000, by: 0.5, sensitivity: .medium,
                                      isContinuous: false, isHapticFeedbackEnabled: true)
                .accessibilityAdjustableAction { direction in
                    weight = min(2000, max(0, weight + (direction == .increment ? 0.5 : -0.5)))
                }
            HStack {
                Button("−5") { weight = max(0, weight - 5) }
                Button("+5") { weight = min(2000, weight + 5) }
            }
            Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
        }.onAppear { focused = true }
    }
}
