import CryptoKit
import HealthKit
import ImageIO
import Security
import XCTest
import UIKit
@testable import Haearn

final class MobileAPITests: XCTestCase {
    #if IOS_FIXTURE && targetEnvironment(simulator)
    func testLegacyRefreshTokenMigratesWithoutRevivingSignedOutSessions() async throws {
        let bundle = try XCTUnwrap(Bundle.main.bundleIdentifier)
        guard bundle == "com.haearn.ios.fixture" else { return XCTFail("Requires the isolated fixture Keychain") }
        let keychain = RefreshKeychain()
        try await keychain.clear()
        addTeardownBlock { try await keychain.clear() }
        // Inspect only the attributes of a new sign-in, never the token data.
        try await keychain.write(String(repeating: "c", count: 43))
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: bundle,
            kSecAttrAccount as String: "mobile-refresh",
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
        let metadata = try XCTUnwrap(result as? [String: Any])
        XCTAssertEqual(metadata[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        try await keychain.clear()

        let legacy = String(repeating: "a", count: 43)
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: bundle,
            kSecAttrAccount as String: "mobile-refresh",
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: Data(legacy.utf8)
        ]
        XCTAssertEqual(SecItemAdd(attributes as CFDictionary, nil), errSecSuccess)
        let expected = Data(SHA256.hash(data: Data(legacy.utf8)))
        let before = try await keychain.binding()
        XCTAssertEqual(before, expected)
        let next = String(repeating: "b", count: 43)
        try await keychain.write(next, replacing: legacy)
        let after = try await keychain.binding()
        XCTAssertEqual(after, expected)
        try await keychain.clear()
        do {
            try await keychain.write(legacy, replacing: next)
            XCTFail("A late refresh restored a signed-out session")
        } catch APIError.credentialStorage {}
        let cleared = try await keychain.read()
        XCTAssertNil(cleared)
    }

    @MainActor
    func testOfflineQueueSurvivesRotationButNotAnotherSignIn() async throws {
        guard MobileEndpoint.current.base.host == "127.0.0.1" else {
            return XCTFail("Session tests require the loopback Rails fixture")
        }
        let api = MobileAPI()
        let keychain = RefreshKeychain()
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = OfflineWorkouts(directory: directory)
        let challenge = try await api.challenge(email: "rotation@example.com", password: "password")
        let profile = try await api.verify(challengeId: challenge, code: "31415926")
        addTeardownBlock { try await api.forget() }
        let originalToken = try await keychain.read()
        let initial = try await api.offlineBinding()
        let binding = try XCTUnwrap(initial)
        let set = PendingWorkoutSet(id: UUID(), workoutId: 123, exerciseId: 456, input: SetInput(reps: 6))
        let now = Date()
        try await store.write(OfflineWorkoutState(profile: profile, credentialBinding: binding,
                                                   verifiedAt: now, pending: [set]))

        // No cache rewrite between rotation and simulated offline relaunch.
        _ = try await api.restore()
        let rotated = try await keychain.read()
        XCTAssertTrue(rotated != nil && rotated != originalToken)
        _ = try await api.restore()
        let relaunched = MobileAPI()
        let afterRotation = try await relaunched.offlineBinding()
        let stored = try await store.read()
        let state = try XCTUnwrap(stored)
        XCTAssertTrue(state.canRestore(binding: try XCTUnwrap(afterRotation), at: Date()))
        XCTAssertEqual(state.pending.map(\.id), [set.id])
        XCTAssertFalse(state.canRestore(binding: binding, at: now.addingTimeInterval(OfflineWorkoutState.accessWindow + 1)))
        try await api.signOut()
        let signedOut = try await relaunched.offlineBinding()
        XCTAssertNil(signedOut)
        let other = try await api.challenge(email: "other-session@example.com", password: "password")
        let second = try await api.verify(challengeId: other, code: "31415926")
        XCTAssertNotEqual(profile.id, second.id)
        let otherBinding = try await api.offlineBinding()
        XCTAssertFalse(state.canRestore(binding: try XCTUnwrap(otherBinding), at: Date()))
        try await api.signOut()
    }

    @MainActor
    func testWatchConsentAndSessionApproval() async throws {
        guard MobileEndpoint.current.base.host == "127.0.0.1" else { return XCTFail("Loopback fixture required") }
        let proof = try WatchProof()
        var declined = 0
        let refused = WatchApproval(challenge: proof.challenge) { response in
            if response["declined"] as? Bool == true { declined += 1 }
        }
        let model = HaearnModel()
        model.requestWatchSignIn(refused)
        XCTAssertNil(model.watchApproval)
        XCTAssertEqual(declined, 1)
        refused.respond("late")
        XCTAssertEqual(declined, 1)
        await model.challenge(email: "phone-grant@example.com", password: "password")
        guard case let .verification(id) = model.screen else { return XCTFail("Challenge required") }
        await model.verify(id, code: "31415926")
        let owner = try XCTUnwrap(model.signedInAccountId)
        var responses = 0
        let request = WatchApproval(challenge: proof.challenge) { response in
            XCTAssertEqual(Set(response.keys), ["watchCode"])
            XCTAssertEqual((response["watchCode"] as? String)?.count, 43)
            responses += 1
        }
        model.requestWatchSignIn(request)
        XCTAssertEqual(model.watchApproval?.id, request.id)
        XCTAssertEqual(responses, 0)
        model.watchApproval = nil
        await model.approveWatchSignIn(request, owner: owner)
        XCTAssertEqual(responses, 1)
        XCTAssertFalse(request.valid)
        let stale = WatchApproval(challenge: proof.challenge) { reply in
            XCTAssertEqual(reply["declined"] as? Bool, true)
            declined += 1
        }
        await model.approveWatchSignIn(stale, owner: owner + 1)
        XCTAssertEqual(declined, 2)
        let background = WatchApproval(challenge: proof.challenge) { _ in declined += 1 }
        model.requestWatchSignIn(background)
        model.cancelWatchSignIn()
        XCTAssertEqual(declined, 3)
        XCTAssertFalse(background.valid)
        await model.signOut()
    }

    @MainActor
    func testPhoneSetEditsRejectStaleRevisions() async throws {
        guard MobileEndpoint.current.base.host == "127.0.0.1" else {
            return XCTFail("Requires the loopback Rails fixture")
        }
        let api = MobileAPI()
        let challenge = try await api.challenge(email: "set-revision@example.com", password: "password")
        _ = try await api.verify(challengeId: challenge, code: "31415926")
        addTeardownBlock { try await api.signOut() }
        let index = try await api.workouts()
        let id = try XCTUnwrap(index.activeId)
        let workout = try await api.workout(id)
        let entry = try XCTUnwrap(workout.blocks.first?.exercises.first)
        let original = try XCTUnwrap(entry.sets.first)
        let revision = try XCTUnwrap(original.revision)
        let changed = try await api.saveSet(id, exerciseId: entry.id, setId: original.id,
            requestId: UUID(), input: SetInput(reps: 10, preservesWeight: true),
            loggingContext: entry.loggingContext, expectedRevision: revision)
        XCTAssertNotEqual(changed.blocks.first?.exercises.first?.sets.first?.revision, revision)
        do {
            _ = try await api.saveSet(id, exerciseId: entry.id, setId: original.id,
                requestId: UUID(), input: SetInput(reps: 4, preservesWeight: true),
                loggingContext: entry.loggingContext, expectedRevision: revision)
            XCTFail("An old edit replaced a more recent set")
        } catch APIError.rejected(409, "set_changed") {}
        let latest = try await api.workout(id)
        let saved = try XCTUnwrap(latest.blocks.first?.exercises.first?.sets.first)
        XCTAssertEqual(saved.weight, original.weight)
        XCTAssertEqual(saved.reps, 10)
        XCTAssertEqual(saved.details?.rir, 0)
    }

    @MainActor
    func testAppleHealthWeightRoundTripAndRetry() async throws {
        guard MobileEndpoint.current.base.host == "127.0.0.1" else {
            return XCTFail("Health tests require the loopback Rails fixture")
        }
        let date = Date(timeIntervalSince1970: 1_770_000_000)
        let sample = HKQuantitySample(type: HKQuantityType(.bodyMass),
                                      quantity: HKQuantity(unit: .pound(), doubleValue: 180), start: date, end: date)
        let weight = try XCTUnwrap(AppleHealthWeight(sample: sample))
        XCTAssertEqual(weight.sampleId, sample.uuid)
        XCTAssertEqual(weight.kilograms, 81.6466266, accuracy: 0.0001)
        XCTAssertNil(AppleHealthWeight(sample: HKQuantitySample(type: HKQuantityType(.height),
            quantity: HKQuantity(unit: .meter(), doubleValue: 1.8), start: date, end: date)))
        XCTAssertNil(AppleHealthWeight(sample: HKQuantitySample(type: HKQuantityType(.bodyMass),
            quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: 500), start: date, end: date)))

        let api = MobileAPI()
        let challenge = try await api.challenge(email: "health-sync@example.com", password: "password")
        let profile = try await api.verify(challengeId: challenge, code: "31415926")
        addTeardownBlock { try await api.signOut() }

        let weights = Array(repeating: weight, count: 101)
        var sizes: [Int] = []
        do {
            _ = try await AppleHealthWeight.upload(weights, accountID: profile.id, consentedAccount: { profile.id }) { id, batch in
                sizes.append(batch.count)
                if sizes.count == 2 { throw URLError(.timedOut) }
                return try await api.importAppleHealthWeights(accountID: id, weights: batch)
            }
            XCTFail("The second batch should have failed")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
        }
        XCTAssertEqual(sizes, [100, 1])
        let replay = try await AppleHealthWeight.upload(weights, accountID: profile.id, consentedAccount: { profile.id }) {
            try await api.importAppleHealthWeights(accountID: $0, weights: $1)
        }
        XCTAssertEqual(replay, 0)
        let feed = try await api.bodyMetrics()
        XCTAssertEqual(feed.entries.count, 1)
        let entry = try XCTUnwrap(feed.entries.first)
        XCTAssertTrue(entry.fromAppleHealth)
        XCTAssertEqual(entry.measuredAt, date)
        XCTAssertEqual(try XCTUnwrap(entry.weight), 180, accuracy: 0.1)
        try await api.deleteBodyMetric(entry.id)
        let afterDeletion = try await api.importAppleHealthWeights(accountID: profile.id, weights: [weight])
        XCTAssertEqual(afterDeletion, 0)
        let refreshed = try await api.bodyMetrics()
        XCTAssertTrue(refreshed.entries.isEmpty)
    }

