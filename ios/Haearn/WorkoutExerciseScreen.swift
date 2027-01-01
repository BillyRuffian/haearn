import SwiftUI

struct SetPrescription: Codable {
    let sets: Int
    let reps: Int?
    let weight: Double?

    func summary(unit: String) -> String {
        var parts = ["\(sets) sets"]
        if let reps { parts.append("\(reps) reps") }
        if let weight { parts.append("\(weight.formatted()) \(unit)") }
        return parts.joined(separator: " · ")
    }
}

struct ExerciseSessionContext: Decodable {
    let previousSets: [WorkoutDetail.LoggedSet]
    let previousDate: Date?
    let earlierInWorkout: Bool
    let currentVolume: Double
    let previousMaxVolume: Double
    let volumeUnit: String
    let estimatedMax: Double?
    let recordIds: [Int]
}

struct WorkoutVariationOptions: Codable {
    struct Option: Codable, Identifiable {
        let id: String
        let name: String
    }

    let gripWidths: [Option]
    let stances: [Option]
    let barTypes: [Option]
    let minAngle: Int
    let maxAngle: Int
}

struct WorkoutVariations: Codable {
    var gripWidth: String?
    var stance: String?
    var inclineAngle: Int?
    var barType: String?

    enum CodingKeys: String, CodingKey { case gripWidth, stance, inclineAngle, barType }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(gripWidth, forKey: .gripWidth)
        try values.encode(stance, forKey: .stance)
        try values.encode(inclineAngle, forKey: .inclineAngle)
        try values.encode(barType, forKey: .barType)
    }
}

