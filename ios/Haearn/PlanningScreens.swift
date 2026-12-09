import SwiftUI

struct AccountPreferencesScreen: View {
    @ObservedObject var model: HaearnModel
    @AppStorage(HaearnApp.keepWorkoutScreenAwakeKey) private var keepWorkoutScreenAwake = false
    @State private var preferences: AccountPreferences?
    @State private var gyms: [CatalogItem] = []
    @State private var saved = false

    var body: some View {
        Form {
            Section("This device") {
                Toggle("Keep screen awake during workouts", isOn: $keepWorkoutScreenAwake)
                    .accessibilityIdentifier("keep-workout-screen-awake")
            }
            if let values = Binding($preferences) {
                Section("Profile") {
                    TextField("Name", text: values.name)
                        .accessibilityIdentifier("preferences-name")
                    Picker("Weight unit", selection: values.preferredUnit) {
                        Text("Kilograms").tag("kg")
                        Text("Pounds").tag("lbs")
                    }
                    Picker("Default gym", selection: values.defaultGymId) {
                        Text("None").tag(Int?.none)
                        ForEach(gyms) { gym in Text(gym.name).tag(Optional(gym.id)) }
                    }
                }
                Section("Training") {
                    Stepper("Default rest: \(values.defaultRestSeconds.wrappedValue) seconds",
                        value: values.defaultRestSeconds, in: RestTimer.defaultRange)
                    Picker("Strength scoring category", selection: values.strengthScoringSex) {
                        Text("Disabled").tag(String?.none)
                        Text("Female").tag(Optional("female"))
                        Text("Male").tag(Optional("male"))
                    }
                }
                Section("Updates") {
                    Toggle("Weekly summary email", isOn: values.weeklySummaryEmail)
                    Toggle("Workout review alerts", isOn: values.notifyAiAnalysisPush)
                }
                if saved { Text("Preferences saved").foregroundStyle(.secondary) }
            } else {
                Button("Load preferences") { Task { await load() } }.disabled(model.busy)
            }
        }
        .toolbar {
            if let values = Binding($preferences) {
                Button("Save") {
                    Task {
                        if let updated = await model.savePreferences(values.wrappedValue) {
                            preferences = updated
                            saved = true
                        }
                    }
                }
                .disabled(values.name.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.busy)
            }
        }
        .navigationTitle("Preferences")
        .task { if preferences == nil { await load() } }
    }

    private func load() async {
        if let result = await model.performPlanning({ api in
            let values = try await api.preferences()
            let gyms = try await api.gyms()
            return (values, gyms)
        }) {
            preferences = result.0
            gyms = result.1
        }
    }
}

struct PlanningScreen: View {
    @ObservedObject var model: HaearnModel
    @State private var workout: OpenWorkout?

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    TodayTrainingScreen(model: model, openWorkout: showWorkout)
                } label: {
                    Label("Today’s session", systemImage: "calendar.day.timeline.left")
                }
                NavigationLink {
                    TemplateLibraryScreen(model: model, openWorkout: showWorkout)
                } label: {
                    Label("Workout templates", systemImage: "list.clipboard")
                }
                NavigationLink {
                    ProgramLibraryScreen(model: model, openWorkout: showWorkout)
                } label: {
                    Label("Training programs", systemImage: "calendar.badge.clock")
                }
                NavigationLink {
                    ProgramCycleHistoryScreen(model: model, openWorkout: showWorkout)
                } label: {
                    Label("Program history", systemImage: "calendar.badge.checkmark")
                }
            }
            .navigationTitle("Planning")
            .sheet(item: $workout) { item in
                NavigationStack { WorkoutScreen(model: model, id: item.id, openWorkout: showWorkout) }
            }
        }
    }

    private func showWorkout(_ id: Int) {
        workout = OpenWorkout(id: id)
    }

    private struct OpenWorkout: Identifiable { let id: Int }
}

struct TrainingGymPicker: View {
    let gyms: [CatalogItem]
    @Binding var selected: Int?

    var body: some View {
        Picker("Gym", selection: $selected) {
            Text("Default gym").tag(Int?.none)
            ForEach(gyms) { gym in Text(gym.name).tag(Optional(gym.id)) }
        }
    }
}

struct TemplateLibraryScreen: View {
    @ObservedObject var model: HaearnModel
    let openWorkout: (Int) -> Void
    @State private var templates: [TrainingTemplate] = []

