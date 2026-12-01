import ActivityKit
import UIKit

@MainActor
final class WorkoutLiveActivity {
    struct Snapshot: Equatable {
        let id: Int
        let startedAt: Date
        let content: WorkoutActivityAttributes.ContentState

        init(workout: WorkoutDetail, pendingSets: [PendingWorkoutSet], rest: RestTimer.Countdown?, now: Date = .now) {
            id = workout.id
            startedAt = workout.startedAt
            let workingSets = workout.blocks.lazy.flatMap(\.exercises).flatMap(\.sets).filter { !$0.isWarmup }.count
            let queuedSets = pendingSets.lazy.filter { $0.workoutId == workout.id && !$0.input.isWarmup }.count
            let currentRest = rest.flatMap { $0.deadline > now ? $0 : nil }
            content = .init(workingSets: workingSets, queuedSets: queuedSets,
                restStartedAt: currentRest?.startedAt, restEndsAt: currentRest?.deadline)
        }
    }

    private typealias LiveActivity = Activity<WorkoutActivityAttributes>
    private var desired: Snapshot?
    private var worker: Task<Void, Never>?
    private var offeredWorkoutID: Int?

    func existingRest(for workoutID: Int) -> RestTimer.Countdown? {
        let state = LiveActivity.activities.first { $0.attributes.workoutID == workoutID }?.content.state
        guard let interval = state?.restInterval, interval.upperBound > .now else { return nil }
        return .init(startedAt: interval.lowerBound, deadline: interval.upperBound)
    }

    func reconcile(_ snapshot: Snapshot?) {
        desired = snapshot
        guard worker == nil else { return }
        worker = Task { await drain() }
    }

    private func drain() async {
        defer { worker = nil }
        repeat {
            let snapshot = desired
            await apply(snapshot)
            if desired == snapshot { return }
        } while !Task.isCancelled
    }

    private func apply(_ snapshot: Snapshot?) async {
        let existing = LiveActivity.activities
        let id = snapshot?.id
        let matching = existing.first { $0.attributes.workoutID == id }
        for activity in existing where activity.id != matching?.id {
            await Self.endActivity(id: activity.id)
        }
        guard let snapshot else {
            offeredWorkoutID = nil
            return
        }
        guard desired == snapshot else { return }
        let content = ActivityContent(state: snapshot.content, staleDate: snapshot.content.restEndsAt)
        if let matching {
            offeredWorkoutID = snapshot.id
            if matching.content.state != content.state {
                await Self.updateActivity(id: matching.id, content: content)
            }
            return
        }

        // A person who dismissed the activity can continue the workout in the app.
        guard offeredWorkoutID != snapshot.id,
              ActivityAuthorizationInfo().areActivitiesEnabled,
              UIApplication.shared.applicationState == .active else { return }
        let attributes = WorkoutActivityAttributes(workoutID: snapshot.id, startedAt: snapshot.startedAt)
        if (try? LiveActivity.request(attributes: attributes, content: content, pushType: nil)) != nil {
            offeredWorkoutID = snapshot.id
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
