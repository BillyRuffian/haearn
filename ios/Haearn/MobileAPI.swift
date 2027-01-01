import Foundation
import WatchConnectivity
import UIKit
import Security
import CryptoKit

struct MobileEndpoint: Sendable {
    static let production = MobileEndpoint(base: URL(string: "https://www.haearn.com/api/v1/")!)

    #if IOS_FIXTURE && targetEnvironment(simulator)
    static let current: MobileEndpoint = {
        let port = UInt16(ProcessInfo.processInfo.environment["HAEARN_FIXTURE_PORT"] ?? "") ?? 38471
        return MobileEndpoint(base: URL(string: "http://127.0.0.1:\(port)/api/v1/")!)
    }()
    #else
    static let current = production
    #endif

    let base: URL

    func url(_ segments: [String], query: [URLQueryItem] = []) throws -> URL {
        guard !segments.isEmpty, segments.allSatisfy({
            !$0.isEmpty && $0.utf8.allSatisfy(Self.isSegmentByte)
        }) else { throw APIError.invalidResponse }

        let path = segments.reduce(base) { $0.appending(component: $1) }
        guard var components = URLComponents(url: path, resolvingAgainstBaseURL: false) else {
            throw APIError.invalidResponse
        }
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw APIError.invalidResponse }
        return url
    }

    func coachingSocketRequest() throws -> URLRequest {
        let endpoint = try url(["coaching-events"])
        guard var socket = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
              var origin = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw APIError.invalidResponse
        }
        switch socket.scheme {
        case "https": socket.scheme = "wss"
        #if IOS_FIXTURE && targetEnvironment(simulator)
        case "http" where socket.host == "127.0.0.1": socket.scheme = "ws"
        #endif
        default: throw APIError.invalidResponse
        }
        origin.path = ""
        guard let url = socket.url, let originValue = origin.string else { throw APIError.invalidResponse }
        var request = URLRequest(url: url)
        request.setValue(originValue, forHTTPHeaderField: "Origin")
        request.setValue("actioncable-v1-json", forHTTPHeaderField: "Sec-WebSocket-Protocol")
        return request
    }

    private static func isSegmentByte(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) ||
            (97...122).contains(byte) || byte == 45 || byte == 95
    }
}

enum APIError: LocalizedError, Equatable {
    case rejected(status: Int, code: String?)
    case invalidResponse
    case credentialStorage

    var errorDescription: String? {
        switch self {
        case .rejected(_, "watch_unreachable"):
            "Open Haearn on your paired iPhone and keep it unlocked, then try again."
        case .rejected(_, "watch_declined"):
            "Your iPhone didn’t approve sign-in. Open Haearn and try again."
        case .rejected(_, "invalid_watch_code"), .rejected(_, "watch_approval_failed"):
            "Watch sign-in expired. Request approval again."
        case .rejected(_, "invalid_code"):
            "That sign-in code is incorrect or expired."
        case .rejected(_, "incorrect_password"):
            "The current password is incorrect."
        case .rejected(_, "registration_closed"):
            "Registration is closed."
        case .rejected(_, "gym_in_use"):
            "This gym or its equipment is used in workout history."
        case .rejected(_, "gym_equipment_in_template"):
            "A workout template still uses equipment at this gym. Update the template before deleting the gym."
        case .rejected(_, "gym_removal_conflict"):
            "This gym is still in use. The gym and its equipment were kept."
        case .rejected(_, "equipment_in_template"):
            "A workout template still uses this equipment. Update the template before deleting it."
        case .rejected(_, "equipment_in_use"):
            "This equipment is still in use. You can retire it to keep its history."
        case .rejected(_, "exercise_in_template"):
            "A workout template still references this exercise. Update the template before deleting the exercise."
        case .rejected(_, "exercise_in_use"):
            "This exercise is still in use. Its workout history was kept."
        case .rejected(401, _):
            "Your session expired. Please sign in again."
        case .rejected(429, _):
            "Too many attempts. Please try again shortly."
        case .rejected(_, "workout_finished"):
            "This workout has already finished."
        case .rejected(_, "workout_state_changed"):
            "The workout status changed. Reload the workout before editing its times."
        case .rejected(_, "invalid_workout_times"):
            "Workout times must be in the past and the end must be at or after the start."
        case .rejected(_, "workout_cannot_continue"):
            "You can resume a workout for up to one hour after finishing it."
        case .rejected(_, "active_workout_exists"):
            "Finish the active workout before returning to this one."
        case .rejected(_, "order_changed"):
            "The exercise list changed. Reopen the order editor and try again."
        case .rejected(_, "queue_full"):
            "Sync your pending sets before logging more."
        case .rejected(_, "set_changed"):
            "This set changed on another device. Refresh the workout and reopen the set."
        case .rejected(_, "logging_context_changed"):
            "The exercise, equipment or weight unit changed. Review the pending set before logging it again."
        case .rejected(_, "active_workout_conflict"):
            "Finish the active workout before changing today’s session."
        case .rejected(422, _):
            "Haearn couldn’t save those values. Check the form and try again."
        case .rejected, .invalidResponse:
            "Haearn couldn’t complete the request. Please try again."
        case .credentialStorage:
            "Haearn couldn’t access secure credential storage."
        }
    }

    var isUnauthorized: Bool {
        if case .rejected(401, _) = self { return true }
        return false
    }

    var isRejectedMutation: Bool {
        if case .rejected(let status, _) = self { return [400, 404, 409, 422].contains(status) }
        return false
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

struct Credentials: Decodable {
    let accessToken: String
    let refreshToken: String
}

struct MobileProfile: Codable {
    let id: Int
    let name: String
    let preferredUnit: String
    var defaultRestSeconds: Int?
    let restAlerts: Bool?
    var admin: Bool? = nil
}

struct MobileNotificationFeed: Decodable {
    let unreadCount: Int
    let notifications: [MobileNotification]
}

struct MobileNotification: Decodable, Identifiable {
    let id: Int
    let title: String
    let message: String
    let read: Bool
    let createdAt: Date
    var workoutId: Int? = nil
    var analysisId: Int? = nil
}

struct CatalogItem: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
}

struct WorkoutEquipment: Decodable, Identifiable {
    let id: Int
    let name: String
    let recentRank: Int?
    var previewPhotoId: Int? = nil
}

struct WorkoutIndex: Codable {
    let activeId: Int?
    let workouts: [WorkoutSummary]
}

struct WorkoutSummary: Codable, Identifiable {
    let id: Int
    let gym: String
    let startedAt: Date
    let finishedAt: Date?
    var history: HistoryMetrics? = nil

