import XCTest
@testable import HaearnWatch

final class WatchWorkoutTests: XCTestCase {
    @MainActor
    func testWatchGrantRequiresMatchingProofAndSurvivesPhoneSignOut() async throws {
        guard MobileEndpoint.current.base.host == "127.0.0.1",
              Bundle.main.bundleIdentifier == "com.haearn.ios.fixture.watchkitapp" else {
            return XCTFail("Isolated simulator required")
        }
        let phone = URLSession(configuration: .ephemeral)
        defer { phone.invalidateAndCancel() }
        func request(_ path: [String], body: [String: String]? = nil, token: String? = nil) async throws -> Data {
            var req = URLRequest(url: try MobileEndpoint.current.url(["session"] + path))
            req.httpMethod = body == nil ? "DELETE" : "POST"
            if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            if let body {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try JSONEncoder().encode(body)
            }
            let (data, response) = try await phone.data(for: req)
            XCTAssertTrue((200...299).contains(try XCTUnwrap(response as? HTTPURLResponse).statusCode))
            return data
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let challenge = try await request(["challenge"], body: ["email_address": "watch-grant@example.com", "password": "password"])
        let challengeID = try decoder.decode([String: String].self, from: challenge)
        let phoneData = try await request(["verify"], body: ["challenge_id": try XCTUnwrap(challengeID["challenge_id"]),
                                                            "verification_code": "31415926"])
        let credentials = try decoder.decode(Credentials.self, from: phoneData)
        let proof = try WatchProof()
        let grant = try await request(["watch", "approve"], body: ["watch_challenge": proof.challenge,
            "refresh_token": credentials.refreshToken], token: credentials.accessToken)
        let codes = try decoder.decode([String: String].self, from: grant)
        let code = try XCTUnwrap(codes["watch_code"])
        let api = MobileAPI()
        do {
            _ = try await api.redeemWatch(code: code, proof: WatchProof())
            XCTFail("Another verifier must not work")
        } catch APIError.rejected(401, "invalid_watch_code") {}
        let profile = try await api.redeemWatch(code: code, proof: proof)
        XCTAssertEqual(profile.name, "Grant Test")
        do {
            _ = try await api.redeemWatch(code: code, proof: proof)
            XCTFail("Approval must be single use")
        } catch APIError.rejected(401, "invalid_watch_code") {}
        _ = try await request([], token: credentials.accessToken)
        let restored = try await api.restore()
        XCTAssertEqual(restored?.id, profile.id)
        try await api.signOut()
    }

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
        func request(_ path: [String], _ body: [String: Any]? = nil, token: String? = nil, method: String = "POST") async throws -> Data {
            var req = URLRequest(url: try MobileEndpoint.current.url(path))
            if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            if let body {
                req.httpMethod = method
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
            ["client_request_id": UUID().uuidString, "exercise_set": ["weight_value": 35, "reps": 6,
                "details": ["rir": 0, "belt": true, "tempo_eccentric": 3]]], token: token)
        try await watch.refresh()
        XCTAssertEqual(watch.recording?.workout?.exercises.first?.sets.map(\.reps), [9, 6])
        let stale = try XCTUnwrap(watch.recording?.workout?.exercises.first?.sets.last)
        let path = ["workouts", String(id), "exercises", String(entry.id), "sets", String(stale.id)]
        _ = try await request(path, ["exercise_set": ["reps": 7]], token: token, method: "PATCH")
        var edit = stale.input
        edit.reps = 8
        let overwritten = await watch.correct(stale, entry: entry, input: edit)
        XCTAssertFalse(overwritten)
        XCTAssertNotNil(watch.message)
        let latest = try XCTUnwrap(watch.recording?.workout?.exercises.first?.sets.last)
        XCTAssertEqual(latest.reps, 7)
        let saved = await watch.correct(latest, entry: entry, input: edit)
        XCTAssertTrue(saved)
        let corrected = try await request(["workouts", String(id)], token: token)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: corrected) as? [String: Any])
        let blocks = try XCTUnwrap(json["blocks"] as? [[String: Any]])
        let entries = try XCTUnwrap(blocks.first?["exercises"] as? [[String: Any]])
        let sets = try XCTUnwrap(entries.first?["sets"] as? [[String: Any]])
        XCTAssertEqual(sets.count, 2)
        XCTAssertEqual(sets.last?["reps"] as? Int, 8)
        let tracking = try XCTUnwrap(sets.last?["details"] as? [String: Any])
        XCTAssertEqual(tracking["rir"] as? Int, 0)
        XCTAssertEqual(tracking["belt"] as? Bool, true)
        XCTAssertEqual(tracking["tempo_eccentric"] as? Int, 3)
        await watch.finish()
        let final = try await request(["workouts", String(id)], token: token)
        XCTAssertNotNil(try decoder.decode(WorkoutDetail.self, from: final).finishedAt)
        await watch.signOut()
    }

    @MainActor
    func testRejectedSetDoesNotLoseLaterSetsOrFinishWorkout() async throws {
        guard MobileEndpoint.current.base.host == "127.0.0.1",
              Bundle.main.bundleIdentifier == "com.haearn.ios.fixture.watchkitapp" else {
            return XCTFail("Requires the isolated watch simulator")
        }
        let store = WatchStore(directory: URL.temporaryDirectory.appending(component: UUID().uuidString))
        defer { try? store.clear() }
        let watch = WatchSession(store: store)
        let challenge = try await watch.api.challenge(email: "watch-recovery@example.com", password: "password")
        let profile = try await watch.api.verify(challengeId: challenge, code: "31415926")
        try await watch.connect(profile)
        let workout = try XCTUnwrap(watch.recording?.workout)
        let first = try XCTUnwrap(workout.exercises.first { $0.name == "Recovery Press" })
        let second = try XCTUnwrap(workout.exercises.first { $0.name == "Recovery Curl" })
        let rows = try await watch.api.exercises(search: "Recovery Row")
        let row = try XCTUnwrap(rows.first)
        await watch.run { throw URLError(.notConnectedToInternet) }
        await watch.log(SetInput(weightValue: 24, reps: 8), entry: first)
        await watch.log(SetInput(weightValue: 12, reps: 10), entry: second)
        await watch.finish()
        try watch.cancelFinish()
        XCTAssertNil(watch.recording?.finishID)
        XCTAssertEqual(watch.recording?.pending.count, 2)
        await watch.finish()
        _ = try await watch.api.replaceExercise(workoutId: workout.id, entryId: first.id, exerciseId: row.id, machineId: nil)
        await watch.run { try await watch.refresh() }
        let rejected = try XCTUnwrap(watch.recording?.pending.first)
        XCTAssertEqual(rejected.issue, .changed)
        XCTAssertEqual(rejected.exerciseName, "Recovery Press")
        let restored = WatchSession(store: store)
        await restored.restore()
        XCTAssertNil(restored.message)
        XCTAssertEqual(restored.recording?.pending.count, 2)
        XCTAssertEqual(restored.recording?.finishID, workout.id)
        await restored.discardPending(rejected.id)
        XCTAssertFalse(try XCTUnwrap(restored.recording).unsynced)
        let result = try await restored.api.workout(workout.id)
        XCTAssertNil(result.finishedAt)
        XCTAssertEqual(result.exercises.flatMap(\.sets).map(\.reps), [10])
        XCTAssertEqual(result.exercises.first { $0.id == second.id }?.sets.first?.weight, 12)
        await restored.signOut()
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
