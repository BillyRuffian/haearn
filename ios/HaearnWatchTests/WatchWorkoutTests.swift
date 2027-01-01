import XCTest
@testable import HaearnWatch

final class WatchWorkoutTests: XCTestCase {
    @MainActor
    func testWatchRecordsAndReplaysAgainstRails() async throws {
        guard MobileEndpoint.current.base.host == "127.0.0.1",
              Bundle.main.bundleIdentifier == "com.haearn.ios.fixture.watchkitapp" else {
            return XCTFail("Requires the isolated watch simulator")
        }
        let store = WatchStore(directory: URL.temporaryDirectory.appending(component: UUID().uuidString))
        defer { try? store.clear() }
        let watch = WatchSession(store: store)
        let api = watch.api
        let challenge = try await api.challenge(email: "watch@example.com", password: "password")
        let account = try await api.verify(challengeId: challenge, code: "31415926")
        try await watch.connect(account)
        let gym = try XCTUnwrap(watch.gyms.first)
        let workout = try await api.start(gymId: gym.id)
        let exercises = try await api.exercises(search: "Watch Press")
        let exercise = try XCTUnwrap(exercises.first)
        let equipment = try await api.equipment(workout.id, exerciseId: exercise.id)
        let machine = try XCTUnwrap(equipment.first)
        let active = try await api.addExercise(workout.id, exerciseId: exercise.id, machineId: machine.id, blockId: nil)
        try watch.accept(active)
        let entry = try XCTUnwrap(active.exercises.first)
        XCTAssertEqual(entry.loggingContext.unit, "lbs")
        var snapshot = try XCTUnwrap(watch.recording)
        let now = Date.now
        let input = SetInput(weightValue: 45, reps: 8)
        try snapshot.log(input, entry: entry, now: now)
        try watch.save(snapshot)
        XCTAssertNotNil(snapshot.restUntil)
        XCTAssertNil(try store.read(binding: Data()))
        XCTAssertTrue(snapshot.availableOffline(binding: snapshot.binding, now: now))
        XCTAssertFalse(snapshot.availableOffline(binding: snapshot.binding, now: now.addingTimeInterval(14401)))
        XCTAssertFalse(snapshot.availableOffline(binding: Data(), now: now))
        let pending = try XCTUnwrap(snapshot.pending.first)
        // Rails accepted the upload but the app stopped before persisting its reply.
        _ = try await api.saveSet(workout.id, exerciseId: entry.id, setId: nil,
            requestId: pending.id, input: pending.input, loggingContext: pending.context)
        let reopened = WatchSession(store: store)
        await reopened.restore()
        XCTAssertNil(reopened.message)
        let restored = try XCTUnwrap(reopened.recording)
        XCTAssertTrue(restored.pending.isEmpty)
        XCTAssertEqual(restored.workout?.exercises.first?.sets.count, 1)
        XCTAssertEqual(restored.workout?.exercises.first?.sets.first?.reps, 8)
        await reopened.run { throw URLError(.notConnectedToInternet) }
        XCTAssertTrue(reopened.offline)
        await reopened.log(SetInput(weightValue: 50, reps: 6, details: .init(rir: 0)), entry: entry)
        XCTAssertEqual(reopened.recording?.pending.count, 1)
        await reopened.finish()
        XCTAssertEqual(try store.read(binding: snapshot.binding)?.finishID, workout.id)
        await reopened.run { try await reopened.refresh() }
        XCTAssertFalse(reopened.offline)
        XCTAssertFalse(try XCTUnwrap(reopened.recording).unsynced)
        XCTAssertNil(reopened.recording?.workout)
        let finished = try await reopened.api.workout(workout.id)
        XCTAssertNotNil(finished.finishedAt)
        XCTAssertEqual(finished.exercises.first?.sets.count, 2)
        await reopened.signOut()
        XCTAssertNil(try store.read(binding: snapshot.binding))
    }
}

