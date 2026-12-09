import SwiftUI

struct LibraryOptions: Decodable {
    let exerciseTypes: [String]
    let muscleGroups: [String]
    let liftKeys: [String]
    let equipmentTypes: [String]
}

struct GymRecord: Decodable, Identifiable {
    let id: Int
    let name: String
    let location: String?
    let notes: String?
    let `default`: Bool
    let machines: [MachineRecord]?
}

struct MachineRecord: Decodable, Identifiable {
    let id: Int
    let name: String
    let equipmentType: String
    let weightRatio: Double?
    let displayUnit: String?
    let notes: String?
    let seatSetting: String?
    let pinSetting: String?
    let handleSetting: String?
    let retired: Bool
}

struct ExerciseRecord: Decodable, Identifiable {
    let id: Int
    let name: String
    let exerciseType: String
    let hasWeight: Bool
    let description: String?
    let primaryMuscleGroup: String?
    let formCues: String?
    let strengthLiftKey: String?
    let owned: Bool
}

struct GymDraft: Encodable { var name = ""; var location = ""; var notes = "" }
struct MachineDraft: Encodable {
    var name = ""
    var equipmentType = "machine"
    var weightRatio = 1.0
    var displayUnit = "kg"
    var notes = ""
    var seatSetting = ""
    var pinSetting = ""
    var handleSetting = ""
}
struct ExerciseDraft: Encodable {
    var name = ""
    var exerciseType = "reps"
    var hasWeight = true
    var description = ""
    var primaryMuscleGroup = "chest"
    var formCues = ""
    var strengthLiftKey = ""
}

struct LibraryScreen: View {
    @ObservedObject var model: HaearnModel
    let openWorkout: (Int) -> Void

    var body: some View {
        List {
            NavigationLink("Gyms and equipment") { GymLibrary(model: model) }
            NavigationLink("Exercise library") { ExerciseLibrary(model: model, openWorkout: openWorkout) }
        }
        .navigationTitle("Training library")
    }
}

private struct GymLibrary: View {
    @ObservedObject var model: HaearnModel
    @State private var gyms: [GymRecord] = []
    @State private var adding = false

    var body: some View {
        List {
            ForEach(gyms) { gym in
                NavigationLink {
                    GymLibraryDetail(model: model, record: gym, refresh: load)
                } label: {
                    VStack(alignment: .leading) {
                        Text(gym.name)
                        if gym.default { Text("Default gym").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .navigationTitle("Gyms")
        .toolbar { Button("Add gym", systemImage: "plus") { adding = true } }
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $adding) { GymEditor(model: model, record: nil) { _ in await load() } }
    }

    private func load() async {
        if let result = await model.performPlanning({ try await $0.libraryGyms() }) { gyms = result }
    }
}

private struct GymLibraryDetail: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let record: GymRecord
    let refresh: () async -> Void
    @State private var detail: GymRecord?
    @State private var editing = false
    @State private var machineEditor: MachineSelection?
    @State private var confirmDelete = false

    private struct MachineSelection: Identifiable { let id = UUID(); let machine: MachineRecord? }

    private var gym: GymRecord { detail ?? record }

    var body: some View {
        List {
            if let location = gym.location, !location.isEmpty { LabeledContent("Location", value: location) }
            if let notes = gym.notes, !notes.isEmpty { Text(notes) }
            if !gym.default {
                Button("Make default gym") {
                    Task {
                        if await model.performPlanning({ try await $0.makeDefaultGym(gym.id) }) != nil {
                            await load()
                            await refresh()
                        }
                    }
                }
            }
            Section("Equipment") {
                ForEach(gym.machines ?? []) { machine in
                    Button { machineEditor = MachineSelection(machine: machine) } label: {
                        LabeledContent(machine.name, value: machine.retired ? "Retired" : humanized(machine.equipmentType))
                    }
                    .foregroundStyle(.primary)
                }
                Button("Add equipment", systemImage: "plus") { machineEditor = MachineSelection(machine: nil) }
            }
            Button("Delete gym", role: .destructive) { confirmDelete = true }
        }
        .navigationTitle(gym.name)
        .toolbar { Button("Edit") { editing = true } }
        .disabled(model.busy)
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $editing) { GymEditor(model: model, record: gym) { _ in
            await load()
            await refresh()
        } }
        .sheet(item: $machineEditor) { item in MachineEditor(model: model, gymId: gym.id, machine: item.machine, refresh: load) }
        .alert("Delete this gym?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                Task {
                    if await model.performPlanning({ try await $0.deleteGym(gym.id); return true }) == true {
                        dismiss()
                        await refresh()
                    }
                }
            }
        } message: {
            Text("Its equipment will also be removed. Gyms used in workout history are kept.")
        }
    }

