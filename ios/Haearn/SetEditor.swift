import SwiftUI

struct SetTrackingDetails: Codable {
    var rpe: Double?
    var rir: Int?
    var setType = "normal"
    var tempoEccentric: Int?
    var tempoPauseBottom: Int?
    var tempoConcentric: Int?
    var tempoPauseTop: Int?
    var isAmrap = false
    var belt = false
    var kneeSleeves = false
    var wristWraps = false
    var straps = false
    var isFailed = false
    var spotterAssisted = false
    var painFlag = false
    var isBfr = false
    var partialReps: Int?
    var painNote: String?
    var bandTensionKg: Double?
    var chainWeightKg: Double?

    var equipped: Bool { belt || kneeSleeves || wristWraps || straps }

    var summary: String {
        var parts: [String] = []
        if isAmrap { parts.append("AMRAP") }
        if let type = TrainingSetType(rawValue: setType), type != .normal { parts.append(type.label) }
        if let rpe { parts.append("RPE \(rpe.formatted())") }
        if let rir { parts.append("RIR \(rir)") }
        let tempo = [tempoEccentric, tempoPauseBottom, tempoConcentric, tempoPauseTop]
        if tempo.contains(where: { $0 != nil }) {
            parts.append("Tempo " + tempo.map { $0.map(String.init) ?? "–" }.joined(separator: "/"))
        }
        if let partialReps { parts.append("\(partialReps) partial reps") }
        if let bandTensionKg { parts.append("Bands \(bandTensionKg.formatted()) kg") }
        if let chainWeightKg { parts.append("Chains \(chainWeightKg.formatted()) kg") }
        for (enabled, label) in [(belt, "Belt"), (kneeSleeves, "Knee sleeves"), (wristWraps, "Wrist wraps"),
                                 (straps, "Straps"), (isFailed, "Failed"), (spotterAssisted, "Spotter assisted"),
                                 (painFlag, "Pain"), (isBfr, "BFR")] {
            if enabled { parts.append(label) }
        }
        return parts.joined(separator: " · ")
    }
}

private enum TrainingSetType: String, CaseIterable {
    case normal, dropSet = "drop_set", restPause = "rest_pause", cluster, myoRep = "myo_rep", backoff

    var label: String {
        switch self {
        case .normal: "Normal"
        case .dropSet: "Drop set"
        case .restPause: "Rest-pause"
        case .cluster: "Cluster"
        case .myoRep: "Myo-rep"
        case .backoff: "Back-off"
        }
    }
}

enum SetNumber {
    static func decimal(_ text: String) -> Double? {
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(source.replacingOccurrences(of: ",", with: ".")), value.isFinite else { return nil }
        return value
    }
}

extension SetInput {
    func summary(unit: String) -> String {
        var parts: [String] = []
        if let weightValue { parts.append("\(weightValue.formatted()) \(unit)") }
        if let reps { parts.append("\(reps) reps") }
        if let durationSeconds { parts.append("\(durationSeconds) sec") }
        if let distanceMeters { parts.append("\(distanceMeters.formatted()) m") }
        if isWarmup { parts.append("Warmup") }
        if let details, !details.summary.isEmpty { parts.append(details.summary) }
        return parts.joined(separator: " · ")
    }
}

