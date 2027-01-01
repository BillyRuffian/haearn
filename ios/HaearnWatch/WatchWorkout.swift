import Foundation

// Decode only fields displayed on the watch. Never cache coaching, notes or photos.
struct WorkoutDetail: Codable, Identifiable {
    let id: Int
    let gym: String
    let startedAt: Date
    let finishedAt: Date?
    let blocks: [Block]

    var exercises: [Entry] { blocks.flatMap(\.exercises) }

    struct Block: Codable {
        let restSeconds: Int?
        let exercises: [Entry]
    }

    struct Entry: Codable, Identifiable {
        let id: Int
        let name: String
        let machine: String?
        let exerciseType: String
        let hasWeight: Bool
        let loggingContext: WorkoutLoggingContext
        let sets: [RecordedSet]
    }

    struct RecordedSet: Codable, Identifiable {
        let id: Int
        let weight: Double?
        let reps: Int?
        let seconds: Int?
        let meters: Double?
        let isWarmup: Bool
        let revision: String?

        var input: SetInput {
            SetInput(weightValue: weight, reps: reps, durationSeconds: seconds, distanceMeters: meters, isWarmup: isWarmup)
        }
    }
}

struct SetTrackingDetails: Codable {
    var rir: Int?
}

extension SetInput {
    func summary(unit: String) -> String {
        var parts: [String] = []
        if isWarmup { parts.append("Warm-up") }
        if let weightValue { parts.append("\(weightValue.formatted()) \(unit)") }
        if let reps { parts.append("\(reps) reps") }
        if let durationSeconds { parts.append("\(durationSeconds)s") }
        if let distanceMeters { parts.append("\(distanceMeters.formatted()) m") }
        return parts.joined(separator: " · ")
    }
}

struct WatchRecording: Codable {
    struct Pending: Codable, Identifiable {
        let id: UUID
        let workoutID: Int
        let entryID: Int
        let context: WorkoutLoggingContext
        let input: SetInput
        var exerciseName: String?
        var issue: Issue?

        enum Issue: String, Codable {
            case changed, finished, unavailable, invalid

            init(_ error: APIError) {
                switch error {
                case .rejected(_, "logging_context_changed"): self = .changed
                case .rejected(_, "workout_finished"): self = .finished
                case .rejected(404, _): self = .unavailable
                default: self = .invalid
                }
            }

            var description: String {
                switch self {
                case .changed: "Equipment or units changed."
                case .finished: "Workout already finished."
                case .unavailable: "Exercise no longer available."
                case .invalid: "Haearn rejected this set."
                }
            }
        }
    }

    let account: MobileProfile
    let binding: Data
    var verifiedAt: Date
    var workout: WorkoutDetail?
    var pending: [Pending] = []
    var finishID: Int?
    var restUntil: Date?

    var unsynced: Bool { !pending.isEmpty || finishID != nil }

    func availableOffline(binding: Data, now: Date) -> Bool {
        self.binding == binding && verifiedAt <= now && now.timeIntervalSince(verifiedAt) < 4 * 3600
    }

    mutating func log(_ input: SetInput, entry: WorkoutDetail.Entry, now: Date) throws {
        guard let workout, workout.finishedAt == nil, finishID == nil,
              let block = workout.blocks.first(where: { $0.exercises.contains { $0.id == entry.id && $0.loggingContext == entry.loggingContext } })
        else { throw APIError.rejected(status: 409, code: "logging_context_changed") }

        guard pending.count < 250 else { throw APIError.rejected(status: 409, code: "queue_full") }
        pending.append(Pending(id: UUID(), workoutID: workout.id, entryID: entry.id,
                               context: entry.loggingContext, input: input, exerciseName: entry.name))
        let seconds = block.restSeconds ?? account.defaultRestSeconds ?? 90
        restUntil = seconds > 0 ? now.addingTimeInterval(TimeInterval(seconds)) : nil
    }
}

struct WatchStore {
    var directory = URL.applicationSupportDirectory.appending(component: "Recording")
    private var file: URL { directory.appending(component: "session.json") }

    func read(binding: Data) throws -> WatchRecording? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let recording = try JSONDecoder().decode(WatchRecording.self, from: Data(contentsOf: file))
        return recording.binding == binding ? recording : nil
    }

    func write(_ recording: WatchRecording) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        try JSONEncoder().encode(recording).write(to: file, options: [.atomic, .completeFileProtection])
    }

    func clear() throws {
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
}