    private func load() async {
        if let result = await model.performPlanning({ try await $0.libraryGym(record.id) }) { detail = result }
    }
}

struct GymEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let record: GymRecord?
    let onSave: (GymRecord) async -> Void
    @State private var draft = GymDraft()

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $draft.name)
                TextField("Location", text: $draft.location)
                TextField("Notes", text: $draft.notes, axis: .vertical)
            }
            .navigationTitle(record == nil ? "New gym" : "Gym details")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            if let gym = await model.performPlanning({ try await $0.saveGym(record?.id, draft: draft) }) {
                                dismiss()
                                await onSave(gym)
                            }
                        }
                    }
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.busy)
                }
            }
        }
        .onAppear {
            if let record { draft = GymDraft(name: record.name, location: record.location ?? "", notes: record.notes ?? "") }
        }
    }
}

private struct MachineEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let gymId: Int
    let machine: MachineRecord?
    let refresh: () async -> Void
    @State private var draft = MachineDraft()
    @State private var options: LibraryOptions?
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $draft.name)
                if let options {
                    Picker("Equipment type", selection: $draft.equipmentType) {
                        ForEach(options.equipmentTypes, id: \.self) { Text(humanized($0)).tag($0) }
                    }
                }
                Picker("Display unit", selection: $draft.displayUnit) {
                    Text("Kilograms").tag("kg")
                    Text("Pounds").tag("lbs")
                }
                TextField("Load ratio", value: $draft.weightRatio, format: .number).keyboardType(.decimalPad)
                Section("Setup") {
                    TextField("Seat", text: $draft.seatSetting)
                    TextField("Pin", text: $draft.pinSetting)
                    TextField("Handle", text: $draft.handleSetting)
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                }
                if let machine {
                    NavigationLink {
                        EquipmentPhotosScreen(model: model, machineId: machine.id, machineName: machine.name, canEdit: true)
                    } label: {
                        Label("Equipment photos", systemImage: "photo.on.rectangle")
                    }
                    Button(machine.retired ? "Reactivate equipment" : "Retire equipment") {
                        Task {
                            if await model.performPlanning({ try await $0.setMachineAvailability(gymId, machine.id, retired: !machine.retired) }) != nil {
                                dismiss()
                                await refresh()
                            }
                        }
                    }
                    Button("Delete equipment", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle("Equipment details")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            if await model.performPlanning({ try await $0.saveMachine(gymId, machine?.id, draft: draft) }) != nil {
                                dismiss()
                                await refresh()
                            }
                        }
                    }
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.weightRatio <= 0 || options == nil || model.busy)
                }
            }
            .task {
                if let machine {
                    draft = MachineDraft(name: machine.name, equipmentType: machine.equipmentType,
                        weightRatio: machine.weightRatio ?? 1, displayUnit: machine.displayUnit ?? "kg", notes: machine.notes ?? "",
                        seatSetting: machine.seatSetting ?? "", pinSetting: machine.pinSetting ?? "", handleSetting: machine.handleSetting ?? "")
                } else if case .signedIn(let profile) = model.screen {
                    draft.displayUnit = profile.preferredUnit
                }
                options = await model.performPlanning { try await $0.libraryOptions() }
            }
            .alert("Delete this equipment?", isPresented: $confirmDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    if let machine {
                        Task {
                            if await model.performPlanning({ try await $0.deleteMachine(gymId, machine.id); return true }) == true {
                                dismiss()
                                await refresh()
                            }
                        }
                    }
                }
            } message: {
                Text("Retire equipment to keep its link to workout history.")
            }
        }
    }
}