struct WorkoutExerciseScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: HaearnModel
    let workoutId: Int
    let exerciseId: Int
    let openWorkout: (Int) -> Void

    @State private var context: ExerciseSessionContext?
    @State private var selection: SetSelection?
    @State private var editingNotes = false
    @State private var editingVariations = false
    @State private var changingEquipment = false
    @State private var addingPhoto = false
    @State private var switchedExerciseId: Int?
    @State private var showingWarmups = false
    @State private var removal: SetRemoval?
    @State private var duplicateIds: [Int: UUID] = [:]
    @State private var recentSetID: Int?

    private var currentExerciseId: Int { switchedExerciseId ?? exerciseId }

    private enum SetRemoval {
        case logged(Int)
        case pending(UUID)

        var title: String {
            switch self {
            case .logged: "Delete this set?"
            case .pending: "Discard this pending set?"
            }
        }
    }

    private struct SetSelection: Identifiable {
        let exercise: WorkoutDetail.Exercise
        let set: WorkoutDetail.LoggedSet?
        var id: Int { self.set?.id ?? 0 }
    }

    var body: some View {
        Group {
            if let workout = model.workout, workout.id == workoutId,
               let exercise = workout.blocks.lazy.flatMap(\.exercises).first(where: { $0.id == currentExerciseId }) {
                let logging = workout.finishedAt == nil && model.pendingFinishId != workoutId
                List {
                    if let target = exercise.prescription {
                        prescription(target, exercise: exercise)
                    }
                    if let cues = exercise.formCues, !cues.isEmpty {
                        Section {
                            DisclosureGroup("Form cues") {
                                ForEach(cues.indices, id: \.self) { index in
                                    Text(verbatim: cues[index]).font(.subheadline)
                                }
                            }
                        }
                    }
                    sets(exercise, logging: logging)
                    setup(exercise, canEditVariations: logging && workout.variationOptions != nil,
                          canChangeEquipment: logging && workout.supportsEquipmentChange == true && !model.usingOfflineData)
                    history(exercise)
                    if let context = exercise.loggingContext, !model.usingOfflineData {
                        NavigationLink {
                            ExerciseHistoryScreen(model: model, exerciseId: context.exerciseId, exerciseName: exercise.name,
                                                  initialEquipment: context.machineId.map(String.init) ?? "none",
                                                  openWorkout: openWorkout)
                        } label: {
                            Label("Full exercise history", systemImage: "chart.xyaxis.line")
                        }
                    }
                }
                .onChange(of: exercise.sets.map(\.id)) { previous, current in
                    if let added = current.last(where: { !previous.contains($0) }) {
                        recentSetID = added
                    }
                }
                .task(id: recentSetID) {
                    guard recentSetID != nil else { return }
                    try? await Task.sleep(for: .milliseconds(900))
                    if !Task.isCancelled { recentSetID = nil }
                }
                .sensoryFeedback(.success, trigger: recentSetID) { _, current in current != nil }
                .navigationTitle(exercise.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if logging {
                            Button {
                                selection = SetSelection(exercise: exercise, set: nil)
                            } label: {
                                Label("Log set", systemImage: "plus")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(WorkoutSpringButtonStyle())
                            .disabled(model.busy)
                            .accessibilityIdentifier("log-set")
                        }
                        Button("Done") { dismiss() }.accessibilityIdentifier("finish-exercise")
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if logging {
                        RestTimerDock(model: model)
                    }
                }
                .refreshable {
                    await model.loadWorkout(workoutId)
                    await refreshContext()
                }
                .sheet(item: $selection, onDismiss: { Task { await refreshContext() } }) { selected in
                    let previous = context?.previousSets ?? []
                    let seed = selected.exercise.sets.last ?? (context?.earlierInWorkout == true ? previous.last : previous.first)
                    SetEditor(model: model, workoutId: workoutId, exercise: selected.exercise, set: selected.set,
                              seed: seed, previous: previous, estimatedMax: context?.estimatedMax)
                }
                .sheet(isPresented: $editingNotes) {
                    ExerciseNotesEditor(model: model, workoutId: workoutId, exercise: exercise)
                }
                .sheet(isPresented: $editingVariations) {
                    if let options = workout.variationOptions, let variations = exercise.variations {
                        ExerciseVariationsEditor(model: model, workoutId: workoutId, exerciseId: exercise.id,
                                                 options: options, variations: variations)
                    }
                }
                .sheet(isPresented: $changingEquipment) {
                    if let context = exercise.loggingContext {
                        ExercisePicker(model: model, workoutId: workoutId,
                                       purpose: .changeEquipment(exercise, CatalogItem(id: context.exerciseId, name: exercise.name))) { entryId in
                            selectEquipmentEntry(entryId)
                        }
                    }
                }
                .sheet(isPresented: $addingPhoto) {
                    if let machineId = exercise.loggingContext?.machineId {
                        NavigationStack {
                            EquipmentPhotoUpload(model: model, machineId: machineId) { _ in }
                        }
                    }
                }
                .sheet(isPresented: $showingWarmups, onDismiss: { Task { await refreshContext() } }) {
                    WarmupEditor(model: model, workoutId: workoutId, exercise: exercise)
                }
            } else {
                ContentUnavailableView("Exercise unavailable", systemImage: "dumbbell")
            }
        }
        .task(id: currentExerciseId) { await refreshContext() }
        .alert(removal?.title ?? "", isPresented: Binding(
            get: { removal != nil },
            set: { if !$0 { removal = nil } }
        ), presenting: removal) { action in
            Button("Cancel", role: .cancel) {}
            switch action {
            case .logged(let id):
                Button("Delete set", role: .destructive) {
                    Task {
                        if await model.deleteSet(workoutId: workoutId, exerciseId: currentExerciseId, setId: id) {
                            await refreshContext()
                        }
                    }
                }
            case .pending(let id):
                Button("Discard", role: .destructive) {
                    Task { await model.requestDiscard(id) }
                }
            }
        }
    }

    private func setup(_ exercise: WorkoutDetail.Exercise, canEditVariations: Bool, canChangeEquipment: Bool) -> some View {
        Section("Equipment and setup") {
            LabeledContent("Equipment", value: exercise.machine ?? "None")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Equipment")
                .accessibilityValue(exercise.machine ?? "None")
                .accessibilityIdentifier("workout-exercise-equipment")
            if canChangeEquipment && exercise.loggingContext != nil {
                Button("Change equipment", systemImage: "arrow.triangle.swap") { changingEquipment = true }
                    .disabled(model.busy)
                    .accessibilityIdentifier("change-workout-equipment")
            }
            if let machineId = exercise.loggingContext?.machineId, let name = exercise.machine, !model.usingOfflineData {
                Button("Add equipment photo", systemImage: "camera.badge.plus") { addingPhoto = true }
                    .disabled(model.busy)
                    .accessibilityIdentifier("add-workout-equipment-photo")
                NavigationLink {
                    EquipmentPhotosScreen(model: model, machineId: machineId, machineName: name, canEdit: true)
                } label: {
                    Label("Equipment photos", systemImage: "photo.on.rectangle")
                }
            }
            if let equipment = exercise.equipmentSetup { Text(equipment).foregroundStyle(.secondary) }
            if let summary = exercise.variationSummary {
                LabeledContent("Variations", value: summary)
                    .accessibilityIdentifier("exercise-variation-summary")
            }
            if canEditVariations && exercise.variations != nil {
                Button("Edit variations", systemImage: "slider.horizontal.3") { editingVariations = true }
                    .disabled(model.busy)
            }
            if let ratio = exercise.loggingContext?.weightRatio, ratio != 1 {
                LabeledContent("Load ratio", value: ratio.formatted())
            }
            if exercise.hasWeight {
                LabeledContent("Display unit", value: exercise.unit)
            }
            if let note = exercise.persistentNotes, !note.isEmpty { LabeledContent("Setup notes", value: note) }
            if let note = exercise.sessionNotes, !note.isEmpty { LabeledContent("Session notes", value: note) }
            Button("Edit notes", systemImage: "note.text") { editingNotes = true }.disabled(model.busy)
        }
    }

    private func prescription(_ target: SetPrescription, exercise: WorkoutDetail.Exercise) -> some View {
        let logged = exercise.prescriptionWorkingSetCount ?? exercise.workingSetCount
        let progress = "\(logged) of \(target.sets)"
        return Section("Prescribed") {
            Text(target.summary(unit: exercise.unit))
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("prescription-target")
            LabeledContent("Working sets logged", value: progress)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Working sets logged")
                .accessibilityValue(progress)
                .accessibilityIdentifier("prescription-working-sets")
            if target.sets > 0 {
                ProgressView(value: Double(min(logged, target.sets)), total: Double(target.sets))
                    .tint(.orange)
                    .accessibilityHidden(true)
            }
        }
    }

    private func sets(_ exercise: WorkoutDetail.Exercise, logging: Bool) -> some View {
        Section {
            let pending = model.pendingSets.filter { $0.workoutId == workoutId && $0.exerciseId == exercise.id }
            if exercise.sets.isEmpty && pending.isEmpty {
                Text("No sets logged").foregroundStyle(.secondary)
            }
            ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                Button {
                    selection = SetSelection(exercise: exercise, set: set)
                } label: {
                    SetRow(set: set, number: index + 1, unit: exercise.unit,
                           isRecord: context?.recordIds.contains(set.id) == true, isRecent: recentSetID == set.id,
                           accent: .orange)
                }
                .buttonStyle(.plain)
                .disabled(model.busy)
                .accessibilityIdentifier("logged-set-\(set.id)")
                .listRowBackground(setBackground(.orange))
                .swipeActions(edge: .leading) {
                    Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(set, exercise: exercise) }
                        .tint(.orange)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button("Delete", systemImage: "trash") { removal = .logged(set.id) }
                        .tint(.red)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.8), value: exercise.sets.map(\.id))
            ForEach(pending) { set in
                VStack(alignment: .leading, spacing: 4) {
                    Label(set.syncIssue == nil ? "Pending set" : "Set needs review",
                          systemImage: set.syncIssue == nil ? "clock.arrow.circlepath" : "exclamationmark.circle")
                    let label = set.summary
                    if !label.isEmpty { Text(label).font(.caption).foregroundStyle(.secondary) }
                }
                .listRowBackground(setBackground(.orange))
                .swipeActions {
                    Button("Discard", role: .destructive) {
                        removal = .pending(set.id)
                    }
                }
            }
            if logging && exercise.hasWeight && exercise.exerciseType == "reps" && !model.usingOfflineData {
                Button("Generate warm-up sets", systemImage: "flame") { showingWarmups = true }
                    .disabled(model.busy)
            }
        } header: {
            Label("This session", systemImage: "list.number").foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private func history(_ exercise: WorkoutDetail.Exercise) -> some View {
        if let context {
            if exercise.hasWeight && exercise.exerciseType == "reps" {
                Section("Load volume") {
                    LabeledContent("This session", value: "\(context.currentVolume.formatted()) \(context.volumeUnit)·reps")
                    LabeledContent("Previous best", value: "\(context.previousMaxVolume.formatted()) \(context.volumeUnit)·reps")
                    if context.previousMaxVolume > 0 {
                        ProgressView(value: min(context.currentVolume / context.previousMaxVolume, 1))
                            .tint(.orange)
                            .accessibilityLabel("Current load volume compared with previous best")
                    }
                    if let max = context.estimatedMax {
                        LabeledContent("Estimated 1RM", value: "\(max.formatted()) \(exercise.unit)")
                    }
                }
            }
            if !context.previousSets.isEmpty {
                Section {
                    if !context.earlierInWorkout, let date = context.previousDate {
                        Text(date.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary)
                    }
                    ForEach(Array(context.previousSets.enumerated()), id: \.element.id) { index, set in
                        SetRow(set: set, number: index + 1, unit: exercise.unit, isRecord: false, accent: .cyan)
                            .listRowBackground(setBackground(.cyan))
                    }
                } header: {
                    Label(context.earlierInWorkout ? "Earlier in this workout" : "Previous session",
                          systemImage: "clock.arrow.circlepath")
                        .foregroundStyle(.cyan)
                }
            }
        }
    }

    private func setBackground(_ color: Color) -> some View {
        Color(uiColor: .secondarySystemGroupedBackground)
            .overlay(color.opacity(0.09))
    }

    private func duplicate(_ set: WorkoutDetail.LoggedSet, exercise: WorkoutDetail.Exercise) {
        let id = duplicateIds[set.id] ?? UUID()
        duplicateIds[set.id] = id
        Task {
            if await model.duplicateSet(workoutId: workoutId, exerciseId: exercise.id, setId: set.id, requestId: id) {
                duplicateIds.removeValue(forKey: set.id)
                await refreshContext()
            }
        }
    }

    private func refreshContext() async {
        guard !model.usingOfflineData else { return }
        let entryId = currentExerciseId
        if let detail = await model.performPlanning({ try await $0.exerciseContext(workoutId: workoutId, entryId: entryId) }),
           !Task.isCancelled, currentExerciseId == entryId {
            context = detail
        }
    }

    private func selectEquipmentEntry(_ entryId: Int) {
        context = nil
        recentSetID = nil
        if entryId == currentExerciseId {
            Task { await refreshContext() }
        } else {
            switchedExerciseId = entryId
        }
    }
}