    var body: some View {
        List(templates) { template in
            NavigationLink {
                TemplateDetailScreen(model: model, initial: template, openWorkout: openWorkout)
            } label: {
                Label(template.name, systemImage: template.pinned ? "pin.fill" : "list.bullet.rectangle")
            }
        }
        .navigationTitle("Workout templates")
        .toolbar {
            NavigationLink {
                TemplateEditor(model: model, template: nil) { record in
                    templates.insert(record, at: 0)
                }
            } label: {
                Label("New template", systemImage: "plus")
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        if let loaded = await model.performPlanning({ try await $0.templates() }) { templates = loaded }
    }
}

private struct TemplateEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let template: TrainingTemplate?
    let onSave: (TrainingTemplate) -> Void
    @State private var draft = TemplateDraft()

    var body: some View {
        Form {
            TextField("Name", text: $draft.name)
                .accessibilityIdentifier("template-name")
            TextField("Description", text: $draft.description, axis: .vertical)
            Toggle("Pin template", isOn: $draft.pinned)
        }
        .navigationTitle(template == nil ? "New template" : "Edit template")
        .toolbar {
            Button("Save") {
                Task {
                    if let result = await model.performPlanning({ try await $0.saveTemplate(id: template?.id, draft: draft) }) {
                        onSave(result)
                        dismiss()
                    }
                }
            }
            .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.busy)
        }
        .onAppear {
            if let template { draft = TemplateDraft(name: template.name, description: template.description ?? "", pinned: template.pinned) }
        }
    }
}

private struct TemplateDetailScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let openWorkout: (Int) -> Void
    @State private var template: TrainingTemplate
    @State private var gymId: Int?
    @State private var gyms: [CatalogItem] = []
    @State private var confirmDelete = false
    @State private var ordering = false

    init(model: HaearnModel, initial: TrainingTemplate, openWorkout: @escaping (Int) -> Void) {
        self.model = model
        self.openWorkout = openWorkout
        _template = State(initialValue: initial)
    }

    var body: some View {
        List {
            Section {
                if let description = template.description, !description.isEmpty { Text(description) }
                NavigationLink("Edit template") {
                    TemplateEditor(model: model, template: template) { template = $0 }
                }
                TrainingGymPicker(gyms: gyms, selected: $gymId)
                Button("Start or add to workout") {
                    Task {
                        if let id = await model.performPlanning({ try await $0.startTemplate(template.id, gymId: gymId) }) {
                            openWorkout(id)
                        }
                    }
                }
            }
            ForEach(Array((template.blocks ?? []).enumerated()), id: \.element.id) { index, block in
                Section("Block \(index + 1)") {
                    ForEach(block.exercises) { entry in
                        NavigationLink {
                            TemplateExerciseEditor(model: model, templateId: template.id, blockId: block.id, entry: entry) {
                                template = $0
                            }
                        } label: {
                            VStack(alignment: .leading) {
                                Text(entry.name)
                                if let machine = entry.machine { Text(machine).font(.subheadline) }
                                Text(targetDescription(entry)).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions(allowsFullSwipe: false) {
                            Button("Archive", role: .destructive) {
                                Task { await apply { try await $0.archiveTemplateExercise(templateId: template.id, entryId: entry.id) } }
                            }
                        }
                    }
                    NavigationLink("Add to block") {
                        TemplateExerciseEditor(model: model, templateId: template.id, blockId: block.id, entry: nil) { template = $0 }
                    }
                    Button("Archive block", role: .destructive) {
                        Task { await apply { try await $0.archiveTemplateBlock(templateId: template.id, blockId: block.id) } }
                    }
                }
            }
            Section {
                NavigationLink("Add exercise") {
                    TemplateExerciseEditor(model: model, templateId: template.id, blockId: nil, entry: nil) { template = $0 }
                }
                if (template.blocks?.count ?? 0) > 1 { Button("Reorder blocks") { ordering = true } }
            }
            if let archived = template.archivedExercises, !archived.isEmpty {
                Section("Archived exercises") {
                    ForEach(archived) { entry in
                        Button("Restore \(entry.name)") {
                            Task { await apply { try await $0.restoreTemplateExercise(templateId: template.id, entryId: entry.id) } }
                        }
                    }
                }
            }
            Button("Delete template", role: .destructive) { confirmDelete = true }
        }
        .navigationTitle(template.name)
        .disabled(model.busy)
        .task {
            await apply { try await $0.template(template.id) }
            if let records = await model.performPlanning({ try await $0.gyms() }) { gyms = records }
        }
        .refreshable { await apply { try await $0.template(template.id) } }
        .confirmationDialog("Delete this template?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete template", role: .destructive) {
                Task {
                    if await model.performPlanning({ try await $0.deleteTemplate(template.id); return true }) == true { dismiss() }
                }
            }
        }
        .sheet(isPresented: $ordering) {
            BlockOrderScreen(blocks: template.blocks ?? []) { ids in
                if let result = await model.performPlanning({ try await $0.reorderTemplateBlocks(templateId: template.id, blockIds: ids) }) {
                    template = result
                    return true
                }
                return false
            }
        }
    }

    private func apply(_ operation: (MobileAPI) async throws -> TrainingTemplate) async {
        if let result = await model.performPlanning(operation) { template = result }
    }

    private func targetDescription(_ entry: TrainingTemplate.Entry) -> String {
        var parts: [String] = []
        if let count = entry.targetSets { parts.append("\(count) sets") }
        if let reps = entry.targetReps { parts.append("\(reps) reps") }
        if let weight = entry.targetWeightKg { parts.append("\(weight.formatted()) kg") }
        return parts.joined(separator: " · ")
    }
}