private struct ExerciseLibrary: View {
    @ObservedObject var model: HaearnModel
    let openWorkout: (Int) -> Void
    @State private var records: [ExerciseRecord] = []
    @State private var search = ""
    @State private var owned = false
    @State private var adding = false

    var body: some View {
        List {
            Toggle("My exercises only", isOn: $owned)
            ForEach(records) { record in
                NavigationLink {
                    ExerciseHistoryScreen(model: model, exerciseId: record.id, exerciseName: record.name,
                                          openWorkout: openWorkout, refreshLibrary: load)
                } label: {
                    LabeledContent(record.name, value: humanized(record.exerciseType))
                }
                .accessibilityIdentifier("library-exercise-\(record.id)")
            }
        }
        .navigationTitle("Exercises")
        .searchable(text: $search)
        .onSubmit(of: .search) { Task { await load() } }
        .task(id: owned) { await load() }
        .refreshable { await load() }
        .toolbar { Button("Add exercise", systemImage: "plus") { adding = true } }
        .sheet(isPresented: $adding) { ExerciseLibraryEditor(model: model, record: nil, refresh: load) }
    }

    private func load() async {
        if let result = await model.performPlanning({ try await $0.libraryExercises(search: search, owned: owned) }) { records = result }
    }
}

struct ExerciseLibraryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let record: ExerciseRecord?
    let refresh: () async -> Void
    var afterDelete: (() async -> Void)?
    @State private var options: LibraryOptions?
    @State private var draft = ExerciseDraft()
    @State private var confirmDelete = false

    private var editable: Bool { record?.owned ?? true }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    TextField("Name", text: $draft.name)
                    if let options {
                        Picker("Measurement", selection: $draft.exerciseType) {
                            ForEach(options.exerciseTypes, id: \.self) { Text(humanized($0)).tag($0) }
                        }
                        Picker("Muscle group", selection: $draft.primaryMuscleGroup) {
                            ForEach(options.muscleGroups, id: \.self) { Text(humanized($0)).tag($0) }
                        }
                        Picker("Major lift", selection: $draft.strengthLiftKey) {
                            Text("None").tag("")
                            ForEach(options.liftKeys, id: \.self) { Text(humanized($0)).tag($0) }
                        }
                    }
                    Toggle("Track weight", isOn: $draft.hasWeight)
                    TextField("Description", text: $draft.description, axis: .vertical)
                    TextField("Form cues", text: $draft.formCues, axis: .vertical)
                }
                .disabled(!editable)
                if record?.owned == true {
                    Button("Delete exercise", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle("Exercise details")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(editable ? "Cancel" : "Done") { dismiss() } }
                if editable {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            Task {
                                if await model.performPlanning({ try await $0.saveLibraryExercise(record?.id, draft: draft) }) != nil {
                                    dismiss()
                                    await refresh()
                                }
                            }
                        }
                        .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || options == nil || model.busy)
                    }
                }
            }
            .task {
                if let record {
                    draft = ExerciseDraft(name: record.name, exerciseType: record.exerciseType, hasWeight: record.hasWeight,
                        description: record.description ?? "", primaryMuscleGroup: record.primaryMuscleGroup ?? "chest",
                        formCues: record.formCues ?? "", strengthLiftKey: record.strengthLiftKey ?? "")
                }
                options = await model.performPlanning { try await $0.libraryOptions() }
            }
            .alert("Delete exercise and its workout sets?", isPresented: $confirmDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    if let record {
                        Task {
                            if await model.performPlanning({ try await $0.deleteLibraryExercise(record.id); return true }) == true {
                                dismiss()
                                if let afterDelete { await afterDelete() } else { await refresh() }
                            }
                        }
                    }
                }
            }
        }
    }
}

private func humanized(_ value: String) -> String { value.replacingOccurrences(of: "_", with: " ").capitalized }