    struct HistoryMetrics: Codable {
        let exerciseCount: Int
        let setCount: Int
        let durationMinutes: Int?
        let volume: Double
        let muscleGroups: [String]
    }
}

#if !os(watchOS)
struct WorkoutDetail: Codable, Identifiable {
    let id: Int
    let gym: String
    let startedAt: Date
    let finishedAt: Date?
    let blocks: [Block]

    var notes: String? = nil
    var gymId: Int? = nil
    var canContinue: Bool? = nil
    var supportsExerciseEditing: Bool? = nil
    var supportsEquipmentChange: Bool? = nil
    var supportsCoachingStatus: Bool? = nil
    var variationOptions: WorkoutVariationOptions? = nil
    var programSession: ProgramSession? = nil

    struct EquipmentChange: Decodable {
        let workout: WorkoutDetail
        let workoutExerciseId: Int
    }

    struct ProgramSession: Codable {
        let name: String
        let program: String
        let scheduledOn: String
        let adherenceScore: Int?
    }

    struct Block: Codable, Identifiable {
        let id: Int
        let restSeconds: Int?
        let exercises: [Exercise]
    }

    struct Exercise: Codable, Identifiable {
        let id: Int
        let name: String
        let exerciseType: String
        let hasWeight: Bool
        let machine: String?
        let unit: String
        let sessionNotes: String?
        let persistentNotes: String?
        let loggingContext: WorkoutLoggingContext?
        let sets: [LoggedSet]
        var equipmentSetup: String? = nil
        var previewPhotoId: Int? = nil
        var formCues: [String]? = nil
        var variations: WorkoutVariations? = nil
        var variationSummary: String? = nil
        var plateLoaded: Bool? = nil
        var prescription: SetPrescription? = nil
        var prescriptionWorkingSetCount: Int? = nil

        var workingSetCount: Int { sets.lazy.filter { !$0.isWarmup }.count }
    }

    struct LoggedSet: Codable, Identifiable {
        let id: Int
        let weight: Double?
        let reps: Int?
        let seconds: Int?
        let meters: Double?
        let isWarmup: Bool
        var revision: String? = nil
        var details: SetTrackingDetails? = nil

        var description: String {
            var values: [String] = []
            if let reps { values.append("\(reps) reps") }
            if let seconds { values.append("\(seconds) sec") }
            if let meters { values.append("\(meters.formatted()) m") }
            if isWarmup { values.append("Warmup") }
            return values.joined(separator: " · ")
        }
    }
}
#endif

struct WorkoutLoggingContext: Codable, Hashable {
    let exerciseId: Int
    let machineId: Int?
    let unit: String
    let weightRatio: Double

    enum CodingKeys: String, CodingKey { case exerciseId, machineId, unit, weightRatio }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(exerciseId, forKey: .exerciseId)
        try values.encode(machineId, forKey: .machineId)
        try values.encode(unit, forKey: .unit)
        try values.encode(weightRatio, forKey: .weightRatio)
    }
}

struct SetInput: Codable {
    var weightValue: Double?
    var reps: Int?
    var durationSeconds: Int?
    var distanceMeters: Double?
    var isWarmup = false
    var details: SetTrackingDetails?
    var preservesWeight = false

    enum CodingKeys: String, CodingKey {
        case weightValue, reps, durationSeconds, distanceMeters, isWarmup, details
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        if !preservesWeight { try values.encode(weightValue, forKey: .weightValue) }
        try values.encodeIfPresent(reps, forKey: .reps)
        try values.encodeIfPresent(durationSeconds, forKey: .durationSeconds)
        try values.encodeIfPresent(distanceMeters, forKey: .distanceMeters)
        try values.encode(isWarmup, forKey: .isWarmup)
        try values.encodeIfPresent(details, forKey: .details)
    }
}

actor RefreshKeychain {
    // Store the token and its sign-in scope atomically. Refreshing must not
    // invalidate queued sets if the next request cannot reach Rails.
    private struct Session: Codable {
        let token: String
        let binding: Data
    }

    private let key: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Bundle.main.bundleIdentifier ?? "com.haearn.ios",
        kSecAttrAccount as String: "mobile-refresh"
    ]

    func read() throws -> String? { try session()?.token }

    func binding() throws -> Data? { try session()?.binding }

    private func session() throws -> Session? {
        var query = key
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw APIError.credentialStorage }
        if let stored = try? JSONDecoder().decode(Session.self, from: data) { return stored }

        // Previous versions stored the unwrapped Rails refresh token.
        guard data.count == 43, let token = String(data: data, encoding: .utf8),
              token.range(of: #"^[A-Za-z0-9_-]{43}$"#, options: .regularExpression) != nil else {
            throw APIError.credentialStorage
        }
        return Session(token: token, binding: Data(SHA256.hash(data: data)))
    }

    func write(_ token: String, replacing previous: String? = nil) throws {
        let binding: Data
        if let previous {
            guard let current = try session(), current.token == previous else { throw APIError.credentialStorage }
            binding = current.binding
        } else {
            binding = Data(SHA256.hash(data: Data(token.utf8)))
        }
        let data = try JSONEncoder().encode(Session(token: token, binding: binding))
        let status = SecItemUpdate(key as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = key
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else { throw APIError.credentialStorage }
        } else if status != errSecSuccess {
            throw APIError.credentialStorage
        }
    }

    func clear() throws {
        let status = SecItemDelete(key as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw APIError.credentialStorage }
    }
}

@MainActor
final class MobileAPI {
    private struct Empty: Codable {}
    private struct Failure: Decodable { let error: String }
    private struct Challenge: Decodable { let challengeId: String }
    private struct PasswordInput: Encodable { let emailAddress: String; let password: String }
    private struct VerifyInput: Encodable { let challengeId: String; let verificationCode: String }
    private struct RefreshInput: Encodable { let refreshToken: String }
    private struct StartInput: Encodable { let gymId: Int }
    private struct WorkoutShare: Decodable { let text: String }
    private struct ExerciseNotes: Encodable { let sessionNotes: String; let persistentNotes: String }
    private struct NotesRequest: Encodable { let workoutExercise: ExerciseNotes }
    private struct ExerciseInput: Encodable { let exerciseId: Int; let machineId: Int?; let blockId: Int? }
    private struct Mutation: Encodable {
        let clientRequestId: UUID?
        let exerciseSet: SetInput?
        var loggingContext: WorkoutLoggingContext? = nil
        var expectedRevision: String? = nil
    }