private struct BlockOrderScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State var blocks: [TrainingTemplate.Block]
    let save: ([Int]) async -> Bool

    var body: some View {
        NavigationStack {
            List {
                ForEach(blocks) { block in
                    Text(block.exercises.map(\.name).joined(separator: ", "))
                }
                .onMove { from, to in blocks.move(fromOffsets: from, toOffset: to) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder blocks")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await save(blocks.map(\.id)) { dismiss() } } }
                }
            }
        }
    }
}

private struct TemplateExerciseEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let templateId: Int
    let blockId: Int?
    let entry: TrainingTemplate.Entry?
    let onSave: (TrainingTemplate) -> Void
    @State private var draft = TemplateExerciseDraft(exerciseId: 0)
    @State private var exercises: [CatalogItem] = []
    @State private var equipment: [CatalogItem] = []
    @State private var search = ""

    var body: some View {
        Form {
            TextField("Find exercise", text: $search)
                .submitLabel(.search)
                .onSubmit { Task { await loadExercises() } }
            Picker("Exercise", selection: $draft.exerciseId) {
                Text("Choose exercise").tag(0)
                ForEach(exercises) { item in Text(item.name).tag(item.id) }
            }
            Picker("Equipment", selection: $draft.machineId) {
                Text("None").tag(Int?.none)
                ForEach(equipment) { item in Text(item.name).tag(Optional(item.id)) }
            }
            TextField("Target sets", value: $draft.targetSets, format: .number).keyboardType(.numberPad)
            TextField("Target reps", value: $draft.targetReps, format: .number).keyboardType(.numberPad)
            TextField("Target weight (kg)", value: $draft.targetWeightKg, format: .number).keyboardType(.decimalPad)
            TextField("Setup notes", text: $draft.persistentNotes, axis: .vertical)
        }
        .navigationTitle(entry == nil ? "Add template exercise" : "Edit template exercise")
        .toolbar {
            Button("Save") {
                Task {
                    if let result = await model.performPlanning({
                        try await $0.saveTemplateExercise(templateId: templateId, entryId: entry?.id, draft: draft)
                    }) {
                        onSave(result)
                        dismiss()
                    }
                }
            }
            .disabled(draft.exerciseId == 0 || model.busy)
        }
        .task {
            draft = TemplateExerciseDraft(exerciseId: entry?.exerciseId ?? 0, machineId: entry?.machineId,
                blockId: blockId, targetSets: entry?.targetSets, targetReps: entry?.targetReps,
                targetWeightKg: entry?.targetWeightKg, persistentNotes: entry?.persistentNotes ?? "")
            await loadExercises()
            if let items = await model.performPlanning({ try await $0.templateEquipment() }) { equipment = items }
        }
    }

    private func loadExercises() async {
        if var result = await model.performPlanning({ try await $0.exercises(search: search) }) {
            if let current = exercises.first(where: { $0.id == draft.exerciseId }),
               !result.contains(where: { $0.id == current.id }) {
                result.insert(current, at: 0)
            } else if let entry, !result.contains(where: { $0.id == entry.exerciseId }) {
                result.insert(CatalogItem(id: entry.exerciseId, name: entry.name), at: 0)
            }
            exercises = result
        }
    }
}