struct SetRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let set: WorkoutDetail.LoggedSet
    let number: Int
    let unit: String
    let isRecord: Bool
    var isRecent = false
    var accent: Color = .orange

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Text("\(number)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(set.isWarmup ? Color.secondary : accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(accent.opacity(set.isWarmup ? 0.08 : 0.17), in: Capsule())
                    .accessibilityLabel("Set \(number)")
                Text(set.description.isEmpty ? "Set" : set.description)
                    .font(.subheadline.weight(.semibold))
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: set.description)
                Spacer()
                if let weight = set.weight {
                    Text("\(weight.formatted()) \(unit)")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .contentTransition(reduceMotion ? .identity : .numericText())
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: weight)
                }
                if isRecord {
                    Image(systemName: "trophy.fill").foregroundStyle(.orange)
                        .accessibilityLabel(set.details?.equipped == true ? "Equipped weight record" : "Raw weight record")
                }
            }
            if let detail = set.details {
                let summary = detail.summary
                if !summary.isEmpty { Text(summary).font(.caption).foregroundStyle(.secondary) }
                if let note = detail.painNote, !note.isEmpty {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 10).fill(accent.opacity(isRecent ? 0.17 : 0))
                .padding(.horizontal, -5)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: isRecent)
        .contentShape(Rectangle())
    }
}