    private let endpoint = MobileEndpoint.current
    private let keychain = RefreshKeychain()
    private let session: URLSession
    private var accessToken: String?

    private lazy var coachingSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 660
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 45
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    func challenge(email: String, password: String) async throws -> String {
        let response: Challenge = try await send(["session", "challenge"], method: "POST",
            body: PasswordInput(emailAddress: email, password: password))
        return response.challengeId
    }

    func verify(challengeId: String, code: String) async throws -> MobileProfile {
        let credentials: Credentials = try await send(["session", "verify"], method: "POST",
            body: VerifyInput(challengeId: challengeId, verificationCode: code))
        try await save(credentials)
        return try await authorized(["session"])
    }

    #if os(iOS)
    func approveWatch(challenge: String) async throws -> String {
        struct Approval: Encodable { let watchChallenge: String; let refreshToken: String }
        struct Reply: Decodable { let watchCode: String }
        let path = ["session", "watch", "approve"]
        for attempt in 0...1 {
            guard let refresh = try await keychain.read() else { throw APIError.credentialStorage }
            do {
                let body = Approval(watchChallenge: challenge, refreshToken: refresh)
                let reply: Reply = try await send(path, method: "POST", body: body, bearer: accessToken)
                return reply.watchCode
            } catch let error as APIError where error.isUnauthorized && attempt == 0 {
                try await renew(refresh)
            }
        }
        throw APIError.invalidResponse
    }
    #else
    func redeemWatch(code: String, proof: WatchProof) async throws -> MobileProfile {
        struct Exchange: Encodable { let watchCode: String; let watchVerifier: String }
        let credentials: Credentials = try await send(["session", "watch", "redeem"], method: "POST",
            body: Exchange(watchCode: code, watchVerifier: proof.verifier))
        try await save(credentials)
        return try await authorized(["session"])
    }
    #endif

    func restore() async throws -> MobileProfile? {
        guard let refresh = try await keychain.read() else { return nil }
        do {
            try await renew(refresh)
            return try await authorized(["session"])
        } catch let error as APIError where error.isUnauthorized {
            try await forget()
            return nil
        }
    }

    func signOut() async throws {
        let _: Empty = try await authorized(["session"], method: "DELETE")
        try await forget()
    }

    func forget() async throws {
        accessToken = nil
        try await keychain.clear()
    }

    func offlineBinding() async throws -> Data? {
        try await keychain.binding()
    }

    func workouts() async throws -> WorkoutIndex { try await authorized(["workouts"]) }
    func workout(_ id: Int) async throws -> WorkoutDetail { try await authorized(["workouts", String(id)]) }
    func shareText(_ id: Int) async throws -> String {
        let share: WorkoutShare = try await authorized(["workouts", String(id), "share_text"])
        return share.text
    }

    func saveNotes(workoutId: Int, exerciseId: Int, session: String, persistent: String) async throws -> WorkoutDetail {
        try await authorized(["workouts", String(workoutId), "exercises", String(exerciseId), "notes"], method: "PATCH",
            body: NotesRequest(workoutExercise: ExerciseNotes(sessionNotes: session, persistentNotes: persistent)))
    }
    func gyms() async throws -> [CatalogItem] { try await authorized(["gyms"]) }
    #if !os(watchOS)
    func notifications() async throws -> MobileNotificationFeed { try await authorized(["notifications"]) }
    func notification(_ id: Int) async throws -> MobileNotification {
        try await authorized(["notifications", String(id)])
    }

    func registerForNativePush(token: String, environment: NativePushEnvironment) async throws -> UUID {
        struct Registration: Encodable { let deviceToken: String; let environment: String }
        struct Request: Encodable { let registration: Registration }
        struct Response: Decodable { let binding: UUID }
        let response: Response = try await authorized(["notifications", "installation"], method: "PUT",
            body: Request(registration: .init(deviceToken: token, environment: environment.rawValue)))
        return response.binding
    }

    func deleteNativePushRegistration() async throws {
        let _: Empty = try await authorized(["notifications", "installation"], method: "DELETE")
    }
    func markNotificationRead(_ id: Int) async throws -> MobileNotificationFeed {
        try await authorized(["notifications", String(id), "read"], method: "PATCH", body: Empty())
    }
    func markAllNotificationsRead() async throws -> MobileNotificationFeed {
        try await authorized(["notifications", "mark_all_read"], method: "PATCH", body: Empty())
    }
    #endif

    func exercises(search: String) async throws -> [CatalogItem] {
        try await authorized(["exercises"], query: search.isEmpty ? [] : [URLQueryItem(name: "q", value: search)])
    }
    func equipment(_ workoutId: Int, exerciseId: Int) async throws -> [WorkoutEquipment] {
        let path = ["workouts", String(workoutId), "equipment"]
        do {
            return try await authorized(path + ["for_exercise", String(exerciseId)])
        } catch APIError.rejected(404, let code) where code == nil || code == "Not Found" {
            return try await authorized(path)
        }
    }

    func start(gymId: Int) async throws -> WorkoutDetail {
        try await authorized(["workouts"], method: "POST", body: StartInput(gymId: gymId))
    }

    func finish(_ workoutId: Int) async throws -> WorkoutDetail {
        try await authorized(["workouts", String(workoutId), "finish"], method: "PATCH", body: Empty())
    }

    func repeatWorkout(_ id: Int) async throws -> WorkoutDetail {
        try await authorized(["workouts", String(id), "repeat"], method: "POST", body: Empty())
    }

    func continueWorkout(_ id: Int) async throws -> WorkoutDetail {
        try await authorized(["workouts", String(id), "continue"], method: "PATCH", body: Empty())
    }

    func updateWorkoutNotes(_ id: Int, notes: String) async throws -> WorkoutDetail {
        try await authorized(["workouts", String(id), "notes"], method: "PATCH", body: WorkoutNotesInput(notes: notes))
    }

    func correctWorkoutTimes(_ id: Int, startedAt: Date, finishedAt: Date?) async throws -> WorkoutDetail {
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let body = WorkoutTimesInput(startedAt: format.format(startedAt), finishedAt: finishedAt.map(format.format))
        return try await authorized(["workouts", String(id), "times"], method: "PATCH", body: body)
    }

