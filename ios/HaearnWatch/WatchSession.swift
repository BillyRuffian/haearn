import Foundation
import Observation

@MainActor @Observable
final class WatchSession {
    let api = MobileAPI()
    let store: WatchStore
    private(set) var recording: WatchRecording?
    private(set) var busy = false
    private(set) var offline = false
    var challenge: String?
    var message: String?
    var gyms: [CatalogItem] = []
    var exercises: [CatalogItem] = []
    var equipment: [WorkoutEquipment] = []

    init(store: WatchStore = WatchStore()) { self.store = store }

    func run(_ action: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        message = nil
        do {
            try await action()
            offline = false
        } catch let error as APIError where error.isUnauthorized && recording != nil {
            recording = nil
            clearLists()
            try? await api.forget()
            try? store.clear()
            message = error.localizedDescription
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut,
            .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed].contains(error.code) {
            offline = true
            if let binding = try? await api.offlineBinding(),
               let saved = try? store.read(binding: binding), saved.availableOffline(binding: binding, now: .now) {
                recording = saved
            } else {
                recording = nil
                message = "Connect to Haearn to continue."
            }
        } catch is CancellationError {
            return
        } catch {
            message = (error as? APIError)?.localizedDescription ?? "Couldn’t save changes. Try again."
        }
    }

    private func clearLists() {
        gyms = []
        exercises = []
        equipment = []
        challenge = nil
    }

    func save(_ next: WatchRecording) throws {
        try store.write(next)
        recording = next
    }

    func connect(_ account: MobileProfile) async throws {
        guard let binding = try await api.offlineBinding() else { throw APIError.credentialStorage }
        let previous = try store.read(binding: binding)
        guard previous == nil || previous?.account.id == account.id else { throw APIError.credentialStorage }
        var next = WatchRecording(account: account, binding: binding, verifiedAt: .now)
        next.workout = previous?.workout
        next.pending = previous?.pending ?? []
        next.finishID = previous?.finishID
        next.restUntil = previous?.restUntil
        try save(next)
        challenge = nil
        try await refresh()
    }

    func restore() async {
        await run {
            guard let profile = try await api.restore() else {
                recording = nil
                clearLists()
                try store.clear()
                return
            }
            try await connect(profile)
        }
    }

    func signOut() async {
        await run {
            do { try await api.signOut() } catch { try await api.forget() }
            recording = nil
            clearLists()
            try store.clear()
        }
    }

    func accept(_ workout: WorkoutDetail) throws {
        guard var next = recording, !next.unsynced else { throw APIError.invalidResponse }
        if workout.id != next.workout?.id || workout.finishedAt != nil { next.restUntil = nil }
        next.workout = workout.finishedAt == nil ? workout : nil
        next.verifiedAt = .now
        try save(next)
    }

    func refresh(retryRejected: Bool = false) async throws {
        guard var next = recording, try await api.offlineBinding() == next.binding else { throw APIError.credentialStorage }
        while let set = next.pending.first {
            if set.issue != nil && !retryRejected {
                // A blocked queue must not bypass revocation or extend offline access.
                _ = try await api.workouts()
                return
            }
            let updated: WorkoutDetail
            do {
                updated = try await api.saveSet(set.workoutID, exerciseId: set.entryID, setId: nil,
                    requestId: set.id, input: set.input, loggingContext: set.context)
            } catch let error as APIError where error.isRejectedMutation {
                next.pending[0].issue = .init(error)
                try save(next)
                throw error
            }
            next.pending.removeFirst()
            next.workout = updated
            next.verifiedAt = .now
            try save(next)
        }
        if let id = next.finishID {
            let current = try await api.workout(id)
            if current.finishedAt == nil { _ = try await api.finish(id) }
            next.finishID = nil
            next.workout = nil
            next.restUntil = nil
            try save(next)
        }
        let index = try await api.workouts()
        if let id = index.activeId {
            try accept(try await api.workout(id))
        } else {
            next.workout = nil
            next.restUntil = nil
            next.verifiedAt = .now
            try save(next)
            gyms = try await api.gyms()
        }
    }

    func discardPending(_ id: UUID) async {
        await run {
            guard var next = recording, next.pending.contains(where: { $0.id == id }),
                  next.binding == (try await api.offlineBinding()) else { return }
            next.pending.removeAll { $0.id == id }
            // Removing a set never implicitly finishes the workout.
            next.finishID = nil
            try save(next)
            try await refresh()
        }
    }

    func cancelFinish() throws {
        guard var next = recording, !busy else { return }
        next.finishID = nil
        try save(next)
    }

    func correct(_ set: WorkoutDetail.RecordedSet, entry: WorkoutDetail.Entry, input: SetInput) async -> Bool {
        var saved = false
        await run {
            guard let state = recording, !state.unsynced, !offline, let workout = state.workout,
                  workout.finishedAt == nil, let revision = set.revision,
                  state.binding == (try await api.offlineBinding()),
                  let current = workout.exercises.first(where: { $0.id == entry.id }),
                  current.loggingContext == entry.loggingContext,
                  current.sets.contains(where: { $0.id == set.id && $0.revision == revision }) else {
                throw APIError.rejected(status: 409, code: "set_changed")
            }
            var correction = input
            // Omitting details preserves the full tracking data from other clients.
            correction.details = nil
            correction.preservesWeight = !entry.hasWeight || correction.weightValue == set.weight
            do {
                let updated = try await api.saveSet(workout.id, exerciseId: entry.id, setId: set.id,
                    requestId: UUID(), input: correction, loggingContext: entry.loggingContext, expectedRevision: revision)
                try accept(updated)
                saved = true
            } catch APIError.rejected(409, let code) {
                if let latest = try? await api.workout(workout.id) { try accept(latest) }
                throw APIError.rejected(status: 409, code: code)
            }
        }
        if !saved && offline { message = "Reconnect and refresh before editing a saved set." }
        return saved
    }

    @discardableResult
    func log(_ input: SetInput, entry: WorkoutDetail.Entry) async -> Bool {
        var stored = false
        await run {
            guard var next = recording, next.availableOffline(binding: try await api.offlineBinding() ?? Data(), now: .now)
            else { throw APIError.credentialStorage }
            try next.log(input, entry: entry, now: .now)
            try save(next)
            stored = true
            if offline { throw URLError(.notConnectedToInternet) }
            try await refresh()
        }
        return stored
    }

    func finish() async {
        await run {
            guard var next = recording, let id = next.workout?.id,
                  next.availableOffline(binding: try await api.offlineBinding() ?? Data(), now: .now) else {
                throw APIError.credentialStorage
            }
            next.finishID = id
            next.restUntil = nil
            try save(next)
            if offline { throw URLError(.notConnectedToInternet) }
            try await refresh()
        }
    }
}
