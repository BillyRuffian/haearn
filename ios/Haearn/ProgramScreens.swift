import SwiftUI

struct ProgramLibraryScreen: View {
    @ObservedObject var model: HaearnModel
    let openWorkout: (Int) -> Void
    @State private var programs: [TrainingProgram] = []

    var body: some View {
        List(programs) { program in
            NavigationLink {
                ProgramDetailScreen(model: model, initial: program, openWorkout: openWorkout)
            } label: {
                VStack(alignment: .leading) {
                    Text(program.name)
                    Text("\(program.weeksCount) weeks").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Training programs")
        .toolbar {
            NavigationLink {
                ProgramEditor(model: model, program: nil) { result in
                    programs.append(result)
                    programs.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                }
            } label: {
                Label("New program", systemImage: "plus")
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        if let records = await model.performPlanning({ try await $0.programs() }) { programs = records }
    }
}

private struct ProgramEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let program: TrainingProgram?
    let onSave: (TrainingProgram) -> Void
    @State private var draft = ProgramDraft()

    var body: some View {
        Form {
            TextField("Name", text: $draft.name)
                .accessibilityIdentifier("program-name")
            TextField("Description", text: $draft.description, axis: .vertical)
            Stepper("\(draft.weeksCount) weeks", value: $draft.weeksCount, in: 1...52)
        }
        .navigationTitle(program == nil ? "New program" : "Edit program")
        .toolbar {
            Button("Save") {
                Task {
                    if let updated = await model.performPlanning({ try await $0.saveProgram(id: program?.id, draft: draft) }) {
                        onSave(updated)
                        dismiss()
                    }
                }
            }
            .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.busy)
        }
        .onAppear {
            if let program { draft = ProgramDraft(name: program.name, description: program.description ?? "", weeksCount: program.weeksCount) }
        }
    }
}

private struct ProgramDetailScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    @State private var program: TrainingProgram
    @State private var confirmArchive = false
    @State private var completingCycle: TrainingProgram.Cycle?
    @State private var confirmCompletion = false
    let openWorkout: (Int) -> Void

    init(model: HaearnModel, initial: TrainingProgram, openWorkout: @escaping (Int) -> Void) {
        self.model = model
        self.openWorkout = openWorkout
        _program = State(initialValue: initial)
    }

    var body: some View {
        List {
            Section {
                if let description = program.description, !description.isEmpty { Text(description) }
                NavigationLink("Edit program") { ProgramEditor(model: model, program: program) { program = $0 } }
                NavigationLink("Activate program") {
                    ProgramActivationScreen(model: model, programId: program.id) { program = $0 }
                }
                .disabled(program.sessions?.isEmpty != false)
            }
            Section("Schedule") {
                ForEach(program.sessions ?? []) { session in
                    NavigationLink {
                        ProgramSessionEditor(model: model, program: program, session: session) { program = $0 }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(session.displayName)
                            Text("Week \(session.weekNumber), \(ProgramDate.weekdays[session.weekday - 1])")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Remove", role: .destructive) {
                            Task { await apply { try await $0.deleteProgramSession(programId: program.id, sessionId: session.id) } }
                        }
                    }
                }
                NavigationLink("Add scheduled session") {
                    ProgramSessionEditor(model: model, program: program, session: nil) { program = $0 }
                }
            }
            if let cycles = program.cycles, !cycles.isEmpty {
                Section("Cycles") {
                    NavigationLink("Cycle history") {
                        ProgramCycleHistoryScreen(model: model, programId: program.id, openWorkout: openWorkout)
                    }
                    ForEach(cycles) { cycle in
                        NavigationLink {
                            ProgramCycleDetailScreen(model: model, cycleId: cycle.id, name: program.name, openWorkout: openWorkout)
                        } label: {
                            VStack(alignment: .leading) {
                                Text("\(ProgramDate.display(cycle.startsOn)) – \(ProgramDate.display(cycle.endsOn))")
                                Text(cycle.status.capitalized).foregroundStyle(.secondary)
                            }
                        }
                        if cycle.status == "active" {
                            Button("Complete cycle") {
                                completingCycle = cycle
                                confirmCompletion = true
                            }
                        }
                    }
                }
            }
            Button("Archive program", role: .destructive) { confirmArchive = true }
        }
        .navigationTitle(program.name)
        .disabled(model.busy)
        .task { await apply { try await $0.program(program.id) } }
        .refreshable { await apply { try await $0.program(program.id) } }
        .confirmationDialog("Archive this program?", isPresented: $confirmArchive, titleVisibility: .visible) {
            Button("Archive program", role: .destructive) {
                Task {
                    if await model.performPlanning({ try await $0.archiveProgram(program.id); return true }) == true { dismiss() }
                }
            }
        }
        .alert("Complete this cycle?", isPresented: $confirmCompletion) {
            Button("Cancel", role: .cancel) {}
            Button("Complete") {
                if let cycle = completingCycle {
                    Task { await apply { try await $0.completeCycle(programId: program.id, cycleId: cycle.id) } }
                }
            }
        }
    }

    private func apply(_ operation: (MobileAPI) async throws -> TrainingProgram) async {
        if let updated = await model.performPlanning(operation) { program = updated }
    }
}

private struct ProgramActivationScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let programId: Int
    let onSave: (TrainingProgram) -> Void
    @State private var startsOn = Calendar(identifier: .iso8601).dateInterval(of: .weekOfYear, for: .now)?.start ?? .now