    func changeWorkoutGym(_ id: Int, gymId: Int) async throws -> WorkoutDetail {
        try await authorized(["workouts", String(id), "gym"], method: "PATCH", body: StartInput(gymId: gymId))
    }

    func reorderWorkout(_ id: Int, blockIds: [Int]) async throws -> WorkoutDetail {
        try await authorized(["workouts", String(id), "reorder_blocks"], method: "PATCH", body: WorkoutOrderInput(blockIds: blockIds))
    }

    private struct WorkoutOrderInput: Encodable { let blockIds: [Int] }

    func deleteWorkout(_ id: Int) async throws {
        let _: Empty = try await authorized(["workouts", String(id)], method: "DELETE")
    }

    private struct WorkoutNotesInput: Encodable { let notes: String }

    private struct WorkoutTimesInput: Encodable {
        let startedAt: String
        let finishedAt: String?

        enum CodingKeys: String, CodingKey { case startedAt, finishedAt }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(startedAt, forKey: .startedAt)
            try values.encode(finishedAt, forKey: .finishedAt)
        }
    }

    func addExercise(_ workoutId: Int, exerciseId: Int, machineId: Int?, blockId: Int?) async throws -> WorkoutDetail {
        try await authorized(["workouts", String(workoutId), "exercises"], method: "POST",
            body: ExerciseInput(exerciseId: exerciseId, machineId: machineId, blockId: blockId))
    }

    func replaceExercise(workoutId: Int, entryId: Int, exerciseId: Int, machineId: Int?) async throws -> WorkoutDetail {
        try await authorized(["workouts", String(workoutId), "exercises", String(entryId), "replace"], method: "PATCH",
            body: ExerciseInput(exerciseId: exerciseId, machineId: machineId, blockId: nil))
    }

    #if !os(watchOS)
    func changeEquipment(workoutId: Int, entryId: Int, machineId: Int?) async throws -> WorkoutDetail.EquipmentChange {
        try await authorized(["workouts", String(workoutId), "exercises", String(entryId), "equipment"], method: "PATCH",
            body: ["machine_id": machineId])
    }

    func moveExercise(workoutId: Int, entryId: Int, targetBlockId: Int?) async throws -> WorkoutDetail {
        try await authorized(["workouts", String(workoutId), "exercises", String(entryId), "block"], method: "PATCH",
            body: ["target_block_id": targetBlockId])
    }

    func saveVariations(workoutId: Int, exerciseId: Int, variations: WorkoutVariations) async throws -> WorkoutDetail {
        struct Input: Encodable { let workoutExercise: WorkoutVariations }
        return try await authorized(["workouts", String(workoutId), "exercises", String(exerciseId), "variations"],
            method: "PATCH", body: Input(workoutExercise: variations))
    }
    #endif

    func saveSet(_ workoutId: Int, exerciseId: Int, setId: Int?, requestId: UUID, input: SetInput,
                 loggingContext: WorkoutLoggingContext? = nil, expectedRevision: String? = nil) async throws -> WorkoutDetail {
        var path = setPath(workoutId, exerciseId: exerciseId)
        if let setId { path.append(String(setId)) }
        return try await authorized(path, method: setId == nil ? "POST" : "PATCH",
            body: Mutation(clientRequestId: setId == nil ? requestId : nil, exerciseSet: input, loggingContext: loggingContext,
                           expectedRevision: expectedRevision))
    }

    func duplicateSet(_ workoutId: Int, exerciseId: Int, setId: Int, requestId: UUID) async throws -> WorkoutDetail {
        try await authorized(setPath(workoutId, exerciseId: exerciseId) + [String(setId), "duplicate"], method: "POST",
            body: Mutation(clientRequestId: requestId, exerciseSet: nil))
    }

    func deleteSet(_ workoutId: Int, exerciseId: Int, setId: Int) async throws -> WorkoutDetail {
        try await authorized(setPath(workoutId, exerciseId: exerciseId) + [String(setId)], method: "DELETE")
    }

    private func setPath(_ workoutId: Int, exerciseId: Int) -> [String] {
        ["workouts", String(workoutId), "exercises", String(exerciseId), "sets"]
    }

    private func save(_ credentials: Credentials, replacing previous: String? = nil) async throws {
        try await keychain.write(credentials.refreshToken, replacing: previous)
        accessToken = credentials.accessToken
    }

    private func renew(_ refresh: String) async throws {
        let credentials: Credentials = try await send(["session", "refresh"], method: "POST",
            body: RefreshInput(refreshToken: refresh))
        try await save(credentials, replacing: refresh)
    }

    private func authorized<T: Decodable>(
        _ path: [String], method: String = "GET", query: [URLQueryItem] = [], body: (any Encodable)? = nil
    ) async throws -> T {
        do {
            return try await send(path, method: method, query: query, body: body, bearer: accessToken)
        } catch let error as APIError where error.isUnauthorized {
            guard let refresh = try await keychain.read() else { throw error }
            try await renew(refresh)
            return try await send(path, method: method, query: query, body: body, bearer: accessToken)
        }
    }

    private func send<T: Decodable>(
        _ path: [String], method: String = "GET", query: [URLQueryItem] = [], body: (any Encodable)? = nil,
        bearer: String? = nil
    ) async throws -> T {
        let url = try endpoint.url(path, query: query)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        if let body {
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            request.httpBody = try encoder.encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url, data.count <= 5_000_000 else {
            throw APIError.invalidResponse
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        guard (200...299).contains(http.statusCode) else {
            let error = try? decoder.decode(Failure.self, from: data)
            throw APIError.rejected(status: http.statusCode, code: error?.error)
        }
        if path.first == "workouts", method != "GET" {
            WorkoutCompanion.shared.changed()
        }
        if http.statusCode == 204, T.self == Empty.self {
            return try decoder.decode(T.self, from: Data("{}".utf8))
        }
        guard http.mimeType == "application/json" else { throw APIError.invalidResponse }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.invalidResponse
        }
    }
}


