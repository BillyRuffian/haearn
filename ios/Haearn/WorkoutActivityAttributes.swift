import ActivityKit
import Foundation

struct WorkoutActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let workingSets: Int
        let queuedSets: Int
        let restStartedAt: Date?
        let restEndsAt: Date?

        var restInterval: ClosedRange<Date>? {
            guard let restStartedAt, let restEndsAt, restStartedAt < restEndsAt else { return nil }
            return restStartedAt...restEndsAt
        }
    }

    let workoutID: Int
    let startedAt: Date

    static let workoutURL: URL = {
        #if IOS_FIXTURE
        URL(string: "haearn-fixture://current-workout")!
        #else
        URL(string: "haearn://current-workout")!
        #endif
    }()
}