struct SetEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: HaearnModel
    let workoutId: Int
    let exercise: WorkoutDetail.Exercise
    let set: WorkoutDetail.LoggedSet?
    let seed: WorkoutDetail.LoggedSet?
    let previous: [WorkoutDetail.LoggedSet]
    let estimatedMax: Double?
    @State private var weight = ""
    @State private var metric = ""
    @State private var exertion = ""
    @State private var reserve = ""
    @State private var warmup = false
    @State private var tracking = SetTrackingDetails()
    @State private var requestId = UUID()
    @State private var confirmingDeletion = false
    @State private var percentage = 70
    @State private var advanced = false
    @State private var populated = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable { case weight, metric, exertion, reserve }

    private var fieldPair: AnyLayout {
        typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
    }

    private var metricLabel: String {
        switch exercise.exerciseType {
        case "time": "Seconds"
        case "distance": "Meters"
        default: "Reps"
        }
    }

    private var values: SetInput? {
        var input = SetInput()
        input.isWarmup = warmup
        if let set { input.preservesWeight = weight == weightText(set.weight) }
        if !weight.isEmpty {
            guard let value = SetNumber.decimal(weight), value >= 0 else { return nil }
            input.weightValue = value
        }
        switch exercise.exerciseType {
        case "time":
            guard let value = Int(metric), value > 0 else { return nil }
            input.durationSeconds = value
        case "distance":
            guard let value = SetNumber.decimal(metric), value > 0 else { return nil }
            input.distanceMeters = value
        default:
            guard let value = Int(metric), value > 0 else { return nil }
            input.reps = value
        }

        let rpe = SetNumber.decimal(effortNumber(exertion))
        let rir = Int(effortNumber(reserve))
        let tempos = [tracking.tempoEccentric, tracking.tempoPauseBottom, tracking.tempoConcentric, tracking.tempoPauseTop]
        guard exertion.isEmpty || (rpe.map { (1...10).contains($0) } == true),
              reserve.isEmpty || (rir.map { (0...10).contains($0) } == true),
              tempos.compactMap({ $0 }).allSatisfy({ (0...30).contains($0) }),
              tracking.partialReps.map({ $0 > 0 }) ?? true,
              tracking.bandTensionKg.map({ $0.isFinite && $0 > 0 }) ?? true,
              tracking.chainWeightKg.map({ $0.isFinite && $0 > 0 }) ?? true,
              (tracking.painNote?.unicodeScalars.count ?? 0) <= 255 else { return nil }
        var details = tracking
        details.rpe = rpe
        details.rir = rir
        input.details = details
        return input
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(exercise.name) {
                    if let machine = exercise.machine { LabeledContent("Equipment", value: machine) }
                    fieldPair {
                        if exercise.hasWeight {
                            setField("Weight (\(exercise.unit))", field: .weight) {
                                TextField("", text: $weight)
                                    .keyboardType(.decimalPad)
                                    .accessibilityIdentifier("set-weight")
                            }
                        }
                        setField(metricLabel, field: .metric) {
                            TextField("", text: $metric)
                                .keyboardType(exercise.exerciseType == "distance" ? .decimalPad : .numberPad)
                                .accessibilityIdentifier("set-metric")
                        }
                    }
                    fieldPair {
                        setField("RPE (1–10)", field: .exertion) {
                            TextField("", text: Binding(get: { exertion }, set: { text in
                                exertion = text
                                if !text.isEmpty { reserve = "" }
                            }))
                            .keyboardType(.decimalPad)
                            .accessibilityIdentifier("set-rpe")
                        }
                        setField("RIR (0–10)", accessibilityTitle: "RIR · Reps in reserve (0–10)", field: .reserve) {
                            TextField("", text: Binding(get: { reserve }, set: { text in
                                reserve = text
                                if !text.isEmpty { exertion = "" }
                            }))
                            .keyboardType(.numberPad)
                            .accessibilityIdentifier("set-rir")
                        }
                    }
                    Toggle("Warmup", isOn: $warmup)
                        .onChange(of: warmup) { _, value in if value { tracking.isAmrap = false } }
                    Toggle("AMRAP", isOn: $tracking.isAmrap)
                        .onChange(of: tracking.isAmrap) { _, value in if value { warmup = false } }
                    if set == nil, previous.indices.contains(exercise.sets.count) {
                        Button("Copy corresponding previous set", systemImage: "document.on.document") {
                            populate(previous[exercise.sets.count])
                        }
                    }
                }
                loadAssistance
                DisclosureGroup("Advanced tracking", isExpanded: $advanced) {
                    trackingFields
                }
                if set != nil {
                    Button("Delete set", role: .destructive) { confirmingDeletion = true }
                }
            }
            .disabled(model.busy)
            .navigationTitle(set == nil ? "Log set" : "Edit set")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save set") {
                        guard let values else { return }
                        Task {
                            if await model.saveSet(workoutId: workoutId, exerciseId: exercise.id, setId: set?.id,
                                                   requestId: requestId, input: values, loggingContext: exercise.loggingContext) { dismiss() }
                        }
                    }
                    .accessibilityIdentifier("save-set")
                    .disabled(values == nil || model.busy)
                }
            }
            .confirmationDialog("Delete this set?", isPresented: $confirmingDeletion, titleVisibility: .visible) {
                Button("Delete set", role: .destructive) {
                    if let set {
                        Task {
                            if await model.deleteSet(workoutId: workoutId, exerciseId: exercise.id, setId: set.id) { dismiss() }
                        }
                    }
                }
            }
        }
        .onAppear {
            guard !populated else { return }
            populated = true
            if let source = set ?? seed { populate(source) }
        }
    }

    private var trackingFields: some View {
        Group {
            Picker("Set type", selection: $tracking.setType) {
                ForEach(TrainingSetType.allCases, id: \.self) { item in
                    Text(item.label).tag(item.rawValue)
                }
            }
            DisclosureGroup("Tempo") {
                setField("Lowering (sec)") {
                    TextField("", value: $tracking.tempoEccentric, format: .number).keyboardType(.numberPad)
                }
                setField("Bottom pause (sec)") {
                    TextField("", value: $tracking.tempoPauseBottom, format: .number).keyboardType(.numberPad)
                }
                setField("Lifting (sec)") {
                    TextField("", value: $tracking.tempoConcentric, format: .number).keyboardType(.numberPad)
                }
                setField("Top pause (sec)") {
                    TextField("", value: $tracking.tempoPauseTop, format: .number).keyboardType(.numberPad)
                }
            }
            DisclosureGroup("Equipment and resistance") {
                Toggle("Belt", isOn: $tracking.belt)
                Toggle("Knee sleeves", isOn: $tracking.kneeSleeves)
                Toggle("Wrist wraps", isOn: $tracking.wristWraps)
                Toggle("Straps", isOn: $tracking.straps)
                setField("Band tension (kg)") {
                    TextField("", value: $tracking.bandTensionKg, format: .number).keyboardType(.decimalPad)
                }
                setField("Chain weight (kg)") {
                    TextField("", value: $tracking.chainWeightKg, format: .number).keyboardType(.decimalPad)
                }
            }
            DisclosureGroup("Set outcome") {
                Toggle("Failed", isOn: $tracking.isFailed)
                Toggle("Spotter assisted", isOn: $tracking.spotterAssisted)
                Toggle("Blood flow restriction", isOn: $tracking.isBfr)
                Toggle("Pain or discomfort", isOn: $tracking.painFlag)
                setField("Partial reps") {
                    TextField("", value: $tracking.partialReps, format: .number).keyboardType(.numberPad)
                }
                setField("Pain note") {
                    TextField("", text: Binding(get: { tracking.painNote ?? "" }, set: { tracking.painNote = $0 }))
                }
            }
        }
    }

    private func setField(_ title: String, accessibilityTitle: String? = nil, field: Field? = nil,
                          @ViewBuilder input: () -> some View) -> some View {
        let focused = field.map { focusedField == $0 } ?? false
        let shape = RoundedRectangle(cornerRadius: 12)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(focused ? Color.orange : .secondary)
                .accessibilityHidden(true)
            Group {
                if let field { input().focused($focusedField, equals: field) }
                else { input() }
            }
            .textFieldStyle(.plain)
            .font(.system(.body, design: .rounded, weight: .medium))
            .monospacedDigit()
            .accessibilityLabel(accessibilityTitle ?? title)
            .padding(.horizontal, 11)
            .frame(minHeight: 44)
            .background(.primary.opacity(focused ? 0.085 : 0.055), in: shape)
            .overlay { shape.strokeBorder(focused ? .orange.opacity(0.78) : .primary.opacity(0.09)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: focused)
    }

    @ViewBuilder
    private var loadAssistance: some View {
        if exercise.hasWeight {
            if exercise.plateLoaded == true, let target = SetNumber.decimal(weight), target > 0 {
                Section("Plates per side") {
                    Text(plateSummary(target: target, unit: exercise.unit)).font(.subheadline)
                }
            }
            if let estimatedMax, estimatedMax > 0 {
                DisclosureGroup("Percentage of estimated 1RM") {
                    Stepper("\(percentage)%", value: $percentage, in: 5...100, step: 5)
                    let load = (estimatedMax * Double(percentage)).rounded() / 100
                    Button("Use \(load.formatted()) \(exercise.unit)") { weight = String(load) }
                }
            }
        }
    }

    private func populate(_ source: WorkoutDetail.LoggedSet) {
        weight = weightText(source.weight)
        switch exercise.exerciseType {
        case "time": metric = source.seconds.map(String.init) ?? ""
        case "distance": metric = source.meters.map { $0.formatted(.number.grouping(.never)) } ?? ""
        default: metric = source.reps.map(String.init) ?? ""
        }
        warmup = source.isWarmup
        tracking = source.details ?? SetTrackingDetails()
        exertion = tracking.rpe.map { $0.formatted(.number.locale(locale).grouping(.never)) } ?? ""
        // New sets can inherit one measure from an older set that recorded both.
        reserve = set == nil && tracking.rpe != nil ? "" : tracking.rir.map { $0.formatted(.number.locale(locale)) } ?? ""
    }

    private func effortNumber(_ text: String) -> String {
        let digits = text.map { $0.wholeNumberValue.map(String.init) ?? String($0) }.joined()
        return digits.replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
    }

    private func weightText(_ value: Double?) -> String {
        value.map { $0.formatted(.number.grouping(.never)) } ?? ""
    }

    private func plateSummary(target: Double, unit: String) -> String {
        let pounds = unit == "lbs"
        let bar: Double = pounds ? 45 : 20
        if target < bar { return "Target is below the \(bar.formatted()) \(unit) bar." }
        if target == bar { return "Bar only · \(bar.formatted()) \(unit)" }

        let plates: [Double] = pounds ? [45, 35, 25, 10, 5, 2.5] : [25, 20, 15, 10, 5, 2.5, 1.25]
        let targetPerSide = (target - bar) / 2
        var remaining = targetPerSide
        var pieces: [String] = []
        var count = 0.0
        for plate in plates {
            let quantity = floor(remaining / plate)
            if quantity > 0 {
                count += quantity
                pieces.append("\(quantity.formatted()) × \(plate.formatted())")
                remaining = max(0, remaining - quantity * plate)
            }
        }
        var lines = pieces.isEmpty ? ["Bar only"] : [pieces.joined(separator: " + ") + " \(unit)"]
        if remaining > 0.01 { lines.append("Exact load unavailable · \(remaining.formatted(.number.precision(.fractionLength(0...2)))) \(unit) short per side") }
        if count > 6 { lines.append("More than six plates per side") }
        return lines.joined(separator: "\n")
    }
}