#if !os(watchOS)
extension MobileAPI {
    private struct PlanningRequest<Value: Encodable>: Encodable {
        enum Field: String, CodingKey { case preferences, template, exercise, program, session, cycle, execution }
        let field: Field
        let value: Value

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: Field.self)
            try values.encode(value, forKey: field)
        }
    }

    private struct StartResult: Decodable { let workoutId: Int }
    private struct RestPreference: Encodable { let defaultRestSeconds: Int }
    private struct BlockOrder: Encodable { let blockIds: [Int] }
    private struct CycleStart: Encodable { let startsOn: String }

    func profile() async throws -> MobileProfile { try await authorized(["session"]) }

    func preferences() async throws -> AccountPreferences { try await authorized(["preferences"]) }

    func updatePreferences(_ values: AccountPreferences) async throws -> AccountPreferences {
        try await authorized(["preferences"], method: "PATCH", body: PlanningRequest(field: .preferences, value: values))
    }

    func updateRestDefault(_ seconds: Int) async throws -> Int {
        let updated: AccountPreferences = try await authorized(["preferences"], method: "PATCH",
            body: PlanningRequest(field: .preferences, value: RestPreference(defaultRestSeconds: seconds)))
        return updated.defaultRestSeconds
    }

    func templates() async throws -> [TrainingTemplate] { try await authorized(["templates"]) }

    func template(_ id: Int) async throws -> TrainingTemplate { try await authorized(["templates", String(id)]) }

    func templateEquipment() async throws -> [CatalogItem] { try await authorized(["template_equipment"]) }

    func saveTemplate(id: Int?, draft: TemplateDraft) async throws -> TrainingTemplate {
        try await authorized(["templates"] + (id.map { [String($0)] } ?? []), method: id == nil ? "POST" : "PATCH",
            body: PlanningRequest(field: .template, value: draft))
    }

    func deleteTemplate(_ id: Int) async throws {
        let _: Empty = try await authorized(["templates", String(id)], method: "DELETE")
    }

    func startTemplate(_ id: Int, gymId: Int?) async throws -> Int {
        struct Input: Encodable { let gymId: Int? }
        let result: StartResult = try await authorized(["templates", String(id), "start"], method: "POST", body: Input(gymId: gymId))
        return result.workoutId
    }

    func saveTemplateExercise(templateId: Int, entryId: Int?, draft: TemplateExerciseDraft) async throws -> TrainingTemplate {
        let path = ["templates", String(templateId), "exercises"] + (entryId.map { [String($0)] } ?? [])
        return try await authorized(path, method: entryId == nil ? "POST" : "PATCH",
            body: PlanningRequest(field: .exercise, value: draft))
    }

    func archiveTemplateExercise(templateId: Int, entryId: Int) async throws -> TrainingTemplate {
        try await authorized(["templates", String(templateId), "exercises", String(entryId)], method: "DELETE")
    }

    func restoreTemplateExercise(templateId: Int, entryId: Int) async throws -> TrainingTemplate {
        try await authorized(["templates", String(templateId), "exercises", String(entryId), "restore"],
            method: "PATCH", body: Empty())
    }

    func archiveTemplateBlock(templateId: Int, blockId: Int) async throws -> TrainingTemplate {
        try await authorized(["templates", String(templateId), "blocks", String(blockId)], method: "DELETE")
    }

    func reorderTemplateBlocks(templateId: Int, blockIds: [Int]) async throws -> TrainingTemplate {
        try await authorized(["templates", String(templateId), "reorder"], method: "PATCH", body: BlockOrder(blockIds: blockIds))
    }

    func programs() async throws -> [TrainingProgram] { try await authorized(["programs"]) }

    func program(_ id: Int) async throws -> TrainingProgram { try await authorized(["programs", String(id)]) }

    func programCycleHistory(programId: Int?, before: Int?) async throws -> ProgramCycleHistoryPage {
        var query: [URLQueryItem] = []
        if let programId { query.append(URLQueryItem(name: "program_id", value: String(programId))) }
        if let before { query.append(URLQueryItem(name: "before_id", value: String(before))) }
        return try await authorized(["program-cycles"], query: query)
    }

    func programCycleHistory(_ id: Int, week: Int?) async throws -> ProgramCycleHistoryDetail {
        let query = week.map { [URLQueryItem(name: "week", value: String($0))] } ?? []
        return try await authorized(["program-cycles", String(id)], query: query)
    }

    func saveProgram(id: Int?, draft: ProgramDraft) async throws -> TrainingProgram {
        try await authorized(["programs"] + (id.map { [String($0)] } ?? []), method: id == nil ? "POST" : "PATCH",
            body: PlanningRequest(field: .program, value: draft))
    }

    func archiveProgram(_ id: Int) async throws {
        let _: Empty = try await authorized(["programs", String(id)], method: "DELETE")
    }

    func activateProgram(_ id: Int, startsOn: Date) async throws -> TrainingProgram {
        try await authorized(["programs", String(id), "activate"], method: "POST",
            body: PlanningRequest(field: .cycle, value: CycleStart(startsOn: ProgramDate.day(startsOn))))
    }

    func completeCycle(programId: Int, cycleId: Int) async throws -> TrainingProgram {
        try await authorized(["programs", String(programId), "cycles", String(cycleId), "complete"], method: "PATCH", body: Empty())
    }

    func saveProgramSession(programId: Int, sessionId: Int?, draft: ProgramSessionDraft) async throws -> TrainingProgram {
        let path = ["programs", String(programId), "sessions"] + (sessionId.map { [String($0)] } ?? [])
        return try await authorized(path, method: sessionId == nil ? "POST" : "PATCH",
            body: PlanningRequest(field: .session, value: draft))
    }

    func deleteProgramSession(programId: Int, sessionId: Int) async throws -> TrainingProgram {
        try await authorized(["programs", String(programId), "sessions", String(sessionId)], method: "DELETE")
    }

    func today() async throws -> TrainingToday { try await authorized(["today"]) }

    func startToday(_ id: Int, draft: SessionExecutionDraft) async throws -> Int {
        let result: StartResult = try await authorized(["today", String(id), "start"], method: "POST",
            body: PlanningRequest(field: .execution, value: draft))
        return result.workoutId
    }

    func skipToday(_ id: Int, draft: SessionExecutionDraft) async throws {
        let _: Empty = try await authorized(["today", String(id), "skip"], method: "POST",
            body: PlanningRequest(field: .execution, value: draft))
    }

    func restoreToday(_ id: Int) async throws {
        let _: Empty = try await authorized(["today", String(id), "restore"], method: "DELETE")
    }
}

extension MobileAPI {
    func bodyMetrics() async throws -> BodyMetricsFeed {
        try await authorized(["body-metrics"])
    }