    var body: some View {
        Form {
            DatePicker("Start date", selection: $startsOn, displayedComponents: .date)
            Text("A cycle starts on a Monday. Activation replaces the current active cycle.")
                .foregroundStyle(.secondary)
        }
        .navigationTitle("Activate program")
        .toolbar {
            Button("Activate") {
                Task {
                    if let program = await model.performPlanning({ try await $0.activateProgram(programId, startsOn: startsOn) }) {
                        onSave(program)
                        dismiss()
                    }
                }
            }
            .disabled(model.busy)
        }
    }
}

private struct ProgramSessionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let program: TrainingProgram
    let session: TrainingProgram.Session?
    let onSave: (TrainingProgram) -> Void
    @State private var draft = ProgramSessionDraft(workoutTemplateId: 0)
    @State private var templates: [TrainingTemplate] = []
    @State private var choosingTemplate = false

    var body: some View {
        Form {
            Button {
                choosingTemplate = true
            } label: {
                LabeledContent("Workout template", value: templates.first { $0.id == draft.workoutTemplateId }?.name ?? "Choose template")
            }
            .accessibilityIdentifier("program-session-template")
            TextField("Session name", text: $draft.name)
            TextField("Notes", text: $draft.notes, axis: .vertical)
            Stepper("Week \(draft.weekNumber)", value: $draft.weekNumber, in: 1...max(1, program.weeksCount))
            Picker("Weekday", selection: $draft.weekday) {
                ForEach(1...7, id: \.self) { day in Text(ProgramDate.weekdays[day - 1]).tag(day) }
            }
            TextField("Volume (%)", value: $draft.volumePercent, format: .number).keyboardType(.decimalPad)
            TextField("Intensity (%)", value: $draft.intensityPercent, format: .number).keyboardType(.decimalPad)
        }
        .navigationTitle(session == nil ? "Add session" : "Edit session")
        .toolbar {
            Button("Save") {
                Task {
                    if let program = await model.performPlanning({ try await $0.saveProgramSession(programId: program.id, sessionId: session?.id, draft: draft) }) {
                        onSave(program)
                        dismiss()
                    }
                }
            }
            .disabled(draft.workoutTemplateId == 0 || model.busy)
        }
        .sheet(isPresented: $choosingTemplate) {
            NavigationStack {
                List(templates) { template in
                    Button(template.name) {
                        draft.workoutTemplateId = template.id
                        choosingTemplate = false
                    }
                }
                .navigationTitle("Workout templates")
                .toolbar { Button("Cancel") { choosingTemplate = false } }
                .overlay {
                    if templates.isEmpty { ContentUnavailableView("No workout templates", systemImage: "list.clipboard") }
                }
            }
        }
        .task {
            if let session {
                draft = ProgramSessionDraft(workoutTemplateId: session.workoutTemplateId, name: session.name ?? "",
                    notes: session.notes ?? "", weekNumber: session.weekNumber, weekday: session.weekday,
                    volumePercent: session.volumePercent, intensityPercent: session.intensityPercent)
            }
            if let records = await model.performPlanning({ try await $0.templates() }) { templates = records }
        }
    }
}

struct TodayTrainingScreen: View {
    @ObservedObject var model: HaearnModel
    let weightUnit: PlanningWeightUnit
    let openWorkout: (Int) -> Void
    @State private var today: TrainingToday?