extension WatchWorkoutTests {
    @MainActor
    func testTwoSessionsShareActiveWorkout() async throws {
        guard MobileEndpoint.current.base.host == "127.0.0.1",
              Bundle.main.bundleIdentifier == "com.haearn.ios.fixture.watchkitapp" else {
            return XCTFail("Requires the isolated watch simulator")
        }
        let store = WatchStore(directory: URL.temporaryDirectory.appending(component: UUID().uuidString))
        defer { try? store.clear() }
        let watch = WatchSession(store: store)
        // Simulate the phone with a separate, ephemeral Rails session. No Keychain sharing.
        let phone = URLSession(configuration: .ephemeral)
        defer { phone.invalidateAndCancel() }
        func request(_ path: [String], _ body: [String: Any]? = nil, token: String? = nil) async throws -> Data {
            var req = URLRequest(url: try MobileEndpoint.current.url(path))
            if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            if let body {
                req.httpMethod = "POST"
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            let (data, response) = try await phone.data(for: req)
            let status = try XCTUnwrap(response as? HTTPURLResponse).statusCode
            XCTAssertTrue((200...299).contains(status))
            return data
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        let credentials = try await request(["session", "verify"], [
            "challenge_id": "00000000-0000-4000-8000-000000000027", "verification_code": "31415926"
        ])
        let token = try decoder.decode(Credentials.self, from: credentials).accessToken
        let challenge = try await watch.api.challenge(email: "pair@example.com", password: "password")
        let profile = try await watch.api.verify(challengeId: challenge, code: "31415926")
        try await watch.connect(profile)
        let gym = try XCTUnwrap(watch.gyms.first)
        let start = try await request(["workouts"], ["gym_id": gym.id], token: token)
        let id = try decoder.decode(WorkoutDetail.self, from: start).id
        let results = try await watch.api.exercises(search: "Shared Press")
        let exercise = try XCTUnwrap(results.first)
        _ = try await request(["workouts", String(id), "exercises"], ["exercise_id": exercise.id], token: token)
        try await watch.refresh()
        let entry = try XCTUnwrap(watch.recording?.workout?.exercises.first)
        await watch.log(SetInput(weightValue: 32.5, reps: 9), entry: entry)
        let data = try await request(["workouts", String(id)], token: token)
        let received = try decoder.decode(WorkoutDetail.self, from: data)
        XCTAssertEqual(received.exercises.first?.sets.first?.reps, 9)
        _ = try await request(["workouts", String(id), "exercises", String(entry.id), "sets"],
            ["client_request_id": UUID().uuidString, "exercise_set": ["weight_value": 35, "reps": 6]], token: token)
        try await watch.refresh()
        XCTAssertEqual(watch.recording?.workout?.exercises.first?.sets.map(\.reps), [9, 6])
        await watch.finish()
        let final = try await request(["workouts", String(id)], token: token)
        XCTAssertNotNil(try decoder.decode(WorkoutDetail.self, from: final).finishedAt)
        await watch.signOut()
    }

    func testStaleEquipmentAndFinishedWorkoutsRejectSets() throws {
        let now = Date.now
        let account = MobileProfile(id: 1, name: "Test", preferredUnit: "kg", defaultRestSeconds: 120, restAlerts: true)
        func exercise(machine: Int) -> WorkoutDetail.Entry {
            .init(id: 2, name: "Press", machine: "Cable", exerciseType: "reps", hasWeight: true,
                loggingContext: .init(exerciseId: 3, machineId: machine, unit: "kg", weightRatio: 1), sets: [])
        }
        let entry = exercise(machine: 4)
        let block = WorkoutDetail.Block(restSeconds: 45, exercises: [entry])
        var recording = WatchRecording(account: account, binding: Data([1]), verifiedAt: now,
            workout: .init(id: 1, gym: "Gym", startedAt: now, finishedAt: nil, blocks: [block]))
        let input = SetInput(weightValue: 20, reps: 8)
        XCTAssertThrowsError(try recording.log(input, entry: exercise(machine: 5), now: now))
        try recording.log(input, entry: entry, now: now)
        XCTAssertEqual(recording.restUntil, now.addingTimeInterval(45))
        recording.finishID = 1
        XCTAssertThrowsError(try recording.log(input, entry: entry, now: now))
        recording.finishID = nil
        recording.workout = .init(id: 1, gym: "Gym", startedAt: now, finishedAt: now, blocks: [block])
        XCTAssertThrowsError(try recording.log(input, entry: entry, now: now))
        XCTAssertEqual(recording.pending.count, 1)
    }
}