    func importAppleHealthWeights(accountID: Int, weights: [AppleHealthWeight]) async throws -> Int {
        struct Request: Encodable {
            let accountId: Int
            let appleHealthWeights: [AppleHealthWeight]
        }
        struct Result: Decodable { let imported: Int }
        let result: Result = try await authorized(["body-metrics", "apple-health-import"], method: "POST",
            body: Request(accountId: accountID, appleHealthWeights: weights))
        return result.imported
    }

    func saveBodyMetric(id: Int?, edit: BodyMetricEdit) async throws -> BodyMetricEntry {
        struct Request: Encodable { let bodyMetric: BodyMetricEdit }
        let path = ["body-metrics"] + (id.map { [String($0)] } ?? [])
        return try await authorized(path, method: id == nil ? "POST" : "PATCH", body: Request(bodyMetric: edit))
    }

    func deleteBodyMetric(_ id: Int) async throws {
        let _: Empty = try await authorized(["body-metrics", String(id)], method: "DELETE")
    }
}

extension MobileAPI {
    private struct ProgressPhotoUploadRequest: Encodable { let progressPhoto: ProgressPhotoDraft }
    private struct PrivatePhotoImageResponse: Decodable { let imageBase64: Data }
    private struct EquipmentPhotoUploadRequest: Encodable {
        struct Photo: Encodable { let imageBase64: Data }
        let equipmentPhoto: Photo
    }

    func progressPhotos(category: String?, before: Int?) async throws -> ProgressPhotoPage {
        var query: [URLQueryItem] = []
        if let category { query.append(URLQueryItem(name: "category", value: category)) }
        if let before { query.append(URLQueryItem(name: "before_id", value: String(before))) }
        return try await authorized(["progress-photos"], query: query)
    }

    func uploadProgressPhoto(_ draft: ProgressPhotoDraft) async throws -> ProgressPhotoEntry {
        try await authorized(["progress-photos"], method: "POST", body: ProgressPhotoUploadRequest(progressPhoto: draft))
    }

    func progressPhotoImage(_ id: Int) async throws -> UIImage {
        try await privatePhotoImage(at: ["progress-photos", String(id), "image"])
    }

    private func privatePhotoImage(at path: [String]) async throws -> UIImage {
        let response: PrivatePhotoImageResponse = try await authorized(path)
        guard let image = UIImage(data: response.imageBase64) else { throw APIError.invalidResponse }
        return image
    }

    func deleteProgressPhoto(_ id: Int) async throws {
        let _: Empty = try await authorized(["progress-photos", String(id)], method: "DELETE")
    }

    func equipmentPhotos(machineId: Int, before: Int? = nil) async throws -> EquipmentPhotoPage {
        let query = before.map { [URLQueryItem(name: "before_id", value: String($0))] } ?? []
        return try await authorized(equipmentPhotoPath(machineId), query: query)
    }

    func uploadEquipmentPhoto(machineId: Int, jpeg: Data) async throws -> EquipmentPhoto {
        try await authorized(equipmentPhotoPath(machineId), method: "POST",
            body: EquipmentPhotoUploadRequest(equipmentPhoto: .init(imageBase64: jpeg)))
    }

    // Decorative requests must not initiate competing token refreshes while scrolling.
    func equipmentThumbnail(machineId: Int, photoId: Int) async throws -> UIImage {
        guard let token = accessToken else { throw APIError.invalidResponse }
        let path = equipmentPhotoPath(machineId) + [String(photoId), "thumbnail"]
        let response: PrivatePhotoImageResponse = try await send(path, bearer: token)
        guard token == accessToken, let image = UIImage(data: response.imageBase64) else {
            throw APIError.invalidResponse
        }
        return image
    }

    func equipmentPhotoImage(machineId: Int, photoId: Int) async throws -> UIImage {
        try await privatePhotoImage(at: equipmentPhotoPath(machineId) + [String(photoId), "image"])
    }

    func deleteEquipmentPhoto(machineId: Int, photoId: Int) async throws {
        let _: Empty = try await authorized(equipmentPhotoPath(machineId) + [String(photoId)], method: "DELETE")
    }

    private func equipmentPhotoPath(_ machineId: Int) -> [String] {
        ["library", "equipment", String(machineId), "photos"]
    }
}

extension MobileAPI {
    func trainingDashboard() async throws -> TrainingDashboard {
        try await authorized(["dashboard"])
    }
}

extension MobileAPI {
    func removeExercise(workoutId: Int, entryId: Int) async throws -> WorkoutDetail {
        try await authorized(["workouts", String(workoutId), "exercises", String(entryId)], method: "DELETE")
    }

    func exerciseContext(workoutId: Int, entryId: Int) async throws -> ExerciseSessionContext {
        try await authorized(["workouts", String(workoutId), "exercises", String(entryId), "context"])
    }

    func generateWarmups(workoutId: Int, entryId: Int, weight: Double, requestId: UUID,
                         loggingContext: WorkoutLoggingContext?) async throws -> WorkoutDetail {
        struct Batch: Encodable {
            let workingWeight: Double
            let clientRequestId: UUID
            let loggingContext: WorkoutLoggingContext?
        }
        return try await authorized(["workouts", String(workoutId), "exercises", String(entryId), "warmups"],
            method: "POST", body: Batch(workingWeight: weight, clientRequestId: requestId, loggingContext: loggingContext))
    }
}

extension MobileAPI {
    func administration() async throws -> AdministrationOverview {
        try await authorized(["administration"])
    }

    func adminAccounts(_ query: String) async throws -> [AdminAccount] {
        try await authorized(["administration", "users"], query: [URLQueryItem(name: "q", value: query)])
    }

    func adminAudit() async throws -> [AdminAuditEntry] {
        try await authorized(["administration", "audit"])
    }

    func setRegistration(enabled: Bool, password: String) async throws -> AdministrationOverview {
        try await authorized(["administration", "registration"], method: "PATCH",
            body: AdminRegistrationInput(enabled: enabled, currentPassword: password))
    }

    func changeAdminAccount(_ id: Int, operation: String, admin: Bool?, password: String) async throws -> AdminAccount {
        try await authorized(["administration", "users", String(id)], method: "PATCH",
            body: AdminAccountInput(operation: operation, admin: admin, currentPassword: password))
    }

    private struct AdminRegistrationInput: Encodable {
        let enabled: Bool
        let currentPassword: String
    }

    private struct AdminAccountInput: Encodable {
        let operation: String
        let admin: Bool?
        let currentPassword: String
    }

