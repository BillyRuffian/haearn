import Foundation

enum OfflineSyncError: LocalizedError {
    case workoutUnavailable
    case pendingChanges

    var errorDescription: String? {
        switch self {
        case .workoutUnavailable: "Refresh the active workout before logging more sets."
        case .pendingChanges: "Review the pending changes for this workout first."
        }
    }
}

extension URLError {
    var permitsOfflineUse: Bool {
        switch code {
        case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .timedOut, .dnsLookupFailed:
            true
        default:
            false
        }
    }
}

enum WorkoutSyncIssue: String, Codable, LocalizedError {
    case contextChanged, workoutFinished, unavailable, missingContext, rejected

    init?(_ error: APIError) {
        guard error.isRejectedMutation else { return nil }
        switch error {
        case .rejected(_, "logging_context_changed"): self = .contextChanged
        case .rejected(_, "workout_finished"): self = .workoutFinished
        case .rejected(404, _): self = .unavailable
        default: self = .rejected
        }
    }

    var errorDescription: String? {
        switch self {
        case .contextChanged: "The exercise, equipment or weight unit changed."
        case .workoutFinished: "This workout has already finished."
        case .unavailable: "This workout or exercise is unavailable."
        case .missingContext: "The original exercise, equipment or weight unit is unavailable."
        case .rejected: "Haearn couldn’t save this change."
        }
    }
}

struct PendingWorkoutSet: Codable, Identifiable {
    let id: UUID
    let workoutId: Int
    let exerciseId: Int
    let input: SetInput
    var loggingContext: WorkoutLoggingContext? = nil
    var exerciseName: String? = nil
    var syncIssue: WorkoutSyncIssue? = nil

    var summary: String { input.summary(unit: loggingContext?.unit ?? "unknown unit") }
}

struct OfflineWorkoutState: Codable {
    static let accessWindow: TimeInterval = 24 * 60 * 60

    var profile: MobileProfile
    var credentialBinding: Data
    var verifiedAt: Date
    var index: WorkoutIndex?
    var activeWorkout: WorkoutDetail?
    var pending: [PendingWorkoutSet] = []
    var pendingFinishId: Int?
    var pendingFinishIssue: WorkoutSyncIssue?
    var pendingRestDefault: Int?

    func canRestore(binding: Data, at now: Date) -> Bool {
        credentialBinding == binding && verifiedAt <= now && now.timeIntervalSince(verifiedAt) <= Self.accessWindow
    }
}

actor OfflineWorkouts {
    private let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appending(component: "WorkoutSync")) {
        self.directory = directory
    }

    func read() throws -> OfflineWorkoutState? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try JSONDecoder().decode(OfflineWorkoutState.self, from: Data(contentsOf: file))
    }

    func write(_ state: OfflineWorkoutState) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        var excluded = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        let data = try JSONEncoder().encode(state)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
    }

    func clear() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }

    private var file: URL {
        directory.appending(component: "workout-state.json")
    }
}