    @MainActor
    func testAppleHealthStopsAfterConsentOrAccountChanges() async throws {
        let weight = AppleHealthWeight(sampleId: UUID(), kilograms: 70, measuredAt: Date.now.formatted(.iso8601))
        for nextAccount in [nil, 2] as [Int?] {
            var sent = 0
            do {
                _ = try await AppleHealthWeight.upload(Array(repeating: weight, count: 201), accountID: 1,
                    consentedAccount: { sent == 0 ? 1 : nextAccount }) { id, batch in
                        XCTAssertEqual(id, 1)
                        sent += batch.count
                        return batch.count
                    }
                XCTFail("Sync should stop after access changes")
            } catch is CancellationError {
                XCTAssertEqual(sent, 100)
            }
        }
    }

    @MainActor
    func testEquipmentPhotoRoundTripUsesPrivateRailsGallery() async throws {
        guard MobileEndpoint.current.base.host == "127.0.0.1" else {
            return XCTFail("Photo tests require the loopback Rails fixture")
        }

        let api = MobileAPI()
        let challenge = try await api.challenge(email: "photo-upload@example.com", password: "password")
        _ = try await api.verify(challengeId: challenge, code: "31415926")
        addTeardownBlock { try await api.signOut() }

        let gyms = try await api.libraryGyms()
        let gym = try XCTUnwrap(gyms.first { $0.name == "Photo Gym" })
        let detail = try await api.libraryGym(gym.id)
        let machine = try XCTUnwrap(detail.machines?.first { $0.name == "Photo Station" })
        let original = try await api.equipmentPhotos(machineId: machine.id)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let bounds = CGRect(x: 0, y: 0, width: 2000, height: 1000)
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        let source = renderer.image { context in
            UIColor.systemOrange.setFill()
            context.fill(bounds)
        }
        let libraryData = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(libraryData, "public.jpeg" as CFString, 1, nil))
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLatitudeRef: "N",
                                    kCGImagePropertyGPSLongitude: 0.1, kCGImagePropertyGPSLongitudeRef: "W"]
        CGImageDestinationAddImage(destination, try XCTUnwrap(source.cgImage),
                                   [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        func containsLocation(_ data: Data) throws -> Bool {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            return properties[kCGImagePropertyGPSDictionary] != nil
        }
        XCTAssertTrue(try containsLocation(libraryData as Data))
        let jpeg = try XCTUnwrap(PrivatePhotoSource.makeJPEG(libraryData as Data))
        XCTAssertFalse(try containsLocation(jpeg))
        XCTAssertNil(PrivatePhotoSource.makeJPEG(Data("invalid".utf8)))
        let cameraJPEG = try XCTUnwrap(PrivatePhotoSource.normalizeJPEG(source))
        XCTAssertEqual(UIImage(data: cameraJPEG)?.size, CGSize(width: 1600, height: 800))

        let photo = try await api.uploadEquipmentPhoto(machineId: machine.id, jpeg: jpeg)
        let retry = try await api.uploadEquipmentPhoto(machineId: machine.id, jpeg: jpeg)
        XCTAssertEqual(retry.id, photo.id)
        let updated = try await api.equipmentPhotos(machineId: machine.id)
        XCTAssertEqual(updated.photos.map(\.id), [photo.id] + original.photos.map(\.id))
        let refreshed = try await api.libraryGym(gym.id)
        let previewId = try XCTUnwrap(refreshed.machines?.first { $0.id == machine.id }?.previewPhotoId)
        XCTAssertEqual(previewId, original.photos.last?.id ?? photo.id)
        let thumbnail = try await api.equipmentThumbnail(machineId: machine.id, photoId: photo.id)
        XCTAssertEqual(thumbnail.size, CGSize(width: 400, height: 200))
        let fetched = try await api.equipmentPhotoImage(machineId: machine.id, photoId: photo.id)
        XCTAssertEqual(fetched.size, CGSize(width: 1600, height: 800))
        try await api.deleteEquipmentPhoto(machineId: machine.id, photoId: photo.id)
        let afterDeletion = try await api.libraryGym(gym.id)
        XCTAssertEqual(afterDeletion.machines?.first { $0.id == machine.id }?.previewPhotoId, machine.previewPhotoId)
        let remaining = try await api.equipmentPhotos(machineId: machine.id)
        XCTAssertEqual(remaining.photos.map(\.id), original.photos.map(\.id))
    }
    #endif

    @MainActor
    func testAppSwitcherCoverSitsAbovePresentedContentAndRestoresTheWindows() throws {
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 640)
        let window = UIWindow(frame: bounds)
        let sheetWindow = UIWindow(frame: bounds)
        let hiddenWindow = UIWindow(frame: bounds)
        window.isHidden = false
        sheetWindow.isHidden = false
        let content = UIView(frame: bounds)
        let sheet = UIView(frame: bounds)
        let separateSheet = UIView(frame: bounds)
        window.addSubview(content)
        window.addSubview(sheet)
        sheetWindow.addSubview(separateSheet)

        AppSwitcherPrivacy.cover([window, sheetWindow, hiddenWindow])
        let cover = try XCTUnwrap(window.subviews.last)
        XCTAssertFalse(cover === sheet)
        XCTAssertEqual(cover.frame, window.bounds)
        XCTAssertEqual(cover.backgroundColor, .black)
        XCTAssertTrue(cover.isOpaque)
        XCTAssertEqual(sheetWindow.subviews.last?.backgroundColor, .black)
        XCTAssertTrue(hiddenWindow.subviews.isEmpty)

        AppSwitcherPrivacy.cover([window, sheetWindow])
        XCTAssertEqual(window.subviews.count, 3)
        XCTAssertTrue(window.subviews.last === cover)
        AppSwitcherPrivacy.uncover([window, sheetWindow, hiddenWindow])
        XCTAssertEqual(window.subviews, [content, sheet])
        XCTAssertEqual(sheetWindow.subviews, [separateSheet])
    }

    func testAccountExportsDiscardInterruptedCopiesAndPreserveUnrelatedFiles() throws {
        let files = FileManager.default
        let temporaryDirectory = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: temporaryDirectory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: temporaryDirectory) }

        let export = AccountExport(filename: "haearn-workouts-2026-12-15.csv", content: "date,weight\n")
        let abandoned = try ExportFile(export: export, temporaryDirectory: temporaryDirectory)
        XCTAssertEqual(try String(contentsOf: abandoned.url, encoding: .utf8), export.content)
        let legacy = temporaryDirectory.appending(path: UUID().uuidString)
        let unrelated = temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: legacy, withIntermediateDirectories: false)
        try files.createDirectory(at: unrelated, withIntermediateDirectories: false)
        try Data(export.content.utf8).write(to: legacy.appending(path: export.filename))
        let unrelatedFile = unrelated.appending(path: "other.csv")
        try Data("other data".utf8).write(to: unrelatedFile)

        ExportFile.discardInterruptedExports(in: temporaryDirectory)
        XCTAssertFalse(files.fileExists(atPath: abandoned.url.path))
        XCTAssertFalse(files.fileExists(atPath: legacy.path))
        XCTAssertTrue(files.fileExists(atPath: unrelatedFile.path))

        XCTAssertThrowsError(try ExportFile(export: .init(filename: "../other.csv", content: ""),
                                            temporaryDirectory: temporaryDirectory))
        let shared = try ExportFile(export: export, temporaryDirectory: temporaryDirectory)
        XCTAssertTrue(files.fileExists(atPath: shared.url.path))
        shared.discard()
        XCTAssertFalse(files.fileExists(atPath: shared.url.deletingLastPathComponent().path))
    }

    func testPlanningTargetsConvertPoundsAndKeepKilogramsCanonical() {
        let english = Locale(identifier: "en_GB")
        XCTAssertEqual(PlanningWeightUnit.lbs.kilograms(from: 100), 45.359237, accuracy: 0.000001)
        XCTAssertEqual(PlanningWeightUnit.lbs.formatted(kilograms: 45.36, locale: english), "100")
        XCTAssertEqual(PlanningWeightUnit.kg.kilograms(from: 42.5), 42.5)
        XCTAssertEqual(PlanningWeightUnit.kg.formatted(kilograms: 42.5, locale: english), "42.5")
        let german = Locale(identifier: "de_DE")
        XCTAssertEqual(PlanningWeightUnit.kg.formatted(kilograms: 42.5, locale: german), "42,5")
    }

    func testPlateLoadingUsesBundledStandardsAndClosestSymmetricLoad() throws {
        let kg = try XCTUnwrap(PlateLoadingStandard.byUnit["kg"])
        let lbs = try XCTUnwrap(PlateLoadingStandard.byUnit["lbs"])

        for (standard, target, actual, exact, plates) in [
            (kg, 20.0, 20.0, true, [Double]()),
            (kg, 21.0, 20.0, false, []),
            (kg, 22.5, 22.5, true, [1.25]),
            (kg, 43.0, 42.5, false, [10, 1.25]),
            (lbs, 165.0, 165.0, true, [35, 25])
        ] {
            guard case let .load(total, stacks, exactMatch)? = standard.plan(for: target) else {
                return XCTFail("Expected a loading plan for \(target)")
            }
            XCTAssertEqual(total, actual)
            XCTAssertEqual(exactMatch, exact)
            XCTAssertEqual(stacks.flatMap { Array(repeating: $0.plate.weight, count: $0.count) }, plates)
        }

        XCTAssertNil(kg.plan(for: .infinity))
        guard case .belowBar? = kg.plan(for: 19) else { return XCTFail("Expected a below-bar warning") }
        guard case .oversized? = kg.plan(for: 1e100) else { return XCTFail("Expected an oversized-load warning") }
    }

    @MainActor
    func testWorkoutInProgressRequiresAnActiveSessionAndWorkout() {
        let model = HaearnModel()
        model.workouts = WorkoutIndex(activeId: 7, workouts: [])
        XCTAssertFalse(model.hasWorkoutInProgress)

        model.screen = .signedIn(.init(id: 42, name: "Fixture", preferredUnit: "kg", defaultRestSeconds: nil, restAlerts: nil))
        XCTAssertTrue(model.hasWorkoutInProgress)

        let finished = WorkoutSummary(id: 7, gym: "Fixture gym", startedAt: .now, finishedAt: .now)
        model.workouts = WorkoutIndex(activeId: nil, workouts: [finished])
        XCTAssertFalse(model.hasWorkoutInProgress)
    }

    @MainActor
    func testNativePushLinksRequireTheCurrentAccountAndRegistration() throws {
        let binding = UUID()
        let fields: [String: Any] = ["notification_id": 7, "binding": binding.uuidString, "kind": "workout_analysis"]
        let link = try XCTUnwrap(NativePushLink(userInfo: ["haearn": fields]))
        let preference = NativePushPreference(accountId: 42, enabled: true, binding: binding)
        XCTAssertEqual(link.id, 7)
        XCTAssertEqual(link.kind, .workoutReview)
        XCTAssertTrue(preference.accepts(link, accountId: 42))
        XCTAssertFalse(preference.accepts(link, accountId: 21))
        XCTAssertFalse(NativePushPreference(accountId: 42, enabled: false, binding: binding).accepts(link, accountId: 42))
        XCTAssertFalse(NativePushPreference(accountId: 42, enabled: true, binding: UUID()).accepts(link, accountId: 42))
        XCTAssertNil(NativePushLink(userInfo: ["haearn": ["notification_id": 7, "binding": binding.uuidString]]))
        XCTAssertNil(NativePushLink(userInfo: ["haearn": fields.merging(["notification_id": -1]) { _, new in new }]))
        XCTAssertNil(NativePushLink(userInfo: ["haearn": fields.merging(["kind": "unrecognized"]) { _, new in new }]))
    }

    @MainActor
    func testRestTimerUsesAnAbsoluteDeadline() {
        let timer = RestTimer()
        let now = Date(timeIntervalSince1970: 1000)
        timer.start(seconds: 90, now: now)
        XCTAssertEqual(timer.remaining(at: now.addingTimeInterval(40)), 50)
        XCTAssertEqual(timer.countdown?.fractionRemaining(at: now.addingTimeInterval(45)), 0.5)
        timer.adjust(seconds: 15, now: now.addingTimeInterval(40))
        XCTAssertEqual(timer.remaining(at: now.addingTimeInterval(40)), 65)
        XCTAssertEqual(timer.countdown?.startedAt, now)
        XCTAssertEqual(timer.countdown?.fractionRemaining(at: now.addingTimeInterval(106)), 0)
        XCTAssertEqual(timer.remaining(at: now.addingTimeInterval(106)), 0)
        timer.adjust(seconds: -100, now: now.addingTimeInterval(70))
        XCTAssertEqual(timer.deadline, now.addingTimeInterval(70))
        XCTAssertEqual(timer.remaining(at: now.addingTimeInterval(70)), 0)
        timer.start(seconds: 30, now: now.addingTimeInterval(71))
        XCTAssertEqual(timer.countdown?.fractionRemaining(at: now.addingTimeInterval(71)), 1)
        timer.clear()
        XCTAssertNil(timer.deadline)
    }

    @MainActor
    func testRestTimerSchedulesFourFinalTicksAndOneCompletionWithoutReplayingOldCues() throws {
        let deadline = Date(timeIntervalSince1970: 1000)
        let schedule = RestTimer.cueSchedule(deadline: deadline, after: deadline.addingTimeInterval(-5))
        XCTAssertEqual(schedule.map(\.date), [-4.0, -3, -2, -1, 0].map { deadline.addingTimeInterval($0) })
        XCTAssertEqual(schedule.map(\.cue), [.tick, .tick, .tick, .tick, .complete])
        XCTAssertEqual(RestTimer.cueSchedule(deadline: deadline, after: deadline.addingTimeInterval(-1.5)).map(\.cue),
                       [.tick, .complete])
        XCTAssertTrue(RestTimer.cueSchedule(deadline: deadline, after: deadline).isEmpty)
        for cue in [RestTimer.Cue.tick, .complete] {
            XCTAssertNotNil(Bundle.main.url(forResource: cue.rawValue, withExtension: "wav"))
        }
    }

    @MainActor
    func testWorkoutActivitySummarizesWorkingSetsAndRest() {
        let now = Date(timeIntervalSince1970: 10_000)
        let logged = WorkoutDetail.LoggedSet(id: 1, weight: 75, reps: 10, seconds: nil, meters: nil, isWarmup: false)
        let warmup = WorkoutDetail.LoggedSet(id: 2, weight: 25, reps: 10, seconds: nil, meters: nil, isWarmup: true)
        let exercise = WorkoutDetail.Exercise(id: 1, name: "Private exercise", exerciseType: "reps", hasWeight: true,
            machine: nil, unit: "kg", sessionNotes: nil, persistentNotes: nil, loggingContext: nil, sets: [logged, warmup])
        let workout = WorkoutDetail(id: 7, gym: "Private gym", startedAt: now, finishedAt: nil,
            blocks: [.init(id: 1, restSeconds: 90, exercises: [exercise])])
        let pending = [PendingWorkoutSet(id: UUID(), workoutId: 7, exerciseId: 1, input: SetInput(reps: 11)),
                       PendingWorkoutSet(id: UUID(), workoutId: 8, exerciseId: 1, input: SetInput(reps: 9))]
        let deadline = now.addingTimeInterval(90)
        let rest = RestTimer.Countdown(startedAt: now, deadline: deadline)
        let active = WorkoutLiveActivity.Snapshot(accountID: 42, workout: workout, pendingSets: pending, rest: rest, now: now)

        XCTAssertEqual(active.content.workingSets, 1)
        XCTAssertEqual(active.content.queuedSets, 1)
        XCTAssertEqual(active.content.restInterval, now...deadline)
        let expired = WorkoutLiveActivity.Snapshot(accountID: 42, workout: workout, pendingSets: [], rest: rest, now: deadline)
        XCTAssertNil(expired.content.restInterval)
        XCTAssertEqual(expired.content.workingSets, 1)
    }

    @MainActor
    func testOfflineStoreRequiresMatchingCredentialsAndCanDiscardQueuedData() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        let store = OfflineWorkouts(directory: directory)
        let now = Date(timeIntervalSince1970: 10_000)
        let binding = Data([1, 2, 3])
        let profile = MobileProfile(id: 42, name: "Fixture", preferredUnit: "kg", defaultRestSeconds: 90, restAlerts: true)
        var details = SetTrackingDetails()
        details.rpe = 8.5
        details.tempoEccentric = 3
        details.straps = true
        let mutation = PendingWorkoutSet(id: UUID(), workoutId: 18, exerciseId: 4, input: SetInput(reps: 9, details: details))
        let state = OfflineWorkoutState(profile: profile, credentialBinding: binding, verifiedAt: now, pending: [mutation])
        try await store.write(state)
        let directoryValues = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(directoryValues.isExcludedFromBackup, true)
        let stored = try await store.read()
        let saved = try XCTUnwrap(stored)
        XCTAssertEqual(saved.pending.first?.id, mutation.id)
        XCTAssertEqual(saved.pending.first?.input.details?.rpe, 8.5)
        XCTAssertEqual(saved.pending.first?.input.details?.tempoEccentric, 3)
        XCTAssertEqual(saved.pending.first?.input.details?.straps, true)
        XCTAssertTrue(saved.canRestore(binding: binding, at: now.addingTimeInterval(5)))
        XCTAssertFalse(saved.canRestore(binding: Data([9]), at: now))
        XCTAssertFalse(saved.canRestore(binding: binding, at: now.addingTimeInterval(OfflineWorkoutState.accessWindow + 1)))
        try await store.clear()
        let cleared = try await store.read()
        XCTAssertNil(cleared)
        try FileManager.default.removeItem(at: directory)
    }

    func testProductionCoachingUsesTheFixedSecureSocketAndOrigin() throws {
        let request = try MobileEndpoint.production.coachingSocketRequest()
        XCTAssertEqual(request.url?.absoluteString, "wss://www.haearn.com/api/v1/coaching-events")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://www.haearn.com")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Sec-WebSocket-Protocol"), "actioncable-v1-json")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testProductionRequestsUseTheVersionedHTTPSAPI() throws {
        let url = try MobileEndpoint.production.url(["workouts", "42", "finish"])
        XCTAssertEqual(url.absoluteString, "https://www.haearn.com/api/v1/workouts/42/finish")
    }

    func testPathCannotEscapeTheVersionedAPI() {
        for segment in ["..", "a/b", "//other.example", "%2F", "x?other=1", ""] {
            XCTAssertThrowsError(try MobileEndpoint.production.url([segment]), segment)
        }
    }

    func testEquipmentSummaryOmitsBlankSettingsAndPreservesZero() {
        func summary(_ seat: String?, _ pin: String?, _ handle: String?) -> String? {
            MachineRecord(id: 1, name: "Cable", equipmentType: "cables", weightRatio: nil,
                          displayUnit: nil, notes: nil, seatSetting: seat, pinSetting: pin,
                          handleSetting: handle, retired: false).setupSummary
        }
        XCTAssertNil(summary(nil, " ", "\n"))
        XCTAssertEqual(summary(" 4 ", "0", "Rope"), "Seat 4 · Pin 0 · Handle Rope")
        XCTAssertEqual(summary(nil, "0", nil), "Pin 0")
    }

    func testSearchUsesAQueryValue() throws {
        let value = "Cable press & raise / 1"
        let url = try MobileEndpoint.production.url(["exercises"], query: [URLQueryItem(name: "q", value: value)])
        XCTAssertEqual(url.path, "/api/v1/exercises")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, [URLQueryItem(name: "q", value: value)])
    }

    func testExplicitEmptyWeightCanClearASet() throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let data = try encoder.encode(SetInput(reps: 8))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertTrue(fields["weight_value"] is NSNull)
        XCTAssertEqual(fields["reps"] as? Int, 8)
    }
}