    func workoutHistory(before: Int?, filters: WorkoutHistoryFilters) async throws -> WorkoutHistoryPage {
        let values: [(String, String?)] = [
            ("before_id", before.map(String.init)), ("gym_id", filters.gym.map { String($0.id) }),
            ("day", filters.day), ("from", filters.from), ("to", filters.to),
            ("zone", filters.hasDateFilter ? filters.timeZone.identifier : nil),
            ("include_active", filters.includeActive ? "true" : nil)
        ]
        let query = values.compactMap { key, value in value.map { URLQueryItem(name: key, value: $0) } }
        return try await authorized(["workout-history"], query: query)
    }

    func workoutCalendar(month: String?, timeZone: TimeZone) async throws -> WorkoutCalendarMonth {
        var query = [URLQueryItem(name: "zone", value: timeZone.identifier)]
        if let month { query.append(URLQueryItem(name: "month", value: month)) }
        return try await authorized(["workout-calendar"], query: query)
    }

    func saveWorkoutTemplate(_ id: Int, name: String, description: String) async throws -> CatalogItem {
        struct Template: Encodable { let name: String; let description: String }
        struct Request: Encodable { let template: Template }
        return try await authorized(["workouts", String(id), "save_template"], method: "POST",
            body: Request(template: Template(name: name, description: description)))
    }

    func coachingStatus(_ id: Int) async throws -> CoachingStatus {
        struct Response: Decodable { let status: CoachingStatus }
        // Passive updates never rotate credentials alongside a foreground request.
        guard let token = accessToken else { throw APIError.invalidResponse }
        let response: Response = try await send(["workouts", String(id), "coaching", "status"], bearer: token)
        guard token == accessToken else { throw CancellationError() }
        return response.status
    }

    func coaching(_ id: Int) async throws -> CoachingFeed {
        try await authorized(["workouts", String(id), "coaching"])
    }

    func observeCoaching(_ id: Int, onChange: () async -> Void) async throws {
        guard let accessToken else { return }
        var request = try endpoint.coachingSocketRequest()
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let socket = coachingSession.webSocketTask(with: request)
        socket.maximumMessageSize = 8_192
        let subscription = CoachingSubscription(workoutId: id)
        defer { socket.cancel(with: .goingAway, reason: nil) }

        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            socket.resume()
            var confirmed = false
            while !Task.isCancelled {
                let frame = try await socket.receive()
                guard case .string(let text) = frame else { throw APIError.invalidResponse }
                let data = Data(text.utf8)
                let event = try JSONDecoder().decode(CoachingEvent.self, from: data)
                switch event.type {
                case "welcome":
                    let command = try JSONEncoder().encode(subscription)
                    try await socket.send(.string(String(decoding: command, as: UTF8.self)))
                case "confirm_subscription" where event.identifier == subscription.identifier:
                    confirmed = true
                    await onChange()
                case "reject_subscription" where event.identifier == subscription.identifier:
                    return
                case "disconnect":
                    if event.reconnect == false { return }
                    throw URLError(.networkConnectionLost)
                case nil where confirmed && event.identifier == subscription.identifier:
                    if try JSONDecoder().decode(CoachingInvalidation.self, from: data).message.changed {
                        await onChange()
                    }
                default:
                    break
                }
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }

    private struct CoachingSubscription: Encodable {
        let command = "subscribe"
        let identifier: String

        init(workoutId: Int) {
            identifier = #"{"channel":"MobileCoachingChannel","workout_id":\#(workoutId)}"#
        }
    }

    private struct CoachingEvent: Decodable {
        let type: String?
        let identifier: String?
        let reconnect: Bool?
    }

    private struct CoachingInvalidation: Decodable {
        struct Update: Decodable { let changed: Bool }
        let message: Update
    }

    func coachingReview(_ id: Int, reviewId: Int) async throws -> CoachingReview {
        try await authorized(["workouts", String(id), "coaching", String(reviewId)])
    }

    func requestCoaching(_ id: Int) async throws -> CoachingReview {
        try await authorized(["workouts", String(id), "coaching"], method: "POST", body: Empty())
    }

    func markCoachingRead(_ id: Int, reviewId: Int) async throws {
        let _: Empty = try await authorized(["workouts", String(id), "coaching", String(reviewId), "read"], method: "PATCH", body: Empty())
    }
}

extension MobileAPI {
    private struct AccountInput: Encodable {
        var emailAddress: String?
        var challengeId: String?
        var verificationCode: String?
        var name: String?
        var password: String?
        var currentPassword: String?
    }

    func accountCapabilities() async throws -> MobileAccountCapabilities {
        try await send(["account", "capabilities"])
    }

    func requestAccountCode(_ action: MobileAccountAction, email: String, currentPassword: String) async throws -> String {
        let input = AccountInput(emailAddress: email, currentPassword: action == .email ? currentPassword : nil)
        let path = ["account", action.rawValue, "challenge"]
        let result: Challenge
        if action == .email { result = try await authorized(path, method: "POST", body: input) }
        else { result = try await send(path, method: "POST", body: input) }
        return result.challengeId
    }

    func submitAccountChange(_ action: MobileAccountAction, challenge: String?, code: String, name: String,
                             password: String, currentPassword: String) async throws {
        switch action {
        case .registration, .recovery:
            let _: Empty = try await send(["account", action.rawValue, "verify"], method: "POST",
                body: AccountInput(challengeId: challenge, verificationCode: code, name: action == .registration ? name : nil, password: password))
        case .email:
            let _: Empty = try await authorized(["account", "email"], method: "PATCH",
                body: AccountInput(challengeId: challenge, verificationCode: code, currentPassword: currentPassword))
        case .password:
            let _: Empty = try await authorized(["account", "password"], method: "PATCH",
                body: AccountInput(password: password, currentPassword: currentPassword))
        }
    }

    func devices() async throws -> [MobileDeviceSession] { try await authorized(["account", "devices"]) }

    func revokeDevice(_ id: Int) async throws {
        let _: Empty = try await authorized(["account", "devices", String(id)], method: "DELETE")
    }
}

extension MobileAPI {
    func accountExport(_ kind: String) async throws -> AccountExport {
        try await authorized(["account", "export", kind])
    }
}

extension MobileAPI {
    func libraryOptions() async throws -> LibraryOptions { try await authorized(["library", "options"]) }
    func libraryGyms() async throws -> [GymRecord] { try await authorized(["library", "gyms"]) }
    func libraryGym(_ id: Int) async throws -> GymRecord { try await authorized(["library", "gyms", String(id)]) }
    func saveGym(_ id: Int?, draft: GymDraft) async throws -> GymRecord {
        struct Request: Encodable { let gym: GymDraft }
        return try await authorized(["library", "gyms"] + (id.map { [String($0)] } ?? []),
            method: id == nil ? "POST" : "PATCH", body: Request(gym: draft))
    }

