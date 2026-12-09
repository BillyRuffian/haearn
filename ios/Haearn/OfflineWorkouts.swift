import Foundation

enum OfflineSyncError: LocalizedError {
    case workoutUnavailable

    var errorDescription: String? {
        "Refresh the active workout before logging more sets."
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

struct PendingWorkoutSet: Codable, Identifiable {
    let id: UUID
    let workoutId: Int
    let exerciseId: Int
    let input: SetInput
    var loggingContext: WorkoutLoggingContext? = nil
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