private struct WarmupEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let workoutId: Int
    let exercise: WorkoutDetail.Exercise
    @State private var text = ""
    @State private var requestId = UUID()

    var body: some View {
        NavigationStack {
            Form {
                TextField("Target working weight (\(exercise.unit))", text: $text)
                    .keyboardType(.decimalPad)
            }
            .navigationTitle("Generate warm-ups")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Generate") {
                        guard let weight = SetNumber.decimal(text), weight > 0 else { return }
                        Task {
                            if await model.generateWarmups(workoutId: workoutId, exercise: exercise,
                                                          weight: weight, requestId: requestId) { dismiss() }
                        }
                    }
                    .disabled((SetNumber.decimal(text) ?? 0) <= 0 || model.busy)
                }
            }
        }
    }
}

private struct ExerciseVariationsEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let workoutId: Int
    let exerciseId: Int
    let options: WorkoutVariationOptions
    @State private var variations: WorkoutVariations
    @State private var angle: String

    init(model: HaearnModel, workoutId: Int, exerciseId: Int, options: WorkoutVariationOptions,
         variations: WorkoutVariations) {
        self.model = model
        self.workoutId = workoutId
        self.exerciseId = exerciseId
        self.options = options
        _variations = State(initialValue: variations)
        _angle = State(initialValue: variations.inclineAngle.map(String.init) ?? "")
    }

    private var values: WorkoutVariations? {
        var result = variations
        let input = angle.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.isEmpty {
            result.inclineAngle = nil
        } else if let degrees = Int(input), degrees >= options.minAngle, degrees <= options.maxAngle {
            result.inclineAngle = degrees
        } else {
            return nil
        }
        return result
    }

    var body: some View {
        NavigationStack {
            Form {
                picker("Grip", selection: $variations.gripWidth, options: options.gripWidths)
                    .accessibilityIdentifier("variation-grip")
                picker("Stance", selection: $variations.stance, options: options.stances)
                    .accessibilityIdentifier("variation-stance")
                LabeledContent("Angle (°)") {
                    TextField("Optional", text: $angle)
                        .keyboardType(.numbersAndPunctuation)
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel("Angle in degrees")
                        .accessibilityIdentifier("variation-angle")
                }
                if values == nil {
                    Text("Enter a whole angle from \(options.minAngle)° to \(options.maxAngle)°.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                picker("Bar type", selection: $variations.barType, options: options.barTypes)
                    .accessibilityIdentifier("variation-bar")
            }
            .navigationTitle("Exercise variations")
            .disabled(model.busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let values else { return }
                        Task {
                            let saved = await model.editWorkoutExercise(workoutId) {
                                try await $0.saveVariations(workoutId: workoutId, exerciseId: exerciseId, variations: values)
                            }
                            if saved { dismiss() }
                        }
                    }
                    .disabled(values == nil || model.busy)
                }
            }
        }
    }

    private func picker(_ title: String, selection: Binding<String?>,
                        options: [WorkoutVariationOptions.Option]) -> some View {
        Picker(title, selection: selection) {
            Text("Unspecified").tag(String?.none)
            ForEach(options) { option in Text(option.name).tag(Optional(option.id)) }
        }
    }
}