    func makeDefaultGym(_ id: Int) async throws -> GymRecord {
        try await authorized(["library", "gyms", String(id), "default"], method: "PATCH", body: Empty())
    }

    func deleteGym(_ id: Int) async throws {
        let _: Empty = try await authorized(["library", "gyms", String(id)], method: "DELETE")
    }

    func saveMachine(_ gymId: Int, _ id: Int?, draft: MachineDraft) async throws -> MachineRecord {
        struct Request: Encodable { let machine: MachineDraft }
        return try await authorized(["library", "gyms", String(gymId), "machines"] + (id.map { [String($0)] } ?? []),
            method: id == nil ? "POST" : "PATCH", body: Request(machine: draft))
    }

    func setMachineAvailability(_ gymId: Int, _ id: Int, retired: Bool) async throws -> MachineRecord {
        struct Request: Encodable { let retired: Bool }
        return try await authorized(["library", "gyms", String(gymId), "machines", String(id), "availability"],
            method: "PATCH", body: Request(retired: retired))
    }

    func deleteMachine(_ gymId: Int, _ id: Int) async throws {
        let _: Empty = try await authorized(["library", "gyms", String(gymId), "machines", String(id)], method: "DELETE")
    }

    func searchLibraryExercises(query: String, filters: ExerciseSearchFilters, after: Int? = nil) async throws -> ExerciseSearchPage {
        var parameters: [URLQueryItem] = []
        if !query.isEmpty { parameters.append(URLQueryItem(name: "q", value: query)) }
        if filters.measurement != .all { parameters.append(URLQueryItem(name: "type", value: filters.measurement.rawValue)) }
        if filters.load != .all { parameters.append(URLQueryItem(name: "weighted", value: filters.load == .weighted ? "true" : "false")) }
        if filters.source != .all { parameters.append(URLQueryItem(name: "source", value: filters.source.rawValue)) }
        if let after { parameters.append(URLQueryItem(name: "after_id", value: String(after))) }
        return try await authorized(["library", "exercises", "search"], query: parameters)
    }

    func exerciseHistory(_ id: Int, equipment: String, before: Int? = nil) async throws -> ExerciseHistoryPage {
        var query = [URLQueryItem(name: "equipment", value: equipment)]
        if let before { query.append(URLQueryItem(name: "before_id", value: String(before))) }
        return try await authorized(["library", "exercises", String(id), "history"], query: query)
    }

    func saveLibraryExercise(_ id: Int?, draft: ExerciseDraft) async throws -> ExerciseRecord {
        struct Request: Encodable { let exercise: ExerciseDraft }
        return try await authorized(["library", "exercises"] + (id.map { [String($0)] } ?? []),
            method: id == nil ? "POST" : "PATCH", body: Request(exercise: draft))
    }

    func deleteLibraryExercise(_ id: Int) async throws {
        let _: Empty = try await authorized(["library", "exercises", String(id)], method: "DELETE",
            query: [URLQueryItem(name: "force", value: "true")])
    }
}
#endif

// The verifier stays on the watch until Rails redeems the short-lived grant.
struct WatchProof {
    let verifier: String
    var challenge: String {
        SHA256.hash(data: Data(verifier.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    init() throws {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw APIError.credentialStorage
        }
        verifier = Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

#if os(iOS)
// WCSession delivers its reply handler on a private queue. Only the main actor may use it.
final class WatchApproval: @unchecked Sendable, Identifiable {
    let id = UUID()
    let challenge: String
    private let reply: ([String: Any]) -> Void
    private let deadline = ContinuousClock.now.advanced(by: .seconds(25))
    @MainActor private var answered = false

    init(challenge: String, reply: @escaping ([String: Any]) -> Void) {
        self.challenge = challenge
        self.reply = reply
    }

    @MainActor var valid: Bool { !answered && ContinuousClock.now < deadline }

    @MainActor func respond(_ code: String? = nil) {
        guard !answered else { return }
        let approved = valid ? code : nil
        answered = true
        if let approved { reply(["watchCode": approved]) }
        else { reply(["declined": true]) }
    }
}
#endif

// Application context carries only invalidation hints. Approval uses an interactive reply.
final class WorkoutCompanion: NSObject, WCSessionDelegate, Sendable {
    static let shared = WorkoutCompanion()
    static let refresh = Notification.Name("HaearnCompanionRefresh")

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func changed() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        #if os(iOS)
        guard session.isPaired, session.isWatchAppInstalled else { return }
        #endif
        try? session.updateApplicationContext(["refresh": UUID().uuidString])
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let value = applicationContext["refresh"] as? String, UUID(uuidString: value) != nil else { return }
        Task { @MainActor in NotificationCenter.default.post(name: Self.refresh, object: nil) }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}

    #if os(iOS)
    @MainActor static var onApproval: ((WatchApproval) -> Void)?

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        guard session.isPaired, session.isWatchAppInstalled,
              let challenge = message["watchChallenge"] as? String, challenge.utf8.count == 64,
              challenge.allSatisfy({ $0.isASCII && $0.isHexDigit && !$0.isUppercase }) else {
            replyHandler(["declined": true])
            return
        }
        let request = WatchApproval(challenge: challenge, reply: replyHandler)
        Task { @MainActor in
            guard let handler = Self.onApproval else { request.respond(); return }
            handler(request)
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    #else
    func requestSignIn(proof: WatchProof) async throws -> String {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isReachable else { throw APIError.rejected(status: 0, code: "watch_unreachable") }
        return try await withCheckedThrowingContinuation { continuation in
            WCSession.default.sendMessage(["watchChallenge": proof.challenge], replyHandler: { response in
                guard let code = response["watchCode"] as? String, code.utf8.count == 43 else {
                    continuation.resume(throwing: APIError.rejected(status: 0, code: "watch_declined"))
                    return
                }
                continuation.resume(returning: code)
            }, errorHandler: { _ in
                continuation.resume(throwing: APIError.rejected(status: 0, code: "watch_unreachable"))
            })
        }
    }
    #endif
}