    var body: some View {
        List {
            if let today {
                if let name = today.programName {
                    Section {
                        LabeledContent(name, value: today.date)
                            .accessibilityIdentifier("today-active-program")
                        if let cycleId = today.cycleId {
                            NavigationLink("Cycle history") {
                                ProgramCycleDetailScreen(model: model, cycleId: cycleId, name: name, openWorkout: openWorkout)
                            }
                        }
                    }
                }
                if today.sessions.isEmpty {
                    ContentUnavailableView("No session scheduled", systemImage: "calendar")
                }
                ForEach(today.sessions) { session in
                    Section(session.displayName) {
                        LabeledContent("Template", value: session.templateName)
                        LabeledContent("Status", value: session.status.replacingOccurrences(of: "_", with: " ").capitalized)
                        if let score = session.adherenceScore { LabeledContent("Adherence", value: "\(score)%") }
                        ForEach(session.prescription) { prescription in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(prescription.exerciseName).font(.headline)
                                if let machine = prescription.machineName { Text(machine) }
                                Text(prescriptionDetails(prescription)).foregroundStyle(.secondary)
                                if let notes = prescription.notes, !notes.isEmpty { Text(notes).font(.footnote) }
                            }
                        }
                        sessionActions(session)
                    }
                }
            }
        }
        .navigationTitle("Today’s session")
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private func sessionActions(_ session: TrainingToday.Session) -> some View {
        if let workoutId = session.workoutId {
            Button("Open workout") { openWorkout(workoutId) }
        } else if session.status == "skipped" {
            Button("Restore session") {
                Task {
                    if await model.performPlanning({ try await $0.restoreToday(session.id); return true }) == true { await load() }
                }
            }
        } else {
            NavigationLink("Start session") {
                SessionExecutionScreen(model: model, session: session, skipping: false) { id in
                    if let id { openWorkout(id) }
                    Task { await load() }
                }
            }
            NavigationLink("Skip session") {
                SessionExecutionScreen(model: model, session: session, skipping: true) { _ in Task { await load() } }
            }
        }
    }

    private func load() async {
        if let current = await model.performPlanning({ try await $0.today() }) { today = current }
    }

    private func prescriptionDetails(_ row: TrainingToday.Prescription) -> String {
        var parts = ["\(row.targetSets) sets"]
        if let reps = row.targetReps { parts.append("\(reps) reps") }
        if row.targetWeightKg > 0 {
            parts.append("\(weightUnit.formatted(kilograms: row.targetWeightKg)) \(weightUnit.rawValue)")
        }
        return parts.joined(separator: " · ")
    }
}

private struct SessionExecutionScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let session: TrainingToday.Session
    let skipping: Bool
    let onSave: (Int?) -> Void
    @State private var gymId: Int?
    @State private var gyms: [CatalogItem] = []
    @State private var volume: Double = 100
    @State private var intensity: Double = 100
    @State private var reason: String?
    @State private var notes = ""

    var body: some View {
        Form {
            if skipping {
                reasonPicker("Reason for skipping")
            } else {
                TrainingGymPicker(gyms: gyms, selected: $gymId)
                TextField("Volume (%)", value: $volume, format: .number).keyboardType(.decimalPad)
                TextField("Intensity (%)", value: $intensity, format: .number).keyboardType(.decimalPad)
                reasonPicker("Adjustment reason")
            }
            TextField("Notes", text: $notes, axis: .vertical)
        }
        .navigationTitle(skipping ? "Skip session" : "Start session")
        .toolbar {
            Button(skipping ? "Skip" : "Start") { Task { await submit() } }
                .disabled(model.busy)
        }
        .onAppear {
            volume = session.volumePercent
            intensity = session.intensityPercent
        }
        .task {
            if !skipping, let records = await model.performPlanning({ try await $0.gyms() }) { gyms = records }
        }
    }

    private func reasonPicker(_ title: String) -> some View {
        Picker(title, selection: $reason) {
            Text("None").tag(String?.none)
            Text("Equipment busy").tag(Optional("equipment_busy"))
            Text("Fatigue").tag(Optional("fatigue"))
            Text("Pain").tag(Optional("pain"))
            Text("Time").tag(Optional("time"))
            Text("Other").tag(Optional("other"))
        }
    }

    private func submit() async {
        if skipping {
            let draft = SessionExecutionDraft(skipReason: reason, skipNotes: notes)
            if await model.performPlanning({ try await $0.skipToday(session.id, draft: draft); return true }) == true {
                dismiss()
                onSave(nil)
            }
        } else {
            let draft = SessionExecutionDraft(gymId: gymId, volumePercent: volume, intensityPercent: intensity,
                adjustmentReason: reason, adjustmentNotes: notes)
            if let id = await model.performPlanning({ try await $0.startToday(session.id, draft: draft) }) {
                dismiss()
                onSave(id)
            }
        }
    }
}
