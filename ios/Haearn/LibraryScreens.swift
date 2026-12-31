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
    var previewPhotoId: Int? = nil

    var setupSummary: String? {
        let settings = [("Seat", seatSetting), ("Pin", pinSetting), ("Handle", handleSetting)]
        let parts = settings.compactMap { label, setting -> String? in
            guard let value = setting?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return "\(label) \(value)"
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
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
    @State private var removalMessage: String?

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
                        HStack(spacing: 12) {
                            if let photoId = machine.previewPhotoId {
                                EquipmentThumbnail(model: model, machineId: machine.id, photoId: photoId)
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                LabeledContent(machine.name, value: machine.retired ? "Retired" : humanized(machine.equipmentType))
                                if let summary = machine.setupSummary {
                                    Label(summary, systemImage: "slider.horizontal.3")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }
                Button("Add equipment", systemImage: "plus") { machineEditor = MachineSelection(machine: nil) }
            }
            Section {
                Button("Delete gym", role: .destructive) {
                    removalMessage = nil
                    confirmDelete = true
                }
                if let removalMessage {
                    Text(removalMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("gym-removal-message")
                }
            }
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
        .sheet(item: $machineEditor) { item in
            MachineEditor(model: model, gymId: gym.id, machine: item.machine, onChange: { _ in await load() })
        }
        .alert("Delete this gym?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                Task {
                    switch await model.removeLibraryRecord({ try await $0.deleteGym(gym.id) }) {
                    case .success?:
                        dismiss()
                        await refresh()
                    case .failure(let error)?:
                        removalMessage = error.localizedDescription
                    case nil:
                        break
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

struct MachineEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let gymId: Int
    let machine: MachineRecord?
    var gymName: String? = nil
    let onChange: (MachineRecord?) async -> Void
    @State private var draft = MachineDraft()
    @State private var options: LibraryOptions?
    @State private var confirmDelete = false
    @State private var removalMessage: String?

    private func setupField(_ title: String, value: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(title, text: value, prompt: Text("Optional"), axis: .vertical)
                .multilineTextAlignment(.trailing)
                .accessibilityIdentifier("machine-\(title.lowercased())")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let gymName { LabeledContent("Gym", value: gymName) }
                LabeledContent("Name") {
                    TextField("Name", text: $draft.name)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("machine-name")
                }
                if let options {
                    Picker("Equipment type", selection: $draft.equipmentType) {
                        ForEach(options.equipmentTypes, id: \.self) { Text(humanized($0)).tag($0) }
                    }
                }
                if options == nil {
                    Button("Load equipment types") { Task { await loadOptions() } }.disabled(model.busy)
                }
                Picker("Display unit", selection: $draft.displayUnit) {
                    Text("Kilograms").tag("kg")
                    Text("Pounds").tag("lbs")
                }
                LabeledContent("Load ratio") {
                    TextField("Load ratio", value: $draft.weightRatio, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                Section("Setup") {
                    setupField("Seat", value: $draft.seatSetting)
                    setupField("Pin", value: $draft.pinSetting)
                    setupField("Handle", value: $draft.handleSetting)
                }
                Section("Notes") {
                    TextField("Equipment notes", text: $draft.notes, axis: .vertical)
                }
                if let machine {
                    NavigationLink {
                        EquipmentPhotosScreen(model: model, machineId: machine.id, machineName: machine.name, canEdit: true) {
                            await onChange(machine)
                        }
                    } label: {
                        Label("Equipment photos", systemImage: "photo.on.rectangle")
                    }
                    Button(machine.retired ? "Reactivate equipment" : "Retire equipment") {
                        Task {
                            if let updated = await model.performPlanning({
                                try await $0.setMachineAvailability(gymId, machine.id, retired: !machine.retired)
                            }) {
                                dismiss()
                                await onChange(updated)
                            }
                        }
                    }
                    Button("Delete equipment", role: .destructive) {
                        removalMessage = nil
                        confirmDelete = true
                    }
                    .disabled(model.busy)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let removalMessage {
                    Text(removalMessage)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(.regularMaterial)
                        .accessibilityIdentifier("equipment-removal-message")
                }
            }
            .navigationTitle(machine == nil ? "New equipment" : "Equipment details")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            if let record = await model.performPlanning({ try await $0.saveMachine(gymId, machine?.id, draft: draft) }) {
                                dismiss()
                                await onChange(record)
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
                await loadOptions()
            }
            .alert("Delete this equipment?", isPresented: $confirmDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    if let machine {
                        Task {
                            switch await model.removeLibraryRecord({ try await $0.deleteMachine(gymId, machine.id) }) {
                            case .success?:
                                dismiss()
                                await onChange(nil)
                            case .failure(let error)?:
                                removalMessage = error.localizedDescription
                            case nil:
                                break
                            }
                        }
                    }
                }
            } message: {
                Text("Retire equipment to keep its link to workout history.")
            }
        }
    }

    private func loadOptions() async {
        options = await model.loadScreen { try await $0.libraryOptions() }
    }
}

struct ExerciseSearchPage: Decodable {
    let exercises: [ExerciseRecord]
    let nextAfterId: Int?
}

struct ExerciseSearchFilters: Equatable {
    var measurement: Measurement = .all
    var load: Load = .all
    var source: Source = .all

    var activeCount: Int {
        [measurement != .all, load != .all, source != .all].filter { $0 }.count
    }

    enum Measurement: String, CaseIterable {
        case all, reps, time, distance

        var label: String {
            self == .all ? "Any measurement" : rawValue.capitalized
        }
    }

    enum Load: String, CaseIterable {
        case all, weighted, bodyweight

        var label: String {
            self == .all ? "Any load" : rawValue.capitalized
        }
    }

    enum Source: String, CaseIterable {
        case all, global, mine

        var label: String {
            switch self {
            case .all: "All exercises"
            case .global: "Global exercises"
            case .mine: "My exercises"
            }
        }
    }
}

private struct ExerciseLibrary: View {
    @ObservedObject var model: HaearnModel
    let openWorkout: (Int) -> Void
    @State private var records: [ExerciseRecord]?
    @State private var nextAfterId: Int?
    @State private var search = ""
    @State private var filters = ExerciseSearchFilters()
    @State private var resolved: SearchRequest?
    @State private var generation = UUID()
    @State private var loadingMore = false
    @State private var pageFailed = false
    @State private var filtering = false
    @State private var adding = false

    private struct SearchRequest: Equatable {
        let query: String
        let filters: ExerciseSearchFilters
    }

    private var request: SearchRequest {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = String(String.UnicodeScalarView(trimmed.unicodeScalars.prefix(80)))
        return SearchRequest(query: query, filters: filters)
    }

    var body: some View {
        let requested = request
        List {
            Button(filters.activeCount > 0 ? "Filters (\(filters.activeCount))" : "Filters",
                   systemImage: "line.3.horizontal.decrease.circle") { filtering = true }
                .accessibilityIdentifier("exercise-library-filters")

            if resolved != requested {
                ProgressView("Finding exercises")
            } else if let records {
                if records.isEmpty { Text("No matching exercises").foregroundStyle(.secondary) }
                ForEach(records) { record in
                    NavigationLink {
                        ExerciseHistoryScreen(model: model, exerciseId: record.id, exerciseName: record.name,
                                              openWorkout: openWorkout, refreshLibrary: reload)
                    } label: {
                        LabeledContent(record.name, value: humanized(record.exerciseType))
                    }
                    .accessibilityIdentifier("library-exercise-\(record.id)")
                }
                if let cursor = nextAfterId {
                    Button(pageFailed ? "Retry loading more exercises" : "Load more exercises") {
                        Task { await loadMore(after: cursor, request: requested) }
                    }
                    .disabled(loadingMore)
                }
            } else {
                Button("Retry exercise search", systemImage: "arrow.clockwise") { Task { await reload() } }
            }
        }
        .navigationTitle("Exercises")
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
        .task(id: requested) { await load(requested, debounce: true) }
        .refreshable { await reload() }
        .toolbar { Button("Add exercise", systemImage: "plus") { adding = true } }
        .sheet(isPresented: $adding) {
            ExerciseLibraryEditor(model: model, record: nil, onChange: { _ in await reload() })
        }
        .sheet(isPresented: $filtering) {
            ExerciseSearchFilterSheet(draft: filters) { filters = $0 }
        }
    }

    private func reload() async { await load(request) }

    private func load(_ requested: SearchRequest, debounce: Bool = false) async {
        let currentGeneration = UUID()
        generation = currentGeneration
        resolved = nil
        loadingMore = false
        pageFailed = false
        if debounce && !requested.query.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
        guard !Task.isCancelled, requested == request, generation == currentGeneration else { return }

        let page = await model.loadScreen(quietly: true) {
            try await $0.searchLibraryExercises(query: requested.query, filters: requested.filters)
        }
        guard !Task.isCancelled, requested == request, generation == currentGeneration else { return }
        records = page?.exercises
        nextAfterId = page?.nextAfterId
        resolved = requested
    }

    private func loadMore(after cursor: Int, request requested: SearchRequest) async {
        guard !loadingMore, requested == request, resolved == requested, nextAfterId == cursor else { return }
        let currentGeneration = generation
        loadingMore = true
        defer { if generation == currentGeneration { loadingMore = false } }

        let page = await model.loadScreen(quietly: true) {
            try await $0.searchLibraryExercises(query: requested.query, filters: requested.filters, after: cursor)
        }
        guard !Task.isCancelled, requested == request, generation == currentGeneration else { return }
        pageFailed = page == nil
        guard let page else { return }

        var existing = Set((records ?? []).map(\.id))
        records?.append(contentsOf: page.exercises.filter { existing.insert($0.id).inserted })
        nextAfterId = page.nextAfterId
    }
}

private struct ExerciseSearchFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: ExerciseSearchFilters
    let apply: (ExerciseSearchFilters) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Picker("Measurement", selection: $draft.measurement) {
                    ForEach(ExerciseSearchFilters.Measurement.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .accessibilityIdentifier("exercise-measurement-filter")
                Picker("Load", selection: $draft.load) {
                    ForEach(ExerciseSearchFilters.Load.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .accessibilityIdentifier("exercise-load-filter")
                Picker("Source", selection: $draft.source) {
                    ForEach(ExerciseSearchFilters.Source.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .accessibilityIdentifier("exercise-source-filter")
                if draft.activeCount > 0 {
                    Button("Clear filters") { draft = ExerciseSearchFilters() }
                }
            }
            .navigationTitle("Exercise filters")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        apply(draft)
                        dismiss()
                    }
                }
            }
        }
    }
}

struct ExerciseLibraryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let record: ExerciseRecord?
    let onChange: (ExerciseRecord?) async -> Void
    var afterDelete: (() async -> Void)?
    @State private var options: LibraryOptions?
    @State private var draft = ExerciseDraft()
    @State private var confirmDelete = false
    @State private var removalMessage: String?

    private var editable: Bool { record?.owned ?? true }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    TextField("Name", text: $draft.name)
                        .accessibilityIdentifier("library-exercise-name")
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
                    if options == nil && editable {
                        Button("Load exercise options") { Task { await loadOptions() } }.disabled(model.busy)
                    }
                    Toggle("Track weight", isOn: $draft.hasWeight)
                    TextField("Description", text: $draft.description, axis: .vertical)
                    TextField("Form cues", text: $draft.formCues, axis: .vertical)
                }
                .disabled(!editable)
                if record?.owned == true {
                    Section {
                        Button("Delete exercise", role: .destructive) {
                            removalMessage = nil
                            confirmDelete = true
                        }
                        .disabled(model.busy)
                        if let removalMessage {
                            Text(removalMessage)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("exercise-removal-message")
                        }
                    }
                }
            }
            .navigationTitle(record == nil ? "New exercise" : "Exercise details")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(editable ? "Cancel" : "Done") { dismiss() } }
                if editable {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            Task {
                                if let saved = await model.performPlanning({ try await $0.saveLibraryExercise(record?.id, draft: draft) }) {
                                    dismiss()
                                    await onChange(saved)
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
                await loadOptions()
            }
            .alert("Delete exercise and its workout sets?", isPresented: $confirmDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    if let record { Task { await delete(record) } }
                }
            }
        }
    }

    private func delete(_ record: ExerciseRecord) async {
        switch await model.removeLibraryRecord({ try await $0.deleteLibraryExercise(record.id) }) {
        case .success?:
            dismiss()
            if let afterDelete { await afterDelete() } else { await onChange(nil) }
        case .failure(let error)?:
            removalMessage = error.localizedDescription
        case nil:
            break
        }
    }

    private func loadOptions() async {
        options = await model.loadScreen { try await $0.libraryOptions() }
    }
}

private func humanized(_ value: String) -> String { value.replacingOccurrences(of: "_", with: " ").capitalized }
