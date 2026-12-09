import ActivityKit
import SwiftUI

@MainActor
final class WorkoutLiveActivity: ObservableObject {
    struct Snapshot: Equatable {
        let accountID: Int
        let id: Int
        let startedAt: Date
        let content: WorkoutActivityAttributes.ContentState

        init(accountID: Int, workout: WorkoutDetail, pendingSets: [PendingWorkoutSet],
             rest: RestTimer.Countdown?, now: Date = .now) {
            self.accountID = accountID
            id = workout.id
            startedAt = workout.startedAt
            let workingSets = workout.blocks.lazy.flatMap(\.exercises).flatMap(\.sets).filter { !$0.isWarmup }.count
            let queuedSets = pendingSets.lazy.filter { $0.workoutId == workout.id && !$0.input.isWarmup }.count
            let currentRest = rest.flatMap { $0.deadline > now ? $0 : nil }
            content = .init(workingSets: workingSets, queuedSets: queuedSets,
                restStartedAt: currentRest?.startedAt, restEndsAt: currentRest?.deadline)
        }
    }

    @Published private(set) var isHidden = false
    private typealias LiveActivity = Activity<WorkoutActivityAttributes>
    private var desired: Snapshot?
    private var worker: Task<Void, Never>?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func existingRest(for workoutID: Int) -> RestTimer.Countdown? {
        let state = LiveActivity.activities.first { $0.attributes.workoutID == workoutID }?.content.state
        guard let interval = state?.restInterval, interval.upperBound > .now else { return nil }
        return .init(startedAt: interval.lowerBound, deadline: interval.upperBound)
    }

    func reconcile(_ snapshot: Snapshot?) {
        if desired?.id != snapshot?.id || desired?.accountID != snapshot?.accountID {
            isHidden = snapshot.flatMap(savedVisibility) == true
        }
        desired = snapshot
        guard worker == nil else { return }
        worker = Task { await drain() }
    }

    func toggleVisibility() {
        guard let snapshot = desired else { return }
        isHidden.toggle()
        saveVisibility(isHidden ? true : nil, for: snapshot)
        reconcile(snapshot)
    }

    private func key(for snapshot: Snapshot) -> String {
        "workoutLiveActivity.\(snapshot.accountID)"
    }

    private func savedVisibility(for snapshot: Snapshot) -> Bool? {
        let stored = defaults.dictionary(forKey: key(for: snapshot))
        guard stored?["workoutID"] as? Int == snapshot.id else { return nil }
        return stored?["isHidden"] as? Bool
    }

    // An entry with isHidden false means the activity was already shown.
    private func saveVisibility(_ isHidden: Bool?, for snapshot: Snapshot) {
        let presentation = isHidden.map { ["workoutID": snapshot.id, "isHidden": $0] as [String: Any] }
        defaults.set(presentation, forKey: key(for: snapshot))
    }

    private func drain() async {
        defer { worker = nil }
        repeat {
            let snapshot = desired
            let hidden = isHidden
            await apply(snapshot, hidden: hidden)
            if desired == snapshot && isHidden == hidden { return }
        } while !Task.isCancelled
    }

    private func apply(_ snapshot: Snapshot?, hidden: Bool) async {
        let existing = LiveActivity.activities
        let matching = hidden ? nil : existing.first {
            $0.attributes.workoutID == snapshot?.id && $0.activityState != .dismissed && $0.activityState != .ended
        }
        for activity in existing where activity.id != matching?.id {
            await Self.endActivity(id: activity.id)
        }
        guard let snapshot, desired == snapshot, isHidden == hidden, !hidden else { return }
        let content = ActivityContent(state: snapshot.content, staleDate: snapshot.content.restEndsAt)
        if let matching {
            saveVisibility(false, for: snapshot)
            if matching.content.state != content.state {
                await Self.updateActivity(id: matching.id, content: content)
            }
            return
        }

        if savedVisibility(for: snapshot) == false {
            // iOS removed the activity. Preserve that choice when the app is reopened.
            isHidden = true
            saveVisibility(true, for: snapshot)
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled,
              UIApplication.shared.applicationState == .active else { return }
        let attributes = WorkoutActivityAttributes(workoutID: snapshot.id, startedAt: snapshot.startedAt)
        if (try? LiveActivity.request(attributes: attributes, content: content, pushType: nil)) != nil {
            saveVisibility(false, for: snapshot)
        }
    }

    // Reacquire the ActivityKit reference outside the main actor before awaiting its
    // update or end operation. Only the identifier and value state cross actors.
    private nonisolated static func updateActivity(
        id: String, content: ActivityContent<WorkoutActivityAttributes.ContentState>
    ) async {
        if let activity = LiveActivity.activities.first(where: { $0.id == id }) {
            await activity.update(content)
        }
    }

    private nonisolated static func endActivity(id: String) async {
        if let activity = LiveActivity.activities.first(where: { $0.id == id }) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

}

struct WorkoutLiveActivityControl: View {
    @ObservedObject var activity: WorkoutLiveActivity

    var body: some View {
        Button(activity.isHidden ? "Show Live Activity" : "Hide Live Activity",
               systemImage: activity.isHidden ? "eye" : "eye.slash", action: activity.toggleVisibility)
    }
}
